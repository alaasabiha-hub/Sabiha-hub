create or replace function private.inventory_context(p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare selected uuid; branches jsonb; products jsonb; suppliers jsonb; purchases jsonb; movements jsonb;
begin
  selected:=coalesce(p_branch,public.default_branch_id());
  if selected is null or not coalesce(private.can_inventory_branch(selected),false) then raise exception 'Inventory branch access required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('branch_id',branch_id,'name_ar',name_ar,'name_en',name_en) order by is_default desc,name_ar),'[]') into branches from public.business_branches where private.can_inventory_branch(branch_id);
  select coalesce(jsonb_agg(jsonb_build_object('item_id',item_id,'name',name,'stock_quantity',stock_quantity,'is_active',is_active) order by name),'[]') into products from public.business_catalog_items where branch_id=selected and item_type='product';
  select coalesce(jsonb_agg(jsonb_build_object('supplier_id',supplier_id,'branch_id',branch_id,'name',name,'phone',phone,'tax_reference',tax_reference,'address',address,'contact_name',contact_name,'notes',notes,'is_active',is_active,'updated_at',updated_at) order by name),'[]') into suppliers from public.business_suppliers where branch_id=selected;
  select coalesce(jsonb_agg(to_jsonb(p) order by created_at desc),'[]') into purchases from (
    select p.purchase_id,p.invoice_reference,p.status,p.total_cost,p.created_at,p.received_at,p.cancelled_at,p.cancel_reason,s.name supplier_name,
      (select jsonb_agg(jsonb_build_object('name',item_name,'quantity',quantity,'unit_cost',unit_cost) order by item_name) from public.business_purchase_lines l where l.purchase_id=p.purchase_id) lines
    from public.business_purchase_orders p join public.business_suppliers s using(supplier_id) where p.branch_id=selected order by p.created_at desc limit 100) p;
  select coalesce(jsonb_agg(to_jsonb(m) order by created_at desc),'[]') into movements from (
    select m.movement_id,m.event_type,m.before_quantity,m.after_quantity,m.reason,m.created_at,c.name from public.business_inventory_movements m join public.business_catalog_items c using(item_id) where m.branch_id=selected order by m.created_at desc limit 100) m;
  return jsonb_build_object('branch_id',selected,'branches',branches,'products',products,'suppliers',suppliers,'purchases',purchases,'movements',movements,'history_limit',100,'currency','EGP');
end $$;
notify pgrst,'reload schema';
