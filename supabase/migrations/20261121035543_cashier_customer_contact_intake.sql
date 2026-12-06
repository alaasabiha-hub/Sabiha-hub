begin;

-- Customer-only cashier intake. This deliberately creates no Auth identity,
-- vehicle, account link, verification claim, loyalty wallet, or redemption.
create table private.cashier_customer_intake_commands (
  request_id uuid primary key,
  actor_id uuid not null references auth.users(id),
  branch_id uuid not null references public.business_branches(branch_id),
  payload jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.cashier_customer_intake_commands enable row level security;
revoke all on private.cashier_customer_intake_commands from public, anon, authenticated, service_role;
create trigger cashier_customer_intake_commands_immutable
  before update or delete on private.cashier_customer_intake_commands
  for each row execute function private.immutable_loyalty_policy();

create function private.cashier_customer_intake_notice(p_language text)
returns text language sql immutable set search_path=pg_catalog as $$
  select case p_language
    when 'ar' then 'أوافق على تسجيل اسمي ورقم هاتفي للتواصل بشأن استقبال الخدمة والفاتورة فقط. لا يشمل ذلك التسويق أو ربط حساب التطبيق أو استخدام نقاط الولاء.'
    when 'en' then 'I agree to record my name and phone number only for service reception and receipt follow-up. This does not authorize marketing, app account linking, or loyalty use.'
    else null end
$$;
revoke all on function private.cashier_customer_intake_notice(text) from public, anon, authenticated, service_role;

create function private.register_cashier_customer_profile(
  p_request uuid,
  p_branch uuid,
  p_name text,
  p_phone text,
  p_country text,
  p_consent jsonb
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  v_actor uuid;
  v_phone text;
  v_name text;
  v_name_key text;
  v_fingerprint text;
  v_payload jsonb;
  v_prior private.cashier_customer_intake_commands;
  v_profile uuid;
  v_result jsonb;
  v_notice text;
begin
  v_actor:=private.cashier_cart_actor(p_branch);
  v_phone:=private.offline_phone_key(p_phone,p_country);
  v_name:=regexp_replace(trim(coalesce(p_name,'')),'[[:space:]]+',' ','g');
  v_name_key:=lower(v_name);
  if p_request is null or p_branch is null or v_phone is null
     or length(v_name) not between 2 and 120 then
    raise exception 'Enter the customer name and a complete Egyptian phone number.' using errcode='22023';
  end if;
  if p_consent is null or jsonb_typeof(p_consent)<>'object'
     or not (p_consent ?& array['accepted','version','text','language'])
     or p_consent-array['accepted','version','text','language']<>'{}'::jsonb
     or p_consent->'accepted' is distinct from 'true'::jsonb
     or jsonb_typeof(p_consent->'version')<>'string'
     or jsonb_typeof(p_consent->'text')<>'string'
     or jsonb_typeof(p_consent->'language')<>'string'
     or p_consent->>'version'<>'cashier-contact-v1'
     or p_consent->>'language' not in ('ar','en') then
    raise exception 'Explicit customer contact consent is required.' using errcode='22023';
  end if;
  v_notice:=private.cashier_customer_intake_notice(p_consent->>'language');
  if p_consent->>'text' is distinct from v_notice then
    raise exception 'Display and accept the current customer contact notice.' using errcode='22023';
  end if;
  v_fingerprint:=encode(extensions.digest(v_phone,'sha256'),'hex');
  v_payload:=jsonb_build_object(
    'branch',p_branch,'name_key',v_name_key,'phone_fingerprint',v_fingerprint,
    'consent_version','cashier-contact-v1','consent_language',p_consent->>'language',
    'consent_hash',encode(extensions.digest(v_notice,'sha256'),'hex')
  );
  perform pg_advisory_xact_lock(hashtextextended('cashier-customer-request:'||p_request::text,0));
  select * into v_prior from private.cashier_customer_intake_commands where request_id=p_request;
  if found then
    if v_prior.actor_id<>v_actor or v_prior.branch_id<>p_branch or v_prior.payload<>v_payload then
      raise exception 'Customer intake request is immutable or unavailable.' using errcode='22023';
    end if;
    return v_prior.result;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('offline-phone:'||v_phone,0));
  if exists(select 1 from private.offline_customer_contacts c where c.phone_e164=v_phone)
     or exists(select 1 from public.customers c where private.offline_phone_key(c.phone,'EG')=v_phone) then
    raise exception 'A matching or review-required profile already exists. Search again or ask the owner to review it.' using errcode='23505';
  end if;
  if not exists(select 1 from public.business_branches b where b.branch_id=p_branch and b.is_active) then
    raise exception 'Active branch required.' using errcode='55000';
  end if;
  v_profile:=gen_random_uuid();
  insert into private.offline_customer_profiles(profile_id,full_name,name_key,created_branch_id,created_by,identity_verified)
    values(v_profile,v_name,v_name_key,p_branch,v_actor,false);
  insert into private.offline_customer_contacts(profile_id,phone_e164,country_context,verification)
    values(v_profile,v_phone,'EG','observed_unverified');
  v_result:=jsonb_build_object(
    'status','created_unverified','offline_profile_id',v_profile,
    'phone_masked','+'||repeat('*',greatest(length(v_phone)-5,1))||right(v_phone,4),
    'identity_verified',false,'automatic_account_link',false,
    'loyalty_accrual_authorized',false,'loyalty_redemption_authorized',false,
    'vehicle_created',false,'auth_user_created',false
  );
  insert into private.cashier_customer_intake_commands(request_id,actor_id,branch_id,payload,result)
    values(p_request,v_actor,p_branch,v_payload,v_result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data)
    values(v_actor::text,v_actor,'cashier_customer_contact_created','offline_customer_profile',v_profile::text,p_branch,'{}'::jsonb,
      jsonb_build_object('identity_verified',false,'consent_version','cashier-contact-v1','consent_accepted',true,'loyalty_enabled',false));
  return v_result;
end $$;
revoke all on function private.register_cashier_customer_profile(uuid,uuid,text,text,text,jsonb) from public,anon,authenticated,service_role;

create function public.register_cashier_customer_profile(
  p_request uuid,p_branch uuid,p_name text,p_phone text,p_country text,p_consent jsonb
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.register_cashier_customer_profile(p_request,p_branch,p_name,p_phone,p_country,p_consent)
$$;
revoke all on function public.register_cashier_customer_profile(uuid,uuid,text,text,text,jsonb) from public,anon;
grant execute on function public.register_cashier_customer_profile(uuid,uuid,text,text,text,jsonb) to authenticated;

commit;
