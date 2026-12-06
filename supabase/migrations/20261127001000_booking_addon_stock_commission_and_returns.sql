begin;

-- Each accepted add-on is its own booked service unit, while its invoice,
-- collection, sale and return remain attached to the original booking invoice.
-- Keep stock evidence keyed by the child service order (one recipe/use per
-- service), and keep only the parent invoice identity for accounting.
create or replace function private.snapshot_service_material_recipe()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare w private.cashier_service_worklines; r private.service_material_recipes;
  branch uuid; service uuid; invoice text; booking uuid; addon private.customer_booking_service_addons;
begin
  if new.status is distinct from 'in_progress' or old.status is not distinct from new.status then return new; end if;
  select * into w from private.cashier_service_worklines where order_id=new.order_id;
  if found then
    branch:=w.branch_id;service:=w.item_id;invoice:=w.invoice_id;
  else
    select * into addon from private.customer_booking_service_addons where service_order_id=new.order_id;
    if found then
      if not exists(select 1 from public.business_orders o
          join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
          join public.business_invoices i on i.invoice_id=addon.invoice_id
          join public.business_order_items invoice_line on invoice_line.order_item_id=addon.invoice_order_item_id
            and invoice_line.order_id=addon.original_order_id
          where o.order_id=addon.service_order_id and o.created_by='customer_booking_addon'
            and o.order_type='service' and o.booking_id=addon.service_booking_id
            and b.branch_id=addon.branch_id and b.catalog_item_id=addon.service_item_id
            and i.order_id=addon.original_order_id and i.branch_id=addon.branch_id and i.status='active'
            and invoice_line.item_id=addon.service_item_id
            and exists(select 1 from private.customer_booking_service_addon_acceptances a
              where a.request_id=addon.request_id and a.invoice_id=addon.invoice_id
                and a.creator_xid is not null)) then
        raise exception 'Accepted add-on service/invoice linkage is inconsistent' using errcode='55000';
      end if;
      branch:=addon.branch_id;service:=addon.service_item_id;invoice:=addon.invoice_id;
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

create or replace function private.consume_customer_booking_material(p_order uuid,p_work_event uuid)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare o public.business_orders; b public.bookings; i public.business_invoices;
  snap private.service_material_recipe_snapshots; line jsonb;
  material public.business_catalog_items; before_qty integer; after_qty integer;
  move uuid; known_cost numeric:=0; unknown_qty integer:=0;
  total_qty integer:=0; material_count integer:=0; addon private.customer_booking_service_addons;
  service_item uuid; expected_invoice text;
