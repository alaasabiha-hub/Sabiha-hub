-- Keep the implementation private. The public API is a guarded owner-only
-- definer wrapper; clients cannot call the implementation directly.
revoke all on function private.owner_marketing_audience_preview(jsonb)
  from public, anon, authenticated, service_role;

create or replace function public.owner_marketing_audience_preview(p_segment jsonb)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog
as $$ select private.owner_marketing_audience_preview(p_segment) $$;

revoke all on function public.owner_marketing_audience_preview(jsonb)
  from public, anon, service_role;
grant execute on function public.owner_marketing_audience_preview(jsonb)
  to authenticated;
