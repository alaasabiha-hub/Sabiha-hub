begin;

-- Owner-controlled branch resource downtime blocks. All entered times are
-- branch-local and snapshot the branch timezone at creation.
create table private.service_resource_maintenance_blocks (
  block_id uuid primary key,
  create_request_id uuid not null unique,
  branch_id uuid not null references public.business_branches(branch_id),
  resource_key text not null check(resource_key in('wash','polish')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  branch_time_zone text not null,
  reason text not null check(length(trim(reason)) between 5 and 300),
  created_by uuid not null references public.staff_profiles(user_id),
  created_at timestamptz not null default clock_timestamp(),
  cancelled_at timestamptz,
  cancelled_by uuid references public.staff_profiles(user_id),
  cancel_request_id uuid unique,
  cancel_reason text,
  check(ends_at>starts_at),
  check((cancelled_at is null and cancelled_by is null and cancel_request_id is null and cancel_reason is null)
    or (cancelled_at is not null and cancelled_by is not null and cancel_request_id is not null and length(trim(cancel_reason)) between 5 and 300))
);
create index service_resource_maintenance_overlap
  on private.service_resource_maintenance_blocks(branch_id,resource_key,starts_at,ends_at)
  where cancelled_at is null;
alter table private.service_resource_maintenance_blocks enable row level security;
revoke all on private.service_resource_maintenance_blocks from public,anon,authenticated,service_role;
create trigger immutable_maintenance_creation
  before delete on private.service_resource_maintenance_blocks
  for each row execute function private.immutable_loyalty_policy();
create function private.guard_resource_maintenance_update() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
begin
  if row(new.block_id,new.create_request_id,new.branch_id,new.resource_key,new.starts_at,new.ends_at,new.branch_time_zone,new.reason,new.created_by,new.created_at)
     is distinct from row(old.block_id,old.create_request_id,old.branch_id,old.resource_key,old.starts_at,old.ends_at,old.branch_time_zone,old.reason,old.created_by,old.created_at)
     or old.cancelled_at is not null
     or new.cancelled_at is null or new.cancelled_by is null or new.cancel_request_id is null
     or length(trim(coalesce(new.cancel_reason,''))) not between 5 and 300 then
    raise exception 'Maintenance history is immutable; only one reasoned cancellation is allowed' using errcode='55000';
  end if;
  return new;
end $$;
revoke all on function private.guard_resource_maintenance_update() from public,anon,authenticated,service_role;
create trigger guard_resource_maintenance_update before update on private.service_resource_maintenance_blocks
  for each row execute function private.guard_resource_maintenance_update();

create function private.resource_maintenance_overlap(p_branch uuid,p_resource text,p_from timestamptz,p_to timestamptz)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select exists(select 1 from private.service_resource_maintenance_blocks m
    where m.branch_id=p_branch and m.resource_key=p_resource and m.cancelled_at is null
      and m.starts_at<p_to and m.ends_at>p_from)
$$;
revoke all on function private.resource_maintenance_overlap(uuid,text,timestamptz,timestamptz) from public,anon,authenticated,service_role;

create function private.create_service_resource_maintenance(
  p_request uuid,p_branch uuid,p_resource text,p_local_start timestamp,p_local_end timestamp,p_reason text
) returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare zone_name text; starts timestamptz; ends timestamptz; day_from date; day_to date; d date;
  existing private.service_resource_maintenance_blocks%rowtype; block uuid;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner'
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Owner branch access required' using errcode='42501';
  end if;
  if p_request is null or p_resource not in('wash','polish') or p_local_start is null or p_local_end is null
     or p_local_end<=p_local_start or p_local_end-p_local_start>interval '30 days'
     or length(trim(coalesce(p_reason,''))) not between 5 and 300 then
    raise exception 'Valid branch-local resource interval and reason required' using errcode='22023';
  end if;
  select b.time_zone into zone_name from public.business_branches b
    join public.business_branch_resources r using(branch_id)
    where b.branch_id=p_branch and b.is_active and r.resource_key=p_resource;
  if zone_name is null then raise exception 'Active branch resource required' using errcode='22023'; end if;
  starts:=p_local_start at time zone zone_name; ends:=p_local_end at time zone zone_name;
  day_from:=(starts at time zone zone_name)::date; day_to:=((ends-interval '1 microsecond') at time zone zone_name)::date;
  perform private.lock_service_resource_days(p_branch,p_resource,array(select generate_series(day_from,day_to,interval '1 day')::date));
  perform pg_advisory_xact_lock(hashtextextended(p_request::text,0));
  select * into existing from private.service_resource_maintenance_blocks where create_request_id=p_request for update;
  if found then
    if existing.branch_id<>p_branch or existing.resource_key<>p_resource or existing.starts_at<>starts
       or existing.ends_at<>ends or existing.reason<>trim(p_reason) then raise exception 'Maintenance request already used with different details'; end if;
    return existing.block_id;
  end if;
  if exists(select 1 from private.service_resource_maintenance_blocks m where m.branch_id=p_branch and m.resource_key=p_resource
      and m.cancelled_at is null and m.starts_at<ends and m.ends_at>starts) then raise exception 'Maintenance window overlaps an existing block'; end if;
  if exists(select 1 from public.bookings b where b.branch_id=p_branch and b.resource_key=p_resource
      and b.status not in('cancelled','completed') and (b.booking_date+b.booking_time) at time zone zone_name<ends
      and (b.booking_date+b.booking_time+make_interval(mins=>b.duration_minutes)) at time zone zone_name>starts)
     or exists(select 1 from private.service_resource_spans s where s.branch_id=p_branch and s.resource_key=p_resource
      and s.ended_at is null and s.started_at<ends and s.expected_end_at>starts) then
    raise exception 'Maintenance overlaps a booking or active service; resolve it first' using errcode='55000';
  end if;
  block:=p_request;
  insert into private.service_resource_maintenance_blocks(block_id,create_request_id,branch_id,resource_key,starts_at,ends_at,branch_time_zone,reason,created_by)
    values(block,p_request,p_branch,p_resource,starts,ends,zone_name,trim(p_reason),auth.uid());
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(auth.uid()::text,auth.uid(),'resource_maintenance_block','service_resource_maintenance_blocks',block::text,p_branch,trim(p_reason),
      jsonb_build_object('resource_key',p_resource,'starts_at',starts,'ends_at',ends,'branch_time_zone',zone_name));
  return block;
end $$;
revoke all on function private.create_service_resource_maintenance(uuid,uuid,text,timestamp,timestamp,text) from public,anon;
grant execute on function private.create_service_resource_maintenance(uuid,uuid,text,timestamp,timestamp,text) to authenticated;
create function public.create_service_resource_maintenance(p_request uuid,p_branch uuid,p_resource text,p_local_start timestamp,p_local_end timestamp,p_reason text)
returns uuid language sql security invoker set search_path=pg_catalog as $$
  select private.create_service_resource_maintenance(p_request,p_branch,p_resource,p_local_start,p_local_end,p_reason)
$$;
revoke all on function public.create_service_resource_maintenance(uuid,uuid,text,timestamp,timestamp,text) from public,anon;
grant execute on function public.create_service_resource_maintenance(uuid,uuid,text,timestamp,timestamp,text) to authenticated;

create function private.cancel_service_resource_maintenance(p_request uuid,p_block uuid,p_reason text)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare m private.service_resource_maintenance_blocks%rowtype;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner' then raise exception 'Owner required' using errcode='42501'; end if;
  if p_request is null or p_block is null or length(trim(coalesce(p_reason,''))) not between 5 and 300 then raise exception 'Cancellation reason required'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request::text,0));
  select * into m from private.service_resource_maintenance_blocks where block_id=p_block for update;
  if not found or not coalesce(private.can_manage_finance_branch(m.branch_id,false),false) then raise exception 'Owner branch access required' using errcode='42501'; end if;
  if m.cancel_request_id=p_request then if m.cancel_reason<>trim(p_reason) then raise exception 'Cancellation request already used with different details'; end if; return p_block; end if;
  if m.cancel_request_id is not null then raise exception 'Maintenance block already cancelled'; end if;
  update private.service_resource_maintenance_blocks set cancelled_at=clock_timestamp(),cancelled_by=auth.uid(),cancel_request_id=p_request,cancel_reason=trim(p_reason) where block_id=p_block;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason)
    values(auth.uid()::text,auth.uid(),'resource_maintenance_cancel','service_resource_maintenance_blocks',p_block::text,m.branch_id,trim(p_reason));
  return p_block;
