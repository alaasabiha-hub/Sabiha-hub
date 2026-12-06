begin;

-- Owner-attested aggregate opening balances. This is a snapshot ledger, not a
-- bank integration or payment instruction. Revisions are appended, never edited.
create table private.owner_cashflow_balance_snapshots (
  snapshot_id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique,
  branch_id uuid not null references public.business_branches(branch_id),
  as_of timestamptz not null,
  cash_balance numeric(18,2) not null check(cash_balance between 0 and 999999999999),
  bank_balance numeric(18,2) not null check(bank_balance between -999999999999 and 999999999999),
  note text not null check(length(trim(note)) between 5 and 500),
  request_payload jsonb not null,
  recorded_by uuid not null references auth.users(id),
  recorded_at timestamptz not null default clock_timestamp()
);
create index owner_cashflow_snapshot_branch_latest
  on private.owner_cashflow_balance_snapshots(branch_id,as_of desc,recorded_at desc);
alter table private.owner_cashflow_balance_snapshots enable row level security;
revoke all on private.owner_cashflow_balance_snapshots from public,anon,authenticated,service_role;

create function private.owner_cashflow_snapshot_immutable() returns trigger
language plpgsql security invoker set search_path=pg_catalog as $$
begin raise exception 'Cash-flow balance snapshots are append-only' using errcode='55000'; end $$;
revoke all on function private.owner_cashflow_snapshot_immutable() from public,anon,authenticated,service_role;
create trigger immutable_owner_cashflow_balance_snapshot
  before update or delete on private.owner_cashflow_balance_snapshots
  for each row execute function private.owner_cashflow_snapshot_immutable();

create function private.record_owner_cashflow_balance_snapshot(
  p_request uuid,p_branch uuid,p_as_of timestamptz,p_cash_balance numeric,
  p_bank_balance numeric,p_note text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); prior private.owner_cashflow_balance_snapshots; created private.owner_cashflow_balance_snapshots;
  zone_name text; payload jsonb;
begin
  if actor is null or private.active_staff_role() is distinct from 'owner'
     or p_request is null or p_branch is null or p_as_of is null
     or p_cash_balance is null or p_bank_balance is null
     or p_cash_balance='NaN'::numeric or p_bank_balance='NaN'::numeric
     or p_cash_balance not between 0 and 999999999999
     or p_bank_balance not between -999999999999 and 999999999999
     or length(trim(coalesce(p_note,''))) not between 5 and 500
     or not coalesce(private.can_manage_finance_branch(p_branch,true),false) then
    raise exception 'Owner cash-flow snapshot details and access are required' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches where branch_id=p_branch and is_active;
  if zone_name is null or p_as_of<clock_timestamp()-interval '24 hours'
     or p_as_of>clock_timestamp()+interval '5 minutes'
     or (p_as_of at time zone zone_name)::date<>(clock_timestamp() at time zone zone_name)::date then
    raise exception 'A current branch cash and bank balance snapshot is required' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('owner-cashflow-snapshot:'||p_request::text,0));
  payload:=jsonb_build_object('branch_id',p_branch,'as_of',p_as_of,
    'cash_balance',p_cash_balance,'bank_balance',p_bank_balance,'note',trim(p_note));
  select * into prior from private.owner_cashflow_balance_snapshots where request_id=p_request;
  if found then
    if prior.recorded_by<>actor or prior.request_payload<>payload then
      raise exception 'Cash-flow snapshot request id was reused' using errcode='22023';
    end if;
    return jsonb_build_object('snapshot_id',prior.snapshot_id,'branch_id',prior.branch_id,
      'as_of',prior.as_of,'recorded_at',prior.recorded_at,'idempotent_replay',true);
  end if;
  insert into private.owner_cashflow_balance_snapshots(request_id,branch_id,as_of,
    cash_balance,bank_balance,note,request_payload,recorded_by)
  values(p_request,p_branch,p_as_of,p_cash_balance,p_bank_balance,trim(p_note),payload,actor)
  returning * into created;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
  values(actor::text,actor,'owner_cashflow_balance_snapshot_recorded',
    'owner_cashflow_balance_snapshots',created.snapshot_id::text,p_branch,trim(p_note),
    jsonb_build_object('as_of',p_as_of,'cash_balance',p_cash_balance,
      'bank_balance',p_bank_balance,'currency','EGP','owner_attested',true));
  return jsonb_build_object('snapshot_id',created.snapshot_id,'branch_id',p_branch,
    'as_of',p_as_of,'recorded_at',created.recorded_at,'idempotent_replay',false);
