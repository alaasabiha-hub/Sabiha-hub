begin;

-- Request receipts identify the privately stored profile instead of repeating
-- a name or a brute-forceable phone hash in the command payload.
alter table private.cashier_customer_intake_commands
  add column profile_id uuid not null references private.offline_customer_profiles(profile_id);

create or replace function private.register_cashier_customer_profile(
  p_request uuid,p_branch uuid,p_name text,p_phone text,p_country text,p_consent jsonb
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  v_actor uuid; v_phone text; v_name text; v_name_key text;
  v_payload jsonb; v_prior private.cashier_customer_intake_commands;
  v_profile uuid; v_result jsonb; v_notice text;
begin
  v_actor:=private.cashier_cart_actor(p_branch);
  v_phone:=private.offline_phone_key(p_phone,p_country);
  v_name:=regexp_replace(trim(coalesce(p_name,'')),'[[:space:]]+',' ','g');
  v_name_key:=lower(v_name);
  if p_request is null or p_branch is null or v_phone is null or length(v_name) not between 2 and 120 then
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
  v_payload:=jsonb_build_object(
    'branch',p_branch,'consent_version','cashier-contact-v1',
    'consent_language',p_consent->>'language',
    'consent_hash',encode(extensions.digest(v_notice,'sha256'),'hex')
  );
  perform pg_advisory_xact_lock(hashtextextended('cashier-customer-request:'||p_request::text,0));
  select * into v_prior from private.cashier_customer_intake_commands where request_id=p_request;
  if found then
    if v_prior.actor_id<>v_actor or v_prior.branch_id<>p_branch or v_prior.payload<>v_payload
       or not exists(
         select 1 from private.offline_customer_profiles profile
         join private.offline_customer_contacts contact using(profile_id)
         where profile.profile_id=v_prior.profile_id and profile.created_branch_id=p_branch
           and profile.full_name=v_name and contact.phone_e164=v_phone
       ) then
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
  insert into private.cashier_customer_intake_commands(request_id,actor_id,branch_id,profile_id,payload,result)
    values(p_request,v_actor,p_branch,v_profile,v_payload,v_result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data)
    values(v_actor::text,v_actor,'cashier_customer_contact_created','offline_customer_profile',v_profile::text,p_branch,'{}'::jsonb,
      jsonb_build_object('identity_verified',false,'consent_version','cashier-contact-v1','consent_accepted',true,'loyalty_enabled',false));
  return v_result;
end $$;
revoke all on function private.register_cashier_customer_profile(uuid,uuid,text,text,text,jsonb)
  from public,anon,authenticated,service_role;

commit;
