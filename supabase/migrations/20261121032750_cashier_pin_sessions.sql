begin;

-- A PIN is an operational worker credential, never an Auth identity. The
-- authenticated kiosk account remains subject to the existing branch grants.
create table private.cashier_pin_branch_policy (
  branch_id uuid primary key references public.business_branches(branch_id),
  pin_required boolean not null default false,
  updated_by uuid references public.staff_profiles(user_id),
  updated_at timestamptz not null default clock_timestamp()
);
create table private.cashier_worker_pins (
  worker_id uuid primary key references private.operational_workers(worker_id),
  branch_id uuid not null references public.business_branches(branch_id),
  pin_hash text not null,
  permissions jsonb not null default '{"cashier":true}'::jsonb
    check (jsonb_typeof(permissions)='object' and permissions->>'cashier'='true'),
  is_active boolean not null default true,
  failed_attempts integer not null default 0 check(failed_attempts between 0 and 5),
  locked_until timestamptz,
  last_login_at timestamptz,
  created_by uuid not null references public.staff_profiles(user_id),
  updated_by uuid not null references public.staff_profiles(user_id),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
  -- Branch consistency is validated against operational_workers by the RPC.
);
create table private.cashier_pin_sessions (
  token_hash text primary key check(token_hash ~ '^[0-9a-f]{64}$'),
  auth_user_id uuid not null references auth.users(id) on delete cascade,
  worker_id uuid not null references private.operational_workers(worker_id),
  branch_id uuid not null references public.business_branches(branch_id),
  permissions jsonb not null,
  expires_at timestamptz not null,
  revoked_at timestamptz,
  created_at timestamptz not null default clock_timestamp()
);
create index cashier_pin_sessions_active on private.cashier_pin_sessions(branch_id,auth_user_id,expires_at)
  where revoked_at is null;
create table private.cashier_pin_audit (
  audit_id uuid primary key default gen_random_uuid(),
  actor_id uuid not null references public.staff_profiles(user_id),
  worker_id uuid references private.operational_workers(worker_id),
  branch_id uuid references public.business_branches(branch_id),
  action text not null check(action in('pin_set','pin_disabled','pin_login','pin_failed','pin_locked','pin_session_revoked')),
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default clock_timestamp()
);

do $$ declare t text; begin
  foreach t in array array['cashier_pin_branch_policy','cashier_worker_pins','cashier_pin_sessions','cashier_pin_audit'] loop
    execute format('alter table private.%I enable row level security',t);
    execute format('revoke all on private.%I from public,anon,authenticated,service_role',t);
  end loop;
end $$;

