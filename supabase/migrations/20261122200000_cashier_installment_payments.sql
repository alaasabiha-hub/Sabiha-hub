begin;

-- Canonical cashier installment ledger. One invoice still has one canonical
-- sale event; these immutable rows record each confirmed tender separately.
create table private.cashier_invoice_payment_parts (
  request_id uuid primary key,
  invoice_id text not null references public.business_invoices(invoice_id),
  shift_id uuid not null references public.business_cashier_shifts(shift_id),
  branch_id uuid not null references public.business_branches(branch_id),
  actor_id uuid not null references auth.users(id),
  method text not null check (method in ('cash','card_terminal')),
  amount numeric(12,2) not null check (amount > 0),
  cash_tendered numeric(12,2) not null default 0 check (cash_tendered >= 0),
  change_amount numeric(12,2) not null default 0 check (change_amount >= 0),
  terminal_id text,
  terminal_reference text,
  payload jsonb not null,
  result jsonb not null,
  creator_xid bigint not null,
  created_at timestamptz not null default clock_timestamp(),
  check (round(amount,2)=amount and round(cash_tendered,2)=cash_tendered and round(change_amount,2)=change_amount),
  check (method<>'cash' or (cash_tendered>=amount and change_amount=cash_tendered-amount and terminal_id is null and terminal_reference is null)),
  check (method<>'card_terminal' or (cash_tendered=0 and change_amount=0 and terminal_id is not null and terminal_reference is not null))
);
create index cashier_invoice_payment_parts_invoice on private.cashier_invoice_payment_parts(invoice_id,created_at,request_id);
create index cashier_invoice_payment_parts_shift on private.cashier_invoice_payment_parts(shift_id,created_at,method);
create unique index cashier_invoice_payment_parts_terminal_reference
  on private.cashier_invoice_payment_parts(branch_id,terminal_id,terminal_reference)
  where method='card_terminal';
alter table private.cashier_invoice_payment_parts enable row level security;
revoke all on private.cashier_invoice_payment_parts from public,anon,authenticated,service_role;
create trigger immutable_cashier_invoice_payment_part before update or delete
  on private.cashier_invoice_payment_parts for each row execute function private.immutable_loyalty_policy();

alter table public.business_payment_events drop constraint business_payment_events_method_check;
alter table public.business_payment_events add constraint business_payment_events_method_check
  check(method in ('cash','electronic','card_terminal','mixed'));

