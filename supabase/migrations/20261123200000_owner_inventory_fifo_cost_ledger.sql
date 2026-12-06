begin;

-- FIFO cost lots and per-invoice cost allocations. Unknown opening/count stock
-- remains explicitly uncosted until it is sold; the system never invents a cost.
create table private.inventory_cost_layers (
  layer_id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.business_branches(branch_id),
  item_id uuid not null references public.business_catalog_items(item_id),
  source_movement_id uuid references public.business_inventory_movements(movement_id),
  source_kind text not null check (source_kind in
    ('opening_balance','purchase_receipt','stock_count','untracked_sale','untracked_refund')),
  source_ordinal integer not null default 1 check(source_ordinal>0),
  quantity_basis integer not null check(quantity_basis>0),
  remaining_quantity integer not null check(remaining_quantity>=0 and remaining_quantity<=quantity_basis),
  unit_cost numeric(12,2) check(unit_cost is null or (unit_cost>=0 and unit_cost<>'NaN'::numeric)),
  created_at timestamptz not null default clock_timestamp(),
  unique(source_movement_id,source_kind,source_ordinal)
);
create index inventory_cost_fifo_idx
  on private.inventory_cost_layers(branch_id,item_id,created_at,layer_id)
  where remaining_quantity>0;

create table private.inventory_cogs_allocations (
  allocation_id bigint generated always as identity primary key,
  invoice_id text references public.business_invoices(invoice_id),
  branch_id uuid not null references public.business_branches(branch_id),
  item_id uuid not null references public.business_catalog_items(item_id),
  sale_movement_id uuid not null references public.business_inventory_movements(movement_id),
  layer_id uuid not null references private.inventory_cost_layers(layer_id),
  quantity integer not null check(quantity>0),
  unit_cost numeric(12,2) check(unit_cost is null or (unit_cost>=0 and unit_cost<>'NaN'::numeric)),
  created_at timestamptz not null default clock_timestamp(),
  unique(sale_movement_id,layer_id)
);
create index inventory_cogs_invoice_idx
  on private.inventory_cogs_allocations(invoice_id,branch_id,item_id);

create table private.inventory_cogs_returns (
  return_id bigint generated always as identity primary key,
  refund_movement_id uuid not null references public.business_inventory_movements(movement_id),
  allocation_id bigint not null references private.inventory_cogs_allocations(allocation_id),
  quantity integer not null check(quantity>0),
  unit_cost numeric(12,2) check(unit_cost is null or (unit_cost>=0 and unit_cost<>'NaN'::numeric)),
  created_at timestamptz not null default clock_timestamp(),
  unique(refund_movement_id,allocation_id)
);
create index inventory_cogs_returns_allocation_idx
  on private.inventory_cogs_returns(allocation_id);

do $$ declare t text; begin
  foreach t in array array['inventory_cost_layers','inventory_cogs_allocations','inventory_cogs_returns'] loop
    execute format('alter table private.%I enable row level security',t);
    execute format('revoke all on private.%I from public,anon,authenticated,service_role',t);
  end loop;
end $$;

-- Existing counted quantity is deliberately treated as unknown-cost opening stock.
insert into private.inventory_cost_layers(branch_id,item_id,source_kind,quantity_basis,remaining_quantity)
select branch_id,item_id,'opening_balance',stock_quantity,stock_quantity
from public.business_catalog_items
where item_type='product' and stock_quantity>0;

create function private.capture_inventory_cost_movement()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare qty integer; cost numeric; layer private.inventory_cost_layers%rowtype;
  take_qty integer; remaining integer; allocation private.inventory_cogs_allocations%rowtype;
  available integer; returned integer; refund_left integer; ord integer:=0;
