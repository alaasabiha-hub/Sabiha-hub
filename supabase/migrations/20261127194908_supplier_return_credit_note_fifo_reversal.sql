begin;

-- A supplier return is limited to units still traceable to an unconsumed
-- received FIFO lot. Its credit-note base is inventory cost only; no supplier
-- tax, payment, or cash refund is inferred.
alter table public.business_inventory_movements
  drop constraint business_inventory_movements_event_type_check;
alter table public.business_inventory_movements
  add constraint business_inventory_movements_event_type_check check(event_type in(
    'count','purchase_receipt','pos_sale','pos_refund','service_use',
    'stock_transfer_out','stock_transfer_in','customer_fulfillment_sale',
    'supplier_return'
  ));

create table private.inventory_supplier_returns(
  return_id uuid primary key,
  request_id uuid not null unique,
  branch_id uuid not null references public.business_branches(branch_id),
  purchase_id uuid not null references public.business_purchase_orders(purchase_id),
  supplier_id uuid not null references public.business_suppliers(supplier_id),
  credit_note_reference text not null check(length(trim(credit_note_reference)) between 1 and 120),
  credit_note_amount_before_tax numeric(14,2) not null check(credit_note_amount_before_tax>=0 and credit_note_amount_before_tax<'NaN'::numeric),
  reason text not null check(length(trim(reason)) between 5 and 500),
  payload jsonb not null,
  recorded_by uuid not null references auth.users(id),
  recorded_at timestamptz not null default clock_timestamp()
);
create unique index inventory_supplier_credit_note_reference_once
  on private.inventory_supplier_returns(branch_id,supplier_id,lower(credit_note_reference));
create index inventory_supplier_returns_purchase_idx
  on private.inventory_supplier_returns(purchase_id,recorded_at,return_id);

create table private.inventory_supplier_return_lines(
  return_id uuid not null references private.inventory_supplier_returns(return_id),
  receipt_id uuid not null references public.business_inventory_receipts(receipt_id),
  item_id uuid not null references public.business_catalog_items(item_id),
  layer_id uuid not null references private.inventory_cost_layers(layer_id),
  quantity integer not null check(quantity>0),
  unit_cost numeric(12,2) not null check(unit_cost>=0 and unit_cost<'NaN'::numeric),
  primary key(return_id,receipt_id,item_id)
);
alter table private.inventory_supplier_returns enable row level security;
alter table private.inventory_supplier_return_lines enable row level security;
revoke all on private.inventory_supplier_returns,private.inventory_supplier_return_lines from public,anon,authenticated,service_role;

create function private.immutable_supplier_return()
returns trigger language plpgsql security invoker set search_path=pg_catalog as $$
begin raise exception 'Supplier return and credit-note history is immutable' using errcode='55000'; end
$$;
revoke all on function private.immutable_supplier_return() from public,anon,authenticated,service_role;
create trigger immutable_inventory_supplier_return before update or delete on private.inventory_supplier_returns
  for each row execute function private.immutable_supplier_return();
create trigger immutable_inventory_supplier_return_line before update or delete on private.inventory_supplier_return_lines
  for each row execute function private.immutable_supplier_return();

