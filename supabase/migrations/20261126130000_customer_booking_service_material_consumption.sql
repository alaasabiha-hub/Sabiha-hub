begin;

-- Customer-created service bookings use their original BOOKING-* invoice and
-- original service order. They do not have cashier_service_worklines, so the
-- cashier-only recipe hooks previously skipped their material use entirely.
-- Expand the assessment identity to the canonical business order, retaining
-- the one-assessment-per-service-unit uniqueness guarantee.
do $$
declare fk_name text; fk_count integer;
begin
  select count(*),min(c.conname) into fk_count,fk_name
  from pg_catalog.pg_constraint c
  where c.conrelid='private.service_material_cost_assessments'::regclass
    and c.confrelid='private.cashier_service_worklines'::regclass
    and c.contype='f';
  if fk_count<>1 then
    raise exception 'Expected one cashier-workline FK on service material assessments; review schema before changing it';
  end if;
  execute format('alter table private.service_material_cost_assessments drop constraint %I',fk_name);
  alter table private.service_material_cost_assessments
    add constraint service_material_cost_assessments_order_id_business_order_fkey
    foreign key(order_id) references public.business_orders(order_id);
end
$$;

create or replace function private.snapshot_service_material_recipe()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare w private.cashier_service_worklines; r private.service_material_recipes;
  branch uuid; service uuid; invoice text; booking uuid;
begin
  if new.status is distinct from 'in_progress' or old.status is not distinct from new.status then return new; end if;
  select * into w from private.cashier_service_worklines where order_id=new.order_id;
  if found then
    branch:=w.branch_id;service:=w.item_id;invoice:=w.invoice_id;
  else
    -- Strictly adopt the existing, unambiguous customer-created booking tuple.
    select o.booking_id,b.branch_id,b.catalog_item_id,i.invoice_id
      into booking,branch,service,invoice
    from public.business_orders o
    join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
    join public.business_invoices i on i.order_id=o.order_id and i.branch_id=o.branch_id
    where o.order_id=new.order_id and o.order_type='service'
      and o.created_by='customer_booking'
      and i.invoice_id='BOOKING-'||b.id::text and i.status='active'
      and (select count(*) from public.business_orders pair
        where pair.booking_id=b.id and pair.order_type='service')=1;
    if not found then return new; end if;
  end if;
  select * into r from private.service_material_recipes
    where branch_id=branch and service_item_id=service and enabled;
  if found then
    insert into private.service_material_recipe_snapshots(order_id,invoice_id,branch_id,service_item_id,recipe_version,configured,lines)
      values(new.order_id,invoice,branch,service,r.recipe_version,true,r.lines);
  else
    insert into private.service_material_recipe_snapshots(order_id,invoice_id,branch_id,service_item_id,recipe_version,configured,lines)
      values(new.order_id,invoice,branch,service,null,false,'[]');
  end if;
  return new;
end $$;

create function private.consume_customer_booking_material(p_order uuid,p_work_event uuid)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare o public.business_orders; b public.bookings; i public.business_invoices;
  snap private.service_material_recipe_snapshots; line jsonb;
  material public.business_catalog_items; before_qty integer; after_qty integer;
  move uuid; known_cost numeric:=0; unknown_qty integer:=0;
  total_qty integer:=0; material_count integer:=0;
