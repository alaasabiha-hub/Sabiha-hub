begin;

-- Revealing a recoverable PIN through the RPC also requires a recent MFA
-- method, even if a caller bypasses the Edge Function and invokes PostgREST.
create or replace function public.cashier_pin_owner_reveal(p_worker uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid;
  pin_row private.cashier_worker_pins;
  key_text text;
  clear_pin text;
  policy_enabled boolean;
  claims jsonb;
begin
  actor := auth.uid();
  claims := auth.jwt();
  if actor is null or coalesce(claims->>'aal','aal1') <> 'aal2' or not exists (
    select 1
    from jsonb_array_elements(
      case when jsonb_typeof(claims->'amr') = 'array' then claims->'amr' else '[]'::jsonb end
    ) as methods(item)
    where item->>'method' in ('totp','otp','mfa/phone')
      and (item->>'timestamp') ~ '^[0-9]{10,}$'
      and (item->>'timestamp')::bigint between
        floor(extract(epoch from clock_timestamp()))::bigint - 300 and
        floor(extract(epoch from clock_timestamp()))::bigint + 30
  ) then
    raise exception 'Fresh owner MFA verification required' using errcode='42501';
  end if;
  if not exists(select 1 from public.staff_profiles s where s.user_id=actor and s.is_active and s.role='owner') then
    raise exception 'Active owner authorization required' using errcode='42501';
  end if;
  select enabled into policy_enabled from private.cashier_pin_recovery_policy where policy_id=true;
  if policy_enabled is distinct from true then raise exception 'Owner PIN recovery is disabled' using errcode='42501'; end if;
  select * into pin_row from private.cashier_worker_pins where worker_id=p_worker and is_active for update;
  if not found then raise exception 'Active cashier PIN not found' using errcode='P0002'; end if;
  if pin_row.pin_ciphertext is null then
    raise exception 'This PIN was created before encrypted recovery. Reset it first.' using errcode='55000';
  end if;
  select decrypted_secret into key_text from vault.decrypted_secrets where name='sabiha_cashier_pin_recovery_key';
  if key_text is null then raise exception 'PIN recovery key unavailable' using errcode='55000'; end if;
  clear_pin := extensions.pgp_sym_decrypt(pin_row.pin_ciphertext,key_text);
  if clear_pin !~ '^[0-9]{4,6}$' or extensions.crypt(clear_pin,pin_row.pin_hash) is distinct from pin_row.pin_hash then
    raise exception 'Stored PIN recovery verification failed' using errcode='55000';
  end if;
  insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
    values(actor,p_worker,pin_row.branch_id,'pin_revealed',jsonb_build_object('mfa_aal','aal2','mfa_fresh_window_seconds',300));
  return jsonb_build_object('worker_id',p_worker,'pin',clear_pin,'recovered_after_mfa',true);
end $$;

revoke all on function public.cashier_pin_owner_reveal(uuid) from public,anon,service_role;
grant execute on function public.cashier_pin_owner_reveal(uuid) to authenticated;

notify pgrst,'reload schema';
commit;
