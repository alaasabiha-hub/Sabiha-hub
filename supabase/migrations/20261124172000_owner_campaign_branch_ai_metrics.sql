-- Bounded, branch-targeted campaign outcome evidence for the free owner
-- assistant. Campaigns aimed at all branches are intentionally excluded.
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

  select jsonb_build_array(
    jsonb_build_object('code','campaign_run_count','value',v_run_count,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_run_count,'basis','window'),
    jsonb_build_object('code','campaign_recipient_count','value',v_recipients,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_run_count,'basis','window'),
    jsonb_build_object('code','campaign_push_accepted_count','value',v_accepted,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_recipients,'basis','window'),
    jsonb_build_object('code','campaign_in_app_open_count','value',v_opens,'unit','count','source','get_owner_campaign_performance_for_branch','count',v_recipients,'basis','window'),
    jsonb_build_object('code','campaign_in_app_open_rate_percent','value',case when v_recipients>0 then round(100.0*v_opens/v_recipients,1) else null end,'unit','percent','source','get_owner_campaign_performance_for_branch','count',v_recipients,'basis','window')
  ) into v_metrics;
  return jsonb_build_object(
    'scope','selected_active_branch', 'branch_id',p_branch,
    'period',jsonb_build_object('from',p_from,'to',p_to),
    'campaign_scope','explicit_branch_target_only',
    'conversion_attribution_available',false,
    'metrics',v_metrics
  );
end;
$$;
revoke all on function private.owner_campaign_performance_for_branch(uuid,date,date)
  from public,anon,authenticated,service_role;

create or replace function public.get_owner_campaign_performance_for_branch(
  p_branch uuid, p_from date, p_to date
) returns jsonb
language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_campaign_performance_for_branch(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_campaign_performance_for_branch(uuid,date,date)
  from public,anon,service_role;
grant execute on function public.get_owner_campaign_performance_for_branch(uuid,date,date)
  to authenticated;
notify pgrst,'reload schema';
