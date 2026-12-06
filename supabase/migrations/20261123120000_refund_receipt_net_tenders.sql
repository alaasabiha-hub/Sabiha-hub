begin;

-- Reconcile the receipt's tender breakdown to net paid after installment and
-- canonical sale refunds, while retaining gross tender/change history.
create or replace function private.invoice_document_data(p_token uuid,p_allow_revoked boolean)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare doc jsonb; invoice text; cash_sum numeric; card_sum numeric; tendered numeric; change_value numeric;
  parts jsonb; refunded numeric; refunded_cash numeric; refunded_card numeric; returned numeric;
  returned_cash numeric; returned_card numeric; return_rows jsonb; due numeric; settled boolean;
begin
  doc:=private.invoice_document_data_before_installments(p_token,p_allow_revoked);
  invoice:=doc->>'invoice_id';
  if doc is null or invoice is null then return doc; end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0),
    coalesce(sum(cash_tendered),0),coalesce(sum(change_amount),0),
    coalesce(jsonb_agg(jsonb_build_object('payment_id',request_id,'method',method,'amount',amount,'cash_tendered',cash_tendered,
      'change_given',change_amount,'created_at',created_at) order by created_at,request_id),'[]'::jsonb)
    into cash_sum,card_sum,tendered,change_value,parts from private.cashier_invoice_payment_parts where invoice_id=invoice;
  if cash_sum+card_sum=0 then return doc; end if;
  select coalesce(sum(amount),0) into refunded from public.business_payment_events where invoice_id=invoice and event_type='refund';
  select coalesce(sum(amount),0),coalesce(sum(amount) filter(where method='cash'),0),
    coalesce(sum(amount) filter(where method='card_terminal'),0),coalesce(jsonb_agg(jsonb_build_object('refund_id',r.request_id,'refund_number',r.result->>'refund_number',
    'method',r.method,'amount',r.amount,'reason',r.reason,'qa_simulation',r.qa_simulation,'created_at',r.created_at)
    order by r.created_at,r.request_id),'[]'::jsonb) into returned,returned_cash,returned_card,return_rows from private.cashier_installment_refunds r where r.invoice_id=invoice;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into refunded_cash,refunded_card from public.business_payment_events where invoice_id=invoice and event_type='refund';
  due:=private.cashier_invoice_payable(invoice);
  settled:=exists(select 1 from public.business_payment_events where invoice_id=invoice and event_type='sale');
  doc:=doc||jsonb_build_object('payment_breakdown',jsonb_build_object(
    'cash',greatest(cash_sum-returned_cash-refunded_cash,0),'card',greatest(card_sum-returned_card-refunded_card,0),
    'gross_cash_collected',cash_sum,'gross_card_collected',card_sum,
    'collection_returns_cash',returned_cash,'collection_returns_card',returned_card,
    'sales_refunds_cash',refunded_cash,'sales_refunds_card',refunded_card,
    'tendered_cash',tendered,'change',change_value,
    'total_collected',greatest(cash_sum+card_sum-refunded-returned,0),
    'net_collected',greatest(cash_sum+card_sum-refunded-returned,0),'refunded',refunded,'collection_return_amount',returned,
    'collection_returns',return_rows,'remaining',case when settled then 0 else greatest(due-cash_sum-card_sum+returned,0) end,
    'parts',parts,'payment_status',case when settled then case when refunded>=due and refunded>0 then 'refunded' when refunded>0 then 'partially_refunded' else 'paid' end
      when cash_sum+card_sum-returned>0 then 'partially_paid' else 'unpaid' end))
    ||jsonb_build_object('payment_status',case when settled then case when refunded>=due and refunded>0 then 'refunded' when refunded>0 then 'partially_refunded' else 'paid' end
      when cash_sum+card_sum-returned>0 then 'partially_paid' else 'unpaid' end,
      'paid_amount',greatest(cash_sum+card_sum-refunded-returned,0),'net_collected',greatest(cash_sum+card_sum-refunded-returned,0),
      'refund_amount',refunded,'collection_return_amount',returned,'collection_returns',return_rows,
      'amount_outstanding',case when settled then 0 else greatest(due-cash_sum-card_sum+returned,0) end,'payment_parts',parts);
  return doc;
end$$;
revoke all on function private.invoice_document_data(uuid,boolean) from public,anon,authenticated,service_role;
create or replace function private.resolve_invoice_document(p_token uuid)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$select private.invoice_document_data($1,false)$$;

commit;
