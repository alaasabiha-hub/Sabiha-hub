begin;

-- Auth provisioning creates a customer row for identities before their staff
-- lifecycle/role is known. A customers row alone therefore cannot authorize
-- customer self-service, even when the staff profile is inactive.
create or replace function private.is_current_customer_actor()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog
as $$
  select auth.uid() is not null
    and exists (select 1 from public.customers c where c.id = auth.uid())
    and not exists (select 1 from public.staff_profiles s where s.user_id = auth.uid())
$$;
revoke all on function private.is_current_customer_actor() from public, anon;
grant execute on function private.is_current_customer_actor() to authenticated;

create or replace function private.require_current_customer_actor()
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog
as $$
begin
  if not private.is_current_customer_actor() then
    raise exception 'Customer account required' using errcode = '42501';
  end if;
end;
$$;
revoke all on function private.require_current_customer_actor() from public, anon;
grant execute on function private.require_current_customer_actor() to authenticated;

-- Restrictive guards compose with existing branch/staff policies: customer
-- self-access is rejected for every staff identity, while independently
-- authorized employee/manager policy branches remain intact.
create policy customer_actor_self_guard on public.customers
  as restrictive for all to authenticated
  using (id <> (select auth.uid()) or (select private.is_current_customer_actor()))
  with check (id <> (select auth.uid()) or (select private.is_current_customer_actor()));

create policy customer_actor_vehicle_self_guard on public.vehicles
  as restrictive for all to authenticated
  using (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()))
  with check (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()));

create policy customer_actor_booking_self_guard on public.bookings
  as restrictive for all to authenticated
  using (customer_id is distinct from (select auth.uid())
    or (select private.is_current_customer_actor())
    or (select private.active_staff_role()) is not null)
  with check (customer_id is distinct from (select auth.uid())
    or (select private.is_current_customer_actor())
    or (select private.active_staff_role()) is not null);

create policy customer_actor_order_self_guard on public.business_orders
  as restrictive for all to authenticated
  using (customer_id is distinct from (select auth.uid())
    or (select private.is_current_customer_actor())
    or (select private.active_staff_role()) is not null)
  with check (customer_id is distinct from (select auth.uid())
    or (select private.is_current_customer_actor())
    or (select private.active_staff_role()) is not null);

create policy customer_actor_fulfillment_self_guard on public.business_order_fulfillments
  as restrictive for all to authenticated
  using (customer_id is distinct from (select auth.uid())
    or (select private.is_current_customer_actor())
    or (select private.active_staff_role()) is not null)
  with check (customer_id is distinct from (select auth.uid())
    or (select private.is_current_customer_actor())
    or (select private.active_staff_role()) is not null);

create policy customer_actor_delivery_address_self_guard on public.customer_delivery_addresses
  as restrictive for all to authenticated
  using (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()))
  with check (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()));

create policy customer_actor_complaint_self_guard on public.customer_complaints
  as restrictive for all to authenticated
  using (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()))
  with check (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()));

create policy customer_actor_review_self_guard on public.employee_service_reviews
  as restrictive for all to authenticated
  using (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()))
  with check (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()));

create policy customer_actor_completed_review_self_guard on public.completed_service_reviews
  as restrictive for all to authenticated
  using (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()))
  with check (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()));

create policy customer_actor_warranty_self_guard on public.customer_warranty_requests
  as restrictive for all to authenticated
  using (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()))
  with check (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()));

create policy customer_actor_order_notice_self_guard on public.customer_order_notifications
  as restrictive for select to authenticated
  using (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()));

create policy customer_actor_inspection_self_guard on public.vehicle_inspections
  as restrictive for select to authenticated
  using (
    customer_id is distinct from (select auth.uid())
    or (select private.is_current_customer_actor())
    or (select private.can_inspect_booking(booking_id))
  );

create policy customer_actor_loyalty_self_guard on public.business_loyalty_transactions
  as restrictive for select to authenticated
  using (customer_id <> (select auth.uid()) or (select private.is_current_customer_actor()));

-- Invoice-document access is shared by direct invoice RLS, QR resolution and
-- print/receipt readers. Customer ownership is one valid branch, alongside
-- the existing cashier authorization; merely being a staff-linked customer
-- must not turn the customer ownership branch into a second staff route.
create or replace function private.can_read_invoice(p_invoice text)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
 select auth.uid() is not null and exists (
   select 1 from public.business_invoices i
   left join public.business_orders o on o.order_id=i.order_id
   where i.invoice_id=p_invoice and (
     (private.is_current_customer_actor() and o.customer_id=auth.uid())
     or private.can_cashier_branch(i.branch_id)
   )
 );