begin
  if auth.uid() is null or p_order is null or p_work_event is null then
    raise exception 'Authenticated completed booking and work event required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('service-material-use:'||p_work_event::text||':'||p_order::text,0));
  if exists(select 1 from private.service_material_cost_assessments where order_id=p_order) then return; end if;
  select * into strict o from public.business_orders where order_id=p_order for update;
  if o.order_type<>'service' or o.status not in('completed','delivered') or o.booking_id is null then
    raise exception 'Completed customer booking service order required' using errcode='55000';
  end if;
  select * into strict b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  select * into addon from private.customer_booking_service_addons where service_order_id=o.order_id;
  if found then
    if o.created_by<>'customer_booking_addon' or addon.service_booking_id<>b.id
       or addon.branch_id<>o.branch_id or addon.service_item_id<>b.catalog_item_id
       or not exists(select 1 from private.customer_booking_service_addon_acceptances a
          where a.request_id=addon.request_id and a.invoice_id=addon.invoice_id) then
      raise exception 'Accepted add-on service mapping required for material consumption' using errcode='55000';
    end if;
    expected_invoice:=addon.invoice_id;service_item:=addon.service_item_id;
  else
    if o.created_by<>'customer_booking' then raise exception 'Customer booking service order required' using errcode='55000'; end if;
    expected_invoice:='BOOKING-'||b.id::text;service_item:=b.catalog_item_id;
    if (select count(*) from public.business_orders pair
        where pair.booking_id=b.id and pair.order_type='service')<>1 then
      raise exception 'Unambiguous original booking order required' using errcode='55000'; end if;
  end if;
  select * into strict i from public.business_invoices where invoice_id=expected_invoice
    and branch_id=o.branch_id and status='active';
  if exists(select 1 from private.service_material_cost_assessments where order_id=o.order_id) then return; end if;
  select * into snap from private.service_material_recipe_snapshots where order_id=o.order_id;
  if not found then
    insert into private.service_material_cost_assessments(work_event,order_id,invoice_id,branch_id,
      service_item_id,recipe_configured,material_count,material_quantity,unknown_cost_quantity,known_cost_egp)
    values(p_work_event,o.order_id,i.invoice_id,o.branch_id,service_item,false,0,0,1,0);
    return;
  end if;
  if snap.invoice_id<>i.invoice_id or snap.branch_id<>o.branch_id or snap.service_item_id<>service_item then
    raise exception 'Frozen service recipe does not match this invoice and branch service' using errcode='55000';
  end if;
  if not snap.configured then
    insert into private.service_material_cost_assessments(work_event,order_id,invoice_id,branch_id,
      service_item_id,recipe_version,recipe_configured,material_count,material_quantity,unknown_cost_quantity,known_cost_egp)
    values(p_work_event,o.order_id,i.invoice_id,o.branch_id,service_item,snap.recipe_version,false,0,0,1,0);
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
    if after_qty<0 then raise exception 'Insufficient service material stock: %',material.name using errcode='55000'; end if;
    update public.business_catalog_items set stock_quantity=after_qty,updated_at=clock_timestamp()
      where item_id=material.item_id;
    insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,
      before_quantity,after_quantity,reason,actor_id,invoice_id)
    values(gen_random_uuid(),o.branch_id,material.item_id,'service_use',before_qty,after_qty,
      'Completed booking service · order '||o.order_id::text,auth.uid(),i.invoice_id)
    returning movement_id into move;
    insert into private.service_material_consumptions(work_event,material_item_id,movement_id,quantity)
      values(p_work_event,material.item_id,move,(line->>'quantity')::integer);
    material_count:=material_count+1;total_qty:=total_qty+(line->>'quantity')::integer;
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
  values(p_work_event,o.order_id,i.invoice_id,o.branch_id,service_item,snap.recipe_version,
    true,material_count,total_qty,unknown_qty,known_cost);
end $$;
revoke all on function private.consume_customer_booking_material(uuid,uuid) from public,anon,authenticated,service_role;

create or replace function private.consume_customer_booking_material_after_completion()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare event_id uuid;
begin
  if old.status is not distinct from new.status or new.status not in('completed','delivered')
     or new.order_type<>'service' or new.booking_id is null
     or new.created_by not in('customer_booking','customer_booking_addon') then return new; end if;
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

-- Keep the established cashier commission validator and delegate only mapped
-- addon orders to this stricter independent validator.
create function private.validate_customer_booking_addon_commission_row(p_row private.cashier_service_commissions)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare o public.business_orders; b public.bookings; i public.business_invoices;
  a private.customer_booking_service_addons; e private.hr_employment; profile public.staff_profiles;
  expected jsonb; base numeric; crew uuid[]; allocation numeric;