end $$;
revoke all on function private.cancel_service_resource_maintenance(uuid,uuid,text) from public,anon;
grant execute on function private.cancel_service_resource_maintenance(uuid,uuid,text) to authenticated;
create function public.cancel_service_resource_maintenance(p_request uuid,p_block uuid,p_reason text)
returns uuid language sql security invoker set search_path=pg_catalog as $$ select private.cancel_service_resource_maintenance(p_request,p_block,p_reason) $$;
revoke all on function public.cancel_service_resource_maintenance(uuid,uuid,text) from public,anon;
grant execute on function public.cancel_service_resource_maintenance(uuid,uuid,text) to authenticated;

create function private.service_resource_maintenance_context(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare selected uuid:=p_branch; items jsonb;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner' then raise exception 'Owner required' using errcode='42501'; end if;
  if selected is null then select branch_id into selected from public.business_branches where is_default and is_active; end if;
  if not coalesce(private.can_manage_finance_branch(selected,false),false) then raise exception 'Owner branch access required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('block_id',m.block_id,'resource_key',m.resource_key,'starts_at',m.starts_at,'ends_at',m.ends_at,
    'branch_time_zone',m.branch_time_zone,'local_start',to_char(m.starts_at at time zone m.branch_time_zone,'YYYY-MM-DD HH24:MI'),
    'local_end',to_char(m.ends_at at time zone m.branch_time_zone,'YYYY-MM-DD HH24:MI'),
    'reason',m.reason,'created_at',m.created_at,'cancelled_at',m.cancelled_at,'cancel_reason',m.cancel_reason)
    order by m.starts_at desc),'[]'::jsonb) into items
  from private.service_resource_maintenance_blocks m where m.branch_id=selected and m.starts_at>now()-interval '90 days';
  return jsonb_build_object('branch_id',selected,'blocks',items);
