begin;

-- New punches must name the branch where the employee actually starts work.
-- Historical punches retain NULL and therefore remain explicitly unallocated.
alter table private.hr_attendance
  add column if not exists branch_id uuid references public.business_branches(branch_id);
create index if not exists hr_attendance_branch_time
  on private.hr_attendance(branch_id,clock_in,clock_out);

-- Each owner edit is a full replacement snapshot and append-only event. An
-- omitted remainder stays unallocated; prior versions remain auditable.
create table private.hr_payroll_branch_allocation_overrides (
  event_id bigint generated always as identity primary key,
  request_id uuid not null unique,
  payroll_id uuid not null references private.hr_payroll(id),
  allocations jsonb not null check(jsonb_typeof(allocations)='array'),
  reason text not null check(length(trim(reason)) between 5 and 500),
  actor_id uuid not null references public.staff_profiles(user_id),
  created_at timestamptz not null default clock_timestamp()
);
create index hr_payroll_branch_allocation_latest
  on private.hr_payroll_branch_allocation_overrides(payroll_id,event_id desc);
alter table private.hr_payroll_branch_allocation_overrides enable row level security;
revoke all on private.hr_payroll_branch_allocation_overrides from public,anon,authenticated,service_role;
create trigger immutable_hr_payroll_branch_allocation
  before update or delete on private.hr_payroll_branch_allocation_overrides
  for each row execute function private.hr_immutable();

create function private.hr_payroll_branch_allocation(
  p_staff uuid,p_from date,p_to date,p_base numeric,p_adjustments numeric,p_total_minutes numeric
) returns jsonb language sql stable security invoker set search_path=pg_catalog set timezone='UTC' as $$
  with by_branch as (
    select branch_id,sum(extract(epoch from(clock_out-clock_in))/60)::numeric minutes
    from private.hr_attendance
    where staff_id=p_staff and clock_out is not null
      and clock_in>=p_from::timestamptz and clock_in<(p_to+1)::timestamptz
      and clock_out<=(p_to+1)::timestamptz
    group by branch_id
  ), allocated as (
    select branch_id,minutes,
      case when p_total_minutes>0 then round(p_base*minutes/p_total_minutes,2) else 0 end base_amount,
      case when p_total_minutes>0 then round(p_adjustments*minutes/p_total_minutes,2) else 0 end adjustment_amount
    from by_branch where branch_id is not null
  )
  select jsonb_build_object(
    'rows',coalesce((select jsonb_agg(jsonb_build_object(
      'branch_id',branch_id,
      'branch_name_ar',(select b.name_ar from public.business_branches b where b.branch_id=allocated.branch_id),
      'branch_name_en',(select b.name_en from public.business_branches b where b.branch_id=allocated.branch_id),
      'actual_minutes',minutes,'base_amount',base_amount,'adjustment_amount',adjustment_amount) order by branch_id)
      from allocated),'[]'::jsonb),
    'total_minutes',coalesce(p_total_minutes,0),
    'unallocated_minutes',greatest(coalesce(p_total_minutes,0)-coalesce((select sum(minutes) from allocated),0),0),
    'unallocated_base',greatest(coalesce(p_base,0)-coalesce((select sum(base_amount) from allocated),0),0),
    'unallocated_adjustments',coalesce(p_adjustments,0)-coalesce((select sum(adjustment_amount) from allocated),0)
  )
$$;
revoke all on function private.hr_payroll_branch_allocation(uuid,date,date,numeric,numeric,numeric)
  from public,anon,authenticated,service_role;

create function private.hr_payroll_latest_allocation_override(p_payroll uuid)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select jsonb_build_object('allocations',e.allocations,'reason',e.reason,
    'recorded_by',e.actor_id,'recorded_at',e.created_at,'event_id',e.event_id)
  from private.hr_payroll_branch_allocation_overrides e
  where e.payroll_id=p_payroll order by e.event_id desc limit 1
$$;
revoke all on function private.hr_payroll_latest_allocation_override(uuid)
  from public,anon,authenticated,service_role;

create function private.record_owner_payroll_branch_allocation(
  p_request uuid,p_payroll uuid,p_allocations jsonb,p_reason text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); p private.hr_payroll; prior private.hr_payroll_branch_allocation_overrides;
  total numeric; payload jsonb; result jsonb; branch uuid; amount numeric; before_allocation jsonb;