create function private.record_cashier_installment(
  p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,
  p_cash_tendered numeric,p_terminal text,p_reference text,p_verified boolean,p_language text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; i public.business_invoices; s public.business_cashier_shifts;
  actor uuid; prior private.cashier_invoice_payment_parts; payload jsonb; due numeric;
  cash_total numeric; card_total numeric; collected numeric; remaining numeric;
  sale_method text; sale_payment uuid; result jsonb; next_cash numeric; next_card numeric;
  terminal_evidence private.cashier_invoice_payment_parts;
begin
  select * into p from private.cashier_invoice_postings where invoice_id=p_invoice;
  if not found then raise exception 'Cashier invoice required' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(p.branch_id);
  if p_request is null or p_shift is null or p_method not in ('cash','card_terminal')
    or p_amount is null or p_amount<=0 or p_amount::text in ('NaN','Infinity','-Infinity')
    or round(p_amount,2)<>p_amount then
    raise exception 'Valid installment and method required' using errcode='22023';
  end if;
  if p_method='cash' then
    if p_cash_tendered is null or p_cash_tendered<p_amount or round(p_cash_tendered,2)<>p_cash_tendered
      or p_verified is not false or p_terminal is not null or p_reference is not null then
      raise exception 'Exact cash tender evidence required' using errcode='22023';
    end if;
  elsif p_cash_tendered is distinct from 0::numeric or p_verified is distinct from true
    or p_language not in ('ar','en') or p_language is null
    or coalesce(p_terminal,'') !~ '^[A-Za-z0-9_-]{2,60}$'
    or coalesce(p_reference,'') !~ '^[A-Za-z0-9._-]{4,80}$'
    or p_reference ~ '[0-9]{12}' then
    raise exception 'Verified external terminal receipt required; never submit card data' using errcode='22023';
  end if;
  payload:=jsonb_build_object('shift',p_shift,'invoice',p_invoice,'method',p_method,'amount',p_amount,
    'cash_tendered',coalesce(p_cash_tendered,0),'terminal',p_terminal,'reference',p_reference,
    'verified',coalesce(p_verified,false),'language',p_language);
  perform pg_advisory_xact_lock(hashtextextended('cashier-installment-request:'||p_request,0));
  select * into prior from private.cashier_invoice_payment_parts where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.payload<>payload then
      raise exception 'Installment request was already used with different details' using errcode='22023';
    end if;
    return prior.result;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-installment-invoice:'||p_invoice,0));
  select * into strict s from public.business_cashier_shifts where shift_id=p_shift for update;
  if s.branch_id<>p.branch_id or (s.cashier_id<>actor and private.active_staff_role() not in ('owner','manager'))
    or s.status<>'open' then raise exception 'Authorized open branch shift required' using errcode='42501'; end if;
  select * into strict i from public.business_invoices where invoice_id=p_invoice for update;
  if i.branch_id<>p.branch_id or i.status<>'active' then raise exception 'Active invoice in the current branch required' using errcode='55000'; end if;
  if exists(select 1 from public.business_payment_events where invoice_id=p_invoice and event_type='sale') then
    raise exception 'Invoice is already settled; refresh before another collection' using errcode='40001';
  end if;
  if p_method='card_terminal' and not coalesce((select manual_enabled from private.card_terminal_runtime where singleton),false) then
    raise exception 'Terminal activation requires merchant approval' using errcode='55000';
  end if;
  due:=private.cashier_invoice_payable(p_invoice);
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_total,card_total from private.cashier_invoice_payment_parts where invoice_id=p_invoice;
  collected:=cash_total+card_total;
  remaining:=round(due-collected,2);
  if due<=0 or p_amount>remaining then raise exception 'Installment exceeds the current balance' using errcode='22023'; end if;
  if p_method='card_terminal' and exists(select 1 from private.cashier_invoice_payment_parts
    where invoice_id=p_invoice and method='card_terminal') then
    raise exception 'Only one external card receipt may be attached to an invoice' using errcode='55000';
  end if;
  next_cash:=cash_total+case when p_method='cash' then p_amount else 0 end;
  next_card:=card_total+case when p_method='card_terminal' then p_amount else 0 end;

  result:=jsonb_build_object('payment_id',p_request,'invoice_id',p_invoice,'method',p_method,
    'amount',p_amount,'cash_tendered',case when p_method='cash' then p_cash_tendered else 0 end,
    'change_given',case when p_method='cash' then p_cash_tendered-p_amount else 0 end,
    'previously_collected',collected,'collected_amount',collected+p_amount,
    'remaining_amount',remaining-p_amount,'payment_status',case when remaining=p_amount then 'paid' else 'partially_paid' end,
    'sale_recorded',remaining=p_amount,'payment_gateway_invoked',false,
    'cash_collection_recorded',p_method='cash','external_card_receipt_attested',p_method='card_terminal',
    'method_summary',jsonb_build_object('cash',next_cash,'card',next_card),
    'settlement_payment_id',case when remaining=p_amount then p_request else null end);
  insert into private.cashier_invoice_payment_parts(request_id,invoice_id,shift_id,branch_id,actor_id,method,amount,
    cash_tendered,change_amount,terminal_id,terminal_reference,payload,result,creator_xid)
  values(p_request,p_invoice,p_shift,p.branch_id,actor,p_method,p_amount,
    case when p_method='cash' then p_cash_tendered else 0 end,
    case when p_method='cash' then p_cash_tendered-p_amount else 0 end,
    p_terminal,p_reference,payload,result,txid_current());

  cash_total:=next_cash;
  card_total:=next_card;
  collected:=cash_total+card_total;
  if collected=due then
    sale_method:=case when cash_total>0 and card_total>0 then 'mixed' when cash_total>0 then 'cash' else 'card_terminal' end;
    sale_payment:=p_request;
    if card_total>0 then
      -- This row is immutable evidence that the cashier checked the external
      -- terminal receipt. It contains no PAN, CVV, or gateway secret.
      select * into strict terminal_evidence from private.cashier_invoice_payment_parts
        where invoice_id=p_invoice and method='card_terminal';
      insert into private.card_terminal_confirmations(request_id,payment_id,invoice_id,shift_id,branch_id,actor_id,
        terminal_id,reference,amount,credit_version,attestation_language,created_at,creator_xid)
      values(p_request,p_request,p_invoice,p_shift,p.branch_id,actor,terminal_evidence.terminal_id,terminal_evidence.terminal_reference,
        card_total,
        private.cashier_unpaid_credit_version(p_invoice),terminal_evidence.payload->>'language',clock_timestamp(),txid_current());
    end if;
    insert into public.business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id)
      values(sale_payment,p_shift,p_invoice,'sale',sale_method,due,actor);
    update public.business_invoices set payment_method=sale_method where invoice_id=p_invoice;
    result:=result||jsonb_build_object('payment_status','paid','sale_recorded',true,
      'settlement_payment_id',sale_payment);
  end if;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
  values(actor::text,actor,'cashier_installment_collected','business_invoices',p_invoice,p.branch_id,
    jsonb_build_object('payment_id',p_request,'method',p_method,'amount',p_amount,'collected',collected,'remaining',due-collected,'settled',collected=due));
  return result;
