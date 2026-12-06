begin;

-- VAT classification controls the amount recorded on a new cashier invoice.
-- ETA connectivity is metadata only and never gates an otherwise valid sale.
-- An owner-attested non-registration path creates a commercial sales receipt
-- with no VAT and no exemption claim; it is not an electronic tax receipt.
do $$
declare
  d text;
  old text;
  replacement text;
begin
  d := pg_get_functiondef(
    'private.get_owner_tax_registration_status(uuid)'::regprocedure
  );
  old := '''registration_status'',coalesce(r.registration_status,''unconfirmed'')';
  replacement := '''registration_status'',coalesce(r.registration_status,''unconfirmed''),''vat_effective_at'',r.updated_at,''cashier_sale_requires_eta'',false';
  if position(old in d) = 0 then
    raise exception 'Owner VAT registration status response changed';
  end if;
  d := replace(d, old, replacement);
  execute d;

  d := pg_get_functiondef(
    'private.save_owner_tax_registration_status(uuid,uuid,integer,text,text,boolean)'::regprocedure
  );
  old := '''registration_status'',p_registration_status,''owner_attested'',true';
  replacement := '''registration_status'',p_registration_status,''vat_effective_at'',(select updated_at from private.owner_tax_registration_status where branch_id=p_branch),''owner_attested'',true';
  if position(old in d) = 0 then
    raise exception 'Owner VAT registration save response changed';
  end if;
  d := replace(d, old, replacement);
  execute d;

  d := pg_get_functiondef(
    'private.quote_cashier_cart_reviewed(uuid,jsonb,text,numeric)'::regprocedure
  );

  old := 'tax_off boolean:=false;registration_status text;subtotal_exact numeric:=0;discount_exact numeric:=0;tax_lines jsonb:=''[]''::jsonb;';
  replacement := 'tax_off boolean:=false;registration_status text;registration_effective_at timestamptz;subtotal_exact numeric:=0;discount_exact numeric:=0;tax_lines jsonb:=''[]''::jsonb;issuance_ready boolean:=false;';
  if position(old in d) = 0 then
    raise exception 'Reviewed quote declaration changed; VAT decoupling not applied';
  end if;
  d := replace(d, old, replacement);

  old := 'select s.registration_status into registration_status from private.owner_tax_registration_status s where s.branch_id=p_branch;' || E'\n tax_off:=registration_status=''not_registered'';';
  replacement := 'select s.registration_status,s.updated_at into registration_status,registration_effective_at from private.owner_tax_registration_status s where s.branch_id=p_branch;' || E'\n if registration_status is null or registration_status not in (''registered'',''not_registered'') then raise exception ''Owner must review and save the branch VAT registration status before issuing a receipt'' using errcode=''55000''; end if;' || E'\n tax_off:=registration_status=''not_registered'';';
  if position(old in d) = 0 then
    raise exception 'Reviewed quote registration lookup changed; VAT decoupling not applied';
  end if;
  d := replace(d, old, replacement);

  old := $q$with base as(select value j,(value->>'ordinal')::integer line_ordinal,(value->>'subtotal')::numeric gross from jsonb_array_elements(validated->'lines')),
   shares as(select *,case when subtotal_exact=0 then 0 else discount_exact*100*gross/subtotal_exact end exact_cents from base),
   ranked as(select *,floor(exact_cents) whole,row_number()over(order by exact_cents-floor(exact_cents)desc,line_ordinal) priority,sum(floor(exact_cents))over() allocated from shares),
   final as(select *, (whole+case when priority<=discount_exact*100-allocated then 1 else 0 end)/100 line_discount from ranked)
   select jsonb_agg(j||jsonb_build_object('base_before_discount_exact',gross,'invoice_discount_exact',line_discount,
    'net_before_tax_exact',gross-line_discount,'tax_amount_exact',0,'total',gross-line_discount,
    'classification_state','not_configured_not_registered','tax_amount',0,'discount',line_discount)order by line_ordinal)
   into tax_lines from final;$q$;
  replacement := $q$with base as(select value j,(value->>'ordinal')::integer line_ordinal,(value->>'subtotal')::numeric gross from jsonb_array_elements(validated->'lines')),
   shares as(select *,case when subtotal_exact=0 then 0 else discount_exact*100*gross/subtotal_exact end exact_cents from base),
   ranked as(select *,floor(exact_cents) whole,row_number()over(order by exact_cents-floor(exact_cents)desc,line_ordinal) priority,sum(floor(exact_cents))over() allocated from shares),
   final as(select *, (whole+case when priority<=discount_exact*100-allocated then 1 else 0 end)/100 line_discount from ranked)
   select jsonb_agg(j||jsonb_build_object('ordinal',line_ordinal,'line_id',lpad(line_ordinal::text,10,'0'),
    'base_before_discount_exact',gross,'original_tax_exact',0,'item_discount_exact',0,
    'invoice_discount_exact',line_discount,'net_amount_exact',gross-line_discount,
    'taxable_amount_exact',0,'not_registered_net_amount_exact',gross-line_discount,
    'tax_amount_exact',0,'line_total_exact',gross-line_discount,'refundable_amount',round(gross-line_discount,2),
    'tax_mode','not_applicable_owner_attested_not_registered','tax_rate',0,
    'classification_state','not_charged_owner_attested_not_registered','tax_status','not_charged_owner_attested_not_registered',
    'tax_amount',0,'total',gross-line_discount,'discount',line_discount)order by line_ordinal)
   into tax_lines from final;$q$;
  if position(old in d) = 0 then
    raise exception 'Non-registration line snapshot changed; VAT decoupling not applied';
  end if;
  d := replace(d, old, replacement);

  old := '''tax_status'',''not_registered_quote_only''';
  replacement := '''tax_status'',''not_charged_owner_attested_not_registered''';
  if position(old in d) = 0 then
    raise exception 'Non-registration quote metadata changed; VAT decoupling not applied';
  end if;
  d := replace(d, old, replacement);

  old := '''tax_display'',''VAT disabled; no VAT charged''';
  replacement := '''tax_display'',''No VAT charged; this is not an exemption or ETA receipt''';
  if position(old in d) = 0 then
    raise exception 'Non-registration tax display changed; VAT decoupling not applied';
  end if;
  d := replace(d, old, replacement);

  old := $q$calculated:=jsonb_build_object('subtotal_before_discount_exact',subtotal_exact,'invoice_discount_exact',discount_exact,
    'tax_amount_exact',0,'total',subtotal_exact-discount_exact,'currency','EGP','price_basis','exclusive',
    'tax_mode','not_applicable_owner_attested_not_registered','tax_status','not_charged_owner_attested_not_registered',
    'tax_invoice_enabled',false,'eta_submission_enabled',false,'tax_display','No VAT charged; this is not an exemption or ETA receipt');$q$;
  replacement := $q$calculated:=jsonb_build_object(
    'arithmetic_version','cashier_tax_v2','currency','EGP','discount_tax_treatment','no_vat_not_exempt',
    'tax_precision',5,'payable_precision',2,'subtotal_before_discount_exact',subtotal_exact,
    'item_discount_exact',0,'invoice_discount_exact',discount_exact,
    'net_amount_exact',subtotal_exact-discount_exact,'taxable_amount_exact',0,'non_taxable_amount_exact',0,
    'not_registered_net_amount_exact',subtotal_exact-discount_exact,'tax_amount_exact',0,
    'total_exact',subtotal_exact-discount_exact,'total',round(subtotal_exact-discount_exact,2),
    'payable_rounding',round(subtotal_exact-discount_exact,2)-(subtotal_exact-discount_exact),
    'lines',tax_lines,'eta_submission_enabled',false,'quote_only',true,'earned_commission',false,
    'price_basis','exclusive','tax_mode','not_applicable_owner_attested_not_registered',
    'tax_status','not_charged_owner_attested_not_registered','tax_invoice_enabled',false,
    'eta_submission_state','not_configured','document_kind','commercial_sales_receipt',
    'business_tax_status','not_registered','vat_charged',false,'vat_effective_at',registration_effective_at,
    'tax_display','No VAT charged; this is not an exemption or ETA receipt');$q$;
  if position(old in d) = 0 then
    raise exception 'Non-registration arithmetic snapshot changed; VAT decoupling not applied';
  end if;
  d := replace(d, old, replacement);

  old := 'for source in select value from jsonb_array_elements(validated->''lines'')loop' || E'\n  ordinal:=ordinal+1;';
  replacement := 'issuance_ready:=unbound_services=0' || E'\n  and coalesce((validated->>''staff_configuration_complete'')::boolean,false)' || E'\n  and coalesce((calculated->>''total'')::numeric,0)>0' || E'\n  and not exists(select 1 from jsonb_array_elements(validated->''lines'') as x(value)' || E'\n    join public.business_catalog_items c on c.item_id=(x.value->>''item_id'')::uuid' || E'\n    where c.item_type=''product'' and c.stock_quantity is null);' || E'\n ' || old;
  if position(old in d) = 0 then
    raise exception 'Reviewed quote line calculation changed; issuance readiness not applied';
  end if;
  d := replace(d, old, replacement);

  old := '''legally_verified_by_software'',false,''eta_accepted'',false,''can_issue'',false,''quote_only'',true,''earned_commission'',false,''tax_off_reason'',''owner_attested_not_registered''';
  replacement := '''legally_verified_by_software'',false,''eta_accepted'',false,''can_issue'',issuance_ready,''quote_only'',true,''earned_commission'',false,''business_tax_status'',''not_registered'',''vat_charged'',false,''tax_invoice_enabled'',false,''document_kind'',''commercial_sales_receipt'',''eta_submission_enabled'',false,''eta_submission_state'',''not_configured'',''vat_effective_at'',registration_effective_at,''tax_off_reason'',''owner_attested_not_registered_no_exemption_claim''';
  if position(old in d) = 0 then
    raise exception 'Non-registration issuance metadata changed; VAT decoupling not applied';
  end if;
  d := replace(d, old, replacement);

  old := '''legally_verified_by_software'',false,''eta_accepted'',false,''can_issue'',false,''quote_only'',true,''earned_commission'',false,''vehicle_id'',vehicle_id';
  replacement := '''legally_verified_by_software'',false,''eta_accepted'',false,''can_issue'',issuance_ready,''quote_only'',true,''earned_commission'',false,''business_tax_status'',''registered'',''tax_status'',''owner_reviewed_registered'',''vat_charged'',true,''tax_invoice_enabled'',false,''document_kind'',''commercial_sales_receipt'',''eta_submission_enabled'',false,''eta_submission_state'',''not_configured'',''vat_effective_at'',registration_effective_at,''vehicle_id'',vehicle_id';
  if position(old in d) = 0 then
    raise exception 'Registered issuance metadata changed; VAT decoupling not applied';
  end if;
  d := replace(d, old, replacement);

  execute d;
