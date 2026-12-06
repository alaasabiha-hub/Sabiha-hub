begin;
create or replace function private.issue_cashier_invoice(
 p_request uuid,p_branch uuid,p_draft uuid,p_expected_draft_version integer,
 p_expected_binding_version integer
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
 actor uuid;d private.cashier_reviewed_drafts;b private.cashier_draft_subjects;
 prior private.cashier_invoice_postings;payload jsonb;current_quote jsonb;
 subject jsonb;invoice text;work uuid;line jsonb;number text;stock record;
begin
 actor:=private.cashier_cart_actor(p_branch);
 if p_request is null or p_draft is null or p_expected_draft_version is null or p_expected_binding_version is null then raise exception 'Saved draft and subject versions required'using errcode='22023';end if;
 payload:=jsonb_build_object('branch',p_branch,'draft',p_draft,'draft_version',p_expected_draft_version,'binding_version',p_expected_binding_version);
 perform pg_advisory_xact_lock(hashtextextended('cashier-issue:'||p_request,0));
 select *into prior from private.cashier_invoice_postings where request_id=p_request;
 if found then
  if prior.actor_id<>actor then raise exception 'Request unavailable'using errcode='42501';end if;
  if prior.payload<>payload then raise exception 'Immutable issuance request'using errcode='22023';end if;
  return jsonb_build_object('invoice_id',prior.invoice_id,'order_id',prior.order_id,'invoice_number',(select display_number from public.business_invoices where invoice_id=prior.invoice_id),'issued',true,'payment_status_at_issuance','unpaid','payment_status_requires_refresh',true,'payment_requires_cashier_confirmation',true);
 end if;
 select *into d from private.cashier_reviewed_drafts where draft_id=p_draft for update;
 if not found or d.actor_id<>actor or d.branch_id<>p_branch then raise exception 'Draft unavailable'using errcode='42501';end if;
 if d.version<>p_expected_draft_version or exists(select 1 from private.cashier_invoice_postings where draft_id=p_draft)then raise exception 'Draft changed or already issued'using errcode='40001';end if;
 select *into b from private.cashier_draft_subjects where draft_id=p_draft for update;
 if found then
  if b.version<>p_expected_binding_version or b.draft_version<>d.version then raise exception 'Current customer/car confirmation required'using errcode='40001';end if;
  if b.subject_kind<>'app_customer' then raise exception 'Offline invoice history adapter is not ready; no invoice issued'using errcode='55000';end if;
 elsif p_expected_binding_version<>0 then
  raise exception 'Current customer/car confirmation required'using errcode='40001';
 end if;
 perform 1 from public.business_catalog_items c where c.item_id in(select(value->>'item_id')::uuid from jsonb_array_elements(d.payload->'items'))order by c.item_id for update;
 perform 1 from private.owner_tax_active t where t.branch_id=p_branch and t.item_id in(select(value->>'item_id')::uuid from jsonb_array_elements(d.payload->'items'))order by t.item_id for share;
 perform set_config('app.sabiha_cashier_vehicle_id',coalesce(b.car_id::text,''),true);
 current_quote:=private.quote_cashier_cart_reviewed(p_branch,d.payload->'items',d.payload->>'discount_mode',(d.payload->>'discount_value')::numeric);
 if exists(select 1 from jsonb_array_elements(current_quote->'lines') x where x->>'item_type'='service') and current_quote->>'vehicle_pricing_ready' is distinct from 'true' then raise exception 'Bind a classified customer vehicle before issuing service lines'using errcode='55000';end if;
 if current_quote->>'can_issue' is distinct from 'true' then raise exception 'VAT status, reviewed classifications, service pricing, staffing or tracked stock is not ready for sale'using errcode='55000';end if;
 if(current_quote-'as_of')is distinct from(d.quote-'as_of')then raise exception 'Prices, stock or classification changed; save and confirm again'using errcode='40001';end if;
 if exists(select 1 from jsonb_array_elements(current_quote->'lines')where value->>'item_type'<>'product')then raise exception 'Mixed service work adapter is not ready; no invoice issued'using errcode='55000';end if;
 if exists(select 1 from public.business_catalog_items c where c.item_id in(select(value->>'item_id')::uuid from jsonb_array_elements(current_quote->'lines'))and c.stock_quantity is null)then raise exception 'Tracked product stock required'using errcode='55000';end if;
 if(current_quote->>'total')::numeric<=0 then raise exception 'Positive payable invoice required; use the separately authorized reward route'using errcode='55000';end if;
 if b.draft_id is null then
  subject:=jsonb_build_object('kind','walk_in_product','branch_id',p_branch);
 else
  perform 1 from public.customers where id=b.subject_id for share;
  perform 1 from public.vehicles where id=b.car_id for share;
  subject:=private.cashier_subject_snapshot(p_branch,b.subject_kind,b.subject_id,b.car_id);
  if subject<>b.subject_snapshot then raise exception 'Customer or car changed; confirm again'using errcode='40001';end if;
 end if;
 invoice:=gen_random_uuid()::text;work:=gen_random_uuid();
 insert into private.cashier_invoice_postings values(p_request,actor,payload,p_draft,invoice,work,p_branch,current_quote,subject,txid_current(),clock_timestamp());
 insert into public.business_orders(order_id,order_number,customer_id,customer_name,customer_phone,plate_number,service_name,order_type,branch_id,created_by)
 values(work,invoice,b.subject_id,subject->>'name',(select phone from public.customers where id=b.subject_id),subject->'car'->>'plate_number','منتجات / Products','product',p_branch,actor::text);
 for line in select value from jsonb_array_elements(current_quote->'lines')loop
  insert into public.business_order_items(order_id,item_id,item_name,quantity,unit_price,subtotal)values(work,(line->>'item_id')::uuid,line->>'name',(line->>'quantity')::integer,(line->>'unit_price')::numeric,coalesce((line->>'catalog_amount')::numeric,(line->>'subtotal')::numeric));
 end loop;
 insert into public.business_invoices(invoice_id,order_id,plate_number,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by)
 values(invoice,work,subject->'car'->>'plate_number','منتجات / Products',(current_quote->>'total')::numeric,(current_quote->>'invoice_discount_exact')::numeric,'product','cash_on_receipt',0,0,'[]',p_branch,actor::text);
 for stock in select c.item_id,c.stock_quantity,sum((x.value->>'quantity')::integer)::integer quantity from public.business_catalog_items c join jsonb_array_elements(current_quote->'lines')x on c.item_id=(x.value->>'item_id')::uuid group by c.item_id,c.stock_quantity order by c.item_id loop
  if stock.quantity>stock.stock_quantity then raise exception 'Insufficient stock'using errcode='55000';end if;
  update public.business_catalog_items set stock_quantity=stock.stock_quantity-stock.quantity,updated_at=clock_timestamp()where item_id=stock.item_id;
  insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,invoice_id)values(p_request,p_branch,stock.item_id,'pos_sale',stock.stock_quantity,stock.stock_quantity-stock.quantity,'Issued cashier product invoice',actor,invoice);
 end loop;
 select display_number into number from public.business_invoices where invoice_id=invoice;
 update public.business_orders set order_number=number where order_id=work;
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)values(actor::text,actor,'cashier_invoice_issued','business_invoices',invoice,p_branch,jsonb_build_object('draft_id',p_draft,'order_id',work,'total',current_quote->'total','payment_confirmed',false));
 return jsonb_build_object('invoice_id',invoice,'order_id',work,'invoice_number',number,'issued',true,'payment_status_at_issuance','unpaid','payment_status_requires_refresh',true,'payment_requires_cashier_confirmation',true);
end$$;
notify pgrst,'reload schema';
commit;
