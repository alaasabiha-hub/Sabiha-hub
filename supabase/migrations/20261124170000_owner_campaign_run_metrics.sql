-- Owners need campaign outcome aggregates, not recipient identities. Keep the
-- per-customer recipient/event tables behind the dispatch and inbox services.
revoke select on public.marketing_campaign_runs,
  public.marketing_campaign_recipients,
  public.marketing_campaign_delivery_attempts,
  public.marketing_campaign_events
from anon, authenticated;

create or replace function private.owner_marketing_campaign_metrics(p_campaign_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog
as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null or not exists (
    select 1 from public.staff_profiles s
    where s.user_id = auth.uid() and s.is_active and s.role = 'owner'
  ) then
    raise exception 'Owner access required' using errcode = '42501';
  end if;
  if p_campaign_id is null or not exists (
    select 1 from public.marketing_campaigns c
    where c.campaign_id = p_campaign_id
  ) then
    raise exception 'Campaign not found' using errcode = 'P0002';
  end if;

  select jsonb_build_object(
    'scope', 'aggregate_only',
    'campaign_id', p_campaign_id,
    'conversion_attribution_available', false,
    'runs', coalesce(jsonb_agg(
      jsonb_build_object(
        'run_id', r.run_id,
        'scheduled_for', r.scheduled_for,
        'status', r.status,
        'started_at', r.started_at,
        'finished_at', r.finished_at,
        'recipient_count', r.recipient_count,
        'accepted_count', r.accepted_count,
        'failed_count', r.failed_count,
        'in_app_count', r.in_app_count,
        'opened_count', coalesce(o.opened_count, 0),
        'open_rate_percent', case when r.recipient_count > 0
          then round(100.0 * coalesce(o.opened_count, 0) / r.recipient_count, 1)
          else null end
      ) order by r.scheduled_for desc, r.run_id
    ), '[]'::jsonb)
  ) into v_result
  from public.marketing_campaign_runs r
  left join lateral (
    select count(*)::integer as opened_count
    from public.marketing_campaign_recipients mr
    where mr.run_id = r.run_id and mr.opened_at is not null
  ) o on true
  where r.campaign_id = p_campaign_id;

  return v_result;
end;
$$;

revoke all on function private.owner_marketing_campaign_metrics(uuid)
  from public, anon, authenticated, service_role;

create or replace function public.owner_marketing_campaign_metrics(p_campaign_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog
as $$ select private.owner_marketing_campaign_metrics(p_campaign_id) $$;

revoke all on function public.owner_marketing_campaign_metrics(uuid)
  from public, anon, service_role;
grant execute on function public.owner_marketing_campaign_metrics(uuid)
  to authenticated;
