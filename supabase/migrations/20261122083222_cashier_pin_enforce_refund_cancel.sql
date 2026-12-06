begin;

create or replace function private.cashier_require_pin_action(p_branch uuid,p_permission text)
returns void language plpgsql volatile security definer set search_path=pg_catalog as $$
begin
  if exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required)
     and not private.cashier_pin_has_permission(p_branch,p_permission) then
    raise exception 'Cashier PIN action permission required' using errcode='42501';
  end if;
end $$;
revoke all on function private.cashier_require_pin_action(uuid,text) from public,anon,authenticated,service_role;

do $$ declare d text; old_fragment text; new_fragment text; signature text;
begin
  foreach signature in array array[
    'private.refund_cashier_invoice(uuid,uuid,text,boolean,text)',
    'private.preview_cashier_refund_lines(text,jsonb)',
    'private.refund_cashier_invoice_lines(uuid,uuid,text,jsonb,text)'
  ] loop
    d:=pg_get_functiondef(signature::regprocedure);
    old_fragment:=$old$if private.active_staff_role()not in('owner','manager')and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true')then raise exception 'Refund permission required'using errcode='42501';end if;$old$;
    if position(old_fragment in d)>0 then
      new_fragment:=$new$if exists(select 1 from private.cashier_pin_branch_policy where branch_id=p.branch_id and pin_required) then perform private.cashier_require_pin_action(p.branch_id,'refunds'); else $new$||old_fragment||$new$ end if;$new$;
    else
      old_fragment:=$old$if private.active_staff_role()not in('owner','manager')and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true')then raise exception 'Explicit refund permission required'using errcode='42501';end if;$old$;
      if position(old_fragment in d)=0 then raise exception 'Refund permission guard changed: %',signature; end if;
      new_fragment:=$new$if exists(select 1 from private.cashier_pin_branch_policy where branch_id=p.branch_id and pin_required) then perform private.cashier_require_pin_action(p.branch_id,'refunds'); else $new$||old_fragment||$new$ end if;$new$;
    end if;
    execute replace(d,old_fragment,new_fragment);
  end loop;

  d:=pg_get_functiondef('private.cancel_cashier_service(uuid,uuid,text,text,boolean)'::regprocedure);
  old_fragment:=$old$if private.active_staff_role()not in('owner','manager')then raise exception 'Scoped management approval required'using errcode='42501';end if;$old$;
  if position(old_fragment in d)=0 then raise exception 'Service cancellation guard changed'; end if;
  new_fragment:=$new$if exists(select 1 from private.cashier_pin_branch_policy where branch_id=w.branch_id and pin_required) then perform private.cashier_require_pin_action(w.branch_id,'cancel'); else $new$||old_fragment||$new$ end if;$new$;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.cancel_cashier_draft(uuid,uuid,uuid,integer,text)'::regprocedure);
  old_fragment:=$old$actor:=private.cashier_cart_actor(p_branch);$old$;
  if position(old_fragment in d)=0 then raise exception 'Draft cancellation actor guard changed'; end if;
  new_fragment:=$new$actor:=private.cashier_cart_actor(p_branch);
 if exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required) then perform private.cashier_require_pin_action(p_branch,'cancel');end if;$new$;
  execute replace(d,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
