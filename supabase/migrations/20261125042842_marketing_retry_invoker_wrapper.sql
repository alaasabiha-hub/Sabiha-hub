begin;

-- Keep the public RPC invoker-scoped. The private SECURITY DEFINER helper
-- performs the live owner check and is not part of the exposed REST schema.
alter function public.owner_retry_failed_marketing_campaign(uuid, timestamp without time zone)
  security invoker;
grant usage on schema private to authenticated;
grant execute on function private.owner_retry_failed_marketing_campaign(uuid, timestamp without time zone)
  to authenticated;

commit;
