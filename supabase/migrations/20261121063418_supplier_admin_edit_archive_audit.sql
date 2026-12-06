alter table public.business_suppliers
  add column if not exists address text not null default '' check (length(address) <= 500),
  add column if not exists contact_name text not null default '' check (length(contact_name) <= 120),
  add column if not exists notes text not null default '' check (length(notes) <= 2000),
  add column if not exists updated_at timestamptz not null default now(),
  add column if not exists updated_by uuid;

create table if not exists private.business_supplier_mutation_requests (
  request_id uuid primary key,
  supplier_id uuid not null references public.business_suppliers(supplier_id),
  branch_id uuid not null references public.business_branches(branch_id),
  action text not null check (action in ('update','archive','reactivate')),
  request_payload jsonb not null,
  result jsonb not null,
  actor_id uuid not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.business_supplier_mutation_requests enable row level security;
revoke all on private.business_supplier_mutation_requests from public, anon, authenticated, service_role;

create or replace function private.manage_inventory_supplier(
  p_request uuid, p_supplier uuid, p_branch uuid, p_action text,
  p_payload jsonb default '{}'::jsonb,
  p_expected_updated_at timestamptz default null,
  p_reason text default null
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare
  actor uuid := auth.uid(); old_row public.business_suppliers%rowtype;
  new_row public.business_suppliers%rowtype;
  request_row private.business_supplier_mutation_requests%rowtype;
  normalized jsonb; before_snapshot jsonb; after_snapshot jsonb; result jsonb;
begin
  if actor is null or p_request is null or p_supplier is null or p_branch is null
     or not coalesce(private.can_inventory_branch(p_branch), false) then
    raise exception 'Inventory branch access required' using errcode='42501';
  end if;
  if p_action not in ('update','archive','reactivate') then raise exception 'Unsupported supplier action' using errcode='22023'; end if;
  if p_reason is null or length(trim(p_reason)) not between 5 and 300 then raise exception 'A change reason is required' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request::text,0));
  select * into request_row from private.business_supplier_mutation_requests where request_id=p_request;
  if found then
    if request_row.supplier_id<>p_supplier or request_row.branch_id<>p_branch or request_row.action<>p_action
       or request_row.request_payload<>coalesce(p_payload,'{}'::jsonb) or request_row.actor_id<>actor then
      raise exception 'Supplier request id already used for another change' using errcode='23505';
    end if;
    return request_row.result;
  end if;
  select * into old_row from public.business_suppliers where supplier_id=p_supplier and branch_id=p_branch for update;
  if not found then raise exception 'Supplier not found in this branch' using errcode='P0002'; end if;
  if p_action='update' then
    if p_expected_updated_at is null or old_row.updated_at<>p_expected_updated_at then raise exception 'Supplier changed; reload before editing' using errcode='40001'; end if;
    if jsonb_typeof(p_payload) is distinct from 'object' or jsonb_object_length(p_payload)<>6
       or not (p_payload ?& array['name','phone','tax_reference','address','contact_name','notes']) then raise exception 'Invalid supplier fields' using errcode='22023'; end if;
    if length(trim(coalesce(p_payload->>'name',''))) not between 2 and 120 or length(coalesce(p_payload->>'phone',''))>60
       or length(coalesce(p_payload->>'tax_reference',''))>100 or length(coalesce(p_payload->>'address',''))>500
       or length(coalesce(p_payload->>'contact_name',''))>120 or length(coalesce(p_payload->>'notes',''))>2000 then raise exception 'Supplier field length is invalid' using errcode='22023'; end if;
    normalized:=jsonb_build_object('name',trim(p_payload->>'name'),'phone',trim(coalesce(p_payload->>'phone','')),
      'tax_reference',trim(coalesce(p_payload->>'tax_reference','')),'address',trim(coalesce(p_payload->>'address','')),
      'contact_name',trim(coalesce(p_payload->>'contact_name','')),'notes',trim(coalesce(p_payload->>'notes','')));
    before_snapshot:=jsonb_build_object('name',old_row.name,'phone',old_row.phone,'tax_reference',old_row.tax_reference,
      'address',old_row.address,'contact_name',old_row.contact_name,'notes',old_row.notes,'is_active',old_row.is_active);
    update public.business_suppliers set name=normalized->>'name',phone=normalized->>'phone',tax_reference=normalized->>'tax_reference',
      address=normalized->>'address',contact_name=normalized->>'contact_name',notes=normalized->>'notes',updated_at=clock_timestamp(),updated_by=actor
      where supplier_id=p_supplier returning * into new_row;
  else
    if p_payload is distinct from '{}'::jsonb then raise exception 'Archive actions do not accept supplier fields' using errcode='22023'; end if;
    if p_action='archive' and old_row.is_active then
      update public.business_suppliers set is_active=false,updated_at=clock_timestamp(),updated_by=actor where supplier_id=p_supplier returning * into new_row;
    elsif p_action='reactivate' and not old_row.is_active then
      update public.business_suppliers set is_active=true,updated_at=clock_timestamp(),updated_by=actor where supplier_id=p_supplier returning * into new_row;
    else new_row:=old_row; end if;
    before_snapshot:=jsonb_build_object('name',old_row.name,'is_active',old_row.is_active); normalized:='{}'::jsonb;
  end if;
  after_snapshot:=jsonb_build_object('name',new_row.name,'phone',new_row.phone,'tax_reference',new_row.tax_reference,
    'address',new_row.address,'contact_name',new_row.contact_name,'notes',new_row.notes,'is_active',new_row.is_active);
  result:=jsonb_build_object('supplier_id',new_row.supplier_id,'updated_at',new_row.updated_at,'is_active',new_row.is_active,'action',p_action);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data,reason)
    values(actor::text,actor,case p_action when 'update' then 'update_supplier' when 'archive' then 'archive_supplier' else 'reactivate_supplier' end,
      'business_suppliers',p_supplier::text,p_branch,before_snapshot,after_snapshot,trim(p_reason));
  insert into private.business_supplier_mutation_requests(request_id,supplier_id,branch_id,action,request_payload,result,actor_id)
    values(p_request,p_supplier,p_branch,p_action,coalesce(p_payload,'{}'::jsonb),result,actor);
  return result;
end $$;
revoke all on function private.manage_inventory_supplier(uuid,uuid,uuid,text,jsonb,timestamptz,text) from public,anon,authenticated,service_role;
grant execute on function private.manage_inventory_supplier(uuid,uuid,uuid,text,jsonb,timestamptz,text) to authenticated;
create or replace function public.manage_inventory_supplier(p_request uuid,p_supplier uuid,p_branch uuid,p_action text,
  p_payload jsonb default '{}'::jsonb,p_expected_updated_at timestamptz default null,p_reason text default null)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select private.manage_inventory_supplier(p_request,p_supplier,p_branch,p_action,p_payload,p_expected_updated_at,p_reason) $$;
revoke all on function public.manage_inventory_supplier(uuid,uuid,uuid,text,jsonb,timestamptz,text) from public,anon;
grant execute on function public.manage_inventory_supplier(uuid,uuid,uuid,text,jsonb,timestamptz,text) to authenticated;

create or replace function private.inventory_context(p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare selected uuid; branches jsonb; products jsonb; suppliers jsonb; purchases jsonb; movements jsonb;
begin
  selected:=coalesce(p_branch,private.default_branch_id());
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