end $$;
revoke all on function private.record_owner_cashflow_balance_snapshot(uuid,uuid,timestamptz,numeric,numeric,text)
  from public,anon,authenticated,service_role;
grant execute on function private.record_owner_cashflow_balance_snapshot(uuid,uuid,timestamptz,numeric,numeric,text)
  to authenticated;
create function public.record_owner_cashflow_balance_snapshot(
  p_request uuid,p_branch uuid,p_as_of timestamptz,p_cash_balance numeric,
  p_bank_balance numeric,p_note text
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.record_owner_cashflow_balance_snapshot(p_request,p_branch,p_as_of,
    p_cash_balance,p_bank_balance,p_note)
$$;
revoke all on function public.record_owner_cashflow_balance_snapshot(uuid,uuid,timestamptz,numeric,numeric,text)
  from public,anon,service_role;
grant execute on function public.record_owner_cashflow_balance_snapshot(uuid,uuid,timestamptz,numeric,numeric,text)
  to authenticated;

create function private.owner_comprehensive_cash_flow_forecast(p_branch uuid,p_as_of date default null)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  zone_name text; as_of_date date; week_end date; first_week date;
  balance private.owner_cashflow_balance_snapshots; histories jsonb; horizons jsonb;
  revenue_weekly numeric; collection_weekly numeric; cash_weekly numeric; noncash_weekly numeric;
  revenue_mad numeric; collection_mad numeric; activity_weeks integer:=0; payment_rows integer:=0;
  invoice_rows integer:=0; variable_weekly numeric; variable_activity integer:=0; variable_rows integer:=0;
  commitments jsonb; payroll_unknown numeric:=0; payroll_unknown_count integer:=0;
  employee_commission_unknown numeric:=0; employee_commission_unknown_count integer:=0;
  operational_commission_unknown numeric:=0; operational_commission_unknown_count integer:=0;
  legacy_expense_unknown numeric:=0; legacy_expense_count integer:=0;
  unknown_due_amount numeric:=0; unknown_due_count integer:=0;
  payment_ready boolean:=false; revenue_ready boolean:=false; variable_ready boolean:=false;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Owner cash-flow forecast access required' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  as_of_date:=coalesce(p_as_of,(clock_timestamp() at time zone zone_name)::date);
  if as_of_date<>(clock_timestamp() at time zone zone_name)::date then
    raise exception 'Forecast must use the selected branch current date' using errcode='22023';
  end if;
  week_end:=date_trunc('week',as_of_date::timestamp)::date-1;
  first_week:=week_end-83;

  select * into balance from private.owner_cashflow_balance_snapshots s
   where s.branch_id=p_branch and s.as_of>=clock_timestamp()-interval '24 hours'
     and s.as_of<=clock_timestamp()+interval '5 minutes'
   order by s.as_of desc,s.recorded_at desc limit 1;

  -- Twelve complete weeks are normalized in the branch timezone. A robust
  -- median-week run rate is used, not an AI-generated or causal estimate.
  with weeks as materialized (
    select (first_week+(n*7))::date week_start from generate_series(0,11) n
  ), invoice_week as (
    select w.week_start,
      coalesce((select sum(greatest(i.total-private.cashier_invoice_refunded_amount(i.invoice_id)
        -private.cashier_invoice_unpaid_credit(i.invoice_id),0))
        from public.business_invoices i
        where i.branch_id=p_branch and i.status<>'void'
          and (i.issued_at at time zone zone_name)::date>=w.week_start
          and (i.issued_at at time zone zone_name)::date<w.week_start+7),0)::numeric amount,
      coalesce((select count(*) from public.business_invoices i
        where i.branch_id=p_branch and i.status<>'void'
          and (i.issued_at at time zone zone_name)::date>=w.week_start
          and (i.issued_at at time zone zone_name)::date<w.week_start+7),0)::integer row_count
    from weeks w
  ), payment_week as (
    select w.week_start,
      coalesce((select sum(case when e.event_type='sale' then e.amount else -e.amount end)
        from public.business_payment_events e join public.business_cashier_shifts s using(shift_id)
        where s.branch_id=p_branch and e.event_type in('sale','refund')
          and (e.created_at at time zone zone_name)::date>=w.week_start
          and (e.created_at at time zone zone_name)::date<w.week_start+7),0)::numeric amount,
      coalesce((select sum(case when e.event_type='sale' then e.amount else -e.amount end)
        from public.business_payment_events e join public.business_cashier_shifts s using(shift_id)
        where s.branch_id=p_branch and e.method='cash' and e.event_type in('sale','refund')
          and (e.created_at at time zone zone_name)::date>=w.week_start
          and (e.created_at at time zone zone_name)::date<w.week_start+7),0)::numeric cash_amount,
      coalesce((select sum(case when e.event_type='sale' then e.amount else -e.amount end)
        from public.business_payment_events e join public.business_cashier_shifts s using(shift_id)
        where s.branch_id=p_branch and e.method<>'cash' and e.event_type in('sale','refund')
          and (e.created_at at time zone zone_name)::date>=w.week_start
          and (e.created_at at time zone zone_name)::date<w.week_start+7),0)::numeric noncash_amount,
      coalesce((select count(*) from public.business_payment_events e join public.business_cashier_shifts s using(shift_id)
        where s.branch_id=p_branch and e.event_type in('sale','refund')
          and (e.created_at at time zone zone_name)::date>=w.week_start
          and (e.created_at at time zone zone_name)::date<w.week_start+7),0)::integer row_count
    from weeks w
  ), variable_week as (
    select w.week_start,
      coalesce((select sum(x.amount) from private.owner_expense_records x
        where x.branch_id=p_branch and x.status='paid' and x.paid_at is not null
          and x.recurrence_rule='none' and x.category not in('rent','internet_telecom')
          and (x.paid_at at time zone zone_name)::date>=w.week_start
          and (x.paid_at at time zone zone_name)::date<w.week_start+7),0)::numeric amount,
      coalesce((select count(*) from private.owner_expense_records x
        where x.branch_id=p_branch and x.status='paid' and x.paid_at is not null
          and x.recurrence_rule='none' and x.category not in('rent','internet_telecom')
          and (x.paid_at at time zone zone_name)::date>=w.week_start
          and (x.paid_at at time zone zone_name)::date<w.week_start+7),0)::integer row_count
    from weeks w
  )
  select (select percentile_cont(0.5) within group(order by amount) from invoice_week),
    (select percentile_cont(0.5) within group(order by amount) from payment_week),
    (select percentile_cont(0.5) within group(order by cash_amount) from payment_week),
    (select percentile_cont(0.5) within group(order by noncash_amount) from payment_week),
    (select percentile_cont(0.5) within group(order by abs(amount-(select percentile_cont(0.5) within group(order by amount) from invoice_week))) from invoice_week),
    (select percentile_cont(0.5) within group(order by abs(amount-(select percentile_cont(0.5) within group(order by amount) from payment_week))) from payment_week),
    (select count(*) filter(where row_count>0) from payment_week),
    (select sum(row_count)::integer from payment_week),
    (select sum(row_count)::integer from invoice_week),
    (select percentile_cont(0.5) within group(order by amount) from variable_week),
    (select count(*) filter(where row_count>0) from variable_week),
    (select sum(row_count)::integer from variable_week)
  into revenue_weekly,collection_weekly,cash_weekly,noncash_weekly,revenue_mad,collection_mad,
    activity_weeks,payment_rows,invoice_rows,variable_weekly,variable_activity,variable_rows;
  payment_ready:=activity_weeks>=8 and payment_rows>=40 and collection_weekly is not null;
  revenue_ready:=activity_weeks>=8 and invoice_rows>=40 and revenue_weekly is not null;
  variable_ready:=variable_activity>=6 and variable_rows>=8 and variable_weekly is not null;

  select coalesce(sum(amount),0),count(*) into unknown_due_amount,unknown_due_count
    from private.owner_expense_records where branch_id=p_branch and status='unpaid' and due_date is null;
  select coalesce(sum(amount),0),count(*) into legacy_expense_unknown,legacy_expense_count
    from public.business_expenses where branch_id=p_branch and expense_date>=as_of_date-90
      and expense_date<as_of_date;
  commitments:=private.owner_cash_commitment_review(p_branch,as_of_date);
  payroll_unknown:=coalesce((commitments->>'payroll_unknown_due_amount')::numeric,0);
  payroll_unknown_count:=coalesce((commitments->>'payroll_unknown_due_count')::integer,0);

  select coalesce(sum((row_value->>'commission_remaining')::numeric),0),
      count(*) filter(where coalesce((row_value->>'commission_remaining')::numeric,0)>0)
    into employee_commission_unknown,employee_commission_unknown_count
    from jsonb_array_elements(private.owner_commission_payout_context(
      p_branch,as_of_date-89,as_of_date)->'commissions') row_value;
  select greatest(coalesce(sum(case when l.event_type='earned' then l.amount else -l.amount end),0),0),
      count(distinct (o.created_by,l.worker_id))
    into operational_commission_unknown,operational_commission_unknown_count
    from private.operational_commission_ledger l join public.business_orders o using(order_id)
    where o.branch_id=p_branch
      and l.created_at>=(as_of_date-89)::timestamp at time zone zone_name
      and l.created_at<(as_of_date+1)::timestamp at time zone zone_name;

  with horizon(days) as (values(7),(30),(90)), future_expenses as (
    select e.* from private.owner_expense_records e
    where e.branch_id=p_branch and e.status='unpaid' and e.due_date is not null and e.due_date>=as_of_date
      and e.due_date<=as_of_date+90
  ), open_purchase as (
    select p.purchase_id,p.expected_receipt_date,
      coalesce((select sum(greatest(l.quantity-coalesce((select sum(r.quantity)
        from public.business_inventory_receipt_lines r where r.purchase_id=p.purchase_id and r.item_id=l.item_id),0),0)*l.unit_cost)
        from public.business_purchase_lines l where l.purchase_id=p.purchase_id),p.total_cost,0)::numeric open_value
    from public.business_purchase_orders p
    where p.branch_id=p_branch and p.status in('ordered','partially_received')
  ), scheduled as (
    select h.days,
      coalesce(sum(e.amount) filter(where e.category in('rent','internet_telecom') or e.recurrence_rule<>'none'),0)::numeric fixed_due,
      coalesce(sum(e.amount) filter(where e.category not in('rent','internet_telecom') and e.recurrence_rule='none'),0)::numeric variable_due,
      count(*) filter(where e.category in('rent','internet_telecom') or e.recurrence_rule<>'none')::integer fixed_count,
      count(*) filter(where e.category not in('rent','internet_telecom') and e.recurrence_rule='none')::integer variable_count
    from horizon h left join future_expenses e on e.due_date<=as_of_date+h.days group by h.days
  ), purchases as (
    select h.days,
      coalesce(sum(p.open_value) filter(where p.expected_receipt_date is not null and p.expected_receipt_date<=as_of_date+h.days),0)::numeric due_value,
      count(*) filter(where p.expected_receipt_date is not null and p.expected_receipt_date<=as_of_date+h.days)::integer due_count,
      coalesce(sum(p.open_value) filter(where p.expected_receipt_date is null or p.expected_receipt_date>as_of_date+h.days),0)::numeric unknown_value,
      count(*) filter(where p.expected_receipt_date is null or p.expected_receipt_date>as_of_date+h.days)::integer unknown_count
    from horizon h left join open_purchase p on true group by h.days
  ), unknown_expenses as (
    select h.days,
      count(*) filter(where e.status='unpaid' and (e.due_date is null or e.due_date>as_of_date+h.days))::integer count,
      coalesce(sum(e.amount) filter(where e.status='unpaid' and (e.due_date is null or e.due_date>as_of_date+h.days)),0)::numeric amount
    from horizon h left join private.owner_expense_records e on e.branch_id=p_branch and e.status<>'void'
    group by h.days
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'days',h.days,'as_of',as_of_date,'through',as_of_date+h.days,
    'expected_invoiced_revenue',case when revenue_ready then greatest(revenue_weekly,0)*h.days/7.0 end,
    'revenue_basis',case when revenue_ready then '12_complete_weeks_median_weekly_net_invoice_value' else 'insufficient_history' end,
    'expected_collections_total',case when payment_ready then collection_weekly*h.days/7.0 end,
    'expected_cash_collections',case when payment_ready then cash_weekly*h.days/7.0 end,
    'expected_noncash_collections_timing_unknown',case when payment_ready then noncash_weekly*h.days/7.0 end,
    'collection_basis',case when payment_ready then '12_complete_weeks_median_weekly_net_payment_events' else 'insufficient_history' end,
    'historical_collections_median_deviation',case when payment_ready then collection_mad end,
    'fixed_expense_due_known',s.fixed_due,'fixed_expense_due_count',s.fixed_count,
    'variable_expense_due_known',s.variable_due,'variable_expense_due_count',s.variable_count,
    'variable_expense_run_rate',case when variable_ready then greatest(variable_weekly,0)*h.days/7.0 end,
    'expected_variable_outflow',case when variable_ready then greatest(s.variable_due,greatest(variable_weekly,0)*h.days/7.0) else s.variable_due end,
    'known_scheduled_expenses',s.fixed_due+case when variable_ready then greatest(s.variable_due,greatest(variable_weekly,0)*h.days/7.0) else s.variable_due end,
    'approved_payroll_open_due_date_unknown',payroll_unknown,
    'employee_commission_payment_timing_unknown',employee_commission_unknown,
    'employee_commission_payment_timing_unknown_count',employee_commission_unknown_count,
    'operational_commission_payment_status_unknown',operational_commission_unknown,
    'operational_commission_payment_status_unknown_count',operational_commission_unknown_count,
    'purchase_orders_expected_by_horizon',p.due_value,'purchase_orders_expected_count',p.due_count,
    'purchase_orders_payment_timing_unknown',p.unknown_value,'purchase_orders_payment_timing_unknown_count',p.unknown_count,
    'unpaid_expenses_due_date_unknown_or_after_horizon',u.amount,
    'historical_legacy_expenses_payment_status_unknown_amount',legacy_expense_unknown,
    'historical_legacy_expenses_payment_status_unknown_count',legacy_expense_count,
    'opening_cash_balance',case when balance.snapshot_id is not null then balance.cash_balance end,
    'opening_bank_balance',case when balance.snapshot_id is not null then balance.bank_balance end,
    'opening_liquidity',case when balance.snapshot_id is not null then balance.cash_balance+balance.bank_balance end,
    'opening_balance_as_of',balance.as_of,
    'expected_known_cash_change',case when payment_ready then cash_weekly*h.days/7.0-
      (s.fixed_due+case when variable_ready then greatest(s.variable_due,greatest(variable_weekly,0)*h.days/7.0) else s.variable_due end) end,
    'projected_known_liquidity',case when balance.snapshot_id is not null and payment_ready then
      balance.cash_balance+balance.bank_balance+cash_weekly*h.days/7.0-
       (s.fixed_due+case when variable_ready then greatest(s.variable_due,greatest(variable_weekly,0)*h.days/7.0) else s.variable_due end) end,
    'deficit_alert',balance.snapshot_id is not null and payment_ready and
      balance.cash_balance+balance.bank_balance+cash_weekly*h.days/7.0-
       (s.fixed_due+case when variable_ready then greatest(s.variable_due,greatest(variable_weekly,0)*h.days/7.0) else s.variable_due end)<0,
    'complete',false,'status',case when balance.snapshot_id is null then 'missing_fresh_owner_attested_balances'
      when not payment_ready then 'insufficient_collection_history'
      else 'partial_known_items_projection' end,
    'limitations',jsonb_build_array('not_a_statement_or_guarantee_of_future_liquidity',
      'uses_12_complete_week_medians_without_causal_claims','future_card_and_non_cash_settlement_timing_is_unknown_and_excluded_from_projected_liquidity',
      'payroll_and_commission_due_dates_are_not_inferred','unpaid_purchase_orders_are_not_cash_outflows_without_payment_terms',
      'legacy_expense_payment_status_is_unknown','unrecorded_accounts_and_obligations_are_not_visible',
      'tax_classification_and_provider_fees_are_not_estimated')) order by h.days),'[]'::jsonb)
    into horizons
  from horizon h join scheduled s using(days) join purchases p using(days) join unknown_expenses u using(days);

  return jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch','as_of',as_of_date,
    'currency','EGP','horizons',horizons,
    'history',jsonb_build_object('from',first_week,'through',week_end,'complete_weeks',12,
      'active_collection_weeks',activity_weeks,'payment_event_count',payment_rows,
      'invoice_count',invoice_rows,'paid_variable_expense_weeks',variable_activity,
      'paid_variable_expense_count',variable_rows,'collections_ready',payment_ready,
      'revenue_ready',revenue_ready,'variable_expenses_ready',variable_ready,
      'weekly_median_revenue',case when revenue_ready then revenue_weekly end,
      'weekly_median_collections',case when payment_ready then collection_weekly end,
      'weekly_median_cash_collections',case when payment_ready then cash_weekly end,
      'weekly_median_noncash_collections',case when payment_ready then noncash_weekly end,
      'weekly_median_variable_paid_expenses',case when variable_ready then variable_weekly end),
    'opening_balance',case when balance.snapshot_id is null then null else jsonb_build_object(
      'cash',balance.cash_balance,'bank',balance.bank_balance,'total',balance.cash_balance+balance.bank_balance,
      'as_of',balance.as_of,'recorded_at',balance.recorded_at,'owner_attested',true) end,
    'payroll_due_date_unknown_amount',payroll_unknown,'payroll_due_date_unknown_count',payroll_unknown_count,
    'limitations',jsonb_build_array('cashflow_forecast_is_a_review_aid_not_a_bank_or_accounting_statement',
      'a_positive_known_projection_is_not_a_surplus_when_obligations_or_account_balances_are_incomplete',
      'negative_known_projection_is_an_early_warning_that_known_items_may_exceed_the_recorded_opening_balance',
      'only_owner_attested_current_cash_and_bank_snapshots_are_used','future_card_collections_are_not_counted_as_liquidity_until_settlement_timing_is_known',
      'owner_recorded_expenses_and_commitments_do_not_capture_unrecorded_bills_or_outside_payments',
      'approved_payroll_and_commission_due_dates_are_unknown_and_excluded_from_horizon_cash_outflows',
      'purchase_orders_have_no_supplier_payment_date_and_are_shown_separately',
      'legacy_expense_payment_status_is_unknown_and_not_projected_as_paid_or_due',
      'run_rate_forecasts_require_at_least_8_active_collection_weeks_and_40_payment_events',
      'variable_expense_run_rate_requires_at_least_6_active_weeks_and_8_paid_records'));
end $$;
revoke all on function private.owner_comprehensive_cash_flow_forecast(uuid,date)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_comprehensive_cash_flow_forecast(uuid,date)
  to authenticated;
create function public.get_owner_comprehensive_cash_flow_forecast(p_branch uuid,p_as_of date default null)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_comprehensive_cash_flow_forecast(p_branch,p_as_of)
$$;
revoke all on function public.get_owner_comprehensive_cash_flow_forecast(uuid,date)
  from public,anon,service_role;
grant execute on function public.get_owner_comprehensive_cash_flow_forecast(uuid,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
