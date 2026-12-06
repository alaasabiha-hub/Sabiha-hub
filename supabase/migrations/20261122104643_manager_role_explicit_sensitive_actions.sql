begin;

-- Manager role does not bypass independently locked financial actions.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d := pg_get_functiondef('private.staff_admin_apply(uuid,text,jsonb)'::regprocedure);
  old_fragment := $old$x.key not in ('cashier','financial_reports','inventory','invoice_discount','manage_expenses','manager_discount_approval','refunds','vip_reception')$old$;
  new_fragment := $new$x.key not in ('cashier','cancel','financial_reports','inventory','invoice_discount','manage_expenses','manager_discount_approval','refunds','vip_reception')$new$;
  if position(old_fragment in d)=0 then raise exception 'Employee permission allowlist changed; stop and review'; end if;
  execute replace(d,old_fragment,new_fragment);

  d := pg_get_functiondef('private.quote_cashier_cart(uuid,jsonb,text,numeric)'::regprocedure);
  old_fragment := $old$else private.active_staff_role()not in('owner','manager')and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true') end)then raise exception 'Discount authorization required'using errcode='42501';end if;$old$;
  new_fragment := $new$else private.active_staff_role()<>'owner'and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true') end)then raise exception 'Discount authorization required'using errcode='42501';end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Cashier discount role bypass changed; stop and review'; end if;
  execute replace(d,old_fragment,new_fragment);

  d := pg_get_functiondef('private.get_cashier_cart_context(uuid,text,uuid)'::regprocedure);
  old_fragment := $old$else private.active_staff_role()in('owner','manager')or exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true') end$old$;
  new_fragment := $new$else private.active_staff_role()='owner'or exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'invoice_discount'='true') end$new$;
  if position(old_fragment in d)=0 then raise exception 'Discount UI permission role bypass changed; stop and review'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

-- A refund role can refund only with the explicit refunds permission. A
-- manager role alone is not a substitute, even on branches without PIN mode.
do $$
declare d text; old_fragment text; new_fragment text; signature text;
begin
  foreach signature in array array[
    'private.refund_cashier_invoice(uuid,uuid,text,boolean,text)',
    'private.preview_cashier_refund_lines(text,jsonb)',
    'private.refund_cashier_invoice_lines(uuid,uuid,text,jsonb,text)'
  ] loop
    d := pg_get_functiondef(signature::regprocedure);
    old_fragment := $old$private.active_staff_role()not in('owner','manager')and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true')$old$;
    new_fragment := $new$private.active_staff_role()<>'owner'and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true')$new$;
    if position(old_fragment in d)=0 then raise exception 'Refund role bypass changed: %',signature; end if;
    execute replace(d,old_fragment,new_fragment);
  end loop;

  d := pg_get_functiondef('private.cancel_cashier_service(uuid,uuid,text,text,boolean)'::regprocedure);
  old_fragment := $old$else if private.active_staff_role()not in('owner','manager')then raise exception 'Scoped management approval required'using errcode='42501';end if; end if;$old$;
  new_fragment := $new$else if private.active_staff_role()<>'owner' and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'cancel'='true')then raise exception 'Explicit cancellation permission required'using errcode='42501';end if; end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Service cancellation role bypass changed; stop and review'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
