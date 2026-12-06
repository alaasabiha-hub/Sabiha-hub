begin;

create or replace function private.get_cashier_vehicle_class_catalog(p_branch uuid)
returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  perform private.cashier_cart_actor(p_branch);
  select coalesce(jsonb_agg(jsonb_build_object(
    'class_code',x.class_code,'name_ar',x.name_ar,'name_en',x.name_en,
    'prices',x.prices
  ) order by x.class_code),'[]'::jsonb)
  into result
  from (
    select c.class_code,c.name_ar,c.name_en,
      coalesce(jsonb_object_agg(p.item_id::text,p.price)
        filter (where i.item_id is not null),'{}'::jsonb) prices
    from private.business_vehicle_classes c
    left join private.business_service_vehicle_prices p
      on p.class_code=c.class_code and p.branch_id=p_branch
    left join public.business_catalog_items i
      on i.item_id=p.item_id and i.branch_id=p.branch_id
      and i.item_type='service' and i.is_active
    where c.is_active
    group by c.class_code,c.name_ar,c.name_en
  ) x;
  return jsonb_build_object('classes',result,'quote_only',true,'can_issue',false,
    'branch_id',p_branch,'owner',private.active_staff_role()='owner');
end
$$;

revoke all on function private.get_cashier_vehicle_class_catalog(uuid)
  from public,anon,authenticated,service_role;
grant execute on function private.get_cashier_vehicle_class_catalog(uuid)
  to authenticated;
notify pgrst,'reload schema';
commit;
