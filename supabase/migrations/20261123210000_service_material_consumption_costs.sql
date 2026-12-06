begin;

-- Branch scoped, owner-managed material recipes. Quantities use the product's
-- tracked base unit (an integer unit, e.g. ml, grams, cloth, or bottle).
create table private.service_material_recipes (
  branch_id uuid not null references public.business_branches(branch_id),
  service_item_id uuid not null references public.business_catalog_items(item_id),
  recipe_version integer not null check(recipe_version>0),
  enabled boolean not null default true,
  lines jsonb not null check(jsonb_typeof(lines)='array' and octet_length(lines::text)<=65536),
  reason text not null check(length(trim(reason)) between 5 and 300),
  updated_by uuid not null references public.staff_profiles(user_id),
  updated_at timestamptz not null default clock_timestamp(),
  primary key(branch_id,service_item_id)
);
create table private.service_material_recipe_save_requests (
  request_id uuid primary key,
  branch_id uuid not null references public.business_branches(branch_id),
  service_item_id uuid not null references public.business_catalog_items(item_id),
  payload jsonb not null,
  recipe_version integer not null,
  actor_id uuid not null references public.staff_profiles(user_id),
  created_at timestamptz not null default clock_timestamp()
);
create table private.service_material_recipe_snapshots (
  order_id uuid primary key references public.business_orders(order_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  branch_id uuid not null references public.business_branches(branch_id),
  service_item_id uuid not null references public.business_catalog_items(item_id),
  recipe_version integer,
  configured boolean not null,
  lines jsonb not null check(jsonb_typeof(lines)='array'),
  captured_at timestamptz not null default clock_timestamp()
);
create table private.service_material_cost_assessments (
  work_event uuid primary key references private.service_work_ledger(event_id),
  order_id uuid not null unique references private.cashier_service_worklines(order_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  branch_id uuid not null references public.business_branches(branch_id),
  service_item_id uuid not null references public.business_catalog_items(item_id),
  recipe_version integer,
  recipe_configured boolean not null,
  material_count integer not null check(material_count>=0),
  material_quantity integer not null check(material_quantity>=0),
  unknown_cost_quantity integer not null check(unknown_cost_quantity>=0),
  known_cost_egp numeric(18,2) not null check(known_cost_egp>=0),
  completed_at timestamptz not null default clock_timestamp()
);
create table private.service_material_consumptions (
  work_event uuid not null references private.service_work_ledger(event_id),
  material_item_id uuid not null references public.business_catalog_items(item_id),
  movement_id uuid not null unique references public.business_inventory_movements(movement_id),
  quantity integer not null check(quantity>0),
  primary key(work_event,material_item_id)
);

do $$ declare t text; begin
  foreach t in array array['service_material_recipes','service_material_recipe_save_requests',
    'service_material_recipe_snapshots','service_material_cost_assessments','service_material_consumptions'] loop
    execute format('alter table private.%I enable row level security',t);
    execute format('revoke all on private.%I from public,anon,authenticated,service_role',t);
  end loop;
end $$;
create trigger immutable_service_material_recipe_evidence before update or delete
  on private.service_material_recipe_snapshots for each row execute function private.immutable_loyalty_policy();
create trigger immutable_service_material_assessment before update or delete
  on private.service_material_cost_assessments for each row execute function private.immutable_loyalty_policy();
create trigger immutable_service_material_consumption before update or delete
  on private.service_material_consumptions for each row execute function private.immutable_loyalty_policy();
create trigger immutable_service_material_recipe_request before update or delete
  on private.service_material_recipe_save_requests for each row execute function private.immutable_loyalty_policy();

alter table public.business_inventory_movements
  drop constraint business_inventory_movements_event_type_check;
alter table public.business_inventory_movements
  add constraint business_inventory_movements_event_type_check
  check(event_type in('count','purchase_receipt','pos_sale','pos_refund','service_use'));

create function private.save_service_material_recipe(
  p_request uuid,p_branch uuid,p_service uuid,p_lines jsonb,p_reason text,p_enabled boolean default true
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare prior private.service_material_recipe_save_requests%rowtype; existing private.service_material_recipes%rowtype;
  line jsonb; material public.business_catalog_items%rowtype; normalized jsonb; payload jsonb; next_version integer;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner'
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Owner inventory recipe access required' using errcode='42501';
  end if;
  if p_request is null or p_branch is null or p_service is null or p_enabled is null
     or p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)>50
     or p_reason is null or length(trim(p_reason)) not between 5 and 300 then
    raise exception 'Branch, service, bounded recipe and reason required' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_array_elements(p_lines) x group by x->>'item_id' having count(*)>1) then
    raise exception 'Duplicate material lines are not allowed' using errcode='22023';
  end if;
  for line in select value from jsonb_array_elements(p_lines) loop
    if jsonb_typeof(line)<>'object' or jsonb_typeof(line->'item_id')<>'string'
       or jsonb_typeof(line->'quantity')<>'number' or line->>'quantity' !~ '^[1-9][0-9]{0,5}$' then
      raise exception 'Each material needs an item and positive whole base-unit quantity' using errcode='22023';
    end if;
    select * into material from public.business_catalog_items
      where item_id=(line->>'item_id')::uuid and branch_id=p_branch
        and item_type='product' and is_active and stock_quantity is not null;
    if not found then raise exception 'Active, counted material from this branch required' using errcode='22023'; end if;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object('item_id',c.item_id,'name',c.name,
      'quantity',(x.value->>'quantity')::integer) order by c.item_id),'[]'::jsonb)
    into normalized from jsonb_array_elements(p_lines) x
    join public.business_catalog_items c on c.item_id=(x.value->>'item_id')::uuid;
  payload:=jsonb_build_object('branch_id',p_branch,'service_item_id',p_service,
    'enabled',p_enabled,'lines',normalized,'reason',trim(p_reason));
  perform pg_advisory_xact_lock(hashtextextended('service-material-recipe:'||p_branch||':'||p_service,0));
  select * into prior from private.service_material_recipe_save_requests where request_id=p_request;
  if found then
    if prior.actor_id<>auth.uid() or prior.payload<>payload then raise exception 'Immutable recipe save request' using errcode='22023'; end if;
    return jsonb_build_object('branch_id',p_branch,'service_item_id',p_service,'recipe_version',prior.recipe_version,'replayed',true);
  end if;
  if not exists(select 1 from public.business_catalog_items where item_id=p_service and branch_id=p_branch and item_type='service' and is_active) then
    raise exception 'Active service in selected branch required' using errcode='22023';
  end if;
  select * into existing from private.service_material_recipes where branch_id=p_branch and service_item_id=p_service for update;
  next_version:=coalesce(existing.recipe_version,0)+1;
  insert into private.service_material_recipes(branch_id,service_item_id,recipe_version,enabled,lines,reason,updated_by)
    values(p_branch,p_service,next_version,p_enabled,normalized,trim(p_reason),auth.uid())
    on conflict(branch_id,service_item_id) do update set recipe_version=excluded.recipe_version,
      enabled=excluded.enabled,lines=excluded.lines,reason=excluded.reason,updated_by=excluded.updated_by,updated_at=clock_timestamp();
  insert into private.service_material_recipe_save_requests(request_id,branch_id,service_item_id,payload,recipe_version,actor_id)
    values(p_request,p_branch,p_service,payload,next_version,auth.uid());
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,before_data,after_data)
    values(auth.uid()::text,auth.uid(),'service_material_recipe_saved','service_material_recipes',p_service::text,p_branch,trim(p_reason),
      case when existing.branch_id is null then null else jsonb_build_object('recipe_version',existing.recipe_version,'enabled',existing.enabled,'lines',existing.lines) end,
      jsonb_build_object('recipe_version',next_version,'enabled',p_enabled,'lines',normalized));
  return jsonb_build_object('branch_id',p_branch,'service_item_id',p_service,'recipe_version',next_version,'replayed',false);
