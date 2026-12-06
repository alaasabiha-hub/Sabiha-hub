begin;

-- Keep purchase history append-only while allowing one purchase to arrive in
-- multiple independently idempotent receipts. Existing full receipts are
-- represented as one receipt line per original purchase line.
alter table public.business_purchase_orders
  drop constraint if exists business_purchase_orders_status_check;
alter table public.business_purchase_orders
  add constraint business_purchase_orders_status_check
  check(status in('draft','ordered','partially_received','received','cancelled'));

alter table public.business_inventory_receipts
  drop constraint if exists business_inventory_receipts_purchase_id_key;
alter table public.business_inventory_receipts
  add column if not exists request_payload jsonb not null default '{}'::jsonb;
create index if not exists inventory_receipts_purchase_date
  on public.business_inventory_receipts(purchase_id,received_at,receipt_id);

create table if not exists public.business_inventory_receipt_lines(
  receipt_id uuid not null references public.business_inventory_receipts(receipt_id),
  purchase_id uuid not null references public.business_purchase_orders(purchase_id),
  item_id uuid not null references public.business_catalog_items(item_id),
  quantity integer not null check(quantity between 1 and 100000),
  unit_cost numeric(12,2) not null check(unit_cost>=0),
  primary key(receipt_id,item_id),
  foreign key(purchase_id,item_id)
    references public.business_purchase_lines(purchase_id,item_id)
);
alter table public.business_inventory_receipt_lines enable row level security;
revoke all on public.business_inventory_receipt_lines from public,anon,authenticated;
grant select on public.business_inventory_receipt_lines to authenticated;
grant all on public.business_inventory_receipt_lines to service_role;
create policy "Scoped inventory receipt line reads"
  on public.business_inventory_receipt_lines for select to authenticated
  using(exists(select 1 from public.business_inventory_receipts r
    where r.receipt_id=business_inventory_receipt_lines.receipt_id
      and private.can_inventory_branch(r.branch_id)));
create trigger immutable_inventory_receipt
  before update or delete on public.business_inventory_receipts
  for each row execute function private.immutable_loyalty_policy();
create trigger immutable_inventory_receipt_line
  before update or delete on public.business_inventory_receipt_lines
  for each row execute function private.immutable_loyalty_policy();

insert into public.business_inventory_receipt_lines(receipt_id,purchase_id,item_id,quantity,unit_cost)
select r.receipt_id,r.purchase_id,l.item_id,l.quantity,l.unit_cost
from public.business_inventory_receipts r
join public.business_purchase_lines l using(purchase_id)
on conflict(receipt_id,item_id) do nothing;
update public.business_inventory_receipts r
set request_payload=jsonb_build_object('purchase_id',r.purchase_id,'lines',coalesce((
  select jsonb_agg(jsonb_build_object('item_id',l.item_id,'quantity',l.quantity)
    order by l.item_id)
  from public.business_inventory_receipt_lines l where l.receipt_id=r.receipt_id
),'[]'::jsonb))
where r.request_payload='{}'::jsonb;

create or replace function private.receive_inventory_purchase(
  p_request uuid,p_purchase uuid,p_lines jsonb
) returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare
  po public.business_purchase_orders%rowtype;
  prior public.business_inventory_receipts%rowtype;
  line jsonb; normalized jsonb; payload jsonb; total_lines integer;
  v_item_id uuid; qty numeric; remaining integer; before_q integer; after_q integer;
  changed_lines integer:=0; all_received boolean;
