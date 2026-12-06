begin;

-- Booking management is a separate capability from cashier access. In PIN
-- branches it comes from the signed worker session, never from the shared
-- Auth account's owner/manager role.
create or replace function private.cashier_pin_has_permission(p_branch uuid,p_permission text)
returns boolean language plpgsql volatile security definer set search_path=pg_catalog as $$
declare session_context jsonb;
begin
  if p_permission not in('cashier','booking_management','invoice_discount','refunds','inventory','shift_close',
      'cancel','price_edit','manager_discount_approval','discount_order','discount_line') then
    raise exception 'Unsupported cashier permission' using errcode='22023';
  end if;
  if not exists(select 1 from private.cashier_pin_branch_policy b
      where b.branch_id=p_branch and b.pin_required) then return true; end if;
  session_context:=private.require_cashier_pin_session(p_branch);
  return coalesce((session_context->'permissions'->>p_permission)::boolean,false);
end $$;
revoke all on function private.cashier_pin_has_permission(uuid,text) from public,anon,authenticated,service_role;

create or replace function private.cashier_has_booking_management(p_branch uuid)
returns boolean language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); role_name text:=private.active_staff_role();
  pin_context jsonb; pin_worker uuid;
begin
  if actor is null or p_branch is null
     or not coalesce(private.can_access_branch(p_branch),false)
     or not coalesce(private.can_cashier_branch(p_branch),false) then return false; end if;
  if exists(select 1 from private.cashier_pin_branch_policy p
      where p.branch_id=p_branch and p.pin_required) then
    pin_context:=private.require_cashier_pin_session(p_branch);
    if not coalesce((pin_context->'permissions'->>'booking_management')::boolean,false) then return false; end if;
    pin_worker:=nullif(pin_context->>'worker_id','')::uuid;
    -- Keep a PIN claim from outliving an owner revocation on the linked staff
    -- profile or branch membership. The worker session and current grant must
    -- agree at the moment the command is authorized.
    return exists(select 1 from private.operational_workers worker
      join public.staff_profiles linked on linked.user_id=worker.linked_auth_user_id
      join public.staff_branch_access access on access.user_id=linked.user_id and access.branch_id=p_branch
      where worker.worker_id=pin_worker and worker.branch_id=p_branch and worker.is_active
        and linked.is_active and linked.role in('employee','manager')
        and linked.permissions->>'cashier'='true'
        and linked.permissions->>'booking_management'='true');
  end if;
  if role_name='owner' then return true; end if;
  return exists(select 1 from public.staff_profiles s
    join public.staff_branch_access a on a.user_id=s.user_id and a.branch_id=p_branch
    where s.user_id=actor and s.is_active and s.role in('employee','manager')
      and coalesce((s.permissions->>'booking_management')::boolean,false)
      and coalesce((s.permissions->>'cashier')::boolean,false));
end $$;
revoke all on function private.cashier_has_booking_management(uuid) from public,anon,authenticated,service_role;

