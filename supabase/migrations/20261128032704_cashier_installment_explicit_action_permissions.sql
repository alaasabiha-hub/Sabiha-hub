begin;

-- Manager rank alone must never grant financial actions or access to another
-- cashier's shift. In PIN branches the signed, short-lived PIN session is the
-- capability source; otherwise the active profile's explicit branch-scoped
-- permission is required.
create or replace function private.cashier_has_action_permission(
  p_branch uuid,p_permission text
) returns boolean language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); role_name text:=private.active_staff_role();
begin
  if p_permission not in('refunds','shift_close','cancel') then
    raise exception 'Unsupported cashier action permission' using errcode='22023';
  end if;
  if actor is null or p_branch is null
     or not coalesce(private.can_access_branch(p_branch),false)
     or not coalesce(private.can_cashier_branch(p_branch),false) then
    return false;
  end if;
  if exists(select 1 from private.cashier_pin_branch_policy p
      where p.branch_id=p_branch and p.pin_required) then
    return private.cashier_pin_has_permission(p_branch,p_permission);
  end if;
  if role_name='owner' then return true; end if;
  return exists(select 1 from public.staff_profiles s
    join public.staff_branch_access a on a.user_id=s.user_id and a.branch_id=p_branch
    where s.user_id=actor and s.is_active and s.role in('employee','manager')
      and coalesce((s.permissions->>p_permission)::boolean,false));
end $$;
revoke all on function private.cashier_has_action_permission(uuid,text)
  from public,anon,authenticated,service_role;