begin
  if actor is null or private.active_staff_role()<>'owner' or p_request is null or p_payroll is null
     or jsonb_typeof(p_allocations) is distinct from 'array'
     or jsonb_array_length(p_allocations)=0
     or length(trim(coalesce(p_reason,''))) not between 5 and 500 then
    raise exception 'Owner, non-empty allocation and reason required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('payroll-branch-allocation:'||p_payroll::text,0));
  select * into p from private.hr_payroll where id=p_payroll for update;
  if p.id is null then raise exception 'Approved payroll snapshot required'; end if;
  if p.snapshot->>'base_earned' is null or (p.snapshot->>'base_earned')::numeric<0
     or (p.snapshot->>'base_earned')::numeric::text in('NaN','Infinity','-Infinity') then
    raise exception 'Finite approved base salary snapshot required';
  end if;
  select coalesce(sum((x->>'amount')::numeric),0) into total
    from jsonb_array_elements(p_allocations) x;
  if total<0 or total>(p.snapshot->>'base_earned')::numeric then
    raise exception 'Branch allocation cannot exceed approved base salary';
  end if;
  if exists(select 1 from jsonb_array_elements(p_allocations) x
     where jsonb_typeof(x) is distinct from 'object'
       or (select count(*) from jsonb_object_keys(x))<>2
       or not(x?'branch_id' and x?'amount')
       or jsonb_typeof(x->'branch_id') is distinct from 'string'
       or jsonb_typeof(x->'amount') is distinct from 'number'
       or (x->>'amount')::numeric<0
       or (x->>'amount')::numeric::text in('NaN','Infinity','-Infinity')) then
    raise exception 'Allocation rows require a branch and finite non-negative amount';
  end if;
  if (select count(*) from jsonb_array_elements(p_allocations) x)
     <> (select count(distinct x->>'branch_id') from jsonb_array_elements(p_allocations) x) then
    raise exception 'Each branch may appear once';
  end if;
  for branch,amount in select (x->>'branch_id')::uuid,(x->>'amount')::numeric
    from jsonb_array_elements(p_allocations) x loop
    if amount>0 and (not exists(select 1 from public.business_branches b
       where b.branch_id=branch and b.is_active)
       or not coalesce(private.can_manage_finance_branch(branch,true),false)) then
      raise exception 'Owner finance write access to every allocated branch is required' using errcode='42501';
    end if;
  end loop;
  before_allocation:=private.hr_payroll_latest_allocation_override(p_payroll);
  payload:=jsonb_build_object('allocations',p_allocations,'reason',trim(p_reason));
  select * into prior from private.hr_payroll_branch_allocation_overrides where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.payroll_id<>p_payroll
       or jsonb_build_object('allocations',prior.allocations,'reason',prior.reason)<>payload then
      raise exception 'Allocation request id already used with different details';
    end if;
    return jsonb_build_object('payroll_id',prior.payroll_id,'allocations',prior.allocations,
      'reason',prior.reason,'recorded_at',prior.created_at,'idempotent_replay',true);
  end if;
  insert into private.hr_payroll_branch_allocation_overrides(request_id,payroll_id,allocations,reason,actor_id)
    values(p_request,p_payroll,p_allocations,trim(p_reason),actor);
  result:=jsonb_build_object('payroll_id',p_payroll,'allocations',p_allocations,'reason',trim(p_reason),
    'unallocated_amount',greatest((p.snapshot->>'base_earned')::numeric-total,0));
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data)
  values(actor::text,actor,'owner_payroll_branch_allocation_saved','hr_payroll',p_payroll::text,
    null,before_allocation,
    result||jsonb_build_object('request_id',p_request,'actor_id',actor,'recorded_at',clock_timestamp()));
  return result;
end $$;
revoke all on function private.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)
  from public,anon,authenticated,service_role;
create function public.record_owner_payroll_branch_allocation(
  p_request uuid,p_payroll uuid,p_allocations jsonb,p_reason text
) returns jsonb language sql security definer set search_path=pg_catalog as $$
  select private.record_owner_payroll_branch_allocation(p_request,p_payroll,p_allocations,p_reason)
$$;
revoke all on function public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text) from public,anon;
grant execute on function public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text) to authenticated;

