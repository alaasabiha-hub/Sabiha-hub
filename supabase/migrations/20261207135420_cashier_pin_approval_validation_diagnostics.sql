begin;

-- Keep PIN issuance fail-closed, but identify the specific reason an
-- approval-only PIN is rejected instead of returning one generic cashier
-- capability error. This replaces only the existing validation exception in
-- the QA function; it does not grant new profile permissions or branch access.
do $migration$
declare
  definition text;
  old_fragment text;
  new_fragment text;
begin
  definition := pg_get_functiondef(
    'private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb)'::regprocedure
  );
  old_fragment := $old$
      raise exception 'Unsupported PIN permission set; only the cashier action is currently enabled' using errcode='22023';
    $old$;
  new_fragment := $new$
      if allowed->>'manager_discount_approval'='true' and not exists(
        select 1
        from private.operational_workers ow
        join public.staff_profiles sp on sp.user_id=ow.linked_auth_user_id
        where ow.worker_id=w.worker_id and ow.branch_id=w.branch_id
          and ow.is_active and sp.is_active
          and sp.role in ('employee','manager')
          and sp.permissions->>'manager_discount_approval'='true'
          and exists(select 1 from public.staff_branch_access a
            where a.user_id=sp.user_id and a.branch_id=w.branch_id)
      ) then
        raise exception 'Manager discount approval requires active linked staff permission and branch access' using errcode='22023';
      elsif allowed->>'loyalty_redemption_approval'='true' and not exists(
        select 1
        from private.operational_workers ow
        join public.staff_profiles sp on sp.user_id=ow.linked_auth_user_id
        where ow.worker_id=w.worker_id and ow.branch_id=w.branch_id
          and ow.is_active and sp.is_active and sp.role='manager'
          and sp.permissions->>'loyalty_redemption_approval'='true'
          and exists(select 1 from public.staff_branch_access a
            where a.user_id=sp.user_id and a.branch_id=w.branch_id)
      ) then
        raise exception 'Loyalty approval requires an active linked manager permission and branch access' using errcode='22023';
      elsif not (
        coalesce((allowed->>'cashier')::boolean,false)
        or coalesce((allowed->>'manager_discount_approval')::boolean,false)
        or coalesce((allowed->>'loyalty_redemption_approval')::boolean,false)
      ) then
        raise exception 'No PIN capability selected' using errcode='22023';
      else
        raise exception 'Unsupported PIN permission fields or discount limits' using errcode='22023';
      end if;
    $new$;
  if position(old_fragment in definition)=0 then
    raise exception 'PIN validation body changed; review this diagnostic migration before applying';
  end if;
  execute replace(definition,old_fragment,new_fragment);
end
$migration$;

commit;
