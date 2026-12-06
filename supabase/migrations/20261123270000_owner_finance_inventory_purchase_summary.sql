begin;

create function private.owner_inventory_purchase_summary(
  p_branch uuid,p_from date,p_to date
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare zone_name text; lo timestamptz; hi timestamptz;
  received_count bigint; received_value numeric; received_units bigint;
  draft_count bigint; draft_value numeric; supplier_rows jsonb;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner'
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false)
     or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then
    raise exception 'Owner inventory purchase report access or date range is invalid'
      using errcode='42501';
  end if;

  select time_zone into zone_name
  from public.business_branches
  where branch_id=p_branch and is_active;
  if zone_name is null then
    raise exception 'Active finance branch required' using errcode='22023';
  end if;
  lo:=p_from::timestamp at time zone zone_name;
  hi:=(p_to+1)::timestamp at time zone zone_name;

  select count(*),coalesce(sum(p.total_cost),0),
      coalesce(sum((select sum(l.quantity) from public.business_purchase_lines l
        where l.purchase_id=p.purchase_id)),0)
    into received_count,received_value,received_units
  from public.business_inventory_receipts r
  join public.business_purchase_orders p using(purchase_id)
  where r.branch_id=p_branch and p.branch_id=p_branch and p.status='received'
    and r.received_at>=lo and r.received_at<hi;

  select count(*),coalesce(sum(p.total_cost),0)
    into draft_count,draft_value
  from public.business_purchase_orders p
  where p.branch_id=p_branch and p.status='draft'
    and p.created_at>=lo and p.created_at<hi;

  select coalesce(jsonb_agg(jsonb_build_object(
      'supplier_id',supplier_id,'supplier_name',supplier_name,
      'received_order_count',order_count,'received_inventory_value',inventory_value
    ) order by inventory_value desc,supplier_name),'[]'::jsonb)
    into supplier_rows
  from (
    select s.supplier_id,s.name supplier_name,count(*) order_count,
      sum(p.total_cost) inventory_value
    from public.business_inventory_receipts r
    join public.business_purchase_orders p using(purchase_id)
    join public.business_suppliers s on s.supplier_id=p.supplier_id and s.branch_id=p_branch
    where r.branch_id=p_branch and p.branch_id=p_branch and p.status='received'
      and r.received_at>=lo and r.received_at<hi
    group by s.supplier_id,s.name
    order by sum(p.total_cost) desc,s.name
    limit 50
  ) suppliers;

  return jsonb_build_object(
    'branch_id',p_branch,'from',p_from,'to',p_to,'currency','EGP',
    'received_order_count',received_count,
    'received_inventory_value',received_value,
    'received_units',received_units,
    'draft_order_count',draft_count,
    'draft_order_value',draft_value,
    'by_supplier',supplier_rows,
    'basis','Received purchase-order value by branch-local receipt date is inventory acquisition, not operating expense or proof of cash paid. Drafts are unreceived orders, not payables.'
  );
end $$;

revoke all on function private.owner_inventory_purchase_summary(uuid,date,date)
  from public,anon,authenticated,service_role;

create function public.get_owner_inventory_purchase_summary(
  p_branch uuid,p_from date,p_to date
) returns jsonb
language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_inventory_purchase_summary(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_inventory_purchase_summary(uuid,date,date)
  from public,anon;
grant execute on function public.get_owner_inventory_purchase_summary(uuid,date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
