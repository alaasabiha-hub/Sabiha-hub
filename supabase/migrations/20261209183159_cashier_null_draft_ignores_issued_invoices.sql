begin;

-- A null draft reference is the cashier's request to start/recover current
-- work. It must only resolve to an unissued draft. Issued invoices remain
-- explicitly readable by draft id and through the paid/open invoice screens;
-- they must never be resurrected as the current ticket after a refresh.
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
  where not exists (
      select 1 from private.cashier_draft_cancellations x
      where x.draft_id=d0.draft_id
    )
    and d0.actor_id=actor
    and d0.branch_id=p_branch
    and (p_draft is null or d0.draft_id=p_draft)
    and (
      p_draft is not null
      or not exists (
        select 1 from private.cashier_invoice_postings issued
        where issued.draft_id=d0.draft_id
      )
    )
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
