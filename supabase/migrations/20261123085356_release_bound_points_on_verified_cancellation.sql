begin;

-- Allow an issued mixed-points reservation to be released only as part of the
-- same authorized service cancellation that proves every installment returned.
create or replace function private.guard_bound_points_release()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare invoice text; verified_cancel boolean:=false;
begin
 select invoice_id into invoice from private.mixed_points_invoice_bindings where reservation_id=new.reservation_id;
 if found then
  -- The immutable cancellation row is written only after the canonical RPC
  -- validates actor permissions, invoice locks and every returned tender.
  -- Its transaction id is the unforgeable same-transaction witness here.
  verified_cancel:=exists(select 1 from private.cashier_service_cancellations c
    where c.invoice_id=invoice and c.creator_xid=txid_current()
      and c.result->>'collection_returns_reconciled'='true');
  if (exists(select 1 from public.business_payment_events where invoice_id=invoice and event_type='sale')
      or private.cashier_invoice_payable(invoice)>0) and not verified_cancel then
    raise exception 'Issued discount remains reserved; use canonical cancellation/refund'using errcode='55000';
  end if;
 end if;
 return new;
end$$;
revoke all on function private.guard_bound_points_release() from public,anon,authenticated,service_role;

commit;
