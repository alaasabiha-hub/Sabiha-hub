begin;

-- Keep the private implementation inaccessible to API roles. The public
-- wrapper runs as its owner, while the implementation checks auth.uid().
create or replace function public.hr_completed_service_activity(
  p_from timestamptz,
  p_to timestamptz,
  p_staff uuid default null
) returns jsonb
language sql
security definer
set search_path = pg_catalog
as $function$
  select private.hr_completed_service_activity(p_from,p_to,p_staff)
$function$;
revoke all on function private.hr_completed_service_activity(timestamptz,timestamptz,uuid) from public, anon, authenticated, service_role;
revoke all on function public.hr_completed_service_activity(timestamptz,timestamptz,uuid) from public, anon;
grant execute on function public.hr_completed_service_activity(timestamptz,timestamptz,uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
