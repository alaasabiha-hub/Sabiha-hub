-- Explicit branch-scoped owner service and offer management.
-- Legacy default-branch functions remain unchanged for existing clients.

create function private.get_owner_promotions_for_branch(p_branch uuid)
returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
begin
 if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then
   raise exception 'Active owner required' using errcode='42501';
 end if;
 if p_branch is null or not exists(select 1 from public.business_branches where branch_id=p_branch) then
   raise exception 'Selected branch required' using errcode='22023';
 end if;
 return jsonb_build_object(
   'branch_id',p_branch,
   'services',coalesce((select jsonb_agg(to_jsonb(c) order by c.name,c.item_id)
     from public.business_catalog_items c
     where c.branch_id=p_branch and c.item_type='service'),'[]'::jsonb),
   'offers',coalesce((select jsonb_agg(to_jsonb(o) order by o.created_at desc,o.offer_id)
     from public.business_offers o where o.branch_id=p_branch),'[]'::jsonb)
 );
end; $$;

create function public.get_owner_promotions_for_branch(p_branch uuid)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
 select private.get_owner_promotions_for_branch(p_branch);
$$;

create function private.save_service_promotion_for_branch(
 p_request uuid,p_branch uuid,p_service jsonb,p_offer jsonb default null
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare
 b uuid:=p_branch; sid uuid; oid uuid;
 old_service public.business_catalog_items%rowtype;
 old_offer public.business_offers%rowtype;
 prior public.business_promotion_requests%rowtype;
 payload jsonb; result jsonb; v_price numeric; v_duration integer; v_name text;
begin
 if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then
   raise exception 'Active owner required' using errcode='42501';
 end if;
 if p_request is null or b is null or jsonb_typeof(p_service)<>'object' then
   raise exception 'Branch, service and stable request required';
 end if;
 if not exists(select 1 from public.business_branches where branch_id=b) then
   raise exception 'Selected branch required' using errcode='22023';
 end if;
 payload:=jsonb_build_object('branch_id',b,'service',p_service,'offer',p_offer);
 if length(payload::text)>20000 then raise exception 'Promotion payload too large'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_request::text,0));
 select * into prior from public.business_promotion_requests where request_id=p_request;
 if found then
   if prior.actor_id<>auth.uid() or prior.payload<>payload then
     raise exception 'Request payload mismatch';
   end if;
   return prior.result;
 end if;

 v_name:=trim(p_service->>'name');
 v_price:=(p_service->>'price')::numeric;
 v_duration:=(p_service->>'duration_minutes')::integer;
 if v_name is null or length(v_name) not between 2 and 120
    or v_name ~* '(ceramic|سيراميك|paint[[:space:]]*protect|حماية[[:space:]]*الطلاء|ppf)'
    or v_price is null or v_price<0 or v_price>99999999.99 or v_price<>round(v_price,2)
    or v_duration is null or v_duration not between 5 and 480
    or coalesce(p_service->>'resource_key','wash') not in ('wash','polish') then
   raise exception 'Invalid current service, price or duration';
 end if;
 sid:=nullif(p_service->>'item_id','')::uuid;
 if sid is null then
   sid:=gen_random_uuid();
   insert into public.business_catalog_items(
     item_id,branch_id,item_type,name,name_en,description,description_en,price,
     duration_minutes,resource_key,is_active,is_public
   ) values(
     sid,b,'service',v_name,nullif(trim(p_service->>'name_en'),''),
     p_service->>'description',p_service->>'description_en',v_price,v_duration,
     coalesce(p_service->>'resource_key','wash'),
     coalesce((p_service->>'is_active')::boolean,true),
     coalesce((p_service->>'is_public')::boolean,true)
   );
 else
   select * into old_service from public.business_catalog_items where item_id=sid for update;
   if not found or old_service.branch_id<>b or old_service.item_type<>'service' then
     raise exception 'Service does not belong to selected branch';
   end if;
   if old_service.updated_at is distinct from (p_service->>'updated_at')::timestamptz then
     raise exception 'Service changed; refresh before editing' using errcode='40001';
   end if;
   update public.business_catalog_items c set
     name=v_name,name_en=nullif(trim(p_service->>'name_en'),''),
     description=p_service->>'description',description_en=p_service->>'description_en',
     price=v_price,duration_minutes=v_duration,
     resource_key=coalesce(p_service->>'resource_key','wash'),
     is_active=coalesce((p_service->>'is_active')::boolean,true),
     is_public=coalesce((p_service->>'is_public')::boolean,true),updated_at=clock_timestamp()
   where c.item_id=sid and c.branch_id=b;
 end if;

 if p_offer is not null then
   if jsonb_typeof(p_offer)<>'object' or length(trim(p_offer->>'name')) not between 2 and 120
      or coalesce(p_offer->>'category','package') not in ('package','limited','reward')
      or coalesce(p_offer->>'image_asset','wash') not in ('wash','interior','complete') then
     raise exception 'Invalid offer';
   end if;
   if nullif(p_offer->>'compare_price','') is not null
      and ((p_offer->>'compare_price')::numeric<=v_price
        or (p_offer->>'compare_price')::numeric>99999999.99
        or (p_offer->>'compare_price')::numeric<>round((p_offer->>'compare_price')::numeric,2)) then
     raise exception 'Comparison price must exceed actual price';
   end if;
   oid:=nullif(p_offer->>'offer_id','')::uuid;
   if oid is null then
     oid:=gen_random_uuid();
     insert into public.business_offers(
       offer_id,branch_id,name,name_en,description,description_en,offer_type,catalog_item_id,
       presentation_category,compare_price,image_asset,is_active,is_public,starts_at,ends_at
     ) values(
       oid,b,trim(p_offer->>'name'),p_offer->>'name_en',p_offer->>'description',
       p_offer->>'description_en','product_bundle',sid,coalesce(p_offer->>'category','package'),
       nullif(p_offer->>'compare_price','')::numeric,coalesce(p_offer->>'image_asset','wash'),
       coalesce((p_offer->>'is_active')::boolean,false),
       coalesce((p_offer->>'is_public')::boolean,false),
       nullif(p_offer->>'starts_at','')::timestamptz,nullif(p_offer->>'ends_at','')::timestamptz
     );
   else
     select * into old_offer from public.business_offers where offer_id=oid for update;
     if not found or old_offer.branch_id<>b then
       raise exception 'Offer does not belong to selected branch';
     end if;
     if old_offer.updated_at is distinct from (p_offer->>'updated_at')::timestamptz then
       raise exception 'Offer changed; refresh before editing' using errcode='40001';
     end if;
     update public.business_offers o set
       name=trim(p_offer->>'name'),name_en=p_offer->>'name_en',
       description=p_offer->>'description',description_en=p_offer->>'description_en',
       catalog_item_id=sid,presentation_category=coalesce(p_offer->>'category','package'),
       compare_price=nullif(p_offer->>'compare_price','')::numeric,
       image_asset=coalesce(p_offer->>'image_asset','wash'),
       is_active=coalesce((p_offer->>'is_active')::boolean,false),
       is_public=coalesce((p_offer->>'is_public')::boolean,false),
       starts_at=nullif(p_offer->>'starts_at','')::timestamptz,
       ends_at=nullif(p_offer->>'ends_at','')::timestamptz,updated_at=clock_timestamp()
     where o.offer_id=oid and o.branch_id=b;
   end if;
 end if;
 result:=jsonb_build_object('branch_id',b,'service_id',sid,'offer_id',oid);
 insert into public.business_promotion_requests(request_id,actor_id,payload,result)
 values(p_request,auth.uid(),payload,result);
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
 values(auth.uid()::text,auth.uid(),'save_service_promotion','business_catalog_items',sid::text,b,
   jsonb_build_object('price_egp',v_price,'offer_id',oid));
 return result;
end; $$;

create function public.save_service_promotion_for_branch(
 p_request uuid,p_branch uuid,p_service jsonb,p_offer jsonb default null
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.save_service_promotion_for_branch(p_request,p_branch,p_service,p_offer);
$$;

revoke all on function private.get_owner_promotions_for_branch(uuid),public.get_owner_promotions_for_branch(uuid),
 private.save_service_promotion_for_branch(uuid,uuid,jsonb,jsonb),public.save_service_promotion_for_branch(uuid,uuid,jsonb,jsonb)
 from public,anon,service_role;
grant execute on function public.get_owner_promotions_for_branch(uuid),
 public.save_service_promotion_for_branch(uuid,uuid,jsonb,jsonb) to authenticated;
-- The invoker wrappers need these execute grants. The private implementations
-- independently require the active owner role and selected branch on every call.
grant execute on function private.get_owner_promotions_for_branch(uuid),
 private.save_service_promotion_for_branch(uuid,uuid,jsonb,jsonb) to authenticated;

notify pgrst,'reload schema';