$$;
revoke all on function private.can_read_invoice(text) from public,anon;
grant execute on function private.can_read_invoice(text) to authenticated;

-- Approved customer inspection photos and files use a common Storage policy.
-- Keep assigned staff access while requiring a pure customer actor for the
-- customer-gallery branch.
create or replace function private.can_read_inspection_object(p_path text)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
 select auth.uid() is not null and exists (
   select 1 from public.vehicle_inspections i
   join public.vehicle_inspection_media m on m.inspection_id=i.inspection_id
   where m.storage_path=p_path and (
     private.can_inspect_booking(i.booking_id)
     or (i.status='approved' and i.customer_id=auth.uid() and private.is_current_customer_actor())
   )
 ) or auth.uid() is not null and exists (
   select 1 from public.vehicle_inspections i
   where i.inspection_id::text=split_part(p_path,'/',1)
     and private.can_inspect_booking(i.booking_id)
 );
$$;
revoke all on function private.can_read_inspection_object(text) from public,anon;
grant execute on function private.can_read_inspection_object(text) to authenticated;

-- These legacy customer-facing definer RPCs validated only the Auth row (or
-- the provisioning-created customer row). Add a catalog-checked guard at the
-- start of each existing implementation without rewriting its business logic.
do $$
declare
  target regprocedure;
  definition text;
  rewritten text;
  targets regprocedure[] := array[
    'public.place_customer_product_order(jsonb,uuid,text)'::regprocedure,
    'public.place_customer_product_order(jsonb,uuid,text,text)'::regprocedure,
    'private.place_product_order_with_payment(jsonb,uuid,text,text,text)'::regprocedure,
    'private.prepare_checkout_retry(uuid,jsonb)'::regprocedure,
    'private.prepare_service_booking_attempt(uuid,text,jsonb)'::regprocedure,
    'private.get_service_booking_attempt(uuid)'::regprocedure
  ];
begin
  foreach target in array targets loop
    definition:=pg_get_functiondef(target);
    if position('private.require_current_customer_actor()' in definition)>0 then
      continue;
    end if;
    if target::text like 'private.prepare_checkout_retry%' then
      rewritten:=regexp_replace(definition,
        'if[[:space:]]+auth\.uid\(\)[[:space:]]+is[[:space:]]+null[[:space:]]+or[[:space:]]+not[[:space:]]+exists[[:space:]]*\(select 1 from public\.customers where id=auth\.uid\(\)\)[[:space:]]+then',
        'if not private.is_current_customer_actor() then','i');
    elsif target::text like 'private.prepare_service_booking_attempt%' then
      rewritten:=regexp_replace(definition,
        'if[[:space:]]+auth\.uid\(\)[[:space:]]+is[[:space:]]+null[[:space:]]+or[[:space:]]+not[[:space:]]+exists[[:space:]]*\(select 1 from public\.customers where id=auth\.uid\(\)\)[[:space:]]+then',
        'if not private.is_current_customer_actor() then','i');
    elsif target::text like 'private.get_service_booking_attempt%' then
      rewritten:=regexp_replace(definition,
        'if[[:space:]]+auth\.uid\(\)[[:space:]]+is[[:space:]]+null[[:space:]]+then',
        'if not private.is_current_customer_actor() then','i');
    else
      if position('v_customer_id' in definition)>0 then
        rewritten:=regexp_replace(definition,
          'if[[:space:]]+v_customer_id[[:space:]]+is[[:space:]]+null[[:space:]]+then',
          'perform private.require_current_customer_actor(); if v_customer_id is null then','i');
      else
        rewritten:=regexp_replace(definition,
          'if[[:space:]]+auth\.uid\(\)[[:space:]]*is[[:space:]]*null',
          'perform private.require_current_customer_actor(); if auth.uid() is null','i');
      end if;
    end if;
    if rewritten=definition then
      raise exception 'Expected customer authorization guard was not found in %',target;
    end if;
    execute rewritten;
  end loop;
  foreach target in array array[
    'private.get_checkout_retry(uuid)'::regprocedure,
    'private.place_product_fulfillment(jsonb,uuid,text,uuid,text,text,text,text,numeric)'::regprocedure,
    'private.request_customer_phone_change(uuid,text)'::regprocedure,
    'private.get_my_customer_phone_change_status()'::regprocedure,
    'private.acknowledge_checkout_retry(uuid)'::regprocedure,
    'private.acknowledge_service_booking_attempt(uuid)'::regprocedure,
    'private.place_customer_reward_booking(uuid,uuid,text,boolean,boolean)'::regprocedure,
    'private.get_customer_booking_history()'::regprocedure,
    'public.get_customer_booking_points_options(text)'::regprocedure,
    'private.customer_booking_points_quote(text,uuid,bigint)'::regprocedure,
    'private.reserve_customer_booking_points(uuid,text,uuid,bigint)'::regprocedure,
    'private.accept_customer_booking_points(uuid,uuid,text,text,text)'::regprocedure,
    'private.apply_customer_booking_points(uuid,uuid,uuid)'::regprocedure
  ] loop
    definition:=pg_get_functiondef(target);
    if position('private.require_current_customer_actor()' in definition)>0 then
      continue;
    end if;
    rewritten:=regexp_replace(definition,
      '[[:<:]]begin[[:>:]][[:space:]]+',
      'begin perform private.require_current_customer_actor(); ',
      'i');
    if rewritten=definition then
      raise exception 'Could not add customer actor guard to %',target;
    end if;
    execute rewritten;
  end loop;

  -- The service-return reader has both a customer branch and a separately
  -- authorized owner/manager branch. Tighten only the customer branch, leaving
  -- its existing branch and permission checks unchanged.
  target:='private.customer_booking_service_returns_reader(text)'::regprocedure;
  definition:=pg_get_functiondef(target);
  if position('private.is_current_customer_actor() and o.customer_id=actor' in definition)=0 then
    rewritten:=replace(definition,'select coalesce(o.customer_id=actor,false)',
      'select coalesce(private.is_current_customer_actor() and o.customer_id=actor,false)');
    if rewritten=definition then raise exception 'Customer branch not found in service return reader'; end if;
    execute rewritten;
  end if;