end
$$;

-- The quote is still a quote until the cashier issues it. A separate readiness
-- flag permits the UI to offer the guarded issue RPC when tax terms are ready.
do $$
declare
  d text;
  old text;
  replacement text;
begin
  d := pg_get_functiondef(
    'private.get_cashier_reviewed_draft(uuid,uuid)'::regprocedure
  );
  old := '''quote_only'',true,''can_issue'',false';
  replacement := '''quote_only'',true,''can_issue'',coalesce((d.quote->>''can_issue'')::boolean,false)';
  if position(old in d) = 0 then
    raise exception 'Reviewed draft capability response changed';
  end if;
  d := replace(d, old, replacement);
  execute d;

  foreach old in array array[
    'private.issue_cashier_invoice(uuid,uuid,uuid,integer,integer)'::regprocedure::text,
    'private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure::text
  ] loop
    d := pg_get_functiondef(old::regprocedure);
    replacement := 'if current_quote->>''can_issue'' is distinct from ''true'' then raise exception ''VAT status, reviewed classifications, service pricing, staffing or tracked stock is not ready for sale'' using errcode=''55000''; end if;' || E'\n ';
    if position('current_quote:=private.quote_cashier_cart_reviewed' in d) = 0 then
      raise exception 'Cashier issue quote guard changed for %', old;
    end if;
    if position('current_quote->>''can_issue'' is distinct from ''true''' in d) = 0 then
      d := replace(d,
        'if(current_quote-''as_of'')is distinct from(d.quote-''as_of'')then',
        replacement || 'if(current_quote-''as_of'')is distinct from(d.quote-''as_of'')then');
    end if;
    if position('current_quote->>''can_issue'' is distinct from ''true''' in d) = 0 then
      raise exception 'Could not install fail-closed cashier issue readiness guard for %', old;
    end if;
    execute d;
  end loop;
