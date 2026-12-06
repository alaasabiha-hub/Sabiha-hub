-- Safe RLS performance cleanup for QA: keep row access equivalent while
-- allowing stable auth expressions to be evaluated once per statement.
drop policy "Customers can insert own profile" on public.customers;
create policy "Customers can insert own profile"
  on public.customers for insert to authenticated
  with check (id = (select auth.uid()));

drop policy "Customers can update own profile" on public.customers;
create policy "Customers can update own profile"
  on public.customers for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

drop policy "Customers can view own profile" on public.customers;
create policy "Customers can view own profile"
  on public.customers for select to authenticated
  using (id = (select auth.uid()));

drop policy "Staff can read own profile" on public.staff_profiles;
create policy "Staff can read own profile"
  on public.staff_profiles for select to authenticated
  using (user_id = (select auth.uid()));

drop policy "Customers can add own vehicles" on public.vehicles;
create policy "Customers can add own vehicles"
  on public.vehicles for insert to authenticated
  with check (customer_id = (select auth.uid()));

drop policy "Customers can delete own vehicles" on public.vehicles;
create policy "Customers can delete own vehicles"
  on public.vehicles for delete to authenticated
  using (customer_id = (select auth.uid()));

drop policy "Customers can update own vehicles" on public.vehicles;
create policy "Customers can update own vehicles"
  on public.vehicles for update to authenticated
  using (customer_id = (select auth.uid()))
  with check (customer_id = (select auth.uid()));

drop policy "Customers can view own vehicles" on public.vehicles;
create policy "Customers can view own vehicles"
  on public.vehicles for select to authenticated
  using (customer_id = (select auth.uid()));

-- Merge equivalent permissive policies with OR while retaining each original
-- predicate. This removes duplicate policy evaluation without widening access.
drop policy "Assigned employees read their bookings" on public.bookings;
drop policy "Customers and owner can view bookings" on public.bookings;
drop policy "Managers read all bookings" on public.bookings;
create policy "Booking readers by role"
  on public.bookings for select to authenticated
  using (
    ((select private.active_staff_role()) = 'employee'
      and (select auth.uid()) = any(assigned_staff_ids))
    or customer_id = (select auth.uid())
    or exists (
      select 1 from public.staff_profiles sp
      where sp.user_id = (select auth.uid())
        and sp.is_active
        and sp.role = any (array['owner'::text, 'manager'::text])
    )
  );

drop policy "Assigned employees progress their bookings" on public.bookings;
drop policy "Managers update bookings" on public.bookings;
drop policy "Owner can update bookings" on public.bookings;
create policy "Booking updates by role"
  on public.bookings for update to authenticated
  using (
    (((select private.active_staff_role()) = 'employee')
      and (select auth.uid()) = any(assigned_staff_ids)
      and status = any (array['confirmed'::text, 'in_progress'::text]))
    or exists (
      select 1 from public.staff_profiles s
      where s.user_id = (select auth.uid())
        and s.is_active and s.role = 'manager'
        and coalesce((s.permissions ->> 'booking_management')::boolean, false)
        and (select private.can_access_branch(bookings.branch_id))
    )
    or exists (
      select 1 from public.staff_profiles sp
      where sp.user_id = (select auth.uid())
        and sp.role = 'owner' and sp.is_active
    )
  )
  with check (
    (((select private.active_staff_role()) = 'employee')
      and (select auth.uid()) = any(assigned_staff_ids)
      and status = any (array['in_progress'::text, 'completed'::text]))
    or exists (
      select 1 from public.staff_profiles s
      where s.user_id = (select auth.uid())
        and s.is_active and s.role = 'manager'
        and coalesce((s.permissions ->> 'booking_management')::boolean, false)
        and (select private.can_access_branch(bookings.branch_id))
    )
    or exists (
      select 1 from public.staff_profiles sp
      where sp.user_id = (select auth.uid())
        and sp.role = 'owner' and sp.is_active
    )
  );

