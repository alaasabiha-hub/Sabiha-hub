begin;

-- Branch fences must be restrictive: a permissive ALL policy is OR-combined
-- with the table's other policies and therefore cannot act as a boundary.
drop policy if exists "Staff branch scope bookings" on public.bookings;
create policy "Staff branch scope bookings"
on public.bookings as restrictive for all to authenticated
using (
  not exists (
    select 1 from public.staff_profiles s
    where s.user_id=(select auth.uid()) and s.is_active
      and s.role in ('owner','manager','employee')
  ) or (select private.can_access_branch(bookings.branch_id))
)
with check (
  not exists (
    select 1 from public.staff_profiles s
    where s.user_id=(select auth.uid()) and s.is_active
      and s.role in ('owner','manager','employee')
  ) or (select private.can_access_branch(bookings.branch_id))
);

drop policy if exists "Staff branch scope business orders" on public.business_orders;
create policy "Staff branch scope business orders"
on public.business_orders as restrictive for all to authenticated
using (
  not exists (
    select 1 from public.staff_profiles s
    where s.user_id=(select auth.uid()) and s.is_active
      and s.role in ('owner','manager','employee')
  ) or (select private.can_access_branch(business_orders.branch_id))
)
with check (
  not exists (
    select 1 from public.staff_profiles s
    where s.user_id=(select auth.uid()) and s.is_active
      and s.role in ('owner','manager','employee')
  ) or (select private.can_access_branch(business_orders.branch_id))
);

drop policy if exists "Managers update bookings" on public.bookings;
create policy "Managers update bookings"
on public.bookings for update to authenticated
using (
  exists (
    select 1 from public.staff_profiles s
    where s.user_id=(select auth.uid()) and s.is_active
      and s.role='manager'
      and coalesce((s.permissions->>'booking_management')::boolean,false)
      and (select private.can_access_branch(bookings.branch_id))
  )
)
with check (
  exists (
    select 1 from public.staff_profiles s
    where s.user_id=(select auth.uid()) and s.is_active
      and s.role='manager'
      and coalesce((s.permissions->>'booking_management')::boolean,false)
      and (select private.can_access_branch(bookings.branch_id))
  )
);

drop policy if exists "Authorized staff update work progress" on public.business_orders;
create policy "Authorized staff update work progress"
on public.business_orders for update to authenticated
using (
  (
    (select private.active_staff_role())='owner'
    or (
      (select private.active_staff_role())='manager'
      and exists (
        select 1 from public.staff_profiles s
        where s.user_id=(select auth.uid()) and s.is_active
          and coalesce((s.permissions->>'booking_management')::boolean,false)
      )
    )
    or (
      (select private.active_staff_role())='employee'
      and (select auth.uid())=any(assigned_staff_ids)
      and status=any(array['received','in_progress','quality_check'])
    )
  )
)
with check (
  (
    (select private.active_staff_role())='owner'
    or (
      (select private.active_staff_role())='manager'
      and exists (
        select 1 from public.staff_profiles s
        where s.user_id=(select auth.uid()) and s.is_active
          and coalesce((s.permissions->>'booking_management')::boolean,false)
      )
    )
    or (
      (select private.active_staff_role())='employee'
      and (select auth.uid())=any(assigned_staff_ids)
      and status=any(array['in_progress','quality_check','completed'])
    )
  )
);

-- Cancellation is separately granted. Billed service cancellation still also
-- requires its existing audited cancellation witness/refund workflow.
create or replace function private.require_manager_cancel_permission()
returns trigger
language plpgsql
security definer
set search_path=pg_catalog
as $$
declare v_role text; v_permissions jsonb;
begin
  if new.status is not distinct from old.status or new.status<>'cancelled' then
    return new;
  end if;
  select s.role,s.permissions into v_role,v_permissions
    from public.staff_profiles s
   where s.user_id=auth.uid() and s.is_active;
  if v_role='manager' and (
    not coalesce((v_permissions->>'booking_management')::boolean,false)
    or not coalesce((v_permissions->>'cancel')::boolean,false)
  ) then
    raise exception 'Explicit booking management and cancellation permissions required'
      using errcode='42501';
  end if;
  return new;
end;
$$;
revoke all on function private.require_manager_cancel_permission() from public,anon,authenticated,service_role;
drop trigger if exists manager_cancel_permission_bookings on public.bookings;
create trigger manager_cancel_permission_bookings
before update of status on public.bookings
for each row execute function private.require_manager_cancel_permission();
drop trigger if exists manager_cancel_permission_orders on public.business_orders;
create trigger manager_cancel_permission_orders
before update of status on public.business_orders
for each row execute function private.require_manager_cancel_permission();

-- Return the explicit cancellation capability to the scoped UI so it can omit
-- the action; the trigger remains authoritative if a client is modified.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.get_staff_operations()'::regprocedure);
  old_fragment:=$old$'booking_management',v_manage,'cashier',coalesce((v_permissions->>'cashier')::boolean,false),$old$;
  new_fragment:=$new$'booking_management',v_manage,'cancel',(v_role='owner' or coalesce((v_permissions->>'cancel')::boolean,false)),'cashier',coalesce((v_permissions->>'cashier')::boolean,false),$new$;
  if position(old_fragment in d)=0 then
    raise exception 'Staff operations permission payload changed; review cancel capability insertion';
  end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