create or replace function private.cashier_pin_owner_apply(p_actor uuid,p_action text,p_worker uuid,p_pin text,p_permissions jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare w private.operational_workers; allowed jsonb;
begin
  if not exists(select 1 from public.staff_profiles s where s.user_id=p_actor and s.is_active and s.role='owner') then
    raise exception 'Active owner authorization required' using errcode='42501';
  end if;
  if p_action not in('set','disable','list') then raise exception 'Unsupported PIN action' using errcode='22023'; end if;
  if p_action='list' then
    return jsonb_build_object('pins',(select coalesce(jsonb_agg(jsonb_build_object(
      'worker_id',p.worker_id,'branch_id',p.branch_id,'is_active',p.is_active,
      'permissions',p.permissions,'last_login_at',p.last_login_at,'locked_until',p.locked_until,
      'worker_name',w.full_name)
      order by w.full_name),'[]'::jsonb)
      from private.cashier_worker_pins p join private.operational_workers w using(worker_id)));
  end if;
  select * into w from private.operational_workers where worker_id=p_worker for update;
  if not found or not w.is_active then raise exception 'Active operational worker required' using errcode='22023'; end if;
  if p_action='set' then
    if p_pin is null or p_pin !~ '^[0-9]{4,6}$' then raise exception 'PIN must contain 4 to 6 digits' using errcode='22023'; end if;
    allowed:=coalesce(p_permissions,'{"cashier":true}'::jsonb);
    if jsonb_typeof(allowed)<>'object' or allowed->>'cashier'<>'true'
      or exists(select 1 from jsonb_object_keys(allowed) as perms(key) where key not in('cashier','invoice_discount','refunds','inventory','shift_close'))
      then raise exception 'Unsupported PIN permission set' using errcode='22023'; end if;
    if exists(select 1 from private.cashier_worker_pins x where x.branch_id=w.branch_id and x.is_active and x.worker_id<>w.worker_id and x.pin_hash=extensions.crypt(p_pin,x.pin_hash)) then
      raise exception 'PIN is already assigned to another active worker' using errcode='23505'; end if;
    insert into private.cashier_worker_pins(worker_id,branch_id,pin_hash,permissions,is_active,failed_attempts,locked_until,created_by,updated_by)
      values(w.worker_id,w.branch_id,extensions.crypt(p_pin,extensions.gen_salt('bf',12)),allowed,true,0,null,p_actor,p_actor)
      on conflict(worker_id) do update set branch_id=excluded.branch_id,pin_hash=excluded.pin_hash,
        permissions=excluded.permissions,is_active=true,failed_attempts=0,locked_until=null,updated_by=p_actor,updated_at=clock_timestamp();
    insert into private.cashier_pin_branch_policy(branch_id,pin_required,updated_by) values(w.branch_id,true,p_actor)
      on conflict(branch_id) do update set pin_required=true,updated_by=p_actor,updated_at=clock_timestamp();
    update private.cashier_pin_sessions set revoked_at=clock_timestamp() where worker_id=w.worker_id and revoked_at is null;
    insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
      values(p_actor,w.worker_id,w.branch_id,'pin_set',jsonb_build_object('permissions',allowed));
    return jsonb_build_object('ok',true,'worker_id',w.worker_id,'branch_id',w.branch_id,'permissions',allowed);
  end if;
  update private.cashier_worker_pins set is_active=false,updated_by=p_actor,updated_at=clock_timestamp()
    where worker_id=w.worker_id;
  update private.cashier_pin_sessions set revoked_at=clock_timestamp() where worker_id=w.worker_id and revoked_at is null;
  insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action)
    values(p_actor,w.worker_id,w.branch_id,'pin_disabled');
  return jsonb_build_object('ok',true,'worker_id',w.worker_id,'disabled',true);
end $$;
revoke all on function private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb) to service_role;

create or replace function private.cashier_pin_issue(p_actor uuid,p_worker uuid,p_branch uuid,p_pin text,p_token_hash text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare pin_row private.cashier_worker_pins; worker private.operational_workers; result jsonb;
begin
  if p_actor is null or p_worker is null or p_branch is null or p_pin !~ '^[0-9]{4,6}$'
    or p_token_hash !~ '^[0-9a-f]{64}$' then return jsonb_build_object('ok',false); end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-pin:'||p_worker::text,0));
  select * into pin_row from private.cashier_worker_pins where worker_id=p_worker and branch_id=p_branch for update;
  select * into worker from private.operational_workers where worker_id=p_worker and branch_id=p_branch and is_active;
  if not found or pin_row.worker_id is null or not pin_row.is_active then return jsonb_build_object('ok',false); end if;
  if pin_row.locked_until>clock_timestamp() then return jsonb_build_object('ok',false,'locked',true); end if;
  if extensions.crypt(p_pin,pin_row.pin_hash)<>pin_row.pin_hash then
    update private.cashier_worker_pins set failed_attempts=least(5,failed_attempts+1),
      locked_until=case when failed_attempts+1>=5 then clock_timestamp()+interval '15 minutes' else null end,
      updated_at=clock_timestamp() where worker_id=p_worker;
    insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
      values(p_actor,p_worker,p_branch,case when pin_row.failed_attempts+1>=5 then 'pin_locked' else 'pin_failed' end,'{}'::jsonb);
    return jsonb_build_object('ok',false,'locked',pin_row.failed_attempts+1>=5);
  end if;
  update private.cashier_worker_pins set failed_attempts=0,locked_until=null,last_login_at=clock_timestamp(),updated_at=clock_timestamp()
    where worker_id=p_worker;
  insert into private.cashier_pin_sessions(token_hash,auth_user_id,worker_id,branch_id,permissions,expires_at)
    values(p_token_hash,p_actor,p_worker,p_branch,pin_row.permissions,clock_timestamp()+interval '8 hours');
  insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
    values(p_actor,p_worker,p_branch,'pin_login','{}'::jsonb);
  return jsonb_build_object('ok',true,'worker_id',p_worker,'branch_id',p_branch,'worker_name',worker.full_name,
    'permissions',pin_row.permissions,'expires_in_seconds',28800);
end $$;
revoke all on function private.cashier_pin_issue(uuid,uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_issue(uuid,uuid,uuid,text,text) to service_role;

create or replace function public.cashier_pin_roster(p_branch uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
begin
  if not private.can_cashier_branch(p_branch) then raise exception 'Cashier branch access required' using errcode='42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name)
    order by w.full_name),'[]'::jsonb) from private.cashier_worker_pins p
    join private.operational_workers w using(worker_id)
      where p.branch_id=p_branch and p.is_active and w.is_active and coalesce(p.locked_until,'-infinity')<clock_timestamp());
