begin;

-- Reversals are separate append-only facts. They reduce unpaid commission but
-- never rewrite the original earned row or claim that consumed service inputs
-- became stock again.
create table private.customer_booking_commission_reversals (
  payment_id uuid not null references public.business_payment_events(payment_id),
  order_id uuid not null references public.business_orders(order_id),
  staff_id uuid not null references public.staff_profiles(user_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  branch_id uuid not null references public.business_branches(branch_id),
  amount numeric(12,2) not null check (amount>0 and round(amount,2)=amount),
  created_at timestamptz not null default clock_timestamp(),
  primary key(payment_id,order_id,staff_id)
);
alter table private.customer_booking_commission_reversals enable row level security;
revoke all on private.customer_booking_commission_reversals from public,anon,authenticated,service_role;
create trigger immutable_customer_booking_commission_reversal
  before update or delete on private.customer_booking_commission_reversals
  for each row execute function private.immutable_loyalty_policy();

create function private.reconcile_customer_booking_commission_reversals(p_invoice text)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; b public.bookings;
  returned numeric; c record; target numeric; reversed numeric; delta numeric; payment uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('booking-commission-return:'||p_invoice,0));
  select * into i from public.business_invoices where invoice_id=p_invoice for share;
  if not found or i.created_by<>'customer_booking' or i.reward_snapshot is not null or i.total<=0 then return; end if;
  select * into o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id
    and created_by='customer_booking' and order_type='service' and booking_id is not null;
  if not found or p_invoice<>'BOOKING-'||o.booking_id::text then return; end if;
  select * into b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  if not found or (select count(*) from public.business_orders x
      where x.booking_id=b.id and x.order_type='service')<>1 then return; end if;
  select coalesce(sum(e.amount),0), (array_agg(e.payment_id order by e.created_at desc,e.payment_id desc))[1]
    into returned,payment
    from public.business_payment_events e
    where e.invoice_id=p_invoice and e.event_type in ('refund','collection_refund');
  if returned<=0 then return; end if;
  for c in
    select commission.order_id,commission.staff_id,commission.amount
      from private.cashier_service_commissions commission
      join private.cashier_service_earnings earning using(order_id,staff_id)
     where commission.order_id=o.order_id
  loop
    target:=least(c.amount,round(c.amount*least(1,returned/i.total),2));
    select coalesce(sum(r.amount),0) into reversed
      from private.customer_booking_commission_reversals r
     where r.order_id=c.order_id and r.staff_id=c.staff_id;
    delta:=target-reversed;
    if delta>0 then
      insert into private.customer_booking_commission_reversals
        (payment_id,order_id,staff_id,invoice_id,branch_id,amount)
      values(payment,c.order_id,c.staff_id,p_invoice,i.branch_id,delta)
      on conflict(payment_id,order_id,staff_id) do nothing;
    end if;
  end loop;
end $$;
revoke all on function private.reconcile_customer_booking_commission_reversals(text)
  from public,anon,authenticated,service_role;

create function private.reconcile_customer_booking_commission_payment()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if new.event_type in ('refund','collection_refund') then
    perform private.reconcile_customer_booking_commission_reversals(new.invoice_id);
  end if;
  return new;
end $$;
revoke all on function private.reconcile_customer_booking_commission_payment()
  from public,anon,authenticated,service_role;
create trigger customer_booking_commission_reversal_after_payment
  after insert on public.business_payment_events
  for each row execute function private.reconcile_customer_booking_commission_payment();

create function private.reconcile_customer_booking_commission_earning()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare invoice text;
begin
  select 'BOOKING-'||o.booking_id::text into invoice from public.business_orders o
   where o.order_id=new.order_id and o.created_by='customer_booking' and o.booking_id is not null;
  if invoice is not null then
    perform private.reconcile_customer_booking_commission_reversals(invoice);
  end if;
  return new;
end $$;
revoke all on function private.reconcile_customer_booking_commission_earning()
  from public,anon,authenticated,service_role;