begin
  if auth.uid() is null or p_request is null or p_purchase is null
     or jsonb_typeof(p_lines) is distinct from 'array'
     or jsonb_array_length(p_lines) not between 1 and 50 then
    raise exception 'Authenticated receipt and line quantities required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('inventory-receipt:'||p_request::text,0));
  select * into po from public.business_purchase_orders
    where purchase_id=p_purchase for update;
  if not found or not coalesce(private.can_inventory_branch(po.branch_id),false) then
    raise exception 'Inventory branch access required' using errcode='42501';
  end if;

  if exists(select 1 from jsonb_array_elements(p_lines) x
      where jsonb_typeof(x.value) is distinct from 'object'
        or jsonb_typeof(x.value->'item_id') is distinct from 'string'
        or jsonb_typeof(x.value->'quantity') is distinct from 'number'
        or (x.value->>'quantity')::numeric<>trunc((x.value->>'quantity')::numeric)
        or (x.value->>'quantity')::numeric not between 1 and 100000)
     or exists(select 1 from jsonb_array_elements(p_lines) x
        group by x.value->>'item_id' having count(*)>1) then
    raise exception 'Receipt lines must contain unique products and positive integer quantities';
  end if;
  select jsonb_agg(jsonb_build_object('item_id',(x.value->>'item_id')::uuid,
           'quantity',(x.value->>'quantity')::integer)
           order by (x.value->>'item_id')::uuid),count(*)
    into normalized,total_lines from jsonb_array_elements(p_lines) x;
  payload:=jsonb_build_object('purchase_id',p_purchase,'lines',normalized);

  select * into prior from public.business_inventory_receipts
    where receipt_id=p_request for update;
  if found then
    if prior.purchase_id<>p_purchase or prior.request_payload<>payload then
      raise exception 'Receipt request already used with different purchase or quantities';
    end if;
    return prior.receipt_id;
  end if;
  if exists(select 1 from public.business_inventory_receipts
      where receipt_id=p_request or request_payload->>'request_id'=p_request::text) then
    raise exception 'Receipt request already used';
  end if;
  if po.status not in('draft','ordered','partially_received') then
    raise exception 'Open purchase required for receipt';
  end if;

  -- Validate every requested quantity against the unreceived balance before
  -- writing any stock movement.
  for line in select value from jsonb_array_elements(normalized) loop
    v_item_id:=(line->>'item_id')::uuid; qty:=(line->>'quantity')::numeric;
    select l.quantity-coalesce(sum(r.quantity),0)::integer into remaining
    from public.business_purchase_lines l
    left join public.business_inventory_receipt_lines r
      on r.purchase_id=l.purchase_id and r.item_id=l.item_id
    where l.purchase_id=p_purchase and l.item_id=v_item_id group by l.quantity;
    if remaining is null or remaining<=0 or qty>remaining then
      raise exception 'Receipt quantity exceeds the remaining purchase quantity';
    end if;
    if not exists(select 1 from public.business_catalog_items c
      where c.item_id=v_item_id and c.branch_id=po.branch_id and c.item_type='product'
        and c.stock_quantity is not null) then
      raise exception 'Counted product required before receipt';
    end if;
  end loop;

  insert into public.business_inventory_receipts(receipt_id,purchase_id,branch_id,
      received_by,request_payload)
    values(p_request,p_purchase,po.branch_id,auth.uid(),payload);
  for line in select value from jsonb_array_elements(normalized) order by value->>'item_id' loop
    v_item_id:=(line->>'item_id')::uuid; qty:=(line->>'quantity')::numeric;
    select c.stock_quantity into before_q from public.business_catalog_items c
      where c.item_id=v_item_id and c.branch_id=po.branch_id for update;
    after_q:=before_q+qty::integer;
    update public.business_catalog_items set stock_quantity=after_q,updated_at=now()
      where item_id=v_item_id and branch_id=po.branch_id;
    insert into public.business_inventory_receipt_lines(receipt_id,purchase_id,item_id,quantity,unit_cost)
      select p_request,p_purchase,l.item_id,qty::integer,l.unit_cost
      from public.business_purchase_lines l
      where l.purchase_id=p_purchase and l.item_id=v_item_id;
    insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,
      before_quantity,after_quantity,purchase_id,reason,actor_id)
      values(p_request,po.branch_id,v_item_id,'purchase_receipt',before_q,after_q,p_purchase,
        'Purchase receipt',auth.uid());
    changed_lines:=changed_lines+1;
  end loop;
  select not exists(
    select 1 from public.business_purchase_lines l
    where l.purchase_id=p_purchase and l.quantity>coalesce((
      select sum(r.quantity) from public.business_inventory_receipt_lines r
      where r.purchase_id=p_purchase and r.item_id=l.item_id),0)
  ) into all_received;
  update public.business_purchase_orders set
    status=case when all_received then 'received' else 'partially_received' end,
    received_at=case when all_received then coalesce(received_at,now()) else null end
    where purchase_id=p_purchase;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
    values(auth.uid()::text,auth.uid(),'receive_purchase','business_purchase_orders',
      p_purchase::text,po.branch_id,jsonb_build_object('receipt',p_request,
        'lines',normalized,'complete',all_received));
  return p_request;
