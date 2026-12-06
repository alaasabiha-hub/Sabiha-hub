begin;

-- A single, self-scoped reader for the employee portal. It deliberately
-- returns no branch-wide roster, customer contact details, or other workers'
-- financial records. The browser cannot supply a target staff identifier.
create or replace function private.get_my_staff_dashboard()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog
set timezone = 'UTC'
as $function$
declare
  actor uuid := auth.uid();
  actor_role text := private.active_staff_role();
  profile public.staff_profiles%rowtype;
  operational_ids uuid[] := '{}'::uuid[];
  worker_ids uuid[] := '{}'::uuid[];
  cairo_now timestamp := statement_timestamp() at time zone 'Africa/Cairo';
  day_start timestamptz;
  week_start timestamptz;
  month_start timestamptz;
  work_counts jsonb;
  commissions jsonb;
  tasks jsonb;
  hr jsonb;
  review_summary jsonb;
begin
  if actor is null or actor_role not in ('employee','manager') then
    raise exception 'Active employee session required' using errcode = '42501';
  end if;
  select * into profile
    from public.staff_profiles s
   where s.user_id = actor and s.is_active and s.role = actor_role;
  if not found then
    raise exception 'Active employee profile required' using errcode = '42501';
  end if;

  select coalesce(array_agg(w.worker_id order by w.worker_id), '{}'::uuid[])
    into operational_ids
    from private.operational_workers w
   where w.linked_auth_user_id = actor and w.is_active;
  worker_ids := array_prepend(actor, operational_ids);

  day_start := (date_trunc('day', cairo_now) at time zone 'Africa/Cairo');
  week_start := (date_trunc('week', cairo_now) at time zone 'Africa/Cairo');
  month_start := (date_trunc('month', cairo_now) at time zone 'Africa/Cairo');

  with completed as (
    select distinct coalesce(o.booking_id::text, o.order_id::text) work_key,
           l.created_at completed_at
      from public.business_orders o
      join private.service_work_ledger l on l.order_id=o.order_id and l.target_kind='order' and l.next_status='completed'
     where o.order_type = 'service'
       and o.status in ('completed','delivered')
       and o.assigned_staff_ids && worker_ids
       and coalesce(private.can_access_branch(o.branch_id), false)
    union
    select distinct b.id::text, (b.booking_date + b.booking_time) at time zone 'Africa/Cairo'
      from public.bookings b
     where b.status = 'completed'
       and b.assigned_staff_ids && worker_ids
       and coalesce(private.can_access_branch(b.branch_id), false)
       and not exists (
         select 1 from public.business_orders o
          where o.booking_id = b.id and o.order_type = 'service'
       )
  )
  select jsonb_build_object(
    'today', count(distinct work_key) filter (where completed_at >= day_start),
    'week', count(distinct work_key) filter (where completed_at >= week_start),
    'month', count(distinct work_key) filter (where completed_at >= month_start),
    'as_of', statement_timestamp(),
    'time_zone', 'Africa/Cairo'
  ) into work_counts from completed;

  with earned as (
    select e.earned_at at_time, c.amount
      from private.cashier_service_earnings e
      join private.cashier_service_commissions c using (order_id, staff_id)
     where e.staff_id = actor
    union all
    select l.created_at, case when l.event_type = 'reversal' then -l.amount else l.amount end
      from private.operational_commission_ledger l
     where l.worker_id = any(operational_ids)
  )
  select jsonb_build_object(
    'today', coalesce(sum(amount) filter (where at_time >= day_start), 0),
    'week', coalesce(sum(amount) filter (where at_time >= week_start), 0),
    'month', coalesce(sum(amount) filter (where at_time >= month_start), 0),
    'currency', 'EGP'
  ) into commissions from earned;

  select jsonb_build_object(
    'bookings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', b.id, 'service_name', b.service_name, 'vehicle_type', b.vehicle_type,
        'booking_date', b.booking_date, 'booking_time', b.booking_time,
        'status', b.status, 'duration_minutes', b.duration_minutes,
        'branch_id', b.branch_id
      ) order by b.booking_date, b.booking_time, b.id)
      from public.bookings b
     where b.status in ('confirmed','in_progress')
       and b.assigned_staff_ids && worker_ids
       and coalesce(private.can_access_branch(b.branch_id), false)
    ), '[]'::jsonb),
    'orders', coalesce((
      select jsonb_agg(jsonb_build_object(
        'order_id', o.order_id, 'order_number', o.order_number,
        'service_name', o.service_name, 'vehicle_type', o.vehicle_type,
        'plate_number', o.plate_number, 'status', o.status,
        'created_at', o.created_at, 'branch_id', o.branch_id
      ) order by o.created_at desc, o.order_id)
      from public.business_orders o
     where o.status in ('received','in_progress','quality_check')
       and o.assigned_staff_ids && worker_ids
       and coalesce(private.can_access_branch(o.branch_id), false)
    ), '[]'::jsonb)
  ) into tasks;

  select jsonb_build_object(
    'employment', (select jsonb_build_object('salary',e.salary,'currency',e.currency,'starts_on',e.starts_on,'ends_on',e.ends_on)
      from private.hr_employment e where e.staff_id = actor),
    'attendance', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', a.id, 'clock_in', a.clock_in, 'clock_out', a.clock_out,
        'minutes', greatest(0, extract(epoch from (coalesce(a.clock_out, statement_timestamp()) - a.clock_in)) / 60)
      ) order by a.clock_in desc)
      from private.hr_attendance a where a.staff_id = actor and a.clock_in >= month_start
    ), '[]'::jsonb),
    'attendance_minutes_month', coalesce((
      select sum(greatest(0, extract(epoch from (coalesce(a.clock_out, statement_timestamp()) - a.clock_in)) / 60))
        from private.hr_attendance a where a.staff_id = actor and a.clock_in >= month_start
    ), 0),
    'adjustments_month', coalesce((
      select jsonb_agg(jsonb_build_object('kind', a.kind, 'amount', a.amount, 'on_date', a.on_date, 'reason', a.reason)
                       order by a.on_date desc, a.id)
        from private.hr_adjustment a where a.staff_id = actor and a.on_date >= month_start::date
    ), '[]'::jsonb),
    'payroll', coalesce((
      select jsonb_agg(jsonb_build_object(
        'payroll_id', p.id, 'from_date', p.from_date, 'to_date', p.to_date,
        'approved_net', coalesce((p.snapshot->>'net')::numeric, 0),
        'paid', coalesce((select sum(x.amount) from private.owner_payroll_payouts x where x.payroll_id = p.id and x.staff_id = actor), 0),
        'remaining', greatest(coalesce((p.snapshot->>'net')::numeric, 0) -
                    coalesce((select sum(x.amount) from private.owner_payroll_payouts x where x.payroll_id = p.id and x.staff_id = actor), 0), 0)
      ) order by p.from_date desc, p.id)
      from private.hr_payroll p where p.staff_id = actor
    ), '[]'::jsonb),
    'scheduled_shifts', coalesce((
      select jsonb_agg(jsonb_build_object('shift_id', s.shift_id, 'branch_id', s.branch_id,
        'starts_at', s.starts_at, 'ends_at', s.ends_at, 'status', s.status)
        order by s.starts_at)
        from private.hr_staff_shifts s
       where s.staff_id = actor and s.status = 'scheduled'
         and s.starts_at < statement_timestamp() + interval '45 days'
         and coalesce(private.can_access_branch(s.branch_id), false)
    ), '[]'::jsonb)
  ) into hr;

  select jsonb_build_object(
    'count', count(*), 'average_stars', round(avg(r.stars)::numeric, 2),
    'recent_stars', coalesce((select jsonb_agg(x.stars order by x.created_at desc)
      from (select r2.stars, r2.created_at from public.employee_service_reviews r2
        where r2.employee_id = any(worker_ids)
          and coalesce(private.can_access_branch(r2.branch_id), false)
        order by r2.created_at desc limit 5) x), '[]'::jsonb)
  ) into review_summary
    from public.employee_service_reviews r
   where r.employee_id = any(worker_ids)
     and coalesce(private.can_access_branch(r.branch_id), false);

  return jsonb_build_object(
    'profile', jsonb_build_object('user_id', actor, 'full_name', profile.full_name,
      'role', profile.role, 'permissions', jsonb_build_object(
        'cashier', coalesce((profile.permissions->>'cashier')::boolean,false),
        'manager_discount_approval', coalesce((profile.permissions->>'manager_discount_approval')::boolean,false),
        'booking_management', coalesce((profile.permissions->>'booking_management')::boolean,false)
      )),
    'work_counts', coalesce(work_counts, '{}'::jsonb),
    'commissions', coalesce(commissions, '{}'::jsonb),
    'tasks', coalesce(tasks, '{}'::jsonb),
    'hr', coalesce(hr, '{}'::jsonb),
    'reviews', coalesce(review_summary, jsonb_build_object('count', 0, 'average_stars', null, 'recent_stars', '[]'::jsonb)),
    'scope', 'self_only', 'as_of', statement_timestamp(), 'time_zone', 'Africa/Cairo'
  );
