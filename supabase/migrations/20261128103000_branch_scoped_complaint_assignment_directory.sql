begin;

-- Managers can manage customer care cases in branches assigned to them, but
-- the staff_profiles table is intentionally owner-only. Return only the
-- minimum assignment fields for a branch that already has a visible case.
create or replace function private.customer_care_assignment_staff(p_branch uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path=pg_catalog
as $$
declare
  v_role text;
  v_result jsonb;
begin
  v_role := private.active_staff_role();
  if auth.uid() is null or v_role is null or v_role not in ('owner','manager') then
    raise exception 'Owner or branch manager required' using errcode='42501';
  end if;
  if v_role <> 'owner' and not private.can_access_branch(p_branch) then
    raise exception 'Branch access denied' using errcode='42501';
  end if;
  if not exists (
      select 1 from public.customer_complaints c
       where c.branch_id=p_branch
         and private.can_manage_complaint(c.branch_id,c.assigned_to)
    ) and not exists (
      select 1 from public.customer_warranty_requests w
       where w.branch_id=p_branch
         and (v_role='owner' or private.can_access_branch(w.branch_id))
    ) then
    raise exception 'No customer care case is available in this branch' using errcode='42501';
  end if;

  select coalesce(jsonb_agg(
      jsonb_build_object('user_id',s.user_id,'full_name',s.full_name)
      order by s.full_name,s.user_id
    ),'[]'::jsonb)
    into v_result
    from public.staff_profiles s
    join public.staff_branch_access a on a.user_id=s.user_id
   where a.branch_id=p_branch
     and s.is_active
     and s.role in ('employee','manager');

  return v_result;
end;
$$;
revoke all on function private.customer_care_assignment_staff(uuid)
  from public,anon,authenticated,service_role;
grant execute on function private.customer_care_assignment_staff(uuid)
  to authenticated;

create or replace function public.customer_care_assignment_staff(p_branch uuid)
returns jsonb
language sql
security invoker
set search_path=pg_catalog
as $$
  select private.customer_care_assignment_staff(p_branch);
$$;
revoke all on function public.customer_care_assignment_staff(uuid)
  from public,anon;
grant execute on function public.customer_care_assignment_staff(uuid)
  to authenticated;

notify pgrst,'reload schema';
commit;