end $$;

create or replace function public.cashier_pin_context(p_branch uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
begin
  if not private.can_cashier_branch(p_branch) then raise exception 'Cashier branch access required' using errcode='42501'; end if;
  return jsonb_build_object(
    'pin_required',exists(select 1 from private.cashier_pin_branch_policy p where p.branch_id=p_branch and p.pin_required),
    'workers',(select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name) order by w.full_name),'[]'::jsonb)
      from private.cashier_worker_pins p join private.operational_workers w using(worker_id)
      where p.branch_id=p_branch and p.is_active and w.is_active and coalesce(p.locked_until,'-infinity')<clock_timestamp())
  );
end $$;

create or replace function private.require_cashier_pin_session(p_branch uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare headers jsonb; token text; found_session private.cashier_pin_sessions;
begin
  if not exists(select 1 from private.cashier_pin_branch_policy b where b.branch_id=p_branch and b.pin_required) then
    return null;
  end if;
  begin headers:=nullif(current_setting('request.headers',true),'')::jsonb; exception when others then headers:='{}'::jsonb; end;
  token:=headers->>'x-cashier-pin-session';
  if token is null or length(token)<40 or length(token)>200 then raise exception 'Cashier PIN required' using errcode='42501'; end if;
  select * into found_session from private.cashier_pin_sessions s
    where s.token_hash=encode(extensions.digest(token,'sha256'),'hex') and s.auth_user_id=auth.uid()
      and s.branch_id=p_branch and s.revoked_at is null and s.expires_at>clock_timestamp();
  if not found then raise exception 'Cashier PIN session expired or invalid' using errcode='42501'; end if;
  if not coalesce((found_session.permissions->>'cashier')::boolean,false) then raise exception 'Cashier permission required' using errcode='42501'; end if;
  return jsonb_build_object('worker_id',found_session.worker_id,'permissions',found_session.permissions,'expires_at',found_session.expires_at);
end $$;
revoke all on function private.require_cashier_pin_session(uuid) from public,anon,authenticated,service_role;

create or replace function private.cashier_cart_actor(p_branch uuid)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
begin
 if not coalesce(private.has_live_invoice_session(),false) or not coalesce(private.can_cashier_branch(p_branch),false) then
   raise exception 'Current authorized cashier session required' using errcode='42501';
 end if;
 if not exists(select 1 from public.business_branches where branch_id=p_branch and is_active) then raise exception 'Active branch required' using errcode='22023'; end if;
 perform private.require_cashier_pin_session(p_branch);
 return auth.uid();
end $$;

revoke all on function public.cashier_pin_roster(uuid) from public,anon;
grant execute on function public.cashier_pin_roster(uuid) to authenticated;
revoke all on function public.cashier_pin_context(uuid) from public,anon;
grant execute on function public.cashier_pin_context(uuid) to authenticated;
commit;
