begin;

-- A payment return made before an invoice is fully settled is a collection
-- reversal, not a sales refund. Keeping a distinct event type prevents it from
-- reducing revenue if the invoice is later settled.
alter table public.business_payment_events drop constraint business_payment_events_event_type_check;
alter table public.business_payment_events add constraint business_payment_events_event_type_check
  check(event_type in ('sale','refund','collection_refund'));

create table private.cashier_installment_refunds(
  request_id uuid primary key,
  invoice_id text not null references public.business_invoices(invoice_id),
  shift_id uuid not null references public.business_cashier_shifts(shift_id),
  branch_id uuid not null references public.business_branches(branch_id),
  actor_id uuid not null references auth.users(id),
  method text not null check(method in ('cash','card_terminal')),
  amount numeric(12,2) not null check(amount>0 and round(amount,2)=amount),
  reason text not null check(length(trim(reason)) between 5 and 500),
  payload jsonb not null,
  quote_hash text not null check(quote_hash ~ '^[0-9a-f]{64}$'),
  qa_simulation boolean not null default false,
  result jsonb not null,
  creator_xid bigint not null,
  created_at timestamptz not null default clock_timestamp()
);
create index cashier_installment_refunds_invoice on private.cashier_installment_refunds(invoice_id,created_at,request_id);
alter table private.cashier_installment_refunds enable row level security;
revoke all on private.cashier_installment_refunds from public,anon,authenticated,service_role;
create trigger immutable_cashier_installment_refund before update or delete on private.cashier_installment_refunds
  for each row execute function private.immutable_loyalty_policy();

create table private.cashier_installment_refund_policy(
  singleton boolean primary key default true check(singleton),
  qa_card_simulation_enabled boolean not null default false,
  updated_at timestamptz not null default clock_timestamp()
);
insert into private.cashier_installment_refund_policy(singleton,qa_card_simulation_enabled) values(true,false);
alter table private.cashier_installment_refund_policy enable row level security;
revoke all on private.cashier_installment_refund_policy from public,anon,authenticated,service_role;

create function private.preview_cashier_installment_refund(p_invoice text,p_method text,p_amount numeric)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; actor uuid; collected numeric; cash_available numeric; card_available numeric;
  returned_cash numeric; returned_card numeric; due numeric; quote jsonb;
