begin;

-- Renew an already-valid cashier PIN session. This never mints a PIN session
-- from an expired token: require_cashier_pin_session verifies the current
-- token, Auth identity, branch, worker, permission, terminal approval, and
-- revocation state before the expiry is moved forward by the existing
-- eight-hour window. The UI renews only while the cashier session is unlocked;
-- an owner-configured inactivity lock or manual lock stops renewals.
create or replace function public.cashier_pin_resume_context(p_branch uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog
as $$
declare
  session_context jsonb;
  worker uuid;
  worker_name text;
  request_headers jsonb;
  pin_token text;
  renewed_expiry timestamptz;
begin
  if auth.uid() is null
     or not coalesce(private.has_live_invoice_session(), false)
     or not coalesce(private.can_cashier_branch(p_branch), false) then
    raise exception 'Authorized cashier device session required'
      using errcode = '42501';
  end if;

  session_context := private.require_cashier_pin_session(p_branch);
  if session_context is null then
    raise exception 'Active cashier PIN session required'
      using errcode = '42501';
  end if;
  worker := (session_context->>'worker_id')::uuid;

  select w.full_name into worker_name
  from private.operational_workers w
  join private.cashier_worker_pins p using (worker_id)
  where w.worker_id = worker
    and w.branch_id = p_branch
    and w.is_active
    and p.branch_id = p_branch
    and p.is_active;
  if worker_name is null then
    raise exception 'Cashier PIN session is no longer active'
      using errcode = '42501';
  end if;

  begin
    request_headers := nullif(current_setting('request.headers', true), '')::jsonb;
  exception when others then
    request_headers := '{}'::jsonb;
  end;
  pin_token := request_headers->>'x-cashier-pin-session';
  if pin_token is null or length(pin_token) < 40 or length(pin_token) > 200 then
    raise exception 'Cashier PIN session token required'
      using errcode = '42501';
  end if;

  update private.cashier_pin_sessions s
  set expires_at = clock_timestamp() + interval '8 hours'
  where s.token_hash = encode(extensions.digest(pin_token, 'sha256'), 'hex')
    and s.auth_user_id = auth.uid()
    and s.worker_id = worker
    and s.branch_id = p_branch
    and s.revoked_at is null
    and s.expires_at > clock_timestamp()
    and exists (
      select 1
      from private.cashier_worker_pins p
      join private.operational_workers w using (worker_id)
      where p.worker_id = s.worker_id
        and p.branch_id = s.branch_id
        and p.is_active
        and w.branch_id = s.branch_id
        and w.is_active
    )
  returning s.expires_at into renewed_expiry;
  if renewed_expiry is null then
    raise exception 'Cashier PIN session expired or was revoked'
      using errcode = '42501';
  end if;

  return jsonb_build_object(
    'worker_id', worker,
    'worker_name', worker_name,
    'expires_at', renewed_expiry,
    'expires_in_seconds', 28800,
    'renewed', true
  );
end;
$$;

revoke all on function public.cashier_pin_resume_context(uuid)
  from public, anon, service_role;
grant execute on function public.cashier_pin_resume_context(uuid)
  to authenticated;

notify pgrst, 'reload schema';
commit;
