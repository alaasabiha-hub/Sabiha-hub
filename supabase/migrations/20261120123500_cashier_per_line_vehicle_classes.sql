begin;

-- Keep catalogue identity, quantities and worker assignments server-verified;
-- add only an optional vehicle class per service line. No client price is
-- accepted. Legacy one-class drafts continue to use the existing fallback.
do $$
declare d text; old text; replacement text;
begin
  d:=pg_get_functiondef('private.quote_cashier_cart(uuid,jsonb,text,numeric)'::regprocedure);
  old:=$q$or(select count(*)from jsonb_object_keys(item))<>3$q$;
  replacement:=$q$or(select count(*)from jsonb_object_keys(item))not in(3,4) or (select count(*)from jsonb_object_keys(item)as keys(key) where key not in('item_id','quantity','staff_ids','vehicle_class_code'))>0 or (item?'vehicle_class_code' and jsonb_typeof(item->'vehicle_class_code')is distinct from'string')$q$;
  if position(old in d)=0 then raise exception 'Cashier line validation changed; inspect before per-line vehicle migration'; end if;
  d:=replace(d,old,replacement);
  old:=$q$'staff_ids',to_jsonb(staff),'commission_estimate'$q$;
  replacement:=$q$'staff_ids',to_jsonb(staff),'vehicle_class_code',item->>'vehicle_class_code','commission_estimate'$q$;
  if position(old in d)=0 then raise exception 'Cashier prepared line layout changed'; end if;
  d:=replace(d,old,replacement);
  execute d;
end $$;

do $$
declare d text; old text; replacement text;
begin
  d:=pg_get_functiondef('private.quote_cashier_cart_reviewed(uuid,jsonb,text,numeric)'::regprocedure);
  old:='vehicle_id uuid;vehicle_class text;selected_class text;vehicle_price numeric;unbound_services integer:=0;';
  replacement:='vehicle_id uuid;vehicle_class text;selected_class text;line_class text;vehicle_price numeric;unbound_services integer:=0;';
  if position(old in d)=0 then raise exception 'Reviewed quote declaration changed'; end if;
  d:=replace(d,old,replacement);
  old:=$q$if source->>'item_type'='service' then
   if vehicle_class is null then unbound_services:=unbound_services+1; else
    vehicle_price:=case when vehicle_id is not null then private.service_vehicle_price(p_branch,(source->>'item_id')::uuid,vehicle_id) else private.cashier_service_class_price(p_branch,(source->>'item_id')::uuid,vehicle_class) end;
    if vehicle_price is null then raise exception 'No service price exists for the selected vehicle class' using errcode='55000';end if;
    source:=source||jsonb_build_object('unit_price',vehicle_price,'subtotal',vehicle_price*(source->>'quantity')::numeric,'catalog_amount',vehicle_price*(source->>'quantity')::numeric,'vehicle_class_code',vehicle_class);
   end if;
  end if;$q$;
  replacement:=$q$if source->>'item_type'='service' then
   line_class:=nullif(source->>'vehicle_class_code','');
   if vehicle_id is not null then line_class:=vehicle_class; else line_class:=coalesce(line_class,vehicle_class); end if;
   if line_class is null then unbound_services:=unbound_services+1; else
    if not exists(select 1 from private.business_vehicle_classes c where c.class_code=line_class and c.is_active) then raise exception 'Choose an active vehicle class for every service' using errcode='22023';end if;
    vehicle_price:=case when vehicle_id is not null then private.service_vehicle_price(p_branch,(source->>'item_id')::uuid,vehicle_id) else private.cashier_service_class_price(p_branch,(source->>'item_id')::uuid,line_class) end;
    if vehicle_price is null then raise exception 'No service price exists for the selected vehicle class' using errcode='55000';end if;
    source:=source||jsonb_build_object('unit_price',vehicle_price,'subtotal',vehicle_price*(source->>'quantity')::numeric,'catalog_amount',vehicle_price*(source->>'quantity')::numeric,'vehicle_class_code',line_class);
   end if;
  end if;$q$;
  if position(old in d)=0 then raise exception 'Reviewed service pricing block changed'; end if;
  d:=replace(d,old,replacement);
  execute d;
end $$;

