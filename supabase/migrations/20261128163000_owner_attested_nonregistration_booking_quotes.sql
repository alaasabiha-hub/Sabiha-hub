begin;

-- Original app bookings use their own frozen invoice terms path. Keep it
-- consistent with standalone cashier sales: an owner-attested non-registration
-- produces a zero-VAT commercial receipt without claiming an exemption, while
-- registered branches still require reviewed item classifications.
create or replace function private.customer_booking_invoice_tax_snapshot(
  p_invoice text,p_order uuid,p_branch uuid,p_total numeric
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  o public.business_orders;
  b public.bookings;
  line record;
  classification jsonb;
  operands jsonb:='[]'::jsonb;
  lines jsonb:='[]'::jsonb;
  calc jsonb;
  quote_lines jsonb;
  quote_total numeric;
  missing boolean:=false;
  registration_status text;
  registration_effective_at timestamptz;
  state_name text;
  snapshot jsonb;
begin
  if p_invoice is null or p_invoice not like 'BOOKING-%' or p_order is null or p_branch is null or p_total is null then
    return null;
  end if;
  select * into o from public.business_orders where order_id=p_order and order_type='service'
    and created_by='customer_booking' and branch_id=p_branch and order_number=p_invoice;
  select * into b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  if o.order_id is null or b.id is null or p_invoice<>'BOOKING-'||b.id::text then
    raise exception 'Canonical original booking invoice required' using errcode='42501';
  end if;

  select s.registration_status,s.updated_at into registration_status,registration_effective_at
    from private.owner_tax_registration_status s where s.branch_id=p_branch;
  if registration_status is null or registration_status not in('registered','not_registered') then
    missing:=true;
  end if;

  for line in select x.order_item_id,x.item_id,x.item_name,x.quantity,x.unit_price,x.subtotal,c.item_type
    from public.business_order_items x left join public.business_catalog_items c
      on c.item_id=x.item_id and c.branch_id=p_branch
    where x.order_id=p_order order by x.created_at,x.order_item_id
  loop
    if line.item_id is null or line.item_type is null or line.quantity<=0 or line.unit_price<0
       or round(line.unit_price*line.quantity,2)<>line.subtotal then
      raise exception 'Canonical frozen booking line required' using errcode='55000';
    end if;
    classification:=case when registration_status='registered'
      then private.resolve_owner_reviewed_tax(p_branch,line.item_id) else null end;
    lines:=lines||jsonb_build_array(jsonb_build_object(
      'line_id',line.order_item_id::text,'item_id',line.item_id,'item_type',line.item_type,
      'name',line.item_name,'quantity',line.quantity,'unit_price',line.unit_price,
      'catalog_subtotal',line.subtotal,
      'classification',case when classification is null then null else classification-'evidence_reference' end));

    if registration_status='not_registered' then
      operands:=operands||jsonb_build_array(jsonb_build_object(
        'line_id',line.order_item_id::text,'unit_price',line.unit_price,'quantity',line.quantity,
        'tax_mode','not_applicable_owner_attested_not_registered','tax_rate',0,
        'tax_status','verified','max_discount_percent',100,
        'allow_invoice_discount',true,'allow_stacking',false));
    elsif registration_status='registered' and classification is not null then
      operands:=operands||jsonb_build_array(jsonb_build_object(
        'line_id',line.order_item_id::text,'unit_price',line.unit_price,'quantity',line.quantity,
        'tax_mode',classification->'tax_mode','tax_rate',classification->'rate_percent',
        'tax_status','verified','legal_basis',classification->'legal_basis',
        'max_discount_percent',100,'allow_invoice_discount',true,'allow_stacking',false));
    else
      missing:=true;
    end if;
  end loop;
  if jsonb_array_length(lines)=0 then raise exception 'Booking invoice requires frozen service lines' using errcode='55000'; end if;

  if not missing then
    calc:=private.cashier_tax_amounts_core(operands,'fixed',0);
    quote_lines:=calc->'lines';
    quote_total:=(calc->>'total')::numeric;
    if registration_status='not_registered' then
      quote_lines:=(select jsonb_agg(x.value||jsonb_build_object(
        'tax_status','not_charged_owner_attested_not_registered','vat_charged',false)
        order by x.ordinality) from jsonb_array_elements(quote_lines) with ordinality x(value,ordinality));
      calc:=calc||jsonb_build_object(
        'business_tax_status','not_registered',
        'tax_status','not_charged_owner_attested_not_registered',
        'tax_mode','not_applicable_owner_attested_not_registered',
        'vat_charged',false,'tax_invoice_enabled',false,
        'document_kind','commercial_sales_receipt',
        'eta_submission_enabled',false,'eta_submission_state','not_configured',
        'vat_effective_at',registration_effective_at,
        'tax_display','No VAT charged; this is not an exemption or ETA receipt');
    else
      calc:=calc||jsonb_build_object(
        'business_tax_status','registered','tax_status','owner_reviewed_registered',
        'vat_charged',coalesce((calc->>'tax_amount_exact')::numeric,0)>0,
        'tax_invoice_enabled',false,'document_kind','commercial_sales_receipt',
        'eta_submission_enabled',false,'eta_submission_state','not_configured',
        'vat_effective_at',registration_effective_at);
    end if;
    calc:=jsonb_set(calc,'{lines}',quote_lines,true);
    state_name:=case when quote_total=p_total then 'owner_reviewed_quote' else 'customer_acceptance_required' end;
  else
    state_name:='review_required';
  end if;
  snapshot:=jsonb_build_object('version','booking-tax-terms-v2','invoice_id',p_invoice,
    'order_id',p_order,'booking_id',b.id,'branch_id',p_branch,'currency','EGP',
    'captured_at',clock_timestamp(),'source','frozen_booking_order_items',
    'business_tax_status',registration_status,'vat_effective_at',registration_effective_at,
    'state',state_name,'original_invoice_total',p_total,'lines',lines,
    'tax_snapshot_required_before_collection',true,'tax_assumed',false,
    'legally_verified_by_software',false,'eta_submission_enabled',false,
    'customer_acceptance_required',state_name='customer_acceptance_required');
  if calc is not null then snapshot:=snapshot||jsonb_build_object('quote',calc,'proposed_invoice_total',quote_total); end if;
  return snapshot||jsonb_build_object('terms_hash',encode(extensions.digest(snapshot::text,'sha256'),'hex'));
end $$;

-- The arithmetic kernel accepts this one explicit status-only mode. It is not
-- an exemption or product tax classification; the owner registration witness
-- is required by the booking/cashier server routes that construct the quote.
do $$
declare d text; old text; replacement text;
begin
  d:=pg_get_functiondef('private.cashier_tax_amounts_core(jsonb,text,numeric)'::regprocedure);
  old:=$old$mode is null or mode not in('inclusive','exclusive','exempt','non_taxable')or(mode in('inclusive','exclusive')and rate<=0)or(mode in('exempt','non_taxable')and(rate<>0 or length(trim(coalesce(v_line->>'legal_basis','')))not between 5 and 1000))$old$;
  replacement:=$new$mode is null or mode not in('inclusive','exclusive','exempt','non_taxable','not_applicable_owner_attested_not_registered')or(mode in('inclusive','exclusive')and rate<=0)or(mode='not_applicable_owner_attested_not_registered'and rate<>0)or(mode in('exempt','non_taxable')and(rate<>0 or length(trim(coalesce(v_line->>'legal_basis','')))not between 5 and 1000))$new$;
  if position(old in d)=0 then raise exception 'Cashier VAT arithmetic validation changed'; end if;
  execute replace(d,old,replacement);

  d:=pg_get_functiondef('private.mixed_loyalty_discount_core(jsonb,jsonb,bigint)'::regprocedure);
  old:=$old$entry->>'tax_mode'not in('inclusive','exclusive','exempt','non_taxable')$old$;
  replacement:=$new$entry->>'tax_mode'not in('inclusive','exclusive','exempt','non_taxable','not_applicable_owner_attested_not_registered')$new$;
  if position(old in d)=0 then raise exception 'Loyalty VAT-mode validation changed'; end if;
  execute replace(d,old,replacement);
end $$;

-- Permit the existing original-booking discount route to use the frozen
-- non-registration quote. Registered routes still require every classification.
create or replace function private.customer_booking_discount_quote(p_invoice text,p_mode text,p_value numeric)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; terms jsonb; line jsonb; quote_line jsonb;
  operands jsonb:='[]'::jsonb; calc jsonb; base numeric; discount_amount numeric; result jsonb;
begin
  select * into i from public.business_invoices where invoice_id=p_invoice;
  if not found or i.created_by<>'customer_booking' or i.reward_snapshot is not null
     or p_mode not in('fixed','percentage') or p_value is null or p_value<=0
     or p_value::text in('NaN','Infinity','-Infinity') or round(p_value,2)<>p_value
     or (p_mode='percentage' and p_value>100) then
    raise exception 'Valid original booking invoice discount required' using errcode='22023'; end if;
  terms:=i.tax_terms_snapshot;
  if terms->>'state' not in('owner_reviewed_quote','customer_acceptance_required')
     or terms->'lines' is null
     or (terms->>'business_tax_status' is distinct from 'not_registered'
       and exists(select 1 from jsonb_array_elements(terms->'lines') x where x->'classification' is null)) then
    raise exception 'Owner-reviewed tax status and frozen price snapshot required before discount' using errcode='55000';
  end if;
  if i.current_terms_snapshot->>'state' not in('owner_reviewed_quote','customer_accepted')
     or i.discount<>0 or exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=p_invoice)
     or exists(select 1 from public.business_payment_events p where p.invoice_id=p_invoice) then
    raise exception 'Discount must be applied once before any collection to the original booking invoice' using errcode='55000';
  end if;
  for line in select value from jsonb_array_elements(terms->'lines') loop
    select value into quote_line from jsonb_array_elements(terms#>'{quote,lines}')
      where value->>'line_id'=line->>'line_id';
    if quote_line is null then raise exception 'Frozen quote line is required' using errcode='55000'; end if;
    operands:=operands||jsonb_build_array(jsonb_build_object(
      'line_id',line->>'line_id','unit_price',line->'unit_price','quantity',line->'quantity',
      'tax_mode',case when terms->>'business_tax_status'='not_registered'
        then quote_line->'tax_mode' else line#>'{classification,tax_mode}' end,
      'tax_rate',case when terms->>'business_tax_status'='not_registered'
        then quote_line->'tax_rate' else line#>'{classification,rate_percent}' end,
      'tax_status','verified',
      'legal_basis',case when terms->>'business_tax_status'='not_registered'
        then null else line#>'{classification,legal_basis}' end,
      'max_discount_percent',100,'allow_invoice_discount',true,'allow_stacking',false));
  end loop;
  calc:=private.cashier_tax_amounts_core(operands,'fixed',0);
  base:=(calc->>'subtotal_before_discount_exact')::numeric;
  discount_amount:=case when p_mode='percentage' then round(base*p_value/100,2) else p_value end;
  if discount_amount<=0 or discount_amount>base then
    raise exception 'Discount exceeds the reviewed pre-tax service value' using errcode='22023'; end if;
  calc:=private.cashier_tax_amounts_core(operands,'fixed',discount_amount);
  if terms->>'business_tax_status'='not_registered' then
    calc:=calc||jsonb_build_object('business_tax_status','not_registered',
      'tax_status','not_charged_owner_attested_not_registered','vat_charged',false,
      'tax_invoice_enabled',false,'document_kind','commercial_sales_receipt',
      'eta_submission_enabled',false,'eta_submission_state','not_configured',
      'vat_effective_at',terms->'vat_effective_at');
  end if;
  result:=calc||jsonb_build_object('kind','booking_invoice_discount_quote_v1','invoice_id',p_invoice,
    'branch_id',i.branch_id,'booking_id',terms->>'booking_id','original_terms_hash',terms->>'terms_hash',
    'discount_mode',p_mode,'discount_value',p_value,'discount_amount',discount_amount,
    'discount_tax_treatment','commercial_before_tax','quote_only',true,'payment_recorded',false,
    'commission_basis','pre_discount_before_tax','commission_created',false);
  return result;
end $$;
revoke all on function private.customer_booking_discount_quote(text,text,numeric) from public,anon,authenticated,service_role;

-- Allow the customer points quote to consume the same explicit no-VAT lines;
-- the existing owner points rules and customer consent/hold remain unchanged.
do $$
declare d text; old text; replacement text;
begin
  d:=pg_get_functiondef('private.customer_booking_points_quote(text,uuid,bigint)'::regprocedure);
  old:=$old$if quote_line is null or line_witness->'classification' is null$old$;
  replacement:=$new$if quote_line is null or (line_witness->'classification' is null and source_quote->>'business_tax_status' is distinct from 'not_registered')$new$;
  if position(old in d)=0 then raise exception 'Booking points classification gate changed'; end if;
  d:=replace(d,old,replacement);
  old:=$old$or line_witness->'classification'->>'legal_basis' is null$old$;
  replacement:=$new$or (line_witness->'classification' is not null and line_witness->'classification'->>'legal_basis' is null)$new$;
  if position(old in d)=0 then raise exception 'Booking points legal-basis gate changed'; end if;
  d:=replace(d,old,replacement);
  old:=$old$'tax_rate',line_witness->'classification'->'rate_percent','tax_mode',line_witness->'classification'->'tax_mode',$old$;
  replacement:=$new$'tax_rate',case when line_witness->'classification' is null then quote_line->'tax_rate' else line_witness->'classification'->'rate_percent' end,
     'tax_mode',case when line_witness->'classification' is null then quote_line->'tax_mode' else line_witness->'classification'->'tax_mode' end,$new$;
  if position(old in d)=0 then raise exception 'Booking points quote tax fields changed'; end if;
  execute replace(d,old,replacement);
end $$;

-- Both ordinary and mixed cashier issuers persist catalog order lines from the
-- server-reviewed quote. The reviewed quote exposes `subtotal` (not the legacy
-- calculator's `catalog_amount`); keep compatibility with either shape while
-- deriving the fallback from that same server-built quote only.
do $$
declare signature text; d text; old text; replacement text;
begin
  old:=$old$(line->>'catalog_amount')::numeric);$old$;
  replacement:=$new$coalesce((line->>'catalog_amount')::numeric,(line->>'subtotal')::numeric));$new$;
  foreach signature in array array[
    'private.issue_cashier_invoice(uuid,uuid,uuid,integer,integer)',
    'private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'
  ] loop
    d:=pg_get_functiondef(signature::regprocedure);
    if position(old in d)=0 then raise exception 'Cashier issuer catalog subtotal contract changed for %',signature; end if;
    execute replace(d,old,replacement);
  end loop;
end $$;

notify pgrst,'reload schema';
commit;