begin
  select * into p from private.cashier_invoice_postings where invoice_id=p_invoice;
  if not found then raise exception 'Cashier invoice unavailable' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(p.branch_id);
  if private.active_staff_role() not in ('owner','manager') and not exists(
    select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true') then
    raise exception 'Explicit refund permission required' using errcode='42501';
  end if;
  if p_method not in ('cash','card_terminal') or p_amount is null or p_amount<=0 or round(p_amount,2)<>p_amount
    or p_amount::text in ('NaN','Infinity','-Infinity') then raise exception 'Valid refund amount and tender required' using errcode='22023'; end if;
  if exists(select 1 from public.business_payment_events where invoice_id=p_invoice and event_type='sale') then
    raise exception 'Settled invoices use the line-level sale refund workflow' using errcode='55000';
  end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_available,card_available from private.cashier_invoice_payment_parts where invoice_id=p_invoice;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into returned_cash,returned_card from public.business_payment_events where invoice_id=p_invoice and event_type='collection_refund';
  cash_available:=cash_available-returned_cash; card_available:=card_available-returned_card;
  if p_amount>(case when p_method='cash' then cash_available else card_available end) then
    raise exception 'Refund exceeds unreturned collected amount for this tender' using errcode='22023';
  end if;
  due:=private.cashier_invoice_payable(p_invoice);
  select jsonb_build_object('version','cashier_installment_refund_preview_v1','invoice',p_invoice,'branch',p.branch_id,
    'method',p_method,'amount',p_amount,'cash_available',cash_available,'card_available',card_available,
    'remaining_balance_before',greatest(due-cash_available-card_available,0),'remaining_balance_after',greatest(due-cash_available-card_available+p_amount,0)) into quote;
  return jsonb_build_object('quote_hash',encode(extensions.digest(quote::text,'sha256'),'hex'),'quote_only',true,
    'financial_event_created',false,'amount',p_amount,'method',p_method,'available',case when p_method='cash' then cash_available else card_available end,
    'remaining_balance_after',greatest(due-cash_available-card_available+p_amount,0));
end$$;
revoke all on function private.preview_cashier_installment_refund(text,text,numeric) from public,anon,authenticated,service_role;
grant execute on function private.preview_cashier_installment_refund(text,text,numeric) to authenticated;
create function public.preview_cashier_installment_refund(p_invoice text,p_method text,p_amount numeric)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.preview_cashier_installment_refund($1,$2,$3)$$;
revoke all on function public.preview_cashier_installment_refund(text,text,numeric) from public,anon;
grant execute on function public.preview_cashier_installment_refund(text,text,numeric) to authenticated;

create function private.confirm_cashier_installment_refund(p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,p_reason text,p_quote_hash text,p_qa_simulation boolean)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; prior private.cashier_installment_refunds; s public.business_cashier_shifts; i public.business_invoices;
  actor uuid; payload jsonb; preview jsonb; current_quote text; due numeric; cash_available numeric; card_available numeric;
  returned_cash numeric; returned_card numeric; payment_number bigint; result jsonb; qa_allowed boolean;
begin
  select * into p from private.cashier_invoice_postings where invoice_id=p_invoice;
  if not found then raise exception 'Cashier invoice unavailable' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(p.branch_id);
  if p_request is null or p_shift is null or p_method not in ('cash','card_terminal') or p_amount is null or p_amount<=0
    or round(p_amount,2)<>p_amount or length(trim(coalesce(p_reason,''))) not between 5 and 500
    or coalesce(p_quote_hash,'') !~ '^[0-9a-f]{64}$' then raise exception 'Valid refund request, amount and reason required' using errcode='22023'; end if;
  if p_method='card_terminal' then
    select coalesce(qa_card_simulation_enabled,false) into qa_allowed from private.cashier_installment_refund_policy where singleton;
    if p_qa_simulation is distinct from true or not coalesce(qa_allowed,false) then
      raise exception 'Card refund requires a provider-confirmed refund; QA simulation is disabled' using errcode='55000';
    end if;
  elsif p_qa_simulation is distinct from false then raise exception 'QA simulation is only valid for card tests' using errcode='22023'; end if;
  payload:=jsonb_build_object('shift',p_shift,'invoice',p_invoice,'method',p_method,'amount',p_amount,
    'reason',trim(p_reason),'quote_hash',p_quote_hash,'qa_simulation',p_qa_simulation);
  perform pg_advisory_xact_lock(hashtextextended('cashier-installment-refund-request:'||p_request,0));
  select * into prior from private.cashier_installment_refunds where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.payload<>payload then raise exception 'Refund request already used with different details' using errcode='22023'; end if;
    return prior.result;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-installment-refund-invoice:'||p_invoice,0));
  select * into strict s from public.business_cashier_shifts where shift_id=p_shift for update;
  if s.branch_id<>p.branch_id or (s.cashier_id<>actor and private.active_staff_role() not in ('owner','manager')) or s.status<>'open' then
    raise exception 'Authorized open branch shift required' using errcode='42501'; end if;
  select * into strict i from public.business_invoices where invoice_id=p_invoice for update;
  if i.branch_id<>p.branch_id or i.status<>'active' or exists(select 1 from public.business_payment_events where invoice_id=p_invoice and event_type='sale') then
    raise exception 'Active unsettled invoice required' using errcode='55000'; end if;
  if exists(select 1 from private.cashier_pin_branch_policy where branch_id=p.branch_id and pin_required) then
    perform private.cashier_require_pin_action(p.branch_id,'refunds');
  elsif private.active_staff_role() not in ('owner','manager') and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true') then
    raise exception 'Explicit refund permission required' using errcode='42501';
  end if;
  preview:=private.preview_cashier_installment_refund(p_invoice,p_method,p_amount);
  current_quote:=preview->>'quote_hash';
  if current_quote is distinct from p_quote_hash then raise exception 'Refund preview changed; review the updated amount' using errcode='40001'; end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_available,card_available from private.cashier_invoice_payment_parts where invoice_id=p_invoice;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into returned_cash,returned_card from public.business_payment_events where invoice_id=p_invoice and event_type='collection_refund';
  cash_available:=cash_available-returned_cash; card_available:=card_available-returned_card;
  if p_amount>(case when p_method='cash' then cash_available else card_available end) then raise exception 'Refund exceeds unreturned collected amount for this tender' using errcode='22023'; end if;
  due:=private.cashier_invoice_payable(p_invoice);
  payment_number:=nextval('private.cashier_refund_reference_seq');
  result:=jsonb_build_object('refund_id',p_request,'refund_number','SH-RFD-'||lpad(payment_number::text,greatest(6,length(payment_number::text)),'0'),
    'invoice_id',p_invoice,'amount',p_amount,'method',p_method,'currency','EGP','event_type','collection_refund',
    'qa_simulation',p_qa_simulation,'provider_status',case when p_method='card_terminal' then 'qa_simulated_success' else 'cash_return_recorded' end,
    'remaining_balance',greatest(due-(cash_available+card_available)+p_amount,0),'sales_refund',false);
  insert into private.cashier_installment_refunds(request_id,invoice_id,shift_id,branch_id,actor_id,method,amount,reason,payload,quote_hash,qa_simulation,result,creator_xid)
    values(p_request,p_invoice,p_shift,p.branch_id,actor,p_method,p_amount,trim(p_reason),payload,p_quote_hash,p_qa_simulation,result,txid_current());
  insert into public.business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id)
    values(p_request,p_shift,p_invoice,'collection_refund',p_method,p_amount,actor);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
    values(actor::text,actor,'cashier_installment_refund','business_invoices',p_invoice,p.branch_id,
      jsonb_build_object('refund_id',p_request,'method',p_method,'amount',p_amount,'remaining_balance',result->'remaining_balance','qa_simulation',p_qa_simulation),trim(p_reason));
  return result;