begin
  select * into strict o from public.business_orders where order_id=p_row.order_id;
  if o.order_type<>'service' or o.created_by<>'customer_booking_addon' or o.booking_id is null then
    raise exception 'Mapped customer service add-on required' using errcode='55000'; end if;
  select * into strict a from private.customer_booking_service_addons where service_order_id=o.order_id;
  select * into strict b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  select * into strict i from public.business_invoices where invoice_id=a.invoice_id and order_id=a.original_order_id
    and branch_id=a.branch_id and status='active' and created_by='customer_booking';
  crew:=a.assigned_staff_ids;base:=a.pre_tax_base;
  if a.branch_id<>o.branch_id or a.service_booking_id<>b.id or a.service_item_id<>b.catalog_item_id
     or o.assigned_staff_ids is distinct from crew or b.assigned_staff_ids is distinct from crew
     or crew is null or cardinality(crew)=0 or array_position(crew,null)is not null
     or (select count(distinct x) from unnest(crew) x)<>cardinality(crew)
     or not(p_row.staff_id=any(crew)) or p_row.base_before_discount_exact<>base
     or p_row.assigned_count<>cardinality(crew)
     or not exists(select 1 from public.business_order_items child_line
        where child_line.order_item_id=a.order_item_id and child_line.order_id=o.order_id
          and child_line.item_id=a.service_item_id and child_line.quantity=1)
     or not exists(select 1 from public.business_order_items invoice_line
        where invoice_line.order_item_id=a.invoice_order_item_id and invoice_line.order_id=a.original_order_id
          and invoice_line.item_id=a.service_item_id and invoice_line.quantity=1)
     or not exists(select 1 from private.customer_booking_service_addon_acceptances acceptance
        where acceptance.request_id=a.request_id and acceptance.invoice_id=a.invoice_id
          and acceptance.creator_xid is not null)
     or not exists(select 1 from private.service_work_ledger x where x.order_id=o.order_id
        and x.actor_id=auth.uid() and x.command_id is not null and x.creator_xid=txid_current()
        and x.next_status='in_progress') then
    raise exception 'Accepted frozen add-on service, employee and actual start required' using errcode='55000';
  end if;
  select * into profile from public.staff_profiles where user_id=p_row.staff_id and is_active
    and (role='owner' or exists(select 1 from public.staff_branch_access x where x.user_id=p_row.staff_id and x.branch_id=o.branch_id));
  select * into e from private.hr_employment where staff_id=p_row.staff_id and currency='EGP'
    and starts_on<=current_date and (ends_on is null or ends_on>=current_date);
  if profile.user_id is null or e.staff_id is null or p_row.employment_snapshot is distinct from to_jsonb(e)
     or p_row.staff_name is distinct from profile.full_name then
    raise exception 'Active branch employee with current EGP employment required' using errcode='55000';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('owner-service-commission:'||o.branch_id||':'||a.service_item_id,0));
  expected:=private.calculate_service_commission(o.branch_id,a.service_item_id,base,crew);
  if expected->>'configured'='true' then
    select (x->>'amount')::numeric into allocation from jsonb_array_elements(expected->'allocations') x
      where (x->>'staff_id')::uuid=p_row.staff_id;
    if p_row.service_policy_snapshot is distinct from expected or p_row.amount is distinct from allocation
       or p_row.rate_percent<>0 then raise exception 'Owner-reviewed addon commission policy required' using errcode='55000'; end if;
  elsif p_row.service_policy_snapshot is not null or p_row.rate_percent is distinct from e.commission_percent
       or p_row.amount is distinct from round(base*e.commission_percent/100/cardinality(crew),2) then
    raise exception 'Frozen add-on employee commission must use the exact pre-discount tax-reviewed service base' using errcode='55000';
  end if;
end $$;
revoke all on function private.validate_customer_booking_addon_commission_row(private.cashier_service_commissions)
  from public,anon,authenticated,service_role;

do $$ declare d text; old_fragment text; new_fragment text; begin
  d:=pg_get_functiondef('private.validate_service_policy_commission()'::regprocedure);
  old_fragment:=$old$if not found or o.order_type<>'service' or o.created_by<>'customer_booking'
     or o.booking_id is null then
    raise exception 'Canonical cashier workline or original customer booking required' using errcode='55000';
  end if;$old$;
  new_fragment:=$new$if not found or o.order_type<>'service' or o.booking_id is null then
    raise exception 'Canonical cashier workline or customer booking service required' using errcode='55000';
  end if;
  if o.created_by='customer_booking_addon' then
    perform private.validate_customer_booking_addon_commission_row(new);
    return new;
  end if;
  if o.created_by<>'customer_booking' then
    raise exception 'Canonical cashier workline or original customer booking required' using errcode='55000';
  end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Commission validator changed; review addon handoff'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