create function private.inventory_supplier_return_context(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  if auth.uid() is null or p_branch is null
    or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Supplier return finance access required' using errcode='42501';
  end if;
  select jsonb_build_object(
    'branch_id',p_branch,'can_record_return',coalesce(private.can_manage_finance_branch(p_branch,true),false),
    'tax_inferred',false,'cash_payment_executed',false,
    'purchases',coalesce(jsonb_agg(jsonb_build_object(
      'purchase_id',q.purchase_id,'supplier_id',q.supplier_id,'supplier_name',q.supplier_name,
      'invoice_reference',q.invoice_reference,'status',q.status,
      'returnable_lines',q.returnable_lines,'returns',q.returns
    ) order by q.created_at desc,q.purchase_id),'[]'::jsonb)
  ) into result
  from (
    select po.purchase_id,po.supplier_id,s.name supplier_name,po.invoice_reference,po.status,po.created_at,
      coalesce((select jsonb_agg(jsonb_build_object(
        'receipt_id',r.receipt_id,'item_id',rl.item_id,'item_name',c.name,
        'received_at',r.received_at,'unit_cost',layer.unit_cost,
        'returnable_quantity',layer.remaining_quantity)
        order by r.received_at,rl.item_id,r.receipt_id)
        from public.business_inventory_receipts r
        join public.business_inventory_receipt_lines rl on rl.receipt_id=r.receipt_id
        join public.business_inventory_movements m on m.request_id=r.receipt_id
          and m.item_id=rl.item_id and m.event_type='purchase_receipt'
        join private.inventory_cost_layers layer on layer.source_movement_id=m.movement_id
          and layer.source_kind='purchase_receipt' and layer.remaining_quantity>0
        join public.business_catalog_items c on c.item_id=rl.item_id
        where r.purchase_id=po.purchase_id and r.branch_id=p_branch),'[]'::jsonb) returnable_lines,
      coalesce((select jsonb_agg(jsonb_build_object(
        'return_id',ret.return_id,'credit_note_reference',ret.credit_note_reference,
        'credit_note_amount_before_tax',ret.credit_note_amount_before_tax,
        'reason',ret.reason,'recorded_by',ret.recorded_by,'recorded_at',ret.recorded_at,
        'lines',(select jsonb_agg(jsonb_build_object('item_id',ln.item_id,'quantity',ln.quantity,'unit_cost',ln.unit_cost)
          order by ln.item_id,ln.receipt_id) from private.inventory_supplier_return_lines ln where ln.return_id=ret.return_id))
        order by ret.recorded_at,ret.return_id)
        from private.inventory_supplier_returns ret where ret.purchase_id=po.purchase_id),'[]'::jsonb) returns
    from public.business_purchase_orders po
    join public.business_suppliers s on s.supplier_id=po.supplier_id and s.branch_id=po.branch_id
    where po.branch_id=p_branch and exists(select 1 from public.business_inventory_receipts r where r.purchase_id=po.purchase_id)
  ) q;
  return result;
end
$$;
revoke all on function private.inventory_supplier_return_context(uuid) from public,anon,authenticated,service_role;
grant execute on function private.inventory_supplier_return_context(uuid) to authenticated;
create function public.get_inventory_supplier_return_context(p_branch uuid)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.inventory_supplier_return_context(p_branch)
$$;
revoke all on function public.get_inventory_supplier_return_context(uuid) from public,anon;
grant execute on function public.get_inventory_supplier_return_context(uuid) to authenticated;

create function private.record_inventory_supplier_return(
  p_request uuid,p_purchase uuid,p_credit_note_reference text,p_reason text,p_lines jsonb
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); po public.business_purchase_orders%rowtype;
  prior private.inventory_supplier_returns%rowtype; normalized jsonb; payload jsonb;
  line jsonb; receipt public.business_inventory_receipts%rowtype;
  movement public.business_inventory_movements%rowtype; layer private.inventory_cost_layers%rowtype;
  stock_row public.business_catalog_items%rowtype; total numeric(14,2):=0;
  line_count integer; item_id uuid; quantity integer; before_q integer; after_q integer;
begin
  if actor is null or p_request is null or p_purchase is null
    or length(trim(coalesce(p_credit_note_reference,''))) not between 1 and 120
    or length(trim(coalesce(p_reason,''))) not between 5 and 500
    or jsonb_typeof(p_lines) is distinct from 'array'
    or jsonb_array_length(p_lines) not between 1 and 50 then
    raise exception 'Valid supplier credit-note reference, reason, and return lines required' using errcode='22023';
  end if;
  select * into po from public.business_purchase_orders where purchase_id=p_purchase for update;
  if not found or not coalesce(private.can_manage_finance_branch(po.branch_id,true),false) then
    raise exception 'Supplier return finance write access required' using errcode='42501';
  end if;
  if exists(select 1 from jsonb_array_elements(p_lines) x where jsonb_typeof(x.value) is distinct from 'object'
      or jsonb_typeof(x.value->'receipt_id') is distinct from 'string'
      or jsonb_typeof(x.value->'item_id') is distinct from 'string'
      or jsonb_typeof(x.value->'quantity') is distinct from 'number'
      or (x.value->>'quantity')::numeric<>trunc((x.value->>'quantity')::numeric)
      or (x.value->>'quantity')::numeric not between 1 and 100000)
    or exists(select 1 from jsonb_array_elements(p_lines) x group by x.value->>'receipt_id',x.value->>'item_id' having count(*)>1) then
    raise exception 'Return lines must contain unique receipt/product pairs and positive whole quantities' using errcode='22023';
  end if;
  select jsonb_agg(jsonb_build_object('receipt_id',(x.value->>'receipt_id')::uuid,
      'item_id',(x.value->>'item_id')::uuid,'quantity',(x.value->>'quantity')::integer)
      order by (x.value->>'receipt_id')::uuid,(x.value->>'item_id')::uuid),count(*)
    into normalized,line_count from jsonb_array_elements(p_lines) x;
  payload:=jsonb_build_object('purchase_id',p_purchase,'reference',trim(p_credit_note_reference),
    'reason',trim(p_reason),'lines',normalized);
  perform pg_advisory_xact_lock(hashtextextended('supplier-return:'||p_request::text,0));
  select * into prior from private.inventory_supplier_returns where request_id=p_request;
  if found then
    if prior.recorded_by<>actor or prior.payload<>payload then raise exception 'Supplier return request reused with different details' using errcode='23505'; end if;
    return jsonb_build_object('status','recorded','return_id',prior.return_id,
      'credit_note_amount_before_tax',prior.credit_note_amount_before_tax,'idempotent_replay',true);
  end if;
  if exists(select 1 from private.inventory_supplier_returns where branch_id=po.branch_id
      and supplier_id=po.supplier_id and lower(credit_note_reference)=lower(trim(p_credit_note_reference))) then
    raise exception 'Supplier credit note reference already recorded' using errcode='23505';
  end if;

  -- Verify and lock every exact receipt lot before changing stock.
  for line in select value from jsonb_array_elements(normalized) loop
    select * into receipt from public.business_inventory_receipts
      where receipt_id=(line->>'receipt_id')::uuid and purchase_id=p_purchase and branch_id=po.branch_id for share;
    if not found then raise exception 'Return must reference a receipt from the same purchase and branch' using errcode='22023'; end if;
    select m.* into movement from public.business_inventory_movements m
      where m.request_id=receipt.receipt_id and m.item_id=(line->>'item_id')::uuid
        and m.purchase_id=p_purchase and m.branch_id=po.branch_id and m.event_type='purchase_receipt';
    if not found then raise exception 'Original receipt movement required' using errcode='22023'; end if;
    select * into layer from private.inventory_cost_layers
      where source_movement_id=movement.movement_id and source_kind='purchase_receipt';
    if not found then raise exception 'Original FIFO receipt lot required' using errcode='22023'; end if;
    if not exists(select 1 from public.business_inventory_receipt_lines rl
      where rl.receipt_id=receipt.receipt_id and rl.purchase_id=p_purchase
        and rl.item_id=(line->>'item_id')::uuid and rl.quantity>0 and rl.unit_cost=layer.unit_cost) then
      raise exception 'Immutable receipt line and FIFO cost must match' using errcode='22023';
    end if;
  end loop;
  -- Lock branch stock in stable order to serialize returns with sales/counts.
  perform 1 from public.business_catalog_items c
    where c.item_id in(select distinct (x.value->>'item_id')::uuid from jsonb_array_elements(normalized) x)
    order by c.item_id for update;
  if exists(select 1 from jsonb_array_elements(normalized) x
      left join public.business_catalog_items c on c.item_id=(x.value->>'item_id')::uuid
        and c.branch_id=po.branch_id and c.item_type='product' and c.stock_quantity is not null
      where c.item_id is null) then raise exception 'Counted same-branch products required' using errcode='42501'; end if;
  if exists(select 1 from (
      select (x.value->>'item_id')::uuid returned_item_id,sum((x.value->>'quantity')::integer)::integer return_quantity
      from jsonb_array_elements(normalized) x group by (x.value->>'item_id')::uuid
    ) requested join public.business_catalog_items c on c.item_id=requested.returned_item_id and c.branch_id=po.branch_id
    where requested.return_quantity>c.stock_quantity) then
    raise exception 'Supplier return exceeds current counted stock' using errcode='22023';
  end if;
  -- Stock rows are locked before cost layers, matching the sale/COGS lock
  -- order. Recheck the lot balance after those locks to avoid stale returns.
  for line in select value from jsonb_array_elements(normalized) loop
    select m.* into movement from public.business_inventory_movements m
      where m.request_id=(line->>'receipt_id')::uuid and m.item_id=(line->>'item_id')::uuid
        and m.purchase_id=p_purchase and m.event_type='purchase_receipt';
    select * into layer from private.inventory_cost_layers where source_movement_id=movement.movement_id
      and source_kind='purchase_receipt' for update;
    if not found or layer.remaining_quantity<(line->>'quantity')::integer then
      raise exception 'Return exceeds remaining quantity in the original FIFO receipt lot' using errcode='22023';
    end if;
    total:=total+((line->>'quantity')::integer*layer.unit_cost);
  end loop;
  if total>='1000000000000'::numeric then raise exception 'Supplier credit-note base exceeds the supported amount' using errcode='22023'; end if;
  insert into private.inventory_supplier_returns(return_id,request_id,branch_id,purchase_id,supplier_id,
      credit_note_reference,credit_note_amount_before_tax,reason,payload,recorded_by)
    values(p_request,p_request,po.branch_id,p_purchase,po.supplier_id,trim(p_credit_note_reference),total,
      trim(p_reason),payload,actor);
  for line in select value from jsonb_array_elements(normalized) loop
    select m.* into movement from public.business_inventory_movements m
      where m.request_id=(line->>'receipt_id')::uuid and m.item_id=(line->>'item_id')::uuid
        and m.purchase_id=p_purchase and m.event_type='purchase_receipt';
    select * into layer from private.inventory_cost_layers where source_movement_id=movement.movement_id
      and source_kind='purchase_receipt' for update;
    quantity:=(line->>'quantity')::integer;
    if layer.remaining_quantity<quantity then raise exception 'FIFO receipt lot changed during return' using errcode='40001'; end if;
    update private.inventory_cost_layers set remaining_quantity=remaining_quantity-quantity where layer_id=layer.layer_id;
    insert into private.inventory_supplier_return_lines(return_id,receipt_id,item_id,layer_id,quantity,unit_cost)
      values(p_request,(line->>'receipt_id')::uuid,(line->>'item_id')::uuid,layer.layer_id,quantity,layer.unit_cost);
  end loop;
  for stock_row in select c.* from public.business_catalog_items c
      where c.branch_id=po.branch_id and c.item_id in(select distinct (x.value->>'item_id')::uuid from jsonb_array_elements(normalized) x)
      order by c.item_id for update loop
    before_q:=stock_row.stock_quantity;
    select sum((x.value->>'quantity')::integer)::integer into quantity from jsonb_array_elements(normalized) x
      where (x.value->>'item_id')::uuid=stock_row.item_id;
    after_q:=before_q-quantity;
    update public.business_catalog_items as c set stock_quantity=after_q,updated_at=clock_timestamp()
      where c.item_id=stock_row.item_id;
    insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,
      purchase_id,reason,actor_id)
      values(p_request,po.branch_id,stock_row.item_id,'supplier_return',before_q,after_q,p_purchase,
        trim(p_reason),actor);
  end loop;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(actor::text,actor,'supplier_inventory_return','business_purchase_orders',p_purchase::text,po.branch_id,
      trim(p_reason),jsonb_build_object('return_id',p_request,'credit_note_reference',trim(p_credit_note_reference),
        'credit_note_amount_before_tax',total,'line_count',line_count,'tax_inferred',false,'cash_moved',false));
  return jsonb_build_object('status','recorded','return_id',p_request,
    'credit_note_reference',trim(p_credit_note_reference),'credit_note_amount_before_tax',total,
    'tax_inferred',false,'cash_moved',false,'idempotent_replay',false);
