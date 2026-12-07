begin;

-- A worker is a fulfillment and commission assignment, not a prerequisite for
-- issuing a correctly priced service receipt. Validate any supplied workers
-- normally; allow an empty crew and assign it before work starts.
do $$
declare
  d text;
  original text;
  replacement text;
begin
  d:=pg_get_functiondef(
    'private.quote_cashier_cart_reviewed(uuid,jsonb,text,numeric)'::regprocedure
  );
  original:=$old$issuance_ready:=unbound_services=0 and coalesce((validated->>'staff_configuration_complete')::boolean,false) and coalesce((calculated->>'total')::numeric,0)>0 and (private.cashier_inventory_sale_policy(p_branch)<>'block' or jsonb_array_length(private.cashier_inventory_shortages(p_branch,validated->'lines'))=0);$old$;
  replacement:=$new$issuance_ready:=unbound_services=0 and coalesce((calculated->>'total')::numeric,0)>0 and (private.cashier_inventory_sale_policy(p_branch)<>'block' or jsonb_array_length(private.cashier_inventory_shortages(p_branch,validated->'lines'))=0);$new$;
  if position(original in d)=0 then
    raise exception 'Reviewed quote worker gate changed; migration stopped safely';
  end if;
  d:=replace(d,original,replacement);
  execute d;

  d:=pg_get_functiondef(
    'private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure
  );
  original:=$old$if current_quote->>'staff_configuration_complete'<>'true' then
  raise exception 'Configured service workers required' using errcode='22023';
 end if;$old$;
  if position(original in d)=0 then
    raise exception 'Service issuance worker gate changed; migration stopped safely';
  end if;
  d:=replace(d,original,'');

  original:=$old$select array_agg(value::uuid order by value::uuid)into staff from jsonb_array_elements_text(line->'staff_ids')$old$;
  replacement:=$new$select coalesce(array_agg(value::uuid order by value::uuid),'{}'::uuid[]) into staff
    from jsonb_array_elements_text(case when jsonb_typeof(line->'staff_ids')='array' then line->'staff_ids' else '[]'::jsonb end)$new$;
  if position(original in d)=0 then
    raise exception 'Service worker collection changed; migration stopped safely';
  end if;
  d:=replace(d,original,replacement);

  original:=$old$select jsonb_agg(full_name order by user_id)into names from public.staff_profiles where user_id=any(staff)$old$;
  replacement:=$new$select coalesce(jsonb_agg(full_name order by user_id),'[]'::jsonb) into names
    from public.staff_profiles where user_id=any(staff)$new$;
  if position(original in d)=0 then
    raise exception 'Service worker name snapshot changed; migration stopped safely';
  end if;
  d:=replace(d,original,replacement);
  execute d;
end;
$$;

notify pgrst,'reload schema';
commit;
