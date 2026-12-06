begin;

-- Keep the open-work queue limited to actionable drafts and unsettled invoices.
-- Unknown payment state remains visible for owner/cashier review rather than
-- silently disappearing from the queue.
create or replace function private.list_cashier_open_drafts(
  p_branch uuid,
  p_before_time timestamptz default null,
  p_before_id uuid default null
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid;
  rows jsonb;
  more boolean;
begin
  actor := private.cashier_cart_actor(p_branch);
  if (p_before_time is null) <> (p_before_id is null) then
    raise exception 'Complete cursor required' using errcode='22023';
  end if;

  with candidates as (
    select d.*, b.subject_snapshot, p.invoice_id, i.display_number,
      i.status as invoice_status,
      coalesce(doc.document->>'payment_status',
        case when p.invoice_id is null then null else 'verification_required' end
      ) as payment_status,
      coalesce(nullif(doc.document->>'paid_amount','')::numeric,0) as paid_amount,
      coalesce(nullif(doc.document->>'amount_outstanding','')::numeric,
        nullif(d.quote->>'total','')::numeric) as amount_outstanding
    from private.cashier_reviewed_drafts d
    left join private.cashier_draft_subjects b
      on b.draft_id=d.draft_id and b.actor_id=actor
    left join private.cashier_invoice_postings p on p.draft_id=d.draft_id
    left join public.business_invoices i on i.invoice_id=p.invoice_id
    left join lateral (
      select private.invoice_document_data(i.document_token::uuid,true) as document
      where p.invoice_id is not null and i.document_token is not null
    ) doc on true
    where d.actor_id=actor and d.branch_id=p_branch
      and not exists(select 1 from private.cashier_draft_cancellations x where x.draft_id=d.draft_id)
      and (p.invoice_id is null or coalesce(doc.document->>'payment_status','verification_required')
        in ('unpaid','partially_paid','verification_required'))
      and (p_before_time is null or (d.updated_at,d.draft_id)<(p_before_time,p_before_id))
    order by d.updated_at desc,d.draft_id desc
    limit 51
  ), page as (
    select * from candidates order by updated_at desc,draft_id desc limit 50
  )
  select
    coalesce((select jsonb_agg(jsonb_build_object(
      'draft_id',draft_id,'version',version,'updated_at',updated_at,
      'customer_name',subject_snapshot->>'name','car',subject_snapshot->'car',
      'total',quote->'total','currency','EGP',
      'line_count',jsonb_array_length(coalesce(payload->'items','[]'::jsonb)),
      'state',case when invoice_id is null then 'open' else 'issued' end,
      'invoice_number',display_number,'invoice_status',invoice_status,
      'payment_status',payment_status,'paid_amount',paid_amount,
      'amount_outstanding',amount_outstanding,
      'tax_review_required',quote->'tax_review_required',
      'preliminary_unpriced',quote->>'kind'='cashier_preliminary_draft_v1',
      'can_issue',coalesce((quote->>'can_issue')::boolean,false),
      'requires_server_review',invoice_id is null
    ) order by updated_at desc,draft_id desc) from page),'[]'::jsonb),
    (select count(*)>50 from candidates)
  into rows,more;

  return jsonb_build_object(
    'drafts',rows,'has_more',more,'scope','own_cashier_branch',
    'payment_status_requires_checkout',true,'loyalty_authorized',false
  );
end;
$$;

-- Opening an issued invoice is strictly read-only. The existing checkout state
-- and installment RPCs decide whether any remaining balance can be collected.
create or replace function private.get_cashier_reviewed_draft(
  p_branch uuid,
  p_draft uuid
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid;
  d private.cashier_reviewed_drafts;
  invoice_id text;
  invoice_number text;
  document jsonb;
begin
  actor := private.cashier_cart_actor(p_branch);
  select * into d
  from private.cashier_reviewed_drafts d0
  where not exists(select 1 from private.cashier_draft_cancellations x where x.draft_id=d0.draft_id)
    and d0.actor_id=actor and d0.branch_id=p_branch
    and (p_draft is null or d0.draft_id=p_draft)
  order by d0.updated_at desc,d0.draft_id desc
  limit 1;
  if not found then return jsonb_build_object('state','absent'); end if;

  select p.invoice_id,i.display_number,
    private.invoice_document_data(i.document_token::uuid,true)
  into invoice_id,invoice_number,document
  from private.cashier_invoice_postings p
  join public.business_invoices i on i.invoice_id=p.invoice_id
  where p.draft_id=d.draft_id;

  return jsonb_build_object(
    'state',case when invoice_id is null then 'draft' else 'issued' end,
    'draft_id',d.draft_id,'version',d.version,'payload',d.payload,
    'quote',case when d.quote?'fleet_contract_snapshot'
      then jsonb_set(d.quote,'{fleet_contract_snapshot}',
        (d.quote->'fleet_contract_snapshot')-'credit_limit_egp')
      else d.quote end,
    'updated_at',d.updated_at,'quote_only',true,
    'can_issue',case when invoice_id is null then coalesce((d.quote->>'can_issue')::boolean,false) else false end,
    'invoice_id',invoice_id,'invoice_number',invoice_number,
    'payment_status',case when invoice_id is null then null
      else coalesce(document->>'payment_status','verification_required') end,
    'paid_amount',case when invoice_id is null then 0
      else coalesce(nullif(document->>'paid_amount','')::numeric,0) end,
    'amount_outstanding',case when invoice_id is null then null
      else coalesce(nullif(document->>'amount_outstanding','')::numeric,
        nullif(d.quote->>'total','')::numeric) end
  );
end;
$$;

notify pgrst,'reload schema';
commit;