end
$function$;
revoke all on function private.get_my_staff_dashboard() from public, anon, authenticated, service_role;
grant execute on function private.get_my_staff_dashboard() to authenticated;

create or replace function public.get_my_staff_dashboard()
returns jsonb
language sql
stable
security invoker
set search_path = pg_catalog
as $function$
  select private.get_my_staff_dashboard()
$function$;
revoke all on function public.get_my_staff_dashboard() from public, anon, service_role;
grant execute on function public.get_my_staff_dashboard() to authenticated;

-- Managers receive branch-level booking administration only when the owner
-- explicitly grants booking_management. Otherwise every work reader and
-- transition is limited to the current employee's assigned services.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d := pg_get_functiondef('private.staff_admin_apply(uuid,text,jsonb)'::regprocedure);
  old_fragment := $old$x.key not in ('cashier','cancel','financial_reports','inventory','invoice_discount','manage_expenses','manager_discount_approval','refunds','vip_reception')$old$;
  new_fragment := $new$x.key not in ('booking_management','cashier','cancel','financial_reports','inventory','invoice_discount','manage_expenses','manager_discount_approval','refunds','vip_reception')$new$;
  if position(old_fragment in d)=0 then raise exception 'Employee permission allowlist changed; review migration'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

do $$
declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('public.guard_staff_assignment()'::regprocedure);
  old_fragment:=$old$and coalesce(private.active_staff_role(), '') not in ('owner', 'manager')$old$;
  new_fragment:=$new$and not (coalesce(private.active_staff_role(), '')='owner' or
       (coalesce(private.active_staff_role(), '')='manager' and exists(
         select 1 from public.staff_profiles manager
          where manager.user_id=auth.uid() and manager.is_active
            and manager.permissions->>'booking_management'='true')))$new$;
  if position(old_fragment in d)=0 then raise exception 'Assignment guard changed; review manager authorization'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

