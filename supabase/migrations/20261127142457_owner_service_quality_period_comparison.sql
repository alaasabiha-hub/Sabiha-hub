begin;

-- Add a privacy-preserving current-vs-previous-period comparison to the
-- existing owner-only service quality response. This is descriptive, not causal.
create or replace function private.owner_service_quality_patterns(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  b uuid; lo timestamptz; hi timestamptz; prior_lo timestamptz;
  period_days integer; prior_from date; prior_to date;
  result jsonb; hidden boolean; trend_services jsonb; trend_steps jsonb; trend_hidden boolean;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then
    raise exception 'Current owner session required' using errcode='42501';
  end if;
  if p_branch is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>183 then
    raise exception 'Invalid quality evidence period' using errcode='22023';
  end if;
  select branch_id into b from public.business_branches
   where branch_id=p_branch and is_active;
  if b is null then raise exception 'Active branch required' using errcode='42501'; end if;
  period_days:=p_to-p_from+1;
  prior_from:=p_from-period_days;
  prior_to:=p_from-1;
  lo:=p_from::timestamp at time zone 'Africa/Cairo';
  hi:=(p_to+1)::timestamp at time zone 'Africa/Cairo';
  prior_lo:=prior_from::timestamp at time zone 'Africa/Cairo';

  with scoped as (
    select q.request_id,q.passed,q.step_events,bind.service_item_id,
      bind.service_policy_request,bind.policy_request
    from private.service_quality_checks q
    join private.service_quality_bindings bind using(order_id)
    join public.business_orders o using(order_id)
    where o.branch_id=b and bind.required and bind.service_item_id is not null
      and q.created_at>=lo and q.created_at<hi
  ), service_counts as (
    select s.service_item_id,count(*)::integer checks,
      count(*) filter(where passed)::integer passed,
      count(*) filter(where not passed)::integer failures,
      max(coalesce(st.version,bp.version)) policy_version
    from scoped s
    left join private.service_quality_service_templates st on st.request_id=s.service_policy_request
    left join private.service_quality_policies bp on bp.request_id=s.policy_request
    group by s.service_item_id
  ), step_counts as (
    select s.service_item_id,e->>'item_id' step_id,count(*)::integer attempts,
      count(*) filter(where e->>'passed'='true')::integer passed,
      count(*) filter(where e->>'passed'='false')::integer failures
    from scoped s cross join lateral jsonb_array_elements(s.step_events) e
    where e->>'item_id' is not null group by s.service_item_id,e->>'item_id'
  ), service_rows as (
    select c.item_id,c.name,c.name_en,sc.checks,sc.passed,sc.failures,sc.policy_version
    from service_counts sc join public.business_catalog_items c
      on c.item_id=sc.service_item_id and c.branch_id=b and c.item_type='service'
    where sc.checks>=5 order by c.name,c.item_id limit 100
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'service_item_id',s.item_id,'name_ar',s.name,'name_en',s.name_en,
      'policy_version',s.policy_version,'checks',s.checks,'passed',s.passed,'failures',s.failures,
      'pass_rate_percent',round(100.0*s.passed/nullif(s.checks,0),2),
      'steps',coalesce((select jsonb_agg(jsonb_build_object(
        'item_id',st.step_id,'checks',st.attempts,'passed',st.passed,'failures',st.failures,
        'pass_rate_percent',round(100.0*st.passed/nullif(st.attempts,0),2)
      ) order by st.step_id) from step_counts st where st.service_item_id=s.item_id and st.attempts>=5),'[]'::jsonb)
    ) order by s.name,s.item_id),'[]'::jsonb),
    exists(select 1 from service_counts where checks<5)
  into result,hidden from service_rows s;

  with scoped as (
    select bind.service_item_id,q.passed,q.step_events,
      (q.created_at>=lo and q.created_at<hi) as is_current
    from private.service_quality_checks q
    join private.service_quality_bindings bind using(order_id)
    join public.business_orders o using(order_id)
    where o.branch_id=b and bind.required and bind.service_item_id is not null
      and q.created_at>=prior_lo and q.created_at<hi
  ), service_counts as (
    select service_item_id,is_current,count(*)::integer checks,
      count(*) filter(where passed)::integer passed
    from scoped group by service_item_id,is_current
  ), service_pairs as (
    select c.item_id,c.name,c.name_en,
      old.checks prior_checks,cur.checks current_checks,
      round(100.0*old.passed/nullif(old.checks,0),2) prior_pass_rate_percent,
      round(100.0*cur.passed/nullif(cur.checks,0),2) current_pass_rate_percent
    from service_counts old join service_counts cur using(service_item_id)
    join public.business_catalog_items c on c.item_id=cur.service_item_id and c.branch_id=b and c.item_type='service'
    where old.is_current=false and cur.is_current=true and old.checks>=5 and cur.checks>=5
  ), step_counts as (
    select s.service_item_id,e->>'item_id' step_id,s.is_current,count(*)::integer checks,
      count(*) filter(where e->>'passed'='true')::integer passed
    from scoped s cross join lateral jsonb_array_elements(s.step_events) e
    where e->>'item_id' is not null and e->>'passed' in ('true','false')
    group by s.service_item_id,e->>'item_id',s.is_current
  ), step_pairs as (
    select cur.service_item_id,cur.step_id,old.checks prior_checks,cur.checks current_checks,
      round(100.0*old.passed/nullif(old.checks,0),2) prior_pass_rate_percent,
      round(100.0*cur.passed/nullif(cur.checks,0),2) current_pass_rate_percent
    from step_counts old join step_counts cur using(service_item_id,step_id)
    where old.is_current=false and cur.is_current=true and old.checks>=5 and cur.checks>=5
  )
  select coalesce((select jsonb_agg(jsonb_build_object(
    'service_item_id',item_id,'name_ar',name,'name_en',name_en,
    'previous_checks',prior_checks,'current_checks',current_checks,
    'previous_pass_rate_percent',prior_pass_rate_percent,
    'current_pass_rate_percent',current_pass_rate_percent,
    'change_percentage_points',round(current_pass_rate_percent-prior_pass_rate_percent,2)
  ) order by name,item_id) from service_pairs),'[]'::jsonb),
  coalesce((select jsonb_agg(jsonb_build_object(
    'service_item_id',service_item_id,'step_id',step_id,
    'previous_checks',prior_checks,'current_checks',current_checks,
    'previous_pass_rate_percent',prior_pass_rate_percent,
    'current_pass_rate_percent',current_pass_rate_percent,
    'change_percentage_points',round(current_pass_rate_percent-prior_pass_rate_percent,2)
  ) order by service_item_id,step_id) from step_pairs),'[]'::jsonb),
  exists(select 1 from service_counts where checks<5) or exists(select 1 from step_counts where checks<5)
  into trend_services,trend_steps,trend_hidden;

  return jsonb_build_object('branch_id',b,'scope','selected_active_branch',
    'period',jsonb_build_object('from',p_from,'to',p_to),
    'comparison_period',jsonb_build_object('from',prior_from,'to',prior_to),
    'minimum_sample',5,'suppressed_small_groups',coalesce(hidden,false),
    'services',coalesce(result,'[]'::jsonb),
    'comparison',jsonb_build_object('suppressed_small_groups',coalesce(trend_hidden,false),
      'services',coalesce(trend_services,'[]'::jsonb),'steps',coalesce(trend_steps,'[]'::jsonb),
      'limitations',jsonb_build_array('descriptive_rate_change_only','matched_groups_only',
        'small_groups_suppressed','does_not_establish_cause','not_employee_performance')),
    'limitations',jsonb_build_array('aggregate_quality_evidence_only',
      'small_service_or_step_groups_suppressed','not_employee_performance',
      'does_not_establish_cause_or_customer_outcome'));
end$$;

revoke all on function private.owner_service_quality_patterns(uuid,date,date) from public,anon,authenticated,service_role;
notify pgrst,'reload schema';
commit;
