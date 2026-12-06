begin;

-- Read-only owner health summary. It returns bounded queue state/counts only,
-- never customer identifiers, provider error text, tokens or document contents.
create function private.owner_sync_queue_health(p_branch uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog
as $$
declare
  checked timestamptz := clock_timestamp();
  customer_push jsonb;
  receipt_print jsonb;
  document_alerts jsonb;
  campaigns jsonb;
begin
  perform private.require_offline_channel_owner();
  if p_branch is not null and not exists (
    select 1 from public.business_branches b where b.branch_id = p_branch
  ) then
    raise exception 'Actual branch required' using errcode = '22023';
  end if;

  select jsonb_build_object(
    'state', case when failed > 0 or stale_sending > 0 then 'needs_review'
                  when queued > 0 or sending > 0 then 'pending'
                  else 'no_open_failures_recorded' end,
    'queued_count', queued,
    'sending_count', sending,
    'failed_count', failed,
    'stale_sending_count', stale_sending,
    'oldest_unresolved_at', oldest_unresolved,
    'last_failure_observed_at', last_failure
  )
  into customer_push
  from (
    select
      count(*) filter (where o.state = 'queued')::integer queued,
      count(*) filter (where o.state = 'sending')::integer sending,
      count(*) filter (where o.state = 'failed')::integer failed,
      count(*) filter (where o.state = 'sending'
        and o.updated_at < checked - interval '15 minutes')::integer stale_sending,
      min(o.created_at) filter (where o.state in ('queued','sending','failed')) oldest_unresolved,
      max(o.updated_at) filter (where o.state = 'failed') last_failure
    from private.customer_operational_push_outbox o
    join private.customer_operational_notifications n using (notification_id)
    where p_branch is null or n.branch_id = p_branch
  ) q;

  select jsonb_build_object(
    'state', case when failed > 0 or stale_processing > 0 then 'needs_review'
                  when pending > 0 or processing > 0 then 'pending'
                  else 'no_open_failures_recorded' end,
    'pending_count', pending,
    'processing_count', processing,
    'failed_count', failed,
    'stale_processing_count', stale_processing,
    'oldest_unresolved_at', oldest_unresolved,
    'last_failure_observed_at', last_failure
  )
  into receipt_print
  from (
    select
      count(distinct j.job_id) filter (where j.status = 'pending')::integer pending,
      count(distinct j.job_id) filter (where j.status = 'processing')::integer processing,
      count(distinct j.job_id) filter (where j.status = 'failed')::integer failed,
      count(distinct j.job_id) filter (where j.status = 'processing' and
        coalesce(j.lease_until,j.created_at) < checked - interval '15 minutes')::integer stale_processing,
      min(j.created_at) filter (where j.status in ('pending','processing','failed')) oldest_unresolved,
      max(a.finished_at) filter (where a.outcome = 'failed') last_failure
    from public.business_print_jobs j
    left join public.business_print_attempts a on a.job_id = j.job_id
    where p_branch is null or j.branch_id = p_branch
  ) q;

  select jsonb_build_object(
    'state', case when failed > 0 then 'needs_review'
                  when queued > 0 or sending > 0 then 'pending'
                  else 'no_open_failures_recorded' end,
    'queued_count', queued,
    'sending_count', sending,
    'failed_count', failed,
    'oldest_unresolved_at', oldest_unresolved
  )
  into document_alerts
  from (
    select
      count(*) filter (where a.delivery_status = 'queued')::integer queued,
      count(*) filter (where a.delivery_status = 'sending')::integer sending,
      count(*) filter (where a.delivery_status = 'failed')::integer failed,
      min(a.created_at) filter (where a.delivery_status in ('queued','sending','failed')) oldest_unresolved
    from public.business_document_alerts a
    where a.sent_at is null and a.alert_date <= checked::date and a.attempt_count < 3
  ) q;

  select jsonb_build_object(
    'state', case when failed > 0 or stale_sending > 0 then 'needs_review'
                  when queued > 0 or sending > 0 then 'pending'
                  else 'no_open_failures_recorded' end,
    'scope', 'global_campaigns',
    'queued_count', queued,
    'sending_count', sending,
    'failed_count', failed,
    'stale_sending_count', stale_sending,
    'oldest_unresolved_at', oldest_unresolved
  )
  into campaigns
  from (
    select
      count(*) filter (where r.status = 'queued')::integer queued,
      count(*) filter (where r.status = 'sending')::integer sending,
      count(*) filter (where r.status = 'failed')::integer failed,
      count(*) filter (where r.status = 'sending'
        and coalesce(r.started_at,r.created_at) < checked - interval '15 minutes')::integer stale_sending,
      min(r.created_at) filter (where r.status in ('queued','sending','failed')) oldest_unresolved
    from public.marketing_campaign_runs r
  ) q;

  return jsonb_build_object(
    'checked_at', checked,
    'source', 'recorded_operational_queue_rows',
    'scope', 'queue_state_counts_only',
    'branch_id', p_branch,
    'queues', jsonb_build_object(
      'customer_push', customer_push,
      'receipt_print', receipt_print,
      'document_expiry', document_alerts,
      'marketing_campaigns', campaigns
    ),
    'auth_access_attempts', jsonb_build_object(
      'state', 'not_checked',
      'source', 'managed_auth_logs_not_connected'
    )
  );
end;
$$;

revoke all on function private.owner_sync_queue_health(uuid)
  from public, anon, authenticated, service_role;
grant execute on function private.owner_sync_queue_health(uuid) to authenticated;

create function public.get_owner_sync_queue_health(p_branch uuid default null)
returns jsonb
language sql
stable
security invoker
set search_path = pg_catalog
as $$
  select private.owner_sync_queue_health(p_branch)
$$;

revoke all on function public.get_owner_sync_queue_health(uuid)
  from public, anon, service_role;
grant execute on function public.get_owner_sync_queue_health(uuid) to authenticated;

commit;
