begin;

-- PL/pgSQL's local `ordinal` variable conflicts with the CTE output column
-- in the quote-only tax-off allocation. Give that CTE column a unique name;
-- this changes no tax rules and does not enable invoice issuance.
do $$
declare
  d text;
  old text;
  replacement text;
begin
  d := pg_get_functiondef(
    'private.quote_cashier_cart_reviewed(uuid,jsonb,text,numeric)'::regprocedure
  );
  old := $q$with base as(select value j,(value->>'ordinal')::integer ordinal,(value->>'subtotal')::numeric gross from jsonb_array_elements(validated->'lines')),
   shares as(select *,case when subtotal_exact=0 then 0 else discount_exact*100*gross/subtotal_exact end exact_cents from base),
   ranked as(select *,floor(exact_cents) whole,row_number()over(order by exact_cents-floor(exact_cents)desc,ordinal) priority,sum(floor(exact_cents))over() allocated from shares),
   final as(select *, (whole+case when priority<=discount_exact*100-allocated then 1 else 0 end)/100 line_discount from ranked)
   select jsonb_agg(j||jsonb_build_object('base_before_discount_exact',gross,'invoice_discount_exact',line_discount,
    'net_before_tax_exact',gross-line_discount,'tax_amount_exact',0,'total',gross-line_discount,
    'classification_state','not_configured_not_registered','tax_amount',0,'discount',line_discount)order by ordinal)
   into tax_lines from final;$q$;
  replacement := $q$with base as(select value j,(value->>'ordinal')::integer line_ordinal,(value->>'subtotal')::numeric gross from jsonb_array_elements(validated->'lines')),
   shares as(select *,case when subtotal_exact=0 then 0 else discount_exact*100*gross/subtotal_exact end exact_cents from base),
   ranked as(select *,floor(exact_cents) whole,row_number()over(order by exact_cents-floor(exact_cents)desc,line_ordinal) priority,sum(floor(exact_cents))over() allocated from shares),
   final as(select *, (whole+case when priority<=discount_exact*100-allocated then 1 else 0 end)/100 line_discount from ranked)
   select jsonb_agg(j||jsonb_build_object('base_before_discount_exact',gross,'invoice_discount_exact',line_discount,
    'net_before_tax_exact',gross-line_discount,'tax_amount_exact',0,'total',gross-line_discount,
    'classification_state','not_configured_not_registered','tax_amount',0,'discount',line_discount)order by line_ordinal)
   into tax_lines from final;$q$;
  if position(old in d) = 0 then
    raise exception 'Reviewed quote allocation block changed; ambiguity fix not applied';
  end if;
  d := replace(d, old, replacement);
  execute d;
end
$$;

notify pgrst, 'reload schema';
commit;
