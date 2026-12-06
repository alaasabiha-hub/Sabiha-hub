begin;

-- An employee cannot be scheduled in two branches during overlapping instants.
create or replace function private.owner_schedule_hr_shift(p_request uuid,p_branch uuid,p_staff uuid,p_start_local timestamp,p_end_local timestamp,p_reason text)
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
  -- Serialize all branch schedules for this employee and reject double-booking.
  perform pg_advisory_xact_lock(hashtextextended('owner-hr-staff:'||p_staff::text,0));
  if exists(select 1 from private.hr_staff_shifts x where x.staff_id=p_staff and x.status='scheduled'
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
notify pgrst,'reload schema';
commit;
