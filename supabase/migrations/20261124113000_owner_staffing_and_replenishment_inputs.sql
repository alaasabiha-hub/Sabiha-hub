begin;

-- Catalog inputs are branch-specific because catalog rows are branch-specific.
alter table public.business_catalog_items
  add column if not exists staffing_units integer not null default 1
    check (staffing_units between 1 and 50),
  add column if not exists supplier_lead_time_days integer not null default 0
    check (supplier_lead_time_days between 0 and 365),
  add column if not exists minimum_order_quantity integer not null default 1
    check (minimum_order_quantity between 1 and 1000000);

alter table public.business_purchase_orders
  drop constraint if exists business_purchase_orders_status_check;
alter table public.business_purchase_orders
  add constraint business_purchase_orders_status_check
    check (status in ('draft','ordered','received','cancelled'));
alter table public.business_purchase_orders
  add column if not exists expected_receipt_date date,
  add column if not exists order_request uuid unique;

-- Preserve the owner-only edit controls and optimistic revision/idempotency
-- checks while accepting the three new branch-local operating inputs.
create or replace function private.save_owner_catalog_item(
  p_request uuid,p_branch uuid,p_item uuid,p_expected_revision text,
  p_spec jsonb,p_reason text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare
  actor uuid; payload jsonb; prior private.owner_catalog_edit_commands;
  original public.business_catalog_items; id uuid:=coalesce(p_item,gen_random_uuid());
  result jsonb; staffing integer; lead_days integer; minimum_qty integer;
begin
  actor:=private.require_owner_tax_branch(p_branch);
  if p_request is null or jsonb_typeof(p_spec) is distinct from 'object'
     or (select count(*) from jsonb_object_keys(p_spec))<>14
     or not (p_spec ?& array['item_type','name','name_en','description','description_en','price',
       'duration_minutes','staffing_units','supplier_lead_time_days','minimum_order_quantity',
       'is_active','is_public','image_url','category'])
     or p_spec->>'item_type' not in('service','product')
     or jsonb_typeof(p_spec->'name') is distinct from 'string'
     or jsonb_typeof(p_spec->'name_en') is distinct from 'string'
     or length(trim(p_spec->>'name')) not between 1 and 160
     or length(trim(p_spec->>'name_en')) not between 1 and 160
     or jsonb_typeof(p_spec->'price') is distinct from 'number'
     or (p_spec->>'price')::numeric<0
     or (p_spec->>'price')::numeric<>round((p_spec->>'price')::numeric,2)
     or jsonb_typeof(p_spec->'duration_minutes') is distinct from 'number'
     or (p_spec->>'duration_minutes')::numeric not between 1 and 1440
     or (p_spec->>'duration_minutes')::numeric<>trunc((p_spec->>'duration_minutes')::numeric)
     or jsonb_typeof(p_spec->'is_active') is distinct from 'boolean'
     or jsonb_typeof(p_spec->'is_public') is distinct from 'boolean'
     or (p_spec->>'description' is not null and (jsonb_typeof(p_spec->'description') is distinct from 'string' or length(p_spec->>'description')>2000))
     or (p_spec->>'description_en' is not null and (jsonb_typeof(p_spec->'description_en') is distinct from 'string' or length(p_spec->>'description_en')>2000))
     or (p_spec->>'category' is not null and (jsonb_typeof(p_spec->'category') is distinct from 'string' or length(p_spec->>'category')>100))
     or (p_spec->>'image_url' is not null and (jsonb_typeof(p_spec->'image_url') is distinct from 'string' or length(p_spec->>'image_url')>2048 or p_spec->>'image_url' !~ '^https://[^[:space:]]+$'))
     or length(trim(coalesce(p_reason,''))) not between 5 and 500 then
    raise exception 'Explicit valid bilingual catalogue item required' using errcode='22023';
  end if;
  if p_spec->>'item_type'='service' then
    if jsonb_typeof(p_spec->'staffing_units') is distinct from 'number'
       or (p_spec->>'staffing_units')::numeric not between 1 and 50
       or (p_spec->>'staffing_units')::numeric<>trunc((p_spec->>'staffing_units')::numeric)
       or p_spec->'supplier_lead_time_days'<>'null'::jsonb
       or p_spec->'minimum_order_quantity'<>'null'::jsonb then
      raise exception 'Service staffing and product reorder inputs are invalid' using errcode='22023';
    end if;
    staffing:=(p_spec->>'staffing_units')::integer; lead_days:=0; minimum_qty:=1;
  else
    if jsonb_typeof(p_spec->'staffing_units') is distinct from 'null'
       or jsonb_typeof(p_spec->'supplier_lead_time_days') is distinct from 'number'
       or (p_spec->>'supplier_lead_time_days')::numeric not between 0 and 365
       or (p_spec->>'supplier_lead_time_days')::numeric<>trunc((p_spec->>'supplier_lead_time_days')::numeric)
       or jsonb_typeof(p_spec->'minimum_order_quantity') is distinct from 'number'
       or (p_spec->>'minimum_order_quantity')::numeric not between 1 and 1000000
       or (p_spec->>'minimum_order_quantity')::numeric<>trunc((p_spec->>'minimum_order_quantity')::numeric) then
      raise exception 'Service staffing and product reorder inputs are invalid' using errcode='22023';
    end if;
    staffing:=1; lead_days:=(p_spec->>'supplier_lead_time_days')::integer;
    minimum_qty:=(p_spec->>'minimum_order_quantity')::integer;
  end if;
  payload:=jsonb_build_object('branch',p_branch,'item',p_item,'revision',p_expected_revision,'spec',p_spec,'reason',trim(p_reason));
  perform pg_advisory_xact_lock(hashtextextended('owner-catalog-edit:'||p_request,0));
  select * into prior from private.owner_catalog_edit_commands where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.payload<>payload then raise exception 'Request payload mismatch' using errcode='22023'; end if;
    return prior.result;
  end if;
  if p_item is not null then
    select * into original from public.business_catalog_items where item_id=p_item and branch_id=p_branch for update;
    if not found then raise exception 'Catalogue item outside owner branch' using errcode='42501'; end if;
    if private.owner_catalog_revision(p_item) is distinct from p_expected_revision then raise exception 'Catalogue item changed; reload before saving' using errcode='40001'; end if;
    if original.item_type<>p_spec->>'item_type' then raise exception 'Existing item kind is retained; create a new item instead' using errcode='22023'; end if;
    update public.business_catalog_items set name=trim(p_spec->>'name'),name_en=trim(p_spec->>'name_en'),
      description=p_spec->>'description',description_en=p_spec->>'description_en',price=(p_spec->>'price')::numeric,
      duration_minutes=(p_spec->>'duration_minutes')::integer,staffing_units=staffing,
      supplier_lead_time_days=lead_days,minimum_order_quantity=minimum_qty,
      is_active=(p_spec->>'is_active')::boolean,is_public=(p_spec->>'is_public')::boolean,
      image_url=p_spec->>'image_url',category=p_spec->>'category',updated_at=clock_timestamp()
      where item_id=p_item;
  else
    if p_expected_revision is not null then raise exception 'New item has no prior revision' using errcode='22023'; end if;
    insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,description,description_en,
      price,duration_minutes,staffing_units,supplier_lead_time_days,minimum_order_quantity,
      is_active,is_public,image_url,category,stock_quantity)
    values(id,p_branch,p_spec->>'item_type',trim(p_spec->>'name'),trim(p_spec->>'name_en'),p_spec->>'description',
      p_spec->>'description_en',(p_spec->>'price')::numeric,(p_spec->>'duration_minutes')::integer,
      staffing,lead_days,minimum_qty,(p_spec->>'is_active')::boolean,(p_spec->>'is_public')::boolean,
      p_spec->>'image_url',p_spec->>'category',0);
  end if;
  result:=jsonb_build_object('item_id',id,'revision',private.owner_catalog_revision(id),'issued_invoices_unchanged',true);
  insert into private.owner_catalog_edit_commands values(p_request,actor,payload,result,clock_timestamp());
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data,reason)
  values(actor::text,actor,'owner_catalog_item_saved','catalog_item',id::text,p_branch,to_jsonb(original),p_spec||result,trim(p_reason));
  return result;
