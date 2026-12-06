-- Reconcile the original booking installment route with the existing
-- append-only collection-return ledger. A prior return increases the remaining
-- amount without changing invoice face value or duplicating a sale event.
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
