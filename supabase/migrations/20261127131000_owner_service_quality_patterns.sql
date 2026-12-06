begin;

-- Owner-only service/step quality aggregates. Employee and customer identities
-- are never returned; small groups are suppressed instead of presented as a
-- performance score.
create function private.owner_service_quality_patterns(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare b uuid; lo timestamptz; hi timestamptz; result jsonb; hidden boolean;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then
    raise exception 'Current owner session required' using errcode='42501';
  end if;
  if p_branch is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then
    raise exception 'Invalid quality evidence period' using errcode='22023';
  end if;
  select branch_id into b from public.business_branches
   where branch_id=p_branch and is_active;
  if b is null then raise exception 'Active branch required' using errcode='42501'; end if;
  lo:=p_from::timestamp at time zone 'Africa/Cairo';
  hi:=(p_to+1)::timestamp at time zone 'Africa/Cairo';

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
    left join private.service_quality_service_templates st
      on st.request_id=s.service_policy_request
    left join private.service_quality_policies bp
      on bp.request_id=s.policy_request
    group by s.service_item_id
  ), step_counts as (
    select s.service_item_id,e->>'item_id' step_id,
      count(*)::integer attempts,
      count(*) filter(where e->>'passed'='true')::integer passed,
      count(*) filter(where e->>'passed'='false')::integer failures
    from scoped s cross join lateral jsonb_array_elements(s.step_events) e
    where e->>'item_id' is not null
    group by s.service_item_id,e->>'item_id'
  ), service_rows as (
    select c.item_id,c.name,c.name_en,sc.checks,sc.passed,sc.failures,
      sc.policy_version
    from service_counts sc join public.business_catalog_items c
      on c.item_id=sc.service_item_id and c.branch_id=b and c.item_type='service'
    where sc.checks>=5 order by c.name,c.item_id limit 100
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'service_item_id',s.item_id,'name_ar',s.name,'name_en',s.name_en,
      'policy_version',s.policy_version,'checks',s.checks,'passed',s.passed,
      'failures',s.failures,'pass_rate_percent',round(100.0*s.passed/nullif(s.checks,0),2),
      'steps',coalesce((select jsonb_agg(jsonb_build_object(
        'item_id',st.step_id,'checks',st.attempts,'passed',st.passed,
        'failures',st.failures,
        'pass_rate_percent',round(100.0*st.passed/nullif(st.attempts,0),2)
      ) order by st.step_id) from step_counts st
        where st.service_item_id=s.item_id and st.attempts>=5),'[]'::jsonb)
    ) order by s.name,s.item_id),'[]'::jsonb),
    exists(select 1 from service_counts where checks<5)
  into result,hidden from service_rows s;

  return jsonb_build_object('branch_id',b,'scope','selected_active_branch',
    'period',jsonb_build_object('from',p_from,'to',p_to),
    'minimum_sample',5,'suppressed_small_groups',coalesce(hidden,false),
    'services',coalesce(result,'[]'::jsonb),
    'limitations',jsonb_build_array('aggregate_quality_evidence_only',
      'small_service_or_step_groups_suppressed','not_employee_performance',
      'does_not_establish_cause_or_customer_outcome'));
end$$;

create function private.owner_service_quality_patterns_live(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql volatile security definer
set search_path=pg_catalog set lock_timeout='20s' as $$
begin
  perform private.require_offline_channel_owner();
  return private.owner_service_quality_patterns(p_branch,p_from,p_to);
end$$;

create function public.get_owner_service_quality_patterns(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.owner_service_quality_patterns_live(p_branch,p_from,p_to)
$$;

revoke all on function private.owner_service_quality_patterns(uuid,date,date),
  private.owner_service_quality_patterns_live(uuid,date,date),
  public.get_owner_service_quality_patterns(uuid,date,date)
from public,anon,authenticated,service_role;
  grant execute on function private.owner_service_quality_patterns_live(uuid,date,date),
  public.get_owner_service_quality_patterns(uuid,date,date) to authenticated;
notify pgrst,'reload schema';
commit;
