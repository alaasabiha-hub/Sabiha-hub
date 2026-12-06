begin;

-- Immutable reconciliation of supplier payments already made outside Sabiha
-- Hub. This ledger never initiates a cash, card, cheque or bank transfer.
create table private.inventory_supplier_settlements (
  settlement_id uuid primary key,
  request_id uuid not null unique,
  branch_id uuid not null references public.business_branches(branch_id),
  purchase_id uuid not null references public.business_purchase_orders(purchase_id),
  supplier_id uuid not null references public.business_suppliers(supplier_id),
  amount numeric(14,2) not null check(amount > 0 and amount < 'NaN'::numeric),
  method text not null check(method in ('cash','bank_transfer','cheque','other')),
  external_reference text check(external_reference is null or length(external_reference) <= 160),
  reason text not null check(length(trim(reason)) between 3 and 500),
  request_payload jsonb not null,
  recorded_by uuid not null references auth.users(id),
  recorded_at timestamptz not null default clock_timestamp(),
  foreign key(purchase_id) references public.business_purchase_orders(purchase_id),
  foreign key(supplier_id) references public.business_suppliers(supplier_id)
);

create index inventory_supplier_settlement_purchase
  on private.inventory_supplier_settlements(purchase_id, recorded_at, settlement_id);
create unique index inventory_supplier_external_reference_once
  on private.inventory_supplier_settlements(branch_id, lower(external_reference))
  where external_reference is not null and method <> 'cash';

alter table private.inventory_supplier_settlements enable row level security;
revoke all on private.inventory_supplier_settlements from public, anon, authenticated, service_role;

create function private.immutable_inventory_supplier_settlement()
returns trigger language plpgsql security invoker set search_path=pg_catalog as $$
begin
  raise exception 'Supplier settlement history is immutable' using errcode='55000';
end
$$;
revoke all on function private.immutable_inventory_supplier_settlement() from public, anon, authenticated, service_role;
create trigger immutable_inventory_supplier_settlement
  before update or delete on private.inventory_supplier_settlements
  for each row execute function private.immutable_inventory_supplier_settlement();

