begin;

-- Idle locking is a per-terminal owner setting. Zero disables only the
-- inactivity timer: the server PIN session still expires after its fixed
-- server lifetime and server authorization remains mandatory.
alter table private.cashier_terminals
  drop constraint if exists cashier_terminals_idle_timeout_seconds_check;
alter table private.cashier_terminals
  add constraint cashier_terminals_idle_timeout_seconds_check
  check (idle_timeout_seconds = 0 or idle_timeout_seconds between 60 and 3600);

alter table private.cashier_terminal_audit
  drop constraint if exists cashier_terminal_audit_action_check;
alter table private.cashier_terminal_audit
  add constraint cashier_terminal_audit_action_check
  check (action in (
    'pairing_issued', 'terminal_paired', 'terminal_revoked',
    'terminal_idle_timeout_updated'
  ));

create or replace function private.cashier_terminal_set_idle_timeout(
  p_terminal uuid,
  p_idle_timeout_seconds integer
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid := auth.uid();
  claims jsonb := auth.jwt();
  terminal private.cashier_terminals;
  prior_timeout integer;
begin
  if actor is null or coalesce(claims->>'aal','aal1') <> 'aal2'
     or not exists (
       select 1 from jsonb_array_elements(
         case when jsonb_typeof(claims->'amr')='array' then claims->'amr' else '[]'::jsonb end
       ) as methods(item)
       where item->>'method' in ('totp','otp','mfa/phone')
         and (item->>'timestamp') ~ '^[0-9]{10,}$'
         and (item->>'timestamp')::bigint between
           floor(extract(epoch from clock_timestamp()))::bigint-300 and
           floor(extract(epoch from clock_timestamp()))::bigint+30
     ) then
    raise exception 'Fresh owner MFA verification required' using errcode='42501';
  end if;
  if not exists (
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
      'mfa_aal','aal2'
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
