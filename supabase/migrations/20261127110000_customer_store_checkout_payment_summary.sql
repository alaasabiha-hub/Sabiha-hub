begin;

-- Recovered store orders include only the customer's saved tender choice and
-- a non-settled status. No payment is created or implied by this RPC.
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
  v_payment_preference text;
  v_payment_status text;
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
      -- Payment preference is private server state. Return only the limited
      -- owner-scoped status; a terminal choice is never evidence of payment.
      select p.preference,
             case p.preference
               when 'card_terminal' then 'awaiting_terminal_payment'
               when 'cash_on_receipt' then 'unpaid'
               else 'unpaid'
             end
        into v_payment_preference,v_payment_status
        from private.customer_order_payment_preferences p
       where p.request_id=d.request_id
         and p.customer_id=auth.uid()
         and p.order_id=o.order_id;
      update private.customer_checkout_retries
      set state='succeeded',resolved_at=coalesce(resolved_at,now())
      where request_id=d.request_id;
      return jsonb_build_object(
        'state','succeeded','request_id',d.request_id,
        'acknowledged',d.acknowledged_at is not null,
        'order',jsonb_build_object(
          'order_id',o.order_id,'order_number',o.order_number,'total',v_total,
          'payment_preference',v_payment_preference,
          'payment_status',coalesce(v_payment_status,'unpaid')
        )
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


notify pgrst,'reload schema';
commit;