end
$$;

-- The immutable cashier posting quote is the authoritative receipt snapshot.
-- Preserve the standard legacy/reward invoice reader while exposing VAT and
-- ETA state for standalone cashier invoices without changing prior documents.
create or replace function private.invoice_snapshot(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare invoice_row public.business_invoices; posting private.cashier_invoice_postings; snapshot jsonb; coverage jsonb;
begin
  select * into posting from private.cashier_invoice_postings where invoice_id=p_invoice;
  if found then
    return (
      select jsonb_build_object(
        'branch',jsonb_build_object('name_ar',b.name_ar,'name_en',b.name_en,'address_ar',b.address_ar,'address_en',b.address_en),
        'lines',posting.quote->'lines',
        'currency','EGP',
        'subtotal_before_discount',posting.quote->'subtotal_before_discount_exact',
        'discount',posting.quote->'invoice_discount_exact',
        'discount_summary_amount',round((posting.quote->>'invoice_discount_exact')::numeric,2),
        'discount_precision',5,
        'legacy_discount_summary_rounded',true,
        'total',posting.quote->'total',
        'tax_amount',posting.quote->'tax_amount_exact',
        'tax_rate_percent',null,
        'tax_configuration',case when posting.quote->>'business_tax_status'='registered' then 'owner_reviewed_versioned' else coalesce(posting.quote->>'tax_status','owner_attested_not_registered') end,
        'tax_status',posting.quote->>'tax_status',
        'tax_snapshot',posting.quote,
        'document_kind',coalesce(posting.quote->>'document_kind','commercial_sales_receipt'),
        'tax_invoice_enabled',coalesce((posting.quote->>'tax_invoice_enabled')::boolean,false),
        'vat_charged',coalesce((posting.quote->>'vat_charged')::boolean,(posting.quote->>'tax_amount_exact')::numeric>0),
        'vat_effective_at',posting.quote->'vat_effective_at',
        'eta_submission_enabled',coalesce((posting.quote->>'eta_submission_enabled')::boolean,false),
        'eta_submission_state',coalesce(posting.quote->>'eta_submission_state','not_configured'),
        'eta_accepted',coalesce((posting.quote->>'eta_accepted')::boolean,false),
        'legally_verified_by_software',false,
        'delivery_fee',null)
      from public.business_branches b where b.branch_id=posting.branch_id
    );
  end if;

  select * into invoice_row from public.business_invoices where invoice_id=p_invoice;
  if not found then return null; end if;
  select jsonb_build_object(
    'branch',jsonb_build_object('name_ar',b.name_ar,'name_en',b.name_en,'address_ar',b.address_ar,'address_en',b.address_en),
    'lines',coalesce((select jsonb_agg(jsonb_build_object('name',x.item_name,'quantity',x.quantity,'unit_price',x.unit_price,'subtotal',x.subtotal) order by x.created_at,x.order_item_id) from public.business_order_items x where x.order_id=i.order_id),jsonb_build_array(jsonb_build_object('name',i.service_name,'quantity',1,'unit_price',i.total+i.discount,'subtotal',i.total+i.discount))),
    'currency','EGP','discount',i.discount,'total',i.total,
    'tax_amount',case when i.current_terms_snapshot->>'state' in ('owner_reviewed_quote','customer_accepted','cashier_discount_applied') then (i.current_terms_snapshot#>>'{quote,tax_amount_exact}')::numeric else null end,
    'tax_configuration',coalesce(i.current_terms_snapshot->>'state',i.tax_terms_snapshot->>'state','not_recorded_in_legacy_invoice'),
    'tax_snapshot',coalesce(i.current_terms_snapshot,i.tax_terms_snapshot),
    'document_kind',case when coalesce(i.current_terms_snapshot,i.tax_terms_snapshot)#>>'{quote,tax_status}'='not_charged_owner_attested_not_registered' then 'commercial_sales_receipt' else null end,
    'delivery_fee',(select delivery_fee from public.business_order_fulfillments f where f.order_id=i.order_id))
  into snapshot
  from public.business_invoices i join public.business_branches b using(branch_id)
  where i.invoice_id=p_invoice;
  if invoice_row.reward_snapshot is null then return snapshot; end if;
  coverage:=private.reward_invoice_coverage(p_invoice);
  if invoice_row.total<>0 or not coalesce(coverage->>'state' in ('covered_by_reward','cancelled_reward'),false) then
    raise exception 'An issued reward document requires complete canonical coverage at creation' using errcode='42501';
  end if;
  return snapshot||jsonb_build_object('reward',invoice_row.reward_snapshot,'reward_coverage',coverage,
    'payment_status',case when coverage->>'state'='covered_by_reward' and invoice_row.status='active' then 'covered_by_reward' else 'cancelled' end,
    'payment_method','reward_coverage');
end
$$;

revoke all on function private.invoice_snapshot(text) from public,anon,authenticated,service_role;

notify pgrst,'reload schema';
commit;
