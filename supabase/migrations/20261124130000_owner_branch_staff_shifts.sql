begin;

create table private.hr_staff_shifts (
  shift_id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique,
  branch_id uuid not null references public.business_branches(branch_id),
  staff_id uuid not null references public.staff_profiles(user_id),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  status text not null default 'scheduled' check(status in('scheduled','cancelled')),
  reason text not null check(length(trim(reason)) between 3 and 500),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default clock_timestamp(),
  cancelled_by uuid references auth.users(id),
  cancelled_at timestamptz,
  cancel_request uuid unique,
  cancel_reason text,
  check(ends_at>starts_at and ends_at<=starts_at+interval '12 hours'),
  check((status='scheduled' and cancelled_by is null and cancelled_at is null and cancel_request is null and cancel_reason is null)
     or (status='cancelled' and cancelled_by is not null and cancelled_at is not null and cancel_request is not null and length(trim(cancel_reason))>=3))
);
create index hr_staff_shifts_branch_start_idx on private.hr_staff_shifts(branch_id,starts_at) where status='scheduled';
create index hr_staff_shifts_staff_start_idx on private.hr_staff_shifts(staff_id,starts_at) where status='scheduled';
alter table private.hr_staff_shifts enable row level security;
revoke all on private.hr_staff_shifts from public,anon,authenticated,service_role;

create function private.owner_hr_shift_context(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); selected uuid; zone_name text; from_at timestamptz; to_at timestamptz;
  branches jsonb; staff_rows jsonb; shifts jsonb;
begin
  selected:=coalesce(p_branch,public.default_branch_id());
  if actor is null or not coalesce(private.has_live_invoice_session(),false)
     or private.active_staff_role() is distinct from 'owner'
     or selected is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>31
     or not coalesce(private.can_access_branch(selected),false) then
    raise exception 'Owner branch shift access or date range is invalid' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches where branch_id=selected and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  from_at:=p_from::timestamp at time zone zone_name;
  to_at:=(p_to+1)::timestamp at time zone zone_name;
  select coalesce(jsonb_agg(jsonb_build_object('branch_id',branch_id,'name_ar',name_ar,'name_en',name_en,'time_zone',time_zone) order by name_en),'[]'::jsonb)
    into branches from public.business_branches where is_active and private.can_access_branch(branch_id);
  select coalesce(jsonb_agg(jsonb_build_object('staff_id',s.user_id,'full_name',s.full_name) order by s.full_name),'[]'::jsonb)
    into staff_rows from public.staff_profiles s join public.staff_branch_access a on a.user_id=s.user_id
    where s.is_active and a.branch_id=selected;
  select coalesce(jsonb_agg(jsonb_build_object('shift_id',x.shift_id,'staff_id',x.staff_id,
    'full_name',s.full_name,'starts_at',x.starts_at,'ends_at',x.ends_at,'status',x.status,
    'reason',x.reason) order by x.starts_at),'[]'::jsonb)
    into shifts from private.hr_staff_shifts x join public.staff_profiles s on s.user_id=x.staff_id
    where x.branch_id=selected and x.starts_at<to_at and x.ends_at>from_at;
  return jsonb_build_object('branch_id',selected,'time_zone',zone_name,'from',p_from,'to',p_to,
    'branches',branches,'staff',staff_rows,'shifts',shifts,
    'limitations',jsonb_build_array('roster_is_owner_scheduled_not_proof_of_attendance','attendance_is_recorded_clock_events_only'));
