begin;

-- Rebuild a quote in exactly the saved vehicle-class context. Product-only
-- drafts may also retain a selected class; omitting it made the immutable
-- quote comparison fail even though price, stock and tax data were unchanged.
do $$
declare
  d text;
  anchor text := 'perform set_config(''app.sabiha_cashier_vehicle_id'',coalesce(b.car_id::text,''''),true);';
  replacement text := anchor || chr(10) ||
    'perform set_config(''app.sabiha_cashier_vehicle_class_code'',coalesce(d.payload->>''vehicle_class_code'',''''),true);';
begin
  d := pg_get_functiondef('private.issue_cashier_invoice(uuid,uuid,uuid,integer,integer)'::regprocedure);
  if position('app.sabiha_cashier_vehicle_class_code' in d) = 0 then
    if position(anchor in d) = 0 then
      raise exception 'Cashier invoice vehicle context anchor changed; review this migration';
    end if;
    d := replace(d, anchor, replacement);
    execute d;
  end if;

  d := pg_get_functiondef('private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure);
  if position('app.sabiha_cashier_vehicle_class_code' in d) = 0 then
    if position(anchor in d) = 0 then
      raise exception 'Mixed cashier invoice vehicle context anchor changed; review this migration';
    end if;
    d := replace(d, anchor, replacement);
    execute d;
  end if;
end
$$;

-- Read-only recovery probe for a checkout whose HTTP response was lost.
-- It reveals only the current actor's request, and never posts or retries a
-- payment. The client may replay the same idempotency keys only when this
-- reports that the original request did not commit (or only issued an
-- invoice without a payment part).
create or replace function private.get_cashier_checkout_request_status(
  p_branch uuid,
  p_issue_request uuid,
  p_payment_request uuid
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  actor uuid;
  posting private.cashier_invoice_postings;
  part private.cashier_invoice_payment_parts;
  invoice_token uuid;
  invoice_number text;
begin
  actor := private.cashier_cart_actor(p_branch);
  if p_branch is null or p_issue_request is null or p_payment_request is null
     or p_issue_request = p_payment_request then
    raise exception 'Original checkout request identifiers required' using errcode='22023';
  end if;

  select * into posting from private.cashier_invoice_postings
   where request_id=p_issue_request;
  if found and (posting.actor_id<>actor or posting.branch_id<>p_branch) then
    raise exception 'Checkout request unavailable' using errcode='42501';
  end if;

  select * into part from private.cashier_invoice_payment_parts
   where request_id=p_payment_request;
  if found and (part.actor_id<>actor or part.branch_id<>p_branch) then
    raise exception 'Checkout request unavailable' using errcode='42501';
  end if;
  if part.request_id is not null and posting.request_id is null then
    raise exception 'Payment request has no matching invoice request' using errcode='55000';
  end if;
  if part.request_id is not null and part.invoice_id<>posting.invoice_id then
    raise exception 'Payment request does not match the original invoice' using errcode='55000';
  end if;

  if posting.request_id is null then
    return jsonb_build_object('kind','cashier_checkout_request_status_v1',
      'state','not_committed','retry_same_request',true);
  end if;

  select i.document_token,i.display_number into invoice_token,invoice_number
    from public.business_invoices i where i.invoice_id=posting.invoice_id and i.branch_id=p_branch;
  if invoice_number is null then
    raise exception 'Issued invoice is unavailable for this branch' using errcode='55000';
  end if;

  if part.request_id is null then
    return jsonb_build_object('kind','cashier_checkout_request_status_v1',
      'state','invoice_issued_unpaid','retry_same_request',true,
      'invoice_id',posting.invoice_id,'invoice_number',invoice_number,
      'invoice_token',invoice_token);
  end if;

  return jsonb_build_object('kind','cashier_checkout_request_status_v1',
    'state',part.result->>'payment_status','retry_same_request',false,
    'receipt',jsonb_build_object(
      'kind','cashier_draft_cash_checkout_v1','issued',true,
      'invoice_id',posting.invoice_id,'invoice_number',invoice_number,
      'invoice_token',invoice_token,'payment_id',part.request_id,
      'sale_recorded',coalesce((part.result->>'sale_recorded')::boolean,false),
      'payment_status',part.result->>'payment_status',
      'cash_tendered',part.cash_tendered,'collected_amount',part.amount,
      'change_given',part.change_amount,
      'remaining_amount',coalesce((part.result->>'remaining_amount')::numeric,0),
      'payment_gateway_invoked',false));
end
$$;

create or replace function public.get_cashier_checkout_request_status(
  p_branch uuid,p_issue_request uuid,p_payment_request uuid
) returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.get_cashier_checkout_request_status($1,$2,$3)
$$;

revoke all on function private.get_cashier_checkout_request_status(uuid,uuid,uuid)
  from public,anon,authenticated,service_role;
revoke all on function public.get_cashier_checkout_request_status(uuid,uuid,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.get_cashier_checkout_request_status(uuid,uuid,uuid)
  to authenticated;

notify pgrst,'reload schema';
commit;
