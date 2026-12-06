begin;

-- Operational crew commissions live outside authenticated-employee payroll.
-- Add their net earned/reversed amounts to profit once; if the same identity
-- also appears in staff payroll, fail closed rather than count it twice.
create or replace function public.get_owner_finance_profit_assessment(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  assessment jsonb; zone_name text; lo timestamptz; hi timestamptz;
  operational_commission_cost numeric:=0; commission_event_count bigint:=0;
  payroll_overlap_count bigint:=0; net_profit numeric;
begin
  assessment:=private.owner_finance_profit_assessment(p_branch,p_from,p_to);
  select time_zone into zone_name from public.business_branches
    where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  lo:=p_from::timestamp at time zone zone_name;
  hi:=(p_to+1)::timestamp at time zone zone_name;

  select count(*),coalesce(sum(case when l.event_type='earned' then l.amount else -l.amount end),0)
    into commission_event_count,operational_commission_cost
    from private.operational_commission_ledger l
    join private.cashier_service_worklines w using(order_id)
    join public.business_invoices i on i.invoice_id=w.invoice_id
    where w.branch_id=p_branch and i.branch_id=p_branch
      and i.issued_at>=lo and i.issued_at<hi
      and i.status in('active','refunded','void');

  select count(distinct l.worker_id) into payroll_overlap_count
    from private.operational_commission_ledger l
    join private.cashier_service_worklines w using(order_id)
    join public.business_invoices i on i.invoice_id=w.invoice_id
    join public.staff_profiles s on s.user_id=l.worker_id
    join public.staff_branch_access a on a.user_id=s.user_id and a.branch_id=p_branch
    where w.branch_id=p_branch and i.branch_id=p_branch
      and i.issued_at>=lo and i.issued_at<hi
      and i.status in('active','refunded','void');

  if payroll_overlap_count>0 then
    assessment:=jsonb_set(assessment,'{blockers}',
      coalesce(assessment->'blockers','[]'::jsonb)||to_jsonb('operational_commission_overlaps_hr_payroll'::text),true);
    assessment:=assessment||jsonb_build_object(
      'confirmed',false,'status','unconfirmed_operational_commission_payroll_overlap',
      'net_profit',null);
  elsif assessment->>'confirmed'='true' then
    net_profit:=(assessment->>'net_profit')::numeric-operational_commission_cost;
    assessment:=assessment||jsonb_build_object('net_profit',net_profit);
  end if;

  return assessment||jsonb_build_object(
    'operational_worker_commission_cost',operational_commission_cost,
    'operational_commission_event_count',commission_event_count,
    'operational_commission_payroll_overlap_count',payroll_overlap_count,
    'labor_cost_total',coalesce((assessment->>'payroll_cost')::numeric,0)+operational_commission_cost);
end $$;

notify pgrst,'reload schema';
commit;