end$$;

create function public.record_cashier_installment(
  p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,
  p_cash_tendered numeric default 0,p_terminal text default null,p_reference text default null,
  p_verified boolean default false,p_language text default null
) returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.record_cashier_installment($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
$$;
revoke all on function private.record_cashier_installment(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text),
  public.record_cashier_installment(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text) from public,anon,authenticated,service_role;
grant execute on function public.record_cashier_installment(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text) to authenticated;

create function private.guard_cashier_installment_settlement()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare due numeric; cash_sum numeric; card_sum numeric; last_part private.cashier_invoice_payment_parts;
begin
  if new.event_type<>'sale' or not exists(select 1 from private.cashier_invoice_postings where invoice_id=new.invoice_id)
    or not exists(select 1 from private.cashier_invoice_payment_parts where request_id=new.payment_id) then return new; end if;
  select * into last_part from private.cashier_invoice_payment_parts where request_id=new.payment_id;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_sum,card_sum from private.cashier_invoice_payment_parts where invoice_id=new.invoice_id;
  due:=private.cashier_invoice_payable(new.invoice_id);
  if last_part.creator_xid<>txid_current() or last_part.actor_id<>auth.uid() or last_part.shift_id<>new.shift_id
    or last_part.branch_id<>(select branch_id from private.cashier_invoice_postings where invoice_id=new.invoice_id)
    or cash_sum+card_sum<>due or new.amount<>due
    or new.method is distinct from (case when cash_sum>0 and card_sum>0 then 'mixed' when cash_sum>0 then 'cash' else 'card_terminal' end)
    or (card_sum>0 and not exists(select 1 from private.card_terminal_confirmations c where c.payment_id=new.payment_id
      and c.invoice_id=new.invoice_id and c.shift_id=new.shift_id and c.actor_id=auth.uid()
      and c.creator_xid=txid_current() and c.amount=card_sum)) then
    raise exception 'Exact confirmed installment settlement required' using errcode='42501';
  end if;
  return new;
end$$;
revoke all on function private.guard_cashier_installment_settlement() from public,anon,authenticated,service_role;
create trigger cashier_installment_settlement_guard before insert on public.business_payment_events
  for each row execute function private.guard_cashier_installment_settlement();

-- Extend the existing terminal evidence trigger: legacy one-shot receipts keep
-- their original proof; new mixed/partial checkouts require a complete ledger.
create or replace function private.guard_terminal_payment_evidence()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare due numeric; cash_sum numeric; card_sum numeric;
begin
  if new.event_type<>'sale' or new.method not in('card_terminal','mixed') then return new; end if;
  if exists(select 1 from private.card_terminal_confirmations c where c.payment_id=new.payment_id
    and c.invoice_id=new.invoice_id and c.shift_id=new.shift_id and c.actor_id=auth.uid()
    and c.creator_xid=txid_current() and c.amount=new.amount) then return new; end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_sum,card_sum from private.cashier_invoice_payment_parts where invoice_id=new.invoice_id;
  due:=private.cashier_invoice_payable(new.invoice_id);
  if new.method='card_terminal' and cash_sum=0 and card_sum=due and new.amount=due
    and exists(select 1 from private.cashier_invoice_payment_parts where request_id=new.payment_id and creator_xid=txid_current()) then return new; end if;
  if new.method='mixed' and cash_sum>0 and card_sum>0 and cash_sum+card_sum=due and new.amount=due
    and exists(select 1 from private.cashier_invoice_payment_parts where request_id=new.payment_id and creator_xid=txid_current()) then return new; end if;
  raise exception 'Exact terminal or installment proof required' using errcode='42501';
end$$;

-- Mixed-point redemptions commit only once, at the one full settlement event.
create or replace function private.commit_mixed_points_collection()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare r private.mixed_points_reservations; cash_sum numeric; card_sum numeric;
begin
  if new.event_type<>'sale' then return new; end if;
  select x.* into r from private.mixed_points_reservations x join private.mixed_points_invoice_bindings b
    on b.reservation_id=x.request_id where b.invoice_id=new.invoice_id;
  if not found then return new; end if;
  perform pg_advisory_xact_lock(hashtextextended('mixed-points-wallet-id:'||r.wallet_id,0));
  if not exists(select 1 from private.mixed_points_issue_authorizations a
      join private.mixed_points_invoice_bindings b on b.reservation_id=a.reservation_id
      join private.mixed_points_reservation_consents c on c.request_id=a.consent_id and c.reservation_id=a.reservation_id
      where a.reservation_id=r.request_id and b.invoice_id=new.invoice_id and a.actor_id=r.actor_id
        and c.fingerprint=r.fingerprint)
    or new.amount<>private.cashier_invoice_payable(new.invoice_id) then
    raise exception 'Trusted full collection required for points commitment' using errcode='55000';
  end if;
  if new.method='mixed' then
    select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
      into cash_sum,card_sum from private.cashier_invoice_payment_parts where invoice_id=new.invoice_id;
    if cash_sum<=0 or card_sum<=0 or cash_sum+card_sum<>new.amount then raise exception 'Verified mixed settlement required' using errcode='55000'; end if;
  elsif new.method not in('cash','card_terminal') or (new.method='card_terminal' and not exists(
    select 1 from private.card_terminal_confirmations c where c.payment_id=new.payment_id and c.invoice_id=new.invoice_id and c.amount=new.amount)) then
    raise exception 'Trusted full collection required for points commitment' using errcode='55000';
  end if;
  insert into private.mixed_points_spend_commits values(r.request_id,new.payment_id,clock_timestamp()) on conflict(reservation_id) do nothing;
  return new;
end$$;

-- Owner-facing reports continue using the established authorization and filters.
alter function private.admin_console_data(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)
  rename to admin_console_data_before_installments;
revoke all on function private.admin_console_data_before_installments(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)
  from public,anon,authenticated,service_role;
create function private.admin_console_data(p_from_local timestamp without time zone,p_to_local timestamp without time zone,
  p_branch uuid,p_employee uuid,p_service text,p_method text,p_search text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare report jsonb; parts jsonb; part_rows jsonb; amount numeric; b uuid[]; lo timestamptz; hi timestamptz;
begin
  report:=private.admin_console_data_before_installments(p_from_local,p_to_local,p_branch,p_employee,p_service,p_method,p_search);
  if report->>'financial' is distinct from 'true' then return report; end if;
  lo:=p_from_local at time zone 'Africa/Cairo'; hi:=p_to_local at time zone 'Africa/Cairo';
  select coalesce(array_agg(branch_id),array[]::uuid[]) into b from public.business_branches x
    where (p_branch is null or x.branch_id=p_branch) and (private.active_staff_role()='owner' or exists(
      select 1 from public.staff_branch_access a where a.user_id=auth.uid() and a.branch_id=x.branch_id));
  select coalesce(jsonb_agg(jsonb_build_object('payment_id',x.request_id,'invoice_id',x.invoice_id,
    'invoice_number',coalesce(i.display_number,i.invoice_id),'event_type','collection','method',x.method,
    'amount',x.amount,'cash_tendered',x.cash_tendered,'change_given',x.change_amount,
    'created_at',x.created_at,'actor_id',x.actor_id,'shift_id',x.shift_id) order by x.created_at,x.request_id),'[]'::jsonb),
    coalesce(sum(x.amount),0)
    into part_rows,amount
    from private.cashier_invoice_payment_parts x join public.business_invoices i using(invoice_id)
    join public.business_cashier_shifts s using(shift_id)
    where x.branch_id=any(b) and x.created_at>=lo and x.created_at<hi
      and (p_employee is null or x.actor_id=p_employee or (p_employee=any(coalesce((select assigned_staff_ids from public.business_orders where order_id=i.order_id),'{}'::uuid[]))))
      and (p_service is null or i.service_name=p_service or private.cashier_invoice_matches_service(x.invoice_id,p_service))
      and (p_method is null or x.method=case when p_method='electronic' then 'card_terminal' else p_method end)
      and (coalesce(p_search,'')='' or strpos(lower(x.invoice_id||' '||coalesce(i.display_number,'')),lower(p_search))>0);
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id',z.invoice_id,'collected',z.collected,
    'remaining',greatest(z.due-z.collected,0),'payment_status',case when z.collected=0 then 'unpaid' when z.collected<z.due then 'partially_paid' else 'paid' end)),'[]'::jsonb)
    into parts from (select invoice_id,private.cashier_invoice_payable(invoice_id) due,sum(amount) collected
      from private.cashier_invoice_payment_parts where branch_id=any(b) group by invoice_id) z;
  report:=report||jsonb_build_object('installment_collections',part_rows,'invoice_payment_balances',parts,
    'installment_collections_total',amount,
    'installment_payment_ledger','cashier_invoice_payment_parts',
    'installments_are_not_additional_sales',true);
  return report;