create function private.inventory_supplier_settlement_context(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  if auth.uid() is null or p_branch is null
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Supplier payment reconciliation access required' using errcode='42501';
  end if;
  select jsonb_build_object(
    'branch_id',p_branch,
    'can_record_settlement',coalesce(private.can_manage_finance_branch(p_branch,true),false),
    'currency','EGP',
    'payment_execution_enabled',false,
    'purchases',coalesce(jsonb_agg(jsonb_build_object(
      'purchase_id',q.purchase_id,'supplier_id',q.supplier_id,
      'supplier_name',q.supplier_name,'invoice_reference',q.invoice_reference,
      'status',q.status,'received_value',q.received_value,
      'settled_value',q.settled_value,'outstanding_received_value',q.outstanding_received_value,
      'settlements',q.settlements
    ) order by q.created_at desc,q.purchase_id),'[]'::jsonb)
  ) into result
  from (
    select po.purchase_id,po.supplier_id,s.name supplier_name,po.invoice_reference,
      po.status,po.created_at,
      coalesce(receipts.received_value,0)::numeric(14,2) received_value,
      coalesce(payments.settled_value,0)::numeric(14,2) settled_value,
      greatest(coalesce(receipts.received_value,0)-coalesce(payments.settled_value,0),0)::numeric(14,2) outstanding_received_value,
      coalesce(payments.settlements,'[]'::jsonb) settlements
    from public.business_purchase_orders po
    join public.business_suppliers s on s.supplier_id=po.supplier_id and s.branch_id=po.branch_id
    left join lateral (
      select sum(rl.quantity * rl.unit_cost) received_value
      from public.business_inventory_receipts r
      join public.business_inventory_receipt_lines rl on rl.receipt_id=r.receipt_id
      where r.purchase_id=po.purchase_id and r.branch_id=p_branch
    ) receipts on true
    left join lateral (
      select sum(x.amount) settled_value,
        jsonb_agg(jsonb_build_object('settlement_id',x.settlement_id,'amount',x.amount,
          'method',x.method,'external_reference',x.external_reference,'reason',x.reason,
          'recorded_by',x.recorded_by,'recorded_at',x.recorded_at)
          order by x.recorded_at,x.settlement_id) settlements
      from private.inventory_supplier_settlements x
      where x.purchase_id=po.purchase_id and x.branch_id=p_branch
    ) payments on true
    where po.branch_id=p_branch and coalesce(receipts.received_value,0)>0
  ) q;
  return result;
end
$$;
revoke all on function private.inventory_supplier_settlement_context(uuid) from public,anon,authenticated,service_role;
grant execute on function private.inventory_supplier_settlement_context(uuid) to authenticated;

create function public.get_inventory_supplier_settlement_context(p_branch uuid)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.inventory_supplier_settlement_context(p_branch)
$$;
revoke all on function public.get_inventory_supplier_settlement_context(uuid) from public,anon;
grant execute on function public.get_inventory_supplier_settlement_context(uuid) to authenticated;

create function private.record_inventory_supplier_settlement(
  p_request uuid,p_purchase uuid,p_amount numeric,p_method text,
  p_external_reference text,p_reason text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); po public.business_purchase_orders%rowtype;
  prior private.inventory_supplier_settlements%rowtype; created private.inventory_supplier_settlements%rowtype;
  received_value numeric(14,2); settled_value numeric(14,2); payload jsonb;
begin
  if actor is null or p_request is null or p_purchase is null
     or p_amount is null or p_amount <= 0 or p_amount >= 1000000000000
     or p_amount = 'NaN'::numeric or p_amount <> round(p_amount,2)
     or p_method is null or p_method not in ('cash','bank_transfer','cheque','other')
     or length(coalesce(p_external_reference,'')) > 160
     or (p_method<>'cash' and length(trim(coalesce(p_external_reference,''))) not between 3 and 160)
     or length(trim(coalesce(p_reason,''))) not between 3 and 500 then
    raise exception 'Valid externally confirmed supplier settlement details required' using errcode='22023';
  end if;
  select * into po from public.business_purchase_orders where purchase_id=p_purchase for update;
  if not found or not coalesce(private.can_manage_finance_branch(po.branch_id,true),false) then
    raise exception 'Supplier payment reconciliation write access required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('supplier-settlement:'||p_purchase::text,0));
  payload:=jsonb_build_object('purchase_id',p_purchase,'amount',p_amount,'method',p_method,
    'external_reference',nullif(trim(coalesce(p_external_reference,'')),''),'reason',trim(p_reason));
  select * into prior from private.inventory_supplier_settlements where request_id=p_request;
  if found then
    if prior.recorded_by<>actor or prior.request_payload<>payload then
      raise exception 'Supplier settlement request was already used with different details' using errcode='23505';
    end if;
    return jsonb_build_object('status','recorded','settlement_id',prior.settlement_id,
      'amount',prior.amount,'idempotent_replay',true);
  end if;
  select coalesce(sum(rl.quantity*rl.unit_cost),0)::numeric(14,2) into received_value
  from public.business_inventory_receipts r
  join public.business_inventory_receipt_lines rl on rl.receipt_id=r.receipt_id
  where r.purchase_id=p_purchase and r.branch_id=po.branch_id;
  if received_value<=0 then
    raise exception 'A supplier settlement can only reconcile physically received inventory' using errcode='22023';
  end if;
  select coalesce(sum(amount),0)::numeric(14,2) into settled_value
    from private.inventory_supplier_settlements where purchase_id=p_purchase;
  if p_amount > received_value-settled_value then
    raise exception 'Settlement exceeds the unpaid value of physically received quantities' using errcode='22023';
  end if;
  insert into private.inventory_supplier_settlements(
    settlement_id,request_id,branch_id,purchase_id,supplier_id,amount,method,
    external_reference,reason,request_payload,recorded_by
  ) values(
    p_request,p_request,po.branch_id,po.purchase_id,po.supplier_id,p_amount,p_method,
    nullif(trim(coalesce(p_external_reference,'')),''),trim(p_reason),payload,actor
  ) returning * into created;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,
    after_data,reason)
  values(actor::text,actor,'supplier_settlement_recorded','business_purchase_orders',
    po.purchase_id::text,po.branch_id,jsonb_build_object('settlement_id',created.settlement_id,
      'amount',created.amount,'method',created.method,'external_reference',created.external_reference),trim(p_reason));
  return jsonb_build_object('status','recorded','settlement_id',created.settlement_id,
    'amount',created.amount,'idempotent_replay',false);
