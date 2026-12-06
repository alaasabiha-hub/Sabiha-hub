begin;

create or replace function private.owner_marketing_campaign_metrics(p_campaign_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog
as $$
declare
  v_result jsonb;
  v_coupon uuid;
  v_branch uuid;
begin
  if auth.uid() is null or not exists (
    select 1 from public.staff_profiles s
    where s.user_id = auth.uid() and s.is_active and s.role = 'owner'
  ) then
    raise exception 'Owner access required' using errcode = '42501';
  end if;
  select c.coupon_id,
         case when c.target_segment->>'type' = 'branch'
           then (c.target_segment->>'branch_id')::uuid end
    into v_coupon, v_branch
    from public.marketing_campaigns c where c.campaign_id = p_campaign_id;
  if not found then raise exception 'Campaign not found' using errcode = 'P0002'; end if;

  select jsonb_build_object(
    'scope', 'aggregate_only',
    'campaign_id', p_campaign_id,
    'coupon_attribution_available', v_coupon is not null,
    'coupon_redemption_basis', case when v_coupon is null then null else 'same-branch recipient redeemed linked coupon within 30 days after run; not causal or payment proof' end,
    'attributed_coupon_order_count', case when v_coupon is null then null else coalesce(sum((run_row->>'coupon_redemption_order_count')::bigint), 0) end,
    'attributed_coupon_discount_amount', case when v_coupon is null then null else coalesce(sum((run_row->>'coupon_discount_amount')::numeric), 0) end,
    'sale_revenue_attribution_available', false,
    'runs', coalesce(jsonb_agg(run_row order by (run_row->>'scheduled_for'), run_row->>'run_id'), '[]'::jsonb)
  ) into v_result
  from (
    select jsonb_build_object(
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
        else null end,
      'delivery_attempt_count', coalesce(a.attempt_count, 0),
      'transient_failure_attempts', coalesce(a.transient_failure_attempts, 0),
      'uncertain_failure_attempts', coalesce(a.uncertain_failure_attempts, 0),
      'unregistered_device_failures', coalesce(a.unregistered_device_failures, 0),
      'other_failure_attempts', coalesce(a.other_failure_attempts, 0),
      'coupon_redemption_order_count', case when v_coupon is null then null else coalesce(cr.order_count, 0) end,
      'coupon_discount_amount', case when v_coupon is null then null else coalesce(cr.discount_amount, 0) end
    ) as run_row
    from public.marketing_campaign_runs r
    left join lateral (
      select count(*)::integer as opened_count
      from public.marketing_campaign_recipients mr
      where mr.run_id = r.run_id and mr.opened_at is not null
    ) o on true
    left join lateral (
      select count(*)::integer as attempt_count,
        count(*) filter (where d.status = 'failed' and d.error_message in
          ('UNAVAILABLE', 'QUOTA_EXCEEDED', 'INTERNAL', 'RESOURCE_EXHAUSTED'))::integer as transient_failure_attempts,
        count(*) filter (where d.status = 'sending' or (d.status = 'failed' and
          (d.error_message is null or d.error_message in ('FCM_NETWORK_ERROR', 'FCM_SEND_FAILED'))))::integer as uncertain_failure_attempts,
        count(*) filter (where d.status = 'failed' and d.error_message = 'UNREGISTERED')::integer as unregistered_device_failures,
        count(*) filter (where d.status = 'failed' and d.error_message is not null and d.error_message not in
          ('UNAVAILABLE', 'QUOTA_EXCEEDED', 'INTERNAL', 'RESOURCE_EXHAUSTED', 'FCM_NETWORK_ERROR', 'FCM_SEND_FAILED', 'UNREGISTERED'))::integer as other_failure_attempts
      from public.marketing_campaign_delivery_attempts d
      join public.marketing_campaign_recipients mr on mr.recipient_id = d.recipient_id
      where mr.run_id = r.run_id
    ) a on true
    left join lateral (
      select count(*)::bigint as order_count,
             coalesce(sum(redemption.discount_amount), 0)::numeric(12,2) as discount_amount
      from (
        select cr.order_id, max(cr.discount_amount) as discount_amount
        from public.business_coupon_redemptions cr
        join public.business_orders ord on ord.order_id = cr.order_id
        where v_coupon is not null
          and cr.coupon_id = v_coupon
          and ord.branch_id = v_branch
          and cr.created_at >= r.scheduled_for
          and cr.created_at < r.scheduled_for + interval '30 days'
          and exists (
            select 1 from public.marketing_campaign_recipients recipient
            where recipient.run_id = r.run_id
              and recipient.customer_id = cr.customer_id
              and recipient.status in ('accepted', 'opened')
          )
          and not exists (
            select 1 from public.marketing_campaign_runs later_run
            join public.marketing_campaign_recipients later_recipient
              on later_recipient.run_id = later_run.run_id
            where later_run.campaign_id = r.campaign_id
              and later_run.scheduled_for > r.scheduled_for
              and later_run.scheduled_for <= cr.created_at
              and later_recipient.customer_id = cr.customer_id
              and later_recipient.status in ('accepted', 'opened')
          )
        group by cr.order_id
      ) redemption
    ) cr on true
    where r.campaign_id = p_campaign_id
  ) runs;
  return v_result;
end;
$$;

revoke all on function private.owner_marketing_campaign_metrics(uuid)
  from public, anon, authenticated, service_role;
notify pgrst, 'reload schema';
commit;
