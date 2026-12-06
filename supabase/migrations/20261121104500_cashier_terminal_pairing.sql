begin;

-- A kiosk terminal is its own, branch-scoped Auth principal. It is not an
-- employee Auth account and is never shared with the owner. Pairing codes are
-- high entropy, short lived, one use, and stored only as SHA-256 hashes.
create table private.cashier_terminal_pairings (
  pairing_id uuid primary key default gen_random_uuid(),
  pairing_hash text not null unique check (pairing_hash ~ '^[0-9a-f]{64}$'),
  branch_id uuid not null references public.business_branches(branch_id),
  device_label text not null check (length(device_label) between 2 and 80),
  owner_user_id uuid not null references public.staff_profiles(user_id),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  created_at timestamptz not null default clock_timestamp()
);

create table private.cashier_terminals (
  terminal_id uuid primary key default gen_random_uuid(),
  auth_user_id uuid not null unique references auth.users(id) on delete cascade,
  pairing_id uuid not null unique references private.cashier_terminal_pairings(pairing_id),
  branch_id uuid not null references public.business_branches(branch_id),
  device_label text not null check (length(device_label) between 2 and 80),
  idle_timeout_seconds integer not null default 300 check (idle_timeout_seconds between 60 and 3600),
  is_active boolean not null default true,
  created_by uuid not null references public.staff_profiles(user_id),
  created_at timestamptz not null default clock_timestamp(),
  last_seen_at timestamptz,
  revoked_at timestamptz
);

create table private.cashier_terminal_audit (
  audit_id uuid primary key default gen_random_uuid(),
  terminal_id uuid references private.cashier_terminals(terminal_id),
  owner_user_id uuid references public.staff_profiles(user_id),
  action text not null check (action in ('pairing_issued','terminal_paired','terminal_revoked')),
  branch_id uuid references public.business_branches(branch_id),
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default clock_timestamp()
);

do $$ begin
  alter table private.cashier_terminal_pairings enable row level security;
  alter table private.cashier_terminals enable row level security;
  alter table private.cashier_terminal_audit enable row level security;
end $$;
revoke all on private.cashier_terminal_pairings, private.cashier_terminals,
  private.cashier_terminal_audit from public, anon, authenticated, service_role;

create or replace function private.cashier_terminal_issue_pairing(
  p_owner uuid, p_branch uuid, p_label text, p_hash text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare pairing private.cashier_terminal_pairings;
begin
  if not exists(select 1 from public.staff_profiles s where s.user_id=p_owner and s.is_active and s.role='owner') then
    raise exception 'Active owner authorization required' using errcode='42501';
  end if;
  if not exists(select 1 from public.business_branches b where b.branch_id=p_branch and b.is_active) then
    raise exception 'Active branch required' using errcode='22023';
  end if;
  if p_hash !~ '^[0-9a-f]{64}$' or length(btrim(p_label)) not between 2 and 80 then
    raise exception 'Invalid terminal pairing request' using errcode='22023';
  end if;
  insert into private.cashier_terminal_pairings(pairing_hash,branch_id,device_label,owner_user_id,expires_at)
    values(p_hash,p_branch,btrim(p_label),p_owner,clock_timestamp()+interval '10 minutes') returning * into pairing;
  insert into private.cashier_terminal_audit(owner_user_id,action,branch_id,details)
    values(p_owner,'pairing_issued',p_branch,jsonb_build_object('device_label',pairing.device_label,'expires_at',pairing.expires_at));
  return jsonb_build_object('pairing_id',pairing.pairing_id,'branch_id',pairing.branch_id,
    'device_label',pairing.device_label,'expires_at',pairing.expires_at);
end $$;

create or replace function private.cashier_terminal_consume_pairing(p_hash text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare pairing private.cashier_terminal_pairings;
begin
  if p_hash !~ '^[0-9a-f]{64}$' then return null; end if;
  select * into pairing from private.cashier_terminal_pairings
    where pairing_hash=p_hash and consumed_at is null and expires_at>clock_timestamp()
    for update;
  if not found then return null; end if;
  update private.cashier_terminal_pairings set consumed_at=clock_timestamp()
    where pairing_id=pairing.pairing_id;
  return jsonb_build_object('pairing_id',pairing.pairing_id,'branch_id',pairing.branch_id,
    'device_label',pairing.device_label,'owner_user_id',pairing.owner_user_id);
end $$;

create or replace function private.cashier_terminal_register(p_pairing uuid,p_auth_user uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare pairing private.cashier_terminal_pairings; terminal private.cashier_terminals;
begin
  select * into pairing from private.cashier_terminal_pairings where pairing_id=p_pairing and consumed_at is not null for update;
  if not found or not exists(select 1 from public.business_branches b where b.branch_id=pairing.branch_id and b.is_active) then
    raise exception 'Consumed pairing or active branch required' using errcode='42501';
  end if;
  insert into public.staff_profiles(user_id,full_name,role,permissions,is_active)
    values(p_auth_user,'Cashier terminal · '||pairing.device_label,'employee','{"cashier":true}'::jsonb,true);
  insert into public.staff_branch_access(user_id,branch_id,can_edit_prices)
    values(p_auth_user,pairing.branch_id,false);
  insert into private.cashier_terminals(auth_user_id,pairing_id,branch_id,device_label,created_by)
    values(p_auth_user,p_pairing,pairing.branch_id,pairing.device_label,pairing.owner_user_id)
    returning * into terminal;
  insert into private.cashier_terminal_audit(terminal_id,owner_user_id,action,branch_id,details)
    values(terminal.terminal_id,pairing.owner_user_id,'terminal_paired',pairing.branch_id,
      jsonb_build_object('device_label',pairing.device_label,'auth_user_id',p_auth_user));
  return jsonb_build_object('terminal_id',terminal.terminal_id,'branch_id',terminal.branch_id,
    'device_label',terminal.device_label,'idle_timeout_seconds',terminal.idle_timeout_seconds);
end $$;

create or replace function public.cashier_terminal_context()
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare terminal private.cashier_terminals;
begin
  select * into terminal from private.cashier_terminals t
    where t.auth_user_id=auth.uid() and t.is_active and t.revoked_at is null;
  if not found or not exists(select 1 from public.staff_profiles s where s.user_id=auth.uid() and s.is_active and s.permissions->>'cashier'='true') then
    raise exception 'Approved cashier terminal required' using errcode='42501';
  end if;
  update private.cashier_terminals set last_seen_at=clock_timestamp() where terminal_id=terminal.terminal_id;
  return jsonb_build_object('terminal_id',terminal.terminal_id,'branch_id',terminal.branch_id,
    'device_label',terminal.device_label,'idle_timeout_seconds',terminal.idle_timeout_seconds);
end $$;

create or replace function private.cashier_terminal_list(p_owner uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
begin
  if not exists(select 1 from public.staff_profiles s where s.user_id=p_owner and s.is_active and s.role='owner') then
    raise exception 'Active owner authorization required' using errcode='42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('terminal_id',t.terminal_id,'branch_id',t.branch_id,
    'device_label',t.device_label,'is_active',t.is_active,'idle_timeout_seconds',t.idle_timeout_seconds,
    'created_at',t.created_at,'last_seen_at',t.last_seen_at) order by t.created_at desc)
    from private.cashier_terminals t),'[]'::jsonb);