end $$;
revoke all on function private.receive_inventory_purchase(uuid,uuid,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function private.receive_inventory_purchase(uuid,uuid,jsonb) to authenticated;

create or replace function private.receive_inventory_purchase(p_request uuid,p_purchase uuid)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare existing public.business_inventory_receipts%rowtype; lines jsonb;
begin
  if auth.uid() is null or p_request is null or p_purchase is null then
    raise exception 'Authenticated receipt request required' using errcode='42501';
  end if;
  select * into existing from public.business_inventory_receipts where receipt_id=p_request;
  if found then
    if existing.purchase_id<>p_purchase then raise exception 'Receipt request used for another purchase'; end if;
    return p_request;
  end if;
  select jsonb_agg(jsonb_build_object('item_id',l.item_id,'quantity',
      l.quantity-coalesce((select sum(r.quantity) from public.business_inventory_receipt_lines r
        where r.purchase_id=l.purchase_id and r.item_id=l.item_id),0)) order by l.item_id)
    into lines from public.business_purchase_lines l
    where l.purchase_id=p_purchase and l.quantity>coalesce((
      select sum(r.quantity) from public.business_inventory_receipt_lines r
      where r.purchase_id=l.purchase_id and r.item_id=l.item_id),0);
  if coalesce(jsonb_array_length(lines),0)=0 then
    raise exception 'No unreceived purchase quantities remain';
  end if;
  return private.receive_inventory_purchase(p_request,p_purchase,lines);
end $$;
revoke all on function private.receive_inventory_purchase(uuid,uuid)
  from public,anon,authenticated,service_role;
grant execute on function private.receive_inventory_purchase(uuid,uuid) to authenticated;

create or replace function public.receive_inventory_purchase(p_request uuid,p_purchase uuid)
returns uuid language sql security invoker set search_path=pg_catalog as $$
  select private.receive_inventory_purchase(p_request,p_purchase)
$$;
create function public.receive_inventory_purchase(p_request uuid,p_purchase uuid,p_lines jsonb)
returns uuid language sql security invoker set search_path=pg_catalog as $$
  select private.receive_inventory_purchase(p_request,p_purchase,p_lines)
$$;
revoke all on function public.receive_inventory_purchase(uuid,uuid),
  public.receive_inventory_purchase(uuid,uuid,jsonb) from public,anon;
grant execute on function public.receive_inventory_purchase(uuid,uuid),
  public.receive_inventory_purchase(uuid,uuid,jsonb) to authenticated;

create or replace function private.mark_inventory_purchase_ordered(p_request uuid,p_purchase uuid,p_eta date)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare po public.business_purchase_orders%rowtype;
begin
  if auth.uid() is null or p_request is null or p_eta is null then
    raise exception 'Authenticated order confirmation required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('inventory-order:'||p_request::text,0));
  select * into po from public.business_purchase_orders where purchase_id=p_purchase for update;
  if not found or not coalesce(private.can_inventory_branch(po.branch_id),false) then
    raise exception 'Inventory branch access required' using errcode='42501';
  end if;
  if exists(select 1 from public.business_purchase_orders where order_request=p_request and purchase_id<>p_purchase) then
    raise exception 'Order request already used' using errcode='22023';
  end if;
  if po.order_request is not null then
    if po.order_request<>p_request or po.expected_receipt_date is distinct from p_eta then
      raise exception 'Order confirmation payload mismatch' using errcode='22023';
    end if;
    return po.purchase_id;
  end if;
  if po.status not in('draft','partially_received') or p_eta<current_date or p_eta>current_date+365 then
    raise exception 'Valid open purchase and expected receipt date required' using errcode='22023';
  end if;
  update public.business_purchase_orders set
    status=case when status='partially_received' then status else 'ordered' end,
    order_request=p_request,expected_receipt_date=p_eta where purchase_id=p_purchase;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(auth.uid()::text,auth.uid(),'place_purchase_order','business_purchase_orders',p_purchase::text,po.branch_id,
      'Supplier order confirmed',jsonb_build_object('expected_receipt_date',p_eta));
  return p_purchase;
end $$;

create or replace function private.cancel_inventory_purchase(p_request uuid,p_purchase uuid,p_reason text)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare po public.business_purchase_orders%rowtype;
begin
  if auth.uid() is null or p_request is null or p_reason is null or length(trim(p_reason)) not between 5 and 300 then
    raise exception 'Authenticated cancellation and reason required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request::text,0));
  select * into po from public.business_purchase_orders where purchase_id=p_purchase for update;
  if not found or not coalesce(private.can_inventory_branch(po.branch_id),false) then
    raise exception 'Inventory branch access required' using errcode='42501';
  end if;
  if exists(select 1 from public.business_purchase_orders where cancel_request=p_request and purchase_id<>p_purchase) then
    raise exception 'Cancellation request already used';
  end if;
  if po.status='cancelled' then
    if po.cancel_request<>p_request or po.cancel_reason<>trim(p_reason) then raise exception 'Cancellation payload mismatch'; end if;
    return p_purchase;
  end if;
  if po.status not in('draft','ordered','partially_received') then
    raise exception 'Closed purchase cannot be cancelled';
  end if;
  update public.business_purchase_orders set status='cancelled',cancel_request=p_request,
    cancelled_at=now(),cancel_reason=trim(p_reason) where purchase_id=p_purchase;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(auth.uid()::text,auth.uid(),'cancel_purchase','business_purchase_orders',p_purchase::text,
      po.branch_id,trim(p_reason),jsonb_build_object('received_value_retained',true));
  return p_purchase;
end $$;

create or replace function private.inventory_context(p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare selected uuid; branches jsonb; products jsonb; suppliers jsonb; purchases jsonb; movements jsonb;
begin
  if auth.uid() is null then raise exception 'Inventory access required' using errcode='42501'; end if;
  selected:=coalesce(p_branch,public.default_branch_id());
  if selected is null or not coalesce(private.can_inventory_branch(selected),false) then raise exception 'Inventory branch access required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('branch_id',branch_id,'name_ar',name_ar,'name_en',name_en) order by is_default desc,name_ar),'[]') into branches from public.business_branches where private.can_inventory_branch(branch_id);
  select coalesce(jsonb_agg(jsonb_build_object('item_id',item_id,'name',name,'stock_quantity',stock_quantity,'is_active',is_active,'supplier_lead_time_days',supplier_lead_time_days,'minimum_order_quantity',minimum_order_quantity) order by name),'[]') into products from public.business_catalog_items where branch_id=selected and item_type='product';
  select coalesce(jsonb_agg(jsonb_build_object('supplier_id',supplier_id,'branch_id',branch_id,'name',name,'phone',phone,'tax_reference',tax_reference,'address',address,'contact_name',contact_name,'notes',notes,'is_active',is_active,'updated_at',updated_at) order by name),'[]') into suppliers from public.business_suppliers where branch_id=selected;
  select coalesce(jsonb_agg(to_jsonb(p) order by created_at desc),'[]') into purchases from (
    select po.purchase_id,po.invoice_reference,po.status,po.total_cost,po.created_at,po.received_at,po.expected_receipt_date,po.order_request,po.cancelled_at,po.cancel_reason,s.name supplier_name,
      (select jsonb_agg(jsonb_build_object('name',l.item_name,'quantity',l.quantity,
        'received_quantity',coalesce((select sum(rl.quantity) from public.business_inventory_receipt_lines rl where rl.purchase_id=po.purchase_id and rl.item_id=l.item_id),0),
        'remaining_quantity',greatest(0,l.quantity-coalesce((select sum(rl.quantity) from public.business_inventory_receipt_lines rl where rl.purchase_id=po.purchase_id and rl.item_id=l.item_id),0)),
        'unit_cost',l.unit_cost,'item_id',l.item_id,'supplier_lead_time_days',c.supplier_lead_time_days,'minimum_order_quantity',c.minimum_order_quantity) order by l.item_name)
        from public.business_purchase_lines l join public.business_catalog_items c on c.item_id=l.item_id and c.branch_id=po.branch_id where l.purchase_id=po.purchase_id) lines,
      (select coalesce(jsonb_agg(jsonb_build_object(
        'receipt_id',r.receipt_id,
        'received_at',r.received_at,
        'received_by_name',coalesce(receiver.full_name,''),
        'items',(select coalesce(jsonb_agg(jsonb_build_object(
          'item_id',rl.item_id,'name',c.name,'quantity',rl.quantity,'unit_cost',rl.unit_cost
        ) order by c.name,rl.item_id),'[]'::jsonb)
          from public.business_inventory_receipt_lines rl
          join public.business_catalog_items c on c.item_id=rl.item_id and c.branch_id=r.branch_id
          where rl.receipt_id=r.receipt_id)
      ) order by r.received_at,r.receipt_id),'[]'::jsonb)
        from public.business_inventory_receipts r
        left join public.staff_profiles receiver on receiver.user_id=r.received_by
        where r.purchase_id=po.purchase_id) receipt_history
    from public.business_purchase_orders po join public.business_suppliers s using(supplier_id)
    where po.branch_id=selected order by po.created_at desc limit 100
  ) p;
  select coalesce(jsonb_agg(to_jsonb(m) order by created_at desc),'[]') into movements from (
    select m.movement_id,m.event_type,m.before_quantity,m.after_quantity,m.reason,m.created_at,c.name
    from public.business_inventory_movements m join public.business_catalog_items c using(item_id)
    where m.branch_id=selected order by m.created_at desc limit 100
  ) m;
  return jsonb_build_object('branch_id',selected,'branches',branches,'products',products,'suppliers',suppliers,'purchases',purchases,'movements',movements,'history_limit',100,'currency','EGP');
end $$;

create or replace function private.owner_inventory_replenishment_recommendations(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare v_timezone text; v_as_of date; v_lo timestamptz; v_hi timestamptz; v_eligible bigint; v_items jsonb;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner' or p_branch is null then
    raise exception 'Owner inventory recommendation access is invalid' using errcode='42501';
  end if;
  select coalesce(nullif(b.time_zone,''),'Africa/Cairo') into v_timezone
    from public.business_branches b where b.branch_id=p_branch and b.is_active;
  if v_timezone is null then raise exception 'Active branch required' using errcode='22023'; end if;
  v_as_of:=(clock_timestamp() at time zone v_timezone)::date;
  v_lo:=(v_as_of-27)::timestamp at time zone v_timezone;
  v_hi:=(v_as_of+1)::timestamp at time zone v_timezone;
  with usage as (
    select m.item_id,sum(greatest(coalesce(m.before_quantity,0)-m.after_quantity,0))::numeric used_units,
      count(*)::bigint movement_count,count(distinct (m.created_at at time zone v_timezone)::date)::bigint active_days
    from public.business_inventory_movements m where m.branch_id=p_branch
      and m.event_type in('pos_sale','service_use') and m.created_at>=v_lo and m.created_at<v_hi
    group by m.item_id
  ), incoming as (
    select l.item_id,coalesce(sum(greatest(0,l.quantity-coalesce((
      select sum(r.quantity) from public.business_inventory_receipt_lines r
      where r.purchase_id=l.purchase_id and r.item_id=l.item_id),0))),0)::bigint incoming_units
    from public.business_purchase_orders po join public.business_purchase_lines l using(purchase_id)
    where po.branch_id=p_branch and po.status in('ordered','partially_received')
      and po.order_request is not null group by l.item_id
  ), candidates as (
    select c.item_id,c.name name_ar,coalesce(nullif(c.name_en,''),c.name) name_en,
      c.stock_quantity current_stock,coalesce(i.incoming_units,0)::bigint incoming_units,
      u.used_units consumed_units_28d,c.supplier_lead_time_days,c.minimum_order_quantity,
      ceil(u.used_units/28*(c.supplier_lead_time_days+14))::integer target_stock,
      greatest(0,ceil(u.used_units/28*(c.supplier_lead_time_days+14))
        -c.stock_quantity-coalesce(i.incoming_units,0))::integer raw_units,
      u.movement_count,u.active_days
    from public.business_catalog_items c join usage u using(item_id) left join incoming i using(item_id)
    where c.branch_id=p_branch and c.item_type='product' and c.is_active
      and c.stock_quantity is not null and u.used_units>0
      and u.movement_count>=5 and u.active_days>=3
  ), recommended as (
    select *,case when raw_units=0 then 0
      else ceil(raw_units::numeric/minimum_order_quantity)*minimum_order_quantity end::integer units_to_review
    from candidates
  )
  select count(*)::bigint,coalesce(jsonb_agg(jsonb_build_object('item_id',item_id,'name_ar',name_ar,'name_en',name_en,
      'current_stock',current_stock,'incoming_units',incoming_units,'consumed_units_28d',consumed_units_28d,
      'supplier_lead_time_days',supplier_lead_time_days,'minimum_order_quantity',minimum_order_quantity,
      'target_stock',target_stock,'units_to_review',units_to_review,'movement_count',movement_count,'active_days',active_days)
      order by units_to_review desc,name_en,item_id) filter(where units_to_review>0),'[]'::jsonb)
    into v_eligible,v_items from recommended;
  return jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch','as_of',v_as_of,
    'usage_days',28,'target_days',14,'safety_stock_days',14,'eligible_products',v_eligible,
    'recommendations',v_items,'limitations',jsonb_build_array(
      'recommendations_are_review_quantities_not_purchase_orders',
      'only_supplier_confirmed_unreceived_quantities_are_counted_as_incoming',
      'draft_purchase_orders_are_not_assumed_to_be_placed',
      'uses_recorded_pos_sale_and_service_use_movements_only',
      'requires_five_movements_across_three_days_per_product',
      'demand_rate_is_a_28_day_average_and_does_not_adjust_for_seasonality'));
end $$;

create or replace function private.owner_inventory_purchase_summary(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare zone_name text; lo timestamptz; hi timestamptz; received_count bigint; received_value numeric; received_units bigint; draft_count bigint; draft_value numeric; supplier_rows jsonb;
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
  select count(*),coalesce(sum(p.total_cost),0) into draft_count,draft_value
    from public.business_purchase_orders p where p.branch_id=p_branch and p.status='draft'
      and p.created_at>=lo and p.created_at<hi;
  select coalesce(jsonb_agg(jsonb_build_object('supplier_id',supplier_id,'supplier_name',supplier_name,
      'received_order_count',order_count,'received_inventory_value',inventory_value) order by inventory_value desc,supplier_name),'[]'::jsonb)
    into supplier_rows from (
      select s.supplier_id,s.name supplier_name,count(distinct p.purchase_id) order_count,
        sum(l.quantity*l.unit_cost) inventory_value
      from public.business_inventory_receipts r join public.business_inventory_receipt_lines l using(receipt_id)
      join public.business_purchase_orders p on p.purchase_id=r.purchase_id
      join public.business_suppliers s on s.supplier_id=p.supplier_id and s.branch_id=p_branch
      where r.branch_id=p_branch and r.received_at>=lo and r.received_at<hi group by s.supplier_id,s.name
      order by sum(l.quantity*l.unit_cost) desc,s.name limit 50
    ) suppliers;
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,'currency','EGP',
    'received_order_count',received_count,'received_inventory_value',received_value,'received_units',received_units,
    'draft_order_count',draft_count,'draft_order_value',draft_value,'by_supplier',supplier_rows,
    'basis','Actual immutable received quantities times purchase-line unit cost by branch-local receipt date. Partial receipts are valued only as received; received inventory is not operating expense or proof of cash paid. Drafts are unreceived orders, not payables.');
end $$;

create or replace function public.get_owner_inventory_purchase_summary(p_branch uuid,p_from date,p_to date)
returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_inventory_purchase_summary(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_inventory_purchase_summary(uuid,date,date) from public,anon;
grant execute on function public.get_owner_inventory_purchase_summary(uuid,date,date) to authenticated;

notify pgrst,'reload schema';
commit;
