begin;

-- Product-order checkout already reserves on-hand stock. Only after delivery
-- is confirmed does it become a sale and an invoice-date COGS allocation.
alter table public.business_inventory_movements
  drop constraint business_inventory_movements_event_type_check;
alter table public.business_inventory_movements
  add constraint business_inventory_movements_event_type_check
  check(event_type in(
    'count','purchase_receipt','pos_sale','pos_refund','service_use',
    'stock_transfer_out','stock_transfer_in','customer_fulfillment_sale'
  ));

create unique index customer_fulfillment_sale_invoice_item_once
  on public.business_inventory_movements(invoice_id,item_id)
  where event_type='customer_fulfillment_sale';

-- The existing refund allocator only recognized cashier sale movements. Extend
-- that exact FIFO rule to delivered customer orders so restocking reverses the
-- original allocation instead of being treated as unknown-cost stock.
create or replace function private.capture_inventory_cost_movement()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare qty integer; cost numeric; layer private.inventory_cost_layers%rowtype;
  take_qty integer; remaining integer; allocation private.inventory_cogs_allocations%rowtype;
  available integer; returned integer; refund_left integer; ord integer:=0;
begin
  if new.event_type in('stock_transfer_out','stock_transfer_in') then return new; end if;
  if new.event_type='purchase_receipt' then
    qty:=new.after_quantity-new.before_quantity;
    if qty<=0 or new.purchase_id is null then raise exception 'Received inventory movement requires its purchase and positive quantity' using errcode='55000'; end if;
    select l.unit_cost into cost from public.business_purchase_lines l where l.purchase_id=new.purchase_id and l.item_id=new.item_id;
    if not found then raise exception 'Received purchase line with unit cost required' using errcode='55000'; end if;
    insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,source_kind,quantity_basis,remaining_quantity,unit_cost)
      values(new.branch_id,new.item_id,new.movement_id,'purchase_receipt',qty,qty,cost); return new;
  elsif new.event_type='count' then
    update private.inventory_cost_layers set remaining_quantity=0 where branch_id=new.branch_id and item_id=new.item_id and remaining_quantity>0;
    qty:=new.after_quantity;
    if qty>0 then insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,source_kind,quantity_basis,remaining_quantity,unit_cost)
      values(new.branch_id,new.item_id,new.movement_id,'stock_count',qty,qty,null); end if; return new;
  elsif new.event_type in('pos_sale','customer_fulfillment_sale') then
    qty:=new.before_quantity-new.after_quantity;
    if qty<=0 then raise exception 'Sale movement must reduce stock' using errcode='55000'; end if;
    remaining:=qty;
    for layer in select * from private.inventory_cost_layers where branch_id=new.branch_id and item_id=new.item_id and remaining_quantity>0 order by created_at,layer_id for update loop
      exit when remaining=0; take_qty:=least(remaining,layer.remaining_quantity);
      update private.inventory_cost_layers set remaining_quantity=remaining_quantity-take_qty where layer_id=layer.layer_id;
      insert into private.inventory_cogs_allocations(invoice_id,branch_id,item_id,sale_movement_id,layer_id,quantity,unit_cost)
        values(new.invoice_id,new.branch_id,new.item_id,new.movement_id,layer.layer_id,take_qty,layer.unit_cost);
      remaining:=remaining-take_qty;
    end loop;
    if remaining>0 then
      insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,source_kind,quantity_basis,remaining_quantity,unit_cost)
        values(new.branch_id,new.item_id,new.movement_id,'untracked_sale',remaining,0,null) returning * into layer;
      insert into private.inventory_cogs_allocations(invoice_id,branch_id,item_id,sale_movement_id,layer_id,quantity,unit_cost)
        values(new.invoice_id,new.branch_id,new.item_id,new.movement_id,layer.layer_id,remaining,null);
    end if; return new;
  elsif new.event_type='pos_refund' then
    qty:=new.after_quantity-new.before_quantity;
    if qty<=0 then raise exception 'Restocked refund movement must increase stock' using errcode='55000'; end if;
    refund_left:=qty;
    for allocation in select a.* from private.inventory_cogs_allocations a join public.business_inventory_movements sale on sale.movement_id=a.sale_movement_id
      where a.invoice_id=new.invoice_id and a.item_id=new.item_id and a.branch_id=new.branch_id
        and sale.event_type in('pos_sale','customer_fulfillment_sale')
      order by sale.created_at,a.allocation_id for update of a loop
      exit when refund_left=0;
      select a.quantity-coalesce(sum(r.quantity),0)::integer into available from private.inventory_cogs_allocations a left join private.inventory_cogs_returns r using(allocation_id)
        where a.allocation_id=allocation.allocation_id group by a.quantity;
      if available<=0 then continue; end if;
      returned:=least(available,refund_left);
      insert into private.inventory_cogs_returns(refund_movement_id,allocation_id,quantity,unit_cost) values(new.movement_id,allocation.allocation_id,returned,allocation.unit_cost);
      update private.inventory_cost_layers set remaining_quantity=remaining_quantity+returned where layer_id=allocation.layer_id and remaining_quantity+returned<=quantity_basis;
      if not found then raise exception 'Inventory cost return exceeds its original allocation' using errcode='55000'; end if;
      refund_left:=refund_left-returned;
    end loop;
    if refund_left>0 then insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,source_kind,quantity_basis,remaining_quantity,unit_cost)
      values(new.branch_id,new.item_id,new.movement_id,'untracked_refund',refund_left,refund_left,null); end if;
    return new;
  elsif new.event_type='service_use' then
    qty:=new.before_quantity-new.after_quantity;
    if qty<=0 then raise exception 'Service material movement must reduce stock' using errcode='55000'; end if;
    remaining:=qty;
    for layer in select * from private.inventory_cost_layers where branch_id=new.branch_id and item_id=new.item_id and remaining_quantity>0 order by created_at,layer_id for update loop
      exit when remaining=0; take_qty:=least(remaining,layer.remaining_quantity);
      update private.inventory_cost_layers set remaining_quantity=remaining_quantity-take_qty where layer_id=layer.layer_id;
      insert into private.inventory_cogs_allocations(invoice_id,branch_id,item_id,sale_movement_id,layer_id,quantity,unit_cost)
        values(new.invoice_id,new.branch_id,new.item_id,new.movement_id,layer.layer_id,take_qty,layer.unit_cost);
      remaining:=remaining-take_qty;
    end loop;
    if remaining>0 then
      insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,source_kind,quantity_basis,remaining_quantity,unit_cost)
        values(new.branch_id,new.item_id,new.movement_id,'untracked_sale',remaining,0,null) returning * into layer;
      insert into private.inventory_cogs_allocations(invoice_id,branch_id,item_id,sale_movement_id,layer_id,quantity,unit_cost)
        values(new.invoice_id,new.branch_id,new.item_id,new.movement_id,layer.layer_id,remaining,null);
    end if; return new;
  end if;
  return new;