end $$;
revoke all on function private.owner_hr_shift_context(uuid,date,date) from public,anon,authenticated,service_role;
grant execute on function private.owner_hr_shift_context(uuid,date,date) to authenticated;
create function public.get_owner_hr_shift_context(p_branch uuid,p_from date,p_to date)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_hr_shift_context(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_hr_shift_context(uuid,date,date) from public,anon,service_role;
grant execute on function public.get_owner_hr_shift_context(uuid,date,date) to authenticated;

create function private.owner_schedule_hr_shift(p_request uuid,p_branch uuid,p_staff uuid,p_start_local timestamp,p_end_local timestamp,p_reason text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); zone_name text; result jsonb; v_shift_id uuid; shift_start timestamptz; shift_end timestamptz;
begin
  if actor is null or p_request is null or p_branch is null or p_staff is null or p_start_local is null or p_end_local is null
     or p_end_local<=p_start_local or p_end_local>p_start_local+interval '12 hours'
     or length(trim(coalesce(p_reason,''))) not between 3 and 500
     or not coalesce(private.has_live_invoice_session(),false)
     or private.active_staff_role() is distinct from 'owner'
     or not coalesce(private.can_access_branch(p_branch),false) then
    raise exception 'Owner branch shift input is invalid' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('owner-hr-shift:'||p_request::text,0));
  select time_zone into zone_name from public.business_branches where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='22023'; end if;
  shift_start:=p_start_local at time zone zone_name; shift_end:=p_end_local at time zone zone_name;
  select to_jsonb(x) into result from private.hr_staff_shifts x where request_id=p_request;
  if result is not null then
    if result->>'branch_id'<>p_branch::text or result->>'staff_id'<>p_staff::text
      or (result->>'starts_at')::timestamptz<>shift_start or (result->>'ends_at')::timestamptz<>shift_end
      or result->>'reason'<>trim(p_reason) then raise exception 'Shift request identity mismatch' using errcode='22023'; end if;
    return result;
  end if;
  if shift_start<=clock_timestamp()
    or shift_start>((((clock_timestamp() at time zone zone_name)::date+90)::timestamp) at time zone zone_name) then
    raise exception 'Future shift within 90 days is required' using errcode='22023';
  end if;
  if not exists(select 1 from public.staff_profiles s join public.staff_branch_access a on a.user_id=s.user_id
    where s.user_id=p_staff and s.is_active and a.branch_id=p_branch) then
    raise exception 'Active staff member in selected branch required' using errcode='42501';
  end if;
  if exists(select 1 from private.hr_leave l where l.staff_id=p_staff and l.status='approved'
    and l.from_date<=(shift_end at time zone zone_name)::date and l.to_date>=(shift_start at time zone zone_name)::date) then
    raise exception 'Approved leave overlaps the scheduled shift' using errcode='22023';
  end if;
  if exists(select 1 from private.hr_staff_shifts x where x.staff_id=p_staff and x.branch_id=p_branch and x.status='scheduled'
    and tstzrange(x.starts_at,x.ends_at,'[)') && tstzrange(shift_start,shift_end,'[)')) then
    raise exception 'Staff shifts cannot overlap' using errcode='23P01';
  end if;
  insert into private.hr_staff_shifts(request_id,branch_id,staff_id,starts_at,ends_at,reason,created_by)
    values(p_request,p_branch,p_staff,shift_start,shift_end,trim(p_reason),actor)
    returning hr_staff_shifts.shift_id into v_shift_id;
  select to_jsonb(x) into result from private.hr_staff_shifts x where x.shift_id=v_shift_id;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(actor::text,actor,'schedule_staff_shift','hr_staff_shifts',v_shift_id::text,p_branch,trim(p_reason),result);
  return result;
end $$;
revoke all on function private.owner_schedule_hr_shift(uuid,uuid,uuid,timestamp,timestamp,text) from public,anon,authenticated,service_role;
grant execute on function private.owner_schedule_hr_shift(uuid,uuid,uuid,timestamp,timestamp,text) to authenticated;
create function public.schedule_owner_staff_shift(p_request uuid,p_branch uuid,p_staff uuid,p_start_local timestamp,p_end_local timestamp,p_reason text)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.owner_schedule_hr_shift(p_request,p_branch,p_staff,p_start_local,p_end_local,p_reason)
$$;
revoke all on function public.schedule_owner_staff_shift(uuid,uuid,uuid,timestamp,timestamp,text) from public,anon,service_role;
grant execute on function public.schedule_owner_staff_shift(uuid,uuid,uuid,timestamp,timestamp,text) to authenticated;

