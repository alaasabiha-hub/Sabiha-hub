begin;

-- Keep the legacy default-branch RPC, but remove its SECURITY DEFINER exposure.
-- The private live boundary authenticates the owner before reading the private
-- aggregate. The public API itself runs as the caller.
create function private.owner_employee_service_evidence_default_branch_live(
  p_from date,p_to date
) returns jsonb
language plpgsql volatile security definer
set search_path=pg_catalog set lock_timeout='20s' as $$
declare branch uuid;
begin
  perform private.require_offline_channel_owner();
  select b.branch_id into branch
    from public.business_branches b
   where b.is_default and b.is_active;
  if branch is null then
    raise exception 'Active default branch required' using errcode='55000';
  end if;
  return private.owner_employee_service_evidence_for_branch(branch,p_from,p_to);
end $$;
revoke all on function private.owner_employee_service_evidence_default_branch_live(date,date)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_employee_service_evidence_default_branch_live(date,date)
  to authenticated;

create or replace function public.get_owner_employee_service_evidence(
  p_from date,p_to date
) returns jsonb
language sql volatile security invoker set search_path=pg_catalog as $$
  select jsonb_set(
    private.owner_employee_service_evidence_default_branch_live(p_from,p_to),
    '{scope}','"active_default_branch"'::jsonb,true
  )
$$;
revoke all on function public.get_owner_employee_service_evidence(date,date)
  from public,anon,service_role;
grant execute on function public.get_owner_employee_service_evidence(date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