create function private.customer_booking_addon_commission_after_service_status()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare a private.customer_booking_service_addons; event_id uuid; worker uuid;
  e private.hr_employment; staff_name text; policy jsonb; amount numeric; line_count integer;
begin
  if old.status is not distinct from new.status or new.order_type<>'service'
     or new.created_by<>'customer_booking_addon' or new.booking_id is null
     or new.status not in('in_progress','completed') then return new; end if;
  select * into strict a from private.customer_booking_service_addons where service_order_id=new.order_id;
  select ledger_row.event_id into event_id from private.service_work_ledger ledger_row
   where ledger_row.target_kind='order' and ledger_row.order_id=new.order_id and ledger_row.actor_id=auth.uid()
     and ledger_row.creator_xid=txid_current() and ledger_row.next_status=new.status
   order by ledger_row.created_at desc limit 1;
  if event_id is null then raise exception 'Current authorized add-on service work event required' using errcode='42501'; end if;
  if a.invoice_id is null or not exists(select 1 from private.customer_booking_service_addon_acceptances x
      where x.request_id=a.request_id and x.invoice_id=a.invoice_id) then
    raise exception 'Accepted original-invoice add-on service required' using errcode='55000'; end if;
  if new.status='in_progress' then
    if new.assigned_staff_ids is distinct from a.assigned_staff_ids or cardinality(a.assigned_staff_ids)=0 then
      raise exception 'Frozen assigned add-on crew required' using errcode='55000'; end if;
    policy:=private.calculate_service_commission(a.branch_id,a.service_item_id,a.pre_tax_base,a.assigned_staff_ids);
    for worker in select x from unnest(a.assigned_staff_ids) x order by x loop
      perform pg_advisory_xact_lock(hashtextextended('hr:'||worker,0));
      select * into e from private.hr_employment where staff_id=worker and currency='EGP'
        and starts_on<=current_date and (ends_on is null or ends_on>=current_date) for share;
      select full_name into staff_name from public.staff_profiles where user_id=worker and is_active
        and (role='owner' or exists(select 1 from public.staff_branch_access x where x.user_id=worker and x.branch_id=a.branch_id));
      if e.staff_id is null or staff_name is null then
        raise exception 'Active branch employee with EGP employment required for add-on commission' using errcode='55000'; end if;
      if policy->>'configured'='true' then
        select (x->>'amount')::numeric into amount from jsonb_array_elements(policy->'allocations') x
          where (x->>'staff_id')::uuid=worker;
        insert into private.cashier_service_commissions(order_id,staff_id,staff_name,base_before_discount_exact,
          rate_percent,assigned_count,amount,employment_snapshot,service_policy_snapshot)
        values(new.order_id,worker,staff_name,a.pre_tax_base,0,cardinality(a.assigned_staff_ids),amount,to_jsonb(e),policy);
      else
        insert into private.cashier_service_commissions(order_id,staff_id,staff_name,base_before_discount_exact,
          rate_percent,assigned_count,amount,employment_snapshot)
        values(new.order_id,worker,staff_name,a.pre_tax_base,e.commission_percent,cardinality(a.assigned_staff_ids),
          round(a.pre_tax_base*e.commission_percent/100/cardinality(a.assigned_staff_ids),2),to_jsonb(e));
      end if;
    end loop;
    return new;
  end if;
  -- The earnings table has an older cashier-material trigger. Record this
  -- child service's frozen recipe before earnings, independent of trigger order.
  perform private.consume_customer_booking_material(new.order_id,event_id);
  select count(*) into line_count from private.cashier_service_commissions c
    where c.order_id=new.order_id and c.staff_id=any(a.assigned_staff_ids);
  if line_count<>cardinality(a.assigned_staff_ids)
     or exists(select 1 from private.cashier_service_commissions c where c.order_id=new.order_id
       and not(c.staff_id=any(a.assigned_staff_ids))) then
    raise exception 'Exact add-on performed crew must have frozen commissions before completion' using errcode='55000';
  end if;
  for worker in select c.staff_id from private.cashier_service_commissions c
    where c.order_id=new.order_id order by c.staff_id loop
    perform pg_advisory_xact_lock(hashtextextended('hr:'||worker,0));
    insert into private.cashier_service_earnings(order_id,staff_id,work_event)
      values(new.order_id,worker,event_id);
  end loop;
  return new;