end$$;
revoke all on function private.confirm_cashier_installment_refund(uuid,uuid,text,text,numeric,text,text,boolean) from public,anon,authenticated,service_role;
grant execute on function private.confirm_cashier_installment_refund(uuid,uuid,text,text,numeric,text,text,boolean) to authenticated;
create function public.confirm_cashier_installment_refund(p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,p_reason text,p_quote_hash text,p_qa_simulation boolean default false)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.confirm_cashier_installment_refund($1,$2,$3,$4,$5,$6,$7,$8)$$;
revoke all on function public.confirm_cashier_installment_refund(uuid,uuid,text,text,numeric,text,text,boolean) from public,anon;
grant execute on function public.confirm_cashier_installment_refund(uuid,uuid,text,text,numeric,text,text,boolean) to authenticated;

-- Manual terminal receipt attestation is not processor confirmation. Until a
-- provider webhook/API proof is available, fail closed for actual card refunds.
create or replace function private.confirm_cashier_terminal_refund(
  p_request uuid,p_shift uuid,p_invoice text,p_lines jsonb,p_reason text,p_quote_hash text,
  p_reference text,p_verified boolean,p_language text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
begin
  raise exception 'Card refund cannot be completed until the payment provider confirms it; no refund was recorded' using errcode='55000';
end$$;
revoke all on function private.confirm_cashier_terminal_refund(uuid,uuid,text,jsonb,text,text,text,boolean,text) from public,anon,authenticated,service_role;
create or replace function public.confirm_cashier_terminal_refund(
  p_request uuid,p_shift uuid,p_invoice text,p_lines jsonb,p_reason text,p_quote_hash text,
  p_reference text,p_verified boolean,p_language text
) returns jsonb language plpgsql volatile security invoker set search_path=pg_catalog as $$
begin
  raise exception 'Card refund cannot be completed until the payment provider confirms it; no refund was recorded' using errcode='55000';
end$$;
revoke all on function public.confirm_cashier_terminal_refund(uuid,uuid,text,jsonb,text,text,text,boolean,text) from public,anon;
grant execute on function public.confirm_cashier_terminal_refund(uuid,uuid,text,jsonb,text,text,text,boolean,text) to authenticated;

-- The collection-return event is linked to its immutable, same-transaction request.
create or replace function private.guard_terminal_payment_evidence()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare due numeric; cash_sum numeric; card_sum numeric; returned_cash numeric; returned_card numeric;
begin
  if new.event_type='collection_refund' then
    if exists(select 1 from private.cashier_installment_refunds r where r.request_id=new.payment_id
      and r.invoice_id=new.invoice_id and r.shift_id=new.shift_id and r.actor_id=auth.uid() and r.creator_xid=txid_current()
      and r.amount=new.amount and r.method=new.method and r.qa_simulation=(r.method='card_terminal')) then return new; end if;
    raise exception 'Exact collection-refund record required' using errcode='42501';
  end if;
  if new.event_type='refund' then
    if new.method='card_terminal' and exists(select 1 from private.card_terminal_refund_receipts c
      where c.payment_id=new.payment_id and c.invoice_id=new.invoice_id and c.shift_id=new.shift_id and c.actor_id=auth.uid()
        and c.creator_xid=txid_current() and c.amount=new.amount and c.request_id=new.refund_part_id) then return new; end if;
    if new.method='cash' then return new; end if;
    raise exception 'Exact cash or verified card refund receipt required' using errcode='42501';
  end if;
  if new.event_type<>'sale' or new.method not in('card_terminal','mixed') then return new; end if;
  if exists(select 1 from private.card_terminal_confirmations c where c.payment_id=new.payment_id and c.invoice_id=new.invoice_id
    and c.shift_id=new.shift_id and c.actor_id=auth.uid() and c.creator_xid=txid_current() and c.amount=new.amount) then return new; end if;
  select coalesce(sum(p.amount) filter(where p.method='cash'),0),coalesce(sum(p.amount) filter(where p.method='card_terminal'),0)
    into cash_sum,card_sum from private.cashier_invoice_payment_parts p where p.invoice_id=new.invoice_id;
  select coalesce(sum(e.amount) filter(where e.method='cash'),0),coalesce(sum(e.amount) filter(where e.method='card_terminal'),0)
    into returned_cash,returned_card from public.business_payment_events e where e.invoice_id=new.invoice_id and e.event_type='collection_refund';
  cash_sum:=cash_sum-returned_cash; card_sum:=card_sum-returned_card; due:=private.cashier_invoice_payable(new.invoice_id);
  if new.method='card_terminal' and cash_sum=0 and card_sum=due and new.amount=due
    and exists(select 1 from private.cashier_invoice_payment_parts p where p.request_id=new.payment_id and p.creator_xid=txid_current()) then return new; end if;
  if new.method='mixed' and cash_sum>0 and card_sum>0 and cash_sum+card_sum=due and new.amount=due
    and exists(select 1 from private.cashier_invoice_payment_parts p where p.request_id=new.payment_id and p.creator_xid=txid_current()) then return new; end if;
  raise exception 'Exact net installment settlement proof required' using errcode='42501';
end$$;
revoke all on function private.guard_terminal_payment_evidence() from public,anon,authenticated,service_role;

-- Collection reversals are cash movements only; they never restock products.
create or replace function private.cashier_refund_stock()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; r private.cashier_full_refunds; s record;
begin
  if new.event_type='collection_refund' then return new; end if;
  select * into p from private.cashier_invoice_postings where invoice_id=new.invoice_id;
  if not found then return new; end if;
  perform private.cashier_cart_actor(p.branch_id);
  if new.refund_part_id is not null then return new; end if;
  if new.event_type='sale' then
    if exists(select 1 from private.cashier_unpaid_service_credits where invoice_id=new.invoice_id)
      and not exists(select 1 from private.cashier_adjusted_cash_confirmations c where c.request_id=new.payment_id and c.invoice_id=new.invoice_id and c.shift_id=new.shift_id and c.actor_id=auth.uid() and c.creator_xid=txid_current() and c.amount=new.amount and c.credit_version=private.cashier_unpaid_credit_version(new.invoice_id))
      and not exists(select 1 from private.card_terminal_confirmations c where new.method='card_terminal' and c.payment_id=new.payment_id and c.invoice_id=new.invoice_id and c.shift_id=new.shift_id and c.actor_id=auth.uid() and c.creator_xid=txid_current() and c.amount=new.amount and c.credit_version=private.cashier_unpaid_credit_version(new.invoice_id)) then
      raise exception 'Explicit current adjusted cash confirmation required' using errcode='42501';
    end if;
    if new.amount<>private.cashier_invoice_payable(p.invoice_id) then raise exception 'Original amount required' using errcode='55000'; end if;
    return new;
  end if;
  select * into r from private.cashier_full_refunds where payment_id=new.payment_id and invoice_id=new.invoice_id and creator_xid=txid_current() and actor_id=auth.uid();
  if not found or new.amount<>(p.quote->>'total')::numeric then raise exception 'Explicit canonical full refund required' using errcode='55000'; end if;
  if not r.restock then return new; end if;
  perform 1 from public.business_catalog_items c where c.item_id in(select(value->>'item_id')::uuid from jsonb_array_elements(p.quote->'lines')) order by c.item_id for update;
  for s in select c.item_id,c.stock_quantity,sum((x.value->>'quantity')::integer)::integer quantity from public.business_catalog_items c join jsonb_array_elements(p.quote->'lines') x on c.item_id=(x.value->>'item_id')::uuid group by c.item_id,c.stock_quantity order by c.item_id loop
    update public.business_catalog_items set stock_quantity=s.stock_quantity+s.quantity,updated_at=clock_timestamp() where item_id=s.item_id;
    insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,invoice_id) values(new.payment_id,p.branch_id,s.item_id,'pos_refund',s.stock_quantity,s.stock_quantity+s.quantity,r.reason,auth.uid(),p.invoice_id);
  end loop;
  return new;