end $$;

create or replace function private.get_owner_catalog_items(p_branch uuid default null,p_after uuid default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare b uuid; items jsonb; classes jsonb;
begin
  if not coalesce(private.has_live_invoice_session(),false) or private.active_staff_role() is distinct from 'owner' then
    raise exception 'Current owner session required' using errcode='42501';
  end if;
  b:=p_branch;
  if b is null then select branch_id into b from public.business_branches where is_default and is_active; end if;
  perform private.require_owner_tax_branch(b);
  select coalesce(jsonb_agg(jsonb_build_object('class_code',class_code,'name_ar',name_ar,'name_en',name_en,'is_active',is_active) order by class_code),'[]'::jsonb)
    into classes from private.business_vehicle_classes;
  select coalesce(jsonb_agg(to_jsonb(x)||jsonb_build_object('vehicle_prices',coalesce(x.vehicle_prices,'{}'::jsonb)) order by item_id),'[]'::jsonb)
    into items from (
      select c.item_id,c.item_type,c.name,c.name_en,c.description,c.description_en,c.price,c.duration_minutes,
        c.staffing_units,c.supplier_lead_time_days,c.minimum_order_quantity,c.is_active,c.is_public,c.image_url,c.category,
        c.stock_quantity,private.owner_catalog_revision(c.item_id) revision,
        (select jsonb_object_agg(p.class_code,p.price) from private.business_service_vehicle_prices p where p.branch_id=b and p.item_id=c.item_id) vehicle_prices
      from public.business_catalog_items c where c.branch_id=b and (p_after is null or c.item_id>p_after)
      order by c.item_id limit 101
    ) x;
  return jsonb_build_object('branch',b,'items',case when jsonb_array_length(items)>100 then items-100 else items end,
    'has_more',jsonb_array_length(items)>100,'vehicle_classes',classes);
end $$;

-- Explicit catalogue copies seed independent branch-local staffing and
-- supplier settings. Product stock always starts at zero on the destination.
create or replace function private.copy_branch_prices(p_from uuid,p_to uuid) returns integer
language plpgsql security definer set search_path=pg_catalog as $$
declare v_count integer;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner'
     or p_from is null or p_to is null or p_from=p_to
     or not coalesce(private.can_access_branch(p_from),false)
     or not coalesce(private.can_access_branch(p_to),false) then
    raise exception 'Owner access to two different branches required' using errcode='42501';
  end if;
  insert into public.business_catalog_items(
    branch_id,catalog_key,item_type,name,description,category,vehicle_type,price,
    stock_quantity,is_active,is_public,duration_minutes,resource_key,staffing_units,
    supplier_lead_time_days,minimum_order_quantity
  )
  select p_to,catalog_key,item_type,name,description,category,vehicle_type,price,
    case when item_type='product' then 0 end,is_active,is_public,duration_minutes,
    resource_key,staffing_units,supplier_lead_time_days,minimum_order_quantity
  from public.business_catalog_items where branch_id=p_from
  on conflict(branch_id,catalog_key) do update set
    price=excluded.price,duration_minutes=excluded.duration_minutes,
    resource_key=excluded.resource_key,staffing_units=excluded.staffing_units,
    supplier_lead_time_days=excluded.supplier_lead_time_days,
    minimum_order_quantity=excluded.minimum_order_quantity,updated_at=now();
  get diagnostics v_count=row_count;
  return v_count;
end $$;
revoke all on function private.copy_branch_prices(uuid,uuid) from public,anon;
grant execute on function private.copy_branch_prices(uuid,uuid) to authenticated;
create or replace function public.copy_branch_prices(p_from uuid,p_to uuid) returns integer
language sql security invoker set search_path=pg_catalog as $$select private.copy_branch_prices(p_from,p_to)$$;
revoke all on function public.copy_branch_prices(uuid,uuid) from public,anon,service_role;
grant execute on function public.copy_branch_prices(uuid,uuid) to authenticated;

-- Only a manager-confirmed order is treated as incoming stock. Drafts are not
-- assumed to have been placed with the supplier.
create function private.mark_inventory_purchase_ordered(p_request uuid,p_purchase uuid,p_eta date) returns uuid
language plpgsql security definer set search_path=pg_catalog as $$
declare po public.business_purchase_orders%rowtype;
begin
  if auth.uid() is null or p_request is null or p_eta is null then raise exception 'Authenticated order confirmation required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('inventory-order:'||p_request::text,0));
  select * into po from public.business_purchase_orders where purchase_id=p_purchase for update;
  if not found or not coalesce(private.can_inventory_branch(po.branch_id),false) then raise exception 'Inventory branch access required' using errcode='42501'; end if;
  if exists(select 1 from public.business_purchase_orders where order_request=p_request and purchase_id<>p_purchase) then raise exception 'Order request already used' using errcode='22023'; end if;
  if po.order_request is not null then
    if po.order_request<>p_request or po.expected_receipt_date is distinct from p_eta then raise exception 'Order confirmation payload mismatch' using errcode='22023'; end if;
    return po.purchase_id;
  end if;
  if po.status<>'draft' or p_eta<current_date or p_eta>current_date+365 then raise exception 'Valid draft purchase and expected receipt date required' using errcode='22023'; end if;
  update public.business_purchase_orders set status='ordered',order_request=p_request,expected_receipt_date=p_eta where purchase_id=p_purchase;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
  values(auth.uid()::text,auth.uid(),'place_purchase_order','business_purchase_orders',p_purchase::text,po.branch_id,
    'Supplier order confirmed',jsonb_build_object('expected_receipt_date',p_eta));
  return p_purchase;
end $$;
revoke all on function private.mark_inventory_purchase_ordered(uuid,uuid,date) from public,anon,authenticated,service_role;
grant execute on function private.mark_inventory_purchase_ordered(uuid,uuid,date) to authenticated;
create function public.mark_inventory_purchase_ordered(p_request uuid,p_purchase uuid,p_eta date) returns uuid
language sql security invoker set search_path=pg_catalog as $$select private.mark_inventory_purchase_ordered(p_request,p_purchase,p_eta)$$;
revoke all on function public.mark_inventory_purchase_ordered(uuid,uuid,date) from public,anon,service_role;
grant execute on function public.mark_inventory_purchase_ordered(uuid,uuid,date) to authenticated;

create or replace function private.receive_inventory_purchase(p_request uuid,p_purchase uuid) returns uuid
language plpgsql security definer set search_path=pg_catalog as $$
declare po public.business_purchase_orders%rowtype; receipt public.business_inventory_receipts%rowtype; line record; before_q integer; after_q integer;
begin
  if auth.uid() is null or p_request is null then raise exception 'Authenticated receipt request required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request::text,0));
  select * into po from public.business_purchase_orders where purchase_id=p_purchase for update;
  if not found or not coalesce(private.can_inventory_branch(po.branch_id),false) then raise exception 'Inventory branch access required' using errcode='42501'; end if;
  select * into receipt from public.business_inventory_receipts where receipt_id=p_request;
  if found and receipt.purchase_id<>p_purchase then raise exception 'Receipt request used for another purchase'; end if;
  select * into receipt from public.business_inventory_receipts where purchase_id=p_purchase;
  if found then return receipt.receipt_id; end if;
  if po.status not in('draft','ordered') then raise exception 'Unreceived purchase required'; end if;
  insert into public.business_inventory_receipts(receipt_id,purchase_id,branch_id,received_by) values(p_request,p_purchase,po.branch_id,auth.uid());
  for line in select * from public.business_purchase_lines where purchase_id=p_purchase order by item_id loop
    select stock_quantity into before_q from public.business_catalog_items where item_id=line.item_id and branch_id=po.branch_id and item_type='product' for update;
    if not found or before_q is null then raise exception 'Counted product required before receipt'; end if;
    after_q:=before_q+line.quantity;
    update public.business_catalog_items set stock_quantity=after_q,updated_at=now() where item_id=line.item_id;
    insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,purchase_id,reason,actor_id)
      values(p_request,po.branch_id,line.item_id,'purchase_receipt',before_q,after_q,p_purchase,'Purchase receipt',auth.uid());
  end loop;
  update public.business_purchase_orders set status='received',received_at=now() where purchase_id=p_purchase;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
    values(auth.uid()::text,auth.uid(),'receive_purchase','business_purchase_orders',p_purchase::text,po.branch_id,jsonb_build_object('receipt',p_request));
  return p_request;
