begin;

-- A preliminary request is persisted without a financial quote. It may be
-- reopened and edited while tax evidence is pending, but it cannot be issued,
-- collected, or used to earn commission. Existing quote and posting gates are
-- intentionally unchanged.
create or replace function private.save_cashier_preliminary_draft(
  p_request uuid,
  p_draft uuid,
  p_expected_version integer,
  p_branch uuid,
  p_items jsonb,
  p_discount_mode text,
  p_discount_value numeric,
  p_vehicle_class_code text
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid;
  oldrow private.cashier_reviewed_drafts;
  prior private.cashier_reviewed_commands;
  binding private.cashier_draft_subjects;
  item jsonb;
  ci public.business_catalog_items;
  worker_id uuid;
  staff_ids uuid[];
  lines jsonb:='[]'::jsonb;
  payload jsonb;
  result jsonb;
  shell jsonb;
  ordinal integer:=0;
begin
  actor:=private.cashier_cart_actor(p_branch);
  if p_request is null or p_draft is null or p_expected_version is null
     or p_expected_version<0 or jsonb_typeof(p_items)is distinct from'array'
     or jsonb_array_length(p_items)>100 or octet_length(p_items::text)>2097152
     or p_discount_mode is null or p_discount_mode not in('fixed','percentage') or p_discount_value is null
     or p_discount_value::text in('NaN','Infinity','-Infinity')
     or p_discount_value<0 or round(p_discount_value,2)<>p_discount_value
     or (p_discount_mode='percentage' and p_discount_value>100) then
    raise exception 'Valid preliminary draft payload required' using errcode='22023';
  end if;
  if p_discount_value>0 and private.active_staff_role()not in('owner','manager')
     and not exists(select 1 from public.staff_profiles where user_id=actor
       and is_active and permissions->>'invoice_discount'='true') then
    raise exception 'Discount authorization required' using errcode='42501';
  end if;
  if p_vehicle_class_code is not null and not exists(
    select 1 from private.business_vehicle_classes c
    where c.class_code=p_vehicle_class_code and c.is_active
  ) then raise exception 'Choose an active vehicle class' using errcode='22023';end if;

  payload:=jsonb_build_object('operation','preliminary_unpriced_v1',
    'draft',p_draft,'version',p_expected_version,'branch',p_branch,
    'items',p_items,'discount_mode',p_discount_mode,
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
  if binding.draft_id is not null and p_vehicle_class_code is not null
     and private.cashier_vehicle_class_code(binding.car_id) is distinct from p_vehicle_class_code then
    raise exception 'Selected class does not match the confirmed customer vehicle' using errcode='22023';
  end if;

  for item in select value from jsonb_array_elements(p_items) loop
    ordinal:=ordinal+1;
    if jsonb_typeof(item)is distinct from'object'
       or (select count(*)from jsonb_object_keys(item))<>3
       or not(item?&array['item_id','quantity','staff_ids'])
       or jsonb_typeof(item->'quantity')is distinct from'number'
       or (item->>'quantity')!~'^[1-9][0-9]{0,8}$'
       or jsonb_typeof(item->'staff_ids')is distinct from'array' then
      raise exception 'Item identity, integer quantity and staff only; client prices are forbidden' using errcode='22023';
    end if;
    select * into ci from public.business_catalog_items
      where item_id=(item->>'item_id')::uuid and branch_id=p_branch and is_active;
    if not found then raise exception 'Current catalogue item unavailable' using errcode='22023';end if;
    select coalesce(array_agg(value::uuid order by value::uuid),'{}')
      into staff_ids from jsonb_array_elements_text(item->'staff_ids');
    if cardinality(staff_ids)<>(select count(distinct x)from unnest(staff_ids)x)
       or (ci.item_type='product' and cardinality(staff_ids)>0) then
      raise exception 'Distinct service workers only' using errcode='22023';
    end if;
    foreach worker_id in array staff_ids loop
      if not exists(
        select 1 from private.hr_employment e
        join public.staff_profiles s on s.user_id=e.staff_id
        where e.staff_id=worker_id and s.is_active and e.currency='EGP'
          and e.starts_on<=current_date and(e.ends_on is null or e.ends_on>=current_date)
          and (s.role='owner' or exists(select 1 from public.staff_branch_access a
             where a.user_id=worker_id and a.branch_id=p_branch))
      ) then raise exception 'Actual active worker and EGP commission rule required' using errcode='22023';end if;
    end loop;
    if (select count(*) from jsonb_array_elements(p_items) z
      where z.value->>'item_id'=ci.item_id::text)>1 then
      raise exception 'Use one line per catalogue item' using errcode='22023';
    end if;
    lines:=lines||jsonb_build_array(jsonb_build_object(
      'line_id',lpad(ordinal::text,10,'0'),'item_id',ci.item_id,
      'name',ci.name,'name_en',ci.name_en,'item_type',ci.item_type,
      'quantity',(item->>'quantity')::integer,'staff_ids',to_jsonb(staff_ids),
      'vehicle_class_code',case when ci.item_type='service' then p_vehicle_class_code else null end,
      'price_pending',true,'commission_pending',ci.item_type='service'
    ));
  end loop;

  shell:=jsonb_build_object('kind','cashier_preliminary_draft_v1',
    'branch_id',p_branch,'currency','EGP','lines',lines,
    'vehicle_class_code',p_vehicle_class_code,
    'tax_review_required',true,'price_calculated',false,
    'quote_only',true,'can_issue',false,'tax_invoice_enabled',false,
    'payment_enabled',false,'earned_commission',false);
  result:=jsonb_build_object('draft_id',p_draft,'version',p_expected_version+1,
    'quote',shell,'state','preliminary_unpriced','quote_only',true,
    'can_issue',false,'payment_enabled',false);
  insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote,updated_at)
    values(p_draft,actor,p_branch,p_expected_version+1,payload,shell,clock_timestamp())
    on conflict(draft_id) do update set version=excluded.version,payload=excluded.payload,
      quote=excluded.quote,updated_at=excluded.updated_at;
  if binding.draft_id is not null then
    update private.cashier_draft_subjects set draft_version=p_expected_version+1,updated_at=clock_timestamp()
      where draft_id=p_draft and actor_id=actor and version=binding.version;
  end if;
  insert into private.cashier_reviewed_commands(request_id,actor_id,payload,result)
    values(p_request,actor,payload,result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data)
    values(actor::text,actor,'cashier_preliminary_draft_saved','cashier_reviewed_draft',p_draft::text,p_branch,
      jsonb_build_object('version',coalesce(oldrow.version,0)),
      jsonb_build_object('version',p_expected_version+1,'unpriced',true,
        'tax_review_required',true,'can_issue',false,'payment_enabled',false));
  return result;
end
$$;

create or replace function public.save_cashier_preliminary_draft(
  p_request uuid,p_draft uuid,p_expected_version integer,p_branch uuid,
  p_items jsonb,p_discount_mode text,p_discount_value numeric,p_vehicle_class_code text
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.save_cashier_preliminary_draft(p_request,p_draft,p_expected_version,
    p_branch,p_items,p_discount_mode,p_discount_value,p_vehicle_class_code)
$$;
revoke all on function private.save_cashier_preliminary_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text),
  public.save_cashier_preliminary_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text)
  from public,anon,authenticated,service_role;