begin
  if new.event_type='purchase_receipt' then
    qty:=new.after_quantity-new.before_quantity;
    if qty<=0 or new.purchase_id is null then
      raise exception 'Received inventory movement requires its purchase and positive quantity' using errcode='55000';
    end if;
    select l.unit_cost into cost
      from public.business_purchase_lines l
     where l.purchase_id=new.purchase_id and l.item_id=new.item_id;
    if not found then raise exception 'Received purchase line with unit cost required' using errcode='55000'; end if;
    insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,
      source_kind,quantity_basis,remaining_quantity,unit_cost)
    values(new.branch_id,new.item_id,new.movement_id,'purchase_receipt',qty,qty,cost);
    return new;
  elsif new.event_type='count' then
    -- A physical count resets the cost composition to unknown, while preserving
    -- all historical sale allocations and their original cost basis.
    update private.inventory_cost_layers set remaining_quantity=0
      where branch_id=new.branch_id and item_id=new.item_id and remaining_quantity>0;
    qty:=new.after_quantity;
    if qty>0 then
      insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,
        source_kind,quantity_basis,remaining_quantity,unit_cost)
      values(new.branch_id,new.item_id,new.movement_id,'stock_count',qty,qty,null);
    end if;
    return new;
  elsif new.event_type='pos_sale' then
    qty:=new.before_quantity-new.after_quantity;
    if qty<=0 then raise exception 'Sale movement must reduce stock' using errcode='55000'; end if;
    remaining:=qty;
    for layer in select * from private.inventory_cost_layers
      where branch_id=new.branch_id and item_id=new.item_id and remaining_quantity>0
      order by created_at,layer_id for update loop
      exit when remaining=0;
      take_qty:=least(remaining,layer.remaining_quantity);
      update private.inventory_cost_layers set remaining_quantity=remaining_quantity-take_qty
        where layer_id=layer.layer_id;
      insert into private.inventory_cogs_allocations(invoice_id,branch_id,item_id,
        sale_movement_id,layer_id,quantity,unit_cost)
      values(new.invoice_id,new.branch_id,new.item_id,new.movement_id,
        layer.layer_id,take_qty,layer.unit_cost);
      remaining:=remaining-take_qty;
    end loop;
    if remaining>0 then
      -- A mismatch between counted stock and cost lots must not block a sale.
      -- Store it as unknown cost and surface it as incomplete coverage.
      insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,
        source_kind,quantity_basis,remaining_quantity,unit_cost)
      values(new.branch_id,new.item_id,new.movement_id,'untracked_sale',remaining,0,null)
      returning * into layer;
      insert into private.inventory_cogs_allocations(invoice_id,branch_id,item_id,
        sale_movement_id,layer_id,quantity,unit_cost)
      values(new.invoice_id,new.branch_id,new.item_id,new.movement_id,
        layer.layer_id,remaining,null);
    end if;
    return new;
  elsif new.event_type='pos_refund' then
    qty:=new.after_quantity-new.before_quantity;
    if qty<=0 then raise exception 'Restocked refund movement must increase stock' using errcode='55000'; end if;
    refund_left:=qty;
    for allocation in
      select a.* from private.inventory_cogs_allocations a
      join public.business_inventory_movements sale on sale.movement_id=a.sale_movement_id
      where a.invoice_id=new.invoice_id and a.item_id=new.item_id and a.branch_id=new.branch_id
      order by sale.created_at,a.allocation_id for update of a loop
      exit when refund_left=0;
      select a.quantity-coalesce(sum(r.quantity),0)::integer into available
        from private.inventory_cogs_allocations a
        left join private.inventory_cogs_returns r using(allocation_id)
       where a.allocation_id=allocation.allocation_id group by a.quantity;
      if available<=0 then continue; end if;
      returned:=least(available,refund_left);
      insert into private.inventory_cogs_returns(refund_movement_id,allocation_id,quantity,unit_cost)
      values(new.movement_id,allocation.allocation_id,returned,allocation.unit_cost);
      update private.inventory_cost_layers set remaining_quantity=remaining_quantity+returned
       where layer_id=allocation.layer_id
         and remaining_quantity+returned<=quantity_basis;
      if not found then raise exception 'Inventory cost return exceeds its original allocation' using errcode='55000'; end if;
      refund_left:=refund_left-returned;
    end loop;
    if refund_left>0 then
      -- Legacy sales without a captured cost allocation return as unknown-cost stock.
      insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,
        source_kind,quantity_basis,remaining_quantity,unit_cost)
      values(new.branch_id,new.item_id,new.movement_id,'untracked_refund',refund_left,refund_left,null);
    end if;
    return new;
  end if;
  return new;
end $$;
revoke all on function private.capture_inventory_cost_movement() from public,anon,authenticated,service_role;
create trigger capture_inventory_cost_movement
  after insert on public.business_inventory_movements
  for each row execute function private.capture_inventory_cost_movement();

create function private.owner_inventory_cost_context(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare zone_name text; lo timestamptz; hi timestamptz; known_cogs numeric;
  known_units bigint; unknown_units bigint; invoice_count bigint; product_invoice_count bigint;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner'
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false)
     or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then
    raise exception 'Owner inventory cost report access or date range is invalid' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active finance branch required' using errcode='22023'; end if;
  lo:=p_from::timestamp at time zone zone_name;
  hi:=(p_to+1)::timestamp at time zone zone_name;
  select count(distinct a.invoice_id),
      coalesce(sum(a.quantity-coalesce(r.returned,0)) filter(where a.unit_cost is not null),0),
      coalesce(sum((a.quantity-coalesce(r.returned,0))*a.unit_cost) filter(where a.unit_cost is not null),0),
      coalesce(sum(a.quantity-coalesce(r.returned,0)) filter(where a.unit_cost is null),0)
    into product_invoice_count,known_units,known_cogs,unknown_units
  from private.inventory_cogs_allocations a
  join public.business_invoices i on i.invoice_id=a.invoice_id
  left join lateral (select sum(x.quantity)::integer returned from private.inventory_cogs_returns x
    where x.allocation_id=a.allocation_id) r on true
  where a.branch_id=p_branch and i.status in('active','refunded','void')
    and i.issued_at>=lo and i.issued_at<hi;
  select count(*) into invoice_count from public.business_invoices i
    where i.branch_id=p_branch and i.status in('active','refunded','void')
      and i.issued_at>=lo and i.issued_at<hi;
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,
    'cost_method','FIFO purchase receipt lots; count/opening stock stays unknown-cost',
    'inventory_cogs_known',known_cogs,'known_cost_units',known_units,
    'unknown_cost_units',unknown_units,'product_invoice_count',product_invoice_count,
    'invoice_count',invoice_count,'cost_coverage_complete',unknown_units=0,
    'cost_coverage_percent',case when known_units+unknown_units=0 then 100
      else round(100.0*known_units/(known_units+unknown_units),2) end,
    'basis','Invoice issue-date cohort net of restocked product returns; service materials are not included');
end $$;
revoke all on function private.owner_inventory_cost_context(uuid,date,date)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_inventory_cost_context(uuid,date,date) to authenticated;
create function public.get_owner_inventory_cost_context(p_branch uuid,p_from date,p_to date)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_inventory_cost_context(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_inventory_cost_context(uuid,date,date) from public,anon;
grant execute on function public.get_owner_inventory_cost_context(uuid,date,date) to authenticated;

notify pgrst,'reload schema';
commit;