end $$;

create or replace function private.inventory_context(p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare selected uuid; branches jsonb; products jsonb; suppliers jsonb; purchases jsonb; movements jsonb;
begin
  if auth.uid() is null then raise exception 'Inventory access required' using errcode='42501'; end if;
  selected:=coalesce(p_branch,public.default_branch_id());
  if selected is null or not coalesce(private.can_inventory_branch(selected),false) then raise exception 'Inventory branch access required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('branch_id',branch_id,'name_ar',name_ar,'name_en',name_en) order by is_default desc,name_ar),'[]') into branches from public.business_branches where private.can_inventory_branch(branch_id);
  select coalesce(jsonb_agg(jsonb_build_object('item_id',item_id,'name',name,'stock_quantity',stock_quantity,'is_active',is_active,
    'supplier_lead_time_days',supplier_lead_time_days,'minimum_order_quantity',minimum_order_quantity) order by name),'[]') into products
    from public.business_catalog_items where branch_id=selected and item_type='product';
  select coalesce(jsonb_agg(jsonb_build_object('supplier_id',supplier_id,'branch_id',branch_id,'name',name,'phone',phone,
    'tax_reference',tax_reference,'address',address,'contact_name',contact_name,'notes',notes,'is_active',is_active,'updated_at',updated_at) order by name),'[]') into suppliers
    from public.business_suppliers where branch_id=selected;
  select coalesce(jsonb_agg(to_jsonb(p) order by created_at desc),'[]') into purchases from (
    select po.purchase_id,po.invoice_reference,po.status,po.total_cost,po.created_at,po.received_at,po.expected_receipt_date,
      po.cancelled_at,po.cancel_reason,s.name supplier_name,
      (select jsonb_agg(jsonb_build_object('name',l.item_name,'quantity',l.quantity,'unit_cost',l.unit_cost,'item_id',l.item_id,
        'supplier_lead_time_days',c.supplier_lead_time_days,'minimum_order_quantity',c.minimum_order_quantity) order by l.item_name)
        from public.business_purchase_lines l join public.business_catalog_items c on c.item_id=l.item_id and c.branch_id=po.branch_id where l.purchase_id=po.purchase_id) lines
    from public.business_purchase_orders po join public.business_suppliers s using(supplier_id)
    where po.branch_id=selected order by po.created_at desc limit 100
  ) p;
  select coalesce(jsonb_agg(to_jsonb(m) order by created_at desc),'[]') into movements from (
    select m.movement_id,m.event_type,m.before_quantity,m.after_quantity,m.reason,m.created_at,c.name
    from public.business_inventory_movements m join public.business_catalog_items c using(item_id)
    where m.branch_id=selected order by m.created_at desc limit 100
  ) m;
  return jsonb_build_object('branch_id',selected,'branches',branches,'products',products,'suppliers',suppliers,
    'purchases',purchases,'movements',movements,'history_limit',100,'currency','EGP');
end $$;

create or replace function private.cancel_inventory_purchase(p_request uuid,p_purchase uuid,p_reason text) returns uuid
language plpgsql security definer set search_path=pg_catalog as $$
declare po public.business_purchase_orders%rowtype;
begin
  if auth.uid() is null or p_request is null or p_reason is null or length(trim(p_reason)) not between 5 and 300 then
    raise exception 'Authenticated cancellation and reason required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request::text,0));
  select * into po from public.business_purchase_orders where purchase_id=p_purchase for update;
  if not found or not coalesce(private.can_inventory_branch(po.branch_id),false) then raise exception 'Inventory branch access required' using errcode='42501'; end if;
  if exists(select 1 from public.business_purchase_orders where cancel_request=p_request and purchase_id<>p_purchase) then raise exception 'Cancellation request already used'; end if;
  if po.status='cancelled' then
    if po.cancel_request<>p_request or po.cancel_reason<>trim(p_reason) then raise exception 'Cancellation payload mismatch'; end if;
    return p_purchase;
  end if;
  if po.status not in('draft','ordered') then raise exception 'Received purchase cannot be cancelled'; end if;
  update public.business_purchase_orders set status='cancelled',cancel_request=p_request,cancelled_at=now(),cancel_reason=trim(p_reason) where purchase_id=p_purchase;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason)
    values(auth.uid()::text,auth.uid(),'cancel_purchase','business_purchase_orders',p_purchase::text,po.branch_id,trim(p_reason));
  return p_purchase;