begin
  if auth.uid() is null or p_order is null or p_work_event is null then
    raise exception 'Authenticated completed booking and work event required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('service-material-use:'||p_work_event::text||':'||p_order::text,0));
  if exists(select 1 from private.service_material_cost_assessments where order_id=p_order) then return; end if;
  select * into strict o from public.business_orders where order_id=p_order for update;
  if o.order_type<>'service' or o.status not in('completed','delivered')
     or o.created_by<>'customer_booking' or o.booking_id is null then
    raise exception 'Completed customer booking service order required' using errcode='55000';
  end if;
  select * into strict b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  select * into strict i from public.business_invoices where order_id=o.order_id
    and branch_id=o.branch_id and invoice_id='BOOKING-'||b.id::text;
  if (select count(*) from public.business_orders pair
      where pair.booking_id=b.id and pair.order_type='service')<>1 then
    raise exception 'Unambiguous original booking order required' using errcode='55000';
  end if;
  select * into snap from private.service_material_recipe_snapshots where order_id=o.order_id;
  if not found then
    insert into private.service_material_cost_assessments(work_event,order_id,invoice_id,branch_id,
      service_item_id,recipe_configured,material_count,material_quantity,unknown_cost_quantity,known_cost_egp)
    values(p_work_event,o.order_id,i.invoice_id,o.branch_id,b.catalog_item_id,false,0,0,1,0);
    return;
  end if;
  if not snap.configured then
    insert into private.service_material_cost_assessments(work_event,order_id,invoice_id,branch_id,
      service_item_id,recipe_version,recipe_configured,material_count,material_quantity,unknown_cost_quantity,known_cost_egp)
    values(p_work_event,o.order_id,i.invoice_id,o.branch_id,b.catalog_item_id,snap.recipe_version,false,0,0,1,0);
    return;
  end if;
  for line in select value from jsonb_array_elements(snap.lines) order by value->>'item_id' loop
    select * into material from public.business_catalog_items
      where item_id=(line->>'item_id')::uuid for update;
    if not found or material.branch_id<>o.branch_id or material.item_type<>'product'
       or material.stock_quantity is null then
      raise exception 'Frozen recipe material is not a counted product in the booking branch' using errcode='55000';
    end if;
    before_qty:=material.stock_quantity;
    after_qty:=before_qty-(line->>'quantity')::integer;
    if after_qty<0 then
      raise exception 'Insufficient service material stock: %',material.name using errcode='55000';
    end if;
    update public.business_catalog_items set stock_quantity=after_qty,updated_at=clock_timestamp()
      where item_id=material.item_id;
    insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,
      before_quantity,after_quantity,reason,actor_id,invoice_id)
    values(gen_random_uuid(),o.branch_id,material.item_id,'service_use',before_qty,after_qty,
      'Completed original customer booking service · order '||o.order_id::text,auth.uid(),i.invoice_id)
    returning movement_id into move;
    insert into private.service_material_consumptions(work_event,material_item_id,movement_id,quantity)
      values(p_work_event,material.item_id,move,(line->>'quantity')::integer);
    material_count:=material_count+1;
    total_qty:=total_qty+(line->>'quantity')::integer;
  end loop;
  select coalesce(sum(a.quantity*a.unit_cost) filter(where a.unit_cost is not null),0),
         coalesce(sum(a.quantity) filter(where a.unit_cost is null),0)::integer
    into known_cost,unknown_qty
  from private.service_material_consumptions c
  join private.inventory_cogs_allocations a on a.sale_movement_id=c.movement_id
  where c.work_event=p_work_event;
  insert into private.service_material_cost_assessments(work_event,order_id,invoice_id,branch_id,
    service_item_id,recipe_version,recipe_configured,material_count,material_quantity,
    unknown_cost_quantity,known_cost_egp)
  values(p_work_event,o.order_id,i.invoice_id,o.branch_id,b.catalog_item_id,
    snap.recipe_version,true,material_count,total_qty,unknown_qty,known_cost);
end $$;
revoke all on function private.consume_customer_booking_material(uuid,uuid) from public,anon,authenticated,service_role;

create function private.consume_customer_booking_material_after_completion()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare event_id uuid;
begin
  if old.status is not distinct from new.status or new.status not in('completed','delivered')
     or new.order_type<>'service' or new.booking_id is null or new.created_by<>'customer_booking' then
    return new;
  end if;
  select e.event_id into event_id from private.service_work_ledger e
    where e.target_kind='order' and e.order_id=new.order_id and e.next_status='completed'
      and e.actor_id=auth.uid() and e.creator_xid=txid_current()
    order by e.created_at desc limit 1;
  if event_id is null then
    raise exception 'Current authorized completion witness required for material consumption' using errcode='42501';
  end if;
  perform private.consume_customer_booking_material(new.order_id,event_id);
  return new;
end $$;
revoke all on function private.consume_customer_booking_material_after_completion() from public,anon,authenticated,service_role;
create trigger customer_booking_service_material_after_completion
  after update of status on public.business_orders
  for each row execute function private.consume_customer_booking_material_after_completion();

-- Include original app booking services in the owner's completed-unit coverage
-- denominator. Never turn a missing/unconfigured cost into confirmed profit.
do $$
declare d text; old_fragment text; new_fragment text; patched text;
begin
  d:=pg_get_functiondef('private.owner_inventory_cost_context(uuid,date,date)'::regprocedure);
  old_fragment:=$old$select count(*) into completed_service_units from private.cashier_service_worklines w
    join public.business_orders o using(order_id) join public.business_invoices i on i.invoice_id=w.invoice_id
    where w.branch_id=p_branch and o.status in('completed','delivered') and i.status in('active','refunded','void')
      and i.issued_at>=lo and i.issued_at<hi;$old$;
  new_fragment:=$new$select count(*) into completed_service_units from private.cashier_service_worklines w
    join public.business_orders o using(order_id) join public.business_invoices i on i.invoice_id=w.invoice_id
    where w.branch_id=p_branch and o.status in('completed','delivered') and i.status in('active','refunded','void')
      and i.issued_at>=lo and i.issued_at<hi;
  completed_service_units:=completed_service_units+(
    select count(*) from public.business_orders booking_order
    join public.bookings booking on booking.id=booking_order.booking_id
      and booking.branch_id=booking_order.branch_id
    join public.business_invoices booking_invoice on booking_invoice.order_id=booking_order.order_id
      and booking_invoice.branch_id=booking_order.branch_id
      and booking_invoice.invoice_id='BOOKING-'||booking.id::text
    where booking_order.branch_id=p_branch and booking_order.order_type='service'
      and booking_order.created_by='customer_booking'
      and booking_order.status in('completed','delivered')
      and booking_invoice.status in('active','refunded','void')
      and booking_invoice.issued_at>=lo and booking_invoice.issued_at<hi);$new$;
  if position(old_fragment in d)=0 then
    raise exception 'Owner inventory completion denominator changed; manual review required';
  end if;
  patched:=replace(d,old_fragment,new_fragment);
  if patched=d then raise exception 'Owner inventory booking coverage patch was not applied'; end if;
  execute patched;
end $$;

commit;