end$$;
revoke all on function private.cashier_refund_stock() from public,anon,authenticated,service_role;

-- Retain the existing line-refund proof guard and accept the separate,
-- transaction-bound proof for an installment collection return.
create or replace function private.guard_cashier_partial_payment()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if new.event_type='collection_refund' then
    if exists(select 1 from private.cashier_installment_refunds r
      where r.request_id=new.payment_id and r.invoice_id=new.invoice_id
        and r.actor_id=auth.uid() and r.creator_xid=txid_current() and r.amount=new.amount
        and r.shift_id=new.shift_id and r.method=new.method) then return new; end if;
    raise exception 'Exact current installment-return proof required' using errcode='42501';
  end if;
  if new.refund_part_id is not null and (new.event_type<>'refund' or new.method not in('cash','card_terminal') or not exists(
    select 1 from private.cashier_partial_refunds r where r.request_id=new.payment_id
      and r.invoice_id=new.invoice_id and r.actor_id=auth.uid() and r.creator_xid=txid_current()
      and r.amount=new.amount and r.shift_id=new.shift_id)) then
    raise exception 'Exact current canonical partial-refund proof required' using errcode='42501';
  end if;
  return new;
end$$;
revoke all on function private.guard_cashier_partial_payment() from public,anon,authenticated,service_role;

