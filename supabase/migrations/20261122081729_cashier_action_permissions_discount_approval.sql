begin;

-- Employee PIN sessions carry the independently assigned action capabilities.
-- Discount limits remain fail-closed: zero means no discount authority.
create or replace function private.cashier_pin_has_permission(p_branch uuid,p_permission text)
returns boolean language plpgsql volatile security definer set search_path=pg_catalog as $$
declare session_context jsonb;
begin
  if p_permission not in('cashier','invoice_discount','refunds','inventory','shift_close',
      'cancel','price_edit','manager_discount_approval','discount_order','discount_line') then
    raise exception 'Unsupported cashier permission' using errcode='22023';
  end if;
  if not exists(select 1 from private.cashier_pin_branch_policy b where b.branch_id=p_branch and b.pin_required) then
    return true;
  end if;
  session_context:=private.require_cashier_pin_session(p_branch);
  return coalesce((session_context->'permissions'->>p_permission)::boolean,false);
end $$;
revoke all on function private.cashier_pin_has_permission(uuid,text) from public,anon,authenticated,service_role;

create or replace function private.cashier_pin_discount_allowed(
  p_branch uuid,p_mode text,p_value numeric,p_subtotal numeric
) returns boolean language plpgsql volatile security definer set search_path=pg_catalog as $$
declare session_context jsonb; permissions jsonb; discount_amount numeric;
begin
  if not exists(select 1 from private.cashier_pin_branch_policy b where b.branch_id=p_branch and b.pin_required) then
    return false;
  end if;
  session_context:=private.require_cashier_pin_session(p_branch);
  permissions:=session_context->'permissions';
  if coalesce((permissions->>'invoice_discount')::boolean,false) is not true
     or coalesce((permissions->>'discount_order')::boolean,false) is not true then return false; end if;
  if p_mode not in('fixed','percentage') or p_value is null or p_value<0 or p_subtotal is null or p_subtotal<0 then return false; end if;
  discount_amount:=case when p_mode='percentage' then round(p_subtotal*p_value/100,2) else p_value end;
  if discount_amount>p_subtotal then return false; end if;
  if p_mode='percentage' and p_value>coalesce((permissions->>'max_discount_percent')::numeric,0) then return false; end if;
  if discount_amount>coalesce((permissions->>'max_discount_amount')::numeric,0) then return false; end if;
  return true;
end $$;
revoke all on function private.cashier_pin_discount_allowed(uuid,text,numeric,numeric) from public,anon,authenticated,service_role;

-- Keep the existing owner-MFA setup route while accepting explicit employee
-- permissions and bounded numeric discount caps. PIN material remains hashed.
do $$ declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb)'::regprocedure);
  old_fragment:=$old$or (key not in('cashier','invoice_discount','refunds','inventory','shift_close'))
            or (key<>'cashier' and value<>'false'::jsonb)$old$;
  new_fragment:=$new$or (key not in('cashier','invoice_discount','discount_order','discount_line','refunds','cancel','price_edit','inventory','shift_close','manager_discount_approval','max_discount_percent','max_discount_amount'))
            or (key in('cashier','invoice_discount','discount_order','discount_line','refunds','cancel','price_edit','inventory','shift_close','manager_discount_approval') and jsonb_typeof(value)<>'boolean')
            or (key='cashier' and value<>'true'::jsonb)
            or (key='max_discount_percent' and (jsonb_typeof(value)<>'number' or (value#>>'{}')::numeric<0 or (value#>>'{}')::numeric>100))
            or (key='max_discount_amount' and (jsonb_typeof(value)<>'number' or (value#>>'{}')::numeric<0 or (value#>>'{}')::numeric>1000000))$new$;
  if position(old_fragment in d)=0 then raise exception 'PIN permission validator changed; stop and review'; end if;
  d:=replace(d,old_fragment,new_fragment);
  execute d;
end $$;

-- In PIN-required branches, employee capabilities come from the signed PIN
-- session. Legacy shared-account authorization is retained only where PIN is
-- not required. Caps are checked after the server has priced the catalogue.
do $$ declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.quote_cashier_cart(uuid,jsonb,text,numeric)'::regprocedure);
  old_fragment:=$old$if p_discount_value>0 and (not private.cashier_pin_has_permission(p_branch,'invoice_discount') or (private.active_staff_role()not in('owner','manager')and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true')))then raise exception 'Discount authorization required'using errcode='42501';end if;$old$;
  new_fragment:=$new$if p_discount_value>0 and (case when exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required) then not private.cashier_pin_has_permission(p_branch,'invoice_discount') else private.active_staff_role()not in('owner','manager')and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true') end)then raise exception 'Discount authorization required'using errcode='42501';end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Cashier discount guard changed; stop and review'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$if discount>subtotal then raise exception 'Discount exceeds subtotal'using errcode='22023';end if;$old$;
  new_fragment:=$new$if discount>subtotal then raise exception 'Discount exceeds subtotal'using errcode='22023';end if;
 if exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required)
    and discount>0 and not private.cashier_pin_discount_allowed(p_branch,p_discount_mode,p_discount_value,subtotal) then
   raise exception 'Discount exceeds employee permission or configured limit'using errcode='42501';
 end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Cashier discount amount validation changed; stop and review'; end if;
  d:=replace(d,old_fragment,new_fragment);
  execute d;

  d:=pg_get_functiondef('private.get_cashier_cart_context(uuid,text,uuid)'::regprocedure);
  old_fragment:=$old$'can_discount',private.cashier_pin_has_permission(p_branch,'invoice_discount') and (private.active_staff_role()in('owner','manager')or exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true'))$old$;
  new_fragment:=$new$'can_discount',case when exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required) then private.cashier_pin_has_permission(p_branch,'invoice_discount') and private.cashier_pin_has_permission(p_branch,'discount_order') else private.active_staff_role()in('owner','manager')or exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true') end$new$;
  if position(old_fragment in d)=0 then raise exception 'Cashier discount UI capability changed; stop and review'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
