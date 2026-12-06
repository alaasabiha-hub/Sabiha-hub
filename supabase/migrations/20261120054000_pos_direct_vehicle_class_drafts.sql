begin;

-- The POS can price and persist a service draft from an explicitly selected
-- class without inventing a customer or a registered vehicle. This remains a
-- quote-only path; invoice issuance and collection stay behind their existing
-- separate server checks.
create or replace function private.cashier_service_class_price(
  p_branch uuid,
  p_item uuid,
  p_class_code text
) returns numeric
language sql stable security definer set search_path=pg_catalog as $$
  select p.price
  from private.business_service_vehicle_prices p
  join private.business_vehicle_classes c
    on c.class_code=p.class_code and c.is_active
  join public.business_catalog_items i
    on i.item_id=p.item_id and i.branch_id=p.branch_id
  where p.branch_id=p_branch and p.item_id=p_item
    and p.class_code=p_class_code and i.item_type='service' and i.is_active
$$;
revoke all on function private.cashier_service_class_price(uuid,uuid,text)
  from public,anon,authenticated,service_role;

create or replace function private.get_cashier_vehicle_class_catalog(p_branch uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; result jsonb;
begin
  actor:=private.cashier_cart_actor(p_branch);
  select coalesce(jsonb_agg(jsonb_build_object(
    'class_code',x.class_code,'name_ar',x.name_ar,'name_en',x.name_en,
    'prices',x.prices
  ) order by x.class_code),'[]'::jsonb)
  into result
  from (
    select c.class_code,c.name_ar,c.name_en,
      coalesce(jsonb_object_agg(p.item_id::text,p.price)
        filter (where p.item_id is not null),'{}'::jsonb) prices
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
create or replace function public.get_cashier_vehicle_class_catalog(p_branch uuid)
returns jsonb language sql security invoker set search_path=pg_catalog
as $$select private.get_cashier_vehicle_class_catalog(p_branch)$$;
revoke all on function private.get_cashier_vehicle_class_catalog(uuid),
  public.get_cashier_vehicle_class_catalog(uuid)
  from public,anon,authenticated,service_role;
grant execute on function private.get_cashier_vehicle_class_catalog(uuid),
  public.get_cashier_vehicle_class_catalog(uuid) to authenticated;

-- Extend the existing server quote with a selected class. A bound vehicle's
-- class still wins and a mismatching client selection is rejected.
do $$
declare d text;
begin
  d:=pg_get_functiondef('private.quote_cashier_cart_reviewed(uuid,jsonb,text,numeric)'::regprocedure);
  d:=replace(d,
    'vehicle_id uuid;vehicle_class text;vehicle_price numeric;unbound_services integer:=0;',
    'vehicle_id uuid;vehicle_class text;selected_class text;vehicle_price numeric;unbound_services integer:=0;');
  if position('selected_class text' in d)=0 then
    raise exception 'Reviewed quote declaration changed; review direct-class migration';
  end if;
  d:=replace(d,
    'vehicle_id:=nullif(current_setting(''app.sabiha_cashier_vehicle_id'',true),'''')::uuid;'||chr(10)||
    'if vehicle_id is not null and not exists',
    'vehicle_id:=nullif(current_setting(''app.sabiha_cashier_vehicle_id'',true),'''')::uuid;'||chr(10)||
    'selected_class:=nullif(current_setting(''app.sabiha_cashier_vehicle_class_code'',true),'''');'||chr(10)||
    'if vehicle_id is not null and not exists');
  d:=replace(d,
    'if vehicle_id is not null then vehicle_class:=private.cashier_vehicle_class_code(vehicle_id);end if;'||chr(10)||
    'validated:=private.quote_cashier_cart',
    'if vehicle_id is not null then vehicle_class:=private.cashier_vehicle_class_code(vehicle_id);end if;'||chr(10)||
    'if vehicle_class is not null and selected_class is not null and vehicle_class<>selected_class then raise exception ''Selected vehicle class does not match the bound vehicle'' using errcode=''22023'';end if;'||chr(10)||
    'if vehicle_class is null then vehicle_class:=selected_class;end if;'||chr(10)||
    'if vehicle_class is not null and not exists(select 1 from private.business_vehicle_classes c where c.class_code=vehicle_class and c.is_active) then raise exception ''Choose an active vehicle class'' using errcode=''22023'';end if;'||chr(10)||
    'validated:=private.quote_cashier_cart');
  d:=replace(d,
    'if vehicle_id is null then unbound_services:=unbound_services+1; else'||chr(10)||
    '    vehicle_price:=private.service_vehicle_price(p_branch,(source->>''item_id'')::uuid,vehicle_id);',
    'if vehicle_class is null then unbound_services:=unbound_services+1; else'||chr(10)||
    '    vehicle_price:=case when vehicle_id is not null then private.service_vehicle_price(p_branch,(source->>''item_id'')::uuid,vehicle_id) else private.cashier_service_class_price(p_branch,(source->>''item_id'')::uuid,vehicle_class) end;'||chr(10)||
    '    if vehicle_price is null then raise exception ''No service price exists for the selected vehicle class'' using errcode=''55000'';end if;');
  if position('cashier_service_class_price' in d)=0 or position('Selected vehicle class does not match' in d)=0 then
    raise exception 'Reviewed quote class pricing integration missing';
  end if;
  execute d;
end
$$;

-- Versioned and idempotent classified-draft save. The selected class is part
-- of the immutable request and saved payload, never a client-supplied price.
create or replace function private.save_cashier_classified_reviewed_draft(
  p_request uuid,p_draft uuid,p_expected_version integer,p_branch uuid,
  p_items jsonb,p_discount_mode text,p_discount_value numeric,
  p_vehicle_class_code text
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid;oldrow private.cashier_reviewed_drafts;
  prior private.cashier_reviewed_commands;binding private.cashier_draft_subjects;
  payload jsonb;result jsonb;q jsonb;effective_class text;bound_class text;
begin
  actor:=private.cashier_cart_actor(p_branch);
  if p_request is null or p_draft is null or p_expected_version is null or p_expected_version<0 then
    raise exception 'Exact draft and version required' using errcode='22023';
  end if;
  if p_vehicle_class_code is not null and not exists(
    select 1 from private.business_vehicle_classes c
    where c.class_code=p_vehicle_class_code and c.is_active
  ) then raise exception 'Choose an active vehicle class' using errcode='22023';end if;
  payload:=jsonb_build_object('draft',p_draft,'version',p_expected_version,
    'branch',p_branch,'items',p_items,'discount_mode',p_discount_mode,
    'discount_value',p_discount_value,'vehicle_class_code',p_vehicle_class_code);
  perform pg_advisory_xact_lock(hashtextextended('cashier-reviewed-request:'||p_request,0));
  select * into prior from private.cashier_reviewed_commands where request_id=p_request;
  if found then
    if prior.actor_id<>actor then raise exception 'Request unavailable' using errcode='42501';end if;
    if prior.payload<>payload then raise exception 'Immutable request' using errcode='22023';end if;
    return prior.result;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-reviewed-draft:'||p_draft,0));
  select * into oldrow from private.cashier_reviewed_drafts where draft_id=p_draft for update;
  if found and (oldrow.actor_id<>actor or oldrow.branch_id<>p_branch) then
    raise exception 'Draft unavailable' using errcode='42501';
  end if;
  if coalesce(oldrow.version,0)<>p_expected_version then
    raise exception 'Draft version conflict' using errcode='40001';
  end if;
  select * into binding from private.cashier_draft_subjects
    where draft_id=p_draft and actor_id=actor and branch_id=p_branch
      and draft_version=p_expected_version;
  if binding.draft_id is not null then
    bound_class:=private.cashier_vehicle_class_code(binding.car_id);
    if p_vehicle_class_code is not null and bound_class is distinct from p_vehicle_class_code then
      raise exception 'Selected class does not match the confirmed customer vehicle' using errcode='22023';
    end if;
  end if;
  effective_class:=coalesce(bound_class,p_vehicle_class_code);
  if exists(
    select 1 from jsonb_array_elements(coalesce(p_items,'[]'::jsonb)) x
    join public.business_catalog_items i on i.item_id=(x->>'item_id')::uuid
    where i.branch_id=p_branch and i.item_type='service'
  ) and effective_class is null then
    raise exception 'Choose Sedan or SUV to price service lines' using errcode='22023';
  end if;
  perform set_config('app.sabiha_cashier_vehicle_id',coalesce(binding.car_id::text,''),true);
  perform set_config('app.sabiha_cashier_vehicle_class_code',coalesce(effective_class,''),true);
  q:=private.quote_cashier_cart_reviewed(p_branch,p_items,p_discount_mode,p_discount_value);
  result:=jsonb_build_object('draft_id',p_draft,'version',p_expected_version+1,'quote',q);
  insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote,updated_at)
    values(p_draft,actor,p_branch,p_expected_version+1,payload,q,clock_timestamp())
    on conflict(draft_id) do update set version=excluded.version,payload=excluded.payload,
      quote=excluded.quote,updated_at=excluded.updated_at;
  if binding.draft_id is not null then
    update private.cashier_draft_subjects set draft_version=p_expected_version+1,updated_at=clock_timestamp()
      where draft_id=p_draft and actor_id=actor and version=binding.version;
  end if;
  insert into private.cashier_reviewed_commands(request_id,actor_id,payload,result)
    values(p_request,actor,payload,result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data)
    values(actor::text,actor,'cashier_classified_draft_saved','cashier_reviewed_draft',p_draft::text,p_branch,
      jsonb_build_object('version',coalesce(oldrow.version,0)),
      jsonb_build_object('version',p_expected_version+1,'quote_only',true,
        'vehicle_class_code',effective_class));
  return result;
end
$$;
create or replace function public.save_cashier_classified_reviewed_draft(
  p_request uuid,p_draft uuid,p_expected_version integer,p_branch uuid,
  p_items jsonb,p_discount_mode text,p_discount_value numeric,
  p_vehicle_class_code text
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.save_cashier_classified_reviewed_draft(
    p_request,p_draft,p_expected_version,p_branch,p_items,p_discount_mode,
    p_discount_value,p_vehicle_class_code)
$$;
revoke all on function private.save_cashier_classified_reviewed_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text),
  public.save_cashier_classified_reviewed_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text)
  from public,anon,authenticated,service_role;
grant execute on function private.save_cashier_classified_reviewed_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text),
  public.save_cashier_classified_reviewed_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text)
  to authenticated;

-- Reopen/review uses the saved class if the draft is not bound to a vehicle.
do $$
declare d text;
begin
  d:=pg_get_functiondef('private.get_cashier_catalogue_review(uuid,uuid,integer)'::regprocedure);
  if position('perform set_config(''app.sabiha_cashier_vehicle_class_code''' in d)=0 then
    d:=replace(d,
      'perform set_config(''app.sabiha_cashier_vehicle_id'',coalesce(binding.car_id::text,''''),true);'||chr(10)||
      'current_quote:=private.quote_cashier_cart_reviewed',
      'perform set_config(''app.sabiha_cashier_vehicle_id'',coalesce(binding.car_id::text,''''),true);'||chr(10)||
      'perform set_config(''app.sabiha_cashier_vehicle_class_code'',coalesce(d.payload->>''vehicle_class_code'',''''),true);'||chr(10)||
      'current_quote:=private.quote_cashier_cart_reviewed');
  end if;
  if position('perform set_config(''app.sabiha_cashier_vehicle_class_code''' in d)=0 then
    raise exception 'Cashier catalogue review class context not found';
  end if;
  execute d;
end
$$;

notify pgrst,'reload schema';
commit;
