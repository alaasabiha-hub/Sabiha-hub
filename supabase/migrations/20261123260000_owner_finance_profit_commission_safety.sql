begin;

-- Keep a negative/overlapping commission ledger from yielding a confirmed
-- result or a misleading combined labor total.
create function private.owner_finance_profit_commission_safety(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  assessment jsonb; zone_name text; lo timestamptz; hi timestamptz;
  commission_cost numeric:=0; event_count bigint:=0; overlap_count bigint:=0;
begin
  assessment:=private.owner_finance_profit_assessment(p_branch,p_from,p_to);
  select time_zone into zone_name from public.business_branches
    where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  lo:=p_from::timestamp at time zone zone_name;
  hi:=(p_to+1)::timestamp at time zone zone_name;
  select count(*),coalesce(sum(case when l.event_type='earned' then l.amount else -l.amount end),0)
    into event_count,commission_cost
    from private.operational_commission_ledger l
    join private.cashier_service_worklines w using(order_id)
    join public.business_invoices i on i.invoice_id=w.invoice_id
    where w.branch_id=p_branch and i.branch_id=p_branch
      and i.issued_at>=lo and i.issued_at<hi and i.status in('active','refunded','void');
  select count(distinct l.worker_id) into overlap_count
    from private.operational_commission_ledger l
    join private.cashier_service_worklines w using(order_id)
    join public.business_invoices i on i.invoice_id=w.invoice_id
    join public.staff_profiles s on s.user_id=l.worker_id
    join public.staff_branch_access a on a.user_id=s.user_id and a.branch_id=p_branch
    where w.branch_id=p_branch and i.branch_id=p_branch
      and i.issued_at>=lo and i.issued_at<hi and i.status in('active','refunded','void');

  if overlap_count>0 or commission_cost<0 then
    assessment:=jsonb_set(assessment,'{blockers}',
      coalesce(assessment->'blockers','[]'::jsonb)||to_jsonb(case
        when overlap_count>0 then 'operational_commission_overlaps_hr_payroll'
        else 'operational_commission_ledger_invalid' end),true);
    assessment:=assessment||jsonb_build_object(
      'confirmed',false,
      'status',case when overlap_count>0 then 'unconfirmed_operational_commission_payroll_overlap'
        else 'unconfirmed_invalid_operational_commission_ledger' end,
      'net_profit',null);
  elsif assessment->>'confirmed'='true' then
    assessment:=assessment||jsonb_build_object(
      'net_profit',(assessment->>'net_profit')::numeric-commission_cost);
  end if;
  return assessment||jsonb_build_object(
    'operational_worker_commission_cost',commission_cost,
    'operational_commission_event_count',event_count,
    'operational_commission_payroll_overlap_count',overlap_count,
    'labor_cost_total',case when overlap_count=0 and commission_cost>=0
      then coalesce((assessment->>'payroll_cost')::numeric,0)+commission_cost end);
end $$;
revoke all on function private.owner_finance_profit_commission_safety(uuid,date,date)
  from public,anon,authenticated,service_role;

create or replace function public.get_owner_finance_profit_assessment(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_finance_profit_commission_safety(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_finance_profit_assessment(uuid,date,date)
  from public,anon;
grant execute on function public.get_owner_finance_profit_assessment(uuid,date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
