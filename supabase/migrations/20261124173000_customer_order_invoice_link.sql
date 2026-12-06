begin;

-- Add the authorized order reference to the invoice list RPC so customer order
-- history can open the matching receipt without broadening invoice access.
create or replace function private.list_invoice_documents()
returns jsonb
language sql
stable
security definer
set search_path=pg_catalog
as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.issued_at desc),'[]'::jsonb)
  from (
    select i.invoice_id,
           coalesce(i.display_number,i.invoice_id) invoice_number,
           i.document_token,
           i.issued_at,
           i.total,
           i.status,
           i.document_link_enabled,
           i.branch_id,
           i.order_id
    from public.business_invoices i
    where private.has_live_invoice_session()
      and private.can_read_invoice(i.invoice_id)
    order by i.issued_at desc
    limit 200
  ) x;
$$;

notify pgrst,'reload schema';
commit;