-- Later collections settle the net amount retained after returns.
create or replace function private.record_cashier_installment(
  p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,
  p_cash_tendered numeric,p_terminal text,p_reference text,p_verified boolean,p_language text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; i public.business_invoices; s public.business_cashier_shifts;
  actor uuid; prior private.cashier_invoice_payment_parts; payload jsonb; due numeric;
  cash_total numeric; card_total numeric; collected numeric; remaining numeric; returned_cash numeric:=0; returned_card numeric:=0;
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
  select coalesce(sum(e.amount) filter(where e.method='cash'),0),coalesce(sum(e.amount) filter(where e.method='card_terminal'),0) into returned_cash,returned_card from public.business_payment_events e where e.invoice_id=p_invoice and e.event_type='collection_refund';
  cash_total:=cash_total-returned_cash; card_total:=card_total-returned_card;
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


-- Settlement guard verifies retained tender, not gross historical amounts.
create or replace function private.guard_cashier_installment_settlement()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare due numeric; cash_sum numeric; card_sum numeric; returned_cash numeric:=0; returned_card numeric:=0; last_part private.cashier_invoice_payment_parts;
begin
  if new.event_type<>'sale' or not exists(select 1 from private.cashier_invoice_postings where invoice_id=new.invoice_id)
    or not exists(select 1 from private.cashier_invoice_payment_parts where request_id=new.payment_id) then return new; end if;
  select * into last_part from private.cashier_invoice_payment_parts where request_id=new.payment_id;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_sum,card_sum from private.cashier_invoice_payment_parts where invoice_id=new.invoice_id;
  select coalesce(sum(e.amount) filter(where e.method='cash'),0),coalesce(sum(e.amount) filter(where e.method='card_terminal'),0) into returned_cash,returned_card from public.business_payment_events e where e.invoice_id=new.invoice_id and e.event_type='collection_refund';
  cash_sum:=cash_sum-returned_cash; card_sum:=card_sum-returned_card;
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



-- Checkout reads show only retained collection; the original installment
-- rows remain immutable and still appear in payment history.
create or replace function private.get_cashier_checkout_state(p_branch uuid,p_draft uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare state jsonb; inv jsonb; v_invoice_id text; total_due numeric; cash_sum numeric; card_sum numeric;
  returned_cash numeric; returned_card numeric; all_parts jsonb; sale public.business_payment_events; refunded numeric;
begin
  state:=private.get_cashier_checkout_state_before_installments(p_branch,p_draft);
  inv:=state->'invoice';
  if inv is null or inv->>'id' is null then return state; end if;
  v_invoice_id:=inv->>'id';
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0),
    coalesce(jsonb_agg(jsonb_build_object('payment_id',request_id,'method',method,'amount',amount,'cash_tendered',cash_tendered,
      'change_given',change_amount,'created_at',created_at) order by created_at,request_id),'[]'::jsonb)
    into cash_sum,card_sum,all_parts from private.cashier_invoice_payment_parts where invoice_id=v_invoice_id;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into returned_cash,returned_card from public.business_payment_events where invoice_id=v_invoice_id and event_type='collection_refund';
  cash_sum:=cash_sum-returned_cash; card_sum:=card_sum-returned_card;
  total_due:=private.cashier_invoice_payable(v_invoice_id);
  select * into sale from public.business_payment_events where invoice_id=v_invoice_id and event_type='sale';
  inv:=inv||jsonb_build_object('payment_parts',all_parts,'collection_refunds',jsonb_build_object('cash',returned_cash,'card_terminal',returned_card),
    'collected_amount',cash_sum+card_sum,'cash_collected',cash_sum,'card_collected',card_sum,
    'remaining_amount',greatest(total_due-cash_sum-card_sum,0));
  if sale.payment_id is not null then
    select coalesce(sum(amount),0) into refunded from public.business_payment_events where invoice_id=v_invoice_id and event_type='refund';
    inv:=inv||jsonb_build_object('payment_status',case when inv->>'status'='void' then 'cancelled' when inv->>'status'='refunded' then 'refunded' when refunded>0 and refunded<sale.amount then 'partially_refunded' else 'paid' end,
      'payment_method',sale.method,'net_collected',sale.amount-refunded);
  elsif cash_sum+card_sum>0 then
    inv:=inv||jsonb_build_object('payment_status','partially_paid','net_collected',cash_sum+card_sum);
  else
    inv:=inv||jsonb_build_object('payment_status','unpaid','net_collected',0);
  end if;
  if cash_sum+card_sum>0 then
    state:=jsonb_set(state,'{work}',coalesce((select jsonb_agg(case when item->>'can_cancel_unpaid'='true'
      then item||jsonb_build_object('can_cancel_unpaid',false,'unpaid_cancellation_blocked_by_collected_payment',true) else item end)
      from jsonb_array_elements(coalesce(state->'work','[]'::jsonb)) item),'[]'::jsonb),false);
  end if;
  return jsonb_set(state,'{invoice}',inv,false);
end$$;
create or replace function public.get_cashier_checkout_state(p_branch uuid,p_draft uuid)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$select private.get_cashier_checkout_state($1,$2)$$;
revoke all on function private.get_cashier_checkout_state(uuid,uuid),public.get_cashier_checkout_state(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.get_cashier_checkout_state(uuid,uuid) to authenticated;

-- Cashier and owner readers report retained collections after a return, while
-- keeping returns distinct from sales refunds and preserving gross ledger rows.
do $$
declare source text; changed text;
begin
  source:=pg_get_functiondef('private.cashier_shift_totals(uuid)'::regprocedure);
  changed:=replace(source, 'event_type=''refund''', 'event_type in (''refund'',''collection_refund'')');
  if changed=source then raise exception 'Could not include collection returns in shift totals'; end if;
  execute changed;
end$$;

do $$
declare source text; changed text;
begin
  source:=pg_get_functiondef('private.admin_console_data(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)'::regprocedure);
  changed:=replace(source, 'partial_count bigint;', 'partial_count bigint; collection_refund_rows jsonb; collection_refund_cash numeric; collection_refund_card numeric;');
  changed:=replace(changed,
    'summary:=coalesce(report->''report'',''{}''::jsonb);',
    'select coalesce(jsonb_agg(jsonb_build_object(''refund_id'',r.request_id,''invoice_id'',r.invoice_id,''invoice_number'',coalesce(i.display_number,i.invoice_id),''method'',r.method,''amount'',r.amount,''reason'',r.reason,''qa_simulation'',r.qa_simulation,''created_at'',r.created_at,''actor_id'',r.actor_id,''shift_id'',r.shift_id) order by r.created_at,r.request_id),''[]''::jsonb),coalesce(sum(r.amount) filter(where r.method=''cash''),0),coalesce(sum(r.amount) filter(where r.method=''card_terminal''),0) into collection_refund_rows,collection_refund_cash,collection_refund_card from private.cashier_installment_refunds r join public.business_invoices i using(invoice_id) where r.branch_id=any(branch_scope) and r.created_at>=lo and r.created_at<hi and (p_employee is null or r.actor_id=p_employee) and (p_service is null or i.service_name=p_service or private.cashier_invoice_matches_service(r.invoice_id,p_service)) and (p_method is null or r.method=case when p_method=''electronic'' then ''card_terminal'' else p_method end) and (coalesce(p_search,'''')='''' or strpos(lower(r.invoice_id||'' ''||coalesce(i.display_number,'''')),lower(p_search))>0); summary:=coalesce(report->''report'',''{}''::jsonb);');
  changed:=replace(changed,
    '''installment_card_collected'',card_parts,',
    '''installment_card_collected'',card_parts-collection_refund_card,');
  changed:=replace(changed,
    '''installment_card_collected'',card_parts-refund_card_parts,',
    '''installment_card_collected'',card_parts-refund_card_parts-collection_refund_card,');
  changed:=replace(changed,
    '''installment_cash_collected'',cash_parts,',
    '''installment_cash_collected'',cash_parts-collection_refund_cash,');
  changed:=replace(changed,
    '''installment_cash_collected'',cash_parts-refund_cash_parts,',
    '''installment_cash_collected'',cash_parts-refund_cash_parts-collection_refund_cash,');
  changed:=replace(changed,
    '''installment_outstanding'',outstanding_parts,',
    '''installment_outstanding'',outstanding_parts+collection_refund_cash+collection_refund_card,');
  changed:=replace(changed,
    '''installment_collections'',part_rows,',
    '''installment_collections'',part_rows,''installment_collection_refunds'',collection_refund_rows,');
  changed:=replace(changed,
    '''installments_are_not_additional_sales'',true);',
    '''installments_are_not_additional_sales'',true)||jsonb_build_object(''collection_refunds'',jsonb_build_object(''cash'',collection_refund_cash,''card_terminal'',collection_refund_card,''total'',collection_refund_cash+collection_refund_card));');
  changed:=replace(changed, '0)+partial_window-refund_window,', '0)+partial_window-refund_window-collection_refund_cash-collection_refund_card,');
  if changed=source or changed not like '%installment_collection_refunds%' or changed not like '%collection_refund_cash%' then
    raise exception 'Could not add installment returns to owner report'; end if;
  execute changed;
end$$;

-- Cancellation is allowed only after every collected installment has been
-- returned; a partial return by itself leaves the service and invoice active.
create or replace function private.guard_cancel_after_installment()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare collected numeric; returned numeric;
begin
  if new.status is distinct from old.status and new.status='cancelled' and exists(
    select 1 from private.cashier_service_worklines w join private.cashier_invoice_payment_parts p using(invoice_id) where w.order_id=new.order_id) then
    select coalesce(sum(p.amount),0) into collected from private.cashier_service_worklines w join private.cashier_invoice_payment_parts p using(invoice_id) where w.order_id=new.order_id;
    select coalesce(sum(e.amount),0) into returned from public.business_payment_events e join private.cashier_service_worklines w on w.invoice_id=e.invoice_id where w.order_id=new.order_id and e.event_type='collection_refund';
    if collected<>returned or exists(select 1 from public.business_payment_events e join private.cashier_service_worklines w on w.invoice_id=e.invoice_id where w.order_id=new.order_id and e.event_type='sale') then
      raise exception 'Collected installments must be fully returned before cancellation' using errcode='55000'; end if;
  end if;
  return new;
end$$;
revoke all on function private.guard_cancel_after_installment() from public,anon,authenticated,service_role;

-- Receipts show gross installments and distinct return movements, with the
-- outstanding amount based on retained collections only before settlement.
create or replace function private.invoice_document_data(p_token uuid,p_allow_revoked boolean)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare doc jsonb; invoice text; cash_sum numeric; card_sum numeric; tendered numeric; change_value numeric;
  parts jsonb; refunded numeric; refunded_cash numeric; refunded_card numeric; returned numeric;
  returned_cash numeric; returned_card numeric; return_rows jsonb; due numeric; settled boolean;
begin
  doc:=private.invoice_document_data_before_installments(p_token,p_allow_revoked);
  invoice:=doc->>'invoice_id';
  if doc is null or invoice is null then return doc; end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0),
    coalesce(sum(cash_tendered),0),coalesce(sum(change_amount),0),
    coalesce(jsonb_agg(jsonb_build_object('payment_id',request_id,'method',method,'amount',amount,'cash_tendered',cash_tendered,
      'change_given',change_amount,'created_at',created_at) order by created_at,request_id),'[]'::jsonb)
    into cash_sum,card_sum,tendered,change_value,parts from private.cashier_invoice_payment_parts where invoice_id=invoice;
  if cash_sum+card_sum=0 then return doc; end if;
  select coalesce(sum(amount),0) into refunded from public.business_payment_events where invoice_id=invoice and event_type='refund';
  select coalesce(sum(amount),0),coalesce(sum(amount) filter(where method='cash'),0),
    coalesce(sum(amount) filter(where method='card_terminal'),0),coalesce(jsonb_agg(jsonb_build_object('refund_id',r.request_id,'refund_number',r.result->>'refund_number',
    'method',r.method,'amount',r.amount,'reason',r.reason,'qa_simulation',r.qa_simulation,'created_at',r.created_at)
    order by r.created_at,r.request_id),'[]'::jsonb) into returned,returned_cash,returned_card,return_rows from private.cashier_installment_refunds r where r.invoice_id=invoice;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into refunded_cash,refunded_card from public.business_payment_events where invoice_id=invoice and event_type='refund';
  due:=private.cashier_invoice_payable(invoice);
  settled:=exists(select 1 from public.business_payment_events where invoice_id=invoice and event_type='sale');
  doc:=doc||jsonb_build_object('payment_breakdown',jsonb_build_object(
    'cash',greatest(cash_sum-returned_cash-refunded_cash,0),'card',greatest(card_sum-returned_card-refunded_card,0),
    'gross_cash_collected',cash_sum,'gross_card_collected',card_sum,
    'collection_returns_cash',returned_cash,'collection_returns_card',returned_card,
    'sales_refunds_cash',refunded_cash,'sales_refunds_card',refunded_card,
    'tendered_cash',tendered,'change',change_value,
    'total_collected',greatest(cash_sum+card_sum-refunded-returned,0),
    'net_collected',greatest(cash_sum+card_sum-refunded-returned,0),'refunded',refunded,'collection_return_amount',returned,
    'collection_returns',return_rows,'remaining',case when settled then 0 else greatest(due-cash_sum-card_sum+returned,0) end,
    'parts',parts,'payment_status',case when settled then case when refunded>=due and refunded>0 then 'refunded' when refunded>0 then 'partially_refunded' else 'paid' end
      when cash_sum+card_sum-returned>0 then 'partially_paid' else 'unpaid' end))
    ||jsonb_build_object('payment_status',case when settled then case when refunded>=due and refunded>0 then 'refunded' when refunded>0 then 'partially_refunded' else 'paid' end
      when cash_sum+card_sum-returned>0 then 'partially_paid' else 'unpaid' end,
      'paid_amount',greatest(cash_sum+card_sum-refunded-returned,0),'net_collected',greatest(cash_sum+card_sum-refunded-returned,0),
      'refund_amount',refunded,'collection_return_amount',returned,'collection_returns',return_rows,
      'amount_outstanding',case when settled then 0 else greatest(due-cash_sum-card_sum+returned,0) end,'payment_parts',parts);
  return doc;
end$$;
revoke all on function private.invoice_document_data(uuid,boolean) from public,anon,authenticated,service_role;
create or replace function private.resolve_invoice_document(p_token uuid)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$select private.invoice_document_data($1,false)$$;

commit;