end $$;
revoke all on function private.customer_booking_addon_commission_after_service_status() from public,anon,authenticated,service_role;
create trigger customer_booking_addon_commission_after_service_status
  after update of status on public.business_orders
  for each row execute function private.customer_booking_addon_commission_after_service_status();

-- Every refund against the original invoice proportionally reverses earned
-- commissions from both the original service and each completed add-on unit.
create or replace function private.reconcile_customer_booking_commission_reversals(p_invoice text)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; b public.bookings;
  returned numeric; c record; target numeric; reversed numeric; delta numeric; payment uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('booking-commission-return:'||p_invoice,0));
  select * into i from public.business_invoices where invoice_id=p_invoice for share;
  if not found or i.created_by<>'customer_booking' or i.total<=0 then return; end if;
  select * into o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id
    and created_by='customer_booking' and order_type='service' and booking_id is not null;
  if not found or p_invoice<>'BOOKING-'||o.booking_id::text then return; end if;
  select * into b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  if not found or (select count(*) from public.business_orders x where x.booking_id=b.id and x.order_type='service')<>1 then return; end if;
  select coalesce(sum(e.amount),0), (array_agg(e.payment_id order by e.created_at desc,e.payment_id desc))[1]
    into returned,payment from public.business_payment_events e
    where e.invoice_id=p_invoice and e.event_type in('refund','collection_refund');
  if returned<=0 then return; end if;
  for c in
    select commission.order_id,commission.staff_id,commission.amount
      from private.cashier_service_commissions commission
      join private.cashier_service_earnings earning using(order_id,staff_id)
     where commission.order_id=o.order_id
        or exists(select 1 from private.customer_booking_service_addons addon
          where addon.invoice_id=p_invoice and addon.service_order_id=commission.order_id)
  loop
    target:=least(c.amount,round(c.amount*least(1,returned/i.total),2));
    select coalesce(sum(r.amount),0) into reversed from private.customer_booking_commission_reversals r
      where r.order_id=c.order_id and r.staff_id=c.staff_id;
    delta:=target-reversed;
    if delta>0 then
      insert into private.customer_booking_commission_reversals(payment_id,order_id,staff_id,invoice_id,branch_id,amount)
      values(payment,c.order_id,c.staff_id,p_invoice,i.branch_id,delta)
      on conflict(payment_id,order_id,staff_id) do nothing;
    end if;
  end loop;
end $$;

create or replace function private.reconcile_customer_booking_commission_earning()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare invoice text;
begin
  select coalesce(a.invoice_id,'BOOKING-'||o.booking_id::text) into invoice
    from public.business_orders o
    left join private.customer_booking_service_addons a on a.service_order_id=o.order_id
   where o.order_id=new.order_id and o.order_type='service'
     and ((o.created_by='customer_booking' and o.booking_id is not null)
       or (o.created_by='customer_booking_addon' and a.service_order_id is not null));
  if invoice is not null then perform private.reconcile_customer_booking_commission_reversals(invoice); end if;
  return new;
end $$;
revoke all on function private.reconcile_customer_booking_commission_reversals(text),
  private.reconcile_customer_booking_commission_earning() from public,anon,authenticated,service_role;