end $$;
revoke all on function private.capture_inventory_cost_movement() from public,anon,authenticated,service_role;

create function private.capture_customer_fulfillment_sale()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare order_branch uuid; item record;
begin
  if new.status<>'active' or new.invoice_id<>'FULFILL-'||new.order_id::text
     or not exists(
       select 1 from public.business_orders o
       join public.business_order_fulfillments f on f.order_id=o.order_id
       where o.order_id=new.order_id and o.order_type='product'
         and f.status='delivered'
     ) then return new; end if;

  select branch_id into order_branch from public.business_order_fulfillments
   where order_id=new.order_id;
  if auth.uid() is null then
    raise exception 'Authenticated fulfillment actor required'
      using errcode='42501';
  end if;
  for item in
    select item_id,sum(quantity)::integer quantity
      from public.business_order_items
     where order_id=new.order_id and item_id is not null
     group by item_id order by item_id
  loop
    insert into public.business_inventory_movements(
      request_id,branch_id,item_id,event_type,before_quantity,after_quantity,
      reason,actor_id,invoice_id
    ) values(
      gen_random_uuid(),order_branch,item.item_id,'customer_fulfillment_sale',
      item.quantity,0,'Customer product delivery confirmed; reserved units recognized as sold',
      auth.uid(),new.invoice_id
    );
  end loop;
  return new;
end $$;
revoke all on function private.capture_customer_fulfillment_sale()
  from public,anon,authenticated,service_role;
create trigger capture_customer_fulfillment_sale
  after insert on public.business_invoices
  for each row execute function private.capture_customer_fulfillment_sale();