do $$
declare d text; old_fragment text; new_fragment text;
begin
  -- The dedicated PIN administration endpoint remains owner/MFA controlled.
  -- Booking management can only be assigned to a PIN whose linked staff
  -- account already has both owner-granted cashier and booking permissions.
  d:=pg_get_functiondef('private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb)'::regprocedure);
  old_fragment:=$old$key not in('cashier','invoice_discount','discount_order','discount_line','refunds','cancel','price_edit','inventory','shift_close','manager_discount_approval','loyalty_redemption_approval','max_discount_percent','max_discount_amount')$old$;
  new_fragment:=$new$key not in('cashier','booking_management','invoice_discount','discount_order','discount_line','refunds','cancel','price_edit','inventory','shift_close','manager_discount_approval','loyalty_redemption_approval','max_discount_percent','max_discount_amount')$new$;
  if position(old_fragment in d)=0 then raise exception 'Cashier PIN permission allowlist changed; review required'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$key in('cashier','invoice_discount','discount_order','discount_line','refunds','cancel','price_edit','inventory','shift_close','manager_discount_approval','loyalty_redemption_approval')$old$;
  new_fragment:=$new$key in('cashier','booking_management','invoice_discount','discount_order','discount_line','refunds','cancel','price_edit','inventory','shift_close','manager_discount_approval','loyalty_redemption_approval')$new$;
  if position(old_fragment in d)=0 then raise exception 'Cashier PIN boolean permission validation changed; review required'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$if exists(
      select 1 from private.cashier_worker_pins x$old$;
  new_fragment:=$new$if coalesce((allowed->>'booking_management')::boolean,false)
       and not exists(select 1 from public.staff_profiles linked
         where linked.user_id=w.linked_auth_user_id and linked.is_active
           and linked.role in('employee','manager')
           and linked.permissions->>'cashier'='true'
           and linked.permissions->>'booking_management'='true'
           and exists(select 1 from public.staff_branch_access branch_access
             where branch_access.user_id=linked.user_id and branch_access.branch_id=w.branch_id)) then
      raise exception 'Linked employee booking-management and cashier permissions required' using errcode='42501';
    end if;
    if exists(
      select 1 from private.cashier_worker_pins x$new$;
  if position(old_fragment in d)=0 then
    -- Hosted QA has an older compact formatting of the same locked duplicate-
    -- PIN check. Preserve its exact guard and insert the linked-profile
    -- validation immediately before it; do not bypass the check on drift.
    old_fragment:=$old$if exists(select 1 from private.cashier_worker_pins x$old$;
    new_fragment:=$new$if coalesce((allowed->>'booking_management')::boolean,false)
       and not exists(select 1 from public.staff_profiles linked
         where linked.user_id=w.linked_auth_user_id and linked.is_active
           and linked.role in('employee','manager')
           and linked.permissions->>'cashier'='true'
           and linked.permissions->>'booking_management'='true'
           and exists(select 1 from public.staff_branch_access branch_access
             where branch_access.user_id=linked.user_id and branch_access.branch_id=w.branch_id)) then
      raise exception 'Linked employee booking-management and cashier permissions required' using errcode='42501';
    end if;
    if exists(select 1 from private.cashier_worker_pins x$new$;
  end if;
  if position(old_fragment in d)=0 then raise exception 'Cashier PIN linked-profile check insertion point changed'; end if;
  d:=replace(d,old_fragment,new_fragment);
  execute d;

  -- Queue access and the direct one-shot settlement RPC share the same
  -- booking capability. The direct RPC used to trust cashier access alone.
  d:=pg_get_functiondef('private.list_cashier_existing_bookings(uuid)'::regprocedure);
  old_fragment:=$old$select role_name='owner' or (coalesce((s.permissions->>'booking_management')::boolean,false)
    and (role_name='manager' or (role_name='employee' and coalesce((s.permissions->>'cashier')::boolean,false)))),
    private.cashier_has_action_permission(p_branch,'refunds')
    into can_manage,can_return
    from public.staff_profiles s where s.user_id=actor and s.is_active;$old$;
  new_fragment:=$new$select private.cashier_has_booking_management(p_branch),
    private.cashier_has_action_permission(p_branch,'refunds') into can_manage,can_return;$new$;
  if position(old_fragment in d)=0 then raise exception 'Cashier booking queue capability changed; review required'; end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.confirm_cashier_existing_booking_cash(uuid,uuid,uuid,uuid,numeric,numeric)'::regprocedure);
  old_fragment:=$old$actor:=private.cashier_cart_actor(p_branch);$old$;
  new_fragment:=$new$actor:=private.cashier_cart_actor(p_branch);
  if not coalesce(private.cashier_has_booking_management(p_branch),false) then
    raise exception 'Cashier booking-management permission required' using errcode='42501';
  end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Original booking cash actor guard changed; review required'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$and status='open' and (cashier_id=actor or private.active_staff_role() in ('owner','manager')) for update;$old$;
  new_fragment:=$new$and status='open' and (cashier_id=actor or private.cashier_has_action_permission(p_branch,'shift_close')) for update;$new$;
  if position(old_fragment in d)=0 then raise exception 'Original booking cash shift guard changed; review required'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
