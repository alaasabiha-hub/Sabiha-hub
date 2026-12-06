begin;

-- Cashier-created unpaid drafts belong to the signed-in cashier's branch.
-- Cancelling one is a non-financial workflow action; keep the PIN session,
-- branch, version, idempotency and issued-invoice guards, but do not require a
-- second manager-PIN permission for this POS-only operation.
do $$
declare
  d text;
  old_fragment text;
begin
  d := pg_get_functiondef(
    'private.cancel_cashier_draft(uuid,uuid,uuid,integer,text)'::regprocedure
  );
  old_fragment := $old$if exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required) then perform private.cashier_require_pin_action(p_branch,'cancel');end if;$old$;
  if position(old_fragment in d) = 0 then
    raise exception 'Unpaid draft cancellation guard changed; refusing unsafe rewrite';
  end if;
  execute replace(d, old_fragment, '');
end
$$;

-- Service pricing still comes from the selected vehicle class in the reviewed
-- quote. A walk-in service does not need a customer or vehicle record; future
-- bookings and reward/fleet flows continue to require their normal binding.
do $$
declare
  d text;
  old_fragment text;
  new_fragment text;
begin
  d := pg_get_functiondef(
    'private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure
  );

  old_fragment := $old$select *into b from private.cashier_draft_subjects where draft_id=p_draft for update;
 if not found or b.version<>p_expected_binding_version or b.draft_version<>d.version then raise exception 'Current customer/car confirmation required'using errcode='40001';end if;
 if b.subject_kind='app_customer'then customer_ref:=b.subject_id;vehicle_ref:=b.car_id;
 elsif b.subject_kind='offline_profile'then
 perform 1 from private.offline_customer_profiles where profile_id=b.subject_id and created_branch_id=p_branch for share;
 if not found then raise exception 'Typed offline customer unavailable'using errcode='42501';end if;
 perform 1 from private.offline_customer_car_refs where profile_id=b.subject_id and car_ref_id=b.car_id for share;
 if not found then raise exception 'Owned offline car unavailable'using errcode='42501';end if;
 else raise exception 'Explicit supported customer source required'using errcode='22023';end if;$old$;
  new_fragment := $new$select *into b from private.cashier_draft_subjects where draft_id=p_draft for update;
 if not found then
  if p_expected_binding_version<>0 or p_start is not null then raise exception 'Customer and vehicle are required for a future booking'using errcode='22023';end if;
  customer_ref:=null;vehicle_ref:=null;
 else
  if b.version<>p_expected_binding_version or b.draft_version<>d.version then raise exception 'Current customer/car confirmation required'using errcode='40001';end if;
  if b.subject_kind='app_customer'then customer_ref:=b.subject_id;vehicle_ref:=b.car_id;
  elsif b.subject_kind='offline_profile'then
   perform 1 from private.offline_customer_profiles where profile_id=b.subject_id and created_branch_id=p_branch for share;
   if not found then raise exception 'Typed offline customer unavailable'using errcode='42501';end if;
   perform 1 from private.offline_customer_car_refs where profile_id=b.subject_id and car_ref_id=b.car_id for share;
   if not found then raise exception 'Owned offline car unavailable'using errcode='42501';end if;
  else raise exception 'Explicit supported customer source required'using errcode='22023';end if;
 end if;$new$;
  if position(old_fragment in d) = 0 then
    raise exception 'Mixed cashier binding guard changed; refusing unsafe rewrite';
  end if;
  d := replace(d, old_fragment, new_fragment);

  old_fragment := $old$if exists(select 1 from public.business_catalog_items c where c.item_id in(select(value->>'item_id')::uuid from jsonb_array_elements(current_quote->'lines'))and c.item_type='product'and c.stock_quantity is null)then raise exception 'Tracked product stock required'using errcode='55000';end if;$old$;
  if position(old_fragment in d) = 0 then
    raise exception 'Mixed product stock guard changed; refusing unsafe rewrite';
  end if;
  d := replace(d, old_fragment, '');

  old_fragment := $old$perform pg_advisory_xact_lock(hashtextextended('booking-vehicle:'||b.car_id,0));$old$;
  new_fragment := $new$perform pg_advisory_xact_lock(hashtextextended('booking-vehicle:'||coalesce(b.car_id::text,p_draft::text),0));$new$;
  if position(old_fragment in d) = 0 then
    raise exception 'Walk-in resource lock changed; refusing unsafe rewrite';
  end if;
  d := replace(d, old_fragment, new_fragment);

  old_fragment := $old$perform 1 from public.customers where id=b.subject_id for share;
 perform 1 from public.vehicles where id=b.car_id for share;
 subject:=private.cashier_subject_snapshot(p_branch,b.subject_kind,b.subject_id,b.car_id);
 if subject<>b.subject_snapshot then raise exception 'Customer or car changed; confirm again'using errcode='40001';end if;
 if b.subject_kind='app_customer'then select phone into contact_phone from public.customers where id=b.subject_id;
 else select phone_e164 into contact_phone from private.offline_customer_contacts where profile_id=b.subject_id order by created_at desc,contact_id limit 1;end if;$old$;
  new_fragment := $new$if b.draft_id is null then
  subject:=jsonb_build_object('kind','walk_in_cash','branch_id',p_branch,'name','Cash customer','car',null);
  contact_phone:=null;
 else
  perform 1 from public.customers where id=b.subject_id for share;
  perform 1 from public.vehicles where id=b.car_id for share;
  subject:=private.cashier_subject_snapshot(p_branch,b.subject_kind,b.subject_id,b.car_id);
  if subject<>b.subject_snapshot then raise exception 'Customer or car changed; confirm again'using errcode='40001';end if;
  if b.subject_kind='app_customer'then select phone into contact_phone from public.customers where id=b.subject_id;
  else select phone_e164 into contact_phone from private.offline_customer_contacts where profile_id=b.subject_id order by created_at desc,contact_id limit 1;end if;
 end if;$new$;
  if position(old_fragment in d) = 0 then
    raise exception 'Mixed cashier subject guard changed; refusing unsafe rewrite';
  end if;
  d := replace(d, old_fragment, new_fragment);

  old_fragment := $old$insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status,assigned_staff_ids,assigned_workers,duration_minutes,resource_key,fleet_party_id,fleet_vehicle_id,fleet_contract_activation_id)$old$;
  new_fragment := $new$insert into public.bookings(id,customer_id,branch_id,vehicle_id,vehicle_class_code,catalog_item_id,service_name,booking_date,booking_time,status,assigned_staff_ids,assigned_workers,duration_minutes,resource_key,fleet_party_id,fleet_vehicle_id,fleet_contract_activation_id)$new$;
  if position(old_fragment in d) = 0 then
    raise exception 'Cashier walk-in booking columns changed; refusing unsafe rewrite';
  end if;
  d := replace(d, old_fragment, new_fragment);
  old_fragment := $old$values(booking,customer_ref,p_branch,vehicle_ref,service.item_id,service.name,(next_slot at time zone zone)::date,(next_slot at time zone zone)::time,'confirmed',staff,names,service.duration_minutes,service.resource_key,$old$;
  new_fragment := $new$values(booking,customer_ref,p_branch,vehicle_ref,coalesce(nullif(line->>'vehicle_class_code',''),nullif(d.payload->>'vehicle_class_code',''),(select x.value->>'vehicle_class_code' from jsonb_array_elements(d.payload->'items')x(value) where x.value->>'item_id'=line->>'item_id' limit 1)),service.item_id,service.name,(next_slot at time zone zone)::date,(next_slot at time zone zone)::time,'confirmed',staff,names,service.duration_minutes,service.resource_key,$new$;
  if position(old_fragment in d) = 0 then
    raise exception 'Cashier walk-in booking values changed; refusing unsafe rewrite';
  end if;
  d := replace(d, old_fragment, new_fragment);

  old_fragment := $old$insert into public.bookings(id,customer_id,branch_id,vehicle_id,vehicle_class_code,catalog_item_id,service_name,booking_date,booking_time,status,assigned_staff_ids,assigned_workers,duration_minutes,resource_key,fleet_party_id,fleet_vehicle_id,fleet_contract_activation_id)$old$;
  new_fragment := $new$perform set_config('app.sabiha_cashier_vehicle_class_code',coalesce(line->>'vehicle_class_code',d.payload->>'vehicle_class_code',''),true);
 insert into public.bookings(id,customer_id,branch_id,vehicle_id,vehicle_class_code,catalog_item_id,service_name,booking_date,booking_time,status,assigned_staff_ids,assigned_workers,duration_minutes,resource_key,fleet_party_id,fleet_vehicle_id,fleet_contract_activation_id)$new$;
  if position(old_fragment in d) = 0 then
    raise exception 'Walk-in class context changed; refusing unsafe rewrite';
  end if;
  d := replace(d, old_fragment, new_fragment);

  execute d;
end
$$;

-- Existing bookings remain vehicle-bound. Only the canonical cashier walk-in
-- transaction may create a service work row without a vehicle; its class and
-- exact owner-configured price are read again from the private price table.
create or replace function private.set_booking_vehicle_class_price()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare
  vehicle_row public.vehicles;
  v_class_code text;
  price numeric;
begin
  if new.vehicle_id is not null then
    select * into vehicle_row from public.vehicles where id=new.vehicle_id;
    if vehicle_row.id is null or vehicle_row.vehicle_class_code is null then
      raise exception 'Vehicle class is required before booking' using errcode='55000';
    end if;
    price:=private.service_vehicle_price(new.branch_id,new.catalog_item_id,new.vehicle_id);
    select c.class_code into new.vehicle_class_code
      from private.business_vehicle_classes c
     where c.class_code=vehicle_row.vehicle_class_code and c.is_active;
    if new.vehicle_class_code is null then
      raise exception 'Vehicle class is inactive' using errcode='55000';
    end if;
    new.vehicle_type:=new.vehicle_class_code;
    new.quoted_price:=price;
    return new;
  end if;

  v_class_code:=coalesce(
    nullif(new.vehicle_class_code,''),
    nullif(current_setting('app.sabiha_cashier_vehicle_class_code',true),'')
  );
  if v_class_code is null then
    raise exception 'Choose an active vehicle class for this direct service sale' using errcode='55000';
  end if;
  if not exists(
    select 1
      from private.cashier_service_worklines w
      join private.cashier_invoice_postings p on p.invoice_id=w.invoice_id
     where w.booking_id=new.id
       and p.branch_id=new.branch_id
       and p.creator_xid=txid_current()
       and w.creator_xid=txid_current()
  ) then
    raise exception 'Vehicle class is required before booking' using errcode='55000';
  end if;
  select p.price into price
    from private.business_service_vehicle_prices p
    join private.business_vehicle_classes c on c.class_code=p.class_code and c.is_active
    join public.business_catalog_items i on i.item_id=p.item_id and i.branch_id=p.branch_id
   where p.branch_id=new.branch_id
     and p.item_id=new.catalog_item_id
     and p.class_code=v_class_code
     and i.item_type='service'
     and i.is_active;
  if price is null then
    raise exception 'An active price for this service and vehicle class is required' using errcode='55000';
  end if;
  new.vehicle_class_code:=v_class_code;
  new.vehicle_type:=v_class_code;
  new.quoted_price:=price;
  return new;
end
$$;

notify pgrst, 'reload schema';
commit;
