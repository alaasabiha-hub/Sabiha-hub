create or replace function private.create_inventory_supplier_profile(p_request uuid,p_branch uuid,p_payload jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); old public.business_suppliers%rowtype; row_out public.business_suppliers%rowtype; normalized jsonb; result jsonb;
begin
 if actor is null or p_request is null or p_branch is null or not coalesce(private.can_inventory_branch(p_branch),false) then
   raise exception 'Inventory branch access required' using errcode='42501';
 end if;
 if jsonb_typeof(p_payload) is distinct from 'object' or jsonb_object_length(p_payload)<>6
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
revoke all on function private.create_inventory_supplier_profile(uuid,uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function private.create_inventory_supplier_profile(uuid,uuid,jsonb) to authenticated;
create or replace function public.create_inventory_supplier_profile(p_request uuid,p_branch uuid,p_payload jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$ select private.create_inventory_supplier_profile(p_request,p_branch,p_payload) $$;
revoke all on function public.create_inventory_supplier_profile(uuid,uuid,jsonb) from public,anon;
grant execute on function public.create_inventory_supplier_profile(uuid,uuid,jsonb) to authenticated;
notify pgrst,'reload schema';
