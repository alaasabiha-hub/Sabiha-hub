begin;

-- The cashier-pin Edge Function invokes PostgREST through the service client.
-- Keep the PIN verification implementation private, but expose a narrow
-- invoker wrapper to the service role so PostgREST can resolve the RPC.
create or replace function public.cashier_pin_issue_discount_approval(
  p_actor uuid,
  p_cashier_session_token text,
  p_manager_worker uuid,
  p_manager_pin text,
  p_branch uuid,
  p_draft uuid,
  p_draft_version integer,
  p_items jsonb,
  p_vehicle_class_code text,
  p_discount_mode text,
  p_discount_value numeric,
  p_reason text,
  p_token_hash text
) returns jsonb
language sql
volatile
security invoker
set search_path = pg_catalog
as $$
  select private.cashier_pin_issue_discount_approval(
    p_actor,
    p_cashier_session_token,
    p_manager_worker,
    p_manager_pin,
    p_branch,
    p_draft,
    p_draft_version,
    p_items,
    p_vehicle_class_code,
    p_discount_mode,
    p_discount_value,
    p_reason,
    p_token_hash
  );
$$;

revoke all on function public.cashier_pin_issue_discount_approval(
  uuid,text,uuid,text,uuid,uuid,integer,jsonb,text,text,numeric,text,text
) from public, anon, authenticated;
grant execute on function public.cashier_pin_issue_discount_approval(
  uuid,text,uuid,text,uuid,uuid,integer,jsonb,text,text,numeric,text,text
) to service_role;

notify pgrst, 'reload schema';
commit;