create or replace function private.get_staff_operations() returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  v_actor uuid := auth.uid();
  v_role text := private.active_staff_role();
  v_manage boolean := false;
  v_permissions jsonb := '{}'::jsonb;
  v_bookings jsonb;
  v_orders jsonb;
  v_staff jsonb := '[]'::jsonb;
begin
  if v_actor is null or v_role not in ('owner','manager','employee') then
    raise exception 'Active scoped service staff required' using errcode='42501';
  end if;
  select s.permissions into strict v_permissions
    from public.staff_profiles s where s.user_id=v_actor and s.is_active;
  v_manage := v_role='owner' or (v_role='manager' and coalesce((v_permissions->>'booking_management')::boolean,false));

  select coalesce(jsonb_agg(x.item order by x.service_day,x.at_time,x.id),'[]'::jsonb)
    into v_bookings from (
      select b.id,b.booking_date service_day,b.booking_time at_time,
        jsonb_build_object('id',b.id,'service_name',b.service_name,'vehicle_type',b.vehicle_type,
          'booking_date',b.booking_date,'booking_time',b.booking_time,'status',b.status,
          'notes',case when v_manage then b.notes else null end,'quoted_price',case when v_manage then b.quoted_price else null end,
          'assigned_staff_ids',case when v_manage then b.assigned_staff_ids else null end,
          'customers',case when v_manage then jsonb_build_object('full_name',c.full_name,'phone',c.phone) else null end) item
        from public.bookings b left join public.customers c on c.id=b.customer_id
       where coalesce(private.can_access_branch(b.branch_id),false)
         and ((v_manage) or (b.status in ('confirmed','in_progress') and v_actor=any(b.assigned_staff_ids)))
       order by b.booking_date,b.booking_time,b.id limit 1000
    ) x;

  select coalesce(jsonb_agg(x.item order by x.created_at desc,x.order_id),'[]'::jsonb)
    into v_orders from (
      select o.order_id,o.created_at,jsonb_build_object('order_id',o.order_id,'order_number',o.order_number,
        'service_name',o.service_name,'vehicle_type',o.vehicle_type,'plate_number',o.plate_number,
        'status',o.status,'order_type',o.order_type,'notes',case when v_manage then o.notes else null end,
        'created_at',o.created_at,'assigned_staff_ids',case when v_manage then o.assigned_staff_ids else null end) item
        from public.business_orders o
       where coalesce(private.can_access_branch(o.branch_id),false)
         and ((v_manage and o.created_by is distinct from 'customer_booking')
           or (not v_manage and o.order_type='service' and o.status in ('received','in_progress','quality_check')
             and (v_actor=any(o.assigned_staff_ids) or exists(
               select 1 from public.bookings b where b.id=o.booking_id and b.branch_id=o.branch_id
                 and v_actor=any(b.assigned_staff_ids)
                 and (select count(*) from public.business_orders p where p.booking_id=b.id and p.order_type='service')=1))))
       order by o.created_at desc,o.order_id limit 100
    ) x;

  if v_manage then
    select coalesce(jsonb_agg(x.item order by x.full_name,x.user_id),'[]'::jsonb) into v_staff
      from (select s.user_id,s.full_name,jsonb_build_object('user_id',s.user_id,'full_name',s.full_name,'role',s.role) item
              from public.staff_profiles s
             where s.is_active and (v_role='owner' or exists(
               select 1 from public.staff_branch_access a where a.user_id=s.user_id and private.can_access_branch(a.branch_id)))
             order by s.full_name,s.user_id limit 1000) x;
  end if;
  return jsonb_build_object('role',v_role,'permissions',jsonb_build_object(
      'booking_management',v_manage,'cashier',coalesce((v_permissions->>'cashier')::boolean,false),
      'manager_discount_approval',coalesce((v_permissions->>'manager_discount_approval')::boolean,false)),
    'bookings',v_bookings,'orders',v_orders,'staff_directory',v_staff,
    'scope',case when v_manage then 'explicit_branch_management' else 'current_staff_assignments_only' end,
    'booking_limit',1000,'order_limit',100);
