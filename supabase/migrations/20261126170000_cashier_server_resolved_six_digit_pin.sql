begin;

-- PIN-login attempts are bucketed by the paired terminal and branch so an
-- unknown PIN cannot evade throttling merely because its employee is unknown.
create table private.cashier_pin_terminal_attempts (
  auth_user_id uuid not null references auth.users(id) on delete cascade,
  branch_id uuid not null references public.business_branches(branch_id) on delete cascade,
  failed_attempts integer not null default 0 check (failed_attempts between 0 and 5),
  last_failed_at timestamptz,
  locked_until timestamptz,
  updated_at timestamptz not null default clock_timestamp(),
  primary key (auth_user_id, branch_id)
);
alter table private.cashier_pin_terminal_attempts enable row level security;
revoke all on private.cashier_pin_terminal_attempts from public,anon,authenticated,service_role;

-- Existing owner PIN administration is preserved, but every newly issued or
-- changed login PIN is exactly six digits and duplicate-safe under a branch
-- lock. Existing PINs are never rewritten by this migration; an owner resets
-- legacy short PINs through the normal MFA-gated management flow.
create or replace function private.cashier_pin_owner_set_recoverable(
  p_actor uuid,p_worker uuid,p_pin text,p_permissions jsonb
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  result jsonb;
  key_text text;
  worker_branch uuid;
begin
  if p_pin is null or p_pin !~ '^[0-9]{6}$' then
    raise exception 'PIN must contain exactly six digits' using errcode='22023';
  end if;
  select w.branch_id into worker_branch
  from private.operational_workers w
  where w.worker_id=p_worker and w.is_active;
  if worker_branch is null then
    raise exception 'Active operational worker required' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-pin-branch:'||worker_branch::text,0));
  if exists(
    select 1 from private.cashier_worker_pins x
    where x.branch_id=worker_branch and x.is_active and x.worker_id<>p_worker
      and x.pin_hash=extensions.crypt(p_pin,x.pin_hash)
  ) then
    raise exception 'PIN is already assigned to another active worker in this branch' using errcode='23505';
  end if;
  select decrypted_secret into key_text from vault.decrypted_secrets
  where name='sabiha_cashier_pin_recovery_key';
  if key_text is null then raise exception 'PIN recovery key unavailable' using errcode='55000'; end if;

  result:=private.cashier_pin_owner_apply(p_actor,'set',p_worker,p_pin,p_permissions);
  update private.cashier_worker_pins
  set pin_ciphertext=extensions.pgp_sym_encrypt(p_pin,key_text,'cipher-algo=aes256'),
      updated_at=clock_timestamp(),updated_by=p_actor
  where worker_id=p_worker and branch_id=worker_branch;
  if not found then raise exception 'PIN could not be stored' using errcode='55000'; end if;
  return result;
end $$;
revoke all on function private.cashier_pin_owner_set_recoverable(uuid,uuid,text,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_owner_set_recoverable(uuid,uuid,text,jsonb)
  to service_role;

-- The browser may know only that PIN access is required; it must never receive
-- a roster of names or employee identifiers to pair with guessed PINs.
create or replace function private.cashier_pin_context(p_branch uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
begin
  if not private.can_cashier_branch(p_branch) then
    raise exception 'Cashier branch access required' using errcode='42501';
  end if;
  return jsonb_build_object(
    'pin_required',exists(
      select 1 from private.cashier_pin_branch_policy p
      where p.branch_id=p_branch and p.pin_required
    )
  );
end $$;
create or replace function public.cashier_pin_context(p_branch uuid)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.cashier_pin_context(p_branch)
$$;
revoke all on function public.cashier_pin_context(uuid) from public,anon;
grant execute on function public.cashier_pin_context(uuid) to authenticated;

-- Roster enumeration is no longer part of cashier login.
revoke all on function public.cashier_pin_roster(uuid) from public,anon,authenticated,service_role;

-- The old service-only RPC accepted a caller-supplied worker id. The new RPC
-- resolves that identity by PIN inside the branch of the paired terminal.
revoke all on function private.cashier_pin_issue(uuid,uuid,uuid,text,text)
  from public,anon,authenticated,service_role;
revoke all on function public.cashier_pin_issue(uuid,uuid,uuid,text,text)
  from public,anon,authenticated,service_role;

create or replace function private.cashier_pin_verify_and_issue(
  p_actor uuid,p_branch uuid,p_pin text,p_token_hash text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  terminal private.cashier_terminals;
  attempts private.cashier_pin_terminal_attempts;
  pin_row private.cashier_worker_pins;
  worker private.operational_workers;
  matching_pins integer;
begin
  if p_actor is null or p_branch is null or p_pin is null or p_pin !~ '^[0-9]{6}$'
     or p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok',false);
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended('cashier-pin-terminal:'||p_actor::text||':'||p_branch::text,0)
  );
  select * into terminal from private.cashier_terminals t
  where t.auth_user_id=p_actor and t.branch_id=p_branch and t.is_active and t.revoked_at is null;
  if not found
     or not exists(select 1 from public.business_branches b where b.branch_id=p_branch and b.is_active)
     or not exists(select 1 from public.staff_profiles s where s.user_id=p_actor and s.is_active
       and s.role='employee' and s.permissions->>'cashier'='true')
     or not exists(select 1 from private.cashier_pin_branch_policy p where p.branch_id=p_branch and p.pin_required) then
    return jsonb_build_object('ok',false);
  end if;

  insert into private.cashier_pin_terminal_attempts(auth_user_id,branch_id)
  values(p_actor,p_branch) on conflict(auth_user_id,branch_id) do nothing;
  select * into attempts from private.cashier_pin_terminal_attempts a
  where a.auth_user_id=p_actor and a.branch_id=p_branch for update;
  if attempts.locked_until>clock_timestamp() then
    return jsonb_build_object('ok',false,'locked',true);
  end if;

  select count(*) into matching_pins
  from private.cashier_worker_pins p
  join private.operational_workers w using(worker_id)
  where p.branch_id=p_branch and p.is_active and w.is_active and w.branch_id=p_branch
    and p.permissions->'cashier'='true'::jsonb
    and extensions.crypt(p_pin,p.pin_hash)=p.pin_hash;

  if matching_pins<>1 then
    update private.cashier_pin_terminal_attempts a set
      failed_attempts=case when a.last_failed_at is null or a.last_failed_at<clock_timestamp()-interval '15 minutes'
        then 1 else least(5,a.failed_attempts+1) end,
      last_failed_at=clock_timestamp(),
      locked_until=case when (case when a.last_failed_at is null or a.last_failed_at<clock_timestamp()-interval '15 minutes'
        then 1 else least(5,a.failed_attempts+1) end)>=5
        then clock_timestamp()+interval '15 minutes' else null end,
      updated_at=clock_timestamp()
    where a.auth_user_id=p_actor and a.branch_id=p_branch returning * into attempts;
    insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
    values(p_actor,null,p_branch,
      case when attempts.failed_attempts>=5 then 'pin_locked' else 'pin_failed' end,
      jsonb_build_object('source','paired_terminal','attempts',attempts.failed_attempts));
    return jsonb_build_object('ok',false,'locked',attempts.failed_attempts>=5);
  end if;

  select p.* into pin_row
  from private.cashier_worker_pins p
  join private.operational_workers w using(worker_id)
  where p.branch_id=p_branch and p.is_active and w.is_active and w.branch_id=p_branch
    and p.permissions->'cashier'='true'::jsonb
    and extensions.crypt(p_pin,p.pin_hash)=p.pin_hash
  for update of p;
  if not found or pin_row.locked_until>clock_timestamp() then
    return jsonb_build_object('ok',false,'locked',true);
  end if;
  select * into worker from private.operational_workers w
  where w.worker_id=pin_row.worker_id and w.branch_id=p_branch and w.is_active;
  if not found then return jsonb_build_object('ok',false); end if;

  update private.cashier_pin_terminal_attempts set failed_attempts=0,last_failed_at=null,
    locked_until=null,updated_at=clock_timestamp()
  where auth_user_id=p_actor and branch_id=p_branch;
  update private.cashier_worker_pins set failed_attempts=0,locked_until=null,
    last_login_at=clock_timestamp(),updated_at=clock_timestamp()
  where worker_id=pin_row.worker_id;
  insert into private.cashier_pin_sessions(token_hash,auth_user_id,worker_id,branch_id,permissions,expires_at)
  values(p_token_hash,p_actor,pin_row.worker_id,p_branch,pin_row.permissions,clock_timestamp()+interval '8 hours');
  insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
  values(p_actor,pin_row.worker_id,p_branch,'pin_login',jsonb_build_object('source','paired_terminal'));
  return jsonb_build_object('ok',true,'worker_id',pin_row.worker_id,'branch_id',p_branch,
    'worker_name',worker.full_name,'permissions',pin_row.permissions,'expires_in_seconds',28800);
end $$;
revoke all on function private.cashier_pin_verify_and_issue(uuid,uuid,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_verify_and_issue(uuid,uuid,text,text)
  to service_role;

create or replace function public.cashier_pin_verify_and_issue(
  p_actor uuid,p_branch uuid,p_pin text,p_token_hash text
) returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.cashier_pin_verify_and_issue(p_actor,p_branch,p_pin,p_token_hash)
$$;
revoke all on function public.cashier_pin_verify_and_issue(uuid,uuid,text,text)
  from public,anon,authenticated,service_role;
grant execute on function public.cashier_pin_verify_and_issue(uuid,uuid,text,text)
  to service_role;

notify pgrst,'reload schema';
commit;
