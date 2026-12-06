begin;

-- This capability is independent from the Manager role and is stored on the
-- employee profile. Approval additionally requires a PIN capability below.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d := pg_get_functiondef('private.staff_admin_apply(uuid,text,jsonb)'::regprocedure);
  old_fragment := $old$x.key not in ('cashier','financial_reports','inventory','invoice_discount','manage_expenses','refunds','vip_reception') or jsonb_typeof(x.value)<>'boolean'$old$;
  new_fragment := $new$x.key not in ('cashier','financial_reports','inventory','invoice_discount','manage_expenses','manager_discount_approval','refunds','vip_reception') or jsonb_typeof(x.value)<>'boolean'$new$;
  if position(old_fragment in d)=0 then raise exception 'Employee permission allowlist changed; stop and review'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

create or replace function private.cashier_manager_discount_approval_enabled(
  p_worker uuid, p_branch uuid
) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
  select exists (
    select 1
    from private.operational_workers w
    join public.staff_profiles s on s.user_id=w.linked_auth_user_id
    join public.business_branches b on b.branch_id=p_branch and b.is_active
    where w.worker_id=p_worker and w.branch_id=p_branch and w.is_active
      and s.is_active and s.role in ('employee','manager')
      and s.permissions->>'manager_discount_approval'='true'
      and exists (select 1 from public.staff_branch_access a
                  where a.user_id=s.user_id and a.branch_id=p_branch)
  )
$$;
revoke all on function private.cashier_manager_discount_approval_enabled(uuid,uuid)
  from public,anon,authenticated,service_role;

-- PIN setup may be approval-only. It must be linked to the separately
-- authorized profile; it never infers capabilities from the Manager role.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d := pg_get_functiondef('private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb)'::regprocedure);
  old_fragment := $old$or allowed->>'cashier'<>'true'$old$;
  new_fragment := $new$or (allowed->>'cashier'<>'true' and allowed->>'manager_discount_approval'<>'true')
      or (allowed->>'manager_discount_approval'='true' and not exists(
      select 1 from private.operational_workers ow join public.staff_profiles sp on sp.user_id=ow.linked_auth_user_id
      where ow.worker_id=w.worker_id and ow.branch_id=w.branch_id and ow.is_active and sp.is_active
        and sp.role in ('employee','manager') and sp.permissions->>'manager_discount_approval'='true'
        and exists(select 1 from public.staff_branch_access a where a.user_id=sp.user_id and a.branch_id=w.branch_id)
    ))$new$;
  if position(old_fragment in d)=0 then raise exception 'PIN permission validator changed; stop and review'; end if;
  d := replace(d,old_fragment,new_fragment);
  old_fragment := $old$or (key='cashier' and value<>'true'::jsonb)$old$;
  new_fragment := $new$or (key='cashier' and jsonb_typeof(value)<>'boolean')$new$;
  if position(old_fragment in d)=0 then raise exception 'PIN cashier permission validation changed; stop and review'; end if;
  d := replace(d,old_fragment,new_fragment);
  execute d;
end $$;

-- The owner PIN endpoint accepts approval-only PINs, but all other PIN fields
-- retain their existing strict type and range validation.
notify pgrst,'reload schema';

-- Manager role does not implicitly grant cashier access.
create or replace function private.can_cashier_branch(p_branch uuid)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select (private.active_staff_role()='owner' or (
      private.can_access_branch(p_branch) and exists(
        select 1 from public.staff_profiles s
        where s.user_id=auth.uid() and s.is_active and s.role in ('employee','manager')
          and s.permissions->>'cashier'='true'
      )))
    and not exists(select 1 from private.cashier_terminals t where t.auth_user_id=auth.uid()
      and (not t.is_active or t.revoked_at is not null or t.branch_id<>p_branch));
$$;
revoke all on function private.can_cashier_branch(uuid) from public,anon,authenticated,service_role;
grant execute on function private.can_cashier_branch(uuid) to authenticated;

-- Financial reports, shift history and the staff directory require their own
-- explicit capabilities. Manager role alone reveals none of these.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d := pg_get_functiondef('private.admin_console_data(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)'::regprocedure);
  old_fragment := $old$financial:=r in ('owner','manager') or exists(select 1 from public.staff_profiles where user_id=uid and is_active and permissions->>'cashier'='true');$old$;
  new_fragment := $new$financial:=r='owner' or exists(select 1 from public.staff_profiles where user_id=uid and is_active and permissions->>'financial_reports'='true');$new$;
  if position(old_fragment in d)=0 then raise exception 'Financial report gate changed; stop and review'; end if;
  d := replace(d,old_fragment,new_fragment);
  old_fragment := $old$(r='owner' or s.user_id=uid or r='manager' and exists(select 1 from public.staff_branch_access a where a.user_id=s.user_id and a.branch_id=any(bs)))$old$;
  new_fragment := $new$(r='owner' or s.user_id=uid)$new$;
  if position(old_fragment in d)=0 then raise exception 'Report staff-directory filter changed; stop and review'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

drop policy if exists "Management reads staff directory" on public.staff_profiles;
create policy "Owner reads staff directory" on public.staff_profiles for select to authenticated
  using ((select private.active_staff_role())='owner');

drop policy if exists "Authorized cashier shifts read" on public.business_cashier_shifts;
create policy "Authorized cashier shifts read" on public.business_cashier_shifts for select to authenticated
  using ((select private.can_cashier_branch(branch_id)) and
    (cashier_id=(select auth.uid()) or (select private.active_staff_role())='owner'
      or coalesce(private.can_manage_finance_branch(branch_id,false),false)));

do $$
declare d text; old_fragment text; new_fragment text; signature text;
begin
  foreach signature in array array[
    'private.record_shift_payment(uuid,uuid,text,text,text)',
    'private.record_shift_movement(uuid,uuid,text,numeric,text)',
    'private.cashier_shift_totals(uuid)'
  ] loop
    d := pg_get_functiondef(signature::regprocedure);
    old_fragment := $old$(s.cashier_id<>auth.uid() and private.active_staff_role() not in ('owner','manager'))$old$;
    new_fragment := $new$(s.cashier_id<>auth.uid() and private.active_staff_role()<>'owner'
      and not coalesce(private.can_manage_finance_branch(s.branch_id,false),false))$new$;
    if position(old_fragment in d)=0 then raise exception 'Shift access gate changed: %',signature; end if;
    execute replace(d,old_fragment,new_fragment);
  end loop;
end $$;

notify pgrst,'reload schema';
commit;