end $$;
revoke all on function private.get_staff_operations() from public,anon,service_role;
grant execute on function private.get_staff_operations() to authenticated;

create or replace function private.service_work_authorized(p_order uuid,p_next text)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select auth.uid() is not null and exists(
    select 1 from public.business_orders o
      join public.staff_profiles a on a.user_id=auth.uid() and a.is_active
      left join public.bookings b on b.id=o.booking_id
     where o.order_id=p_order and o.order_type='service'
       and coalesce(private.can_access_branch(o.branch_id),false)
       and (o.booking_id is null or (b.branch_id=o.branch_id and
            (select count(*) from public.business_orders pair where pair.booking_id=b.id and pair.order_type='service')=1))
       and (
         (p_next='delivered' and a.role='owner')
         or (p_next in ('in_progress','quality_check','completed') and (
           a.role='owner'
           or (a.role='manager' and coalesce((a.permissions->>'booking_management')::boolean,false))
           or auth.uid()=any(o.assigned_staff_ids)
           or (o.booking_id is not null and auth.uid()=any(b.assigned_staff_ids))
         ))
       )
  );
$$;
revoke all on function private.service_work_authorized(uuid,text) from public,anon,service_role;
grant execute on function private.service_work_authorized(uuid,text) to authenticated;

create or replace function private.get_service_work_context(p_order uuid default null,p_booking uuid default null)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  v_role text:=private.active_staff_role();
  v_actor uuid:=auth.uid();
  v_permissions jsonb:='{}'::jsonb;
  v_manage boolean:=false;
  v_o public.business_orders; v_b public.bookings; v_br public.business_branches;
  v_s private.offline_walk_in_subjects; v_span private.service_resource_spans;
  v_kind text; v_next text; v_n integer; v_blockers text[]:=array[]::text[];
  v_can boolean; v_ready boolean; v_resource text; v_duration integer;
  v_occupancy jsonb; v_now timestamptz:=clock_timestamp(); v_local timestamp;
  v_open time; v_close time; v_h public.business_branch_hours; v_e public.business_branch_exceptions;
  v_arrival timestamptz; v_priority text; v_plate text; v_crew jsonb; v_physical boolean; v_continuation boolean;