end $$;

create or replace function private.cashier_terminal_revoke(p_owner uuid,p_terminal uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare terminal private.cashier_terminals;
begin
  if not exists(select 1 from public.staff_profiles s where s.user_id=p_owner and s.is_active and s.role='owner') then
    raise exception 'Active owner authorization required' using errcode='42501';
  end if;
  update private.cashier_terminals set is_active=false,revoked_at=coalesce(revoked_at,clock_timestamp())
    where terminal_id=p_terminal returning * into terminal;
  if not found then raise exception 'Cashier terminal not found' using errcode='P0002'; end if;
  update public.staff_profiles set is_active=false where user_id=terminal.auth_user_id;
  insert into private.cashier_terminal_audit(terminal_id,owner_user_id,action,branch_id,details)
    values(terminal.terminal_id,p_owner,'terminal_revoked',terminal.branch_id,jsonb_build_object('device_label',terminal.device_label));
  return jsonb_build_object('terminal_id',terminal.terminal_id,'auth_user_id',terminal.auth_user_id,'revoked',true);
end $$;

create or replace function public.cashier_terminal_issue_pairing(p_owner uuid,p_branch uuid,p_label text,p_hash text)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.cashier_terminal_issue_pairing(p_owner,p_branch,p_label,p_hash)
$$;
create or replace function public.cashier_terminal_consume_pairing(p_hash text)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.cashier_terminal_consume_pairing(p_hash)
$$;
create or replace function public.cashier_terminal_register(p_pairing uuid,p_auth_user uuid)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.cashier_terminal_register(p_pairing,p_auth_user)
$$;
create or replace function public.cashier_terminal_list(p_owner uuid)
returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.cashier_terminal_list(p_owner)
$$;
create or replace function public.cashier_terminal_revoke(p_owner uuid,p_terminal uuid)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.cashier_terminal_revoke(p_owner,p_terminal)
$$;

revoke all on function private.cashier_terminal_issue_pairing(uuid,uuid,text,text),
  private.cashier_terminal_consume_pairing(text),
  private.cashier_terminal_register(uuid,uuid),
  private.cashier_terminal_list(uuid),
  private.cashier_terminal_revoke(uuid,uuid)
  from public, anon, authenticated, service_role;
revoke all on function public.cashier_terminal_issue_pairing(uuid,uuid,text,text),
  public.cashier_terminal_consume_pairing(text), public.cashier_terminal_register(uuid,uuid),
  public.cashier_terminal_list(uuid), public.cashier_terminal_revoke(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.cashier_terminal_issue_pairing(uuid,uuid,text,text),
  public.cashier_terminal_consume_pairing(text), public.cashier_terminal_register(uuid,uuid),
  public.cashier_terminal_list(uuid), public.cashier_terminal_revoke(uuid,uuid) to service_role;
grant execute on function private.cashier_terminal_issue_pairing(uuid,uuid,text,text),
  private.cashier_terminal_consume_pairing(text), private.cashier_terminal_register(uuid,uuid),
  private.cashier_terminal_list(uuid), private.cashier_terminal_revoke(uuid,uuid) to postgres;
revoke all on function public.cashier_terminal_context() from public, anon;
grant execute on function public.cashier_terminal_context() to authenticated;

-- Existing branch authorization remains the first gate; revoked terminal
-- identities are additionally rejected even while their JWT has not expired.
create or replace function private.can_cashier_branch(p_branch uuid)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select (private.active_staff_role()='owner' or (private.can_access_branch(p_branch) and
    (private.active_staff_role()='manager' or private.active_staff_role()='employee' and exists(
      select 1 from public.staff_profiles where user_id=auth.uid() and is_active and permissions->>'cashier'='true'))))
    and not exists(select 1 from private.cashier_terminals t where t.auth_user_id=auth.uid() and (not t.is_active or t.revoked_at is not null or t.branch_id<>p_branch));
$$;
revoke all on function private.can_cashier_branch(uuid) from public,anon,authenticated,service_role;
grant execute on function private.can_cashier_branch(uuid) to authenticated;

commit;