end $$;
revoke all on function private.save_service_material_recipe(uuid,uuid,uuid,jsonb,text,boolean) from public,anon,authenticated,service_role;
grant execute on function private.save_service_material_recipe(uuid,uuid,uuid,jsonb,text,boolean) to authenticated;
create function public.save_service_material_recipe(p_request uuid,p_branch uuid,p_service uuid,p_lines jsonb,p_reason text,p_enabled boolean default true)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.save_service_material_recipe(p_request,p_branch,p_service,p_lines,p_reason,p_enabled)
$$;
revoke all on function public.save_service_material_recipe(uuid,uuid,uuid,jsonb,text,boolean) from public,anon;
grant execute on function public.save_service_material_recipe(uuid,uuid,uuid,jsonb,text,boolean) to authenticated;

create function private.service_material_recipe_context(p_branch uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare selected uuid; services jsonb; materials jsonb; recipes jsonb;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner' or p_branch is null
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Owner inventory recipe access required' using errcode='42501';
  end if;
  select branch_id into selected from public.business_branches where branch_id=p_branch and is_active;
  if selected is null then raise exception 'Active branch required' using errcode='22023'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('item_id',item_id,'name',name,'price',price) order by name),'[]') into services
    from public.business_catalog_items where branch_id=selected and item_type='service' and is_active;
  select coalesce(jsonb_agg(jsonb_build_object('item_id',item_id,'name',name,'stock_quantity',stock_quantity) order by name),'[]') into materials
    from public.business_catalog_items where branch_id=selected and item_type='product' and is_active and stock_quantity is not null;
  select coalesce(jsonb_agg(jsonb_build_object('service_item_id',service_item_id,'recipe_version',recipe_version,'enabled',enabled,'lines',lines) order by service_item_id),'[]') into recipes
    from private.service_material_recipes where branch_id=selected;
  return jsonb_build_object('branch_id',selected,'services',services,'materials',materials,'recipes',recipes);