-- Classified saves use the line class when present; old callers can still pass
-- one class for all services. Bindings remain attached to customer context.
do $$
declare d text; old text; replacement text;
begin
  d:=pg_get_functiondef('private.save_cashier_classified_reviewed_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text)'::regprocedure);
  old:=$q$if exists(
    select 1 from jsonb_array_elements(coalesce(p_items,'[]'::jsonb)) x
    join public.business_catalog_items i on i.item_id=(x->>'item_id')::uuid
    where i.branch_id=p_branch and i.item_type='service'
  ) and effective_class is null then
    raise exception 'Choose Sedan or SUV to price service lines' using errcode='22023';
  end if;$q$;
  replacement:=$q$if exists(
    select 1 from jsonb_array_elements(coalesce(p_items,'[]'::jsonb)) x
    join public.business_catalog_items i on i.item_id=(x->>'item_id')::uuid
    where i.branch_id=p_branch and i.item_type='service'
      and coalesce(x->>'vehicle_class_code',effective_class) is null
  ) then raise exception 'Choose Sedan or SUV for every service line' using errcode='22023';end if;
  if exists(select 1 from jsonb_array_elements(coalesce(p_items,'[]'::jsonb)) x
    where x?'vehicle_class_code' and not exists(select 1 from private.business_vehicle_classes c
      where c.class_code=x->>'vehicle_class_code' and c.is_active)) then
    raise exception 'Choose an active vehicle class for every service line' using errcode='22023';
  end if;$q$;
  if position(old in d)=0 then raise exception 'Classified draft service requirement changed'; end if;
  d:=replace(d,old,replacement);
  execute d;
end $$;

-- Preliminary drafts stay unpriced and non-issuable, but persist each line's
-- independent Sedan/SUV choice and permit the same service for another car.
do $$
declare d text; old text; replacement text;
begin
  d:=pg_get_functiondef('private.save_cashier_preliminary_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text)'::regprocedure);
  old:=$q$or (select count(*)from jsonb_object_keys(item))<>3$q$;
  replacement:=$q$or (select count(*)from jsonb_object_keys(item))not in(3,4) or (select count(*)from jsonb_object_keys(item)as keys(key) where key not in('item_id','quantity','staff_ids','vehicle_class_code'))>0 or (item?'vehicle_class_code' and jsonb_typeof(item->'vehicle_class_code')is distinct from'string')$q$;
  if position(old in d)=0 then raise exception 'Preliminary line validation changed'; end if;
  d:=replace(d,old,replacement);
  -- The current QA function already calls the shared eligibility helper,
  -- which covers both Auth-linked and operational-only workers.
  if position('private.operational_worker_is_eligible(worker_id,p_branch)' in d)=0 then
    raise exception 'Preliminary worker eligibility is not using the approved worker helper';
  end if;
  old:=$q$if (select count(*) from jsonb_array_elements(p_items) z
      where z.value->>'item_id'=ci.item_id::text)>1 then
      raise exception 'Use one line per catalogue item' using errcode='22023';
    end if;$q$;
  replacement:=$q$if (select count(*) from jsonb_array_elements(p_items) z
      where z.value->>'item_id'=ci.item_id::text
        and coalesce(z.value->>'vehicle_class_code','')=coalesce(item->>'vehicle_class_code',''))>1 then
      raise exception 'Use one line per catalogue item and vehicle class' using errcode='22023';
    end if;
    if ci.item_type='service' and coalesce(item->>'vehicle_class_code',p_vehicle_class_code) is not null
       and not exists(select 1 from private.business_vehicle_classes c
         where c.class_code=coalesce(item->>'vehicle_class_code',p_vehicle_class_code) and c.is_active) then
      raise exception 'Choose an active vehicle class for the service' using errcode='22023';
    end if;$q$;
  if position(old in d)=0 then raise exception 'Preliminary duplicate-line guard changed'; end if;
  d:=replace(d,old,replacement);
  old:=$q$'vehicle_class_code',case when ci.item_type='service' then p_vehicle_class_code else null end,$q$;
  replacement:=$q$'vehicle_class_code',case when ci.item_type='service' then coalesce(item->>'vehicle_class_code',p_vehicle_class_code) else null end,$q$;
  if position(old in d)=0 then raise exception 'Preliminary line class snapshot changed'; end if;
  d:=replace(d,old,replacement);
  execute d;
end $$;

notify pgrst,'reload schema';
commit;
