begin;

-- PIN-protected cashier branches authorize discounts through the later,
-- amount-aware cashier_pin_discount_allowed check. That check accepts either
-- the cashier's bounded permission or the one-time manager approval bound to
-- this draft/request. The older early guard ran before subtotal/approval
-- context existed and rejected every manager-approved discount.
do $$
declare
  definition text;
  old_guard text;
  new_guard text;
begin
  definition := pg_get_functiondef(
    'private.quote_cashier_cart(uuid,jsonb,text,numeric)'::regprocedure
  );
  old_guard := $old$
 if p_discount_value>0 and (case when exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required) then not private.cashier_pin_has_permission(p_branch,'invoice_discount') else private.active_staff_role()<>'owner'and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true') end)then raise exception 'Discount authorization required'using errcode='42501';end if;
$old$;
  new_guard := $new$
 if p_discount_value>0 and not exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required)
    and private.active_staff_role()<>'owner'
    and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true')
 then raise exception 'Discount authorization required'using errcode='42501';end if;
$new$;
  if position(old_guard in definition)>0 then
    execute replace(definition,old_guard,new_guard);
  elsif position(new_guard in definition)=0 then
    raise exception 'Cashier discount guard changed; inspect before applying';
  end if;
end $$;

notify pgrst, 'reload schema';
commit;