-- Include the customer store sale event in the product section of the existing
-- branch-scoped cost report. Service recipe coverage remains unchanged.
create or replace function private.owner_inventory_cost_context(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare zone_name text; lo timestamptz; hi timestamptz; product_known numeric; service_known numeric;
  product_known_units bigint; product_unknown_units bigint; service_known_units bigint; service_unknown_units bigint;
  unconfigured_service_units bigint; assessed_service_units bigint; completed_service_units bigint;
  invoice_count bigint; product_invoice_count bigint; service_cost_invoice_count bigint;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner'
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false)
     or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then
    raise exception 'Owner inventory cost report access or date range is invalid' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active finance branch required' using errcode='22023'; end if;
  lo:=p_from::timestamp at time zone zone_name; hi:=(p_to+1)::timestamp at time zone zone_name;
  select coalesce(sum((a.quantity-coalesce(r.returned,0))*a.unit_cost) filter(where a.unit_cost is not null),0),
      coalesce(sum(a.quantity-coalesce(r.returned,0)) filter(where a.unit_cost is not null),0),
      coalesce(sum(a.quantity-coalesce(r.returned,0)) filter(where a.unit_cost is null),0),
      count(distinct a.invoice_id) filter(where m.event_type in('pos_sale','customer_fulfillment_sale'))
    into product_known,product_known_units,product_unknown_units,product_invoice_count
    from private.inventory_cogs_allocations a
    join public.business_inventory_movements m on m.movement_id=a.sale_movement_id
    join public.business_invoices i on i.invoice_id=a.invoice_id
    left join lateral(select sum(x.quantity)::integer returned from private.inventory_cogs_returns x where x.allocation_id=a.allocation_id)r on true
    where a.branch_id=p_branch and m.event_type in('pos_sale','customer_fulfillment_sale')
      and i.status in('active','refunded','void') and i.issued_at>=lo and i.issued_at<hi;
  select coalesce(sum(a.quantity*a.unit_cost) filter(where a.unit_cost is not null),0),
      coalesce(sum(a.quantity) filter(where a.unit_cost is not null),0),
      coalesce(sum(a.quantity) filter(where a.unit_cost is null),0),count(distinct a.invoice_id)
    into service_known,service_known_units,service_unknown_units,service_cost_invoice_count
    from private.inventory_cogs_allocations a
    join public.business_inventory_movements m on m.movement_id=a.sale_movement_id and m.event_type='service_use'
    join public.business_invoices i on i.invoice_id=a.invoice_id
    where a.branch_id=p_branch and i.status in('active','refunded','void') and i.issued_at>=lo and i.issued_at<hi;
  select count(*),count(*) filter(where not a.recipe_configured),coalesce(sum(a.unknown_cost_quantity),0)
    into assessed_service_units,unconfigured_service_units,service_unknown_units
    from private.service_material_cost_assessments a join public.business_invoices i on i.invoice_id=a.invoice_id
    where a.branch_id=p_branch and i.status in('active','refunded','void') and i.issued_at>=lo and i.issued_at<hi;
  select count(*) into completed_service_units from private.cashier_service_worklines w
    join public.business_orders o using(order_id) join public.business_invoices i on i.invoice_id=w.invoice_id
    where w.branch_id=p_branch and o.status in('completed','delivered') and i.status in('active','refunded','void')
      and i.issued_at>=lo and i.issued_at<hi;
  unconfigured_service_units:=coalesce(unconfigured_service_units,0)+greatest(completed_service_units-coalesce(assessed_service_units,0),0);
  select count(*) into invoice_count from public.business_invoices i where i.branch_id=p_branch and i.status in('active','refunded','void') and i.issued_at>=lo and i.issued_at<hi;
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,
    'cost_method','Branch FIFO purchase receipt layers; opening/count stock remains unknown; service recipe frozen at work start',
    'product_cogs_known',product_known,'product_known_cost_units',product_known_units,'product_unknown_cost_units',product_unknown_units,
    'service_material_cogs_known',service_known,'service_material_unknown_cost_units',service_unknown_units,
    'service_material_unconfigured_units',unconfigured_service_units,'service_work_units_completed',completed_service_units,
    'service_material_cost_coverage_complete',service_unknown_units=0 and unconfigured_service_units=0,
    'inventory_cogs_known',product_known+service_known,'known_cost_units',product_known_units+service_known_units,
    'unknown_cost_units',product_unknown_units+service_unknown_units+unconfigured_service_units,
    'product_invoice_count',product_invoice_count,'service_cost_invoice_count',service_cost_invoice_count,
    'invoice_count',invoice_count,
    'cost_coverage_complete',product_unknown_units=0 and service_unknown_units=0 and unconfigured_service_units=0,
    'cost_coverage_percent',case when product_known_units+product_unknown_units+service_known_units+service_unknown_units+unconfigured_service_units=0 then 100
      else round(100.0*(product_known_units+service_known_units)/(product_known_units+product_unknown_units+service_known_units+service_unknown_units+unconfigured_service_units),2) end,
    'basis','Invoice issue-date cohort. Product refunds offset cost only when original stock is returned; consumed service materials remain costed after refund. Costs from unconfigured legacy service work are unknown.');
