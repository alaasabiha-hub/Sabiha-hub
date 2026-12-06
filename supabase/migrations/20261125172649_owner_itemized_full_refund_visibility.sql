-- Item-level owner report built from immutable cashier quote snapshots.
-- Legacy order lines are returned with their true gross line subtotal only;
-- the old invoice-level discount is deliberately not spread across them.
create or replace function private.admin_console_itemized_sales_mix(
  p_from_local timestamp without time zone,
  p_to_local timestamp without time zone,
  p_branch uuid,
  p_employee uuid,
  p_service text,
  p_method text,
  p_search text
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  actor uuid:=auth.uid();
  staff_role text:=private.active_staff_role();
  permitted_branches uuid[];
  lo timestamptz;
  hi timestamptz;
  boundary timestamp without time zone;
  result jsonb;
begin
  if actor is null or staff_role is null or staff_role not in ('owner','manager','employee') then
    raise exception 'Active staff access required' using errcode='42501';
  end if;
  if p_from_local is null or p_to_local is null or not isfinite(p_from_local)
     or not isfinite(p_to_local) or p_to_local<=p_from_local
     or p_to_local-p_from_local>interval '366 days' then
    raise exception 'Invalid report window';
  end if;
  foreach boundary in array array[p_from_local,p_to_local] loop
    if (boundary at time zone 'Africa/Cairo') at time zone 'Africa/Cairo'<>boundary
       or ((boundary at time zone 'Africa/Cairo')+interval '1 hour') at time zone 'Africa/Cairo'=boundary
       or ((boundary at time zone 'Africa/Cairo')-interval '1 hour') at time zone 'Africa/Cairo'=boundary then
      raise exception 'Ambiguous Cairo boundary';
    end if;
  end loop;
  if p_method is not null and p_method not in ('cash','electronic') then
    raise exception 'Unknown payment method';
  end if;
  if length(coalesce(p_search,''))>120 then raise exception 'Search too long'; end if;
  if staff_role='employee' and p_employee is not null and p_employee<>actor then
    raise exception 'Employee scope denied' using errcode='42501';
  end if;
  if staff_role='employee' and not exists(
    select 1 from public.staff_profiles s where s.user_id=actor and s.is_active
      and s.permissions->>'cashier'='true'
  ) then
    raise exception 'Financial report permission required' using errcode='42501';
  end if;

  select array_agg(b.branch_id) into permitted_branches
    from public.business_branches b
   where staff_role='owner' or exists(
     select 1 from public.staff_branch_access a
      where a.user_id=actor and a.branch_id=b.branch_id
   );
  if p_branch is not null and not coalesce(p_branch=any(permitted_branches),false) then
    raise exception 'Branch access denied' using errcode='42501';
  end if;
  if p_branch is not null then permitted_branches:=array[p_branch]; end if;
  lo:=p_from_local at time zone 'Africa/Cairo';
  hi:=p_to_local at time zone 'Africa/Cairo';

  with invoice_scope as (
    select i.invoice_id,i.order_id,i.branch_id,i.service_name,i.sale_type,i.status,
      i.total,i.issued_at,coalesce(i.display_number,i.invoice_id) invoice_number,
      o.assigned_staff_ids,coalesce(o.customer_phone,'') customer_phone,
      cp.quote,
      case when cp.invoice_id is null then 0 else private.cashier_invoice_refunded_amount(i.invoice_id) end refunds,
      case when cp.invoice_id is null then 0 else private.cashier_invoice_unpaid_credit(i.invoice_id) end credits
    from public.business_invoices i
    left join public.business_orders o on o.order_id=i.order_id
    left join private.cashier_invoice_postings cp on cp.invoice_id=i.invoice_id
    where i.branch_id=any(permitted_branches) and i.issued_at>=lo and i.issued_at<hi
      and (staff_role in ('owner','manager') or exists(
        select 1 from public.business_payment_events e
        join public.business_cashier_shifts s using(shift_id)
        where e.invoice_id=i.invoice_id and s.cashier_id=actor
      ))
      and (p_employee is null
        or private.cashier_invoice_has_staff(i.invoice_id,p_employee)
        or p_employee=any(coalesce(o.assigned_staff_ids,'{}'::uuid[]))
        or exists(select 1 from public.bookings b
          where b.id::text=i.document_snapshot->>'booking_id'
            and p_employee=any(b.assigned_staff_ids) and b.branch_id=any(permitted_branches))
        or exists(select 1 from public.business_payment_events e
          where e.invoice_id=i.invoice_id and e.actor_id=p_employee))
      and (p_service is null or i.service_name=p_service
        or private.cashier_invoice_matches_service(i.invoice_id,p_service))
      and (p_method is null or exists(select 1 from public.business_payment_events e
        where e.invoice_id=i.invoice_id and e.method=p_method and e.event_type='sale'))
      and (coalesce(p_search,'')='' or strpos(lower(i.invoice_id||' '
        ||coalesce(i.display_number,'')||' '||i.service_name||' '
        ||coalesce(o.customer_phone,'')),lower(p_search))>0)
  ), snapshot_lines as (
    select s.invoice_id,s.invoice_number,s.status,s.branch_id,
      line.value->>'item_id' item_id,
      coalesce(line.value->>'item_type','unknown') item_type,
      coalesce(nullif(line.value->>'name',''),nullif(line.value->>'name_en',''),'Unlabelled item') item_name,
      nullif(line.value->>'name_en','') item_name_en,
      (line.value->>'quantity')::numeric quantity,
      ((line.value->>'base_before_discount_exact')::numeric
        +coalesce((line.value->>'original_tax_exact')::numeric,0)) billed_before_discount,
      ((line.value->>'item_discount_exact')::numeric
        +coalesce((line.value->>'invoice_discount_exact')::numeric,0)) discount_amount,
      case when exists(select 1 from private.cashier_full_refunds fr where fr.invoice_id=s.invoice_id)
        then null::numeric else coalesce((line.value->>'refundable_amount')::numeric,
        (line.value->>'line_total_exact')::numeric) end payable_line,
      case when exists(select 1 from private.cashier_full_refunds fr where fr.invoice_id=s.invoice_id)
        then greatest((line.value->>'quantity')::numeric-coalesce(credits.quantity,0),0)
        else coalesce(refunds.quantity,0)::numeric end refunded_quantity,
      case when exists(select 1 from private.cashier_full_refunds fr where fr.invoice_id=s.invoice_id)
        then null::numeric else coalesce(refunds.amount,0)::numeric end refunded_amount,
      coalesce(credits.quantity,0)::numeric credited_quantity,
      coalesce(credits.amount,0)::numeric credited_amount,
      exists(select 1 from private.cashier_full_refunds fr where fr.invoice_id=s.invoice_id) is_full_refund
    from invoice_scope s
    cross join lateral jsonb_array_elements(s.quote->'lines') line(value)
    left join lateral (
      select sum(x.quantity) quantity,sum(x.amount) amount
      from private.cashier_partial_refund_lines x
      where x.invoice_id=s.invoice_id and x.line_id=line.value->>'line_id'
    ) refunds on true
    left join lateral (
      select count(*) quantity,sum(x.amount) amount
      from private.cashier_unpaid_service_credits x
      where x.invoice_id=s.invoice_id and x.line_id=line.value->>'line_id'
    ) credits on true
    where s.quote is not null and (s.status='active' or exists(
      select 1 from private.cashier_full_refunds fr where fr.invoice_id=s.invoice_id
    ))
      and (p_service is null or s.service_name=p_service
        or line.value->>'name'=p_service or line.value->>'name_en'=p_service
        or exists(select 1 from public.business_catalog_items c
          where c.item_id=(line.value->>'item_id')::uuid
            and (c.name=p_service or c.name_en=p_service)))
  ), legacy_lines as (
    select s.invoice_id,s.invoice_number,s.status,s.branch_id,
      x.item_id::text item_id,
      coalesce(c.item_type,'unknown') item_type,
      x.item_name,
      coalesce(nullif(c.name_en,''),x.item_name) item_name_en,
      x.quantity::numeric quantity,x.subtotal::numeric billed_before_discount,
      null::numeric discount_amount,null::numeric payable_line,
      null::numeric refunded_quantity,null::numeric refunded_amount,
      null::numeric credited_quantity,null::numeric credited_amount,false is_full_refund
    from invoice_scope s
    join public.business_order_items x on x.order_id=s.order_id
    left join public.business_catalog_items c on c.item_id=x.item_id
    where s.quote is null and s.status='active'
      and (p_service is null or s.service_name=p_service or x.item_name=p_service
        or c.name=p_service or c.name_en=p_service)
  ), grouped as (
    select source_basis,item_id,item_type,item_name,item_name_en,
      count(distinct invoice_id)::bigint invoice_count,
      sum(quantity) quantity_sold,
      sum(refunded_quantity) quantity_refunded,
      sum(credited_quantity) quantity_credited,
      sum(quantity-coalesce(refunded_quantity,0)-coalesce(credited_quantity,0)) quantity_net,
      sum(billed_before_discount) billed_before_discount,
      sum(discount_amount) discounts,
      sum(refunded_amount) refunds,
      sum(credited_amount) unpaid_credits,
      case when source_basis='cashier_snapshot'
        then sum(payable_line-coalesce(refunded_amount,0)-coalesce(credited_amount,0))
        else null end net_invoice_value
    from (
      select case when is_full_refund then 'cashier_full_refund_line_value_unallocated'
        else 'cashier_snapshot' end::text source_basis,* from snapshot_lines
      union all
      select 'legacy_order_line_gross_only'::text source_basis,* from legacy_lines
    ) lines
    group by source_basis,item_id,item_type,item_name,item_name_en
  ), snapshot_totals as (
    select count(distinct s.invoice_id)::bigint itemized_invoice_count,
      coalesce(sum(s.total-s.refunds-s.credits) filter(where s.status='active'),0) itemized_net_invoice_value
    from invoice_scope s where s.quote is not null and (s.status='active' or exists(
      select 1 from private.cashier_full_refunds fr where fr.invoice_id=s.invoice_id
    ))
  ), snapshot_line_totals as (
    select coalesce(sum(l.payable_line-l.refunded_amount-l.credited_amount),0) line_net_value
    from snapshot_lines l
  ), all_totals as (
    select count(*) filter(where status='active')::bigint scoped_active_invoice_count,
      coalesce(sum(total-refunds-credits) filter(where status='active'),0) scoped_net_invoice_value,
      count(*) filter(where status='active' and quote is null)::bigint unitemized_invoice_count,
      coalesce(sum(total-refunds-credits) filter(where status='active' and quote is null),0) unitemized_net_invoice_value
    from invoice_scope
  )
  select jsonb_build_object(
    'kind','itemized_sales_mix_v1',
    'basis','immutable_cashier_quote_lines_after_line_discounts_and_returns',
    'legacy_basis','recorded_order_item_subtotal_before_invoice_discount',
    'net_invoice_value_is_null_for_legacy_lines',true,
    'items',coalesce((select jsonb_agg(to_jsonb(g) order by g.net_invoice_value desc nulls last,g.item_name)
      from grouped g),'[]'::jsonb),
    'itemized_invoice_count',st.itemized_invoice_count,
    'itemized_net_invoice_value',st.itemized_net_invoice_value,
    'itemized_line_net_value',lt.line_net_value,
    'line_rounding_or_snapshot_difference',st.itemized_net_invoice_value-lt.line_net_value,
    'scoped_active_invoice_count',a.scoped_active_invoice_count,
    'scoped_net_invoice_value',a.scoped_net_invoice_value,
    'unitemized_invoice_count',a.unitemized_invoice_count,
    'unitemized_net_invoice_value',a.unitemized_net_invoice_value,
    'legacy_discounts_not_allocated',true,
    'partial_refunds_and_unpaid_service_credits_subtracted_by_original_line',true,
    'full_refund_line_amount_is_unallocated',true,
    'invoice_header_discount_not_reallocated_to_legacy_lines',true
  ) into result
  from snapshot_totals st cross join snapshot_line_totals lt cross join all_totals a;
  return result;
end;
$$;

create or replace function public.get_admin_console_itemized_sales_mix(
  p_from_local timestamp without time zone,
  p_to_local timestamp without time zone,
  p_branch uuid default null,
  p_employee uuid default null,
  p_service text default null,
  p_method text default null,
  p_search text default ''
) returns jsonb
language sql stable security invoker set search_path=pg_catalog as $$
  select private.admin_console_itemized_sales_mix($1,$2,$3,$4,$5,$6,$7)
$$;

revoke all on function private.admin_console_itemized_sales_mix(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.admin_console_itemized_sales_mix(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)
  to authenticated;
revoke all on function public.get_admin_console_itemized_sales_mix(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)
  from public,anon;
grant execute on function public.get_admin_console_itemized_sales_mix(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)
  to authenticated;

notify pgrst,'reload schema';