end $$;
revoke all on function private.service_material_recipe_context(uuid) from public,anon,authenticated,service_role;
grant execute on function private.service_material_recipe_context(uuid) to authenticated;
create function public.get_service_material_recipe_context(p_branch uuid) returns jsonb
language sql stable security invoker set search_path=pg_catalog as $$select private.service_material_recipe_context(p_branch)$$;
revoke all on function public.get_service_material_recipe_context(uuid) from public,anon;
grant execute on function public.get_service_material_recipe_context(uuid) to authenticated;

create function private.snapshot_service_material_recipe() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare w private.cashier_service_worklines; r private.service_material_recipes;
begin
  if new.status is distinct from 'in_progress' or old.status is not distinct from new.status then return new; end if;
  select * into w from private.cashier_service_worklines where order_id=new.order_id;
  if not found then return new; end if;
  select * into r from private.service_material_recipes where branch_id=w.branch_id and service_item_id=w.item_id and enabled;
  if found then
    insert into private.service_material_recipe_snapshots(order_id,invoice_id,branch_id,service_item_id,recipe_version,configured,lines)
      values(w.order_id,w.invoice_id,w.branch_id,w.item_id,r.recipe_version,true,r.lines);
  else
    insert into private.service_material_recipe_snapshots(order_id,invoice_id,branch_id,service_item_id,recipe_version,configured,lines)
      values(w.order_id,w.invoice_id,w.branch_id,w.item_id,null,false,'[]');
  end if;
  return new;
end $$;
revoke all on function private.snapshot_service_material_recipe() from public,anon,authenticated,service_role;
create trigger snapshot_service_material_recipe after update of status on public.business_orders
  for each row execute function private.snapshot_service_material_recipe();