-- For branch-readable tables, the existing public SELECT policy already
-- includes owners. Split owner write access from ALL to avoid duplicate SELECT.
drop policy "Owner manages branch configuration" on public.business_branch_exceptions;
create policy "Owner inserts branch configuration" on public.business_branch_exceptions
  for insert to authenticated with check ((select private.active_staff_role()) = 'owner');
create policy "Owner updates branch configuration" on public.business_branch_exceptions
  for update to authenticated using ((select private.active_staff_role()) = 'owner')
  with check ((select private.active_staff_role()) = 'owner');
create policy "Owner deletes branch configuration" on public.business_branch_exceptions
  for delete to authenticated using ((select private.active_staff_role()) = 'owner');

drop policy "Owner manages branch configuration" on public.business_branch_hours;
create policy "Owner inserts branch configuration" on public.business_branch_hours
  for insert to authenticated with check ((select private.active_staff_role()) = 'owner');
create policy "Owner updates branch configuration" on public.business_branch_hours
  for update to authenticated using ((select private.active_staff_role()) = 'owner')
  with check ((select private.active_staff_role()) = 'owner');
create policy "Owner deletes branch configuration" on public.business_branch_hours
  for delete to authenticated using ((select private.active_staff_role()) = 'owner');

drop policy "Owner manages branch configuration" on public.business_branch_resources;
create policy "Owner inserts branch configuration" on public.business_branch_resources
  for insert to authenticated with check ((select private.active_staff_role()) = 'owner');
create policy "Owner updates branch configuration" on public.business_branch_resources
  for update to authenticated using ((select private.active_staff_role()) = 'owner')
  with check ((select private.active_staff_role()) = 'owner');
create policy "Owner deletes branch configuration" on public.business_branch_resources
  for delete to authenticated using ((select private.active_staff_role()) = 'owner');

drop policy "Owner manages branch configuration" on public.business_branches;
create policy "Owner inserts branch configuration" on public.business_branches
  for insert to authenticated with check ((select private.active_staff_role()) = 'owner');
create policy "Owner updates branch configuration" on public.business_branches
  for update to authenticated using ((select private.active_staff_role()) = 'owner')
  with check ((select private.active_staff_role()) = 'owner');
create policy "Owner deletes branch configuration" on public.business_branches
  for delete to authenticated using ((select private.active_staff_role()) = 'owner');

-- This table needs owner-wide SELECT, unlike the publicly-readable branch
-- settings tables. Preserve it by merging owner and self-read into one policy.
drop policy "Owner manages branch configuration" on public.staff_branch_access;
drop policy "Read own branch membership" on public.staff_branch_access;
create policy "Owner or staff reads branch membership" on public.staff_branch_access
  for select to authenticated
  using ((select private.active_staff_role()) = 'owner' or user_id = (select auth.uid()));
create policy "Owner inserts branch configuration" on public.staff_branch_access
  for insert to authenticated with check ((select private.active_staff_role()) = 'owner');
create policy "Owner updates branch configuration" on public.staff_branch_access
  for update to authenticated using ((select private.active_staff_role()) = 'owner')
  with check ((select private.active_staff_role()) = 'owner');
create policy "Owner deletes branch configuration" on public.staff_branch_access
  for delete to authenticated using ((select private.active_staff_role()) = 'owner');

-- Managers already have unrestricted SELECT in the catalog read policy.
drop policy "Managers manage catalog" on public.business_catalog_items;
create policy "Managers insert catalog" on public.business_catalog_items
  for insert to authenticated with check (exists (
    select 1 from public.staff_profiles sp
    where sp.user_id = (select auth.uid()) and sp.is_active
      and sp.role = any (array['owner'::text, 'manager'::text])
  ));
create policy "Managers update catalog" on public.business_catalog_items
  for update to authenticated using (exists (
    select 1 from public.staff_profiles sp
    where sp.user_id = (select auth.uid()) and sp.is_active
      and sp.role = any (array['owner'::text, 'manager'::text])
  )) with check (exists (
    select 1 from public.staff_profiles sp
    where sp.user_id = (select auth.uid()) and sp.is_active
      and sp.role = any (array['owner'::text, 'manager'::text])
  ));
