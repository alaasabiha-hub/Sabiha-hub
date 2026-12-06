begin;

-- The cashier search path must include the same server-derived branch-local
-- timestamp as list_invoice_documents. Keep the live-session and per-invoice
-- authorization predicates unchanged.
create or replace function private.search_invoice_documents(p_query text)
returns jsonb
language plpgsql
volatile
security definer
set search_path=pg_catalog
as $$
declare
  needle text:=trim(coalesce(p_query,''));
  digits text:=regexp_replace(coalesce(p_query,''),'[^0-9]','','g');
  result jsonb;
begin
  if auth.uid() is null then
    raise exception 'Sign in required' using errcode='42501';
  end if;
  if length(coalesce(p_query,''))>100 then raise exception 'Search too long'; end if;

  with authorized_documents as materialized (
    select i.invoice_id,
           coalesce(i.display_number,i.invoice_id) invoice_number,
           i.document_token,
           i.total,
           i.issued_at,
           i.status,
           i.branch_id,
           i.order_id,
           coalesce(
             case when exists (
               select 1 from pg_catalog.pg_timezone_names tz
               where tz.name=b.time_zone
             ) then b.time_zone else null end,
             'Africa/Cairo'
           ) branch_time_zone,
           private.invoice_document_data(i.document_token,true) document
    from public.business_invoices i
    left join public.business_orders o on o.order_id=i.order_id
    left join public.customers c on c.id=o.customer_id
    left join public.business_branches b on b.branch_id=i.branch_id
    where private.has_live_invoice_session()
      and private.can_read_invoice(i.invoice_id)
      and (
        needle=''
        or strpos(lower(coalesce(i.display_number,i.invoice_id)),lower(needle))>0
        or (length(digits)>=4 and strpos(
          regexp_replace(coalesce(c.phone,o.customer_phone,''),'[^0-9]','','g'),digits
        )>0)
      )
    order by i.issued_at desc
    limit 200
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'invoice_id',invoice_id,
    'invoice_number',invoice_number,
    'document_token',document_token,
    'total',total,
    'issued_at',issued_at,
    'issued_at_branch_local',
      to_char(issued_at at time zone branch_time_zone,'YYYY-MM-DD"T"HH24:MI:SS'),
    'branch_time_zone',branch_time_zone,
    'status',status,
    'branch_id',branch_id,
    'order_id',order_id,
    'payment_status',document->'payment_status',
    'payment_method',document->'payment_method',
    'paid_amount',document->'paid_amount',
    'amount_outstanding',document->'amount_outstanding'
  ) order by issued_at desc),'[]'::jsonb) into result
  from authorized_documents;
  return result;
end;
$$;

notify pgrst,'reload schema';
commit;
