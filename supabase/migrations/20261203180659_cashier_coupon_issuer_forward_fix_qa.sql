begin;

-- Preserve the later unbound-product receipt safeguards while restoring the
-- marketing-coupon path. The earlier coupon migration is already present on
-- QA; this forward-only patch prevents its quote path from being overwritten
-- by the later product-only issuer definition.
do $$
declare
  d text;
  old text;
  replacement text;
begin
  d := pg_get_functiondef(
    'private.issue_cashier_invoice(uuid,uuid,uuid,integer,integer)'::regprocedure
  );

  old := $old$
 prior private.cashier_invoice_postings;payload jsonb;current_quote jsonb;
 subject jsonb;invoice text;work uuid;line jsonb;number text;stock record;
$old$;
  replacement := $new$
 prior private.cashier_invoice_postings;application private.cashier_coupon_applications;
 payload jsonb;current_quote jsonb;
 subject jsonb;invoice text;work uuid;line jsonb;number text;stock record;
$new$;
  if position(old in d) = 0 then
    raise exception 'Cashier invoice declaration changed; coupon fix not applied';
  end if;
  d := replace(d, old, replacement);

  old := $old$current_quote:=private.quote_cashier_cart_reviewed(p_branch,d.payload->'items',d.payload->>'discount_mode',(d.payload->>'discount_value')::numeric);$old$;
  replacement := $new$
 select * into application from private.cashier_coupon_applications
   where draft_id=p_draft and status='active' for update;
 if found then
   current_quote:=private.quote_cashier_coupon_cart_reviewed(p_branch,p_draft,d.payload->'items',application.discount_amount);
 else
   current_quote:=private.quote_cashier_cart_reviewed(p_branch,d.payload->'items',d.payload->>'discount_mode',(d.payload->>'discount_value')::numeric);
 end if;$new$;
  if position(old in d) = 0 then
    raise exception 'Cashier invoice quote changed; coupon fix not applied';
  end if;
  d := replace(d, old, replacement);

  old := $old$insert into public.business_orders(order_id,order_number,customer_id,customer_name,customer_phone,plate_number,service_name,order_type,branch_id,created_by)
 values(work,invoice,b.subject_id,subject->>'name',(select phone from public.customers where id=b.subject_id),subject->'car'->>'plate_number','منتجات / Products','product',p_branch,actor::text);$old$;
  replacement := $new$insert into public.business_orders(order_id,order_number,customer_id,customer_name,customer_phone,plate_number,service_name,order_type,branch_id,created_by,coupon_id,coupon_code,coupon_discount)
 values(work,invoice,b.subject_id,subject->>'name',(select phone from public.customers where id=b.subject_id),subject->'car'->>'plate_number','منتجات / Products','product',p_branch,actor::text,application.coupon_id,application.coupon_code,coalesce(application.discount_amount,0));$new$;
  if position(old in d) = 0 then
    raise exception 'Cashier order snapshot changed; coupon metadata fix not applied';
  end if;
  d := replace(d, old, replacement);

  execute d;
end;
$$;

notify pgrst, 'reload schema';
commit;