do $$
declare d text; old_fragment text; new_fragment text; signature text;
begin
  -- Require an explicit refunds capability (or an authorized PIN session)
  -- during preview, confirmation, and even an idempotent confirmation retry.
  d:=pg_get_functiondef('private.preview_cashier_installment_refund(text,text,numeric)'::regprocedure);
  old_fragment:=$old$if private.active_staff_role() not in ('owner','manager') and not exists(
    select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true') then
    raise exception 'Explicit refund permission required' using errcode='42501';
  end if;$old$;
  new_fragment:=$new$if not coalesce(private.cashier_has_action_permission(branch,'refunds'),false) then
    raise exception 'Explicit refund permission required' using errcode='42501';
  end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Installment refund preview guard changed'; end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.confirm_cashier_installment_refund(uuid,uuid,text,text,numeric,text,text,boolean)'::regprocedure);
  old_fragment:=$old$actor:=private.cashier_cart_actor(branch);$old$;
  new_fragment:=$new$actor:=private.cashier_cart_actor(branch);
  if not coalesce(private.cashier_has_action_permission(branch,'refunds'),false) then
    raise exception 'Explicit refund permission required' using errcode='42501';
  end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Installment refund actor guard changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$if exists(select 1 from private.cashier_pin_branch_policy where branch_id=branch and pin_required) then
    perform private.cashier_require_pin_action(branch,'refunds');
  elsif private.active_staff_role() not in ('owner','manager') and not exists(
    select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true') then
    raise exception 'Explicit refund permission required' using errcode='42501'; end if;$old$;
  new_fragment:=$new$if not coalesce(private.cashier_has_action_permission(branch,'refunds'),false) then
    raise exception 'Explicit refund permission required' using errcode='42501'; end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Installment refund confirmation guard changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$if s.branch_id<>branch or (s.cashier_id<>actor and private.active_staff_role() not in ('owner','manager')) or s.status<>'open' then
    raise exception 'Authorized open branch shift required' using errcode='42501'; end if;$old$;
  new_fragment:=$new$if s.branch_id<>branch or s.status<>'open'
     or (s.cashier_id<>actor and not coalesce(private.cashier_has_action_permission(branch,'shift_close'),false)) then
    raise exception 'Authorized open branch shift required' using errcode='42501'; end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Installment refund shift guard changed'; end if;
  execute replace(d,old_fragment,new_fragment);

  -- Check the referenced shift before looking up an idempotent payment result,
  -- then retain the locked check before writing. This prevents a revoked
  -- shift_close capability from reading or using another cashier's shift.
  d:=pg_get_functiondef('private.record_cashier_installment(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text)'::regprocedure);
  old_fragment:=$old$actor:=private.cashier_cart_actor(branch);$old$;
  new_fragment:=$new$actor:=private.cashier_cart_actor(branch);
  if not exists(select 1 from public.business_cashier_shifts shift_row
      where shift_row.shift_id=p_shift and shift_row.branch_id=branch and shift_row.status='open'
        and (shift_row.cashier_id=actor or coalesce(private.cashier_has_action_permission(branch,'shift_close'),false))) then
    raise exception 'Authorized open branch shift required' using errcode='42501';
  end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Installment collection actor guard changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$if s.branch_id<>branch or (s.cashier_id<>actor and private.active_staff_role() not in ('owner','manager'))
    or s.status<>'open' then raise exception 'Authorized open branch shift required' using errcode='42501'; end if;$old$;
  new_fragment:=$new$if s.branch_id<>branch or s.status<>'open'
    or (s.cashier_id<>actor and not coalesce(private.cashier_has_action_permission(branch,'shift_close'),false)) then
    raise exception 'Authorized open branch shift required' using errcode='42501'; end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Installment collection locked shift guard changed'; end if;
  execute replace(d,old_fragment,new_fragment);

  -- The booking queue exposes only actions the current session can perform.
  d:=pg_get_functiondef('private.list_cashier_existing_bookings(uuid)'::regprocedure);
  old_fragment:=$old$role_name in('owner','manager') or coalesce((s.permissions->>'refunds')::boolean,false)$old$;
  new_fragment:=$new$private.cashier_has_action_permission(p_branch,'refunds')$new$;
  if position(old_fragment in d)=0 then raise exception 'Booking queue refund capability changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$(s.cashier_id=actor or role_name in('owner','manager'))$old$;
  new_fragment:=$new$(s.cashier_id=actor or private.cashier_has_action_permission(p_branch,'shift_close'))$new$;
  if position(old_fragment in d)=0 then raise exception 'Booking queue shift visibility changed'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

do $$
declare d text; old_fragment text; new_fragment text;
begin
  -- Product fulfillment refunds had a second manager-role bypass. Authenticate
  -- the refund capability and referenced shift before returning even an
  -- idempotent result, then require shift_close for another cashier's shift.
  d:=pg_get_functiondef('private.refund_product_fulfillment(uuid,uuid,uuid,boolean,text)'::regprocedure);
  old_fragment:=$old$if not coalesce(private.can_cashier_branch(f.branch_id),false) then raise exception 'Cashier permission for this branch required' using errcode='42501'; end if;
 if role_name not in ('owner','manager') and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true') then raise exception 'Explicit refund permission required' using errcode='42501'; end if;
 if role_name in ('owner','manager') and not coalesce(private.can_access_branch(f.branch_id),false) then raise exception 'Branch access denied' using errcode='42501'; end if;$old$;
  new_fragment:=$new$if not coalesce(private.cashier_has_action_permission(f.branch_id,'refunds'),false) then
   raise exception 'Explicit refund permission required' using errcode='42501';
 end if;
 select * into strict s from public.business_cashier_shifts where shift_id=p_shift for update;
 if s.status<>'open' or s.branch_id<>f.branch_id
    or (s.cashier_id<>actor and not coalesce(private.cashier_has_action_permission(f.branch_id,'shift_close'),false)) then
   raise exception 'Authorized open cashier shift required' using errcode='42501';
 end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Product refund authorization guard changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$if s.status<>'open' or s.branch_id<>f.branch_id or (s.cashier_id<>actor and role_name not in ('owner','manager')) then raise exception 'Open branch cashier shift required'; end if;$old$;
  new_fragment:=$new$if s.status<>'open' or s.branch_id<>f.branch_id
    or (s.cashier_id<>actor and not coalesce(private.cashier_has_action_permission(f.branch_id,'shift_close'),false)) then
    raise exception 'Authorized open cashier shift required' using errcode='42501'; end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Product refund locked shift guard changed'; end if;
  execute replace(d,old_fragment,new_fragment);

  -- The low-level payment RPC is also callable directly. A caller must hold
  -- refunds to create a refund event; manager rank and cashier access alone
  -- are not sufficient. Cross-cashier access uses the dedicated capability.
  d:=pg_get_functiondef('private.record_shift_payment(uuid,uuid,text,text,text)'::regprocedure);
  old_fragment:=$old$private.active_staff_role()<>'owner'
      and not coalesce(private.can_manage_finance_branch(s.branch_id,false),false)$old$;
  new_fragment:=$new$not coalesce(private.cashier_has_action_permission(s.branch_id,'shift_close'),false)$new$;
  if position(old_fragment in d)=0 then raise exception 'Shift payment access guard changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$select * into e from public.business_payment_events$old$;
  new_fragment:=$new$if p_event='refund' and not coalesce(private.cashier_has_action_permission(s.branch_id,'refunds'),false) then
  raise exception 'Explicit refund permission required' using errcode='42501'; end if;
 select * into e from public.business_payment_events$new$;
  if position(old_fragment in d)=0 then raise exception 'Direct refund authorization insertion point changed'; end if;
  execute replace(d,old_fragment,new_fragment);

  -- Financial reporting may read a shift, but cannot mutate or close a
  -- different cashier's shift. Those writes require the distinct shift_close
  -- capability, checked before idempotent movement lookup and before totals.
  d:=pg_get_functiondef('private.record_shift_movement(uuid,uuid,text,numeric,text)'::regprocedure);
  old_fragment:=$old$private.active_staff_role()<>'owner'
      and not coalesce(private.can_manage_finance_branch(s.branch_id,false),false)$old$;
  new_fragment:=$new$not coalesce(private.cashier_has_action_permission(s.branch_id,'shift_close'),false)$new$;
  if position(old_fragment in d)=0 then raise exception 'Cash movement access guard changed'; end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.cashier_shift_totals(uuid)'::regprocedure);
  old_fragment:=$old$private.active_staff_role()<>'owner'
      and not coalesce(private.can_manage_finance_branch(s.branch_id,false),false)$old$;
  new_fragment:=$new$private.active_staff_role()<>'owner'
      and not coalesce(private.can_manage_finance_branch(s.branch_id,false),false)
      and not coalesce(private.cashier_has_action_permission(s.branch_id,'shift_close'),false)$new$;
  if position(old_fragment in d)=0 then raise exception 'Shift totals read scope changed'; end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.close_cashier_shift(uuid,numeric,text)'::regprocedure);
  old_fragment:=$old$select * into strict s from public.business_cashier_shifts where shift_id=p_shift for update;$old$;
  new_fragment:=$new$select * into strict s from public.business_cashier_shifts where shift_id=p_shift for update;
 if auth.uid() is null or not coalesce(private.can_cashier_branch(s.branch_id),false)
    or (s.cashier_id<>auth.uid() and not coalesce(private.cashier_has_action_permission(s.branch_id,'shift_close'),false)) then
   raise exception 'Shift close permission required' using errcode='42501'; end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Shift close action guard insertion point changed'; end if;
  execute replace(d,old_fragment,new_fragment);

  -- Keep cashier state metadata and visible controls aligned with the same
  -- independent server capabilities. Role-only refund/cancel flags were
  -- otherwise shown even though their mutation RPCs rejected the manager.
  d:=pg_get_functiondef('private.get_cashier_checkout_state_before_installments(uuid,uuid)'::regprocedure);
  old_fragment:=$old$(x.cashier_id=actor or private.active_staff_role()in('owner','manager'))$old$;
  new_fragment:=$new$(x.cashier_id=actor or private.cashier_has_action_permission(p_branch,'shift_close'))$new$;
  if position(old_fragment in d)=0 then raise exception 'Checkout open-shift visibility guard changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$can_refund:=private.active_staff_role()in('owner','manager')or exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true');$old$;
  new_fragment:=$new$can_refund:=coalesce(private.cashier_has_action_permission(p_branch,'refunds'),false);$new$;
  if position(old_fragment in d)=0 then raise exception 'Checkout refund capability guard changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$'can_cancel',private.active_staff_role()in('owner','manager')and$old$;
  new_fragment:=$new$'can_cancel',private.cashier_has_action_permission(p_branch,'cancel')and$new$;
  if position(old_fragment in d)=0 then raise exception 'Checkout cancellation capability guard changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$'can_cancel_unpaid',private.active_staff_role()in('owner','manager')and$old$;
  new_fragment:=$new$'can_cancel_unpaid',private.cashier_has_action_permission(p_branch,'cancel')and$new$;
  if position(old_fragment in d)=0 then raise exception 'Checkout unpaid cancellation capability guard changed'; end if;
  execute d;
end $$;

notify pgrst,'reload schema';
commit;