end $$;

create or replace function private.owner_inventory_replenishment_recommendations(p_branch uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare v_timezone text; v_as_of date; v_lo timestamptz; v_hi timestamptz; v_eligible bigint; v_items jsonb;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner' or p_branch is null then raise exception 'Owner inventory recommendation access is invalid' using errcode='42501'; end if;
  select coalesce(nullif(b.time_zone,''),'Africa/Cairo') into v_timezone from public.business_branches b where b.branch_id=p_branch and b.is_active;
  if v_timezone is null then raise exception 'Active branch required' using errcode='22023'; end if;
  v_as_of:=(clock_timestamp() at time zone v_timezone)::date; v_lo:=(v_as_of-27)::timestamp at time zone v_timezone; v_hi:=(v_as_of+1)::timestamp at time zone v_timezone;
  with usage as (
    select m.item_id,sum(greatest(coalesce(m.before_quantity,0)-m.after_quantity,0))::numeric used_units,
      count(*)::bigint movement_count,count(distinct (m.created_at at time zone v_timezone)::date)::bigint active_days
    from public.business_inventory_movements m where m.branch_id=p_branch and m.event_type in('pos_sale','service_use')
      and m.created_at>=v_lo and m.created_at<v_hi group by m.item_id
  ), incoming as (
    select l.item_id,coalesce(sum(l.quantity),0)::bigint incoming_units
    from public.business_purchase_orders po join public.business_purchase_lines l using(purchase_id)
    where po.branch_id=p_branch and po.status='ordered' group by l.item_id
  ), candidates as (
    select c.item_id,c.name name_ar,coalesce(nullif(c.name_en,''),c.name) name_en,c.stock_quantity current_stock,
      coalesce(i.incoming_units,0)::bigint incoming_units,u.used_units consumed_units_28d,
      c.supplier_lead_time_days,c.minimum_order_quantity,
      ceil(u.used_units/28*(c.supplier_lead_time_days+14))::integer target_stock,
      greatest(0,ceil(u.used_units/28*(c.supplier_lead_time_days+14))-c.stock_quantity-coalesce(i.incoming_units,0))::integer raw_units,
      u.movement_count,u.active_days
    from public.business_catalog_items c join usage u using(item_id) left join incoming i using(item_id)
    where c.branch_id=p_branch and c.item_type='product' and c.is_active and c.stock_quantity is not null
      and u.used_units>0 and u.movement_count>=5 and u.active_days>=3
  ), recommended as (
    select *,case when raw_units=0 then 0 else ceil(raw_units::numeric/minimum_order_quantity)*minimum_order_quantity end::integer units_to_review
    from candidates
  )
  select count(*)::bigint,coalesce(jsonb_agg(jsonb_build_object('item_id',item_id,'name_ar',name_ar,'name_en',name_en,
    'current_stock',current_stock,'incoming_units',incoming_units,'consumed_units_28d',consumed_units_28d,
    'supplier_lead_time_days',supplier_lead_time_days,'minimum_order_quantity',minimum_order_quantity,
    'target_stock',target_stock,'units_to_review',units_to_review,'movement_count',movement_count,'active_days',active_days) order by units_to_review desc,name_en,item_id)
    filter(where units_to_review>0),'[]'::jsonb) into v_eligible,v_items from recommended;
  return jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch','as_of',v_as_of,'usage_days',28,
    'target_days',14,'safety_stock_days',14,'eligible_products',v_eligible,'recommendations',v_items,
    'limitations',jsonb_build_array('recommendations_are_review_quantities_not_purchase_orders',
      'only_supplier_confirmed_ordered_status_is_counted_as_incoming','draft_purchase_orders_are_not_assumed_to_be_placed',
      'uses_recorded_pos_sale_and_service_use_movements_only','requires_five_movements_across_three_days_per_product',
      'demand_rate_is_a_28_day_average_and_does_not_adjust_for_seasonality'));
