begin;

-- Store owner-initiated retry decisions separately from provider delivery rows.
create table private.marketing_campaign_retry_audit (
  retry_id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.marketing_campaigns(campaign_id) on delete restrict,
  source_run_id uuid not null references public.marketing_campaign_runs(run_id) on delete restrict,
  actor_id uuid not null references auth.users(id) on delete restrict,
  scheduled_for timestamptz not null,
  scheduled_local timestamp without time zone not null,
  created_at timestamptz not null default clock_timestamp(),
  unique (campaign_id, source_run_id)
);
alter table private.marketing_campaign_retry_audit enable row level security;
revoke all on private.marketing_campaign_retry_audit from public, anon, authenticated, service_role;

create function private.owner_retry_failed_marketing_campaign(
  p_campaign_id uuid,
  p_scheduled_local timestamp without time zone
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  actor uuid := auth.uid();
  campaign public.marketing_campaigns%rowtype;
  failed_run public.marketing_campaign_runs%rowtype;
  recipient_total integer;
  expected_attempt_total integer;
  attempt_total integer;
  safe_attempt_total integer;
  attempt_recipient_total integer;
  new_schedule timestamptz;
begin
  if actor is null or not exists (
    select 1 from public.staff_profiles s
    where s.user_id = actor and s.is_active and s.role = 'owner'
  ) then
    raise exception 'Owner access required' using errcode = '42501';
  end if;
  if p_campaign_id is null or p_scheduled_local is null then
    raise exception 'Campaign and future schedule required' using errcode = '22023';
  end if;

  select * into campaign
  from public.marketing_campaigns c
  where c.campaign_id = p_campaign_id
  for update;
  if not found then raise exception 'Campaign not found' using errcode = 'P0002'; end if;
  if campaign.status <> 'failed' or campaign.recurrence <> 'once' then
    raise exception 'Only failed one-time campaigns can be retried' using errcode = '55000';
  end if;

  select * into failed_run
  from public.marketing_campaign_runs r
  where r.campaign_id = p_campaign_id
  order by r.scheduled_for desc, r.created_at desc, r.run_id desc
  limit 1
  for update;
  if not found or failed_run.status <> 'failed'
     or failed_run.recipient_count <= 0
     or failed_run.failed_count <> failed_run.recipient_count
     or failed_run.accepted_count <> 0
     or failed_run.in_app_count <> 0 then
    raise exception 'Campaign run is not a fully confirmed delivery failure' using errcode = '55000';
  end if;

  if exists (
    select 1 from public.marketing_campaign_runs r
    where r.campaign_id = p_campaign_id
      and (r.accepted_count > 0 or r.in_app_count > 0)
  ) or exists (
    select 1 from public.marketing_campaign_recipients r
    where r.campaign_id = p_campaign_id
      and (r.status in ('accepted', 'opened') or r.in_app_visible
           or r.accepted_device_count > 0)
  ) or exists (
    select 1 from public.marketing_campaign_events e
    where e.campaign_id = p_campaign_id and e.event_type in ('accepted', 'opened')
  ) then
    raise exception 'A recipient already received this campaign; retry is blocked to prevent duplicates' using errcode = '55000';
  end if;

  select count(*)::integer into recipient_total
  from public.marketing_campaign_recipients r where r.run_id = failed_run.run_id;
  if recipient_total <> failed_run.recipient_count or exists (
    select 1 from public.marketing_campaign_recipients r
    where r.run_id = failed_run.run_id
      and (r.status <> 'failed' or r.in_app_visible
           or r.accepted_device_count <> 0 or r.device_count <= 0
           or r.failed_device_count <> r.device_count)
  ) then
    raise exception 'Every recipient must have a confirmed failed Push attempt and no in-app delivery' using errcode = '55000';
  end if;

  select count(*)::integer,
         count(*) filter (where a.status = 'failed'
           and a.error_message in ('UNAVAILABLE', 'QUOTA_EXCEEDED', 'INTERNAL', 'RESOURCE_EXHAUSTED'))::integer,
         count(distinct a.recipient_id)::integer,
         (select coalesce(sum(r.device_count), 0)::integer
          from public.marketing_campaign_recipients r where r.run_id = failed_run.run_id)
    into attempt_total, safe_attempt_total, attempt_recipient_total, expected_attempt_total
  from public.marketing_campaign_delivery_attempts a
  join public.marketing_campaign_recipients r on r.recipient_id = a.recipient_id
  where r.run_id = failed_run.run_id;
  if attempt_total <= 0 or attempt_total <> expected_attempt_total
     or attempt_total <> safe_attempt_total
     or attempt_recipient_total <> recipient_total then
    raise exception 'Delivery outcome is not a confirmed retryable provider rejection' using errcode = '55000';
  end if;

  new_schedule := p_scheduled_local at time zone campaign.time_zone;
  if new_schedule < statement_timestamp() + interval '5 minutes' then
    raise exception 'Retry must be scheduled at least five minutes ahead' using errcode = '22023';
  end if;

  update public.marketing_campaigns
  set status = 'scheduled', scheduled_local = p_scheduled_local,
      updated_by = actor, last_error = null
  where campaign_id = p_campaign_id;

  insert into private.marketing_campaign_retry_audit
    (campaign_id, source_run_id, actor_id, scheduled_for, scheduled_local)
  values (p_campaign_id, failed_run.run_id, actor, new_schedule, p_scheduled_local);

  return jsonb_build_object(
    'campaign_id', p_campaign_id,
    'source_run_id', failed_run.run_id,
    'status', 'scheduled',
    'scheduled_at', new_schedule,
    'scheduled_local', p_scheduled_local
  );
end;
$$;

create function public.owner_retry_failed_marketing_campaign(
  p_campaign_id uuid,
  p_scheduled_local timestamp without time zone
) returns jsonb
language sql
security definer
set search_path = pg_catalog
as $$
  select private.owner_retry_failed_marketing_campaign(p_campaign_id, p_scheduled_local)
$$;

revoke all on function private.owner_retry_failed_marketing_campaign(uuid, timestamp without time zone)
  from public, anon, authenticated, service_role;
revoke all on function public.owner_retry_failed_marketing_campaign(uuid, timestamp without time zone)
  from public, anon, service_role;
grant execute on function public.owner_retry_failed_marketing_campaign(uuid, timestamp without time zone)
  to authenticated;

commit;