-- Add the service branch to each commission line, preserving frozen amounts.
create or replace function private.cashier_payroll_commission_lines(
  p_staff uuid,p_from timestamptz,p_to timestamptz
) returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select coalesce((select jsonb_agg(jsonb_build_object(
    'invoice_id',w.invoice_id,'order_id',c.order_id,'branch_id',w.branch_id,
    'before_discount',c.base_before_discount_exact,'tax_excluded',true,
    'rate_percent',case when c.service_policy_snapshot is null then c.rate_percent end,
    'service_policy_version',c.service_policy_snapshot->'version',
    'allocation_share_percent',(select x->'share_percent' from jsonb_array_elements(c.service_policy_snapshot->'allocations') x
      where(x->>'staff_id')::uuid=c.staff_id),'assigned_count',c.assigned_count,
    'commission',c.amount,'earned_at',x.earned_at,
    'model',case when c.service_policy_snapshot is null then 'cashier_frozen_lines' else 'owner_service_policy' end)
    order by x.earned_at,c.order_id)
    from private.cashier_service_earnings x
    join private.cashier_service_commissions c using(order_id,staff_id)
    join private.cashier_service_worklines w using(order_id)
    where c.staff_id=p_staff and x.earned_at>=p_from and x.earned_at<p_to),'[]'::jsonb)
$$;
revoke all on function private.cashier_payroll_commission_lines(uuid,timestamptz,timestamptz)
  from public,anon,authenticated,service_role;

-- Extend the canonical HR reader/workflow without rewriting its established
-- auth, payroll lock, idempotency, assignment, or immutable-snapshot checks.
do $$
declare definition text; old_fragment text; new_fragment text;
begin
  definition:=pg_get_functiondef('private.hr_execute(text,jsonb)'::regprocedure);
  old_fragment:=$old$'staff',case when r='owner' then (select coalesce(jsonb_agg(jsonb_build_object('user_id',user_id,'full_name',full_name)),'[]') from public.staff_profiles where is_active) else '[]'::jsonb end,$old$;
  new_fragment:=$new$'staff',case when r='owner' then (select coalesce(jsonb_agg(jsonb_build_object('user_id',user_id,'full_name',full_name)),'[]') from public.staff_profiles where is_active) else '[]'::jsonb end,
 'branches',(select coalesce(jsonb_agg(jsonb_build_object('branch_id',b.branch_id,'name_ar',b.name_ar,'name_en',b.name_en) order by b.name_en),'[]')
   from public.business_branches b where b.is_active and
    ((r='owner' and private.can_manage_finance_branch(b.branch_id,false)) or
     (r<>'owner' and exists(select 1 from public.staff_branch_access staff_access where staff_access.user_id=s and staff_access.branch_id=b.branch_id)))),$new$;
  if position(old_fragment in definition)=0 then raise exception 'HR branch list source changed'; end if;
  definition:=replace(definition,old_fragment,new_fragment);

  old_fragment:=$old$insert into private.hr_attendance(staff_id,request_id) values(s,rid) returning to_jsonb(hr_attendance.*) into v;$old$;
  new_fragment:=$new$if p_data->>'branch_id' is null or not private.can_access_branch((p_data->>'branch_id')::uuid)
    or not exists(select 1 from public.business_branches b where b.branch_id=(p_data->>'branch_id')::uuid and b.is_active) then
   raise exception 'Select an active branch you are authorized to attend';
  end if;
  insert into private.hr_attendance(staff_id,branch_id,request_id)
    values(s,(p_data->>'branch_id')::uuid,rid) returning to_jsonb(hr_attendance.*) into v;$new$;
  if position(old_fragment in definition)=0 then raise exception 'HR clock-in source changed'; end if;
  definition:=replace(definition,old_fragment,new_fragment);

  old_fragment:=$old$'invoice_id',i.invoice_id,'order_id',i.order_id,'before_discount',$old$;
  new_fragment:=$new$'invoice_id',i.invoice_id,'order_id',i.order_id,'branch_id',i.branch_id,'before_discount',$new$;
  if position(old_fragment in definition)=0 then raise exception 'Legacy commission source changed'; end if;
  definition:=replace(definition,old_fragment,new_fragment);

  old_fragment:=$old$'leave_policy','Leave approval does not create paid time; actual clocked minutes only',$old$;
  new_fragment:=$new$'branch_allocation',private.hr_payroll_branch_allocation(s,f,t,base,adjustments,mins),
 'leave_policy','Leave approval does not create paid time; actual clocked minutes only',$new$;
  if position(old_fragment in definition)=0 then raise exception 'Payroll snapshot source changed'; end if;
  definition:=replace(definition,old_fragment,new_fragment);

  old_fragment:=$old$'paid_amount',coalesce((select sum(p.amount) from private.owner_payroll_payouts p
     where p.payroll_id=x.id and p.staff_id=x.staff_id),0),$old$;
  new_fragment:=$new$'paid_amount',coalesce((select sum(p.amount) from private.owner_payroll_payouts p where p.payroll_id=x.id and p.staff_id=x.staff_id),0),
   'branch_allocation_override',case when r='owner' then private.hr_payroll_latest_allocation_override(x.id)
     else (select jsonb_build_object('allocations',private.hr_payroll_latest_allocation_override(x.id)->'allocations')
       where private.hr_payroll_latest_allocation_override(x.id) is not null) end,$new$;
  if position(old_fragment in definition)=0 then raise exception 'HR payout read source changed'; end if;
  definition:=replace(definition,old_fragment,new_fragment);
  execute definition;
