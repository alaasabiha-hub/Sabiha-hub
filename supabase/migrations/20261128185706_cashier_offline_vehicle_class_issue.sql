begin;

-- The offline cashier invoice path deliberately keeps walk-in customers and
-- their cars outside auth-backed customer/vehicle tables. For those visits,
-- derive the booking price/class only from the same transaction's immutable
-- invoice quote and typed workline; all ordinary bookings retain the strict
-- public.vehicles validation below.
create or replace function private.set_booking_vehicle_class_price()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  v public.vehicles;
  resolved_class_code text;
  quote_line jsonb;
  offline_car uuid;
  quoted_price numeric;
  current_price numeric;
begin
  if new.vehicle_id is null then
    select subject.car_ref_id, line.value
      into offline_car, quote_line
    from private.cashier_offline_work_subjects offline_work
    join private.cashier_service_worklines workline
      on workline.order_id = offline_work.order_id
     and workline.booking_id = offline_work.booking_id
     and workline.invoice_id = offline_work.invoice_id
    join private.cashier_offline_invoice_subjects subject
      on subject.invoice_id = offline_work.invoice_id
     and subject.branch_id = new.branch_id
    join private.cashier_invoice_postings posting
      on posting.invoice_id = workline.invoice_id
     and posting.branch_id = new.branch_id
    cross join lateral jsonb_array_elements(
      coalesce(posting.quote->'lines', '[]'::jsonb)
    ) as line(value)
    where offline_work.booking_id = new.id
      and workline.branch_id = new.branch_id
      and workline.item_id = new.catalog_item_id
      and workline.creator_xid = txid_current()
      and posting.creator_xid = txid_current()
      and line.value->>'item_type' = 'service'
      and line.value->>'line_id' = workline.line_id
      and line.value->>'item_id' = workline.item_id::text
    limit 1;

    if quote_line is null or offline_car is null then
      raise exception 'Vehicle class is required before booking'
        using errcode = '55000';
    end if;

    resolved_class_code := private.cashier_vehicle_class_code(offline_car);
    if resolved_class_code is null
       or quote_line->>'vehicle_class_code' is distinct from resolved_class_code
       or not exists (
         select 1 from private.business_vehicle_classes c
         where c.class_code = resolved_class_code and c.is_active
       ) then
      raise exception 'Active vehicle class is required before booking'
        using errcode = '55000';
    end if;

    quoted_price := nullif(quote_line->>'unit_price', '')::numeric;
    current_price := private.service_vehicle_price(
      new.branch_id, new.catalog_item_id, offline_car
    );
    if quoted_price is null or quoted_price < 0
       or current_price is null or current_price is distinct from quoted_price then
      raise exception 'Service price changed; review the cashier quote again'
        using errcode = '40001';
    end if;

    new.vehicle_class_code := resolved_class_code;
    new.vehicle_type := resolved_class_code;
    new.quoted_price := quoted_price;
    return new;
  end if;

  select * into v from public.vehicles where id = new.vehicle_id;
  if v.id is null or v.vehicle_class_code is null then
    raise exception 'Vehicle class is required before booking' using errcode = '55000';
  end if;
  current_price := private.service_vehicle_price(
    new.branch_id, new.catalog_item_id, new.vehicle_id
  );
  select class_code into new.vehicle_class_code
  from private.business_vehicle_classes
  where class_code = v.vehicle_class_code and is_active;
  if new.vehicle_class_code is null then
    raise exception 'Vehicle class is inactive' using errcode = '55000';
  end if;
  new.vehicle_type := new.vehicle_class_code;
  new.quoted_price := current_price;
  return new;
end
$$;

revoke all on function private.set_booking_vehicle_class_price()
  from public, anon, authenticated, service_role;

commit;
