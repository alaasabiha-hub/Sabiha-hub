begin;

-- A bounded owner review of explicitly recorded expense commitments. This is
-- intentionally not represented as a complete liquidity/cash-flow forecast.
create function private.owner_cash_commitment_review(p_branch uuid,p_as_of date default null)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  zone_name text; review_date date; result jsonb;
begin
  if auth.uid() is null or p_branch is null
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Owner finance access required' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches
   where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  review_date:=coalesce(p_as_of,(clock_timestamp() at time zone zone_name)::date);
  if review_date < (clock_timestamp() at time zone zone_name)::date - 1
     or review_date > (clock_timestamp() at time zone zone_name)::date + 1 then
    raise exception 'Review date must be current for the selected branch' using errcode='22023';
  end if;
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
    'limitations',jsonb_build_array(
      'recorded_owner_expenses_only','payroll_and_commissions_without_due_dates_excluded',
      'legacy_expenses_without_verified_due_dates_excluded','not_total_cash_or_bank_liquidity',
      'recorded_amounts_require_owner_review'
    )
  ) into result
  from private.owner_expense_records where branch_id=p_branch and status<>'void';
  return result;
end $$;
revoke all on function private.owner_cash_commitment_review(uuid,date) from public,anon,authenticated,service_role;
grant execute on function private.owner_cash_commitment_review(uuid,date) to authenticated;

create function public.get_owner_cash_commitment_review(p_branch uuid,p_as_of date default null)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
 select private.owner_cash_commitment_review(p_branch,p_as_of)
$$;
revoke all on function public.get_owner_cash_commitment_review(uuid,date) from public,anon,service_role;
grant execute on function public.get_owner_cash_commitment_review(uuid,date) to authenticated;

notify pgrst,'reload schema';
commit;