create function private.consume_service_material_recipe() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare w private.cashier_service_worklines; snap private.service_material_recipe_snapshots; line jsonb;
  material public.business_catalog_items%rowtype; before_qty integer; after_qty integer; move uuid;
  known_cost numeric:=0; unknown_qty integer:=0; total_qty integer:=0; material_count integer:=0; inserted_event uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('service-material-use:'||new.work_event||':'||new.order_id,0));
  if exists(select 1 from private.service_material_cost_assessments where work_event=new.work_event) then return new; end if;
  select * into w from private.cashier_service_worklines where order_id=new.order_id;
  if not found then raise exception 'Frozen service line required for material costing' using errcode='55000'; end if;
  select * into snap from private.service_material_recipe_snapshots where order_id=new.order_id;
  if not found then
    insert into private.service_material_cost_assessments(work_event,order_id,invoice_id,branch_id,service_item_id,recipe_configured,material_count,material_quantity,unknown_cost_quantity,known_cost_egp)
      values(new.work_event,new.order_id,w.invoice_id,w.branch_id,w.item_id,false,0,0,1,0);
    return new;
  end if;
  if not snap.configured then
    insert into private.service_material_cost_assessments(work_event,order_id,invoice_id,branch_id,service_item_id,recipe_version,recipe_configured,material_count,material_quantity,unknown_cost_quantity,known_cost_egp)
      values(new.work_event,new.order_id,w.invoice_id,w.branch_id,w.item_id,snap.recipe_version,false,0,0,1,0);
    return new;
  end if;
  if auth.uid() is null then raise exception 'Authenticated service completion required for inventory issue' using errcode='42501'; end if;
  for line in select value from jsonb_array_elements(snap.lines) order by value->>'item_id' loop
    select * into material from public.business_catalog_items where item_id=(line->>'item_id')::uuid for update;
    if not found or material.branch_id<>w.branch_id or material.item_type<>'product' or material.stock_quantity is null then
      raise exception 'Frozen recipe material is no longer a counted product in this branch' using errcode='55000';
    end if;
    before_qty:=material.stock_quantity; after_qty:=before_qty-(line->>'quantity')::integer;
    if after_qty<0 then raise exception 'Insufficient service material stock: %',material.name using errcode='55000'; end if;
    update public.business_catalog_items set stock_quantity=after_qty,updated_at=clock_timestamp() where item_id=material.item_id;
    insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,invoice_id)
      values(gen_random_uuid(),w.branch_id,material.item_id,'service_use',before_qty,after_qty,
        'Completed service material use · order '||new.order_id::text,auth.uid(),w.invoice_id) returning movement_id into move;
    insert into private.service_material_consumptions(work_event,material_item_id,movement_id,quantity)
      values(new.work_event,material.item_id,move,(line->>'quantity')::integer);
    material_count:=material_count+1; total_qty:=total_qty+(line->>'quantity')::integer;
  end loop;
  select coalesce(sum(a.quantity*a.unit_cost) filter(where a.unit_cost is not null),0),
      coalesce(sum(a.quantity) filter(where a.unit_cost is null),0)::integer
    into known_cost,unknown_qty
    from private.service_material_consumptions c
    join private.inventory_cogs_allocations a on a.sale_movement_id=c.movement_id
    where c.work_event=new.work_event;
  insert into private.service_material_cost_assessments(work_event,order_id,invoice_id,branch_id,service_item_id,recipe_version,recipe_configured,material_count,material_quantity,unknown_cost_quantity,known_cost_egp)
    values(new.work_event,new.order_id,w.invoice_id,w.branch_id,w.item_id,snap.recipe_version,true,material_count,total_qty,unknown_qty,known_cost);
  return new;
end $$;
revoke all on function private.consume_service_material_recipe() from public,anon,authenticated,service_role;
create trigger consume_service_material_recipe after insert on private.cashier_service_earnings
  for each row execute function private.consume_service_material_recipe();

-- Extend FIFO costing to service-use movements. Purchases remain branch local;
-- a recipe can never consume another branch's stock or cost layers.
create or replace function private.capture_inventory_cost_movement()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare qty integer; cost numeric; layer private.inventory_cost_layers%rowtype;
  take_qty integer; remaining integer; allocation private.inventory_cogs_allocations%rowtype;
  available integer; returned integer; refund_left integer;
