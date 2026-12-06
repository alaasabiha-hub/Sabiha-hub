begin;

-- PostgREST exposes the public schema to RPC calls. Keep this wrapper
-- inaccessible to clients and callable only by the Edge Function's service role.
create or replace function public.cashier_pin_owner_set_recoverable(
  p_actor uuid,
  p_worker uuid,
  p_pin text,
  p_permissions jsonb
) returns jsonb
language sql
volatile
security definer
set search_path = pg_catalog
as $$
  select private.cashier_pin_owner_set_recoverable(
    p_actor, p_worker, p_pin, p_permissions
  );
$$;

revoke all on function public.cashier_pin_owner_set_recoverable(uuid,uuid,text,jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.cashier_pin_owner_set_recoverable(uuid,uuid,text,jsonb)
  to service_role;

commit;