end
$$;
revoke all on function private.record_inventory_supplier_settlement(uuid,uuid,numeric,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.record_inventory_supplier_settlement(uuid,uuid,numeric,text,text,text)
  to authenticated;

create function public.record_inventory_supplier_settlement(
  p_request uuid,p_purchase uuid,p_amount numeric,p_method text,
  p_external_reference text,p_reason text
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.record_inventory_supplier_settlement(
    p_request,p_purchase,p_amount,p_method,p_external_reference,p_reason)
$$;
revoke all on function public.record_inventory_supplier_settlement(uuid,uuid,numeric,text,text,text)
  from public,anon;
grant execute on function public.record_inventory_supplier_settlement(uuid,uuid,numeric,text,text,text)
  to authenticated;

-- Overlay verified supplier settlements and un-dated balances on the owner's
-- existing forecast without guessing future payment dates or treating stock
-- acquisition as an operating expense.
create function private.owner_cash_flow_supplier_settlement_overlay(p_branch uuid,p_as_of date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare base jsonb; zone_name text; effective_date date; received_unpaid numeric; recent_paid numeric; row_count integer;
begin
  base:=private.owner_comprehensive_cash_flow_forecast(p_branch,p_as_of);
  effective_date:=coalesce((base->>'as_of')::date,p_as_of,current_date);
  select b.time_zone into zone_name from public.business_branches b
   where b.branch_id=p_branch and b.is_active;
  if zone_name is null then raise exception 'Active finance branch required' using errcode='42501'; end if;
  select coalesce(sum(greatest(received_value-settled_value,0)),0),
      coalesce(sum(recent_settled_value),0),
      coalesce(sum(payment_count),0)::integer
    into received_unpaid,recent_paid,row_count
  from (
    select po.purchase_id,
      coalesce((select sum(rl.quantity*rl.unit_cost)
        from public.business_inventory_receipts r
        join public.business_inventory_receipt_lines rl on rl.receipt_id=r.receipt_id
        where r.purchase_id=po.purchase_id and r.branch_id=p_branch),0)::numeric received_value,
      coalesce((select sum(x.amount) from private.inventory_supplier_settlements x
        where x.purchase_id=po.purchase_id and x.branch_id=p_branch),0)::numeric settled_value,
      (select coalesce(sum(x.amount),0) from private.inventory_supplier_settlements x
        where x.purchase_id=po.purchase_id and x.branch_id=p_branch
          and x.recorded_at>=(effective_date-83)::timestamp at time zone zone_name) recent_settled_value,
      (select count(*) from private.inventory_supplier_settlements x
        where x.purchase_id=po.purchase_id and x.branch_id=p_branch
          and x.recorded_at>=(effective_date-83)::timestamp at time zone zone_name) payment_count
    from public.business_purchase_orders po where po.branch_id=p_branch
  ) supplier_rows;
  base:=jsonb_set(base,'{supplier_settlement_reconciliation}',jsonb_build_object(
    'recorded_external_outflow_last_84_days',recent_paid,
    'recorded_external_settlement_count_last_84_days',row_count,
    'received_supplier_balance_payment_timing_unknown',received_unpaid,
    'cashflow_projection_includes_supplier_settlements',false,
    'currency','EGP'),true);
  base:=jsonb_set(base,'{limitations}',coalesce(base->'limitations','[]'::jsonb)||
    jsonb_build_array('recorded_supplier_settlements_are_external_confirmations_not_transfers_initiated_by_the_app',
      'received_supplier_balances_without_recorded_payment_dates_are_disclosed_but_not_projected_as_known_timed_outflows',
      'supplier_settlements_are_not_operating_expenses_and_do_not_change_inventory_cogs'),true);
  return base;
end
$$;
revoke all on function private.owner_cash_flow_supplier_settlement_overlay(uuid,date)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_cash_flow_supplier_settlement_overlay(uuid,date)
  to authenticated;

create or replace function public.get_owner_comprehensive_cash_flow_forecast(p_branch uuid,p_as_of date default null)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_cash_flow_supplier_settlement_overlay(p_branch,p_as_of)
$$;
revoke all on function public.get_owner_comprehensive_cash_flow_forecast(uuid,date)
  from public,anon,service_role;
grant execute on function public.get_owner_comprehensive_cash_flow_forecast(uuid,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
