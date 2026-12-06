create or replace function public.cashier_pin_owner_apply(
  p_actor uuid,
  p_action text,
  p_worker uuid,
  p_pin text,
  p_permissions jsonb
) returns jsonb
language sql
volatile
security invoker
set search_path = pg_catalog, public
as $$
  select private.cashier_pin_owner_apply(p_actor, p_action, p_worker, p_pin, p_permissions)
$$;

revoke all on function public.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb) from public, anon, authenticated, service_role;
grant execute on function public.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb) to service_role;
notify pgrst, 'reload schema';
