begin;

-- Extend the existing, session-authorized invoice reader. Do not alter the
-- immutable invoice snapshot or expose the tender table directly.
alter function private.invoice_document_data(uuid,boolean)
  rename to invoice_document_data_before_cash_tender;
revoke all on function private.invoice_document_data_before_cash_tender(uuid,boolean)
  from public,anon,authenticated,service_role;

create function private.invoice_document_data(p_token uuid,p_allow_revoked boolean)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare doc jsonb;t private.cashier_cash_tender_details;
begin
  doc:=private.invoice_document_data_before_cash_tender(p_token,p_allow_revoked);
  if doc is null or doc->>'invoice_id' is null then return doc; end if;
  select d.* into t
    from private.cashier_cash_tender_details d
    join public.business_payment_events e on e.payment_id=d.payment_id
   where d.invoice_id=doc->>'invoice_id' and e.event_type='sale' and e.method='cash';
  if not found then return doc; end if;
  return doc||jsonb_build_object(
    'payment_breakdown',jsonb_build_object(
      'cash',t.collected_amount,
      'tendered_cash',t.tendered_amount,
      'change',t.change_amount,
      'card',0,
      'total_collected',t.collected_amount
    )
  );
end $$;
revoke all on function private.invoice_document_data(uuid,boolean)
  from public,anon,authenticated,service_role;

-- SQL functions bind referenced function OIDs when created. Refresh the
-- public resolver so it calls the new wrapper while preserving its ACL.
create or replace function private.resolve_invoice_document(p_token uuid)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.invoice_document_data(p_token,false)
$$;
notify pgrst,'reload schema';
commit;
