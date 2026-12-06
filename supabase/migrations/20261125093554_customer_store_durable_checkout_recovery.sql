begin;

-- Extend the existing private recovery protocol to the main customer product
-- store. Local storage still contains only the request UUID; the payload and
-- recovery state remain private and customer-owned on the server.
create or replace function private.get_checkout_retry(p_request uuid default null::uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog'
as $function$
declare
  d private.customer_checkout_retries%rowtype;
  o public.business_orders%rowtype;
  f public.business_order_fulfillments%rowtype;
  v_total numeric;
begin
  if not private.has_live_invoice_session() then
    raise exception 'Live customer session required' using errcode='42501';
  end if;
  if auth.uid() is null then
    raise exception 'Customer authentication required' using errcode='42501';
  end if;
  if p_request is null then
    select * into d from private.customer_checkout_retries
    where customer_id=auth.uid()
      and (state='open' or (state='succeeded' and acknowledged_at is null))
    order by created_at,request_id limit 1;
  else
    select * into d from private.customer_checkout_retries
    where request_id=p_request;
    if found and d.customer_id<>auth.uid() then
      raise exception 'Checkout access denied' using errcode='42501';
    end if;
  end if;
  if d.request_id is null then return jsonb_build_object('state','absent'); end if;

  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||d.request_id::text,0));
  select * into d from private.customer_checkout_retries where request_id=d.request_id;

  if d.payload->>'checkout_kind'='customer_store' then
    select * into o from public.business_orders
    where customer_id=auth.uid() and customer_request_id=d.request_id
      and order_type='product';
    if found then
      select greatest(0,coalesce(sum(oi.subtotal),0)-coalesce(o.coupon_discount,0))
        into v_total from public.business_order_items oi where oi.order_id=o.order_id;
      update private.customer_checkout_retries
      set state='succeeded',resolved_at=coalesce(resolved_at,now())
      where request_id=d.request_id;
      return jsonb_build_object(
        'state','succeeded','request_id',d.request_id,
        'acknowledged',d.acknowledged_at is not null,
        'order',jsonb_build_object('order_id',o.order_id,'order_number',o.order_number,'total',v_total)
      );
    end if;
  else
    select bo.* into o from public.business_orders bo
    join public.business_order_fulfillments bf
      on bf.order_id=bo.order_id and bf.customer_id=bo.customer_id
    where bo.customer_id=auth.uid() and bo.customer_request_id=d.request_id
      and bo.order_type='product';
    if found then
      select * into strict f from public.business_order_fulfillments
      where order_id=o.order_id and customer_id=auth.uid();
      update private.customer_checkout_retries
      set state='succeeded',resolved_at=coalesce(resolved_at,now())
      where request_id=d.request_id;
      return jsonb_build_object(
        'state','succeeded','request_id',d.request_id,
        'acknowledged',d.acknowledged_at is not null,
        'order',jsonb_build_object('order_id',o.order_id,'order_number',o.order_number,'total',f.total)
      );
    end if;
  end if;

  if d.state='succeeded' then
    raise exception 'Committed checkout order unavailable' using errcode='55000';
  end if;
  return jsonb_build_object(
    'state',d.state,'request_id',d.request_id,
    'payload',case when d.state='open' then d.payload end,
    'branch_id',(select branch_id from public.business_catalog_items
      where item_id::text=d.payload->'p_items'->0->>'item_id')
  );
end;
$function$;

create or replace function private.prepare_checkout_retry(p_request uuid,p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog'
as $function$
declare
  d private.customer_checkout_retries%rowtype;
  v_kind text;
  v_rpc text;
  v_keys integer;
begin
  if not private.has_live_invoice_session() then
    raise exception 'Live customer session required' using errcode='42501';
  end if;
  if auth.uid() is null or not exists(select 1 from public.customers where id=auth.uid()) then
    raise exception 'Customer authentication required' using errcode='42501';
  end if;
  if p_request is null or p_payload is null
     or jsonb_typeof(p_payload)<>'object'
     or octet_length(p_payload::text)>32768
     or p_payload->>'p_request_id' is distinct from p_request::text
     or jsonb_typeof(p_payload->'p_items') is distinct from 'array'
     or jsonb_array_length(p_payload->'p_items') not between 1 and 50 then
    raise exception 'Invalid checkout draft' using errcode='22023';
  end if;

  v_kind:=p_payload->>'checkout_kind';
  if v_kind='customer_store' then
    v_rpc:=p_payload->>'_rpc_name';
    select count(*) into v_keys from jsonb_object_keys(p_payload);
    if v_rpc not in ('place_customer_product_order','place_product_order_with_payment')
       or coalesce(jsonb_typeof(p_payload->'p_customer_note'),'null') not in ('string','null')
       or length(coalesce(p_payload->>'p_customer_note',''))>1000
       or coalesce(jsonb_typeof(p_payload->'p_coupon_code'),'null') not in ('string','null')
       or length(coalesce(p_payload->>'p_coupon_code',''))>100
       or (v_rpc='place_customer_product_order' and (v_keys<>6 or p_payload ? 'p_preference'))
       or (v_rpc='place_product_order_with_payment' and
          (v_keys<>7 or p_payload->>'p_preference' not in ('cash_on_receipt','card_terminal')))
       or not p_payload ?& array['checkout_kind','_rpc_name','p_items','p_request_id','p_customer_note','p_coupon_code']
       or exists(select 1 from jsonb_object_keys(p_payload) k
                 where k not in ('checkout_kind','_rpc_name','p_items','p_request_id','p_customer_note','p_coupon_code','p_preference')) then
      raise exception 'Invalid customer store checkout draft' using errcode='22023';
    end if;
  elsif v_kind is null then
    if coalesce(p_payload->>'p_method','') not in ('pickup','delivery')
       or (select count(*) from jsonb_object_keys(p_payload))<>9
       or not p_payload ?& array['p_items','p_request_id','p_method','p_zone','p_address','p_phone','p_note','p_coupon','p_expected_total'] then
      raise exception 'Invalid fulfillment checkout draft' using errcode='22023';
    end if;
  else
    raise exception 'Unsupported checkout kind' using errcode='22023';
  end if;

  perform 1 from public.customers where id=auth.uid() for no key update;
  select * into d from private.customer_checkout_retries where request_id=p_request;
  if found then
    if d.customer_id<>auth.uid() then
      raise exception 'Checkout access denied' using errcode='42501';
    end if;
    if d.payload<>p_payload then
      raise exception 'Checkout payload mismatch' using errcode='22023';
    end if;
  else
    if exists(select 1 from private.customer_checkout_retries
      where customer_id=auth.uid()
        and (state='open' or (state='succeeded' and acknowledged_at is null))) then
      raise exception 'Resolve previous checkout first' using errcode='55000';
    end if;
    insert into private.customer_checkout_retries(request_id,customer_id,payload)
    values(p_request,auth.uid(),p_payload);
  end if;
  return private.get_checkout_retry(p_request);
end;
$function$;

notify pgrst,'reload schema';
commit;
