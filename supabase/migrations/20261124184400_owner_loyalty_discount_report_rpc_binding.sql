begin;

-- Rebind the public SECURITY INVOKER endpoint after the private report reader
-- wrapper was introduced. Keep the original argument names and defaults.
create or replace function public.get_admin_console(
  p_from_local timestamp without time zone,
  p_to_local timestamp without time zone,
  p_branch uuid default null,
  p_employee uuid default null,
  p_service text default null,
  p_method text default null,
  p_search text default ''
) returns jsonb
language sql stable security invoker set search_path=pg_catalog as $$
  select private.admin_console_data(
    p_from_local, p_to_local, p_branch, p_employee, p_service, p_method, p_search
  )
$$;

revoke all on function public.get_admin_console(
  timestamp without time zone, timestamp without time zone,
  uuid, uuid, text, text, text
) from public, anon;
grant execute on function public.get_admin_console(
  timestamp without time zone, timestamp without time zone,
  uuid, uuid, text, text, text
) to authenticated;

notify pgrst, 'reload schema';
commit;
