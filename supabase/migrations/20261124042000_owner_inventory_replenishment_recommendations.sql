begin;

-- Owner-only, SKU-level review suggestions. This function never creates a PO.
create function private.owner_inventory_replenishment_recommendations(
  p_branch uuid
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  v_timezone text;
  v_as_of date;
  v_lo timestamptz;
  v_hi timestamptz;
  v_eligible bigint;
  v_items jsonb;
begin
  if auth.uid() is null
     or private.active_staff_role() is distinct from 'owner'
     or p_branch is null then
    raise exception 'Owner inventory recommendation access is invalid' using errcode='42501';
  end if;
  select coalesce(nullif(b.time_zone,''),'Africa/Cairo') into v_timezone
  from public.business_branches b where b.branch_id=p_branch and b.is_active;
  if v_timezone is null then
    raise exception 'Active branch required' using errcode='22023';
  end if;
  v_as_of:=(clock_timestamp() at time zone v_timezone)::date;
  v_lo:=(v_as_of-27)::timestamp at time zone v_timezone;
  v_hi:=(v_as_of+1)::timestamp at time zone v_timezone;

  with usage as (
    select m.item_id,
      sum(greatest(coalesce(m.before_quantity,0)-m.after_quantity,0))::numeric used_units,
      count(*)::bigint movement_count,
      count(distinct (m.created_at at time zone v_timezone)::date)::bigint active_days
    from public.business_inventory_movements m
    where m.branch_id=p_branch
      and m.event_type in('pos_sale','service_use')
      and m.created_at>=v_lo and m.created_at<v_hi
    group by m.item_id
  ), candidates as (
    select c.item_id,c.name name_ar,coalesce(nullif(c.name_en,''),c.name) name_en,
      c.stock_quantity current_stock,u.used_units consumed_units_28d,
      ceil(u.used_units/2)::integer target_stock_14d,
      greatest(0,ceil(u.used_units/2)-c.stock_quantity)::integer units_to_review,
      u.movement_count,u.active_days
    from public.business_catalog_items c
    join usage u using(item_id)
    where c.branch_id=p_branch and c.item_type='product' and c.is_active
      and c.stock_quantity is not null
      and u.used_units>0 and u.movement_count>=5 and u.active_days>=3
  )
  select count(*)::bigint,
    coalesce(jsonb_agg(jsonb_build_object(
      'item_id',item_id,'name_ar',name_ar,'name_en',name_en,
      'current_stock',current_stock,'consumed_units_28d',consumed_units_28d,
      'target_stock_14d',target_stock_14d,'units_to_review',units_to_review,
      'movement_count',movement_count,'active_days',active_days
    ) order by units_to_review desc,name_en,item_id) filter(where units_to_review>0), '[]'::jsonb)
  into v_eligible,v_items from candidates;

  return jsonb_build_object(
    'branch_id',p_branch,'scope','selected_active_branch','as_of',v_as_of,
    'usage_days',28,'target_days',14,'eligible_products',v_eligible,
    'recommendations',v_items,
    'limitations',jsonb_build_array(
      'suggested_units_are_review_quantities_not_purchase_orders',
      'uses_recorded_pos_sale_and_service_use_movements_only',
      'requires_five_movements_across_three_days_per_product',
      'does_not_include_supplier_lead_time_minimums_or_unreceived_orders',
      'current_stock_snapshot_is_compared_with_recent_usage'
    )
  );
end $$;
revoke all on function private.owner_inventory_replenishment_recommendations(uuid)
  from public,anon,authenticated,service_role;

create function private.owner_inventory_replenishment_recommendations_live(
  p_branch uuid
) returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_inventory_replenishment_recommendations(p_branch)
$$;
revoke all on function private.owner_inventory_replenishment_recommendations_live(uuid)
  from public,anon,service_role;
grant execute on function private.owner_inventory_replenishment_recommendations_live(uuid)
  to authenticated;

create function public.get_owner_inventory_replenishment_recommendations(
  p_branch uuid
) returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_inventory_replenishment_recommendations_live(p_branch)
$$;
revoke all on function public.get_owner_inventory_replenishment_recommendations(uuid)
  from public,anon,service_role;
grant execute on function public.get_owner_inventory_replenishment_recommendations(uuid)
  to authenticated;

notify pgrst,'reload schema';
commit;
