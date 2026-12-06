create or replace function private.list_invoice_documents()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog
as $$
  with authorized_documents as materialized (
    select
      i.invoice_id,
      coalesce(i.display_number, i.invoice_id) as invoice_number,
      i.document_token,
      i.issued_at,
      i.total,
      i.status,
      i.document_link_enabled,
      i.branch_id,
      i.order_id,
      coalesce(
        case
          when exists (
            select 1
            from pg_catalog.pg_timezone_names tz
            where tz.name = b.time_zone
          ) then b.time_zone
          else null
        end,
        'Africa/Cairo'
      ) as branch_time_zone,
      private.invoice_document_data(i.document_token, true) as document
    from public.business_invoices i
    left join public.business_branches b on b.branch_id = i.branch_id
    where private.has_live_invoice_session()
      and private.can_read_invoice(i.invoice_id)
    order by i.issued_at desc
    limit 200
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'invoice_id', invoice_id,
        'invoice_number', invoice_number,
        'document_token', document_token,
        'issued_at', issued_at,
        'issued_at_branch_local',
          to_char(issued_at at time zone branch_time_zone, 'YYYY-MM-DD"T"HH24:MI:SS'),
        'branch_time_zone', branch_time_zone,
        'total', total,
        'status', status,
        'document_link_enabled', document_link_enabled,
        'branch_id', branch_id,
        'order_id', order_id,
        'payment_status', document->'payment_status',
        'payment_method', document->'payment_method',
        'paid_amount', document->'paid_amount',
        'amount_outstanding', document->'amount_outstanding'
      ) order by issued_at desc
    ),
    '[]'::jsonb
  )
  from authorized_documents;
$$;

create or replace function public.list_invoice_documents()
returns jsonb
language sql
security invoker
set search_path = pg_catalog
as $$
  select private.list_invoice_documents();
$$;

notify pgrst, 'reload schema';
