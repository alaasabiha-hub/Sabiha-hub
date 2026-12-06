begin;

-- A cashier PIN is a login credential, not a recoverable owner secret. Keep
-- only its salted verifier; an owner may rotate it after fresh MFA and the
-- generated value is returned once by the authenticated Edge workflow.
create or replace function private.cashier_pin_owner_set_recoverable(
  p_actor uuid,p_worker uuid,p_pin text,p_permissions jsonb
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  result jsonb;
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

  result:=private.cashier_pin_owner_apply(p_actor,'set',p_worker,p_pin,p_permissions);
  -- Clear any legacy recovery copy on rotation. The password-equivalent PIN is
  -- never persisted in decryptable form by this workflow.
  update private.cashier_worker_pins
  set pin_ciphertext=null,updated_at=clock_timestamp(),updated_by=p_actor
  where worker_id=p_worker and branch_id=worker_branch;
  if not found then raise exception 'PIN could not be stored' using errcode='55000'; end if;
  return result;
end $$;
revoke all on function private.cashier_pin_owner_set_recoverable(uuid,uuid,text,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_owner_set_recoverable(uuid,uuid,text,jsonb)
  to service_role;

-- Keep the legacy RPC definition for migration compatibility, but make PIN
-- decryption unreachable from every API role. Reset/rotation is the recovery
-- path and the original code is never redisplayed.
revoke all on function public.cashier_pin_owner_reveal(uuid)
  from public,anon,authenticated,service_role;
create or replace function public.cashier_pin_owner_reveal(p_worker uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
begin
  raise exception 'Cashier PINs are not recoverable; issue a replacement PIN' using errcode='42501';
end $$;
revoke all on function public.cashier_pin_owner_reveal(uuid)
  from public,anon,authenticated,service_role;

notify pgrst,'reload schema';
commit;
