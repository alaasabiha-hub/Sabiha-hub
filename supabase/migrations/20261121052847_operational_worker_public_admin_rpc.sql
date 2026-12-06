begin;

-- PostgREST/Supabase admin client resolves RPCs in the exposed public schema.
-- Keep the implementation private and expose only this service-role gateway.
-- The private function still enforces the active-owner actor and appends audit.
create or replace function public.operational_staff_admin_apply(
  p_actor uuid,
  p_action text,
  p_data jsonb
)
returns jsonb
language sql
volatile
security invoker
set search_path = pg_catalog
as $$
  select private.operational_staff_admin_apply(p_actor, p_action, p_data)
$$;

revoke all on function public.operational_staff_admin_apply(uuid, text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.operational_staff_admin_apply(uuid, text, jsonb)
  to service_role;

notify pgrst, 'reload schema';
commit;
