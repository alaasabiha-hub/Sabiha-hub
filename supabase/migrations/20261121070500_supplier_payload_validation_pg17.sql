-- PostgreSQL does not provide jsonb_object_length(); count object keys safely.
create or replace function private.create_inventory_supplier_profile(p_request uuid,p_branch uuid,p_payload jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); old public.business_suppliers%rowtype; row_out public.business_suppliers%rowtype; normalized jsonb; result jsonb;
begin
 if actor is null or p_request is null or p_branch is null or not coalesce(private.can_inventory_branch(p_branch),false) then
   raise exception 'Inventory branch access required' using errcode='42501';
 end if;
 if jsonb_typeof(p_payload) is distinct from 'object'
    or (select count(*) from jsonb_object_keys(case when jsonb_typeof(p_payload)='object' then p_payload else '{}'::jsonb end))<>6
    or not (p_payload ?& array['name','phone','tax_reference','address','contact_name','notes']) then
   raise exception 'Invalid supplier fields' using errcode='22023';
 end if;
 if length(trim(coalesce(p_payload->>'name',''))) not between 2 and 120 or length(coalesce(p_payload->>'phone',''))>60
    or length(coalesce(p_payload->>'tax_reference',''))>100 or length(coalesce(p_payload->>'address',''))>500
    or length(coalesce(p_payload->>'contact_name',''))>120 or length(coalesce(p_payload->>'notes',''))>2000 then
   raise exception 'Supplier field length is invalid' using errcode='22023';
 end if;
 normalized:=jsonb_build_object('name',trim(p_payload->>'name'),'phone',trim(coalesce(p_payload->>'phone','')),
   'tax_reference',trim(coalesce(p_payload->>'tax_reference','')),'address',trim(coalesce(p_payload->>'address','')),
   'contact_name',trim(coalesce(p_payload->>'contact_name','')),'notes',trim(coalesce(p_payload->>'notes','')));
 perform pg_advisory_xact_lock(hashtextextended(p_request::text,0));
 select * into old from public.business_suppliers where supplier_id=p_request;
 if found then
   if old.branch_id<>p_branch or jsonb_build_object('name',old.name,'phone',old.phone,'tax_reference',old.tax_reference,'address',old.address,'contact_name',old.contact_name,'notes',old.notes)<>normalized then
     raise exception 'Request already used for different supplier' using errcode='23505';
   end if;
   return jsonb_build_object('supplier_id',old.supplier_id,'updated_at',old.updated_at,'is_active',old.is_active);
 end if;
 insert into public.business_suppliers(supplier_id,branch_id,name,phone,tax_reference,address,contact_name,notes,created_by,updated_by)
 values(p_request,p_branch,normalized->>'name',normalized->>'phone',normalized->>'tax_reference',normalized->>'address',normalized->>'contact_name',normalized->>'notes',actor,actor)
 returning * into row_out;
 result:=jsonb_build_object('supplier_id',row_out.supplier_id,'updated_at',row_out.updated_at,'is_active',row_out.is_active);
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
 values(actor::text,actor,'create_supplier','business_suppliers',p_request::text,p_branch,
   jsonb_build_object('name',row_out.name,'phone',row_out.phone,'tax_reference',row_out.tax_reference,'address',row_out.address,'contact_name',row_out.contact_name,'notes',row_out.notes,'is_active',row_out.is_active),'Supplier created');
 return result;
end $$;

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
    if jsonb_typeof(p_payload) is distinct from 'object'
       or (select count(*) from jsonb_object_keys(case when jsonb_typeof(p_payload)='object' then p_payload else '{}'::jsonb end))<>6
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

notify pgrst,'reload schema';