end$$;
grant execute on function private.admin_console_data(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text) to authenticated;
create or replace function public.get_admin_console(p_from_local timestamp without time zone,p_to_local timestamp without time zone,
  p_branch uuid default null,p_employee uuid default null,p_service text default null,p_method text default null,p_search text default '')
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.admin_console_data($1,$2,$3,$4,$5,$6,$7)
$$;
revoke all on function public.get_admin_console(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text) from public,anon;
grant execute on function public.get_admin_console(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text) to authenticated;

-- Add payment status and method breakdown to the authenticated cashier reader.
alter function private.get_cashier_checkout_state(uuid,uuid) rename to get_cashier_checkout_state_before_installments;
revoke all on function private.get_cashier_checkout_state_before_installments(uuid,uuid) from public,anon,authenticated,service_role;
create function private.get_cashier_checkout_state(p_branch uuid,p_draft uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare state jsonb; inv jsonb; v_invoice_id text; total_due numeric; cash_sum numeric; card_sum numeric; all_parts jsonb; sale public.business_payment_events; refunded numeric;
begin
  state:=private.get_cashier_checkout_state_before_installments(p_branch,p_draft);
  inv:=state->'invoice';
  if inv is null or inv->>'id' is null then return state; end if;
  v_invoice_id:=inv->>'id';
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0),
    coalesce(jsonb_agg(jsonb_build_object('payment_id',request_id,'method',method,'amount',amount,'cash_tendered',cash_tendered,
      'change_given',change_amount,'created_at',created_at) order by created_at,request_id),'[]'::jsonb)
    into cash_sum,card_sum,all_parts from private.cashier_invoice_payment_parts where cashier_invoice_payment_parts.invoice_id=v_invoice_id;
  total_due:=private.cashier_invoice_payable(v_invoice_id);
  select * into sale from public.business_payment_events where business_payment_events.invoice_id=v_invoice_id and event_type='sale';
  inv:=inv||jsonb_build_object('payment_parts',all_parts,'collected_amount',cash_sum+card_sum,
    'cash_collected',cash_sum,'card_collected',card_sum,'remaining_amount',greatest(total_due-cash_sum-card_sum,0));
  if sale.payment_id is not null then
    select coalesce(sum(amount),0) into refunded from public.business_payment_events where business_payment_events.invoice_id=v_invoice_id and event_type='refund';
    inv:=inv||jsonb_build_object('payment_status',case when inv->>'status'='void' then 'cancelled' when inv->>'status'='refunded' then 'refunded' when refunded>0 and refunded<sale.amount then 'partially_refunded' else 'paid' end,
      'payment_method',sale.method,'net_collected',sale.amount-refunded);
  elsif sale.payment_id is null and cash_sum+card_sum>0 then
    inv:=inv||jsonb_build_object('payment_status','partially_paid','net_collected',cash_sum+card_sum);
  end if;
  if cash_sum+card_sum>0 then
    state:=jsonb_set(state,'{work}',coalesce((select jsonb_agg(case when item->>'can_cancel_unpaid'='true'
      then item||jsonb_build_object('can_cancel_unpaid',false,'unpaid_cancellation_blocked_by_collected_payment',true) else item end)
      from jsonb_array_elements(coalesce(state->'work','[]'::jsonb)) item),'[]'::jsonb),false);
  end if;
  return jsonb_set(state,'{invoice}',inv,false);
