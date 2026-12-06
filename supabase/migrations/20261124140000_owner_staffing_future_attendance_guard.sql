begin;

-- Never project an open/current attendance record into a future booking window.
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
      case when p.point<=clock_timestamp() then
        coalesce((select count(distinct a.staff_id) from private.hr_attendance a
          join public.staff_branch_access ba on ba.user_id=a.staff_id and ba.branch_id=p_branch
          where a.clock_in<=p.point and (a.clock_out is null or a.clock_out>p.point)),0)::integer
      else 0 end attended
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
notify pgrst,'reload schema';
commit;