begin
  if new.event_type='purchase_receipt' then
    qty:=new.after_quantity-new.before_quantity;
    if qty<=0 or new.purchase_id is null then raise exception 'Received inventory movement requires its purchase and positive quantity' using errcode='55000'; end if;
    select l.unit_cost into cost from public.business_purchase_lines l where l.purchase_id=new.purchase_id and l.item_id=new.item_id;
    if not found then raise exception 'Received purchase line with unit cost required' using errcode='55000'; end if;
    insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,source_kind,quantity_basis,remaining_quantity,unit_cost)
      values(new.branch_id,new.item_id,new.movement_id,'purchase_receipt',qty,qty,cost);
    return new;
  elsif new.event_type='count' then
    update private.inventory_cost_layers set remaining_quantity=0 where branch_id=new.branch_id and item_id=new.item_id and remaining_quantity>0;
    qty:=new.after_quantity;
    if qty>0 then insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,source_kind,quantity_basis,remaining_quantity,unit_cost)
      values(new.branch_id,new.item_id,new.movement_id,'stock_count',qty,qty,null); end if;
    return new;
  elsif new.event_type in('pos_sale','service_use') then
    qty:=new.before_quantity-new.after_quantity;
    if qty<=0 then raise exception 'Inventory use movement must reduce stock' using errcode='55000'; end if;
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
    end if;
    return new;
  elsif new.event_type='pos_refund' then
    qty:=new.after_quantity-new.before_quantity;
    if qty<=0 then raise exception 'Restocked refund movement must increase stock' using errcode='55000'; end if;
    refund_left:=qty;
    for allocation in select a.* from private.inventory_cogs_allocations a
      join public.business_inventory_movements sale on sale.movement_id=a.sale_movement_id
      where a.invoice_id=new.invoice_id and a.item_id=new.item_id and a.branch_id=new.branch_id
      order by sale.created_at,a.allocation_id for update of a loop
      exit when refund_left=0;
      select a.quantity-coalesce(sum(r.quantity),0)::integer into available from private.inventory_cogs_allocations a
        left join private.inventory_cogs_returns r using(allocation_id) where a.allocation_id=allocation.allocation_id group by a.quantity;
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
  end if;
  return new;
end $$;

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
      count(distinct a.invoice_id) filter(where m.event_type='pos_sale')
    into product_known,product_known_units,product_unknown_units,product_invoice_count
    from private.inventory_cogs_allocations a
    join public.business_inventory_movements m on m.movement_id=a.sale_movement_id
    join public.business_invoices i on i.invoice_id=a.invoice_id
    left join lateral(select sum(x.quantity)::integer returned from private.inventory_cogs_returns x where x.allocation_id=a.allocation_id)r on true
    where a.branch_id=p_branch and m.event_type='pos_sale' and i.status in('active','refunded','void') and i.issued_at>=lo and i.issued_at<hi;
  select coalesce(sum(a.quantity*a.unit_cost) filter(where a.unit_cost is not null),0),
      coalesce(sum(a.quantity) filter(where a.unit_cost is not null),0),
      coalesce(sum(a.quantity) filter(where a.unit_cost is null),0),count(distinct a.invoice_id)
    into service_known,service_known_units,service_unknown_units,service_cost_invoice_count
    from private.inventory_cogs_allocations a
    join public.business_inventory_movements m on m.movement_id=a.sale_movement_id and m.event_type='service_use'
    join public.business_invoices i on i.invoice_id=a.invoice_id
    where a.branch_id=p_branch and i.status in('active','refunded','void') and i.issued_at>=lo and i.issued_at<hi;
  select count(*),count(*) filter(where not a.recipe_configured),
      coalesce(sum(a.unknown_cost_quantity),0)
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

notify pgrst,'reload schema';
commit;
