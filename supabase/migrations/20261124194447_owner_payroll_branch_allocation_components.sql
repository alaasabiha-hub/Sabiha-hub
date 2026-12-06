begin;

-- An owner allocation explicitly distributes the approved base and the net
-- payroll adjustments as separate components. Unallocated pieces remain
-- visible; one component cannot cancel an unassigned amount of the other.
create or replace function private.record_owner_payroll_branch_allocation(
  p_request uuid,p_payroll uuid,p_allocations jsonb,p_reason text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare
  actor uuid:=auth.uid();
  p private.hr_payroll;
  prior private.hr_payroll_branch_allocation_overrides;
  base_total numeric;
  adjustment_total numeric;
  allocated_base numeric;
  allocated_adjustments numeric;
  payload jsonb;
  result jsonb;
  branch uuid;
  base_amount numeric;
  adjustment_amount numeric;
  before_allocation jsonb;
begin
  if actor is null or private.active_staff_role()<>'owner' or p_request is null
     or p_payroll is null or jsonb_typeof(p_allocations) is distinct from 'array'
     or jsonb_array_length(p_allocations)=0
     or length(trim(coalesce(p_reason,''))) not between 5 and 500 then
    raise exception 'Owner, non-empty allocation and reason required' using errcode='42501';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('payroll-branch-allocation:'||p_payroll::text,0));
  select * into p from private.hr_payroll where id=p_payroll for update;
  if p.id is null then raise exception 'Approved payroll snapshot required'; end if;
  if p.snapshot->>'base_earned' is null or
     (p.snapshot->>'base_earned')::numeric<0 or
     (p.snapshot->>'base_earned')::numeric::text in('NaN','Infinity','-Infinity') then
    raise exception 'Finite approved base salary snapshot required';
  end if;
  base_total:=(p.snapshot->>'base_earned')::numeric;
  adjustment_total:=coalesce((p.snapshot->>'adjustments')::numeric,0);
  if adjustment_total::text in('NaN','Infinity','-Infinity') then
    raise exception 'Finite approved payroll adjustment snapshot required';
  end if;

  if exists(select 1 from jsonb_array_elements(p_allocations) x
     where jsonb_typeof(x) is distinct from 'object'
       or (select count(*) from jsonb_object_keys(x))<>3
       or not(x?'branch_id' and x?'base_amount' and x?'adjustment_amount')
       or jsonb_typeof(x->'branch_id') is distinct from 'string'
       or jsonb_typeof(x->'base_amount') is distinct from 'number'
       or jsonb_typeof(x->'adjustment_amount') is distinct from 'number'
       or (x->>'base_amount')::numeric<0
       or (x->>'base_amount')::numeric::text in('NaN','Infinity','-Infinity')
       or (x->>'adjustment_amount')::numeric::text in('NaN','Infinity','-Infinity')) then
    raise exception 'Each allocation requires a branch, finite non-negative base and finite signed adjustment';
  end if;
  if (select count(*) from jsonb_array_elements(p_allocations) x)
     <> (select count(distinct x->>'branch_id') from jsonb_array_elements(p_allocations) x) then
    raise exception 'Each branch may appear once';
  end if;

  select coalesce(sum((x->>'base_amount')::numeric),0),
    coalesce(sum((x->>'adjustment_amount')::numeric),0)
    into allocated_base,allocated_adjustments
    from jsonb_array_elements(p_allocations) x;
  if allocated_base>base_total then
    raise exception 'Branch base allocation cannot exceed approved base salary';
  end if;
  if (adjustment_total=0 and allocated_adjustments<>0)
     or (adjustment_total>0 and (allocated_adjustments<0 or allocated_adjustments>adjustment_total))
     or (adjustment_total<0 and (allocated_adjustments>0 or allocated_adjustments<adjustment_total)) then
    raise exception 'Branch adjustment allocation must have the approved sign and cannot exceed approved adjustments';
  end if;

  for branch,base_amount,adjustment_amount in
    select (x->>'branch_id')::uuid,(x->>'base_amount')::numeric,(x->>'adjustment_amount')::numeric
    from jsonb_array_elements(p_allocations) x
  loop
    if (base_amount<>0 or adjustment_amount<>0) and
       (not exists(select 1 from public.business_branches b
          where b.branch_id=branch and b.is_active)
        or not coalesce(private.can_manage_finance_branch(branch,true),false)) then
      raise exception 'Owner finance write access to every allocated branch is required' using errcode='42501';
    end if;
  end loop;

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

  before_allocation:=private.hr_payroll_latest_allocation_override(p_payroll);
  insert into private.hr_payroll_branch_allocation_overrides(request_id,payroll_id,allocations,reason,actor_id)
    values(p_request,p_payroll,p_allocations,trim(p_reason),actor);
  result:=jsonb_build_object('payroll_id',p_payroll,'allocations',p_allocations,
    'reason',trim(p_reason),'unallocated_base',greatest(base_total-allocated_base,0),
    'unallocated_adjustments',adjustment_total-allocated_adjustments);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data)
  values(actor::text,actor,'owner_payroll_branch_allocation_saved','hr_payroll',p_payroll::text,
    null,before_allocation,
    result||jsonb_build_object('request_id',p_request,'actor_id',actor,'recorded_at',clock_timestamp()));
  return result;
