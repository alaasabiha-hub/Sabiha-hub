begin;

-- Fulfillment managers can assign couriers only inside an existing order's
-- branch. The exposed staff directory remains owner-only.
create or replace function private.fulfillment_assignment_staff(p_branch uuid)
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
  if p_branch is null or not exists (
      select 1 from public.business_branches b where b.branch_id=p_branch
  ) then
    raise exception 'Branch not found' using errcode='22023';
  end if;
  if v_role <> 'owner' and not coalesce(private.can_access_branch(p_branch),false) then
    raise exception 'Branch access denied' using errcode='42501';
  end if;
  if not exists (
      select 1 from public.business_order_fulfillments f
       where f.branch_id=p_branch
         and (v_role='owner' or private.can_access_branch(f.branch_id))
  ) then
    raise exception 'No fulfillment order is available in this branch' using errcode='42501';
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
revoke all on function private.fulfillment_assignment_staff(uuid)
  from public,anon,authenticated,service_role;
grant execute on function private.fulfillment_assignment_staff(uuid)
  to authenticated;

create or replace function public.fulfillment_assignment_staff(p_branch uuid)
returns jsonb
language sql
security invoker
set search_path=pg_catalog
as $$
  select private.fulfillment_assignment_staff(p_branch);
$$;
revoke all on function public.fulfillment_assignment_staff(uuid)
  from public,anon;
grant execute on function public.fulfillment_assignment_staff(uuid)
  to authenticated;

notify pgrst,'reload schema';
commit;