end $$;
revoke all on function private.service_resource_maintenance_context(uuid) from public,anon,authenticated,service_role;
grant execute on function private.service_resource_maintenance_context(uuid) to authenticated;
create function public.get_service_resource_maintenance_context(p_branch uuid default null)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$ select private.service_resource_maintenance_context(p_branch) $$;
revoke all on function public.get_service_resource_maintenance_context(uuid) from public,anon;
grant execute on function public.get_service_resource_maintenance_context(uuid) to authenticated;

create function private.reject_maintenance_booking()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare zone_name text; starts timestamptz; ends timestamptz;
begin
  if new.status in('cancelled','completed') or new.resource_key is null then return new; end if;
  select time_zone into zone_name from public.business_branches where branch_id=new.branch_id;
  if zone_name is null then raise exception 'Branch timezone required'; end if;
  starts:=(new.booking_date+new.booking_time) at time zone zone_name;
  ends:=(new.booking_date+new.booking_time+make_interval(mins=>new.duration_minutes)) at time zone zone_name;
  perform private.lock_service_resource_days(new.branch_id,new.resource_key,array(select generate_series(new.booking_date,((ends-interval '1 microsecond') at time zone zone_name)::date,interval '1 day')::date));
  if private.resource_maintenance_overlap(new.branch_id,new.resource_key,starts,ends) then raise exception 'Service resource is unavailable for maintenance'; end if;
  return new;
end $$;
revoke all on function private.reject_maintenance_booking() from public,anon,authenticated,service_role;
create trigger reject_maintenance_booking before insert or update of branch_id,booking_date,booking_time,duration_minutes,resource_key,status on public.bookings
  for each row execute function private.reject_maintenance_booking();