end$$;
create or replace function public.get_cashier_checkout_state(p_branch uuid,p_draft uuid)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.get_cashier_checkout_state($1,$2)
$$;
revoke all on function private.get_cashier_checkout_state(uuid,uuid),public.get_cashier_checkout_state(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.get_cashier_checkout_state(uuid,uuid) to authenticated;

-- A partial cash deposit cannot be silently erased by a pending-service cancel.
create function private.guard_cancel_after_installment()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if new.status is distinct from old.status and new.status='cancelled' and exists(
    select 1 from private.cashier_service_worklines w join private.cashier_invoice_payment_parts p using(invoice_id)
    where w.order_id=new.order_id) then
    raise exception 'Collected installments must be refunded before cancellation' using errcode='55000';
  end if;
  return new;
end$$;
revoke all on function private.guard_cancel_after_installment() from public,anon,authenticated,service_role;
create trigger guard_cancel_after_installment before update of status on public.business_orders
  for each row execute function private.guard_cancel_after_installment();

-- A hosted receipt remains the existing public contract; append a truthful
-- allocation breakdown without changing its immutable invoice snapshot.
alter function private.invoice_document_data(uuid,boolean) rename to invoice_document_data_before_installments;
revoke all on function private.invoice_document_data_before_installments(uuid,boolean) from public,anon,authenticated,service_role;
create function private.invoice_document_data(p_token uuid,p_allow_revoked boolean)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare doc jsonb; invoice text; cash_sum numeric; card_sum numeric; tendered numeric; change_value numeric; parts jsonb;
begin
  doc:=private.invoice_document_data_before_installments(p_token,p_allow_revoked);
  invoice:=doc->>'invoice_id';
  if doc is null or invoice is null then return doc; end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0),
    coalesce(sum(cash_tendered),0),coalesce(sum(change_amount),0),
    coalesce(jsonb_agg(jsonb_build_object('payment_id',request_id,'method',method,'amount',amount,'cash_tendered',cash_tendered,
      'change_given',change_amount,'created_at',created_at) order by created_at,request_id),'[]'::jsonb)
    into cash_sum,card_sum,tendered,change_value,parts
    from private.cashier_invoice_payment_parts where invoice_id=invoice;
  if cash_sum+card_sum=0 then return doc; end if;
  return doc||jsonb_build_object('payment_breakdown',jsonb_build_object('cash',cash_sum,'card',card_sum,
    'tendered_cash',tendered,'change',change_value,'total_collected',cash_sum+card_sum,
    'remaining',greatest(private.cashier_invoice_payable(invoice)-cash_sum-card_sum,0),'parts',parts,
    'payment_status',case when cash_sum+card_sum>=private.cashier_invoice_payable(invoice) then 'paid' else 'partially_paid' end))
    ||jsonb_build_object('payment_status',case when cash_sum+card_sum>=private.cashier_invoice_payable(invoice) then 'paid' else 'partially_paid' end,
      'paid_amount',cash_sum+card_sum,
      'amount_outstanding',greatest(private.cashier_invoice_payable(invoice)-cash_sum-card_sum,0),
      'payment_parts',parts);