end $$;
revoke all on function private.owner_inventory_cost_context(uuid,date,date) from public,anon,authenticated,service_role;
grant execute on function private.owner_inventory_cost_context(uuid,date,date) to authenticated;

create or replace function private.owner_inventory_replenishment_recommendations(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare v_timezone text; v_as_of date; v_lo timestamptz; v_hi timestamptz;
  v_eligible bigint; v_items jsonb;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner'
     or p_branch is null then
    raise exception 'Owner inventory recommendation access is invalid'
      using errcode='42501';
  end if;
  select coalesce(nullif(b.time_zone,''),'Africa/Cairo') into v_timezone
    from public.business_branches b where b.branch_id=p_branch and b.is_active;
  if v_timezone is null then raise exception 'Active branch required' using errcode='22023'; end if;
  v_as_of:=(clock_timestamp() at time zone v_timezone)::date;
  v_lo:=(v_as_of-27)::timestamp at time zone v_timezone;
  v_hi:=(v_as_of+1)::timestamp at time zone v_timezone;
  with usage as (
    select m.item_id,
      sum(greatest(coalesce(m.before_quantity,0)-m.after_quantity,0))::numeric used_units,
      count(*)::bigint movement_count,
      count(distinct (m.created_at at time zone v_timezone)::date)::bigint active_days
    from public.business_inventory_movements m
    where m.branch_id=p_branch
      and m.event_type in('pos_sale','service_use','customer_fulfillment_sale')
      and m.created_at>=v_lo and m.created_at<v_hi
    group by m.item_id
  ), incoming as (
    select l.item_id,
      coalesce(sum(greatest(0,l.quantity-coalesce((
        select sum(r.quantity) from public.business_inventory_receipt_lines r
        where r.purchase_id=l.purchase_id and r.item_id=l.item_id
      ),0))),0)::bigint incoming_units
    from public.business_purchase_orders po
    join public.business_purchase_lines l using(purchase_id)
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
    from public.business_catalog_items c
    join usage u using(item_id) left join incoming i using(item_id)
    where c.branch_id=p_branch and c.item_type='product' and c.is_active
      and c.stock_quantity is not null and u.used_units>0
      and u.movement_count>=5 and u.active_days>=3
  ), recommended as (
    select *,case when raw_units=0 then 0
      else ceil(raw_units::numeric/minimum_order_quantity)*minimum_order_quantity
      end::integer units_to_review
    from candidates
  )
  select count(*)::bigint,coalesce(jsonb_agg(jsonb_build_object(
      'item_id',item_id,'name_ar',name_ar,'name_en',name_en,
      'current_stock',current_stock,'incoming_units',incoming_units,
      'consumed_units_28d',consumed_units_28d,
      'supplier_lead_time_days',supplier_lead_time_days,
      'minimum_order_quantity',minimum_order_quantity,'target_stock',target_stock,
      'units_to_review',units_to_review,'movement_count',movement_count,
      'active_days',active_days
    ) order by units_to_review desc,name_en,item_id)
    filter(where units_to_review>0),'[]'::jsonb)
  into v_eligible,v_items from recommended;
  return jsonb_build_object(
    'branch_id',p_branch,'scope','selected_active_branch','as_of',v_as_of,
    'usage_days',28,'target_days',14,'safety_stock_days',14,
    'eligible_products',v_eligible,'recommendations',v_items,
    'limitations',jsonb_build_array(
      'recommendations_are_review_quantities_not_purchase_orders',
      'only_supplier_confirmed_unreceived_quantities_are_counted_as_incoming',
      'draft_purchase_orders_are_not_assumed_to_be_placed',
      'uses recorded cashier sales, delivered customer product orders, and service use',
      'requires five movements across three days per product',
      'demand_rate_is_a_28_day_average_and_does_not_adjust_for_seasonality'
    )
  );
end $$;

notify pgrst,'reload schema';
commit;
