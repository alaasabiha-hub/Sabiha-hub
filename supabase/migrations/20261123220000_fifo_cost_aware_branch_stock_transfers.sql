begin;

-- Cost-aware branch transfers. The destination receives the source branch's
-- FIFO cost layers; unknown-cost stock remains unknown. No profit is created.
alter table public.business_inventory_movements
  drop constraint business_inventory_movements_event_type_check;
alter table public.business_inventory_movements
  add constraint business_inventory_movements_event_type_check
  check(event_type in('count','purchase_receipt','pos_sale','pos_refund','service_use','stock_transfer_out','stock_transfer_in'));

alter table private.inventory_cost_layers
  drop constraint inventory_cost_layers_source_kind_check;
alter table private.inventory_cost_layers
  add constraint inventory_cost_layers_source_kind_check
  check(source_kind in('opening_balance','purchase_receipt','stock_count','untracked_sale','untracked_refund','transfer_in'));

create table private.inventory_transfer_cost_lines (
  transfer_id uuid not null references public.business_stock_transfers(request_id),
  ordinal integer not null check(ordinal>0),
  source_layer_id uuid references private.inventory_cost_layers(layer_id),
  destination_layer_id uuid not null unique references private.inventory_cost_layers(layer_id),
  source_movement_id uuid not null references public.business_inventory_movements(movement_id),
  destination_movement_id uuid not null references public.business_inventory_movements(movement_id),
  quantity integer not null check(quantity>0),
  unit_cost numeric(12,2) check(unit_cost is null or (unit_cost>=0 and unit_cost<>'NaN'::numeric)),
  created_at timestamptz not null default clock_timestamp(),
  primary key(transfer_id,ordinal)
);
alter table private.inventory_transfer_cost_lines enable row level security;
revoke all on private.inventory_transfer_cost_lines from public,anon,authenticated,service_role;
create trigger immutable_inventory_transfer_cost_lines
  before update or delete on private.inventory_transfer_cost_lines
  for each row execute function private.immutable_loyalty_policy();

-- The FIFO movement trigger is intentionally a no-op for transfer movements;
-- the transfer RPC moves the exact source layers atomically.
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
  elsif new.event_type='pos_sale' then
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
      where a.invoice_id=new.invoice_id and a.item_id=new.item_id and a.branch_id=new.branch_id and sale.event_type='pos_sale' order by sale.created_at,a.allocation_id for update of a loop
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

create or replace function private.transfer_branch_stock(p_request uuid,p_from uuid,p_to uuid,p_quantity integer,p_reason text)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare a public.business_catalog_items%rowtype;b public.business_catalog_items%rowtype;old public.business_stock_transfers%rowtype;
  source_movement uuid:=gen_random_uuid(); destination_movement uuid:=gen_random_uuid(); destination_layer uuid; layer private.inventory_cost_layers%rowtype;
  remaining integer; take_qty integer; ordinal integer:=0; known_cost numeric(18,2):=0; unknown_qty integer:=0;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then raise exception 'Owner required' using errcode='42501'; end if;
  if p_request is null or p_from=p_to or p_quantity is null or p_quantity not between 1 and 100000 or length(trim(coalesce(p_reason,''))) not between 5 and 500 then raise exception 'Invalid transfer'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request::text,0));
  select * into old from public.business_stock_transfers where request_id=p_request;
  if found then
    if old.from_item<>p_from or old.to_item<>p_to or old.quantity<>p_quantity or old.reason<>trim(p_reason) then raise exception 'Transfer request already used'; end if;
    return p_request;
  end if;
  perform 1 from public.business_catalog_items where item_id in(p_from,p_to) order by item_id for update;
  select * into strict a from public.business_catalog_items where item_id=p_from;
  select * into strict b from public.business_catalog_items where item_id=p_to;
  if a.branch_id=b.branch_id or a.catalog_key<>b.catalog_key or a.item_type<>'product' or b.item_type<>'product' or a.stock_quantity is null or b.stock_quantity is null then raise exception 'Choose matching products from different branches with tracked stock'; end if;
  if a.stock_quantity<p_quantity then raise exception 'Insufficient stock'; end if;
  update public.business_catalog_items set stock_quantity=stock_quantity-p_quantity,updated_at=now() where item_id=p_from;
  update public.business_catalog_items set stock_quantity=stock_quantity+p_quantity,updated_at=now() where item_id=p_to;
  insert into public.business_stock_transfers(request_id,from_item,to_item,from_branch,to_branch,quantity,reason,actor_id)
    values(p_request,p_from,p_to,a.branch_id,b.branch_id,p_quantity,trim(p_reason),auth.uid());
  insert into public.business_inventory_movements(movement_id,request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id)
    values(source_movement,p_request,a.branch_id,p_from,'stock_transfer_out',a.stock_quantity,a.stock_quantity-p_quantity,trim(p_reason),auth.uid());
  insert into public.business_inventory_movements(movement_id,request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id)
    values(destination_movement,p_request,b.branch_id,p_to,'stock_transfer_in',b.stock_quantity,b.stock_quantity+p_quantity,trim(p_reason),auth.uid());
  remaining:=p_quantity;
  for layer in select * from private.inventory_cost_layers where branch_id=a.branch_id and item_id=p_from and remaining_quantity>0 order by created_at,layer_id for update loop
    exit when remaining=0;
    take_qty:=least(remaining,layer.remaining_quantity);
    update private.inventory_cost_layers set remaining_quantity=remaining_quantity-take_qty where layer_id=layer.layer_id;
    insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,source_kind,source_ordinal,quantity_basis,remaining_quantity,unit_cost)
      values(b.branch_id,p_to,destination_movement,'transfer_in',ordinal+1,take_qty,take_qty,layer.unit_cost) returning layer_id into destination_layer;
    insert into private.inventory_transfer_cost_lines(transfer_id,ordinal,source_layer_id,destination_layer_id,source_movement_id,destination_movement_id,quantity,unit_cost)
      values(p_request,ordinal+1,layer.layer_id,destination_layer,source_movement,destination_movement,take_qty,layer.unit_cost);
    if layer.unit_cost is null then unknown_qty:=unknown_qty+take_qty; else known_cost:=known_cost+take_qty*layer.unit_cost; end if;
    ordinal:=ordinal+1; remaining:=remaining-take_qty;
  end loop;
  if remaining>0 then
    insert into private.inventory_cost_layers(branch_id,item_id,source_movement_id,source_kind,source_ordinal,quantity_basis,remaining_quantity,unit_cost)
      values(b.branch_id,p_to,destination_movement,'transfer_in',ordinal+1,remaining,remaining,null) returning layer_id into destination_layer;
    insert into private.inventory_transfer_cost_lines(transfer_id,ordinal,source_layer_id,destination_layer_id,source_movement_id,destination_movement_id,quantity,unit_cost)
      values(p_request,ordinal+1,null,destination_layer,source_movement,destination_movement,remaining,null);
    unknown_qty:=unknown_qty+remaining;
  end if;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(auth.uid()::text,auth.uid(),'stock_transfer','business_stock_transfers',p_request::text,a.branch_id,trim(p_reason),
      jsonb_build_object('to_branch',b.branch_id,'quantity',p_quantity,'known_fifo_cost_egp',round(known_cost,2),'unknown_cost_quantity',unknown_qty));
  return p_request;
end $$;
revoke all on function private.transfer_branch_stock(uuid,uuid,uuid,integer,text) from public,anon;
grant execute on function private.transfer_branch_stock(uuid,uuid,uuid,integer,text) to authenticated;
notify pgrst,'reload schema';
commit;
