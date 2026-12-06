begin;

create or replace function private.owner_campaign_performance_for_branch(
  p_branch uuid, p_from date, p_to date
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  v_timezone text;
  v_from timestamptz;
  v_to timestamptz;
  v_run_count bigint;
  v_recipients bigint;
  v_accepted bigint;
  v_in_app bigint;
  v_opens bigint;
  v_attempts bigint;
  v_transient_failures bigint;
  v_uncertain_failures bigint;
  v_unregistered_failures bigint;
  v_other_failures bigint;
  v_coupon_orders bigint;
  v_coupon_discount numeric(12,2);
  v_coupon_campaign_count bigint;
  v_metrics jsonb;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then
    raise exception 'Active owner required' using errcode='42501';
  end if;
  if p_branch is null or p_from is null or p_to is null or p_to < p_from or p_to - p_from > 366 then
    raise exception 'Invalid campaign performance scope' using errcode='22023';
  end if;
  select b.time_zone into v_timezone
    from public.business_branches b
   where b.branch_id=p_branch and b.is_active;
  if v_timezone is null then raise exception 'Active branch required' using errcode='22023'; end if;
  v_from := p_from::timestamp at time zone v_timezone;
  v_to := (p_to + 1)::timestamp at time zone v_timezone;

  select count(*), coalesce(sum(r.recipient_count),0),
         coalesce(sum(r.accepted_count),0), coalesce(sum(r.in_app_count),0),
         coalesce(sum(o.opened_count),0)
    into v_run_count,v_recipients,v_accepted,v_in_app,v_opens
    from public.marketing_campaign_runs r
    join public.marketing_campaigns c on c.campaign_id=r.campaign_id
    left join lateral (
      select count(*)::bigint opened_count
        from public.marketing_campaign_recipients mr
       where mr.run_id=r.run_id and mr.opened_at is not null
    ) o on true
   where r.scheduled_for>=v_from and r.scheduled_for<v_to
     and c.target_segment->>'type'='branch'
     and c.target_segment->>'branch_id'=p_branch::text;

  select count(a.attempt_id)::bigint,
         count(*) filter (where a.status='failed' and a.error_message in
           ('UNAVAILABLE','QUOTA_EXCEEDED','INTERNAL','RESOURCE_EXHAUSTED'))::bigint,
         count(*) filter (where a.status='sending' or (a.status='failed' and
           (a.error_message is null or a.error_message in ('FCM_NETWORK_ERROR','FCM_SEND_FAILED'))))::bigint,
         count(*) filter (where a.status='failed' and a.error_message='UNREGISTERED')::bigint,
         count(*) filter (where a.status='failed' and a.error_message is not null and a.error_message not in
           ('UNAVAILABLE','QUOTA_EXCEEDED','INTERNAL','RESOURCE_EXHAUSTED','FCM_NETWORK_ERROR','FCM_SEND_FAILED','UNREGISTERED'))::bigint
    into v_attempts,v_transient_failures,v_uncertain_failures,v_unregistered_failures,v_other_failures
    from public.marketing_campaign_runs r
    join public.marketing_campaigns c on c.campaign_id=r.campaign_id
    join public.marketing_campaign_recipients recipient on recipient.run_id=r.run_id
    join public.marketing_campaign_delivery_attempts a on a.recipient_id=recipient.recipient_id
   where r.scheduled_for>=v_from and r.scheduled_for<v_to
     and c.target_segment->>'type'='branch'
     and c.target_segment->>'branch_id'=p_branch::text;

  select count(distinct c.campaign_id)
    into v_coupon_campaign_count
    from public.marketing_campaigns c
    join public.marketing_campaign_runs r on r.campaign_id=c.campaign_id
   where c.coupon_id is not null
     and c.target_segment->>'type'='branch'
     and c.target_segment->>'branch_id'=p_branch::text
     and r.scheduled_for>=v_from and r.scheduled_for<v_to;

  -- Aggregate only coupon use by an accepted/opened campaign recipient in the
  -- same branch. Attribute each order to the latest eligible campaign touch
  -- for that coupon; this is descriptive timing, never proof of causation.
  select count(*), coalesce(sum(a.discount_amount),0)
    into v_coupon_orders,v_coupon_discount
    from (
      select redemption.order_id, max(redemption.discount_amount) as discount_amount
        from public.marketing_campaign_runs r
        join public.marketing_campaigns c on c.campaign_id=r.campaign_id
        join public.marketing_campaign_recipients recipient
          on recipient.run_id=r.run_id and recipient.status in ('accepted','opened')
        join public.business_coupon_redemptions redemption
          on redemption.coupon_id=c.coupon_id
         and redemption.customer_id=recipient.customer_id
         and redemption.created_at>=r.scheduled_for
         and redemption.created_at<r.scheduled_for+interval '30 days'
        join public.business_orders ord
          on ord.order_id=redemption.order_id and ord.branch_id=p_branch
       where c.coupon_id is not null
         and c.target_segment->>'type'='branch'
         and c.target_segment->>'branch_id'=p_branch::text
         and r.status='sent'
         and r.scheduled_for>=v_from and r.scheduled_for<v_to
         and not exists (
           select 1
             from public.marketing_campaign_runs later_run
             join public.marketing_campaigns later_campaign
               on later_campaign.campaign_id=later_run.campaign_id
             join public.marketing_campaign_recipients later_recipient
               on later_recipient.run_id=later_run.run_id
              and later_recipient.customer_id=recipient.customer_id
              and later_recipient.status in ('accepted','opened')
            where later_campaign.coupon_id=c.coupon_id
              and later_campaign.target_segment->>'type'='branch'
              and later_campaign.target_segment->>'branch_id'=p_branch::text
              and later_run.status='sent'
              and later_run.scheduled_for>r.scheduled_for
              and later_run.scheduled_for<=redemption.created_at
         )
       group by redemption.order_id
    ) a;

  select jsonb_build_array(
    jsonb_build_object('code','campaign_run_count','value',v_run_count,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_run_count,'basis','window'),
    jsonb_build_object('code','campaign_recipient_count','value',v_recipients,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_run_count,'basis','window'),
    jsonb_build_object('code','campaign_push_accepted_count','value',v_accepted,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_recipients,'basis','window'),
    jsonb_build_object('code','campaign_in_app_open_count','value',v_opens,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_recipients,'basis','window'),
    jsonb_build_object('code','campaign_in_app_open_rate_percent','value',case when v_recipients>0 then round(100.0*v_opens/v_recipients,1) else null end,'unit','percent','source','get_owner_campaign_performance_for_branch','count',v_recipients,'basis','window'),
    jsonb_build_object('code','campaign_device_attempt_count','value',v_attempts,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_run_count,'basis','window_device_attempts'),
    jsonb_build_object('code','campaign_transient_failure_attempts','value',v_transient_failures,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_attempts,'basis','window_device_attempts'),
    jsonb_build_object('code','campaign_uncertain_failure_attempts','value',v_uncertain_failures,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_attempts,'basis','window_device_attempts'),
    jsonb_build_object('code','campaign_unregistered_device_failures','value',v_unregistered_failures,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_attempts,'basis','window_device_attempts'),
    jsonb_build_object('code','campaign_other_failure_attempts','value',v_other_failures,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_attempts,'basis','window_device_attempts'),
    jsonb_build_object('code','campaign_coupon_redemption_orders','value',case when v_coupon_campaign_count>0 then v_coupon_orders else null end,'unit','orders','source','linked_coupon_redemptions','count',v_coupon_orders,'basis','same_branch_accepted_recipient_30_day_post_send_non_causal'),
    jsonb_build_object('code','campaign_coupon_discount_amount','value',case when v_coupon_campaign_count>0 then v_coupon_discount else null end,'unit','EGP','source','linked_coupon_redemptions','count',v_coupon_orders,'basis','recorded_coupon_discount_not_paid_revenue')
  ) into v_metrics;
  return jsonb_build_object(
    'scope','selected_active_branch', 'branch_id',p_branch,
    'period',jsonb_build_object('from',p_from,'to',p_to),
    'campaign_scope','explicit_branch_target_only',
    'conversion_attribution_available',false,
    'coupon_redemption_attribution_available',v_coupon_campaign_count>0,
    'sale_revenue_attribution_available',false,
    'attribution_caveat','Post-send coupon use among campaign recipients is descriptive, not causal or payment proof.',
    'metrics',v_metrics
  );
end;
$$;

notify pgrst,'reload schema';
commit;
