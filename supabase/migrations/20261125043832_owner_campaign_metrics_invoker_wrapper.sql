begin;

-- Keep campaign metrics owner-checked in the private implementation and avoid
-- exposing a public SECURITY DEFINER wrapper to authenticated clients.
alter function public.owner_marketing_campaign_metrics(uuid)
  security invoker;
grant usage on schema private to authenticated;
grant execute on function private.owner_marketing_campaign_metrics(uuid)
  to authenticated;

commit;
