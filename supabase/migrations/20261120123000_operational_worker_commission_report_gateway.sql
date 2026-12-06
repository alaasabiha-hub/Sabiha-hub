create or replace function public.operational_commission_report(
  p_from timestamptz,p_to timestamptz,p_branch uuid default null,p_worker uuid default null
)
returns jsonb language sql security definer set search_path=pg_catalog as $$
  select private.operational_commission_report(p_from,p_to,p_branch,p_worker)
$$;
revoke all on function public.operational_commission_report(timestamptz,timestamptz,uuid,uuid) from public,anon;
grant execute on function public.operational_commission_report(timestamptz,timestamptz,uuid,uuid) to authenticated;
