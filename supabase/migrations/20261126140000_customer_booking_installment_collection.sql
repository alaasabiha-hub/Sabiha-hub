begin;

-- Allow the existing, unchanged app-booking invoice to use the canonical
-- cashier installment ledger. This never reprices or replaces the booking,
-- order, or invoice and never creates a second sale.
create function private.customer_booking_installment_branch(p_invoice text)
returns uuid language sql stable security definer set search_path=pg_catalog as $$
  select b.branch_id
  from public.business_invoices i
  join public.business_orders o on o.order_id=i.order_id
  join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
  where i.invoice_id=p_invoice
    and i.invoice_id='BOOKING-'||b.id::text
    and i.created_by='customer_booking'
    and i.order_id=o.order_id and o.order_type='service'
    and o.created_by='customer_booking'
    and i.sale_type='service' and i.status='active'
    and i.reward_snapshot is null and coalesce(i.discount,0)=0 and i.total>0
    and (select count(*) from public.business_orders x where x.booking_id=b.id and x.order_type='service')=1
    and (select count(*) from public.business_invoices x where x.order_id=o.order_id and x.status<>'void')=1
$$;
revoke all on function private.customer_booking_installment_branch(text)
  from public,anon,authenticated,service_role;

create or replace function private.record_cashier_installment(
  p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,
  p_cash_tendered numeric,p_terminal text,p_reference text,p_verified boolean,p_language text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; i public.business_invoices; s public.business_cashier_shifts;
  actor uuid; branch uuid; original_booking boolean; prior private.cashier_invoice_payment_parts;
  payload jsonb; due numeric; cash_total numeric; card_total numeric; collected numeric; remaining numeric;
  returned_cash numeric:=0; returned_card numeric:=0;
  sale_method text; sale_payment uuid; result jsonb; next_cash numeric; next_card numeric;
  terminal_evidence private.cashier_invoice_payment_parts;
begin
  select * into p from private.cashier_invoice_postings where invoice_id=p_invoice;
  original_booking:=not found;
  if original_booking then
    branch:=private.customer_booking_installment_branch(p_invoice);
    if branch is null then raise exception 'Cashier invoice or canonical original booking invoice required' using errcode='42501'; end if;
  else
    branch:=p.branch_id;
  end if;
  actor:=private.cashier_cart_actor(branch);
  if original_booking and private.active_staff_role() is distinct from 'owner' and not exists(
    select 1 from public.staff_profiles x where x.user_id=actor and x.is_active
      and coalesce((x.permissions->>'booking_management')::boolean,false)) then
    raise exception 'Explicit booking-management permission required for original booking collection' using errcode='42501';
  end if;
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
  if s.branch_id<>branch or (s.cashier_id<>actor and private.active_staff_role() not in ('owner','manager'))
    or s.status<>'open' then raise exception 'Authorized open branch shift required' using errcode='42501'; end if;
  select * into strict i from public.business_invoices where invoice_id=p_invoice for update;
  if i.branch_id<>branch or i.status<>'active' then raise exception 'Active invoice in the current branch required' using errcode='55000'; end if;
  if exists(select 1 from public.business_payment_events where invoice_id=p_invoice and event_type='sale') then
    raise exception 'Invoice is already settled; refresh before another collection' using errcode='40001';
  end if;
  if original_booking and (private.customer_booking_installment_branch(p_invoice) is distinct from branch
      or i.reward_snapshot is not null or i.total<=0 or coalesce(i.discount,0)<>0) then
    raise exception 'Original booking amount or identity changed; refresh and use the reviewed route' using errcode='55000';
  end if;
  if p_method='card_terminal' and not coalesce((select manual_enabled from private.card_terminal_runtime where singleton),false) then
    raise exception 'Terminal activation requires merchant approval' using errcode='55000';
  end if;
  due:=private.cashier_invoice_payable(p_invoice);
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_total,card_total from private.cashier_invoice_payment_parts where invoice_id=p_invoice;
  select coalesce(sum(e.amount) filter(where e.method='cash'),0),
    coalesce(sum(e.amount) filter(where e.method='card_terminal'),0)
    into returned_cash,returned_card from public.business_payment_events e
    where e.invoice_id=p_invoice and e.event_type='collection_refund';
  cash_total:=cash_total-returned_cash;
  card_total:=card_total-returned_card;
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
    'settlement_payment_id',case when remaining=p_amount then p_request else null end,
    'booking_invoice_reused',original_booking);
  insert into private.cashier_invoice_payment_parts(request_id,invoice_id,shift_id,branch_id,actor_id,method,amount,
    cash_tendered,change_amount,terminal_id,terminal_reference,payload,result,creator_xid)
  values(p_request,p_invoice,p_shift,branch,actor,p_method,p_amount,
    case when p_method='cash' then p_cash_tendered else 0 end,
    case when p_method='cash' then p_cash_tendered-p_amount else 0 end,
    p_terminal,p_reference,payload,result,txid_current());
  cash_total:=next_cash; card_total:=next_card; collected:=cash_total+card_total;
  if collected=due then
    sale_method:=case when cash_total>0 and card_total>0 then 'mixed' when cash_total>0 then 'cash' else 'card_terminal' end;
    sale_payment:=p_request;
    if card_total>0 then
      select * into strict terminal_evidence from private.cashier_invoice_payment_parts
        where invoice_id=p_invoice and method='card_terminal';
      insert into private.card_terminal_confirmations(request_id,payment_id,invoice_id,shift_id,branch_id,actor_id,
        terminal_id,reference,amount,credit_version,attestation_language,created_at,creator_xid)
      values(p_request,p_request,p_invoice,p_shift,branch,actor,terminal_evidence.terminal_id,
        terminal_evidence.terminal_reference,card_total,private.cashier_unpaid_credit_version(p_invoice),
        terminal_evidence.payload->>'language',clock_timestamp(),txid_current());
    end if;
    insert into public.business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id)
      values(sale_payment,p_shift,p_invoice,'sale',sale_method,due,actor);
    update public.business_invoices set payment_method=sale_method where invoice_id=p_invoice;
    result:=result||jsonb_build_object('payment_status','paid','sale_recorded',true,'settlement_payment_id',sale_payment);
  end if;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
  values(actor::text,actor,'cashier_installment_collected','business_invoices',p_invoice,branch,
    jsonb_build_object('payment_id',p_request,'method',p_method,'amount',p_amount,'collected',collected,'remaining',due-collected,'settled',collected=due,'original_booking_invoice',original_booking));
  return result;
