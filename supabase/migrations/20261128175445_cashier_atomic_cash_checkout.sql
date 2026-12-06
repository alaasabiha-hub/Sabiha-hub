begin;

create function private.cashier_checkout_draft_with_cash(
  p_issue_request uuid,
  p_payment_request uuid,
  p_issue_mode text,
  p_branch uuid,
  p_draft uuid,
  p_expected_draft_version integer,
  p_expected_binding_version integer,
  p_shift uuid,
  p_collection_amount numeric,
  p_cash_tendered numeric,
  p_service_start timestamptz,
  p_reservation uuid,
  p_consent uuid,
  p_visit_group uuid
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid;
  issuance jsonb;
  collection jsonb;
  invoice_id text;
begin
  -- Reuse the same server-side PIN, branch and cashier authorization gate as
  -- ordinary issuance. The called issue and collection commands recheck it.
  actor := private.cashier_cart_actor(p_branch);
  if p_issue_request is null or p_payment_request is null
    or p_issue_request = p_payment_request or p_branch is null or p_draft is null
    or p_shift is null or p_collection_amount is null or p_cash_tendered is null
    or p_collection_amount <= 0 or p_cash_tendered < p_collection_amount
    or p_issue_mode is null
    or round(p_collection_amount,2) <> p_collection_amount
    or round(p_cash_tendered,2) <> p_cash_tendered
    or p_issue_mode not in ('product','service','points','visits') then
    raise exception 'Valid cash checkout confirmation required' using errcode='22023';
  end if;

  -- Both subcommands execute in this transaction. Any price, capacity, stock,
  -- consent, shift or collection failure rolls back invoice, booking and stock
  -- changes together; their separate request IDs preserve exact retry rules.
  case p_issue_mode
    when 'product' then
      issuance := private.issue_cashier_invoice(
        p_issue_request,p_branch,p_draft,
        p_expected_draft_version,p_expected_binding_version);
    when 'service' then
      if p_service_start is null then
        raise exception 'Future service appointment required' using errcode='22023';
      end if;
      issuance := private.issue_cashier_mixed_invoice(
        p_issue_request,p_branch,p_draft,
        p_expected_draft_version,p_expected_binding_version,p_service_start);
    when 'points' then
      if p_service_start is null or p_reservation is null or p_consent is null then
        raise exception 'Reviewed points approval required' using errcode='22023';
      end if;
      issuance := private.issue_cashier_points_invoice(
        p_issue_request,p_branch,p_reservation,p_consent,p_service_start);
    when 'visits' then
      if p_service_start is null or p_visit_group is null or p_consent is null then
        raise exception 'Reviewed visit approval required' using errcode='22023';
      end if;
      issuance := private.issue_cashier_visit_invoice(
        p_issue_request,p_branch,p_visit_group,p_consent,p_service_start);
  end case;

  if issuance->>'issued' is distinct from 'true'
    or nullif(issuance->>'invoice_id','') is null then
    raise exception 'Cashier invoice issuance was not confirmed' using errcode='55000';
  end if;
  invoice_id := issuance->>'invoice_id';

  collection := private.record_cashier_installment(
    p_payment_request,p_shift,invoice_id,'cash',p_collection_amount,
    p_cash_tendered,null,null,false,null);
  if collection->>'invoice_id' is distinct from invoice_id
    or collection->>'payment_id' is distinct from p_payment_request::text
    or collection->>'cash_collection_recorded' is distinct from 'true'
    or collection->>'payment_gateway_invoked' is distinct from 'false' then
    raise exception 'Cashier cash collection result did not match the request' using errcode='55000';
  end if;

  return jsonb_build_object(
    'kind','cashier_draft_cash_checkout_v1',
    'issued',true,
    'invoice_id',invoice_id,
    'invoice_number',issuance->>'invoice_number',
    'payment_id',collection->>'payment_id',
    'sale_recorded',collection->'sale_recorded',
    'payment_status',collection->'payment_status',
    'cash_tendered',collection->'cash_tendered',
    'collected_amount',collection->'amount',
    'change_given',collection->'change_given',
    'remaining_amount',collection->'remaining_amount',
    'payment_gateway_invoked',false);
end
$$;

create function public.cashier_checkout_draft_with_cash(
  p_issue_request uuid,
  p_payment_request uuid,
  p_issue_mode text,
  p_branch uuid,
  p_draft uuid,
  p_expected_draft_version integer,
  p_expected_binding_version integer,
  p_shift uuid,
  p_collection_amount numeric,
  p_cash_tendered numeric,
  p_service_start timestamptz,
  p_reservation uuid,
  p_consent uuid,
  p_visit_group uuid
) returns jsonb
language sql volatile security definer set search_path=pg_catalog as $$
  select private.cashier_checkout_draft_with_cash(
    $1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)
$$;

revoke all on function private.cashier_checkout_draft_with_cash(
  uuid,uuid,text,uuid,uuid,integer,integer,uuid,numeric,numeric,timestamptz,uuid,uuid,uuid)
  from public,anon,authenticated,service_role;
revoke all on function public.cashier_checkout_draft_with_cash(
  uuid,uuid,text,uuid,uuid,integer,integer,uuid,numeric,numeric,timestamptz,uuid,uuid,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.cashier_checkout_draft_with_cash(
  uuid,uuid,text,uuid,uuid,integer,integer,uuid,numeric,numeric,timestamptz,uuid,uuid,uuid)
  to authenticated;

notify pgrst,'reload schema';
commit;
