begin;

-- Administrative actions in the QA app use the authenticated owner's current
-- session and server-side role checks. MFA remains an optional Auth factor;
-- routine terminal timeout configuration does not require a recent MFA claim.
-- Zero disables the local idle-lock timer only. PIN session lifetime,
-- authorization, manual lock, and device revocation are unchanged.
create or replace function private.cashier_terminal_set_idle_timeout(
  p_terminal uuid,
  p_idle_timeout_seconds integer
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid := auth.uid();
  terminal private.cashier_terminals;
  prior_timeout integer;
begin
  if actor is null or not exists (
    select 1 from public.staff_profiles s
    where s.user_id=actor and s.is_active and s.role='owner'
  ) then
    raise exception 'Active owner authorization required' using errcode='42501';
  end if;
  if p_idle_timeout_seconds is null or not (
    p_idle_timeout_seconds=0 or p_idle_timeout_seconds between 60 and 3600
  ) then
    raise exception 'Idle timeout must be disabled or between 60 and 3600 seconds' using errcode='22023';
  end if;

  select * into terminal from private.cashier_terminals t
  where t.terminal_id=p_terminal and t.is_active and t.revoked_at is null
  for update;
  if not found then
    raise exception 'Active cashier terminal required' using errcode='42501';
  end if;
  prior_timeout := terminal.idle_timeout_seconds;
  update private.cashier_terminals
  set idle_timeout_seconds=p_idle_timeout_seconds
  where terminal_id=p_terminal;
  insert into private.cashier_terminal_audit(
    terminal_id,owner_user_id,action,branch_id,details
  ) values (
    p_terminal,actor,'terminal_idle_timeout_updated',terminal.branch_id,
    jsonb_build_object(
      'previous_idle_timeout_seconds',prior_timeout,
      'idle_timeout_seconds',p_idle_timeout_seconds,
      'zero_means_server_pin_expiry_still_applies',true,
      'owner_session_authorized',true,
      'mfa_required',false
    )
  );
  return jsonb_build_object(
    'terminal_id',p_terminal,
    'idle_timeout_seconds',p_idle_timeout_seconds,
    'server_pin_session_expiry_unchanged',true
  );
end $$;

create or replace function public.cashier_terminal_set_idle_timeout(
  p_terminal uuid,
  p_idle_timeout_seconds integer
) returns jsonb
language sql volatile security invoker set search_path=pg_catalog as $$
  select private.cashier_terminal_set_idle_timeout(p_terminal,p_idle_timeout_seconds)
$$;

revoke all on function private.cashier_terminal_set_idle_timeout(uuid,integer)
  from public,anon,authenticated,service_role;
revoke all on function public.cashier_terminal_set_idle_timeout(uuid,integer)
  from public,anon,service_role;
grant execute on function private.cashier_terminal_set_idle_timeout(uuid,integer)
  to authenticated;
grant execute on function public.cashier_terminal_set_idle_timeout(uuid,integer)
  to authenticated;

notify pgrst,'reload schema';
commit;
