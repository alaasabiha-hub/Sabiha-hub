begin;

create function private.revoke_cashier_pin_on_worker_change()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if not new.is_active or new.branch_id<>old.branch_id then
    update private.cashier_worker_pins set is_active=false,updated_at=clock_timestamp()
      where worker_id=new.worker_id and is_active;
    update private.cashier_pin_sessions set revoked_at=clock_timestamp()
      where worker_id=new.worker_id and revoked_at is null;
  end if;
  return new;
end $$;
revoke all on function private.revoke_cashier_pin_on_worker_change() from public,anon,authenticated,service_role;
create trigger operational_worker_revoke_pin
  after update of is_active,branch_id on private.operational_workers
  for each row execute function private.revoke_cashier_pin_on_worker_change();

create or replace function public.cashier_pin_roster(p_branch uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
begin
  if not private.can_cashier_branch(p_branch) then raise exception 'Cashier branch access required' using errcode='42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name)
    order by w.full_name),'[]'::jsonb) from private.cashier_worker_pins p
    join private.operational_workers w using(worker_id)
    where p.branch_id=p_branch and p.is_active and w.is_active and w.branch_id=p_branch
      and coalesce(p.locked_until,'-infinity')<clock_timestamp());
end $$;

create or replace function public.cashier_pin_context(p_branch uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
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
revoke all on function public.cashier_pin_roster(uuid) from public,anon;
grant execute on function public.cashier_pin_roster(uuid) to authenticated;
revoke all on function public.cashier_pin_context(uuid) from public,anon;
grant execute on function public.cashier_pin_context(uuid) to authenticated;

create or replace function private.require_cashier_pin_session(p_branch uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare headers jsonb; token text; found_session private.cashier_pin_sessions;
begin
  if not exists(select 1 from private.cashier_pin_branch_policy b where b.branch_id=p_branch and b.pin_required) then return null; end if;
  begin headers:=nullif(current_setting('request.headers',true),'')::jsonb; exception when others then headers:='{}'::jsonb; end;
  token:=headers->>'x-cashier-pin-session';
  if token is null or length(token)<40 or length(token)>200 then raise exception 'Cashier PIN required' using errcode='42501'; end if;
  select * into found_session from private.cashier_pin_sessions s
    where s.token_hash=encode(extensions.digest(token,'sha256'),'hex') and s.auth_user_id=auth.uid()
      and s.branch_id=p_branch and s.revoked_at is null and s.expires_at>clock_timestamp()
      and exists(select 1 from private.cashier_worker_pins p join private.operational_workers w using(worker_id)
        where p.worker_id=s.worker_id and p.branch_id=s.branch_id and p.is_active and w.is_active and w.branch_id=s.branch_id);
  if not found then raise exception 'Cashier PIN session expired or invalid' using errcode='42501'; end if;
  if not coalesce((found_session.permissions->>'cashier')::boolean,false) then raise exception 'Cashier permission required' using errcode='42501'; end if;
  return jsonb_build_object('worker_id',found_session.worker_id,'permissions',found_session.permissions,'expires_at',found_session.expires_at);
end $$;
revoke all on function private.require_cashier_pin_session(uuid) from public,anon,authenticated,service_role;

commit;