create or replace function private.assert_service_resource_start(p_branch uuid,p_resource text,p_from timestamptz,p_to timestamptz,p_exclude_booking uuid default null,p_exclude_walk_in uuid default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare v_facts jsonb;v_required boolean;v_zone text;
begin
  if current_setting('transaction_isolation')<>'read committed' then raise exception 'Physical admission requires READ COMMITTED' using errcode='55000'; end if;
  select inspection_required,time_zone into v_required,v_zone from public.business_branches where branch_id=p_branch and is_active and not temporarily_closed for share;
  if not found then raise exception 'Active branch required' using errcode='55000'; end if;
  if p_exclude_walk_in is not null and v_required then raise exception 'Typed inspection adapter required' using errcode='55000'; end if;
  perform private.lock_service_resource_days(p_branch,p_resource,array(select distinct d from unnest(array[(p_from at time zone v_zone)::date,(p_to at time zone v_zone)::date,(select booking_date from public.bookings where id=p_exclude_booking)]) d where d is not null));
  if private.resource_maintenance_overlap(p_branch,p_resource,p_from,p_to) then raise exception 'Service resource is unavailable for maintenance' using errcode='55000'; end if;
  v_facts:=private.service_resource_occupancy(p_branch,p_resource,p_from,p_to,p_exclude_booking,p_exclude_walk_in,true);
  if(v_facts->>'unclassified_active_count')::integer>0 or(v_facts->>'ambiguous_booking_count')::integer>0 or(v_facts->>'typed_active_missing_span_count')::integer>0 then raise exception 'Unclassified or ambiguous actual work requires management review' using errcode='55000'; end if;
  if greatest((v_facts->>'admission_peak')::integer,(v_facts->>'physical_now')::integer)>=(v_facts->>'capacity')::integer then raise exception 'Physical/planned service capacity reached' using errcode='55000'; end if;
  return v_facts;
end $$;
revoke all on function private.assert_service_resource_start(uuid,text,timestamptz,timestamptz,uuid,uuid) from public,anon,authenticated,service_role;

create or replace function private.available_booking_slots(p_branch uuid,p_service uuid,p_date date)
returns table(slot_time time) language plpgsql security definer set search_path=pg_catalog as $$
declare b public.business_branches%rowtype;c public.business_catalog_items%rowtype;h public.business_branch_hours%rowtype;e public.business_branch_exceptions%rowtype;
  v_open time;v_close time;v_capacity integer;v_start timestamp;v_end timestamp;v_count integer;start_utc timestamptz;end_utc timestamptz;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into b from public.business_branches where branch_id=p_branch and is_active and not temporarily_closed; if not found then return; end if;
  select * into c from public.business_catalog_items where item_id=p_service and branch_id=p_branch and item_type='service' and is_active and is_public; if not found then return; end if;
  select * into h from public.business_branch_hours where branch_id=p_branch and weekday=extract(dow from p_date)::integer; if not found then return; end if;
  v_open:=h.opens_at;v_close:=h.closes_at;
  select * into e from public.business_branch_exceptions where branch_id=p_branch and exception_date=p_date;
  if found then if e.is_closed then return; end if;v_open:=e.opens_at;v_close:=e.closes_at; elsif not h.is_open then return; end if;
  select capacity into v_capacity from public.business_branch_resources where branch_id=p_branch and resource_key=c.resource_key; if v_capacity is null then return; end if;
  for v_start in select generate_series(p_date+v_open,p_date+v_close-make_interval(mins=>c.duration_minutes),interval '15 minutes') loop
    if v_start at time zone b.time_zone<=now() then continue; end if; v_end:=v_start+make_interval(mins=>c.duration_minutes);
    start_utc:=v_start at time zone b.time_zone;end_utc:=v_end at time zone b.time_zone;
    if private.resource_maintenance_overlap(p_branch,c.resource_key,start_utc,end_utc) then continue; end if;
    select coalesce(max(occupied),0) into v_count from (
      select (select count(*) from public.bookings q where q.branch_id=p_branch and q.booking_date=p_date and q.resource_key=c.resource_key and q.status not in('cancelled','completed') and q.booking_date+q.booking_time<=point and q.booking_date+q.booking_time+make_interval(mins=>q.duration_minutes)>point) occupied
      from(select v_start point union select q.booking_date+q.booking_time from public.bookings q where q.branch_id=p_branch and q.booking_date=p_date and q.resource_key=c.resource_key and q.status not in('cancelled','completed') and q.booking_date+q.booking_time>v_start and q.booking_date+q.booking_time<v_end) points
    ) counts;
    if v_count<v_capacity then slot_time:=v_start::time;return next;end if;
  end loop;
end $$;
revoke all on function private.available_booking_slots(uuid,uuid,date) from public,anon;
grant execute on function private.available_booking_slots(uuid,uuid,date) to authenticated;
notify pgrst,'reload schema';
commit;