grant execute on function private.save_cashier_preliminary_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text),
  public.save_cashier_preliminary_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text)
  to authenticated;

create or replace function private.list_cashier_open_drafts(
  p_branch uuid,p_before_time timestamptz default null,p_before_id uuid default null
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid;rows jsonb;more boolean;
begin
  actor:=private.cashier_cart_actor(p_branch);
  if (p_before_time is null)<>(p_before_id is null) then
    raise exception 'Complete cursor required' using errcode='22023';
  end if;
  with candidates as (
    select d.*,b.subject_snapshot,p.invoice_id,i.display_number,i.status invoice_status
    from private.cashier_reviewed_drafts d
    left join private.cashier_draft_subjects b
      on b.draft_id=d.draft_id and b.actor_id=actor
    left join private.cashier_invoice_postings p on p.draft_id=d.draft_id
    left join public.business_invoices i on i.invoice_id=p.invoice_id
    where d.actor_id=actor and d.branch_id=p_branch
      and not exists(select 1 from private.cashier_draft_cancellations x where x.draft_id=d.draft_id)
      and (p_before_time is null or(d.updated_at,d.draft_id)<(p_before_time,p_before_id))
    order by d.updated_at desc,d.draft_id desc limit 51
  ), page as(select * from candidates order by updated_at desc,draft_id desc limit 50)
  select coalesce((select jsonb_agg(jsonb_build_object(
      'draft_id',draft_id,'version',version,'updated_at',updated_at,
      'customer_name',subject_snapshot->>'name','car',subject_snapshot->'car',
      'total',quote->'total','currency','EGP',
      'line_count',jsonb_array_length(payload->'items'),
      'state',case when invoice_id is null then'open'else'issued'end,
      'invoice_number',display_number,'invoice_status',invoice_status,
      'tax_review_required',quote->'tax_review_required',
      'preliminary_unpriced',quote->>'kind'='cashier_preliminary_draft_v1',
      'can_issue',coalesce((quote->>'can_issue')::boolean,false),
      'requires_server_review',invoice_id is null)
      order by updated_at desc,draft_id desc) from page),'[]'),
    (select count(*)>50 from candidates) into rows,more;
  return jsonb_build_object('drafts',rows,'has_more',more,
    'scope','own_cashier_branch','payment_status_requires_checkout',true,
    'loyalty_authorized',false);
end
$$;

notify pgrst,'reload schema';
commit;
