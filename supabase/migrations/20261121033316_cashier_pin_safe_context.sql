begin;
create or replace function public.cashier_pin_roster(p_branch uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
begin
  if not private.can_cashier_branch(p_branch) then raise exception 'Cashier branch access required' using errcode='42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name)
    order by w.full_name),'[]'::jsonb) from private.cashier_worker_pins p
    join private.operational_workers w using(worker_id)
    where p.branch_id=p_branch and p.is_active and w.is_active and w.branch_id=p_branch
      and coalesce(p.locked_until,'-infinity')<clock_timestamp());
end $$;
create or replace function public.cashier_pin_context(p_branch uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
begin
  if not private.can_cashier_branch(p_branch) then raise exception 'Cashier branch access required' using errcode='42501'; end if;
  return jsonb_build_object(
    'pin_required',exists(select 1 from private.cashier_pin_branch_policy p where p.branch_id=p_branch and p.pin_required),
    'workers',(select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name) order by w.full_name),'[]'::jsonb)
      from private.cashier_worker_pins p join private.operational_workers w using(worker_id)
      where p.branch_id=p_branch and p.is_active and w.is_active and w.branch_id=p_branch
        and coalesce(p.locked_until,'-infinity')<clock_timestamp())
  );
end $$;
commit;
