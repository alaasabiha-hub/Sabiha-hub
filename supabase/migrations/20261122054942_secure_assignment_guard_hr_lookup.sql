-- Keep payroll private while allowing the assignment trigger to validate
-- employee eligibility. The old invoker trigger queried hr_employment
-- directly, so any employee status update failed with permission denied.
-- The definer is limited to validation, preserves caller identity checks, and
-- returns no employment or compensation data.
create or replace function public.guard_staff_assignment()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  if tg_op = 'UPDATE'
     and (new.assigned_staff_ids is distinct from old.assigned_staff_ids
          or new.assigned_workers is distinct from old.assigned_workers)
     and coalesce(private.active_staff_role(), '') not in ('owner', 'manager')
     and coalesce(auth.role(), '') not in ('service_role', 'postgres') then
    raise exception 'Only management can assign staff';
  end if;

  if exists (
    select 1
    from unnest(new.assigned_staff_ids) id
    where not private.operational_worker_is_eligible(id, new.branch_id)
  ) then
    raise exception 'Assignments require active staff in this branch';
  end if;

  -- Preserve the legacy name snapshot compatibility path. Ambiguous names
  -- never grant access and only uniquely matched active profiles are linked.
  if cardinality(new.assigned_staff_ids) = 0
     and jsonb_array_length(new.assigned_workers) > 0
     and (tg_op = 'INSERT' or new.assigned_workers is distinct from old.assigned_workers) then
    select coalesce(array_agg(sp.user_id order by sp.user_id), '{}'::uuid[])
      into new.assigned_staff_ids
    from public.staff_profiles sp
    where sp.is_active
      and new.assigned_workers @> jsonb_build_array(sp.full_name)
      and (select count(*) from public.staff_profiles other
           where other.is_active and other.full_name = sp.full_name) = 1;
  end if;

  return new;
end;
$$;
revoke all on function public.guard_staff_assignment() from public, anon, authenticated;