end$$;
revoke all on function private.invoice_document_data(uuid,boolean) from public,anon,authenticated,service_role;
create or replace function private.resolve_invoice_document(p_token uuid)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.invoice_document_data($1,false)
$$;

-- Keep cash reconciliation on collected amounts, never on customer change or
-- a single final invoice event that summarizes multiple tender parts.
alter function private.cashier_shift_totals(uuid) rename to cashier_shift_totals_before_installments;
revoke all on function private.cashier_shift_totals_before_installments(uuid) from public,anon,authenticated,service_role;
create function private.cashier_shift_totals(p_shift uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare base jsonb; s public.business_cashier_shifts; v_cash numeric; v_electronic numeric; v_terminal numeric;
  movements numeric; tendered numeric; change_value numeric; collected numeric; records bigint; missing bigint;
begin
  base:=private.cashier_shift_totals_before_installments(p_shift);
  select * into strict s from public.business_cashier_shifts where shift_id=p_shift;
  select coalesce(sum(case when e.event_type='sale' then e.amount else -e.amount end) filter(where e.method='cash'),0),
    coalesce(sum(case when e.event_type='sale' then e.amount else -e.amount end) filter(where e.method='electronic'),0),
    coalesce(sum(case when e.event_type='sale' then e.amount else -e.amount end) filter(where e.method='card_terminal'),0)
    into v_cash,v_electronic,v_terminal
    from public.business_payment_events e where e.shift_id=p_shift
      and not exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id);
  select v_cash+coalesce(sum(amount) filter(where method='cash'),0),
    v_electronic,
    v_terminal+coalesce(sum(amount) filter(where method='card_terminal'),0),
    coalesce(sum(cash_tendered),0),coalesce(sum(change_amount),0),coalesce(sum(amount) filter(where method='cash'),0),count(*)
    into v_cash,v_electronic,v_terminal,tendered,change_value,collected,records
    from private.cashier_invoice_payment_parts where shift_id=p_shift;
  select coalesce(sum(case when movement_type='deposit' then amount else -amount end),0)
    into movements from public.business_shift_cash_movements where shift_id=p_shift;
  select coalesce(sum(d.tendered_amount),0),coalesce(sum(d.change_amount),0),coalesce(sum(d.collected_amount),0),
    count(d.payment_id),count(*) filter(where e.event_type='sale' and e.method='cash' and d.payment_id is null
      and not exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id))
    into tendered,change_value,collected,records,missing
    from public.business_payment_events e left join private.cashier_cash_tender_details d using(payment_id)
    where e.shift_id=p_shift and not exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id);
  tendered:=tendered+coalesce((select sum(cash_tendered) from private.cashier_invoice_payment_parts where shift_id=p_shift),0);
  change_value:=change_value+coalesce((select sum(change_amount) from private.cashier_invoice_payment_parts where shift_id=p_shift),0);
  collected:=collected+coalesce((select sum(amount) from private.cashier_invoice_payment_parts where shift_id=p_shift and method='cash'),0);
  records:=records+coalesce((select count(*) from private.cashier_invoice_payment_parts where shift_id=p_shift and method='cash'),0);
  return base||jsonb_build_object('cash_payments_net',v_cash,'electronic_payments_net',v_electronic,
    'card_terminal_payments_net',v_terminal,'cash_movements_net',movements,'cash_tendered_total',tendered,
    'change_given_total',change_value,'cash_collected_tender_total',collected,'cash_tender_records',records,
    'cash_tender_missing_records',coalesce(missing,0),'expected_cash',s.opening_cash+v_cash+movements,
    'installment_cash_collected',(select coalesce(sum(amount),0) from private.cashier_invoice_payment_parts where shift_id=p_shift and method='cash'),
    'installment_card_collected',(select coalesce(sum(amount),0) from private.cashier_invoice_payment_parts where shift_id=p_shift and method='card_terminal'));