create or replace function private.cashier_commission_source_branch(p_order uuid)
returns uuid language sql stable security definer set search_path=pg_catalog as $$
  select coalesce(
    (select w.branch_id from private.cashier_service_worklines w where w.order_id=p_order),
    (select a.branch_id from private.customer_booking_service_addons a
      join public.business_orders o on o.order_id=a.service_order_id and o.created_by='customer_booking_addon'
      join public.business_invoices i on i.invoice_id=a.invoice_id and i.order_id=a.original_order_id
        and i.branch_id=a.branch_id and i.created_by='customer_booking' and i.status='active'
      where a.service_order_id=p_order and exists(select 1 from private.customer_booking_service_addon_acceptances x
        where x.request_id=a.request_id and x.invoice_id=a.invoice_id)),
    (select o.branch_id from public.business_orders o
      join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
      join public.business_invoices i on i.order_id=o.order_id and i.branch_id=o.branch_id
        and i.invoice_id='BOOKING-'||b.id::text
      where o.order_id=p_order and o.order_type='service'
        and o.created_by='customer_booking' and i.created_by='customer_booking'
        and (select count(*) from public.business_orders x where x.booking_id=b.id and x.order_type='service')=1
        and (select count(*) from public.business_invoices x where x.order_id=o.order_id and x.status<>'void')=1)
  )
$$;

-- Personal payroll commission lines must include add-ons under their original
-- invoice/branch identifier, while retaining one earning row per service/worker.
create or replace function private.cashier_payroll_commission_lines(
  p_staff uuid,p_from timestamptz,p_to timestamptz
) returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select coalesce((select jsonb_agg(jsonb_build_object(
    'invoice_id',coalesce(w.invoice_id,a.invoice_id,i.invoice_id),'order_id',c.order_id,
    'branch_id',coalesce(w.branch_id,a.branch_id,o.branch_id),'before_discount',c.base_before_discount_exact,
    'tax_excluded',true,'rate_percent',case when c.service_policy_snapshot is null then c.rate_percent end,
    'service_policy_version',c.service_policy_snapshot->'version',
    'allocation_share_percent',(select x->'share_percent' from jsonb_array_elements(c.service_policy_snapshot->'allocations') x
      where (x->>'staff_id')::uuid=c.staff_id),'assigned_count',c.assigned_count,
    'commission_gross',c.amount,'commission_reversed',private.booking_commission_reversed(c.order_id,c.staff_id),
    'commission',greatest(c.amount-private.booking_commission_reversed(c.order_id,c.staff_id),0),'earned_at',x.earned_at,
    'model',case when c.service_policy_snapshot is not null then 'owner_service_policy'
      when o.created_by in('customer_booking','customer_booking_addon') then 'original_booking_pre_discount'
      else 'cashier_frozen_lines' end) order by x.earned_at,c.order_id)
    from private.cashier_service_earnings x
    join private.cashier_service_commissions c using(order_id,staff_id)
    join public.business_orders o on o.order_id=x.order_id
    left join private.cashier_service_worklines w on w.order_id=x.order_id
    left join private.customer_booking_service_addons a on a.service_order_id=x.order_id
    left join public.business_invoices i on i.order_id=o.order_id
      and i.invoice_id=coalesce(w.invoice_id,a.invoice_id,'BOOKING-'||o.booking_id::text)
    where c.staff_id=p_staff and x.earned_at>=p_from and x.earned_at<p_to
      and private.cashier_commission_source_branch(x.order_id) is not null),'[]'::jsonb)
$$;

revoke all on function private.cashier_commission_source_branch(uuid),
  private.cashier_payroll_commission_lines(uuid,timestamptz,timestamptz)
  from public,anon,authenticated,service_role;
grant execute on function private.cashier_payroll_commission_lines(uuid,timestamptz,timestamptz)
  to authenticated;

notify pgrst,'reload schema';
commit;