end $$;
revoke all on function private.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)
  from public,anon,authenticated,service_role;

-- Retain the legacy amount field for already saved override snapshots while
-- treating new base/adjustment components independently in P&L.
do $$
declare definition text; old_fragment text; new_fragment text;
begin
  definition:=pg_get_functiondef('private.owner_finance_branch_payroll_allocation(uuid,date,date)'::regprocedure);

  old_fragment:=$old$select sum((x->>'amount')::numeric) from jsonb_array_elements(p.override_event->'allocations') x
        where x->>'branch_id'=p_branch::text$old$;
  new_fragment:=$new$select sum(coalesce((x->>'base_amount')::numeric,(x->>'amount')::numeric))
        from jsonb_array_elements(p.override_event->'allocations') x where x->>'branch_id'=p_branch::text$new$;
  if position(old_fragment in definition)=0 then raise exception 'Payroll base override calculation changed'; end if;
  definition:=replace(definition,old_fragment,new_fragment);

  old_fragment:=$old$coalesce((select sum((x->>'adjustment_amount')::numeric)
        from jsonb_array_elements(coalesce(p.branch_allocation->'rows','[]'::jsonb)) x
        where x->>'branch_id'=p_branch::text),0) branch_adjustments,$old$;
  new_fragment:=$new$case when p.override_event is not null and exists(
        select 1 from jsonb_array_elements(p.override_event->'allocations') x where x?'adjustment_amount')
        then coalesce((select sum((x->>'adjustment_amount')::numeric)
          from jsonb_array_elements(p.override_event->'allocations') x where x->>'branch_id'=p_branch::text),0)
        else coalesce((select sum((x->>'adjustment_amount')::numeric)
          from jsonb_array_elements(coalesce(p.branch_allocation->'rows','[]'::jsonb)) x
          where x->>'branch_id'=p_branch::text),0) end branch_adjustments,$new$;
  if position(old_fragment in definition)=0 then raise exception 'Payroll adjustment allocation source changed'; end if;
  definition:=replace(definition,old_fragment,new_fragment);

  old_fragment:=$old$case when p.override_event is not null then greatest(
        coalesce((p.snapshot->>'base_earned')::numeric,0)-coalesce((select sum((x->>'amount')::numeric)
          from jsonb_array_elements(p.override_event->'allocations') x),0),0)
        else coalesce((p.branch_allocation->>'unallocated_base')::numeric,
          coalesce((p.snapshot->>'base_earned')::numeric,0)) end
        + abs(coalesce((p.branch_allocation->>'unallocated_adjustments')::numeric,
          coalesce((p.snapshot->>'adjustments')::numeric,0)))$old$;
  new_fragment:=$new$case when p.override_event is not null then greatest(
        coalesce((p.snapshot->>'base_earned')::numeric,0)-coalesce((select sum(coalesce((x->>'base_amount')::numeric,(x->>'amount')::numeric))
          from jsonb_array_elements(p.override_event->'allocations') x),0),0)
        else coalesce((p.branch_allocation->>'unallocated_base')::numeric,
          coalesce((p.snapshot->>'base_earned')::numeric,0)) end
        + case when p.override_event is not null and exists(
          select 1 from jsonb_array_elements(p.override_event->'allocations') x where x?'adjustment_amount')
          then abs(coalesce((p.snapshot->>'adjustments')::numeric,0)-coalesce((select sum((x->>'adjustment_amount')::numeric)
            from jsonb_array_elements(p.override_event->'allocations') x),0))
          else abs(coalesce((p.branch_allocation->>'unallocated_adjustments')::numeric,
            coalesce((p.snapshot->>'adjustments')::numeric,0))) end$new$;
  if position(old_fragment in definition)=0 then raise exception 'Payroll unallocated component source changed'; end if;
  definition:=replace(definition,old_fragment,new_fragment);
  execute definition;
end $$;

create or replace function public.record_owner_payroll_branch_allocation(
  p_request uuid,p_payroll uuid,p_allocations jsonb,p_reason text
) returns jsonb language sql security definer set search_path=pg_catalog as $$
  select private.record_owner_payroll_branch_allocation(p_request,p_payroll,p_allocations,p_reason)
$$;
revoke all on function public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)
  from public,anon;
grant execute on function public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)
  to authenticated;

notify pgrst,'reload schema';
commit;
