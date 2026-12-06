begin;

-- Recoverable PINs remain encrypted at rest; bcrypt continues to be the only
-- representation used for authentication. The encryption key is a Vault secret.
alter table private.cashier_worker_pins
  add column if not exists pin_ciphertext bytea;

create table if not exists private.cashier_pin_recovery_policy(
  policy_id boolean primary key default true check(policy_id),
  enabled boolean not null default false,
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid references public.staff_profiles(user_id)
);
alter table private.cashier_pin_recovery_policy enable row level security;
revoke all on private.cashier_pin_recovery_policy from public,anon,authenticated,service_role;
insert into private.cashier_pin_recovery_policy(policy_id,enabled)
values(true,false) on conflict(policy_id) do nothing;

do $$ begin
  if not exists(select 1 from vault.secrets where name='sabiha_cashier_pin_recovery_key') then
    perform vault.create_secret(
      encode(extensions.gen_random_bytes(32),'hex'),
      'sabiha_cashier_pin_recovery_key',
      'Encryption key for recoverable cashier PINs; used only by owner MFA-gated RPCs.'
    );
  end if;
end $$;

create or replace function private.cashier_pin_owner_set_recoverable(
  p_actor uuid,p_worker uuid,p_pin text,p_permissions jsonb
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare result jsonb; key_text text;
begin
  if p_pin is null or p_pin !~ '^[0-9]{4,6}$' then
    raise exception 'PIN must contain 4 to 6 digits' using errcode='22023';
  end if;
  select decrypted_secret into key_text from vault.decrypted_secrets
  where name='sabiha_cashier_pin_recovery_key';
  if key_text is null then raise exception 'PIN recovery key unavailable' using errcode='55000'; end if;

  result:=private.cashier_pin_owner_apply(p_actor,'set',p_worker,p_pin,p_permissions);
  update private.cashier_worker_pins
  set pin_ciphertext=extensions.pgp_sym_encrypt(p_pin,key_text,'cipher-algo=aes256'),
      updated_at=clock_timestamp(),updated_by=p_actor
  where worker_id=p_worker;
  if not found then raise exception 'PIN could not be stored' using errcode='55000'; end if;
  return result;
end $$;
revoke all on function private.cashier_pin_owner_set_recoverable(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_owner_set_recoverable(uuid,uuid,text,jsonb) to service_role;

alter table private.cashier_pin_audit drop constraint if exists cashier_pin_audit_action_check;
alter table private.cashier_pin_audit add constraint cashier_pin_audit_action_check
  check(action in('pin_set','pin_disabled','pin_login','pin_failed','pin_locked','pin_session_revoked','pin_revealed'));

create or replace function public.cashier_pin_owner_reveal(p_worker uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; pin_row private.cashier_worker_pins; key_text text; clear_pin text; policy_enabled boolean;
begin
  actor:=auth.uid();
  if actor is null or coalesce(auth.jwt()->>'aal','aal1')<>'aal2' then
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
  clear_pin:=extensions.pgp_sym_decrypt(pin_row.pin_ciphertext,key_text);
  if clear_pin !~ '^[0-9]{4,6}$' or extensions.crypt(clear_pin,pin_row.pin_hash) is distinct from pin_row.pin_hash then
    raise exception 'Stored PIN recovery verification failed' using errcode='55000';
  end if;
  insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
    values(actor,p_worker,pin_row.branch_id,'pin_revealed',jsonb_build_object('mfa_aal','aal2'));
  return jsonb_build_object('worker_id',p_worker,'pin',clear_pin,'recovered_after_mfa',true);
end $$;
revoke all on function public.cashier_pin_owner_reveal(uuid) from public,anon,service_role;
grant execute on function public.cashier_pin_owner_reveal(uuid) to authenticated;

-- Price-only QA quote path: owner-attested non-registration means zero VAT for
-- quote display. This path never issues an invoice, records payment or earns
-- commission, and never fabricates a tax classification.
do $$ declare d text; old text; replacement text;
begin
  d:=pg_get_functiondef('private.quote_cashier_cart_reviewed(uuid,jsonb,text,numeric)'::regprocedure);
  old:='vehicle_id uuid;vehicle_class text;selected_class text;line_class text;vehicle_price numeric;unbound_services integer:=0;priced_lines jsonb:=''[]''::jsonb;';
  replacement:='vehicle_id uuid;vehicle_class text;selected_class text;line_class text;vehicle_price numeric;unbound_services integer:=0;priced_lines jsonb:=''[]''::jsonb;tax_off boolean:=false;registration_status text;subtotal_exact numeric:=0;discount_exact numeric:=0;tax_lines jsonb:=''[]''::jsonb;';
  if position(old in d)=0 then raise exception 'Reviewed quote declaration changed; no tax-off edit applied'; end if;
  d:=replace(d,old,replacement);
  old:='validated:=private.quote_cashier_cart(p_branch,p_items,p_discount_mode,p_discount_value);';
  replacement:=old||E'\n select s.registration_status into registration_status from private.owner_tax_registration_status s where s.branch_id=p_branch;\n tax_off:=registration_status=''not_registered'';';
  if position(old in d)=0 then raise exception 'Reviewed quote initialization changed'; end if;
  d:=replace(d,old,replacement);
  old:='if classification is null then raise exception ''Active owner-reviewed item tax classification required''using errcode=''55000'';end if;';
  replacement:='if classification is null and not tax_off then raise exception ''Active owner-reviewed item tax classification required''using errcode=''55000'';end if;';
  if position(old in d)=0 then raise exception 'Reviewed quote classification guard changed'; end if;
  d:=replace(d,old,replacement);
  old:='classifications:=classifications||jsonb_build_object(source->>''ordinal'',classification);';
  replacement:='classifications:=classifications||jsonb_build_object(source->>''ordinal'',classification);';
  -- The original function uses classifications only in its final line map.
  -- Null classification values remain null; the non-registered branch below
  -- never adds tax operands.
  if position(old in d)=0 then raise exception 'Reviewed quote classification map changed'; end if;
  old:='operands:=operands||jsonb_build_array(jsonb_build_object(';
  replacement:='if not tax_off then operands:=operands||jsonb_build_array(jsonb_build_object(';
  if position(old in d)=0 then raise exception 'Reviewed quote operand build changed'; end if;
  d:=replace(d,old,replacement);
  old:='''max_discount_percent'',100,''allow_invoice_discount'',true,''allow_stacking'',false));';
  replacement:=old||' end if;';
  if position(old in d)=0 then raise exception 'Reviewed quote operand close changed'; end if;
  d:=replace(d,old,replacement);
  old:='calculated:=private.cashier_tax_amounts_core(operands,p_discount_mode,p_discount_value);';
  replacement:=$q$
 if tax_off then
   select coalesce(sum((value->>'subtotal')::numeric),0) into subtotal_exact from jsonb_array_elements(validated->'lines');
   discount_exact:=case when p_discount_mode='percentage' then round(subtotal_exact*p_discount_value/100,2) else p_discount_value end;
   if discount_exact>subtotal_exact then raise exception 'Discount exceeds subtotal' using errcode='22023';end if;
   with base as(select value j,(value->>'ordinal')::integer ordinal,(value->>'subtotal')::numeric gross from jsonb_array_elements(validated->'lines')),
   shares as(select *,case when subtotal_exact=0 then 0 else discount_exact*100*gross/subtotal_exact end exact_cents from base),
   ranked as(select *,floor(exact_cents) whole,row_number()over(order by exact_cents-floor(exact_cents)desc,ordinal) priority,sum(floor(exact_cents))over() allocated from shares),
   final as(select *, (whole+case when priority<=discount_exact*100-allocated then 1 else 0 end)/100 line_discount from ranked)
   select jsonb_agg(j||jsonb_build_object('base_before_discount_exact',gross,'invoice_discount_exact',line_discount,
    'net_before_tax_exact',gross-line_discount,'tax_amount_exact',0,'total',gross-line_discount,
    'classification_state','not_configured_not_registered','tax_amount',0,'discount',line_discount)order by ordinal)
   into tax_lines from final;
   calculated:=jsonb_build_object('subtotal_before_discount_exact',subtotal_exact,'invoice_discount_exact',discount_exact,
    'tax_amount_exact',0,'total',subtotal_exact-discount_exact,'currency','EGP','price_basis','exclusive',
    'tax_mode','not_applicable_owner_attested_not_registered','tax_status','not_registered_quote_only',
    'tax_invoice_enabled',false,'eta_submission_enabled',false,'tax_display','VAT disabled; no VAT charged');
  else
   calculated:=private.cashier_tax_amounts_core(operands,p_discount_mode,p_discount_value);
  end if;$q$;
  if position(old in d)=0 then raise exception 'Reviewed quote calculation changed'; end if;
  d:=replace(d,old,replacement);
  old:='select value into strict row_amount from jsonb_array_elements(calculated->''lines'')where value->>''line_id''=lpad(source->>''ordinal'',10,''0'');';
  replacement:='if tax_off then select value into strict row_amount from jsonb_array_elements(tax_lines) where value->>''ordinal''=source->>''ordinal''; else select value into strict row_amount from jsonb_array_elements(calculated->''lines'')where value->>''line_id''=lpad(source->>''ordinal'',10,''0''); end if;';
  if position(old in d)=0 then raise exception 'Reviewed quote line result lookup changed'; end if;
  d:=replace(d,old,replacement);
  old:='return (calculated-''lines'')||jsonb_build_object(';
  replacement:='if tax_off then return calculated||jsonb_build_object(''kind'',''cashier_cart_reviewed_quote_v2'',''branch_id'',p_branch,''as_of'',clock_timestamp(),''lines'',outlines,''staff_configuration_complete'',validated->''staff_configuration_complete'',''commission_basis_version'',''service_before_discount_excluding_tax_v1'',''commission_requires_completed_service'',true,''discount_source'',''authorized_manual_invoice_only'',''promotion_stacking_supported'',false,''legally_verified_by_software'',false,''eta_accepted'',false,''can_issue'',false,''quote_only'',true,''earned_commission'',false,''tax_off_reason'',''owner_attested_not_registered'',''vehicle_id'',vehicle_id,''vehicle_class_code'',vehicle_class,''vehicle_pricing_ready'',unbound_services=0); end if; '||old;
  if position(old in d)=0 then raise exception 'Reviewed quote response changed'; end if;
  d:=replace(d,old,replacement);
  execute d;
end $$;

notify pgrst,'reload schema';
commit;