end$$;

-- Keep the public replay audit on its established boundary while allowing the
-- wrapper to resolve only the canonical original booking invoice as an added
-- source. It cannot select or charge an arbitrary legacy invoice.
create or replace function public.record_cashier_installment(
  p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,
  p_cash_tendered numeric default 0,p_terminal text default null,p_reference text default null,
  p_verified boolean default false,p_language text default null
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare branch uuid; actor uuid; result jsonb; part private.cashier_invoice_payment_parts;
begin
  select p.branch_id into branch from private.cashier_invoice_postings p where p.invoice_id=p_invoice;
  if not found then branch:=private.customer_booking_installment_branch(p_invoice); end if;
  if branch is null then raise exception 'Cashier invoice or canonical original booking invoice required' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(branch);
  result:=private.record_cashier_installment(p_request,p_shift,p_invoice,p_method,p_amount,
    p_cash_tendered,p_terminal,p_reference,p_verified,p_language);
  select * into part from private.cashier_invoice_payment_parts where request_id=p_request;
  if found and part.creator_xid<>txid_current() then
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
      values(actor::text,actor,'cashier_payment_duplicate_attempt','business_invoices',p_invoice,branch,
        jsonb_build_object('request_id',p_request,'amount',p_amount,'method',p_method,'authorization_result','accepted_idempotent_replay'),
        'Exact payment request replay; it may be a benign network retry.');
  end if;
  return result;
end$$;
revoke all on function public.record_cashier_installment(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text)
  from public,anon,service_role;
grant execute on function public.record_cashier_installment(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text)
  to authenticated;

create or replace function private.guard_cashier_installment_settlement()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare due numeric; cash_sum numeric; card_sum numeric; last_part private.cashier_invoice_payment_parts;
  branch uuid; original_booking boolean; returned_cash numeric:=0; returned_card numeric:=0;
begin
  if new.event_type<>'sale' then return new; end if;
  select * into last_part from private.cashier_invoice_payment_parts where request_id=new.payment_id;
  if not found then
    if exists(select 1 from private.cashier_invoice_payment_parts where invoice_id=new.invoice_id) then
      raise exception 'Installment-backed invoice must settle through its exact final installment' using errcode='42501';
    end if;
    return new;
  end if;
  select branch_id into branch from private.cashier_invoice_postings where invoice_id=new.invoice_id;
  original_booking:=not found;
  if original_booking then branch:=private.customer_booking_installment_branch(new.invoice_id); end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_sum,card_sum from private.cashier_invoice_payment_parts where invoice_id=new.invoice_id;
  select coalesce(sum(e.amount) filter(where e.method='cash'),0),
    coalesce(sum(e.amount) filter(where e.method='card_terminal'),0)
    into returned_cash,returned_card from public.business_payment_events e
    where e.invoice_id=new.invoice_id and e.event_type='collection_refund';
  cash_sum:=cash_sum-returned_cash;
  card_sum:=card_sum-returned_card;
  due:=private.cashier_invoice_payable(new.invoice_id);
  if branch is null or last_part.creator_xid<>txid_current() or last_part.actor_id<>auth.uid()
    or last_part.shift_id<>new.shift_id or last_part.branch_id<>branch
    or (original_booking and not exists(select 1 from public.staff_profiles x where x.user_id=auth.uid() and x.is_active
      and (x.role='owner' or coalesce((x.permissions->>'booking_management')::boolean,false))))
    or cash_sum+card_sum<>due or new.amount<>due
    or new.method is distinct from (case when cash_sum>0 and card_sum>0 then 'mixed' when cash_sum>0 then 'cash' else 'card_terminal' end)
    or (card_sum>0 and not exists(select 1 from private.card_terminal_confirmations c where c.payment_id=new.payment_id
      and c.invoice_id=new.invoice_id and c.shift_id=new.shift_id and c.actor_id=auth.uid()
      and c.creator_xid=txid_current() and c.amount=card_sum)) then
    raise exception 'Exact confirmed installment settlement required' using errcode='42501';
  end if;
  return new;
end$$;

-- The settlement trigger below also rejects the legacy one-shot sale endpoint
-- after any installment exists, unless its exact final installment is the
-- current transaction witness.

-- Prevent cancelling/voiding an original booking while any collected tender
-- remains unreturned. Installment return RPCs are still restricted to reviewed
-- cashier invoices until a dedicated original-booking refund adapter is added.
create function private.guard_customer_booking_installment_cancel()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare invoice text; total_collected numeric; total_returned numeric;
begin
  if old.status is distinct from new.status and new.status='cancelled'
    and old.created_by='customer_booking' and old.booking_id is not null then
    select i.invoice_id into invoice from public.business_invoices i
      where i.order_id=old.order_id and i.invoice_id='BOOKING-'||old.booking_id::text;
    if invoice is not null then
      select coalesce(sum(amount),0) into total_collected from private.cashier_invoice_payment_parts where invoice_id=invoice;
      select coalesce(sum(amount),0) into total_returned from public.business_payment_events where invoice_id=invoice and event_type='collection_refund';
      if total_returned<total_collected then raise exception 'Return collected booking installments before cancellation' using errcode='55000'; end if;
    end if;
  end if;
  return new;
end$$;
revoke all on function private.guard_customer_booking_installment_cancel() from public,anon,authenticated,service_role;
create trigger guard_customer_booking_installment_cancel before update of status on public.business_orders
  for each row execute function private.guard_customer_booking_installment_cancel();

create function private.guard_customer_booking_installment_invoice_status()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare total_collected numeric; total_returned numeric;
begin
  if old.status='active' and new.status in('void','refunded')
    and old.created_by='customer_booking' and old.reward_snapshot is null then
    select coalesce(sum(amount),0) into total_collected from private.cashier_invoice_payment_parts where invoice_id=old.invoice_id;
    select coalesce(sum(amount),0) into total_returned from public.business_payment_events where invoice_id=old.invoice_id and event_type='collection_refund';
    if total_returned<total_collected then raise exception 'Return collected booking installments before voiding invoice' using errcode='55000'; end if;
  end if;
  return new;
end$$;
revoke all on function private.guard_customer_booking_installment_invoice_status() from public,anon,authenticated,service_role;
create trigger guard_customer_booking_installment_invoice_status before update of status on public.business_invoices
  for each row execute function private.guard_customer_booking_installment_invoice_status();

-- Add immutable current balances to the already branch/permission-scoped queue.
create or replace function private.list_cashier_existing_bookings(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); role_name text:=private.active_staff_role(); can_manage boolean:=false; result jsonb; more boolean;
begin
  if actor is null or p_branch is null or not coalesce(private.can_access_branch(p_branch),false)
     or not coalesce(private.can_cashier_branch(p_branch),false) then
    raise exception 'Scoped cashier branch access required' using errcode='42501';
  end if;
  select role_name='owner' or (coalesce((s.permissions->>'booking_management')::boolean,false)
    and (role_name='manager' or (role_name='employee' and coalesce((s.permissions->>'cashier')::boolean,false))))
    into can_manage from public.staff_profiles s where s.user_id=actor and s.is_active;
  if not coalesce(can_manage,false) then raise exception 'Cashier booking-management permission required' using errcode='42501'; end if;
  with eligible as (
    select b.id booking_id,o.order_id,i.invoice_id,b.booking_date,b.booking_time,b.status booking_status,
      o.status work_status,b.service_name,b.branch_id,b.customer_id,c.full_name customer_name,c.phone customer_phone,
      b.vehicle_id,v.plate_number,b.assigned_staff_ids,
      coalesce((select jsonb_agg(distinct s.full_name order by s.full_name) from unnest(coalesce(b.assigned_staff_ids,'{}'::uuid[])) assigned(staff_id)
        join public.staff_profiles s on s.user_id=assigned.staff_id and s.is_active where nullif(trim(s.full_name),'') is not null),'[]'::jsonb) assigned_staff_names,
      coalesce(i.total,0) invoice_total,(i.reward_snapshot is not null) reward_covered,
      exists(select 1 from public.business_payment_events p where p.invoice_id=i.invoice_id and p.event_type='sale') paid,
      coalesce((select sum(x.amount) from private.cashier_invoice_payment_parts x where x.invoice_id=i.invoice_id),0) collected_amount,
      greatest(i.total-coalesce((select sum(x.amount) from private.cashier_invoice_payment_parts x where x.invoice_id=i.invoice_id),0),0) remaining_amount
    from public.bookings b join public.business_orders o on o.booking_id=b.id and o.order_type='service' and o.branch_id=b.branch_id
    join public.business_invoices i on i.order_id=o.order_id and i.branch_id=b.branch_id
    left join public.customers c on c.id=b.customer_id left join public.vehicles v on v.id=b.vehicle_id and v.customer_id=b.customer_id
    where b.branch_id=p_branch and b.status in('confirmed','in_progress') and o.status in('received','in_progress','quality_check','completed')
      and o.created_by='customer_booking' and i.invoice_id='BOOKING-'||b.id::text
      and (select count(*) from public.business_orders pair where pair.booking_id=b.id and pair.order_type='service')=1
      and not exists(select 1 from public.business_orders extra where extra.booking_id=b.id and extra.order_type='service' and extra.order_id<>o.order_id)
      and i.status='active' and not exists(select 1 from public.business_payment_events p where p.invoice_id=i.invoice_id and p.event_type='refund')
    order by b.booking_date,b.booking_time,b.id limit 101
  )
  select coalesce(jsonb_agg(jsonb_build_object('booking_id',booking_id,'order_id',order_id,'invoice_id',invoice_id,
    'booking_date',booking_date,'booking_time',booking_time,'booking_status',booking_status,'work_status',work_status,
    'service_name',service_name,'branch_id',branch_id,'customer_id',customer_id,'customer_name',customer_name,
    'customer_phone',customer_phone,'vehicle_id',vehicle_id,'plate_number',plate_number,'assigned_staff_ids',assigned_staff_ids,
    'assigned_staff_names',assigned_staff_names,'invoice_total',invoice_total,'reward_covered',reward_covered,'paid',paid,
    'collected_amount',collected_amount,'remaining_amount',remaining_amount)
    order by booking_date,booking_time,booking_id) filter(where rn<=100),'[]'::jsonb),coalesce(bool_or(rn>100),false)
    into result,more from (select eligible.*,row_number() over(order by booking_date,booking_time,booking_id) rn from eligible) page;
  return jsonb_build_object('branch_id',p_branch,'items',result,'more_available',more,
    'open_shifts',(select coalesce(jsonb_agg(jsonb_build_object('id',s.shift_id,'opened_at',s.opened_at) order by s.opened_at),'[]'::jsonb)
      from public.business_cashier_shifts s where s.branch_id=p_branch and s.status='open'
        and (s.cashier_id=actor or role_name in('owner','manager'))),'scope','explicit_cashier_booking_management');
end$$;

commit;