end $$;

-- Exact booking-overlap demand, evaluated at every booking start boundary.
-- Assigned staff counts describe coverage of these bookings only; they are not
-- attendance or shift availability records.
create function private.owner_staffing_demand_recommendations(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare v_total bigint; v_peak_required integer:=0; v_peak_assigned integer:=0;
  v_shortage bigint:=0; v_surplus bigint:=0; v_windows jsonb; v_timezone text;
begin
  if auth.uid() is null or not coalesce(private.has_live_invoice_session(),false)
     or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>31
     or not coalesce(private.can_access_branch(p_branch),false) then
    raise exception 'Owner staffing recommendation access or period is invalid' using errcode='42501';
  end if;
  select time_zone into v_timezone from public.business_branches where branch_id=p_branch and is_active;
  if v_timezone is null then raise exception 'Active branch required' using errcode='22023'; end if;
  with booked as materialized (
    select b.id,b.booking_date+b.booking_time start_at,
      b.booking_date+b.booking_time+make_interval(mins=>b.duration_minutes) end_at,
      greatest(1,coalesce(c.staffing_units,1)) required,
      coalesce(b.assigned_staff_ids,'{}'::uuid[]) assigned
    from public.bookings b left join public.business_catalog_items c
      on c.item_id=b.catalog_item_id and c.branch_id=b.branch_id and c.item_type='service'
    where b.branch_id=p_branch and b.booking_date between p_from and p_to
      and b.status not in('cancelled','completed')
  ), sample_points as (
    select distinct start_at point from booked
  ), demand as (
    select p.point,
      coalesce((select sum(x.required) from booked x where x.start_at<=p.point and x.end_at>p.point),0)::integer required,
      coalesce((select count(distinct staff_id) from booked x cross join lateral unnest(x.assigned) staff_id
        where x.start_at<=p.point and x.end_at>p.point),0)::integer assigned
    from sample_points p
  )
  select (select count(*) from booked),coalesce(max(required),0),coalesce(max(assigned),0),
    count(*) filter(where required>assigned),count(*) filter(where assigned>required),
    coalesce(jsonb_agg(jsonb_build_object('at',point at time zone v_timezone,'required_workers',required,
      'assigned_workers',assigned,'gap',required-assigned) order by point) filter(where required<>assigned),'[]'::jsonb)
  into v_total,v_peak_required,v_peak_assigned,v_shortage,v_surplus,v_windows from demand;
  if v_total>10000 then raise exception 'Staffing review period is too large' using errcode='22023'; end if;
  return jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch','from',p_from,'to',p_to,
    'timezone',v_timezone,'booking_count',v_total,'peak_required_workers',v_peak_required,
    'peak_assigned_workers',v_peak_assigned,'shortage_windows',v_shortage,'surplus_windows',v_surplus,
    'review_windows',(select coalesce(jsonb_agg(x.value),'[]'::jsonb) from (select value from jsonb_array_elements(v_windows) value limit 24) x),
    'limitations',jsonb_build_array('required_workers_are_sum_of_branch_service_staffing_settings_at_concurrent_booking_starts',
      'assigned_workers_count_only_staff_ids_assigned_to_active_bookings',
      'no_future_employee_roster_or_attendance_is_available_to_confirm_shift_capacity',
      'surplus_means_assigned_booking_coverage_exceeds_configured_service_demand_not_surplus_shift_headcount'));
end $$;
revoke all on function private.owner_staffing_demand_recommendations(uuid,date,date) from public,anon,authenticated,service_role;
create function private.owner_staffing_demand_recommendations_live(p_branch uuid,p_from date,p_to date)
returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_staffing_demand_recommendations(p_branch,p_from,p_to)
$$;
revoke all on function private.owner_staffing_demand_recommendations_live(uuid,date,date) from public,anon,service_role;
grant execute on function private.owner_staffing_demand_recommendations_live(uuid,date,date) to authenticated;
create function public.get_owner_staffing_demand_recommendations(p_branch uuid,p_from date,p_to date)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.owner_staffing_demand_recommendations_live(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_staffing_demand_recommendations(uuid,date,date) from public,anon,service_role;
grant execute on function public.get_owner_staffing_demand_recommendations(uuid,date,date) to authenticated;

notify pgrst,'reload schema';
commit;