end;
$$;

-- Put the account-role check before any idempotent replay or customer-row
-- lookup. These entry points are commonly retried after lost HTTP responses.
create or replace function public.place_customer_service_booking(
  p_request uuid, p_service uuid, p_branch uuid, p_vehicle uuid,
  p_date date, p_time time, p_expected_price numeric, p_notes text default null
) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
begin
  perform private.require_current_customer_actor();
  return private.place_customer_service_booking(
    p_request,p_service,p_branch,p_vehicle,p_date,p_time,p_expected_price,p_notes
  );
end;
$$;
revoke all on function public.place_customer_service_booking(uuid,uuid,uuid,uuid,date,time,numeric,text) from public, anon;
grant execute on function public.place_customer_service_booking(uuid,uuid,uuid,uuid,date,time,numeric,text) to authenticated;

create or replace function public.change_customer_booking(
  p_request uuid,p_booking uuid,p_action text,p_date date default null,p_time time default null
) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
begin
  perform private.require_current_customer_actor();
  return private.change_customer_booking(p_request,p_booking,p_action,p_date,p_time);
end;
$$;
revoke all on function public.change_customer_booking(uuid,uuid,text,date,time) from public, anon;
grant execute on function public.change_customer_booking(uuid,uuid,text,date,time) to authenticated;

create or replace function public.save_customer_profile(
  p_full_name text,p_phone text,p_date_of_birth date default null
) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
begin
  perform private.require_current_customer_actor();
  return private.save_customer_profile(p_full_name,p_phone,p_date_of_birth);
end;
$$;
revoke all on function public.save_customer_profile(text,text,date) from public, anon;
grant execute on function public.save_customer_profile(text,text,date) to authenticated;

create or replace function public.create_customer_complaint(
  p_request uuid,p_booking uuid,p_order uuid,p_details text
) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
begin
  perform private.require_current_customer_actor();
  return private.create_customer_complaint(p_request,p_booking,p_order,p_details);
end;
$$;
revoke all on function public.create_customer_complaint(uuid,uuid,uuid,text) from public, anon;
grant execute on function public.create_customer_complaint(uuid,uuid,uuid,text) to authenticated;

create or replace function public.create_customer_warranty_request(
  p_request uuid,p_booking uuid,p_details text
) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
begin
  perform private.require_current_customer_actor();
  return private.create_customer_warranty_request(p_request,p_booking,p_details);
end;
$$;
revoke all on function public.create_customer_warranty_request(uuid,uuid,text) from public, anon;
grant execute on function public.create_customer_warranty_request(uuid,uuid,text) to authenticated;

-- The public definer wrappers above are the only exposed invocation path for
-- these operations. Do not leave a second caller-controlled route around the
-- account-role guard in the private schema.
revoke execute on function
  private.place_customer_service_booking(uuid,uuid,uuid,uuid,date,time,numeric,text),
  private.change_customer_booking(uuid,uuid,text,date,time),
  private.save_customer_profile(text,text,date),
  private.create_customer_complaint(uuid,uuid,uuid,text),
  private.create_customer_warranty_request(uuid,uuid,text)
from authenticated;

notify pgrst,'reload schema';
commit;
