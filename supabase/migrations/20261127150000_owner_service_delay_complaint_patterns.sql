begin;

-- Owner-only, identity-free operational trends. Appointment delay is measured
-- only when a typed physical start timestamp exists; complaints use counts and
-- never read customer narrative, attachment, employee, or assignment fields.
create function private.owner_service_operations_patterns(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  b uuid; tz text; period_days integer; prior_from date; prior_to date;
  current_lo timestamptz; current_hi timestamptz; prior_lo timestamptz;
  services jsonb; recommendations jsonb:='[]'::jsonb; suppressed boolean:=false;
  row_data jsonb; delay_data jsonb; complaint_data jsonb; unattributed integer:=0;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then
    raise exception 'Current owner session required' using errcode='42501';
  end if;
  if p_branch is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>183 then
    raise exception 'Invalid service operations period' using errcode='22023';
  end if;
  select branch_id,time_zone into b,tz from public.business_branches
   where branch_id=p_branch and is_active;
  if b is null or tz is null then raise exception 'Active branch required' using errcode='42501'; end if;
  period_days:=p_to-p_from+1;
  prior_from:=p_from-period_days;
  prior_to:=p_from-1;
  current_lo:=p_from::timestamp at time zone tz;
  current_hi:=(p_to+1)::timestamp at time zone tz;
  prior_lo:=prior_from::timestamp at time zone tz;

  with delay_rows as (
    select case when bk.booking_date>=p_from then 'current' else 'previous' end period,
      bk.catalog_item_id service_item_id,
      greatest(extract(epoch from (span.started_at-((bk.booking_date+bk.booking_time) at time zone tz)))/60.0,0)::numeric delay_minutes
    from private.service_resource_spans span
    join public.bookings bk on bk.id=span.booking_id
    where span.source_kind='booking' and span.branch_id=b and bk.branch_id=b
      and bk.booking_date between prior_from and p_to and bk.catalog_item_id is not null
  ), delay_stats as (
    select service_item_id,period,count(*)::integer samples,
      count(*) filter(where delay_minutes>0)::integer late_starts,
      round(100.0*count(*) filter(where delay_minutes>0)/nullif(count(*),0),2) late_rate_percent,
      round(percentile_cont(0.5) within group(order by delay_minutes)::numeric,2) median_delay_minutes
    from delay_rows group by service_item_id,period
  ), completed_rows as (
    select case when (event.occurred_at at time zone tz)::date between p_from and p_to then 'current' else 'previous' end period,
      coalesce(bk.catalog_item_id,bk_walk.item_id,q.service_item_id) service_item_id
    from private.service_resource_events event
    join private.service_resource_spans span on span.end_event_id=event.event_id and span.branch_id=b
    left join public.bookings bk on bk.id=event.booking_id and bk.branch_id=b
    left join private.offline_walk_in_subjects walk on walk.order_id=event.walk_in_order_id and walk.branch_id=b
    left join public.business_orders o on o.order_id=walk.order_id and o.branch_id=b
    left join private.service_quality_bindings q on q.order_id=o.order_id and q.branch_id=b
    left join public.business_catalog_items bk_walk on bk_walk.item_id=walk.service_id and bk_walk.branch_id=b
    where event.action='complete' and event.source_kind=span.source_kind
      and event.occurred_at>=prior_lo and event.occurred_at<current_hi
      and (event.booking_id is null or bk.id is not null)
      and (event.booking_id is null or bk.status='completed')
      and (event.walk_in_order_id is null or walk.order_id is not null)
      and (event.walk_in_order_id is null or o.status in('completed','delivered'))
  ), completed_stats as (
    select service_item_id,period,count(*)::integer completions
    from completed_rows where service_item_id is not null group by service_item_id,period
  ), complaint_rows as (
    select c.complaint_id,
      case when c.created_at>=current_lo then 'current' else 'previous' end period,
      coalesce(bk.catalog_item_id,booked.catalog_item_id,q.service_item_id) service_item_id
    from public.customer_complaints c
    left join public.bookings bk on bk.id=c.booking_id and bk.branch_id=b
    left join public.business_orders o on o.order_id=c.order_id and o.branch_id=b
    left join public.bookings booked on booked.id=o.booking_id and booked.branch_id=b
    left join private.service_quality_bindings q on q.order_id=o.order_id and q.branch_id=b
    where c.branch_id=b and c.created_at>=prior_lo and c.created_at<current_hi
      and (c.booking_id is null or bk.id is not null)
      and (c.order_id is null or o.order_id is not null)
  ), complaint_stats as (
    select service_item_id,period,count(distinct complaint_id)::integer complaints
    from complaint_rows where service_item_id is not null group by service_item_id,period
  ), service_ids as (
    select service_item_id from delay_stats
    union select service_item_id from completed_stats
    union select service_item_id from complaint_stats
  ), paired as (
    select catalog.item_id service_item_id,catalog.name name_ar,catalog.name_en,
      coalesce(dp.samples,0) previous_delay_samples,coalesce(dc.samples,0) current_delay_samples,
      dp.late_starts previous_late_starts,dc.late_starts current_late_starts,
      dp.late_rate_percent previous_late_rate_percent,dc.late_rate_percent current_late_rate_percent,
      dp.median_delay_minutes previous_median_delay_minutes,dc.median_delay_minutes current_median_delay_minutes,
      coalesce(cp.completions,0) previous_completions,coalesce(cc.completions,0) current_completions,
      coalesce(xp.complaints,0) previous_complaints,coalesce(xc.complaints,0) current_complaints
    from service_ids ids
    join public.business_catalog_items catalog on catalog.item_id=ids.service_item_id
      and catalog.branch_id=b and catalog.item_type='service'
    left join delay_stats dp on dp.service_item_id=ids.service_item_id and dp.period='previous'
    left join delay_stats dc on dc.service_item_id=ids.service_item_id and dc.period='current'
    left join completed_stats cp on cp.service_item_id=ids.service_item_id and cp.period='previous'
    left join completed_stats cc on cc.service_item_id=ids.service_item_id and cc.period='current'
    left join complaint_stats xp on xp.service_item_id=ids.service_item_id and xp.period='previous'
    left join complaint_stats xc on xc.service_item_id=ids.service_item_id and xc.period='current'
  ), visible as (
    select *,previous_delay_samples>=5 and current_delay_samples>=5 delay_visible,
      previous_completions>=5 and current_completions>=5 complaint_visible
    from paired
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'service_item_id',service_item_id,'name_ar',name_ar,'name_en',name_en,
      'delay',case when delay_visible then jsonb_build_object(
        'previous_samples',previous_delay_samples,'current_samples',current_delay_samples,
        'previous_late_starts',previous_late_starts,'current_late_starts',current_late_starts,
        'previous_late_rate_percent',previous_late_rate_percent,'current_late_rate_percent',current_late_rate_percent,
        'previous_median_delay_minutes',previous_median_delay_minutes,'current_median_delay_minutes',current_median_delay_minutes,
        'median_delay_change_minutes',round(current_median_delay_minutes-previous_median_delay_minutes,2)) end,
      'complaints',case when complaint_visible then jsonb_build_object(
        'previous_completed_services',previous_completions,'current_completed_services',current_completions,
        'previous_count',previous_complaints,'current_count',current_complaints,
        'previous_per_100_completed',round(100.0*previous_complaints/nullif(previous_completions,0),2),
        'current_per_100_completed',round(100.0*current_complaints/nullif(current_completions,0),2),
        'change_per_100_completed',round(100.0*current_complaints/nullif(current_completions,0)-100.0*previous_complaints/nullif(previous_completions,0),2)) end
    ) order by name_ar,service_item_id) filter(where delay_visible or complaint_visible),'[]'::jsonb),
    coalesce(bool_or(not delay_visible or not complaint_visible),false),
    (select count(*)::integer from complaint_rows where service_item_id is null)
  into services,suppressed,unattributed from visible;

  for row_data in select value from jsonb_array_elements(services) loop
    delay_data:=row_data->'delay';
    complaint_data:=row_data->'complaints';
    if delay_data is not null and (delay_data->>'current_late_rate_percent')::numeric>(delay_data->>'previous_late_rate_percent')::numeric then
      recommendations:=recommendations||jsonb_build_array(jsonb_build_object(
        'code','review_service_scheduling_and_team_coverage','service_item_id',row_data->>'service_item_id',
        'name_ar',row_data->>'name_ar','name_en',row_data->>'name_en',
        'evidence',jsonb_build_object('previous_late_rate_percent',delay_data->'previous_late_rate_percent','current_late_rate_percent',delay_data->'current_late_rate_percent','previous_samples',delay_data->'previous_samples','current_samples',delay_data->'current_samples'),
        'ar','راجع تداخل المواعيد وتغطية الفريق أو هامش بدء هذه الخدمة. الإشارة وصفية ولا تحدد سبب التأخير أو موظفًا بعينه.',
        'en','Review appointment overlap, team coverage or the start buffer for this service. This descriptive signal does not identify a cause or an individual employee.'));
    end if;
    if complaint_data is not null and (complaint_data->>'current_per_100_completed')::numeric>(complaint_data->>'previous_per_100_completed')::numeric then
      recommendations:=recommendations||jsonb_build_array(jsonb_build_object(
        'code','review_service_handling_and_team_training','service_item_id',row_data->>'service_item_id',
        'name_ar',row_data->>'name_ar','name_en',row_data->>'name_en',
        'evidence',jsonb_build_object('previous_per_100_completed',complaint_data->'previous_per_100_completed','current_per_100_completed',complaint_data->'current_per_100_completed','previous_complaints',complaint_data->'previous_count','current_complaints',complaint_data->'current_count'),
        'ar','راجع خطوات استقبال الملاحظات وتدريب الفريق على هذه الخدمة، ثم تحقق من الحالات الفردية عبر مسار الشكاوى المصرح. المعدل لا يثبت علاقة سببية أو قصور موظف.',
        'en','Review feedback handling and team refresher training for this service, then inspect individual cases through the authorized complaints workflow. The rate does not prove causation or employee fault.'));
    end if;
  end loop;

  return jsonb_build_object('branch_id',b,'scope','selected_active_branch',
    'period',jsonb_build_object('from',p_from,'to',p_to),
    'comparison_period',jsonb_build_object('from',prior_from,'to',prior_to),
    'minimum_sample',5,'suppressed_small_groups',suppressed,
    'services',services,'recommendations',recommendations,
    'unattributed_complaints',case when unattributed>=5 then unattributed end,
    'limitations',jsonb_build_array('delay_uses_recorded_physical_booking_start_not_scheduled_estimate','walk_in_start_delay_not_comparable_to_appointment_time','complaint_narrative_and_customer_identity_excluded','team_level_process_signal_not_individual_employee_score','complaint_rate_uses_period_completions_not_causal_visit_cohort','small_service_groups_suppressed','descriptive_equal_period_comparison_only'));
end$$;

create function private.owner_service_operations_patterns_live(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog set lock_timeout='20s' as $$
begin
  perform private.require_offline_channel_owner();
  return private.owner_service_operations_patterns(p_branch,p_from,p_to);
end$$;

create function public.get_owner_service_operations_patterns(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.owner_service_operations_patterns_live($1,$2,$3)
$$;

revoke all on function private.owner_service_operations_patterns(uuid,date,date),
  private.owner_service_operations_patterns_live(uuid,date,date),
  public.get_owner_service_operations_patterns(uuid,date,date)
from public,anon,authenticated,service_role;
grant execute on function private.owner_service_operations_patterns_live(uuid,date,date),
  public.get_owner_service_operations_patterns(uuid,date,date) to authenticated;
notify pgrst,'reload schema';
commit;