end$$;
create or replace function public.cashier_shift_totals(p_shift uuid)
returns jsonb language sql stable security definer set search_path=pg_catalog as $$select private.cashier_shift_totals($1)$$;
revoke all on function private.cashier_shift_totals(uuid),public.cashier_shift_totals(uuid) from public,anon,authenticated,service_role;
grant execute on function public.cashier_shift_totals(uuid) to authenticated;

-- Owner reports remain the security boundary for payment details. Add explicit
-- tender totals and expose balances per invoice without counting a second sale.
create or replace function private.admin_console_data(p_from_local timestamp without time zone,p_to_local timestamp without time zone,
  p_branch uuid,p_employee uuid,p_service text,p_method text,p_search text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare report jsonb; part_rows jsonb; balances jsonb; branch_scope uuid[]; lo timestamptz; hi timestamptz;
  cash_parts numeric; card_parts numeric; outstanding_parts numeric; partial_window numeric; partial_balance_collected numeric;
  partial_count bigint; summary jsonb; activity jsonb;
begin
  report:=private.admin_console_data_before_installments(p_from_local,p_to_local,p_branch,p_employee,p_service,p_method,p_search);
  if report->>'financial' is distinct from 'true' then return report; end if;
  lo:=p_from_local at time zone 'Africa/Cairo'; hi:=p_to_local at time zone 'Africa/Cairo';
  select coalesce(array_agg(b.branch_id),array[]::uuid[]) into branch_scope from public.business_branches b
    where (p_branch is null or b.branch_id=p_branch) and (private.active_staff_role()='owner' or exists(
      select 1 from public.staff_branch_access a where a.user_id=auth.uid() and a.branch_id=b.branch_id));
  select coalesce(jsonb_agg(jsonb_build_object('payment_id',x.request_id,'invoice_id',x.invoice_id,
    'invoice_number',coalesce(i.display_number,i.invoice_id),'event_type','collection','method',x.method,
    'amount',x.amount,'cash_tendered',x.cash_tendered,'change_given',x.change_amount,'created_at',x.created_at,
    'actor_id',x.actor_id,'shift_id',x.shift_id) order by x.created_at,x.request_id),'[]'::jsonb),
    coalesce(sum(x.amount) filter(where x.method='cash'),0),coalesce(sum(x.amount) filter(where x.method='card_terminal'),0)
    into part_rows,cash_parts,card_parts from private.cashier_invoice_payment_parts x
    join public.business_invoices i using(invoice_id) where x.branch_id=any(branch_scope) and x.created_at>=lo and x.created_at<hi
      and (p_employee is null or x.actor_id=p_employee)
      and (p_service is null or i.service_name=p_service or private.cashier_invoice_matches_service(x.invoice_id,p_service))
      and (p_method is null or x.method=case when p_method='electronic' then 'card_terminal' else p_method end)
      and (coalesce(p_search,'')='' or strpos(lower(x.invoice_id||' '||coalesce(i.display_number,'')),lower(p_search))>0);
  select coalesce(sum(x.amount),0),count(*) into partial_window,partial_count
    from private.cashier_invoice_payment_parts x join public.business_invoices i using(invoice_id)
    where x.branch_id=any(branch_scope) and x.created_at>=lo and x.created_at<hi
      and not exists(select 1 from public.business_payment_events e where e.invoice_id=x.invoice_id and e.event_type='sale')
      and (p_employee is null or x.actor_id=p_employee)
      and (p_service is null or i.service_name=p_service or private.cashier_invoice_matches_service(x.invoice_id,p_service))
      and (p_method is null or x.method=case when p_method='electronic' then 'card_terminal' else p_method end)
      and (coalesce(p_search,'')='' or strpos(lower(x.invoice_id||' '||coalesce(i.display_number,'')),lower(p_search))>0);
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id',q.invoice_id,'collected',q.collected,
    'remaining',greatest(q.due-q.collected,0),'payment_status',case when q.collected=0 then 'unpaid' when q.collected<q.due then 'partially_paid' else 'paid' end)),'[]'::jsonb),
    coalesce(sum(greatest(q.due-q.collected,0)) filter(where q.collected<q.due),0)
    into balances,outstanding_parts from (select x.invoice_id,private.cashier_invoice_payable(x.invoice_id) due,sum(x.amount) collected
      from private.cashier_invoice_payment_parts x where x.branch_id=any(branch_scope) group by x.invoice_id) q;
  select coalesce(sum(x.amount),0) into partial_balance_collected
    from private.cashier_invoice_payment_parts x
    join jsonb_to_recordset(coalesce(report->'invoices','[]'::jsonb)) inv(invoice_id text) using(invoice_id)
    where not exists(select 1 from public.business_payment_events e where e.invoice_id=x.invoice_id and e.event_type='sale');
  summary:=coalesce(report->'report','{}'::jsonb);
  activity:=coalesce(summary->'cash_activity','{}'::jsonb)||jsonb_build_object(
    'collections',coalesce((summary->'cash_activity'->>'collections')::numeric,0)+partial_window,
    'transaction_count',coalesce((summary->'cash_activity'->>'transaction_count')::bigint,0)+partial_count);
  summary:=summary||jsonb_build_object('cash_activity',activity,'installment_cash_collected',cash_parts,
    'installment_card_collected',card_parts,'installment_outstanding',outstanding_parts,
    'uncollected_recorded',greatest(0,coalesce((summary->>'uncollected_recorded')::numeric,0)-partial_balance_collected));
  report:=jsonb_set(report,'{report}',summary,false)||jsonb_build_object('installment_collections',part_rows,
    'invoice_payment_balances',balances,'installments_are_not_additional_sales',true);
  return report;
end$$;

-- Invalidate authorized owner dashboards immediately after a new tender part.
create function private.dispatch_installment_owner_sales_hint()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  begin
    perform realtime.send(jsonb_build_object('kind','sales_changed'),'sales_changed','owner-sales:'||new.branch_id::text,true);
    perform realtime.send(jsonb_build_object('kind','sales_changed'),'sales_changed','owner-sales:all',true);
  exception when others then null; end;
  return new;
end$$;
revoke all on function private.dispatch_installment_owner_sales_hint() from public,anon,authenticated,service_role;
create trigger owner_sales_hint_installment after insert on private.cashier_invoice_payment_parts
  for each row execute function private.dispatch_installment_owner_sales_hint();

notify pgrst,'reload schema';
commit;