create function private.owner_cancel_hr_shift(p_request uuid,p_shift uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); item private.hr_staff_shifts%rowtype; result jsonb;
begin
  if actor is null or p_request is null or p_shift is null or length(trim(coalesce(p_reason,''))) not between 3 and 500
    or not coalesce(private.has_live_invoice_session(),false) or private.active_staff_role() is distinct from 'owner' then
    raise exception 'Owner shift cancellation access is invalid' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('owner-hr-shift-cancel:'||p_request::text,0));
  select * into item from private.hr_staff_shifts where shift_id=p_shift for update;
  if not found or not coalesce(private.can_access_branch(item.branch_id),false) then raise exception 'Shift not found in an accessible branch' using errcode='42501'; end if;
  if item.cancel_request is not null then
    if item.cancel_request<>p_request or item.cancel_reason<>trim(p_reason) then raise exception 'Shift cancellation retry mismatch' using errcode='22023'; end if;
    return to_jsonb(item);
  end if;
  if item.status<>'scheduled' or item.starts_at<=clock_timestamp() then raise exception 'Only future scheduled shifts can be cancelled' using errcode='55000'; end if;
  update private.hr_staff_shifts set status='cancelled',cancelled_by=actor,cancelled_at=clock_timestamp(),cancel_request=p_request,cancel_reason=trim(p_reason)
    where shift_id=p_shift returning to_jsonb(hr_staff_shifts.*) into result;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,before_data,after_data)
    values(actor::text,actor,'cancel_staff_shift','hr_staff_shifts',p_shift::text,item.branch_id,trim(p_reason),to_jsonb(item),result);
  return result;
