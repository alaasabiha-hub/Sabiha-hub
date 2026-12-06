begin;

create or replace function private.cashier_pin_context(p_branch uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
begin
  if not private.can_cashier_branch(p_branch) then
    raise exception 'Cashier branch access required' using errcode='42501';
  end if;
  return jsonb_build_object(
    'pin_required',exists(select 1 from private.cashier_pin_branch_policy p where p.branch_id=p_branch and p.pin_required),
    'workers',(select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name) order by w.full_name),'[]'::jsonb)
      from private.cashier_worker_pins p join private.operational_workers w using(worker_id)
      where p.branch_id=p_branch and p.is_active and w.is_active and w.branch_id=p_branch
        and coalesce(p.locked_until,'-infinity')<clock_timestamp())
  );
end $$;
revoke all on function private.cashier_pin_context(uuid) from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_context(uuid) to authenticated;

create or replace function private.cashier_pin_roster(p_branch uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
begin
  if not private.can_cashier_branch(p_branch) then
    raise exception 'Cashier branch access required' using errcode='42501';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name) order by w.full_name),'[]'::jsonb)
    from private.cashier_worker_pins p join private.operational_workers w using(worker_id)
    where p.branch_id=p_branch and p.is_active and w.is_active and w.branch_id=p_branch
      and coalesce(p.locked_until,'-infinity')<clock_timestamp());
end $$;
revoke all on function private.cashier_pin_roster(uuid) from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_roster(uuid) to authenticated;

create or replace function public.cashier_pin_context(p_branch uuid)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.cashier_pin_context(p_branch)
$$;
create or replace function public.cashier_pin_roster(p_branch uuid)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.cashier_pin_roster(p_branch)
$$;
revoke all on function public.cashier_pin_context(uuid),public.cashier_pin_roster(uuid) from public,anon;
grant execute on function public.cashier_pin_context(uuid),public.cashier_pin_roster(uuid) to authenticated;

commit;