begin
  if v_actor is null or v_role not in ('owner','manager','employee') or num_nonnulls(p_order,p_booking)<>1 then
    raise exception 'Active scoped service staff required' using errcode='42501';
  end if;
  select s.permissions into strict v_permissions from public.staff_profiles s where s.user_id=v_actor and s.is_active;
  v_manage := v_role='owner' or (v_role='manager' and coalesce((v_permissions->>'booking_management')::boolean,false));
  if p_booking is not null then
    select * into v_b from public.bookings where id=p_booking;
    if not found or not coalesce(private.can_access_branch(v_b.branch_id),false) or
       (not v_manage and not (v_actor=any(v_b.assigned_staff_ids) or exists(
         select 1 from public.business_orders o where o.booking_id=v_b.id and o.order_type='service'
           and o.branch_id=v_b.branch_id and v_actor=any(o.assigned_staff_ids)))) then
      raise exception 'Service context unavailable' using errcode='42501';
    end if;
    select count(*) into v_n from public.business_orders where booking_id=v_b.id and order_type='service';
    if v_n=0 then return jsonb_build_object('source_kind','unpaired_booking','booking_id',v_b.id,'booking_status',v_b.status,'work_reference',coalesce(v_b.display_number,'SH-'||upper(left(replace(v_b.id::text,'-',''),8))),'canonical_work_supported',false,'legacy_unpaired_booking',true,'can_prepare',false,'blockers',jsonb_build_array('unpaired_booking_uses_existing_route')); end if;
    if v_n<>1 then raise exception 'Ambiguous actual paired service requires management review' using errcode='55000'; end if;
    select * into v_o from public.business_orders where booking_id=v_b.id and order_type='service';
  else
    select * into v_o from public.business_orders where order_id=p_order and order_type='service';
    if not found then raise exception 'Service context unavailable' using errcode='42501'; end if;
    if v_o.booking_id is not null then select * into v_b from public.bookings where id=v_o.booking_id; end if;
  end if;
  if not coalesce(private.can_access_branch(v_o.branch_id),false) or
     (not v_manage and not (v_actor=any(v_o.assigned_staff_ids) or
       (v_b.id is not null and v_b.branch_id=v_o.branch_id and v_actor=any(v_b.assigned_staff_ids)))) then
    raise exception 'Service context unavailable' using errcode='42501';
  end if;
  if v_o.booking_id is not null and (v_b.branch_id is distinct from v_o.branch_id or
     (select count(*) from public.business_orders where booking_id=v_b.id and order_type='service')<>1) then
    raise exception 'Unambiguous same-branch service required' using errcode='55000';
  end if;
  select * into strict v_br from public.business_branches where branch_id=v_o.branch_id;
  select * into v_s from private.offline_walk_in_subjects where order_id=v_o.order_id;
  v_kind:=case when v_s.order_id is not null then 'walk_in' when v_b.id is not null then 'booking' else 'legacy_order' end;
  if v_kind='walk_in' then
    v_resource:=v_s.resource_key; v_duration:=v_s.duration_minutes;
    select arrived_at,priority into v_arrival,v_priority from private.offline_walk_in_reception where order_id=v_o.order_id;
  elsif v_kind='booking' then
    v_resource:=v_b.resource_key; v_duration:=v_b.duration_minutes;
    select arrived_at,priority into v_arrival,v_priority from private.wash_reception_entries where booking_id=v_b.id and branch_id=v_o.branch_id;
  end if;
  v_plate:=v_o.plate_number;
  if v_plate is null and v_b.vehicle_id is not null then select plate_number into v_plate from public.vehicles where id=v_b.vehicle_id and customer_id=v_b.customer_id; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',s.user_id,'name',s.full_name,'active',s.is_active) order by s.full_name,s.user_id),'[]')
    into v_crew from public.staff_profiles s where s.user_id=any(v_o.assigned_staff_ids) or s.user_id=any(coalesce(v_b.assigned_staff_ids,'{}'::uuid[]));
  select * into v_span from private.service_resource_spans where walk_in_order_id=v_o.order_id or booking_id=v_b.id;
  v_physical:=((v_span.span_id is not null and v_span.ended_at is null) or v_o.status in('in_progress','quality_check') or v_b.status='in_progress');
  v_continuation:=(v_span.span_id is not null and v_span.ended_at is null) or v_b.status='in_progress';
  v_next:=case v_o.status when 'received' then 'in_progress' when 'in_progress' then 'quality_check' when 'quality_check' then 'completed' when 'completed' then 'delivered' end;
  v_ready:=to_regprocedure('public.place_service_work(uuid)') is not null and to_regclass('private.service_work_commands') is not null;
  if not v_ready then v_blockers:=array_append(v_blockers,'work_kernel_unavailable'); end if;
  if v_kind='legacy_order' then v_blockers:=array_append(v_blockers,'legacy_resource_binding_required'); end if;
  if v_kind='booking' and ((v_next='in_progress' and v_b.status not in('confirmed','in_progress')) or
     (v_next in('quality_check','completed') and v_b.status<>'in_progress') or (v_next='delivered' and v_b.status<>'completed')) then
    v_blockers:=array_append(v_blockers,'booking_state_requires_review');
  end if;
  if v_next is null then v_blockers:=array_append(v_blockers,'no_next_work_action'); end if;
  if v_next is not null and not coalesce(private.service_work_authorized(v_o.order_id,v_next),false) then v_blockers:=array_append(v_blockers,'current_work_permission_required'); end if;
  if v_resource is not null and v_duration is not null then
    begin v_occupancy:=private.service_resource_occupancy(v_o.branch_id,v_resource,v_now,v_now+make_interval(mins=>v_duration),v_b.id,case when v_kind='walk_in' then v_o.order_id end,true);
    exception when sqlstate'55000' or sqlstate'22023' then v_blockers:=array_append(v_blockers,'resource_not_configured'); end;
  end if;
  if v_next='in_progress' and not coalesce(v_continuation,false) then
    if not v_br.is_active or v_br.temporarily_closed then v_blockers:=array_append(v_blockers,'branch_closed_for_start'); end if;
    v_local:=v_now at time zone v_br.time_zone;
    if v_kind='booking' and v_b.booking_date<>v_local::date then v_blockers:=array_append(v_blockers,'booking_service_day_required'); end if;
    select * into v_h from public.business_branch_hours where branch_id=v_br.branch_id and weekday=extract(dow from v_local)::integer;
    v_open:=v_h.opens_at; v_close:=v_h.closes_at;
    select * into v_e from public.business_branch_exceptions where branch_id=v_br.branch_id and exception_date=v_local::date;
    if v_e.branch_id is not null then
      if v_e.is_closed then v_blockers:=array_append(v_blockers,'branch_closed_for_start'); end if;
      v_open:=v_e.opens_at; v_close:=v_e.closes_at;
    elsif v_h.branch_id is null or not v_h.is_open then v_blockers:=array_append(v_blockers,'service_hours_not_open'); end if;
    if v_open is null or v_close is null or v_local::time<v_open or v_local+make_interval(mins=>coalesce(v_duration,0))>v_local::date+v_close then v_blockers:=array_append(v_blockers,'service_hours_not_open'); end if;
    if v_occupancy is not null and (greatest((v_occupancy->>'admission_peak')::integer,(v_occupancy->>'physical_now')::integer)>=(v_occupancy->>'capacity')::integer or
       (v_occupancy->>'unclassified_active_count')::integer>0 or (v_occupancy->>'ambiguous_booking_count')::integer>0 or (v_occupancy->>'typed_active_missing_span_count')::integer>0) then
       v_blockers:=array_append(v_blockers,'capacity_or_resource_review_required');
    end if;
  end if;
  if v_kind='walk_in' and v_br.inspection_required and v_next in('in_progress','completed') then v_blockers:=array_append(v_blockers,'typed_inspection_adapter_required'); end if;
  if v_kind='booking' and v_br.inspection_required and v_next='completed' and (select count(distinct phase) from public.vehicle_inspections where booking_id=v_b.id and status='approved')<>2 then v_blockers:=array_append(v_blockers,'approved_before_after_inspections_required'); end if;
  if v_kind='walk_in' and v_next in('quality_check','completed') and (v_span.span_id is null or v_span.ended_at is not null) then v_blockers:=array_append(v_blockers,'actual_open_start_required'); end if;
  v_can:=v_ready and v_kind in('walk_in','booking') and cardinality(v_blockers)=0;
  return jsonb_build_object('source_kind',v_kind,'order_id',v_o.order_id,'booking_id',v_b.id,
    'branch',jsonb_build_object('id',v_br.branch_id,'name_ar',v_br.name_ar,'name_en',v_br.name_en),
    'work_reference',private.service_work_reference(v_o.order_id),
    'service',jsonb_build_object('name',v_o.service_name,'resource_key',v_resource,'duration_minutes',v_duration),
    'plate_number',v_plate,'assigned_staff',v_crew,'work_status',v_o.status,'booking_status',v_b.status,
    'arrived',v_arrival is not null,'arrived_at',v_arrival,'priority',v_priority,'vip',coalesce(v_priority='vip',false),
    'physical_open',coalesce(v_physical,false),'overrun',coalesce(v_span.ended_at is null and v_span.expected_end_at<v_now,false),
    'canonical_work_supported',v_kind in('walk_in','booking'),'legacy_unpaired_booking',false,
    'legacy_active_progress',v_kind='legacy_order' and v_o.status in('in_progress','quality_check'),
    'legacy_booking_alignment',v_kind='booking' and v_b.status='confirmed' and v_o.status in('in_progress','quality_check'),
    'next_status',v_next,'admission_is_continuation',coalesce(v_continuation,false),'can_prepare',v_can,
    'blockers',to_jsonb(v_blockers),'occupancy',v_occupancy,'occupancy_is_advisory',true,
    'active_stop_supported',false,'refund_automatic',false,'walk_in_loyalty_enabled',false,'official_tax_invoice',false);