create trigger customer_booking_commission_reversal_after_earning
  after insert on private.cashier_service_earnings
  for each row execute function private.reconcile_customer_booking_commission_earning();

-- The original booking invoice's paid installments may be returned before
-- settlement. Reuse that same guarded refund ledger; card simulation remains
-- disabled by default and never invokes a processor.
create or replace function private.preview_cashier_installment_refund(
  p_invoice text,p_method text,p_amount numeric
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; actor uuid; branch uuid; original_booking boolean;
  cash_available numeric; card_available numeric; returned_cash numeric; returned_card numeric;
  due numeric; quote jsonb;
begin
  select * into p from private.cashier_invoice_postings where invoice_id=p_invoice;
  original_booking:=not found;
  if original_booking then
    branch:=private.customer_booking_installment_branch(p_invoice);
    if branch is null then raise exception 'Cashier or canonical original booking invoice required' using errcode='42501'; end if;
  else branch:=p.branch_id; end if;
  actor:=private.cashier_cart_actor(branch);
  if original_booking and private.active_staff_role()<>'owner' and not exists(
    select 1 from public.staff_profiles s where s.user_id=actor and s.is_active
      and coalesce((s.permissions->>'booking_management')::boolean,false)) then
    raise exception 'Explicit booking-management permission required' using errcode='42501';
  end if;
  if private.active_staff_role() not in ('owner','manager') and not exists(
    select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true') then
    raise exception 'Explicit refund permission required' using errcode='42501';
  end if;
  if p_method not in ('cash','card_terminal') or p_amount is null or p_amount<=0 or round(p_amount,2)<>p_amount
    or p_amount::text in ('NaN','Infinity','-Infinity') then raise exception 'Valid refund amount and tender required' using errcode='22023'; end if;
  if exists(select 1 from public.business_payment_events where invoice_id=p_invoice and event_type='sale') then
    raise exception 'Settled invoices use the separately confirmed sale-refund workflow' using errcode='55000';
  end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_available,card_available from private.cashier_invoice_payment_parts where invoice_id=p_invoice;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into returned_cash,returned_card from public.business_payment_events where invoice_id=p_invoice and event_type='collection_refund';
  cash_available:=cash_available-returned_cash; card_available:=card_available-returned_card;
  if p_amount>(case when p_method='cash' then cash_available else card_available end) then
    raise exception 'Refund exceeds unreturned collected amount for this tender' using errcode='22023'; end if;
  due:=private.cashier_invoice_payable(p_invoice);
  select jsonb_build_object('version','cashier_installment_refund_preview_v1','invoice',p_invoice,'branch',branch,
    'method',p_method,'amount',p_amount,'cash_available',cash_available,'card_available',card_available,
    'remaining_balance_before',greatest(due-cash_available-card_available,0),
    'remaining_balance_after',greatest(due-cash_available-card_available+p_amount,0)) into quote;
  return jsonb_build_object('quote_hash',encode(extensions.digest(quote::text,'sha256'),'hex'),'quote_only',true,
    'financial_event_created',false,'amount',p_amount,'method',p_method,
    'available',case when p_method='cash' then cash_available else card_available end,
    'remaining_balance_after',greatest(due-cash_available-card_available+p_amount,0),
    'booking_invoice_reused',original_booking);
end $$;

create or replace function private.confirm_cashier_installment_refund(
  p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,
  p_reason text,p_quote_hash text,p_qa_simulation boolean
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; prior private.cashier_installment_refunds;
  s public.business_cashier_shifts; i public.business_invoices; actor uuid; branch uuid;
  original_booking boolean; payload jsonb; preview jsonb; current_quote text; due numeric;
  cash_available numeric; card_available numeric; returned_cash numeric; returned_card numeric;
  payment_number bigint; result jsonb; qa_allowed boolean;
begin
  select * into p from private.cashier_invoice_postings where invoice_id=p_invoice;
  original_booking:=not found;
  if original_booking then
    branch:=private.customer_booking_installment_branch(p_invoice);
    if branch is null then raise exception 'Cashier or canonical original booking invoice required' using errcode='42501'; end if;
  else branch:=p.branch_id; end if;
  actor:=private.cashier_cart_actor(branch);
  if p_request is null or p_shift is null or p_method not in ('cash','card_terminal') or p_amount is null or p_amount<=0
    or round(p_amount,2)<>p_amount or length(trim(coalesce(p_reason,''))) not between 5 and 500
    or coalesce(p_quote_hash,'') !~ '^[0-9a-f]{64}$' then raise exception 'Valid refund request, amount and reason required' using errcode='22023'; end if;
  if original_booking and private.active_staff_role()<>'owner' and not exists(
    select 1 from public.staff_profiles x where x.user_id=actor and x.is_active
      and coalesce((x.permissions->>'booking_management')::boolean,false)) then
    raise exception 'Explicit booking-management permission required' using errcode='42501'; end if;
  if p_method='card_terminal' then
    select coalesce(qa_card_simulation_enabled,false) into qa_allowed from private.cashier_installment_refund_policy where singleton;
    if p_qa_simulation is distinct from true or not coalesce(qa_allowed,false) then
      raise exception 'Card refund requires a provider-confirmed refund; QA simulation is disabled' using errcode='55000'; end if;
  elsif p_qa_simulation is distinct from false then raise exception 'QA simulation is only valid for card tests' using errcode='22023'; end if;
  payload:=jsonb_build_object('shift',p_shift,'invoice',p_invoice,'method',p_method,'amount',p_amount,
    'reason',trim(p_reason),'quote_hash',p_quote_hash,'qa_simulation',p_qa_simulation);
  perform pg_advisory_xact_lock(hashtextextended('cashier-installment-refund-request:'||p_request,0));
  select * into prior from private.cashier_installment_refunds where request_id=p_request;
  if found then if prior.actor_id<>actor or prior.payload<>payload then raise exception 'Refund request already used with different details' using errcode='22023'; end if; return prior.result; end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-installment-refund-invoice:'||p_invoice,0));
  select * into strict s from public.business_cashier_shifts where shift_id=p_shift for update;
  if s.branch_id<>branch or (s.cashier_id<>actor and private.active_staff_role() not in ('owner','manager')) or s.status<>'open' then
    raise exception 'Authorized open branch shift required' using errcode='42501'; end if;
  select * into strict i from public.business_invoices where invoice_id=p_invoice for update;
  if i.branch_id<>branch or i.status<>'active' or exists(select 1 from public.business_payment_events where invoice_id=p_invoice and event_type='sale') then
    raise exception 'Active unsettled invoice required' using errcode='55000'; end if;
  if original_booking and private.customer_booking_installment_branch(p_invoice) is distinct from branch then
    raise exception 'Original booking invoice changed; refresh before refund' using errcode='40001'; end if;
  if exists(select 1 from private.cashier_pin_branch_policy where branch_id=branch and pin_required) then
    perform private.cashier_require_pin_action(branch,'refunds');
  elsif private.active_staff_role() not in ('owner','manager') and not exists(
    select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true') then
    raise exception 'Explicit refund permission required' using errcode='42501'; end if;
  preview:=private.preview_cashier_installment_refund(p_invoice,p_method,p_amount);
  current_quote:=preview->>'quote_hash';
  if current_quote is distinct from p_quote_hash then raise exception 'Refund preview changed; review the updated amount' using errcode='40001'; end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_available,card_available from private.cashier_invoice_payment_parts where invoice_id=p_invoice;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into returned_cash,returned_card from public.business_payment_events where invoice_id=p_invoice and event_type='collection_refund';
  cash_available:=cash_available-returned_cash; card_available:=card_available-returned_card;
  if p_amount>(case when p_method='cash' then cash_available else card_available end) then raise exception 'Refund exceeds unreturned collected amount for this tender' using errcode='22023'; end if;
  due:=private.cashier_invoice_payable(p_invoice); payment_number:=nextval('private.cashier_refund_reference_seq');
  result:=jsonb_build_object('refund_id',p_request,'refund_number','SH-RFD-'||lpad(payment_number::text,greatest(6,length(payment_number::text)),'0'),
    'invoice_id',p_invoice,'amount',p_amount,'method',p_method,'currency','EGP','event_type','collection_refund',
    'qa_simulation',p_qa_simulation,'provider_status',case when p_method='card_terminal' then 'qa_simulated_success' else 'cash_return_recorded' end,
    'remaining_balance',greatest(due-(cash_available+card_available)+p_amount,0),'sales_refund',false,
    'booking_invoice_reused',original_booking,'stock_reversed',false);
  insert into private.cashier_installment_refunds(request_id,invoice_id,shift_id,branch_id,actor_id,method,amount,reason,payload,quote_hash,qa_simulation,result,creator_xid)
    values(p_request,p_invoice,p_shift,branch,actor,p_method,p_amount,trim(p_reason),payload,p_quote_hash,p_qa_simulation,result,txid_current());
  insert into public.business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id)
    values(p_request,p_shift,p_invoice,'collection_refund',p_method,p_amount,actor);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
    values(actor::text,actor,'cashier_installment_refund','business_invoices',p_invoice,branch,
      jsonb_build_object('refund_id',p_request,'method',p_method,'amount',p_amount,
        'remaining_balance',result->'remaining_balance','qa_simulation',p_qa_simulation,
        'original_booking_invoice',original_booking),trim(p_reason));
  return result;
end $$;

create function private.booking_commission_reversed(p_order uuid,p_staff uuid)
returns numeric language plpgsql stable security definer set search_path=pg_catalog as $$
declare branch uuid;
begin
  select private.cashier_commission_source_branch(p_order) into branch;
  if branch is null or auth.uid() is null then raise exception 'Commission record unavailable' using errcode='42501'; end if;
  if private.active_staff_role()='owner' then
    if not coalesce(private.can_manage_finance_branch(branch,false),false) then raise exception 'Owner finance scope required' using errcode='42501'; end if;
  elsif p_staff<>auth.uid() or not private.can_access_branch(branch) then
    raise exception 'Own branch commission only' using errcode='42501';
  end if;
  return coalesce((select sum(r.amount) from private.customer_booking_commission_reversals r
    where r.order_id=p_order and r.staff_id=p_staff),0);
end $$;
revoke all on function private.booking_commission_reversed(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function private.booking_commission_reversed(uuid,uuid) to authenticated;

-- Net the immutable refund facts from payouts and payroll without erasing the
-- earned snapshot. If an owner already paid more than the revised net, expose a
-- recovery due instead of allowing another payout.
create or replace function private.owner_commission_payout_context(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); zone_name text; result jsonb; can_record boolean;
begin
  if actor is null or p_branch is null or p_from is null or p_to is null
     or p_to<p_from or p_to-p_from>366
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Commission report access or date range is invalid' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  can_record:=private.active_staff_role()='owner';
  select coalesce(jsonb_agg(to_jsonb(q) order by q.full_name),'[]'::jsonb) into result from (
    select s.user_id staff_id,s.full_name,
      coalesce(sum(c.amount-coalesce((select sum(r.amount) from private.customer_booking_commission_reversals r where r.order_id=c.order_id and r.staff_id=c.staff_id),0)),0) commission_earned,
      coalesce(sum(c.amount),0) commission_gross,
      coalesce(sum((select sum(r.amount) from private.customer_booking_commission_reversals r where r.order_id=c.order_id and r.staff_id=c.staff_id)),0) commission_reversed,
      count(distinct coalesce(w.booking_id,o.booking_id)) cars_serviced,
      count(distinct e.order_id) completed_services,
      coalesce((select sum(p.amount) from private.owner_commission_payouts p where p.branch_id=p_branch and p.staff_id=s.user_id and p.period_from=p_from and p.period_to=p_to),0) commission_paid,
      greatest(coalesce(sum(c.amount-coalesce((select sum(r.amount) from private.customer_booking_commission_reversals r where r.order_id=c.order_id and r.staff_id=c.staff_id),0)),0)-coalesce((select sum(p.amount) from private.owner_commission_payouts p where p.branch_id=p_branch and p.staff_id=s.user_id and p.period_from=p_from and p.period_to=p_to),0),0) commission_remaining,
      greatest(coalesce((select sum(p.amount) from private.owner_commission_payouts p where p.branch_id=p_branch and p.staff_id=s.user_id and p.period_from=p_from and p.period_to=p_to),0)-coalesce(sum(c.amount-coalesce((select sum(r.amount) from private.customer_booking_commission_reversals r where r.order_id=c.order_id and r.staff_id=c.staff_id),0)),0),0) commission_recovery_due,
      can_record can_record_payout,'owner_recorded_payout_ledger'::text payment_basis
    from private.cashier_service_earnings e join private.cashier_service_commissions c using(order_id,staff_id)
    join public.staff_profiles s on s.user_id=c.staff_id
    left join public.business_orders o on o.order_id=e.order_id
    left join lateral (select min(x.booking_id::text)::uuid booking_id from private.cashier_service_worklines x where x.order_id=e.order_id and x.branch_id=p_branch) w on true
    where private.cashier_commission_source_branch(e.order_id)=p_branch
      and e.earned_at>=p_from::timestamp at time zone zone_name
      and e.earned_at<(p_to+1)::timestamp at time zone zone_name and s.is_active
    group by s.user_id,s.full_name
  ) q;
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,
    'can_record_payout',can_record,'commissions',coalesce(result,'[]'::jsonb),
    'commission_review_holds',coalesce((select jsonb_agg(jsonb_build_object('order_id',h.order_id,'invoice_id',h.invoice_id,'reason',h.reason,'created_at',h.created_at) order by h.created_at)
      from private.customer_booking_commission_holds h where h.branch_id=p_branch
       and h.created_at>=p_from::timestamp at time zone zone_name and h.created_at<(p_to+1)::timestamp at time zone zone_name),'[]'::jsonb));
end $$;

do $$
declare definition text; old_fragment text; new_fragment text;
begin
  definition:=pg_get_functiondef('private.owner_record_commission_payout(uuid,uuid,uuid,date,date,numeric,text,text,text)'::regprocedure);
  old_fragment:=$old$select coalesce(sum(c.amount),0) into earned$old$;
  new_fragment:=$new$select coalesce(sum(c.amount-coalesce((select sum(r.amount) from private.customer_booking_commission_reversals r where r.order_id=c.order_id and r.staff_id=c.staff_id),0)),0) into earned$new$;
  if position(old_fragment in definition)=0 then raise exception 'Commission payout cap changed; review reversal integration'; end if;
  execute replace(definition,old_fragment,new_fragment);

  definition:=pg_get_functiondef('private.cashier_payroll_commission_lines(uuid,timestamptz,timestamptz)'::regprocedure);
  old_fragment:=$old$'commission',c.amount,'earned_at',x.earned_at,$old$;
  new_fragment:=$new$'commission_gross',c.amount,'commission_reversed',private.booking_commission_reversed(c.order_id,c.staff_id),
    'commission',greatest(c.amount-private.booking_commission_reversed(c.order_id,c.staff_id),0),'earned_at',x.earned_at,$new$;
  if position(old_fragment in definition)=0 then raise exception 'Payroll commission presentation changed; review reversal integration'; end if;
  execute replace(definition,old_fragment,new_fragment);

  definition:=pg_get_functiondef('private.hr_completed_service_activity(timestamptz,timestamptz,uuid)'::regprocedure);
  old_fragment:=$old$max(c.amount) commission,$old$;
  new_fragment:=$new$max(c.amount) commission_gross,
        max(private.booking_commission_reversed(e.order_id,e.staff_id)) commission_reversed,
        max(greatest(c.amount-private.booking_commission_reversed(e.order_id,e.staff_id),0)) commission,$new$;
  if position(old_fragment in definition)=0 then raise exception 'Employee activity commission presentation changed; review reversal integration'; end if;
  execute replace(definition,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
