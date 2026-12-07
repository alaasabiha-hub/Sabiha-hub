begin;

-- Rate-limit manager PIN approval attempts against the active cashier session.
-- Do not lock an arbitrary manager after a mistyped, identity-free PIN.
create table if not exists private.cashier_discount_pin_attempts (
  actor_id uuid not null references auth.users(id) on delete cascade,
  branch_id uuid not null references public.business_branches(branch_id),
  cashier_session_hash text not null check (cashier_session_hash ~ '^[0-9a-f]{64}$'),
  failed_attempts integer not null default 0 check (failed_attempts between 0 and 5),
  locked_until timestamptz,
  updated_at timestamptz not null default clock_timestamp(),
  primary key (actor_id, branch_id, cashier_session_hash)
);
alter table private.cashier_discount_pin_attempts enable row level security;
revoke all on private.cashier_discount_pin_attempts from public, anon, authenticated, service_role;

create or replace function private.cashier_pin_issue_discount_approval_by_pin(
  p_actor uuid,
  p_cashier_session_token text,
  p_manager_pin text,
  p_branch uuid,
  p_draft uuid,
  p_draft_version integer,
  p_items jsonb,
  p_vehicle_class_code text,
  p_discount_mode text,
  p_discount_value numeric,
  p_reason text,
  p_token_hash text
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  v_manager_worker uuid;
  v_session_hash text;
  v_failed integer;
  v_locked_until timestamptz;
  v_result jsonb;
begin
  if p_actor is null or p_cashier_session_token is null
     or length(p_cashier_session_token) not between 40 and 200
     or p_manager_pin is null or p_manager_pin !~ '^[0-9]{4,6}$'
     or p_branch is null or p_draft is null or p_draft_version is null or p_draft_version < 1
     or jsonb_typeof(p_items) is distinct from 'array'
     or p_discount_mode is null or p_discount_mode not in ('fixed','percentage')
     or p_discount_value is null or p_discount_value <= 0
     or p_discount_value::text in ('NaN','Infinity','-Infinity')
     or round(p_discount_value,2) <> p_discount_value
     or (p_discount_mode='percentage' and p_discount_value > 100)
     or length(trim(coalesce(p_reason,''))) not between 5 and 500
     or p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid manager discount approval request' using errcode='22023';
  end if;

  if not exists (
    select 1 from private.cashier_pin_branch_policy
    where branch_id=p_branch and pin_required
  ) then
    raise exception 'Cashier PIN must be required for manager approval' using errcode='42501';
  end if;

  -- Authenticate the cashier first. A manager PIN cannot be used as a cashier
  -- session and never changes the authenticated cashier identity.
  if not exists (
    select 1
    from private.cashier_pin_sessions s
    join private.cashier_worker_pins cp on cp.worker_id=s.worker_id
      and cp.branch_id=s.branch_id and cp.is_active
    join private.operational_workers cw on cw.worker_id=s.worker_id
      and cw.branch_id=s.branch_id and cw.is_active
    where s.token_hash=encode(extensions.digest(p_cashier_session_token,'sha256'),'hex')
      and s.auth_user_id=p_actor and s.branch_id=p_branch
      and s.revoked_at is null and s.expires_at>clock_timestamp()
      and coalesce((s.permissions->>'cashier')::boolean,false)
  ) then
    raise exception 'Active cashier PIN session required' using errcode='42501';
  end if;

  v_session_hash:=encode(extensions.digest(p_cashier_session_token,'sha256'),'hex');
  perform pg_advisory_xact_lock(hashtextextended(
    'cashier-manager-discount-pin:'||p_actor::text||':'||p_branch::text||':'||v_session_hash,0));
  insert into private.cashier_discount_pin_attempts(actor_id,branch_id,cashier_session_hash)
    values(p_actor,p_branch,v_session_hash) on conflict do nothing;
  select failed_attempts,locked_until into v_failed,v_locked_until
    from private.cashier_discount_pin_attempts
    where actor_id=p_actor and branch_id=p_branch and cashier_session_hash=v_session_hash
    for update;
  if v_locked_until is not null and v_locked_until>clock_timestamp() then
    return jsonb_build_object('ok',false,'locked',true);
  end if;

  -- Resolve the manager by the PIN itself. The PIN remains only in this
  -- server-side comparison and the manager need not have a cashier session.
  select p.worker_id into v_manager_worker
  from private.cashier_worker_pins p
  join private.operational_workers w on w.worker_id=p.worker_id
  where p.branch_id=p_branch and p.is_active and w.branch_id=p_branch and w.is_active
    and coalesce((p.permissions->>'manager_discount_approval')::boolean,false)
    and private.cashier_manager_discount_approval_enabled(p.worker_id,p_branch)
    and extensions.crypt(p_manager_pin,p.pin_hash)=p.pin_hash
  order by w.full_name,p.worker_id
  limit 1 for update of p;

  if v_manager_worker is null then
    v_failed:=least(5,coalesce(v_failed,0)+1);
    update private.cashier_discount_pin_attempts
      set failed_attempts=v_failed,
          locked_until=case when v_failed>=5 then clock_timestamp()+interval '15 minutes' else null end,
          updated_at=clock_timestamp()
      where actor_id=p_actor and branch_id=p_branch and cashier_session_hash=v_session_hash;
    insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
      values(p_actor,null,p_branch,case when v_failed>=5 then 'pin_locked' else 'pin_failed' end,
        jsonb_build_object('purpose','manager_discount_approval'));
    return jsonb_build_object('ok',false,'locked',v_failed>=5,'code','pin_not_verified');
  end if;

  v_result:=private.cashier_pin_issue_discount_approval(
    p_actor,p_cashier_session_token,v_manager_worker,p_manager_pin,p_branch,p_draft,
    p_draft_version,p_items,p_vehicle_class_code,p_discount_mode,p_discount_value,
    p_reason,p_token_hash
  );

  if coalesce((v_result->>'ok')::boolean,false) then
    update private.cashier_discount_pin_attempts
      set failed_attempts=0,locked_until=null,updated_at=clock_timestamp()
      where actor_id=p_actor and branch_id=p_branch and cashier_session_hash=v_session_hash;
    insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
      values(p_actor,v_manager_worker,p_branch,'pin_login',
        jsonb_build_object('purpose','manager_discount_approval'));
  elsif coalesce((v_result->>'locked')::boolean,false) then
    update private.cashier_discount_pin_attempts
      set failed_attempts=5,locked_until=clock_timestamp()+interval '15 minutes',updated_at=clock_timestamp()
      where actor_id=p_actor and branch_id=p_branch and cashier_session_hash=v_session_hash;
  end if;
  return v_result;
end
$$;
revoke all on function private.cashier_pin_issue_discount_approval_by_pin(uuid,text,text,uuid,uuid,integer,jsonb,text,text,numeric,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_issue_discount_approval_by_pin(uuid,text,text,uuid,uuid,integer,jsonb,text,text,numeric,text,text)
  to service_role;

-- PostgREST only exposes the public schema. Keep this narrow invoker wrapper
-- callable by the server-side Edge Function role only.
create or replace function public.cashier_pin_issue_discount_approval_by_pin(
  p_actor uuid,
  p_cashier_session_token text,
  p_manager_pin text,
  p_branch uuid,
  p_draft uuid,
  p_draft_version integer,
  p_items jsonb,
  p_vehicle_class_code text,
  p_discount_mode text,
  p_discount_value numeric,
  p_reason text,
  p_token_hash text
) returns jsonb
language sql volatile security invoker set search_path=pg_catalog as $$
  select private.cashier_pin_issue_discount_approval_by_pin(
    p_actor,p_cashier_session_token,p_manager_pin,p_branch,p_draft,p_draft_version,
    p_items,p_vehicle_class_code,p_discount_mode,p_discount_value,p_reason,p_token_hash)
$$;
revoke all on function public.cashier_pin_issue_discount_approval_by_pin(uuid,text,text,uuid,uuid,integer,jsonb,text,text,numeric,text,text)
  from public,anon,authenticated;
grant execute on function public.cashier_pin_issue_discount_approval_by_pin(uuid,text,text,uuid,uuid,integer,jsonb,text,text,numeric,text,text)
  to service_role;

notify pgrst, 'reload schema';
commit;
