begin;

-- Owner-only aggregate analytics; never returns customer, cashier, or employee IDs.
create function private.owner_operational_assistant_analytics(
  p_branch uuid,p_from date,p_to date
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  lo timestamptz; hi timestamptz; usage_lo timestamptz;
  metrics jsonb;
begin
  if auth.uid() is null
     or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or p_from is null or p_to is null
     or p_to<p_from or p_to-p_from>366 then
    raise exception 'Owner analytics access or period is invalid' using errcode='42501';
  end if;
  if not exists(select 1 from public.business_branches where branch_id=p_branch and is_active) then
    raise exception 'Active branch required' using errcode='22023';
  end if;
  lo:=p_from::timestamp at time zone 'Africa/Cairo';
  hi:=(p_to+1)::timestamp at time zone 'Africa/Cairo';
  usage_lo:=(p_to-27)::timestamp at time zone 'Africa/Cairo';

  with payment_totals as (
    select
      count(*) filter(where e.event_type='sale')::bigint sale_count,
      count(*) filter(where e.event_type='refund')::bigint refund_count,
      coalesce(sum(e.amount) filter(where e.event_type='sale'),0)::numeric sale_amount,
      coalesce(sum(e.amount) filter(where e.event_type='refund'),0)::numeric refund_amount
    from public.business_payment_events e
    join public.business_invoices i using(invoice_id)
    where i.branch_id=p_branch and e.created_at>=lo and e.created_at<hi
  ),
  customer_visits as (
    select b.customer_id,count(*) visits
    from public.bookings b
    where b.branch_id=p_branch and b.customer_id is not null
      and b.status='completed' and b.booking_date between p_from and p_to
    group by b.customer_id
  ),
  customer_counts as (
    select
      count(*)::bigint total,
      count(*) filter(where visits=1)::bigint once_count,
      count(*) filter(where visits between 2 and 4)::bigint repeat_count,
      count(*) filter(where visits>=5)::bigint frequent_count
    from customer_visits
  ),
  usage_by_item as (
    select m.item_id,
      sum(greatest(coalesce(m.before_quantity,0)-coalesce(m.after_quantity,0),0))::numeric used_units,
      count(*)::bigint movement_count,
      count(distinct m.created_at::date)::bigint active_days
    from public.business_inventory_movements m
    where m.branch_id=p_branch and m.event_type in('pos_sale','service_use')
      and m.created_at>=usage_lo and m.created_at<hi
    group by m.item_id
  ),
  inventory_candidates as (
    select c.item_id,
      greatest(0,ceil(coalesce(u.used_units,0)/2)-c.stock_quantity)::bigint review_units
    from public.business_catalog_items c
    join usage_by_item u using(item_id)
    where c.branch_id=p_branch and c.item_type='product' and c.is_active
      and c.stock_quantity is not null and u.used_units>0
      and u.movement_count>=20 and u.active_days>=21
  ),
  inventory_summary as (
    select count(*)::bigint candidate_count,
      coalesce(sum(review_units),0)::bigint suggested_units
    from inventory_candidates
  ),
  bookings_by_hour as (
    select b.booking_date,extract(hour from b.booking_time)::int booking_hour,
      count(*)::bigint bookings
    from public.bookings b
    where b.branch_id=p_branch and b.booking_date between p_from and p_to
      and b.status not in('cancelled','completed')
    group by b.booking_date,extract(hour from b.booking_time)
  ),
  staffing_summary as (
    select coalesce(max(bookings),0)::bigint peak_bookings,
      coalesce((array_agg(booking_hour order by bookings desc,booking_date,booking_hour))[1],null)::int peak_hour,
      (select count(*)::bigint from public.bookings b
       where b.branch_id=p_branch and b.booking_date between p_from and p_to
         and b.status not in('cancelled','completed'))::bigint scheduled_count,
      (select count(*)::bigint from public.bookings b
       where b.branch_id=p_branch and b.booking_date between p_from and p_to
         and b.status not in('cancelled','completed')
         and cardinality(b.assigned_staff_ids)>0)::bigint assigned_count
    from bookings_by_hour
  ),
  till_summary as (
    select
      coalesce((select sum(case when e.event_type='sale' then e.amount else -e.amount end)
        from public.business_payment_events e join public.business_invoices i using(invoice_id)
        where i.branch_id=p_branch and e.method='cash' and e.created_at>=lo and e.created_at<hi),0)::numeric cash_payments,
      coalesce((select sum(case when m.movement_type='deposit' then m.amount else -m.amount end)
        from public.business_shift_cash_movements m join public.business_cashier_shifts s using(shift_id)
        where s.branch_id=p_branch and m.created_at>=lo and m.created_at<hi),0)::numeric cash_movements,
      (select count(*)::bigint from public.business_payment_events e join public.business_invoices i using(invoice_id)
        where i.branch_id=p_branch and e.method='cash' and e.created_at>=lo and e.created_at<hi)::bigint payment_count,
      (select count(*)::bigint from public.business_shift_cash_movements m join public.business_cashier_shifts s using(shift_id)
        where s.branch_id=p_branch and m.created_at>=lo and m.created_at<hi)::bigint movement_count
  )
  select jsonb_agg(jsonb_build_object(
    'code',code,'value',value,'unit',unit,
    'source','get_owner_operational_assistant_analytics',
    'count',n,'basis',basis
  ) order by ordinal) into metrics
  from (
    select 1 ordinal,'refund_review_rate' code,
      case when p.sale_count>=10 and p.refund_amount<=p.sale_amount
        then round(100*p.refund_amount/nullif(p.sale_amount,0),2) end value,
      'percent' unit,p.sale_count+p.refund_count n,'window' basis from payment_totals p
    union all
    select 2,'refund_review_events',
      case when p.sale_count>=10 and p.refund_count>=5 and p.refund_amount/nullif(p.sale_amount,0)>0.20 then p.refund_count else 0 end,
      'count',p.sale_count+p.refund_count,'window' from payment_totals p
    union all
    select 3,'refund_payment_events',p.refund_count,'count',p.sale_count+p.refund_count,'window' from payment_totals p
    union all
    select 4,'sale_payment_events',p.sale_count,'count',p.sale_count+p.refund_count,'window' from payment_totals p
    union all
    select 5,'customer_segment_customers',
      case when c.total>=20 then c.once_count end,'count',c.total,'window' from customer_counts c
    union all
    select 6,'customer_segment_repeat',
      case when c.total>=20 then c.repeat_count end,'count',c.total,'window' from customer_counts c
    union all
    select 7,'customer_segment_frequent',
      case when c.total>=20 then c.frequent_count end,'count',c.total,'window' from customer_counts c
    union all
    select 8,'inventory_review_products',
      case when (select coalesce(sum(movement_count),0) from usage_by_item)>=20
        then i.candidate_count end,'count',
      (select coalesce(sum(movement_count),0) from usage_by_item),'rolling_28_days' from inventory_summary i
    union all
    select 9,'inventory_review_units_14d',
      case when (select coalesce(sum(movement_count),0) from usage_by_item)>=20
        then i.suggested_units end,'count',
      (select coalesce(sum(movement_count),0) from usage_by_item),'rolling_28_days' from inventory_summary i
    union all
    select 10,'staffing_peak_bookings_per_hour',
      case when s.scheduled_count>=10 then s.peak_bookings end,'count',s.scheduled_count,'window' from staffing_summary s
    union all
    select 11,'staffing_peak_hour',
      case when s.scheduled_count>=10 then s.peak_hour end,'count',s.scheduled_count,'window' from staffing_summary s
    union all
    select 12,'staffing_assignment_coverage',
      case when s.scheduled_count>=10 then round(100.0*s.assigned_count/nullif(s.scheduled_count,0),2) end,
      'percent',s.scheduled_count,'window' from staffing_summary s
    union all
    select 13,'till_recorded_cash_net',t.cash_payments,'EGP',t.payment_count,'window' from till_summary t
    union all
    select 14,'till_recorded_cash_movements_net',t.cash_movements,'EGP',t.movement_count,'window' from till_summary t
    union all
    select 15,'till_partial_net_flow',t.cash_payments+t.cash_movements,'EGP',
      t.payment_count+t.movement_count,'window' from till_summary t
  ) facts;

  return jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch',
    'from',p_from,'to',p_to,'currency','EGP','metrics',metrics,
    'limitations',jsonb_build_array(
      'refund_threshold_is_branch_period_review_signal_not_fraud_finding',
      'customer_segments_are_completed_bookings_proxy_and_suppressed_below_20',
      'inventory_units_are_14_day_review_targets_not_purchase_orders_or_lead_time_forecasts',
      'staffing_metrics_are_booking_pressure_not_headcount_recommendations',
      'till_flow_excludes_bank_cash_and_non_shift_disbursements'
    ));
end $$;
revoke all on function private.owner_operational_assistant_analytics(uuid,date,date)
  from public,anon,authenticated,service_role;

create function public.get_owner_operational_assistant_analytics(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_operational_assistant_analytics(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_operational_assistant_analytics(uuid,date,date)
  from public,anon,service_role;
grant execute on function public.get_owner_operational_assistant_analytics(uuid,date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
