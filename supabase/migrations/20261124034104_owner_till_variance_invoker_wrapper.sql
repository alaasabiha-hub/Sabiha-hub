begin;

create or replace function private.owner_till_variance_review_analytics_live(
  p_branch uuid,p_from date,p_to date
) returns jsonb
language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_till_variance_review_analytics(p_branch,p_from,p_to)
$$;
revoke all on function private.owner_till_variance_review_analytics_live(uuid,date,date)
  from public,anon,service_role;
grant execute on function private.owner_till_variance_review_analytics_live(uuid,date,date)
  to authenticated;

create or replace function public.get_owner_till_variance_review_analytics(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_till_variance_review_analytics_live(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_till_variance_review_analytics(uuid,date,date)
  from public,anon,service_role;
grant execute on function public.get_owner_till_variance_review_analytics(uuid,date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