end $$;
revoke all on function private.get_service_work_context(uuid,uuid) from public,anon,service_role;
grant execute on function private.get_service_work_context(uuid,uuid) to authenticated;

create or replace function private.list_service_work_queue(p_branch uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare v_role text:=private.active_staff_role(); v_actor uuid:=auth.uid(); v_manage boolean:=false; v_items jsonb; v_more boolean;
begin
  if v_actor is null or v_role not in('owner','manager','employee') or p_branch is null or
     not exists(select 1 from public.business_branches where branch_id=p_branch) or not coalesce(private.can_access_branch(p_branch),false) then
    raise exception 'Active scoped branch staff required' using errcode='42501';
  end if;
  select v_role='owner' or (v_role='manager' and coalesce((s.permissions->>'booking_management')::boolean,false))
    into v_manage from public.staff_profiles s where s.user_id=v_actor and s.is_active;
  with eligible as (
    select o.order_id,o.created_at,o.status,b.id booking_id,
      coalesce(wr.arrived_at,br.arrived_at) arrival,coalesce(wr.priority,br.priority) priority,
      coalesce(o.status in('in_progress','quality_check') or b.status='in_progress' or exists(
        select 1 from private.service_resource_spans s where (s.walk_in_order_id=o.order_id or s.booking_id=b.id) and s.ended_at is null),false) physical
      from public.business_orders o left join public.bookings b on b.id=o.booking_id
      left join private.offline_walk_in_reception wr on wr.order_id=o.order_id
      left join private.wash_reception_entries br on br.booking_id=b.id and br.branch_id=o.branch_id
     where o.order_type='service' and o.branch_id=p_branch and o.status in('received','in_progress','quality_check','completed')
       and (v_manage or v_actor=any(o.assigned_staff_ids) or (b.branch_id=o.branch_id and v_actor=any(b.assigned_staff_ids)))
  ), limited as (
    select * from eligible order by physical desc,(arrival is not null) desc,(priority='vip') desc nulls last,arrival nulls last,created_at,order_id limit 100
  )
  select coalesce(jsonb_agg(private.get_service_work_context(l.order_id,null) order by l.physical desc,(l.arrival is not null) desc,(l.priority='vip') desc nulls last,l.arrival nulls last,l.created_at,l.order_id),'[]'),
         (select count(*)>100 from eligible) into v_items,v_more from limited l;
  return jsonb_build_object('branch_id',p_branch,'items',v_items,'limit',100,'more_available',v_more,
    'active_stop_supported',false,'refund_automatic',false,'walk_in_loyalty_enabled',false);
end $$;
revoke all on function private.list_service_work_queue(uuid) from public,anon,service_role;
grant execute on function private.list_service_work_queue(uuid) to authenticated;

do $$
declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.enforce_shared_service_work()'::regprocedure);
  old_fragment:=$old$(new.status='delivered'and v_role not in('owner','manager'))or(new.status<>'delivered'and v_role not in('owner','manager')and not coalesce(v_assigned,false))$old$;
  new_fragment:=$new$(new.status='delivered'and v_role<>'owner')or(new.status<>'delivered'and v_role<>'owner'and not coalesce(v_assigned,false)and not(v_role='manager'and exists(select 1 from public.staff_profiles m where m.user_id=auth.uid()and m.is_active and m.permissions->>'booking_management'='true')))$new$;
  if position(old_fragment in d)=0 then raise exception 'Service work guard changed; review manager authorization before applying'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

-- Preserve the owner-only management branch; refresh PostgREST after replacing RPCs.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.employee_directory(uuid)'::regprocedure);
  -- Directory permissions are intentionally not broadened here; employees use the public directory contract.
  if d is null then raise exception 'Employee directory guard unavailable'; end if;
end $$;

notify pgrst, 'reload schema';
commit;
