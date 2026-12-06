create or replace function private.cashier_pin_owner_apply(
  p_actor uuid,p_action text,p_worker uuid,p_pin text,p_permissions jsonb
) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare w private.operational_workers; allowed jsonb;
begin
  if not exists(
    select 1 from public.staff_profiles s
    where s.user_id=p_actor and s.is_active and s.role='owner'
  ) then
    raise exception 'Active owner authorization required' using errcode='42501';
  end if;
  if p_action not in('set','disable','list') then
    raise exception 'Unsupported PIN action' using errcode='22023';
  end if;
  if p_action='list' then
    return jsonb_build_object('pins',(
      select coalesce(jsonb_agg(jsonb_build_object(
        'worker_id',p.worker_id,'branch_id',p.branch_id,'is_active',p.is_active,
        'permissions',p.permissions,'last_login_at',p.last_login_at,'locked_until',p.locked_until,
        'worker_name',opw.full_name) order by opw.full_name),'[]'::jsonb)
      from private.cashier_worker_pins p
      join private.operational_workers opw using(worker_id)
    ));
  end if;
  select * into w from private.operational_workers where worker_id=p_worker for update;
  if not found or not w.is_active then
    raise exception 'Active operational worker required' using errcode='22023';
  end if;
  if p_action='set' then
    if p_pin is null or p_pin !~ '^[0-9]{4,6}$' then
      raise exception 'PIN must contain 4 to 6 digits' using errcode='22023';
    end if;
    allowed:=coalesce(p_permissions,'{"cashier":true}'::jsonb);
    if jsonb_typeof(allowed)<>'object'
       or allowed->>'cashier'<>'true'
       or exists(
         select 1 from jsonb_each(allowed) permission(key,value)
         where (key='cashier' and value<>'true'::jsonb)
            or (key not in('cashier','invoice_discount','refunds','inventory','shift_close'))
            or (key<>'cashier' and value<>'false'::jsonb)
       ) then
      raise exception 'Unsupported PIN permission set; only the cashier action is currently enabled' using errcode='22023';
    end if;
    if exists(
      select 1 from private.cashier_worker_pins x
      where x.branch_id=w.branch_id and x.is_active and x.worker_id<>w.worker_id
        and x.pin_hash=extensions.crypt(p_pin,x.pin_hash)
    ) then
      raise exception 'PIN is already assigned to another active worker' using errcode='23505';
    end if;
    insert into private.cashier_worker_pins(
      worker_id,branch_id,pin_hash,permissions,is_active,failed_attempts,locked_until,created_by,updated_by
    ) values(
      w.worker_id,w.branch_id,extensions.crypt(p_pin,extensions.gen_salt('bf',12)),allowed,true,0,null,p_actor,p_actor
    ) on conflict(worker_id) do update set
      branch_id=excluded.branch_id,pin_hash=excluded.pin_hash,permissions=excluded.permissions,
      is_active=true,failed_attempts=0,locked_until=null,updated_by=p_actor,updated_at=clock_timestamp();
    insert into private.cashier_pin_branch_policy(branch_id,pin_required,updated_by)
      values(w.branch_id,true,p_actor)
      on conflict(branch_id) do update set pin_required=true,updated_by=p_actor,updated_at=clock_timestamp();
    update private.cashier_pin_sessions set revoked_at=clock_timestamp()
      where worker_id=w.worker_id and revoked_at is null;
    insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
      values(p_actor,w.worker_id,w.branch_id,'pin_set',jsonb_build_object('permissions',allowed));
    return jsonb_build_object('ok',true,'worker_id',w.worker_id,'branch_id',w.branch_id,'permissions',allowed);
  end if;
  update private.cashier_worker_pins set is_active=false,updated_by=p_actor,updated_at=clock_timestamp()
    where worker_id=w.worker_id;
  update private.cashier_pin_sessions set revoked_at=clock_timestamp()
    where worker_id=w.worker_id and revoked_at is null;
  insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action)
    values(p_actor,w.worker_id,w.branch_id,'pin_disabled');
  return jsonb_build_object('ok',true,'worker_id',w.worker_id,'disabled',true);
end $$;

revoke all on function private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb) to service_role;

create or replace function public.cashier_pin_issue(
  p_actor uuid,
  p_worker uuid,
  p_branch uuid,
  p_pin text,
  p_token_hash text
) returns jsonb
language sql
volatile
security invoker
set search_path = pg_catalog, public
as $$
  select private.cashier_pin_issue(p_actor, p_worker, p_branch, p_pin, p_token_hash)
$$;

revoke all on function public.cashier_pin_issue(uuid,uuid,uuid,text,text) from public, anon, authenticated, service_role;
grant execute on function public.cashier_pin_issue(uuid,uuid,uuid,text,text) to service_role;
notify pgrst, 'reload schema';
