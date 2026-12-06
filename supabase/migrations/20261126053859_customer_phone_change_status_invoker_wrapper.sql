begin;

-- Keep the exposed RPC invoker-scoped; the private helper enforces auth.uid()
-- and customer ownership. This avoids adding another public definer finding.
create or replace function public.get_my_customer_phone_change_status()
returns jsonb
language sql
stable
security invoker
set search_path = pg_catalog
as $$
  select private.get_my_customer_phone_change_status()
$$;

revoke all on function private.get_my_customer_phone_change_status(),
  public.get_my_customer_phone_change_status()
  from public, anon, authenticated, service_role;
grant execute on function private.get_my_customer_phone_change_status(),
  public.get_my_customer_phone_change_status()
  to authenticated;

notify pgrst, 'reload schema';
commit;
