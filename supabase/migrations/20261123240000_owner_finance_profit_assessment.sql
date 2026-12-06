begin;

-- Reconcile the recorded operating P&L from immutable invoice, inventory-cost,
-- approved payroll and expense ledgers. This is an accrual-style assessment;
-- collected cash and payroll cash payouts are deliberately not used as profit.
create function private.owner_finance_profit_assessment(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  dashboard jsonb; cost_context jsonb; zone_name text; lo timestamptz; hi timestamptz;
  invoice_count bigint; revenue numeric; cogs numeric; payroll_cost numeric;
  payroll_base numeric; payroll_commission numeric; payroll_adjustments numeric;
  operating_expenses numeric; payroll_missing_employment bigint;
  payroll_missing_snapshot bigint; multi_branch_staff bigint; payroll_snapshot_count bigint;
  payroll_partial_snapshot bigint; payroll_component_issues bigint;
  recurring_missing bigint; payroll_expense_overlap numeric;
  missing_product_movement bigint; missing_service_completion bigint;
  unclassified_order_lines bigint;
  tax_complete boolean; cost_complete boolean; payroll_complete boolean;
  expenses_complete boolean; blockers text[]:=array[]::text[]; status text;
  gross_profit numeric; net_profit numeric;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner'
     or p_branch is null or p_from is null or p_to is null
     or p_to<p_from or p_to-p_from>366
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Owner profit assessment access or date range is invalid' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches
    where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  lo:=p_from::timestamp at time zone zone_name;
  hi:=(p_to+1)::timestamp at time zone zone_name;

  dashboard:=private.owner_finance_dashboard(p_branch,p_from,p_to);
  cost_context:=private.owner_inventory_cost_context(p_branch,p_from,p_to);
  select count(*) filter(where i.status='active') into invoice_count
    from public.business_invoices i
    where i.branch_id=p_branch and i.issued_at>=lo and i.issued_at<hi;
  tax_complete:=invoice_count=0 or coalesce((dashboard#>>'{sales,tax_complete}')::boolean,false);
  revenue:=case when invoice_count=0 then 0
    when tax_complete then (dashboard#>>'{sales,revenue_ex_vat}')::numeric end;

  cogs:=(cost_context->>'inventory_cogs_known')::numeric;
  cost_complete:=coalesce((cost_context->>'cost_coverage_complete')::boolean,false);

  -- A deleted catalog row can leave a historic order line without an item id.
  -- Do not certify the remaining lines as complete when that line's cost type
  -- can no longer be established.
  select count(*) into unclassified_order_lines
    from public.business_invoices i
    join public.business_order_items oi on oi.order_id=i.order_id
    where i.branch_id=p_branch and i.status in('active','refunded','void')
      and i.issued_at>=lo and i.issued_at<hi
      and (oi.item_id is null or not exists(
        select 1 from public.business_catalog_items ci where ci.item_id=oi.item_id));

  -- A product order item must have an inventory issue movement. Old product
  -- invoices without canonical order lines stay explicitly uncosted.
  with expected as (
    select i.invoice_id,oi.item_id,sum(oi.quantity)::bigint quantity
    from public.business_invoices i
    join public.business_order_items oi on oi.order_id=i.order_id
    join public.business_catalog_items ci on ci.item_id=oi.item_id and ci.item_type='product'
    where i.branch_id=p_branch and i.status in('active','refunded')
      and i.issued_at>=lo and i.issued_at<hi
    group by i.invoice_id,oi.item_id
  ), observed as (
    select invoice_id,item_id,sum(before_quantity-after_quantity)::bigint quantity
    from public.business_inventory_movements
    where branch_id=p_branch and event_type='pos_sale' and invoice_id is not null
    group by invoice_id,item_id
  )
  select coalesce(sum(greatest(e.quantity-coalesce(o.quantity,0),0)),0)
    into missing_product_movement
    from expected e left join observed o using(invoice_id,item_id);
  select missing_product_movement+
      count(*) filter(where i.sale_type='product' and not exists(
        select 1 from public.business_order_items oi where oi.order_id=i.order_id))
    into missing_product_movement
    from public.business_invoices i
    where i.branch_id=p_branch and i.status in('active','refunded')
      and i.issued_at>=lo and i.issued_at<hi;

  -- Service revenue is not considered cost-complete while an invoiced service
  -- unit lacks a completed physical work record. Material recipes are evaluated
  -- separately by the FIFO cost context above.
  with expected as (
    select i.invoice_id,sum(oi.quantity)::bigint quantity
    from public.business_invoices i
    join public.business_order_items oi on oi.order_id=i.order_id
    join public.business_catalog_items ci on ci.item_id=oi.item_id and ci.item_type='service'
    where i.branch_id=p_branch and i.status in('active','refunded')
      and i.issued_at>=lo and i.issued_at<hi
    group by i.invoice_id
  ), completed as (
    select w.invoice_id,count(*)::bigint quantity
    from private.cashier_service_worklines w
    join public.business_orders o using(order_id)
    where w.branch_id=p_branch and o.status in('completed','delivered')
    group by w.invoice_id
  )
  select coalesce(sum(greatest(e.quantity-coalesce(c.quantity,0),0)),0)
    into missing_service_completion
    from expected e left join completed c using(invoice_id);
  select missing_service_completion+
      count(*) filter(where i.sale_type='service' and not exists(
        select 1 from public.business_order_items oi where oi.order_id=i.order_id))
    into missing_service_completion
    from public.business_invoices i
    where i.branch_id=p_branch and i.status in('active','refunded')
      and i.issued_at>=lo and i.issued_at<hi;

  -- Exact approved payroll snapshots are required for this selected period.
  -- Include commission exactly once from those snapshots; payout ledgers prove
  -- cash settlement only and must never be added again to accrued labor cost.
  select count(*) filter(where s.role<>'owner' and e.staff_id is null),
      count(*) filter(where e.staff_id is not null and e.starts_on<=p_to
        and coalesce(e.ends_on,p_to)>=p_from and not exists(
          select 1 from private.hr_payroll p where p.staff_id=s.user_id
            and p.from_date=p_from and p.to_date=p_to)),
      count(*) filter(where e.staff_id is not null and e.starts_on<=p_to
        and coalesce(e.ends_on,p_to)>=p_from and (select count(*)
          from public.staff_branch_access a2 where a2.user_id=s.user_id)<>1),
      count(p.id),
      count(p.id) filter(where p.snapshot->>'base_earned' is null
        or p.snapshot->>'commission' is null
        or coalesce(jsonb_typeof(p.snapshot->'adjustment_lines')<>'array',true)),
      coalesce(sum((p.snapshot->>'base_earned')::numeric),0),
      coalesce(sum((p.snapshot->>'commission')::numeric),0),
      coalesce(sum((select sum((a.value->>'amount')::numeric)
        from jsonb_array_elements(coalesce(p.snapshot->'adjustment_lines','[]'::jsonb)) a(value)
        where a.value->>'kind'='bonus')),0)
        -coalesce(sum((select sum((a.value->>'amount')::numeric)
        from jsonb_array_elements(coalesce(p.snapshot->'adjustment_lines','[]'::jsonb)) a(value)
        where a.value->>'kind'='deduction')),0)
    into payroll_missing_employment,payroll_missing_snapshot,multi_branch_staff,
      payroll_snapshot_count,payroll_component_issues,payroll_base,payroll_commission,
      payroll_adjustments
    from public.staff_profiles s
    join public.staff_branch_access access on access.user_id=s.user_id and access.branch_id=p_branch
    left join private.hr_employment e on e.staff_id=s.user_id
    left join private.hr_payroll p on p.staff_id=s.user_id
      and p.from_date>=p_from and p.to_date<=p_to
    where s.is_active or e.staff_id is not null;

  -- Any snapshot crossing the selected window makes period allocation ambiguous.
  select count(*) into payroll_partial_snapshot from private.hr_payroll p
    join public.staff_branch_access a on a.user_id=p.staff_id and a.branch_id=p_branch
    where p.from_date<=p_to and p.to_date>=p_from
      and (p.from_date<p_from or p.to_date>p_to);
  payroll_cost:=payroll_base+payroll_commission+payroll_adjustments;

  select coalesce(sum(amount),0) into operating_expenses
    from (
      select e.amount,e.category from public.business_expenses e
        where e.branch_id=p_branch and e.expense_date between p_from and p_to
      union all
      select e.amount,e.category from private.owner_expense_records e
        where e.branch_id=p_branch and e.expense_date between p_from and p_to and e.status<>'void'
    ) x where lower(x.category) not in ('salary','commission');
  select coalesce(sum(amount),0) into payroll_expense_overlap
    from (
      select e.amount,e.category from public.business_expenses e
        where e.branch_id=p_branch and e.expense_date between p_from and p_to
      union all
      select e.amount,e.category from private.owner_expense_records e
        where e.branch_id=p_branch and e.expense_date between p_from and p_to and e.status<>'void'
    ) x where lower(x.category) in ('salary','commission');

  with templates as (
    select recurrence_group,min(expense_date) start_date,max(recurrence_until) until_date,
      min(recurrence_rule) recurrence_rule
    from private.owner_expense_records e where e.branch_id=p_branch
      and e.recurrence_group is not null and e.status<>'void' group by e.recurrence_group
  ), expected as (
    select t.recurrence_group,g.day::date expense_date from templates t
    cross join lateral generate_series(t.start_date::timestamp,t.until_date::timestamp,
      case t.recurrence_rule when 'daily' then interval '1 day'
        when 'weekly' then interval '1 week' when 'monthly' then interval '1 month'
        else interval '1 year' end) g(day)
    where g.day::date between p_from and p_to
  )
  select count(*) into recurring_missing from expected x
    where not exists(select 1 from private.owner_expense_records e
      where e.recurrence_group=x.recurrence_group and e.expense_date=x.expense_date
        and e.status<>'void');

  tax_complete:=coalesce(tax_complete,false);
  cost_complete:=cost_complete and missing_product_movement=0
    and missing_service_completion=0 and unclassified_order_lines=0;
  payroll_complete:=payroll_missing_employment=0 and payroll_missing_snapshot=0
    and multi_branch_staff=0 and payroll_partial_snapshot=0 and payroll_component_issues=0;
  expenses_complete:=recurring_missing=0 and payroll_expense_overlap=0;

  if not tax_complete then blockers:=array_append(blockers,'tax_basis_incomplete'); end if;
  if not coalesce((cost_context->>'cost_coverage_complete')::boolean,false)
     then blockers:=array_append(blockers,'unknown_or_unconfigured_inventory_cost'); end if;
  if missing_product_movement>0 then blockers:=array_append(blockers,'product_stock_movement_missing'); end if;
  if missing_service_completion>0 then blockers:=array_append(blockers,'service_completion_cost_not_yet_assessable'); end if;
  if unclassified_order_lines>0 then blockers:=array_append(blockers,'order_line_cost_classification_missing'); end if;
  if payroll_missing_employment>0 then blockers:=array_append(blockers,'staff_compensation_not_configured'); end if;
  if payroll_missing_snapshot>0 then blockers:=array_append(blockers,'approved_payroll_period_missing'); end if;
  if multi_branch_staff>0 then blockers:=array_append(blockers,'multi_branch_payroll_allocation_missing'); end if;
  if payroll_partial_snapshot>0 then blockers:=array_append(blockers,'payroll_period_crosses_report_boundary'); end if;
  if payroll_component_issues>0 then blockers:=array_append(blockers,'payroll_snapshot_components_incomplete'); end if;
  if payroll_expense_overlap>0 then blockers:=array_append(blockers,'salary_commission_expense_requires_reconciliation'); end if;
  if recurring_missing>0 then blockers:=array_append(blockers,'recurring_expense_occurrence_missing'); end if;

  if payroll_complete and tax_complete and cost_complete and expenses_complete then
    gross_profit:=revenue-cogs;
    net_profit:=gross_profit-payroll_cost-operating_expenses;
    status:='confirmed_from_recorded_period_ledgers';
  else
    status:='unconfirmed_incomplete_period_coverage';
  end if;
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,
    'currency','EGP','status',status,'confirmed',net_profit is not null,
    'revenue_ex_vat',case when tax_complete then coalesce(revenue,0) end,
    'inventory_cogs',case when cost_complete then cogs end,
    'product_cogs_known',cost_context->'product_cogs_known',
    'service_material_cogs_known',cost_context->'service_material_cogs_known',
    'gross_profit',gross_profit,'payroll_cost',case when payroll_complete then payroll_cost end,
    'payroll_base_earned',payroll_base,'payroll_commission_earned',payroll_commission,
    'payroll_adjustments_net',payroll_adjustments,
    'payroll_commission_basis','Included once from approved payroll snapshots; payout ledgers are cash settlement only',
    'operating_expenses',case when expenses_complete then operating_expenses end,
    'net_profit',net_profit,'cost_coverage_percent',cost_context->'cost_coverage_percent',
    'unknown_product_units',cost_context->'product_unknown_cost_units',
    'unknown_service_material_units',cost_context->'service_material_unknown_cost_units',
    'unconfigured_service_units',cost_context->'service_material_unconfigured_units',
    'missing_product_movement_units',missing_product_movement,
    'missing_service_completion_units',missing_service_completion,
    'unclassified_order_lines',unclassified_order_lines,
    'payroll_snapshot_count',payroll_snapshot_count,
    'missing_employment_count',payroll_missing_employment,
    'missing_payroll_snapshot_count',payroll_missing_snapshot,
    'multi_branch_staff_count',multi_branch_staff,
    'recurring_expense_occurrences_missing',recurring_missing,
    'salary_commission_expense_overlap',payroll_expense_overlap,
    'tax_complete',tax_complete,'inventory_cost_complete',cost_complete,
    'payroll_complete',payroll_complete,'expenses_complete',expenses_complete,
    'blockers',to_jsonb(blockers),
    'basis','Invoice-date ex-VAT revenue; FIFO inventory/service-material COGS; approved exact-period payroll snapshots; expense-date operating costs. Cash collection is not profit.');
end $$;
revoke all on function private.owner_finance_profit_assessment(uuid,date,date)
  from public,anon,authenticated,service_role;
create function public.get_owner_finance_profit_assessment(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_finance_profit_assessment(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_finance_profit_assessment(uuid,date,date)
  from public,anon;
grant execute on function public.get_owner_finance_profit_assessment(uuid,date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
