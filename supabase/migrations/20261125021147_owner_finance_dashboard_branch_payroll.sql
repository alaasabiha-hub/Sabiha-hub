begin;

-- Branch finance summaries must use the same recorded branch allocations as
-- the profitability assessment. A staff member's full approved payroll
-- snapshot must never be repeated in every branch they can access.
create function private.owner_finance_branch_payroll_summary(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  payroll_count integer:=0;
  base_total numeric:=0;
  commission_total numeric:=0;
  adjustment_total numeric:=0;
  unallocated_base numeric:=0;
  unallocated_adjustments numeric:=0;
  unallocated_commission numeric:=0;
  unallocated_total numeric:=0;
  has_period_overlap boolean:=false;
begin
  if auth.uid() is null or p_branch is null or p_from is null or p_to is null
     or p_to<p_from or p_to-p_from>366
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Finance report access or date range is invalid' using errcode='42501';
  end if;

  with relevant as (
    select p.*,private.hr_payroll_latest_allocation_override(p.id) override_event,
      p.snapshot->'branch_allocation' allocation
    from private.hr_payroll p
    where (
      exists(select 1 from public.staff_branch_access access_row
        where access_row.user_id=p.staff_id and access_row.branch_id=p_branch)
      or exists(select 1 from jsonb_array_elements(coalesce(p.snapshot#>'{branch_allocation,rows}','[]'::jsonb)) row_value
        where row_value->>'branch_id'=p_branch::text)
      or exists(select 1 from jsonb_array_elements(coalesce(
        private.hr_payroll_latest_allocation_override(p.id)->'allocations','[]'::jsonb)) row_value
        where row_value->>'branch_id'=p_branch::text)
    )
  ), selected AS (
    select p.id,p.snapshot,p.allocation,p.override_event,
      case when p.override_event is not null then coalesce((
        select sum(coalesce((x->>'base_amount')::numeric,(x->>'amount')::numeric))
        from jsonb_array_elements(p.override_event->'allocations') x
        where x->>'branch_id'=p_branch::text),0)
        else coalesce((select sum((x->>'base_amount')::numeric)
          from jsonb_array_elements(coalesce(p.allocation->'rows','[]'::jsonb)) x
          where x->>'branch_id'=p_branch::text),0) end branch_base,
      case when p.override_event is not null and exists(
        select 1 from jsonb_array_elements(p.override_event->'allocations') x where x?'adjustment_amount')
        then coalesce((select sum((x->>'adjustment_amount')::numeric)
          from jsonb_array_elements(p.override_event->'allocations') x
          where x->>'branch_id'=p_branch::text),0)
        else coalesce((select sum((x->>'adjustment_amount')::numeric)
          from jsonb_array_elements(coalesce(p.allocation->'rows','[]'::jsonb)) x
          where x->>'branch_id'=p_branch::text),0) end branch_adjustments,
      coalesce((select sum((line->>'commission')::numeric)
        from jsonb_array_elements(coalesce(p.snapshot->'commission_lines','[]'::jsonb)) line
        left join public.business_invoices invoice_row
          on invoice_row.invoice_id=line->>'invoice_id'
        where coalesce(line->>'branch_id',invoice_row.branch_id::text)=p_branch::text),0) branch_commission,
      case when p.override_event is not null then greatest(
        coalesce((p.snapshot->>'base_earned')::numeric,0)-coalesce((
          select sum(coalesce((x->>'base_amount')::numeric,(x->>'amount')::numeric))
          from jsonb_array_elements(p.override_event->'allocations') x),0),0)
        else coalesce((p.allocation->>'unallocated_base')::numeric,
          coalesce((p.snapshot->>'base_earned')::numeric,0)) end missing_base,
      case when p.override_event is not null and exists(
        select 1 from jsonb_array_elements(p.override_event->'allocations') x where x?'adjustment_amount')
        then coalesce((p.snapshot->>'adjustments')::numeric,0)-coalesce((
          select sum((x->>'adjustment_amount')::numeric)
          from jsonb_array_elements(p.override_event->'allocations') x),0)
        else coalesce((p.allocation->>'unallocated_adjustments')::numeric,
          coalesce((p.snapshot->>'adjustments')::numeric,0)) end missing_adjustments,
      greatest(coalesce((p.snapshot->>'commission')::numeric,0)-coalesce((
        select sum((line->>'commission')::numeric)
        from jsonb_array_elements(coalesce(p.snapshot->'commission_lines','[]'::jsonb)) line
        left join public.business_invoices invoice_row
          on invoice_row.invoice_id=line->>'invoice_id'
        where coalesce(line->>'branch_id',invoice_row.branch_id::text) is not null),0),0) missing_commission
    from relevant p
    where p.from_date>=p_from and p.to_date<=p_to
  )
  select count(*)::integer,
    coalesce(sum(branch_base),0),coalesce(sum(branch_commission),0),
    coalesce(sum(branch_adjustments),0),coalesce(sum(missing_base),0),
    coalesce(sum(missing_adjustments),0),coalesce(sum(missing_commission),0)
  into payroll_count,base_total,commission_total,adjustment_total,
    unallocated_base,unallocated_adjustments,unallocated_commission
  from selected;

  select exists(
    select 1 from private.hr_payroll p
    where (p.from_date<p_from and p.to_date>=p_from)
       or (p.from_date<=p_to and p.to_date>p_to)
  ) and exists(
    select 1 from private.hr_payroll p
    where ((p.from_date<p_from and p.to_date>=p_from)
       or (p.from_date<=p_to and p.to_date>p_to))
      and (exists(select 1 from public.staff_branch_access access_row
          where access_row.user_id=p.staff_id and access_row.branch_id=p_branch)
        or exists(select 1 from jsonb_array_elements(coalesce(p.snapshot#>'{branch_allocation,rows}','[]'::jsonb)) row_value
          where row_value->>'branch_id'=p_branch::text)
        or exists(select 1 from jsonb_array_elements(coalesce(
          private.hr_payroll_latest_allocation_override(p.id)->'allocations','[]'::jsonb)) row_value
          where row_value->>'branch_id'=p_branch::text))
  ) into has_period_overlap;

  -- Unallocated deductions cannot conceal unallocated salary cost. Keep the
  -- signed adjustment visible, but count its absolute amount as unresolved.
  unallocated_total:=greatest(unallocated_base,0)+abs(unallocated_adjustments)
    +greatest(unallocated_commission,0);
  return jsonb_build_object(
    'period_complete',not coalesce(has_period_overlap,false),
    'allocation_complete',unallocated_total=0,
    'snapshot_count',payroll_count,
    'base_earned',case when has_period_overlap then null else base_total end,
    'commission_earned',case when has_period_overlap then null else commission_total end,
    'net_adjustments',case when has_period_overlap then null else adjustment_total end,
    'branch_payroll_cost',case when has_period_overlap then null else base_total+commission_total+adjustment_total end,
    'unallocated_base',case when has_period_overlap then null else unallocated_base end,
    'unallocated_adjustments',case when has_period_overlap then null else unallocated_adjustments end,
    'unallocated_commission',case when has_period_overlap then null else unallocated_commission end,
    'unallocated_payroll_cost',case when has_period_overlap then null else unallocated_total end,
    'bonuses',null,'advances',null,'deductions',null,'net_snapshot',null,
    'paid_amount',null,
    'allocation_basis','Recorded attendance and owner branch allocation; commissions follow the service branch; unallocated costs remain separate',
    'period_overlap',coalesce(has_period_overlap,false)
  );
end $$;
revoke all on function private.owner_finance_branch_payroll_summary(uuid,date,date)
  from public,anon,authenticated,service_role;

-- Replace only the historical unscoped payroll aggregate. Fail closed if the
-- canonical dashboard body has changed, so the migration cannot patch the
-- wrong query during a future upgrade.
do $$
declare definition text; old_fragment text; new_fragment text;
begin
  definition:=pg_get_functiondef('private.owner_finance_dashboard(uuid,date,date)'::regprocedure);
  old_fragment:=$old$select case when exists(select 1 from private.hr_payroll p
      where p.from_date<p_from and p.to_date>=p_from
         or p.from_date<=p_to and p.to_date>p_to)
    then jsonb_build_object('period_complete',false,'snapshot_count',0,'base_earned',null,'commission_earned',null,
      'bonuses',null,'advances',null,'deductions',null,'net_snapshot',null,'paid_amount',null)
    else jsonb_build_object('period_complete',true,'snapshot_count',count(p.id),
      'base_earned',coalesce(sum((p.snapshot->>'base_earned')::numeric),0),
      'commission_earned',coalesce(sum((p.snapshot->>'commission')::numeric),0),
      'bonuses',coalesce(sum((select sum((a.value->>'amount')::numeric) from jsonb_array_elements(coalesce(p.snapshot->'adjustment_lines','[]'::jsonb)) a(value) where a.value->>'kind'='bonus')),0),
      'advances',coalesce(sum((select sum((a.value->>'amount')::numeric) from jsonb_array_elements(coalesce(p.snapshot->'adjustment_lines','[]'::jsonb)) a(value) where a.value->>'kind'='advance')),0),
      'deductions',coalesce(sum((select sum((a.value->>'amount')::numeric) from jsonb_array_elements(coalesce(p.snapshot->'adjustment_lines','[]'::jsonb)) a(value) where a.value->>'kind'='deduction')),0),
      'net_snapshot',coalesce(sum((p.snapshot->>'net')::numeric),0),'paid_amount',null) end
    into payroll_data from private.hr_payroll p
   where p.from_date>=p_from and p.to_date<=p_to
     and exists(select 1 from public.staff_profiles s where s.user_id=p.staff_id and s.is_active
       and (s.role='owner' or exists(select 1 from public.staff_branch_access a
          where a.user_id=s.user_id and a.branch_id=p_branch)))$old$;
  new_fragment:=$new$select private.owner_finance_branch_payroll_summary(p_branch,p_from,p_to)
    into payroll_data$new$;
  if position(old_fragment in definition)=0 then
    raise exception 'Expected unscoped owner payroll dashboard aggregate was not found';
  end if;
  execute replace(definition,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
