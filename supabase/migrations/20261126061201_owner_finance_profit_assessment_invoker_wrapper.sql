begin;

-- Keep the exposed owner RPC invoker-scoped. The private live boundary checks
-- a current owner session before calling the private financial aggregator as
-- its owner; app roles still cannot execute the private aggregators directly.
create or replace function private.owner_finance_profit_assessment_live(
  p_branch uuid,p_from date,p_to date
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
begin
  perform private.require_offline_channel_owner();
  return private.owner_finance_branch_payroll_allocation(p_branch,p_from,p_to);
end $$;
revoke all on function private.owner_finance_profit_assessment_live(uuid,date,date)
  from public,anon,service_role;
grant execute on function private.owner_finance_profit_assessment_live(uuid,date,date)
  to authenticated;

create or replace function public.get_owner_finance_profit_assessment(
  p_branch uuid,p_from date,p_to date
) returns jsonb
language sql volatile security invoker set search_path=pg_catalog as $$
  select private.owner_finance_profit_assessment_live(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_finance_profit_assessment(uuid,date,date)
  from public,anon,service_role;
grant execute on function public.get_owner_finance_profit_assessment(uuid,date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