end $$;
revoke all on function private.owner_cancel_hr_shift(uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function private.owner_cancel_hr_shift(uuid,uuid,text) to authenticated;
create function public.cancel_owner_staff_shift(p_request uuid,p_shift uuid,p_reason text)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.owner_cancel_hr_shift(p_request,p_shift,p_reason)
$$;
revoke all on function public.cancel_owner_staff_shift(uuid,uuid,text) from public,anon,service_role;
grant execute on function public.cancel_owner_staff_shift(uuid,uuid,text) to authenticated;

-- Replace demand-only review with a comparison against scheduled roster for
-- future windows and recorded clock attendance for current/past windows.
create or replace function private.owner_staffing_demand_recommendations(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare v_total bigint; v_peak_required integer:=0; v_peak_assigned integer:=0;
  v_peak_available integer:=0; v_peak_scheduled integer:=0; v_peak_attendance integer:=0;
  v_shortage bigint:=0; v_surplus bigint:=0; v_windows jsonb; v_timezone text;
begin
  if auth.uid() is null or not coalesce(private.has_live_invoice_session(),false)
     or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>31
     or not coalesce(private.can_access_branch(p_branch),false) then
    raise exception 'Owner staffing recommendation access or period is invalid' using errcode='42501';
  end if;
  select time_zone into v_timezone from public.business_branches where branch_id=p_branch and is_active;
  if v_timezone is null then raise exception 'Active branch required' using errcode='22023'; end if;
  with booked as materialized (
    select b.id,((b.booking_date+b.booking_time) at time zone v_timezone) start_at,
      ((b.booking_date+b.booking_time) at time zone v_timezone)+make_interval(mins=>b.duration_minutes) end_at,
      greatest(1,coalesce(c.staffing_units,1)) required,
      coalesce(b.assigned_staff_ids,'{}'::uuid[]) assigned
    from public.bookings b left join public.business_catalog_items c
      on c.item_id=b.catalog_item_id and c.branch_id=b.branch_id and c.item_type='service'
    where b.branch_id=p_branch and b.booking_date between p_from and p_to
      and b.status not in('cancelled','completed')
  ), sample_points as (
    select distinct start_at point from booked
  ), demand as (
    select p.point,
      coalesce((select sum(x.required) from booked x where x.start_at<=p.point and x.end_at>p.point),0)::integer required,
      coalesce((select count(distinct staff_id) from booked x cross join lateral unnest(x.assigned) staff_id
        where x.start_at<=p.point and x.end_at>p.point),0)::integer assigned,
      coalesce((select count(distinct x.staff_id) from private.hr_staff_shifts x
        where x.branch_id=p_branch and x.status='scheduled' and x.starts_at<=p.point and x.ends_at>p.point),0)::integer scheduled,
      coalesce((select count(distinct a.staff_id) from private.hr_attendance a
        join public.staff_branch_access ba on ba.user_id=a.staff_id and ba.branch_id=p_branch
        where a.clock_in<=p.point and (a.clock_out is null or a.clock_out>p.point)),0)::integer attended
    from sample_points p
  ), coverage as (
    select d.*,case when d.point>clock_timestamp() then d.scheduled else d.attended end::integer available,
      case when d.point>clock_timestamp() then 'scheduled_roster' else 'clocked_attendance' end basis
    from demand d
  )
  select (select count(*) from booked),coalesce(max(required),0),coalesce(max(assigned),0),
    coalesce(max(available),0),coalesce(max(scheduled),0),coalesce(max(attended),0),
    count(*) filter(where required>available),count(*) filter(where available>required),
    coalesce(jsonb_agg(jsonb_build_object('at',point at time zone v_timezone,
      'coverage_basis',basis,'required_workers',required,'assigned_workers',assigned,
      'scheduled_workers',scheduled,'attendance_workers',attended,'available_workers',available,
      'gap',required-available) order by point) filter(where required<>available),'[]'::jsonb)
  into v_total,v_peak_required,v_peak_assigned,v_peak_available,v_peak_scheduled,
    v_peak_attendance,v_shortage,v_surplus,v_windows from coverage;
  if v_total>10000 then raise exception 'Staffing review period is too large' using errcode='22023'; end if;
  return jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch','from',p_from,'to',p_to,
    'timezone',v_timezone,'booking_count',v_total,'peak_required_workers',v_peak_required,
    'peak_assigned_workers',v_peak_assigned,'peak_available_workers',v_peak_available,
    'peak_scheduled_workers',v_peak_scheduled,'peak_attendance_workers',v_peak_attendance,
    'shortage_windows',v_shortage,'surplus_windows',v_surplus,
    'review_windows',(select coalesce(jsonb_agg(x.value),'[]'::jsonb) from (select value from jsonb_array_elements(v_windows) value limit 24) x),
    'limitations',jsonb_build_array('required_workers_are_sum_of_branch_service_staffing_settings_at_concurrent_booking_starts',
      'future_coverage_uses_owner_scheduled_branch_shifts_and_does_not_prove_future_attendance',
      'current_and_past_coverage_uses_recorded_clock_attendance_and_may_miss_unrecorded_clock_events',
      'assigned_booking_workers_are_reported_separately_and_are_not_treated_as_attendance',
      'surplus_is_an_indicator_at_booking_start_points_only_not_a_recommendation_to_reduce_staff'));
end $$;
revoke all on function private.owner_staffing_demand_recommendations(uuid,date,date) from public,anon,authenticated,service_role;
create or replace function private.owner_staffing_demand_recommendations_live(p_branch uuid,p_from date,p_to date)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.owner_staffing_demand_recommendations(p_branch,p_from,p_to)
$$;
revoke all on function private.owner_staffing_demand_recommendations_live(uuid,date,date) from public,anon,service_role;
grant execute on function private.owner_staffing_demand_recommendations_live(uuid,date,date) to authenticated;

notify pgrst,'reload schema';
commit;
