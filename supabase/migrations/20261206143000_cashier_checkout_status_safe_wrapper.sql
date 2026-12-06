begin;

-- Keep the request-status RPC reachable through its public wrapper without
-- exposing the private function directly. The private implementation still
-- binds every lookup to auth.uid(), the authorized branch, and the original
-- issue/payment request IDs.
create or replace function public.get_cashier_checkout_request_status(
  p_branch uuid,p_issue_request uuid,p_payment_request uuid
) returns jsonb
language sql stable security definer set search_path=pg_catalog as $$
  select private.get_cashier_checkout_request_status($1,$2,$3)
$$;

revoke all on function public.get_cashier_checkout_request_status(uuid,uuid,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.get_cashier_checkout_request_status(uuid,uuid,uuid)
  to authenticated;

notify pgrst,'reload schema';
commit;