end $$;

create function private.owner_finance_branch_payroll_allocation(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security invoker set search_path=pg_catalog as $$
declare
  a jsonb; rows_total bigint; base_cost numeric:=0; commission_cost numeric:=0;
  adjustments_cost numeric:=0; unallocated_cost numeric:=0; unallocated_workers bigint:=0;
  blockers jsonb; payroll_complete boolean; confirmed boolean; gross numeric; net numeric;
begin
  a:=private.owner_finance_profit_commission_safety(p_branch,p_from,p_to);
  if a is null then raise exception 'Owner financial assessment required'; end if;

  with payroll_rows as (
    select p.*,
      private.hr_payroll_latest_allocation_override(p.id) override_event,
      p.snapshot->'branch_allocation' branch_allocation
    from private.hr_payroll p
    where p.from_date=p_from and p.to_date=p_to
      and (
        exists(select 1 from public.staff_branch_access x where x.user_id=p.staff_id and x.branch_id=p_branch)
        or exists(select 1 from jsonb_array_elements(coalesce(p.snapshot#>'{branch_allocation,rows}','[]'::jsonb)) x
          where x->>'branch_id'=p_branch::text)
        or exists(select 1 from jsonb_array_elements(coalesce(private.hr_payroll_latest_allocation_override(p.id)->'allocations','[]'::jsonb)) x
          where x->>'branch_id'=p_branch::text)
      )
  ), values_by_payroll as (
    select p.id,p.staff_id,
      case when p.override_event is not null then coalesce((
        select sum((x->>'amount')::numeric) from jsonb_array_elements(p.override_event->'allocations') x
        where x->>'branch_id'=p_branch::text),0)
        else coalesce((select sum((x->>'base_amount')::numeric)
          from jsonb_array_elements(coalesce(p.branch_allocation->'rows','[]'::jsonb)) x
          where x->>'branch_id'=p_branch::text),0) end branch_base,
      coalesce((select sum((x->>'adjustment_amount')::numeric)
        from jsonb_array_elements(coalesce(p.branch_allocation->'rows','[]'::jsonb)) x
        where x->>'branch_id'=p_branch::text),0) branch_adjustments,
      coalesce((select sum((x->>'commission')::numeric)
        from jsonb_array_elements(coalesce(p.snapshot->'commission_lines','[]'::jsonb)) x
        left join public.business_invoices i on i.invoice_id=x->>'invoice_id'
        where coalesce(x->>'branch_id',i.branch_id::text)=p_branch::text),0) branch_commission,
      case when p.override_event is not null then greatest(
        coalesce((p.snapshot->>'base_earned')::numeric,0)-coalesce((select sum((x->>'amount')::numeric)
          from jsonb_array_elements(p.override_event->'allocations') x),0),0)
        else coalesce((p.branch_allocation->>'unallocated_base')::numeric,
          coalesce((p.snapshot->>'base_earned')::numeric,0)) end
        + coalesce((p.branch_allocation->>'unallocated_adjustments')::numeric,
          coalesce((p.snapshot->>'adjustments')::numeric,0))
        + greatest(coalesce((p.snapshot->>'commission')::numeric,0)-coalesce((
          select sum((x->>'commission')::numeric)
          from jsonb_array_elements(coalesce(p.snapshot->'commission_lines','[]'::jsonb)) x
          left join public.business_invoices i on i.invoice_id=x->>'invoice_id'
          where coalesce(x->>'branch_id',i.branch_id::text) is not null),0),0) unallocated
    from payroll_rows p
  )
  select count(*),coalesce(sum(branch_base),0),coalesce(sum(branch_commission),0),
    coalesce(sum(branch_adjustments),0),coalesce(sum(unallocated),0),count(*) filter(where unallocated>0)
  into rows_total,base_cost,commission_cost,adjustments_cost,unallocated_cost,unallocated_workers
  from values_by_payroll;

  select coalesce(jsonb_agg(x),'[]'::jsonb) into blockers
  from jsonb_array_elements(coalesce(a->'blockers','[]'::jsonb)) x
  where x<>'"multi_branch_payroll_allocation_missing"'::jsonb
    and x<>'"payroll_branch_cost_unallocated"'::jsonb;
  if unallocated_cost>0 then
    blockers:=blockers||jsonb_build_array('payroll_branch_cost_unallocated');
  end if;
  payroll_complete:=unallocated_cost=0
    and coalesce((a->>'missing_employment_count')::bigint,0)=0
    and coalesce((a->>'missing_payroll_snapshot_count')::bigint,0)=0
    and not (blockers ? 'approved_payroll_period_missing')
    and not (blockers ? 'payroll_period_crosses_report_boundary')
    and not (blockers ? 'payroll_snapshot_components_incomplete')
    and not (blockers ? 'salary_commission_expense_requires_reconciliation');
  if payroll_complete then
    select coalesce(jsonb_agg(x),'[]'::jsonb) into blockers
      from jsonb_array_elements(blockers) x
      where x<>'"multi_branch_payroll_allocation_missing"'::jsonb
        and x<>'"payroll_branch_cost_unallocated"'::jsonb;
  end if;
  if coalesce((a->>'tax_complete')::boolean,false) and coalesce((a->>'inventory_cost_complete')::boolean,false) then
    gross:=(a->>'revenue_ex_vat')::numeric-(a->>'inventory_cogs')::numeric;
  end if;
  confirmed:=jsonb_array_length(blockers)=0
    and coalesce((a->>'tax_complete')::boolean,false)
    and coalesce((a->>'inventory_cost_complete')::boolean,false)
    and coalesce((a->>'expenses_complete')::boolean,false)
    and payroll_complete;
  if confirmed then
    net:=gross-(base_cost+commission_cost+adjustments_cost)
      -(a->>'operating_expenses')::numeric-coalesce((a->>'operational_worker_commission_cost')::numeric,0);
  end if;
  return a||jsonb_build_object(
    'payroll_base_earned',base_cost,'payroll_commission_earned',commission_cost,
    'payroll_adjustments_net',adjustments_cost,
    'payroll_cost',base_cost+commission_cost+adjustments_cost,
    'payroll_allocation_basis','Recorded attendance minutes by branch; service commissions by service branch; owner overrides replace the salary base allocation only',
    'unallocated_payroll_cost',unallocated_cost,
    'unallocated_payroll_staff_count',unallocated_workers,
    'payroll_complete',payroll_complete,
    'multi_branch_staff_count',case when payroll_complete then to_jsonb(0) else a->'multi_branch_staff_count' end,
    'blockers',blockers,'confirmed',confirmed,'gross_profit',gross,
    'status',case when confirmed then 'confirmed_from_recorded_period_ledgers' else 'unconfirmed_incomplete_period_coverage' end,
    'net_profit',net,
    'labor_cost_total',case when unallocated_cost=0 then base_cost+commission_cost+adjustments_cost
      +coalesce((a->>'operational_worker_commission_cost')::numeric,0) end
  );
end $$;
revoke all on function private.owner_finance_branch_payroll_allocation(uuid,date,date)
  from public,anon,authenticated,service_role;

create or replace function public.get_owner_finance_profit_assessment(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql security definer set search_path=pg_catalog as $$
  select private.owner_finance_branch_payroll_allocation(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_finance_profit_assessment(uuid,date,date) from public,anon;
grant execute on function public.get_owner_finance_profit_assessment(uuid,date,date) to authenticated;

notify pgrst,'reload schema';
commit;
