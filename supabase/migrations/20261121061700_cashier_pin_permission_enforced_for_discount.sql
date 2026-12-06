create or replace function private.cashier_pin_has_permission(p_branch uuid,p_permission text)
returns boolean language plpgsql volatile security definer set search_path=pg_catalog as $$
declare session_context jsonb;
begin
  if p_permission not in('cashier','invoice_discount','refunds','inventory','shift_close') then
    raise exception 'Unsupported cashier permission' using errcode='22023';
  end if;
  if not exists(select 1 from private.cashier_pin_branch_policy b where b.branch_id=p_branch and b.pin_required) then
    return true;
  end if;
  session_context:=private.require_cashier_pin_session(p_branch);
  return coalesce((session_context->'permissions'->>p_permission)::boolean,false);
end $$;
revoke all on function private.cashier_pin_has_permission(uuid,text) from public,anon,authenticated,service_role;

do $$
declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.quote_cashier_cart(uuid,jsonb,text,numeric)'::regprocedure);
  old_fragment:=$old$if p_discount_value>0 and private.active_staff_role()not in('owner','manager')and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true')then raise exception 'Discount authorization required'using errcode='42501';end if;$old$;
  new_fragment:=$new$if p_discount_value>0 and (not private.cashier_pin_has_permission(p_branch,'invoice_discount') or (private.active_staff_role()not in('owner','manager')and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true')))then raise exception 'Discount authorization required'using errcode='42501';end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Discount authorization section changed; stop and review';end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.get_cashier_cart_context(uuid,text,uuid)'::regprocedure);
  old_fragment:=$old$'can_discount',private.active_staff_role()in('owner','manager')or exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true')$old$;
  new_fragment:=$new$'can_discount',private.cashier_pin_has_permission(p_branch,'invoice_discount') and (private.active_staff_role()in('owner','manager')or exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true'))$new$;
  if position(old_fragment in d)=0 then raise exception 'Discount UI capability section changed; stop and review';end if;
  execute replace(d,old_fragment,new_fragment);
end $$;
