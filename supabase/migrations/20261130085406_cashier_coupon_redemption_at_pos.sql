begin;

create table private.cashier_coupon_applications (
  draft_id uuid primary key references private.cashier_reviewed_drafts(draft_id),
  application_id uuid not null unique default gen_random_uuid(),
  branch_id uuid not null references public.business_branches(branch_id),
  actor_id uuid not null,
  customer_id uuid not null references public.customers(id),
  coupon_id uuid not null references public.business_coupons(coupon_id),
  coupon_code text not null,
  draft_version integer not null check (draft_version > 0),
  discount_amount numeric(12,2) not null check (discount_amount > 0),
  eligible_subtotal numeric(12,2) not null check (eligible_subtotal > 0),
  status text not null check (status in ('active','released','redeemed')),
  invoice_id text unique,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);
alter table private.cashier_coupon_applications enable row level security;
revoke all on private.cashier_coupon_applications from public,anon,authenticated,service_role;

create table private.cashier_coupon_commands (
  request_id uuid primary key,
  actor_id uuid not null,
  branch_id uuid not null references public.business_branches(branch_id),
  draft_id uuid not null references private.cashier_reviewed_drafts(draft_id),
  payload jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.cashier_coupon_commands enable row level security;
revoke all on private.cashier_coupon_commands from public,anon,authenticated,service_role;

create function private.apply_cashier_coupon_to_draft(
  p_request uuid,p_branch uuid,p_draft uuid,p_expected_version integer,p_coupon_code text
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid;
  d private.cashier_reviewed_drafts;
  binding private.cashier_draft_subjects;
  prior private.cashier_coupon_commands;
  active_application private.cashier_coupon_applications;
  coupon public.business_coupons;
  coupon_result jsonb;
  updated_quote jsonb;
  normalized_code text:=nullif(upper(trim(coalesce(p_coupon_code,''))),'');
  new_version integer;
  payload jsonb;
  result jsonb;
  discount_amount numeric(12,2):=0;
  eligible_subtotal numeric(12,2):=0;
begin
  actor:=private.cashier_cart_actor(p_branch);
  if p_request is null or p_draft is null or p_expected_version is null then
    raise exception 'A saved draft and current version are required' using errcode='22023';
  end if;
  payload:=jsonb_build_object('branch',p_branch,'draft',p_draft,'version',p_expected_version,'coupon_code',normalized_code);
  perform pg_advisory_xact_lock(hashtextextended('cashier-coupon:'||p_request,0));
  select * into prior from private.cashier_coupon_commands where request_id=p_request for update;
  if found then
    if prior.actor_id<>actor or prior.branch_id<>p_branch or prior.draft_id<>p_draft or prior.payload<>payload then
      raise exception 'Coupon request id was reused with different details' using errcode='22023';
    end if;
    return prior.result;
  end if;

  select * into d from private.cashier_reviewed_drafts where draft_id=p_draft for update;
  if not found or d.actor_id<>actor or d.branch_id<>p_branch then
    raise exception 'Draft unavailable' using errcode='42501';
  end if;
  if d.version<>p_expected_version then
    raise exception 'Draft changed; refresh it before applying a coupon' using errcode='40001';
  end if;
  if jsonb_typeof(d.payload->'items')<>'array' or jsonb_array_length(d.payload->'items')=0 then
    raise exception 'Add a sale item before applying a coupon' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_array_elements(d.payload->'items') x
    join public.business_catalog_items c on c.item_id=(x->>'item_id')::uuid
    where c.item_type<>'product' or not c.is_active or not c.is_public) then
    raise exception 'Marketing coupons apply only to published products' using errcode='55000';
  end if;
  if exists(select 1 from jsonb_array_elements(d.payload->'items') x
    left join public.business_catalog_items c on c.item_id=(x->>'item_id')::uuid
    where c.item_id is null or not c.is_active) then
    raise exception 'The coupon cart contains an unavailable sale item' using errcode='55000';
  end if;
  select * into binding from private.cashier_draft_subjects
  where draft_id=p_draft and actor_id=actor and branch_id=p_branch for share;
  if not found or binding.draft_version<>d.version or binding.subject_kind<>'app_customer' then
    raise exception 'Bind a verified app customer before applying a marketing coupon' using errcode='55000';
  end if;
  if not exists(select 1 from public.customers where id=binding.subject_id) then
    raise exception 'The bound customer is unavailable' using errcode='55000';
  end if;

  select * into active_application from private.cashier_coupon_applications
  where draft_id=p_draft and status='active' for update;
  if normalized_code is not null and coalesce((d.payload->>'discount_value')::numeric,0)<>0
     and (not found or coalesce((d.payload->>'discount_value')::numeric,0)<>active_application.discount_amount) then
    raise exception 'Remove the manual discount before applying a coupon' using errcode='55000';
  end if;
  if normalized_code is null then
    if not found then
      if coalesce((d.payload->>'cashier_coupon_code'),'')<>'' or coalesce((d.payload->>'discount_value')::numeric,0)<>0 then
        raise exception 'Coupon application state is inconsistent; refresh the draft' using errcode='40001';
      end if;
      updated_quote:=private.quote_cashier_cart_reviewed(p_branch,d.payload->'items','fixed',0);
    else
      update private.cashier_coupon_applications set status='released',updated_at=clock_timestamp()
      where draft_id=p_draft and status='active';
      updated_quote:=private.quote_cashier_cart_reviewed(p_branch,d.payload->'items','fixed',0);
    end if;
    update private.cashier_reviewed_drafts
      set payload=(d.payload-'cashier_coupon_code')||jsonb_build_object('discount_mode','fixed','discount_value',0),
          quote=updated_quote,version=version+1,updated_at=clock_timestamp()
      where draft_id=p_draft returning version into new_version;
    update private.cashier_draft_subjects set draft_version=new_version,updated_at=clock_timestamp()
      where draft_id=p_draft and actor_id=actor and branch_id=p_branch and draft_version=d.version;
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
      values(actor::text,actor,'cashier_coupon_removed','cashier_coupon_applications',p_draft::text,p_branch,
        jsonb_build_object('draft_id',p_draft,'version',new_version),'Cashier removed the marketing coupon before invoice issuance');
    result:=jsonb_build_object('draft_id',p_draft,'version',new_version,'quote',updated_quote,'coupon_code',null,'discount_amount',0,'removed',true);
  else
    select * into coupon from public.business_coupons
      where code=normalized_code and branch_id=p_branch and is_active for update;
    if not found then raise exception 'Coupon is inactive or belongs to another branch' using errcode='55000';end if;
    coupon_result:=public._calculate_customer_coupon(binding.subject_id,normalized_code,d.payload->'items');
    if coalesce((coupon_result->>'is_valid')::boolean,false) is not true then
      raise exception 'Coupon not eligible: %',coalesce(coupon_result->>'reason','review the coupon terms') using errcode='55000';
    end if;
    discount_amount:=round((coupon_result->>'discount_amount')::numeric,2);
    eligible_subtotal:=round((coupon_result->>'eligible_subtotal')::numeric,2);
    if discount_amount<=0 or eligible_subtotal<=0 then
      raise exception 'Coupon does not provide a positive discount for this cart' using errcode='55000';
    end if;
    update private.cashier_reviewed_drafts
      set payload=(d.payload||jsonb_build_object('discount_mode','fixed','discount_value',discount_amount,'cashier_coupon_code',normalized_code)),
          version=version+1,updated_at=clock_timestamp()
      where draft_id=p_draft returning version into new_version;
    if exists(select 1 from private.cashier_coupon_applications where draft_id=p_draft and status='redeemed') then
      raise exception 'A coupon cannot be changed after invoice issuance' using errcode='55000';
    end if;
    insert into private.cashier_coupon_applications(
      draft_id,branch_id,actor_id,customer_id,coupon_id,coupon_code,draft_version,
      discount_amount,eligible_subtotal,status,invoice_id
    ) values(p_draft,p_branch,actor,binding.subject_id,coupon.coupon_id,coupon.code,new_version,
      discount_amount,eligible_subtotal,'active',null)
    on conflict(draft_id) do update set branch_id=excluded.branch_id,actor_id=excluded.actor_id,
      customer_id=excluded.customer_id,coupon_id=excluded.coupon_id,coupon_code=excluded.coupon_code,
      draft_version=excluded.draft_version,discount_amount=excluded.discount_amount,
      eligible_subtotal=excluded.eligible_subtotal,status='active',invoice_id=null,updated_at=clock_timestamp();
    update private.cashier_draft_subjects set draft_version=new_version,updated_at=clock_timestamp()
      where draft_id=p_draft and actor_id=actor and branch_id=p_branch and draft_version=d.version;
    updated_quote:=private.quote_cashier_coupon_cart_reviewed(p_branch,p_draft,d.payload->'items',discount_amount);
    if updated_quote->>'kind'<>'cashier_cart_reviewed_quote_v2' or updated_quote->>'can_issue'<>'true'
       or round((updated_quote->>'invoice_discount_exact')::numeric,2)<>discount_amount then
      raise exception 'Coupon discount cannot be applied to the reviewed cashier quote' using errcode='55000';
    end if;
    update private.cashier_reviewed_drafts set quote=updated_quote where draft_id=p_draft and version=new_version;
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
      values(actor::text,actor,'cashier_coupon_applied','business_coupons',coupon.coupon_id::text,p_branch,
        jsonb_build_object('draft_id',p_draft,'coupon_code',coupon.code,'discount_amount',discount_amount,'version',new_version),
        'Marketing coupon applied to a verified customer sale');
    result:=jsonb_build_object('draft_id',p_draft,'version',new_version,'quote',updated_quote,
      'coupon_code',coupon.code,'discount_amount',discount_amount,'removed',false);
  end if;
  insert into private.cashier_coupon_commands(request_id,actor_id,branch_id,draft_id,payload,result)
    values(p_request,actor,p_branch,p_draft,payload,result);
  return result;
end
$$;

-- Coupons are owner-approved marketing offers, not manual cashier discounts.
-- The helper still runs the normal zero-discount authorization/price checks,
-- then feeds the validated coupon amount to the canonical tax calculator.
create function private.quote_cashier_coupon_cart_reviewed(
  p_branch uuid,p_draft uuid,p_items jsonb,p_discount_amount numeric
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid;d private.cashier_reviewed_drafts;application private.cashier_coupon_applications;
  binding private.cashier_draft_subjects;coupon_result jsonb;base_quote jsonb;source jsonb;
  operands jsonb:='[]';calculated jsonb;row_amount jsonb;outlines jsonb:='[]';line_base numeric;
  workers jsonb;worker jsonb;begin
 actor:=private.cashier_cart_actor(p_branch);
 select *into d from private.cashier_reviewed_drafts where draft_id=p_draft for share;
 select *into application from private.cashier_coupon_applications where draft_id=p_draft and status='active' for share;
 if d.draft_id is null or d.actor_id<>actor or d.branch_id<>p_branch or application.draft_id is null
   or application.actor_id<>actor or application.branch_id<>p_branch or application.draft_version<>d.version
   or d.payload->>'cashier_coupon_code'<>application.coupon_code
   or coalesce((d.payload->>'discount_value')::numeric,0)<>application.discount_amount
   or p_discount_amount<>application.discount_amount or d.payload->'items' is distinct from p_items then
   raise exception 'Current owner-approved coupon quote required'using errcode='42501';
 end if;
 select *into binding from private.cashier_draft_subjects where draft_id=p_draft and branch_id=p_branch
   and actor_id=actor and subject_kind='app_customer';
 if binding.draft_id is null or binding.subject_id<>application.customer_id or binding.draft_version<>d.version then
   raise exception 'Coupon customer confirmation changed; bind the customer again'using errcode='40001';
 end if;
 coupon_result:=public._calculate_customer_coupon(application.customer_id,application.coupon_code,p_items);
 if coalesce((coupon_result->>'is_valid')::boolean,false)is not true
   or round((coupon_result->>'discount_amount')::numeric,2)<>application.discount_amount
   or round((coupon_result->>'eligible_subtotal')::numeric,2)<>application.eligible_subtotal then
   raise exception 'Coupon eligibility changed; refresh the quote'using errcode='55000';
 end if;
 base_quote:=private.quote_cashier_cart_reviewed(p_branch,p_items,'fixed',0);
 if base_quote->>'kind'<>'cashier_cart_reviewed_quote_v2' or base_quote->>'can_issue'<>'true' then
   raise exception 'Base price, service, stock or tax setup is not ready'using errcode='55000';
 end if;
 for source in select value from jsonb_array_elements(base_quote->'lines')loop
   operands:=operands||jsonb_build_array(jsonb_build_object(
     'line_id',lpad(source->>'ordinal',10,'0'),'unit_price',source->'unit_price','quantity',source->'quantity',
     'tax_mode',source->'tax_mode','tax_rate',source->'tax_rate','tax_status','verified',
     'legal_basis',coalesce(source->>'legal_basis',''),'max_discount_percent',100,
     'allow_invoice_discount',true,'allow_stacking',false));
 end loop;
 calculated:=private.cashier_tax_amounts_core(operands,'fixed',application.discount_amount);
 for source in select value from jsonb_array_elements(base_quote->'lines')loop
   select value into strict row_amount from jsonb_array_elements(calculated->'lines')
     where value->>'line_id'=lpad(source->>'ordinal',10,'0');
   line_base:=(row_amount->>'base_before_discount_exact')::numeric;workers:='[]';
   if source->>'item_type'='service' and private.active_staff_role()='owner'then
     for worker in select value from jsonb_array_elements(coalesce(source->'commission_estimate','[]'))loop
       workers:=workers||jsonb_build_array(jsonb_build_object('staff_id',worker->'staff_id',
         'rate_percent',worker->'rate_percent','estimated_amount',round(line_base*(worker->>'rate_percent')::numeric/100/
           greatest(jsonb_array_length(source->'staff_ids'),1),2)));
     end loop;
   end if;
   outlines:=outlines||jsonb_build_array((source-'commission_estimate'-'subtotal'-'tax_rate'-'tax_code'-'discount'-'net_before_tax'-'tax_amount'-'total')||row_amount||jsonb_build_object(
     'commission_basis_version','service_before_discount_excluding_tax_v1',
     'commission_basis_exact',case when source->>'item_type'='service'then line_base else 0 end,
     'commission_estimate',case when private.active_staff_role()='owner'then workers else null end));
 end loop;
 return (calculated-'lines')||jsonb_build_object('kind','cashier_cart_reviewed_quote_v2','branch_id',p_branch,
   'as_of',base_quote->'as_of','lines',outlines,'staff_configuration_complete',base_quote->'staff_configuration_complete',
   'commission_basis_version','service_before_discount_excluding_tax_v1','commission_requires_completed_service',true,
   'discount_source','validated_marketing_coupon','promotion_stacking_supported',false,
   'legally_verified_by_software',false,'eta_accepted',false,'can_issue',true,'quote_only',true,'earned_commission',false,
   'vehicle_id',base_quote->'vehicle_id','vehicle_class_code',base_quote->'vehicle_class_code',
   'vehicle_pricing_ready',base_quote->'vehicle_pricing_ready');
end$$;

create or replace function private.issue_cashier_invoice(
 p_request uuid,p_branch uuid,p_draft uuid,p_expected_draft_version integer,
 p_expected_binding_version integer
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid;d private.cashier_reviewed_drafts;b private.cashier_draft_subjects;
 prior private.cashier_invoice_postings;application private.cashier_coupon_applications;
 payload jsonb;current_quote jsonb;subject jsonb;invoice text;work uuid;line jsonb;number text;stock record;begin
 actor:=private.cashier_cart_actor(p_branch);
 if p_request is null or p_draft is null or p_expected_draft_version is null or p_expected_binding_version is null then
   raise exception 'Saved draft and subject versions required'using errcode='22023';
 end if;
 payload:=jsonb_build_object('branch',p_branch,'draft',p_draft,'draft_version',p_expected_draft_version,'binding_version',p_expected_binding_version);
 perform pg_advisory_xact_lock(hashtextextended('cashier-issue:'||p_request,0));
 select *into prior from private.cashier_invoice_postings where request_id=p_request;
 if found then
   if prior.actor_id<>actor then raise exception 'Request unavailable'using errcode='42501';end if;
   if prior.payload<>payload then raise exception 'Immutable issuance request'using errcode='22023';end if;
   return jsonb_build_object('invoice_id',prior.invoice_id,'order_id',prior.order_id,
     'invoice_number',(select display_number from public.business_invoices where invoice_id=prior.invoice_id),
     'issued',true,'payment_status_at_issuance','unpaid','payment_status_requires_refresh',true,
     'payment_requires_cashier_confirmation',true);
 end if;
 select *into d from private.cashier_reviewed_drafts where draft_id=p_draft for update;
 if not found or d.actor_id<>actor or d.branch_id<>p_branch then raise exception 'Draft unavailable'using errcode='42501';end if;
 if d.version<>p_expected_draft_version or exists(select 1 from private.cashier_invoice_postings where draft_id=p_draft)then
   raise exception 'Draft changed or already issued'using errcode='40001';
 end if;
 select *into b from private.cashier_draft_subjects where draft_id=p_draft for update;
 if found then
   if b.version<>p_expected_binding_version or b.draft_version<>d.version then
     raise exception 'Current customer/car confirmation required'using errcode='40001';
   end if;
   if b.subject_kind<>'app_customer' then raise exception 'Offline invoice history adapter is not ready; no invoice issued'using errcode='55000';end if;
 elsif p_expected_binding_version<>0 then raise exception 'Current customer/car confirmation required'using errcode='40001';
 end if;
 perform 1 from public.business_catalog_items c where c.item_id in(select(value->>'item_id')::uuid from jsonb_array_elements(d.payload->'items'))order by c.item_id for update;
 perform 1 from private.owner_tax_active t where t.branch_id=p_branch and t.item_id in(select(value->>'item_id')::uuid from jsonb_array_elements(d.payload->'items'))order by t.item_id for share;
 perform set_config('app.sabiha_cashier_vehicle_id',coalesce(b.car_id::text,''),true);
 select *into application from private.cashier_coupon_applications where draft_id=p_draft and status='active' for update;
 if found then
   current_quote:=private.quote_cashier_coupon_cart_reviewed(p_branch,p_draft,d.payload->'items',application.discount_amount);
 else
   current_quote:=private.quote_cashier_cart_reviewed(p_branch,d.payload->'items',d.payload->>'discount_mode',(d.payload->>'discount_value')::numeric);
 end if;
 if exists(select 1 from jsonb_array_elements(current_quote->'lines')x where x->>'item_type'='service')and current_quote->>'vehicle_pricing_ready'is distinct from'true' then
   raise exception 'Bind a classified customer vehicle before issuing service lines'using errcode='55000';
 end if;
 if current_quote->>'can_issue'is distinct from'true' then raise exception 'VAT status, reviewed classifications, service pricing, staffing or tracked stock is not ready for sale'using errcode='55000';end if;
 if(current_quote-'as_of')is distinct from(d.quote-'as_of')then raise exception 'Prices, stock or classification changed; save and confirm again'using errcode='40001';end if;
 if exists(select 1 from jsonb_array_elements(current_quote->'lines')where value->>'item_type'<>'product')then raise exception 'Mixed service work adapter is not ready; no invoice issued'using errcode='55000';end if;
 if exists(select 1 from public.business_catalog_items c where c.item_id in(select(value->>'item_id')::uuid from jsonb_array_elements(current_quote->'lines'))and c.stock_quantity is null)then raise exception 'Tracked product stock required'using errcode='55000';end if;
 if(current_quote->>'total')::numeric<=0 then raise exception 'Positive payable invoice required; use the separately authorized reward route'using errcode='55000';end if;
 if b.draft_id is null then subject:=jsonb_build_object('kind','walk_in_product','branch_id',p_branch);
 else
   perform 1 from public.customers where id=b.subject_id for share;perform 1 from public.vehicles where id=b.car_id for share;
   subject:=private.cashier_subject_snapshot(p_branch,b.subject_kind,b.subject_id,b.car_id);
   if subject<>b.subject_snapshot then raise exception 'Customer or car changed; confirm again'using errcode='40001';end if;
 end if;
 invoice:=gen_random_uuid()::text;work:=gen_random_uuid();
 insert into private.cashier_invoice_postings values(p_request,actor,payload,p_draft,invoice,work,p_branch,current_quote,subject,txid_current(),clock_timestamp());
 insert into public.business_orders(order_id,order_number,customer_id,customer_name,customer_phone,plate_number,service_name,order_type,branch_id,created_by,coupon_id,coupon_code,coupon_discount)
 values(work,invoice,b.subject_id,subject->>'name',(select phone from public.customers where id=b.subject_id),subject->'car'->>'plate_number','منتجات / Products','product',p_branch,actor::text,application.coupon_id,application.coupon_code,coalesce(application.discount_amount,0));
 for line in select value from jsonb_array_elements(current_quote->'lines')loop
   insert into public.business_order_items(order_id,item_id,item_name,quantity,unit_price,subtotal)
   values(work,(line->>'item_id')::uuid,line->>'name',(line->>'quantity')::integer,(line->>'unit_price')::numeric,
     coalesce((line->>'catalog_amount')::numeric,(line->>'subtotal')::numeric));
 end loop;
 insert into public.business_invoices(invoice_id,order_id,plate_number,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by)
 values(invoice,work,subject->'car'->>'plate_number','منتجات / Products',(current_quote->>'total')::numeric,
   (current_quote->>'invoice_discount_exact')::numeric,'product','cash_on_receipt',0,0,'[]',p_branch,actor::text);
 for stock in select c.item_id,c.stock_quantity,sum((x.value->>'quantity')::integer)::integer quantity
   from public.business_catalog_items c join jsonb_array_elements(current_quote->'lines')x on c.item_id=(x.value->>'item_id')::uuid
   group by c.item_id,c.stock_quantity order by c.item_id loop
   if stock.quantity>stock.stock_quantity then raise exception 'Insufficient stock'using errcode='55000';end if;
   update public.business_catalog_items set stock_quantity=stock.stock_quantity-stock.quantity,updated_at=clock_timestamp()where item_id=stock.item_id;
   insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,invoice_id)
   values(p_request,p_branch,stock.item_id,'pos_sale',stock.stock_quantity,stock.stock_quantity-stock.quantity,'Issued cashier product invoice',actor,invoice);
 end loop;
 select display_number into number from public.business_invoices where invoice_id=invoice;
 update public.business_orders set order_number=number where order_id=work;
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
 values(actor::text,actor,'cashier_invoice_issued','business_invoices',invoice,p_branch,
   jsonb_build_object('draft_id',p_draft,'order_id',work,'total',current_quote->'total','payment_confirmed',false));
 return jsonb_build_object('invoice_id',invoice,'order_id',work,'invoice_number',number,'issued',true,
   'payment_status_at_issuance','unpaid','payment_status_requires_refresh',true,'payment_requires_cashier_confirmation',true);
end$$;

create function private.commit_cashier_coupon_redemption_from_order()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare
  posting private.cashier_invoice_postings;
  draft private.cashier_reviewed_drafts;
  application private.cashier_coupon_applications;
  coupon_result jsonb;
  inserted integer;
begin
  select * into posting from private.cashier_invoice_postings
    where order_id=new.order_id and creator_xid=txid_current();
  if not found then return new;end if;
  select * into application from private.cashier_coupon_applications
    where draft_id=posting.draft_id for update;
  if not found or application.status='released' then return new;end if;
  if application.status='redeemed' then
    if application.invoice_id=posting.invoice_id then return new;end if;
    raise exception 'Coupon application was already consumed by another invoice' using errcode='23505';
  end if;
  select * into draft from private.cashier_reviewed_drafts where draft_id=posting.draft_id;
  if application.branch_id<>posting.branch_id or application.actor_id<>posting.actor_id
     or application.draft_version<>(posting.payload->>'draft_version')::integer
     or draft.version<>application.draft_version
     or posting.subject->>'kind'<>'app_customer'
     or application.customer_id<>(posting.subject->>'id')::uuid
     or draft.payload->>'cashier_coupon_code'<>application.coupon_code
     or round((posting.quote->>'invoice_discount_exact')::numeric,2)<>application.discount_amount then
    raise exception 'Coupon details changed; no invoice was issued' using errcode='40001';
  end if;
  coupon_result:=public._calculate_customer_coupon(application.customer_id,application.coupon_code,draft.payload->'items');
  if coalesce((coupon_result->>'is_valid')::boolean,false) is not true
     or round((coupon_result->>'discount_amount')::numeric,2)<>application.discount_amount
     or round((coupon_result->>'eligible_subtotal')::numeric,2)<>application.eligible_subtotal then
    raise exception 'Coupon eligibility changed before invoice issuance' using errcode='55000';
  end if;
  insert into public.business_coupon_redemptions(
    coupon_id,customer_id,order_id,request_id,subtotal,eligible_subtotal,discount_amount
  ) values(
    application.coupon_id,application.customer_id,new.order_id,application.application_id,
    round((coupon_result->>'subtotal')::numeric,2),application.eligible_subtotal,application.discount_amount
  ) on conflict(request_id) do nothing;
  get diagnostics inserted=row_count;
  if inserted=0 and not exists(select 1 from public.business_coupon_redemptions
      where request_id=application.application_id and coupon_id=application.coupon_id
        and customer_id=application.customer_id and order_id=new.order_id
        and discount_amount=application.discount_amount) then
    raise exception 'Coupon redemption idempotency conflict' using errcode='23505';
  end if;
  update private.cashier_coupon_applications set status='redeemed',invoice_id=posting.invoice_id,updated_at=clock_timestamp()
    where draft_id=posting.draft_id and status='active';
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
    values(posting.actor_id::text,posting.actor_id,'cashier_coupon_redeemed','business_coupon_redemptions',application.application_id::text,
      posting.branch_id,jsonb_build_object('invoice_id',posting.invoice_id,'order_id',new.order_id,'coupon_id',application.coupon_id,
      'discount_amount',application.discount_amount),'Coupon redemption committed with cashier invoice issuance');
  return new;
end
$$;
create trigger cashier_coupon_redemption_on_order
  after insert on public.business_orders
  for each row execute function private.commit_cashier_coupon_redemption_from_order();

create function private.attach_cashier_coupon_to_order()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare posting private.cashier_invoice_postings;application private.cashier_coupon_applications;
begin
  select * into posting from private.cashier_invoice_postings
    where order_id=new.order_id and creator_xid=txid_current();
  if not found then return new;end if;
  select * into application from private.cashier_coupon_applications
    where draft_id=posting.draft_id and status='active' for update;
  if not found then return new;end if;
  if application.branch_id<>posting.branch_id or application.actor_id<>posting.actor_id
     or application.draft_version<>(posting.payload->>'draft_version')::integer
     or application.customer_id<>(posting.subject->>'id')::uuid
     or posting.subject->>'kind'<>'app_customer'
     or application.coupon_code is distinct from (select payload->>'cashier_coupon_code'
       from private.cashier_reviewed_drafts where draft_id=posting.draft_id)
     or application.discount_amount<>round((posting.quote->>'invoice_discount_exact')::numeric,2) then
    raise exception 'Coupon terms do not match this cashier invoice' using errcode='40001';
  end if;
  new.coupon_id:=application.coupon_id;
  new.coupon_code:=application.coupon_code;
  new.coupon_discount:=application.discount_amount;
  return new;
end
$$;
create trigger cashier_attach_coupon_before_order
  before insert on public.business_orders
  for each row execute function private.attach_cashier_coupon_to_order();

revoke all on function private.apply_cashier_coupon_to_draft(uuid,uuid,uuid,integer,text),
  private.commit_cashier_coupon_redemption_from_order(),private.attach_cashier_coupon_to_order() from public,anon,authenticated,service_role;
-- The public invoker wrapper must be able to reach this tightly-scoped helper.
-- Authorization, terminal PIN, branch, actor and draft ownership are checked
-- inside the security-definer implementation before it can change any data.
grant execute on function private.apply_cashier_coupon_to_draft(uuid,uuid,uuid,integer,text) to authenticated;
create function public.apply_cashier_coupon_to_draft(
  p_request uuid,p_branch uuid,p_draft uuid,p_expected_version integer,p_coupon_code text
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.apply_cashier_coupon_to_draft($1,$2,$3,$4,$5)
$$;
revoke all on function public.apply_cashier_coupon_to_draft(uuid,uuid,uuid,integer,text) from public,anon,service_role;
grant execute on function public.apply_cashier_coupon_to_draft(uuid,uuid,uuid,integer,text) to authenticated;

notify pgrst,'reload schema';
commit;