create policy "Managers delete catalog" on public.business_catalog_items
  for delete to authenticated using (exists (
    select 1 from public.staff_profiles sp
    where sp.user_id = (select auth.uid()) and sp.is_active
      and sp.role = any (array['owner'::text, 'manager'::text])
  ));

-- Owners already receive all offer rows through the published-offers policy.
drop policy "Owners manage offers" on public.business_offers;
create policy "Owners insert offers" on public.business_offers
  for insert to authenticated with check (exists (
    select 1 from public.staff_profiles sp
    where sp.user_id = (select auth.uid()) and sp.is_active and sp.role = 'owner'
  ));
create policy "Owners update offers" on public.business_offers
  for update to authenticated using (exists (
    select 1 from public.staff_profiles sp
    where sp.user_id = (select auth.uid()) and sp.is_active and sp.role = 'owner'
  )) with check (exists (
    select 1 from public.staff_profiles sp
    where sp.user_id = (select auth.uid()) and sp.is_active and sp.role = 'owner'
  ));
create policy "Owners delete offers" on public.business_offers
  for delete to authenticated using (exists (
    select 1 from public.staff_profiles sp
    where sp.user_id = (select auth.uid()) and sp.is_active and sp.role = 'owner'
  ));

drop policy "Customers read their own points" on public.business_loyalty_transactions;
drop policy "Managers read all points" on public.business_loyalty_transactions;
create policy "Customers or managers read points" on public.business_loyalty_transactions
  for select to authenticated
  using (
    customer_id = (select auth.uid())
    or exists (
      select 1 from public.staff_profiles sp
      where sp.user_id = (select auth.uid()) and sp.is_active
        and sp.role = any (array['owner'::text, 'manager'::text])
    )
  );

drop policy "Assigned employees read their work orders" on public.business_orders;
drop policy "Customers read their own business orders" on public.business_orders;
create policy "Customers or assigned staff read orders" on public.business_orders
  for select to authenticated
  using (
    customer_id = (select auth.uid())
    or (select private.active_staff_role()) = any (array['owner'::text, 'manager'::text])
    or ((select private.active_staff_role()) = 'employee'
      and (select auth.uid()) = any(assigned_staff_ids))
  );

drop policy "Owner manages branch printers" on public.business_printers;
drop policy "Authorized printer reads" on public.business_printers;
create policy "Owner or authorized cashier reads printers" on public.business_printers
  for select to authenticated
  using (
    (select private.active_staff_role()) = 'owner'
    or (select private.can_cashier_branch(business_printers.branch_id))
  );
create policy "Owner inserts branch printers" on public.business_printers
  for insert to authenticated with check ((select private.active_staff_role()) = 'owner');
create policy "Owner updates branch printers" on public.business_printers
  for update to authenticated using ((select private.active_staff_role()) = 'owner')
  with check ((select private.active_staff_role()) = 'owner');
create policy "Owner deletes branch printers" on public.business_printers
  for delete to authenticated using ((select private.active_staff_role()) = 'owner');

drop policy "Customers can view own profile" on public.customers;
drop policy "Managers read customer booking profiles" on public.customers;
create policy "Customer or manager reads customer profile" on public.customers
  for select to authenticated
  using (
    id = (select auth.uid())
    or exists (
      select 1
      from public.bookings b
      join public.staff_profiles sp on sp.user_id = (select auth.uid())
      where b.customer_id = customers.id
        and sp.is_active
        and sp.role = any (array['owner'::text, 'manager'::text])
    )
  );

drop policy "Owner reads staff directory" on public.staff_profiles;
drop policy "Staff can read own profile" on public.staff_profiles;
create policy "Owner or staff reads profile" on public.staff_profiles
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or (select private.active_staff_role()) = 'owner'
  );