end
$$;
revoke all on function private.record_inventory_supplier_return(uuid,uuid,text,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function private.record_inventory_supplier_return(uuid,uuid,text,text,jsonb) to authenticated;
create function public.record_inventory_supplier_return(p_request uuid,p_purchase uuid,p_credit_note_reference text,p_reason text,p_lines jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.record_inventory_supplier_return(p_request,p_purchase,p_credit_note_reference,p_reason,p_lines)
$$;
revoke all on function public.record_inventory_supplier_return(uuid,uuid,text,text,jsonb) from public,anon;
grant execute on function public.record_inventory_supplier_return(uuid,uuid,text,text,jsonb) to authenticated;

create or replace function private.inventory_supplier_settlement_context(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  if auth.uid() is null or p_branch is null or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Supplier payment reconciliation access required' using errcode='42501';
  end if;
  select jsonb_build_object('branch_id',p_branch,'can_record_settlement',coalesce(private.can_manage_finance_branch(p_branch,true),false),
    'currency','EGP','payment_execution_enabled',false,'tax_inferred',false,
    'settlement_basis','received inventory cost less supplier credit-note cost, before tax',
    'purchases',coalesce(jsonb_agg(jsonb_build_object('purchase_id',q.purchase_id,'supplier_id',q.supplier_id,
      'supplier_name',q.supplier_name,'invoice_reference',q.invoice_reference,'status',q.status,
      'received_value',q.received_value,'credit_note_value_before_tax',q.credit_value,'settled_value',q.settled_value,
      'outstanding_received_value',greatest(q.received_value-q.credit_value-q.settled_value,0),
      'supplier_credit_value_before_tax',greatest(q.credit_value+q.settled_value-q.received_value,0),
      'settlements',q.settlements) order by q.created_at desc,q.purchase_id),'[]'::jsonb)) into result
  from (
    select po.purchase_id,po.supplier_id,s.name supplier_name,po.invoice_reference,po.status,po.created_at,
      coalesce((select sum(rl.quantity*rl.unit_cost) from public.business_inventory_receipts r
        join public.business_inventory_receipt_lines rl on rl.receipt_id=r.receipt_id where r.purchase_id=po.purchase_id and r.branch_id=p_branch),0)::numeric(14,2) received_value,
      coalesce((select sum(ret.credit_note_amount_before_tax) from private.inventory_supplier_returns ret
        where ret.purchase_id=po.purchase_id and ret.branch_id=p_branch),0)::numeric(14,2) credit_value,
      coalesce((select sum(x.amount) from private.inventory_supplier_settlements x
        where x.purchase_id=po.purchase_id and x.branch_id=p_branch),0)::numeric(14,2) settled_value,
      coalesce((select jsonb_agg(jsonb_build_object('settlement_id',x.settlement_id,'amount',x.amount,'method',x.method,
        'external_reference',x.external_reference,'reason',x.reason,'recorded_by',x.recorded_by,'recorded_at',x.recorded_at)
        order by x.recorded_at,x.settlement_id) from private.inventory_supplier_settlements x
        where x.purchase_id=po.purchase_id and x.branch_id=p_branch),'[]'::jsonb) settlements
    from public.business_purchase_orders po join public.business_suppliers s on s.supplier_id=po.supplier_id and s.branch_id=po.branch_id
    where po.branch_id=p_branch and exists(select 1 from public.business_inventory_receipts r where r.purchase_id=po.purchase_id)
  ) q;
  return result;
end $$;

create or replace function private.record_inventory_supplier_settlement(
  p_request uuid,p_purchase uuid,p_amount numeric,p_method text,p_external_reference text,p_reason text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); po public.business_purchase_orders%rowtype;
  prior private.inventory_supplier_settlements%rowtype; created private.inventory_supplier_settlements%rowtype;
  received_value numeric(14,2); credit_value numeric(14,2); settled_value numeric(14,2); payload jsonb;
begin
  if actor is null or p_request is null or p_purchase is null or p_amount is null or p_amount<=0
    or p_amount>=1000000000000 or p_amount='NaN'::numeric or p_amount<>round(p_amount,2)
    or p_method is null or p_method not in('cash','bank_transfer','cheque','other')
    or length(coalesce(p_external_reference,''))>160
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
    if prior.recorded_by<>actor or prior.request_payload<>payload then raise exception 'Supplier settlement request was already used with different details' using errcode='23505'; end if;
    return jsonb_build_object('status','recorded','settlement_id',prior.settlement_id,'amount',prior.amount,'idempotent_replay',true);
  end if;
  select coalesce(sum(rl.quantity*rl.unit_cost),0)::numeric(14,2) into received_value
    from public.business_inventory_receipts r join public.business_inventory_receipt_lines rl on rl.receipt_id=r.receipt_id
    where r.purchase_id=p_purchase and r.branch_id=po.branch_id;
  select coalesce(sum(ret.credit_note_amount_before_tax),0)::numeric(14,2) into credit_value
    from private.inventory_supplier_returns ret where ret.purchase_id=p_purchase and ret.branch_id=po.branch_id;
  select coalesce(sum(x.amount),0)::numeric(14,2) into settled_value
    from private.inventory_supplier_settlements x where x.purchase_id=p_purchase and x.branch_id=po.branch_id;
  if p_amount>greatest(received_value-credit_value-settled_value,0) then
    raise exception 'Settlement exceeds received cost after supplier credit notes; tax is not inferred' using errcode='22023';
  end if;
  insert into private.inventory_supplier_settlements(settlement_id,request_id,branch_id,purchase_id,supplier_id,
    amount,method,external_reference,reason,request_payload,recorded_by)
  values(p_request,p_request,po.branch_id,po.purchase_id,po.supplier_id,p_amount,p_method,
    nullif(trim(coalesce(p_external_reference,'')),''),trim(p_reason),payload,actor) returning * into created;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
  values(actor::text,actor,'supplier_settlement_recorded','business_purchase_orders',po.purchase_id::text,po.branch_id,
    jsonb_build_object('settlement_id',created.settlement_id,'amount',created.amount,'method',created.method,
      'external_reference',created.external_reference,'pre_tax_supplier_credit_applied',credit_value),trim(p_reason));
  return jsonb_build_object('status','recorded','settlement_id',created.settlement_id,'amount',created.amount,'idempotent_replay',false);
end $$;

-- Surface the credit-note base separately. Do not treat it as cash, a tax
-- calculation, or a payment-date prediction.
create or replace function private.owner_cash_flow_supplier_settlement_overlay(p_branch uuid,p_as_of date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare base jsonb; zone_name text; effective_date date; received_unpaid numeric;
  recent_paid numeric; row_count integer; credit_base numeric; credit_count integer;
begin
  base:=private.owner_comprehensive_cash_flow_forecast(p_branch,p_as_of);
  effective_date:=coalesce((base->>'as_of')::date,p_as_of,current_date);
  select b.time_zone into zone_name from public.business_branches b where b.branch_id=p_branch and b.is_active;
  if zone_name is null then raise exception 'Active finance branch required' using errcode='42501'; end if;
  select coalesce(sum(greatest(x.received_value-x.settled_value-x.credit_value,0)),0),coalesce(sum(x.recent_settled_value),0),
    coalesce(sum(x.payment_count),0)::integer,coalesce(sum(x.recent_credit_base),0),coalesce(sum(x.credit_count),0)::integer
  into received_unpaid,recent_paid,row_count,credit_base,credit_count from (
    select po.purchase_id,
      coalesce((select sum(rl.quantity*rl.unit_cost) from public.business_inventory_receipts r
        join public.business_inventory_receipt_lines rl on rl.receipt_id=r.receipt_id
        where r.purchase_id=po.purchase_id and r.branch_id=p_branch),0)::numeric received_value,
      coalesce((select sum(x.amount) from private.inventory_supplier_settlements x where x.purchase_id=po.purchase_id and x.branch_id=p_branch),0)::numeric settled_value,
      coalesce((select sum(ret.credit_note_amount_before_tax) from private.inventory_supplier_returns ret
        where ret.purchase_id=po.purchase_id and ret.branch_id=p_branch),0)::numeric credit_value,
      (select coalesce(sum(x.amount),0) from private.inventory_supplier_settlements x where x.purchase_id=po.purchase_id and x.branch_id=p_branch
        and x.recorded_at>=(effective_date-83)::timestamp at time zone zone_name) recent_settled_value,
      (select count(*) from private.inventory_supplier_settlements x where x.purchase_id=po.purchase_id and x.branch_id=p_branch
        and x.recorded_at>=(effective_date-83)::timestamp at time zone zone_name) payment_count,
      (select coalesce(sum(r.credit_note_amount_before_tax),0) from private.inventory_supplier_returns r where r.purchase_id=po.purchase_id and r.branch_id=p_branch
        and r.recorded_at>=(effective_date-83)::timestamp at time zone zone_name) recent_credit_base,
      (select count(*) from private.inventory_supplier_returns r where r.purchase_id=po.purchase_id and r.branch_id=p_branch
        and r.recorded_at>=(effective_date-83)::timestamp at time zone zone_name) credit_count
    from public.business_purchase_orders po where po.branch_id=p_branch
  ) x;
  base:=jsonb_set(base,'{supplier_settlement_reconciliation}',jsonb_build_object(
    'recorded_external_outflow_last_84_days',recent_paid,'recorded_external_settlement_count_last_84_days',row_count,
    'received_supplier_balance_payment_timing_unknown',received_unpaid,
    'recorded_supplier_credit_note_base_last_84_days',credit_base,
    'supplier_credit_note_count_last_84_days',credit_count,'supplier_credit_note_tax_inferred',false,
    'supplier_credit_note_is_cash',false,'received_balance_after_pre_tax_credit_notes_tax_still_unknown',true,
    'cashflow_projection_includes_supplier_settlements',false,'cashflow_projection_includes_supplier_credit_notes',false,'currency','EGP'),true);
  base:=jsonb_set(base,'{limitations}',coalesce(base->'limitations','[]'::jsonb)||
    jsonb_build_array('recorded_supplier_settlements_are_external_confirmations_not_transfers_initiated_by_the_app',
      'received_supplier_balances_without_recorded_payment_dates_are_disclosed_but_not_projected_as_known_timed_outflows',
      'supplier_settlements_are_not_operating_expenses_and_do_not_change_inventory_cogs',
      'supplier_credit_note_base_is_pre_tax_inventory_cost_only_and_is_not_cash_or_a_tax_determination'),true);
  return base;
end
$$;
revoke all on function private.owner_cash_flow_supplier_settlement_overlay(uuid,date) from public,anon,authenticated,service_role;
grant execute on function private.owner_cash_flow_supplier_settlement_overlay(uuid,date) to authenticated;

-- Expose supplier credit notes in the owner purchase report without treating
-- them as tax calculations, cash receipts, or operating income.
create or replace function private.owner_inventory_purchase_summary(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare zone_name text; lo timestamptz; hi timestamptz; received_count bigint; received_value numeric;
  received_units bigint; credit_count bigint; credit_value numeric; draft_count bigint; draft_value numeric;
  supplier_rows jsonb;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner'
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false)
     or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then
    raise exception 'Owner inventory purchase report access or date range is invalid' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active finance branch required' using errcode='22023'; end if;
  lo:=p_from::timestamp at time zone zone_name; hi:=(p_to+1)::timestamp at time zone zone_name;
  select count(distinct r.purchase_id),coalesce(sum(l.quantity*l.unit_cost),0),coalesce(sum(l.quantity),0)
    into received_count,received_value,received_units
    from public.business_inventory_receipts r join public.business_inventory_receipt_lines l using(receipt_id)
    where r.branch_id=p_branch and r.received_at>=lo and r.received_at<hi;
  select count(*),coalesce(sum(r.credit_note_amount_before_tax),0)
    into credit_count,credit_value from private.inventory_supplier_returns r
    where r.branch_id=p_branch and r.recorded_at>=lo and r.recorded_at<hi;
  select count(*),coalesce(sum(p.total_cost),0) into draft_count,draft_value
    from public.business_purchase_orders p where p.branch_id=p_branch and p.status='draft'
      and p.created_at>=lo and p.created_at<hi;
  select coalesce(jsonb_agg(jsonb_build_object('supplier_id',supplier_id,'supplier_name',supplier_name,
      'received_order_count',order_count,'received_inventory_value',inventory_value,
      'supplier_credit_note_count',return_count,'supplier_credit_note_value_before_tax',credit_base,
      'net_received_inventory_value_before_tax',inventory_value-credit_base)
      order by inventory_value+credit_base desc,supplier_name),'[]'::jsonb)
    into supplier_rows from (
      select supplier_id,supplier_name,sum(order_count)::bigint order_count,
        sum(inventory_value)::numeric(14,2) inventory_value,
        sum(return_count)::bigint return_count,sum(credit_base)::numeric(14,2) credit_base
      from (
        select s.supplier_id,s.name supplier_name,count(distinct p.purchase_id)::bigint order_count,
          coalesce(sum(l.quantity*l.unit_cost),0)::numeric(14,2) inventory_value,0::bigint return_count,0::numeric(14,2) credit_base
        from public.business_inventory_receipts r
        join public.business_inventory_receipt_lines l using(receipt_id)
        join public.business_purchase_orders p on p.purchase_id=r.purchase_id
        join public.business_suppliers s on s.supplier_id=p.supplier_id and s.branch_id=p_branch
        where r.branch_id=p_branch and r.received_at>=lo and r.received_at<hi
        group by s.supplier_id,s.name
        union all
        select s.supplier_id,s.name supplier_name,0::bigint,0::numeric(14,2),count(ret.return_id)::bigint,
          coalesce(sum(ret.credit_note_amount_before_tax),0)::numeric(14,2)
        from private.inventory_supplier_returns ret
        join public.business_suppliers s on s.supplier_id=ret.supplier_id and s.branch_id=ret.branch_id
        where ret.branch_id=p_branch and ret.recorded_at>=lo and ret.recorded_at<hi
        group by s.supplier_id,s.name
      ) movements group by supplier_id,supplier_name
      order by sum(inventory_value)+sum(credit_base) desc,supplier_name limit 50
    ) suppliers;
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,'currency','EGP',
    'received_order_count',received_count,'received_inventory_value',received_value,'received_units',received_units,
    'supplier_credit_note_count',credit_count,'supplier_credit_note_value_before_tax',credit_value,
    'net_received_inventory_value_before_tax',received_value-credit_value,
    'supplier_credit_note_tax_inferred',false,'supplier_credit_notes_are_cash',false,
    'draft_order_count',draft_count,'draft_order_value',draft_value,'by_supplier',supplier_rows,
    'basis','Actual immutable receipt quantities and unit costs by branch-local receipt date, with supplier return credit notes shown separately by record date at pre-tax inventory cost. Net received inventory movement is a presentation subtotal only; received inventory is not operating expense or proof of cash paid. Tax, cash payment, supplier payable timing, and operating expense are not inferred. Drafts are unreceived orders, not payables.');
end $$;
revoke all on function private.owner_inventory_purchase_summary(uuid,date,date) from public,anon,authenticated,service_role;
grant execute on function private.owner_inventory_purchase_summary(uuid,date,date) to authenticated;

notify pgrst,'reload schema';
commit;
