begin;

create index if not exists hr_payroll_cash_commitment_due
  on private.hr_payroll(to_date,id);

-- Extend the owner evidence view with approved, branch-attributed payroll
-- snapshots that have no verified due date. Never infer a payroll due date or
-- assign unallocated salary/commission to a branch.
create or replace function private.owner_cash_commitment_review(
  p_branch uuid,p_as_of date default null
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  zone_name text;
  review_date date;
  result jsonb;
begin
  if auth.uid() is null or p_branch is null
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Owner finance access required' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches
   where branch_id=p_branch and is_active;
  if zone_name is null then
    raise exception 'Active branch required' using errcode='42501';
  end if;
  review_date:=coalesce(p_as_of,(clock_timestamp() at time zone zone_name)::date);
  if review_date < (clock_timestamp() at time zone zone_name)::date - 1
     or review_date > (clock_timestamp() at time zone zone_name)::date + 1 then
    raise exception 'Review date must be current for the selected branch' using errcode='22023';
  end if;

  with branch_payroll as (
    select p.id,
      case when override_event.value is not null then coalesce((
        select sum(coalesce((x->>'base_amount')::numeric,(x->>'amount')::numeric))
        from jsonb_array_elements(override_event.value->'allocations') x
        where x->>'branch_id'=p_branch::text),0)
      else coalesce((select sum((x->>'base_amount')::numeric)
        from jsonb_array_elements(coalesce(p.snapshot#>'{branch_allocation,rows}','[]'::jsonb)) x
        where x->>'branch_id'=p_branch::text),0) end branch_base,
      case when override_event.value is not null and exists(
        select 1 from jsonb_array_elements(override_event.value->'allocations') x
        where x?'adjustment_amount') then coalesce((
        select sum((x->>'adjustment_amount')::numeric)
        from jsonb_array_elements(override_event.value->'allocations') x
        where x->>'branch_id'=p_branch::text),0)
      else coalesce((select sum((x->>'adjustment_amount')::numeric)
        from jsonb_array_elements(coalesce(p.snapshot#>'{branch_allocation,rows}','[]'::jsonb)) x
        where x->>'branch_id'=p_branch::text),0) end branch_adjustments,
      coalesce((select sum((line->>'commission')::numeric)
        from jsonb_array_elements(coalesce(p.snapshot->'commission_lines','[]'::jsonb)) line
        left join public.business_invoices i on i.invoice_id=line->>'invoice_id'
        where coalesce(line->>'branch_id',i.branch_id::text)=p_branch::text),0) branch_commission,
      coalesce((select sum(x.amount) from private.owner_payroll_payouts x
        where x.payroll_id=p.id and x.branch_id=p_branch),0) branch_paid
    from private.hr_payroll p
    left join lateral (select private.hr_payroll_latest_allocation_override(p.id) value) override_event on true
    where p.to_date<=review_date
  ), payroll_summary as (
    select count(*) filter(where greatest(branch_base+branch_adjustments+branch_commission-branch_paid,0)>0)::integer open_count,
      coalesce(sum(greatest(branch_base+branch_adjustments+branch_commission-branch_paid,0)),0) open_amount
    from branch_payroll
  )
  select jsonb_build_object(
    'branch_id',p_branch,'scope','selected_active_branch','as_of',review_date,
    'currency','EGP','horizon_days',30,
    'overdue_count',count(*) filter(where status='unpaid' and due_date < review_date),
    'overdue_amount',coalesce(sum(amount) filter(where status='unpaid' and due_date < review_date),0),
    'due_30d_count',count(*) filter(where status='unpaid' and due_date between review_date and review_date+30),
    'due_30d_amount',coalesce(sum(amount) filter(where status='unpaid' and due_date between review_date and review_date+30),0),
    'due_later_count',count(*) filter(where status='unpaid' and due_date > review_date+30),
    'due_later_amount',coalesce(sum(amount) filter(where status='unpaid' and due_date > review_date+30),0),
    'unknown_due_count',count(*) filter(where status='unpaid' and due_date is null),
    'unknown_due_amount',coalesce(sum(amount) filter(where status='unpaid' and due_date is null),0),
    'payroll_unknown_due_count',(select open_count from payroll_summary),
    'payroll_unknown_due_amount',(select open_amount from payroll_summary),
    'limitations',jsonb_build_array(
      'recorded_owner_expenses_only_for_expense_due_date_buckets',
      'payroll_amount_is_approved_branch_allocation_less_owner_recorded_payouts',
      'payroll_due_dates_not_recorded_and_not_inferred',
      'owner_recorded_payouts_are_not_bank_or_cashier_verification',
      'unallocated_payroll_is_excluded_from_branch_totals',
      'legacy_expenses_without_verified_due_dates_excluded','not_total_cash_or_bank_liquidity',
      'recorded_amounts_require_owner_review'
    )
  ) into result
  from private.owner_expense_records
  where branch_id=p_branch and status<>'void';
  return result;
end $$;
revoke all on function private.owner_cash_commitment_review(uuid,date)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_cash_commitment_review(uuid,date)
  to authenticated;

create or replace function public.get_owner_cash_commitment_review(
  p_branch uuid,p_as_of date default null
) returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_cash_commitment_review(p_branch,p_as_of)
$$;
revoke all on function public.get_owner_cash_commitment_review(uuid,date)
  from public,anon,service_role;
grant execute on function public.get_owner_cash_commitment_review(uuid,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
