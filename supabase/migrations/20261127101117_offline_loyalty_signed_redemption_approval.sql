begin;

-- A phone number only identifies an operational record.  It never grants
-- authority to spend the balance.  The cashier records an in-person identity
-- check and the customer's exact, invoice-specific signature; a different
-- owner-authorized approver then accepts the one-use redemption.
create table private.mixed_points_signed_consents (
  request_id uuid primary key,
  reservation_id uuid not null unique references private.mixed_points_reservations(request_id),
  branch_id uuid not null references public.business_branches(branch_id),
  cashier_id uuid not null references auth.users(id),
  cashier_session_id uuid not null,
  cashier_name text not null,
  policy_id uuid not null references private.mixed_points_verbal_policy_versions(request_id),
  identity_method text not null check(identity_method in (
    'original_service_document_and_vehicle','in_person_identity_and_registered_vehicle')),
  identity_invoice text not null references private.cashier_invoice_postings(invoice_id),
  evidence_note text not null check(length(trim(evidence_note)) between 10 and 500),
  language text not null check(language in('ar','en')),
  fingerprint text not null check(fingerprint ~ '^[0-9a-f]{64}$'),
  notice text not null,
  points bigint not null check(points > 0),
  discount_egp numeric(14,2) not null check(discount_egp >= 0),
  final_total_egp numeric(14,2) not null check(final_total_egp >= 0),
  signature_png bytea not null check(octet_length(signature_png) between 128 and 262144),
  signature_sha256 text not null check(signature_sha256 ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default clock_timestamp()
);

create table private.mixed_points_redemption_approvals (
  request_id uuid primary key,
  consent_id uuid not null unique references private.mixed_points_signed_consents(request_id),
  reservation_id uuid not null unique references private.mixed_points_reservations(request_id),
  branch_id uuid not null references public.business_branches(branch_id),
  cashier_id uuid not null references auth.users(id),
  approver_id uuid not null references auth.users(id),
  approver_worker_id uuid references private.operational_workers(worker_id),
  approval_method text not null check(approval_method in('owner_session','authorized_manager_pin')),
  approver_session_id uuid,
  approved_at timestamptz not null default clock_timestamp(),
  consumed_invoice_id text references private.cashier_invoice_postings(invoice_id),
  consumed_at timestamptz,
  check(approver_id <> cashier_id),
  check((consumed_invoice_id is null) = (consumed_at is null)),
  check((approval_method='authorized_manager_pin') = (approver_worker_id is not null))
);

alter table private.mixed_points_signed_consents enable row level security;
alter table private.mixed_points_redemption_approvals enable row level security;
revoke all on private.mixed_points_signed_consents,private.mixed_points_redemption_approvals
  from public,anon,authenticated,service_role;

-- Signed evidence is append-only. The approval may transition exactly once
-- from unconsumed to consumed, and only for the invoice binding created by
-- the existing issue-authorized reservation trigger.
create function private.guard_mixed_points_signed_consent_immutable()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  raise exception 'Customer signed consent is immutable' using errcode='55000';
end$$;
create trigger mixed_points_signed_consent_immutable
before update or delete on private.mixed_points_signed_consents
for each row execute function private.guard_mixed_points_signed_consent_immutable();

create function private.guard_mixed_points_redemption_approval_consume_once()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if tg_op='DELETE' then
    raise exception 'Redemption approvals are immutable' using errcode='55000';
  end if;
  if old.consumed_at is not null or old.consumed_invoice_id is not null
     or new.consumed_at is null or new.consumed_invoice_id is null
     or (to_jsonb(new)-array['consumed_invoice_id','consumed_at'])
        is distinct from (to_jsonb(old)-array['consumed_invoice_id','consumed_at'])
     or not exists(select 1 from private.mixed_points_invoice_bindings b
       where b.invoice_id=new.consumed_invoice_id and b.reservation_id=new.reservation_id) then
    raise exception 'Approval can only be consumed once by its exact invoice' using errcode='55000';
  end if;
  return new;
end$$;
create trigger mixed_points_redemption_approval_consume_once
before update or delete on private.mixed_points_redemption_approvals
for each row execute function private.guard_mixed_points_redemption_approval_consume_once();

-- Extend only the owner-managed permission allowlists.  Neither the Manager
-- role nor a PIN by itself grants this capability.
do $$ declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.staff_admin_apply(uuid,text,jsonb)'::regprocedure);
  old_fragment:=$old$x.key not in ('booking_management','cashier','cancel','financial_reports','inventory','invoice_discount','manage_expenses','manager_discount_approval','refunds','vip_reception') or jsonb_typeof(x.value)<>'boolean'$old$;
  new_fragment:=$new$x.key not in ('booking_management','cashier','cancel','financial_reports','inventory','invoice_discount','loyalty_redemption_approval','manage_expenses','manager_discount_approval','refunds','vip_reception') or jsonb_typeof(x.value)<>'boolean'$new$;
  if position(old_fragment in d)=0 then raise exception 'Staff permission allowlist changed; review loyalty approver permission'; end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.get_my_staff_dashboard()'::regprocedure);
  old_fragment:=$old$'manager_discount_approval', coalesce((profile.permissions->>'manager_discount_approval')::boolean,false),$old$;
  new_fragment:=$new$'manager_discount_approval', coalesce((profile.permissions->>'manager_discount_approval')::boolean,false),
        'loyalty_redemption_approval', coalesce((profile.permissions->>'loyalty_redemption_approval')::boolean,false),$new$;
  if position(old_fragment in d)=0 then raise exception 'Employee dashboard permission projection changed; review loyalty approver permission'; end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.get_staff_operations()'::regprocedure);
  old_fragment:=$old$'manager_discount_approval',coalesce((v_permissions->>'manager_discount_approval')::boolean,false)),$old$;
  new_fragment:=$new$'manager_discount_approval',coalesce((v_permissions->>'manager_discount_approval')::boolean,false),
      'loyalty_redemption_approval',coalesce((v_permissions->>'loyalty_redemption_approval')::boolean,false)),$new$;
  if position(old_fragment in d)=0 then raise exception 'Staff operations permission projection changed; review loyalty approver permission'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

alter table private.cashier_worker_pins
  drop constraint if exists cashier_worker_pins_permissions_check;
alter table private.cashier_worker_pins
  add constraint cashier_worker_pins_permissions_check check(
    jsonb_typeof(permissions)='object'
    and (permissions->'cashier'='true'::jsonb
      or permissions->'manager_discount_approval'='true'::jsonb
      or permissions->'loyalty_redemption_approval'='true'::jsonb)
    and (not (permissions?'cashier') or jsonb_typeof(permissions->'cashier')='boolean')
    and (not (permissions?'manager_discount_approval') or jsonb_typeof(permissions->'manager_discount_approval')='boolean')
    and (not (permissions?'loyalty_redemption_approval') or jsonb_typeof(permissions->'loyalty_redemption_approval')='boolean')
  );

do $$ declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb)'::regprocedure);
  old_fragment:=$old$'manager_discount_approval','max_discount_percent','max_discount_amount')$old$;
  new_fragment:=$new$'manager_discount_approval','loyalty_redemption_approval','max_discount_percent','max_discount_amount')$new$;
  if position(old_fragment in d)=0 then raise exception 'PIN permission allowlist changed; review loyalty approval PIN'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$'cancel','price_edit','inventory','shift_close','manager_discount_approval') and jsonb_typeof(value)<>'boolean'$old$;
  new_fragment:=$new$'cancel','price_edit','inventory','shift_close','manager_discount_approval','loyalty_redemption_approval') and jsonb_typeof(value)<>'boolean'$new$;
  if position(old_fragment in d)=0 then raise exception 'PIN permission type check changed; review loyalty approval PIN'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$or (allowed->>'cashier'<>'true' and allowed->>'manager_discount_approval'<>'true')
      or (allowed->>'manager_discount_approval'='true' and not exists(
      select 1 from private.operational_workers ow join public.staff_profiles sp on sp.user_id=ow.linked_auth_user_id
      where ow.worker_id=w.worker_id and ow.branch_id=w.branch_id and ow.is_active and sp.is_active
        and sp.role in ('employee','manager') and sp.permissions->>'manager_discount_approval'='true'
        and exists(select 1 from public.staff_branch_access a where a.user_id=sp.user_id and a.branch_id=w.branch_id)
    ))$old$;
  new_fragment:=$new$or (allowed->>'cashier'<>'true' and allowed->>'manager_discount_approval'<>'true' and allowed->>'loyalty_redemption_approval'<>'true')
      or (allowed->>'manager_discount_approval'='true' and not exists(
      select 1 from private.operational_workers ow join public.staff_profiles sp on sp.user_id=ow.linked_auth_user_id
      where ow.worker_id=w.worker_id and ow.branch_id=w.branch_id and ow.is_active and sp.is_active
        and sp.role in ('employee','manager') and sp.permissions->>'manager_discount_approval'='true'
        and exists(select 1 from public.staff_branch_access a where a.user_id=sp.user_id and a.branch_id=w.branch_id)
    ))
      or (allowed->>'loyalty_redemption_approval'='true' and not exists(
      select 1 from private.operational_workers ow join public.staff_profiles sp on sp.user_id=ow.linked_auth_user_id
      where ow.worker_id=w.worker_id and ow.branch_id=w.branch_id and ow.is_active and sp.is_active
        and sp.role='manager' and sp.permissions->>'loyalty_redemption_approval'='true'
        and exists(select 1 from public.staff_branch_access a where a.user_id=sp.user_id and a.branch_id=w.branch_id)
    ))$new$;
  if position(old_fragment in d)=0 then raise exception 'Approval-only PIN guard changed; review loyalty approval PIN'; end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$or (key='cashier' and jsonb_typeof(value)<>'boolean')$old$;
  new_fragment:=$new$or (key in('cashier','loyalty_redemption_approval') and jsonb_typeof(value)<>'boolean')$new$;
  if position(old_fragment in d)=0 then raise exception 'PIN boolean type guard changed; review loyalty approval PIN'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

-- The exact signature and terms are collected by the cashier, while the PIN
-- verifier below belongs to another owner-authorized worker on this branch.
create function private.mixed_points_signed_notice(p_language text,p_terms jsonb)returns text
language sql immutable set search_path=pg_catalog as $$
  select case p_language when 'ar' then
    'أوافق على استبدال '||(p_terms->>'points')||' نقطة بخصم '||(p_terms->>'payable_discount')||
    ' جنيه. المبلغ النهائي لهذه الفاتورة هو '||(p_terms->>'amount_due')||
    ' جنيه. أفهم أن رقم الهاتف أو التوقيع وحده لا يثبت ملكية الرصيد، وأن الاستبدال لا يتم إلا بعد اعتماد مستقل، وهذا الإذن لهذه العملية فقط ولا يؤكد التحصيل.'
  when 'en' then
    'I agree to redeem '||(p_terms->>'points')||' points for a discount of '||(p_terms->>'payable_discount')||
    ' EGP. The final amount on this invoice is '||(p_terms->>'amount_due')||
    ' EGP. I understand that a phone number or signature alone does not prove balance ownership; redemption requires independent approval, applies to this transaction only, and does not confirm collection.'
  end
$$;

create or replace function private.reserve_cashier_mixed_points(p_request uuid,p_branch uuid,p_intent uuid,p_earning_policy uuid,p_points bigint)returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$declare x jsonb;begin
  perform private.require_cashier_points_enabled(p_branch);
  x:=private.reserve_mixed_points(p_request,p_branch,p_intent,p_earning_policy,p_points);
  return x||jsonb_build_object(
    'signed_notice_ar',private.mixed_points_signed_notice('ar',private.mixed_loyalty_customer_terms(x->'quote')),
    'signed_notice_en',private.mixed_points_signed_notice('en',private.mixed_loyalty_customer_terms(x->'quote')),
    'phone_is_identity_proof',false,'signature_is_ownership_proof',false,
    'approval_method','customer_signed_and_independent_manager_approval');
end$$;

create or replace function public.reserve_cashier_mixed_points(p_request uuid,p_branch uuid,p_intent uuid,p_earning_policy uuid,p_points bigint)returns jsonb
language sql security invoker set search_path=pg_catalog as $$select private.reserve_cashier_mixed_points(p_request,p_branch,p_intent,p_earning_policy,p_points)$$;

revoke all on function private.reserve_cashier_mixed_points(uuid,uuid,uuid,uuid,bigint),public.reserve_cashier_mixed_points(uuid,uuid,uuid,uuid,bigint) from public,anon,authenticated,service_role;
grant execute on function public.reserve_cashier_mixed_points(uuid,uuid,uuid,uuid,bigint) to authenticated;

create function private.submit_cashier_mixed_points_signed_consent(
  p_request uuid,p_branch uuid,p_reservation uuid,p_fingerprint text,
  p_identity_method text,p_identity_invoice text,p_evidence_note text,
  p_language text,p_notice text,p_customer_accepts boolean,p_signature_base64 text
)returns jsonb language plpgsql security definer set search_path=pg_catalog set lock_timeout='20s' as $$
declare actor uuid;r private.mixed_points_reservations;i private.cashier_loyalty_draft_intents;
  b private.cashier_draft_subjects;old private.mixed_points_signed_consents;policy uuid;
  cashier_pin jsonb;name text;signature bytea;terms jsonb;discount numeric;total numeric;
begin
  actor:=private.cashier_cart_actor(p_branch);
  if p_request is null or p_customer_accepts is distinct from true or p_language not in('ar','en')
     or p_identity_method not in('original_service_document_and_vehicle','in_person_identity_and_registered_vehicle')
     or p_identity_invoice is null or length(trim(coalesce(p_evidence_note,''))) not between 10 and 500
     or p_fingerprint !~ '^[0-9a-f]{64}$' or p_signature_base64 is null
     or length(p_signature_base64)>350000 then raise exception 'Signed customer consent and in-person identity review required' using errcode='22023'; end if;
  begin signature:=decode(p_signature_base64,'base64'); exception when others then raise exception 'Signature encoding is invalid' using errcode='22023'; end;
  if octet_length(signature) not between 128 and 262144 or encode(substring(signature from 1 for 8),'hex')<>'89504e470d0a1a0a' then
    raise exception 'A bounded PNG customer signature is required' using errcode='22023'; end if;
  select * into r from private.mixed_points_reservations where request_id=p_reservation and actor_id=actor;
  if not found or r.fingerprint<>p_fingerprint or not private.mixed_points_hold_live(p_reservation) then raise exception 'Current exact reservation required' using errcode='40001'; end if;
  select * into strict i from private.cashier_loyalty_draft_intents where request_id=r.intent_id and branch_id=p_branch;
  select * into strict b from private.cashier_draft_subjects where draft_id=i.draft_id and actor_id=actor and branch_id=p_branch;
  if b.subject_kind<>'offline_profile' then raise exception 'Use the authenticated customer consent flow' using errcode='42501'; end if;
  if (private.get_cashier_loyalty_draft_intent(p_branch,i.request_id))->>'state' is distinct from 'current' then raise exception 'Review current draft before redemption consent' using errcode='40001'; end if;
  if not exists(select 1 from private.mixed_points_earned_lots l where l.wallet_id=r.wallet_id and l.invoice_id=p_identity_invoice) then
    raise exception 'The independent source invoice must belong to this exact offline profile balance' using errcode='42501'; end if;
  if not exists(select 1 from private.mixed_points_verbal_policy_current c join private.mixed_points_verbal_policy_versions v on v.request_id=c.version_id where c.branch_id=p_branch and v.allowed) then
    raise exception 'Owner has not enabled supervised offline redemption policy' using errcode='42501'; end if;
  if p_notice is distinct from private.mixed_points_signed_notice(p_language,private.mixed_loyalty_customer_terms(r.quote)) then raise exception 'Exact points and amount must be shown before signature' using errcode='40001'; end if;
  terms:=private.mixed_loyalty_customer_terms(r.quote);
  discount:=coalesce((r.quote->>'loyalty_payable_reduction')::numeric,0);
  total:=coalesce((r.quote->>'total')::numeric,0);
  perform pg_advisory_xact_lock(hashtextextended('mixed-points-signed-consent:'||p_request,0));
  select * into old from private.mixed_points_signed_consents where request_id=p_request;
  if found then
    if old.reservation_id<>p_reservation or old.branch_id<>p_branch or old.cashier_id<>actor or old.fingerprint<>p_fingerprint
       or old.identity_method<>p_identity_method or old.identity_invoice<>p_identity_invoice or old.evidence_note<>trim(p_evidence_note)
       or old.language<>p_language or old.notice<>p_notice or old.points<>r.points or old.discount_egp<>discount or old.final_total_egp<>total
       or old.signature_sha256<>encode(extensions.digest(signature,'sha256'),'hex') then raise exception 'Immutable signed consent retry mismatch' using errcode='22023'; end if;
    return jsonb_build_object('consent_id',old.request_id,'signed',true,'awaiting_independent_approval',not exists(select 1 from private.mixed_points_redemption_approvals a where a.consent_id=old.request_id),'payment_confirmed',false);
  end if;
  cashier_pin:=private.require_cashier_pin_session(p_branch);
  if cashier_pin is null then raise exception 'Active cashier PIN session is required to record consent' using errcode='42501'; end if;
  select full_name into strict name from public.staff_profiles where user_id=actor and is_active;
  select c.version_id into policy from private.mixed_points_verbal_policy_current c join private.mixed_points_verbal_policy_versions v on v.request_id=c.version_id where c.branch_id=p_branch and v.allowed for share of c;
  if policy is null then raise exception 'Current supervised redemption policy required' using errcode='42501'; end if;
  insert into private.mixed_points_signed_consents(request_id,reservation_id,branch_id,cashier_id,cashier_session_id,cashier_name,policy_id,identity_method,identity_invoice,evidence_note,language,fingerprint,notice,points,discount_egp,final_total_egp,signature_png,signature_sha256)
  values(p_request,p_reservation,p_branch,actor,(auth.jwt()->>'session_id')::uuid,name,policy,p_identity_method,p_identity_invoice,trim(p_evidence_note),p_language,p_fingerprint,p_notice,r.points,discount,total,signature,encode(extensions.digest(signature,'sha256'),'hex'));
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
  values(name,actor,'offline_loyalty_customer_signed_consent','mixed_points_reservation',p_reservation::text,p_branch,
    jsonb_build_object('consent_id',p_request,'cashier_name',name,'identity_method',p_identity_method,'source_invoice',p_identity_invoice,
      'points',r.points,'discount_egp',discount,'final_total_egp',total,'signature_sha256',encode(extensions.digest(signature,'sha256'),'hex'),
      'one_time',true,'phone_is_identity_proof',false,'signature_is_ownership_proof',false,'payment_confirmed',false));
  return jsonb_build_object('consent_id',p_request,'signed',true,'awaiting_independent_approval',true,'payment_confirmed',false);
end$$;

create function public.submit_cashier_mixed_points_signed_consent(
  p_request uuid,p_branch uuid,p_reservation uuid,p_fingerprint text,
  p_identity_method text,p_identity_invoice text,p_evidence_note text,
  p_language text,p_notice text,p_customer_accepts boolean,p_signature_base64 text
)returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.submit_cashier_mixed_points_signed_consent(p_request,p_branch,p_reservation,p_fingerprint,p_identity_method,p_identity_invoice,p_evidence_note,p_language,p_notice,p_customer_accepts,p_signature_base64)
$$;

create function private.cashier_pin_loyalty_approval_roster(p_branch uuid)returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$begin
  perform private.cashier_cart_actor(p_branch);
  return (select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name) order by w.full_name),'[]'::jsonb)
    from private.cashier_worker_pins p join private.operational_workers w using(worker_id)
    join public.staff_profiles s on s.user_id=w.linked_auth_user_id
    join public.staff_branch_access a on a.user_id=s.user_id and a.branch_id=p_branch
    where p.branch_id=p_branch and p.is_active and w.is_active and s.is_active and s.role in('employee','manager')
      and p.permissions->'loyalty_redemption_approval'='true'::jsonb
      and s.permissions->>'loyalty_redemption_approval'='true'
      and private.can_access_branch(p_branch) and coalesce(p.locked_until,'-infinity')<clock_timestamp());
end$$;
create function public.cashier_pin_loyalty_approval_roster(p_branch uuid)returns jsonb
language sql security invoker set search_path=pg_catalog as $$select private.cashier_pin_loyalty_approval_roster(p_branch)$$;

-- Server-only manager PIN approval.  It verifies a second operational worker,
-- explicit profile + PIN authority, active branch membership and separate PIN
-- attempt throttling before creating the immutable approval.
create function private.cashier_pin_issue_loyalty_redemption_approval(
  p_actor uuid,p_cashier_session_token text,p_request uuid,p_consent uuid,
  p_manager_worker uuid,p_manager_pin text,p_branch uuid
)returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare c private.mixed_points_signed_consents; r private.mixed_points_reservations;
  cashier_session private.cashier_pin_sessions; manager_pin private.cashier_worker_pins;
  manager private.operational_workers; prior private.mixed_points_redemption_approvals; cashier_name text;
begin
  if p_actor is null or p_request is null or p_consent is null or p_manager_worker is null or p_branch is null or p_manager_pin !~ '^[0-9]{6}$'
     or length(coalesce(p_cashier_session_token,'')) not between 40 and 200 then raise exception 'Exact independent approval request required' using errcode='22023'; end if;
  select * into cashier_session from private.cashier_pin_sessions s where s.token_hash=encode(extensions.digest(p_cashier_session_token,'sha256'),'hex')
    and s.auth_user_id=p_actor and s.branch_id=p_branch and s.revoked_at is null and s.expires_at>clock_timestamp()
    and s.permissions->'cashier'='true'::jsonb;
  if not found or not exists(select 1 from private.cashier_terminals t where t.auth_user_id=p_actor and t.branch_id=p_branch and t.is_active and t.revoked_at is null) then raise exception 'Active paired cashier session required' using errcode='42501'; end if;
  select full_name into cashier_name from private.operational_workers where worker_id=cashier_session.worker_id;
  select * into c from private.mixed_points_signed_consents where request_id=p_consent and branch_id=p_branch;
  select * into r from private.mixed_points_reservations where request_id=c.reservation_id;
  if c.request_id is null or r.request_id<>c.reservation_id or c.cashier_id<>p_actor or r.actor_id<>p_actor or r.fingerprint<>c.fingerprint or not private.mixed_points_hold_live(r.request_id)
    or c.points<>r.points or c.discount_egp<>coalesce((r.quote->>'loyalty_payable_reduction')::numeric,0) or c.final_total_egp<>coalesce((r.quote->>'total')::numeric,0)
    or c.notice is distinct from private.mixed_points_signed_notice(c.language,private.mixed_loyalty_customer_terms(r.quote)) then raise exception 'Current exact customer-signed consent required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('mixed-points-redemption-approval:'||p_request,0));
  select * into prior from private.mixed_points_redemption_approvals where request_id=p_request;
  if found then
    if prior.consent_id<>p_consent or prior.cashier_id<>p_actor or prior.approver_worker_id<>p_manager_worker or prior.branch_id<>p_branch then raise exception 'Immutable approval retry mismatch' using errcode='22023'; end if;
    return jsonb_build_object('ok',true,'approval_id',prior.request_id,'consent_id',prior.consent_id,'one_time',prior.consumed_at is null,'already_approved',true);
  end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-pin:'||p_manager_worker::text,0));
  select * into manager_pin from private.cashier_worker_pins where worker_id=p_manager_worker and branch_id=p_branch for update;
  select * into manager from private.operational_workers where worker_id=p_manager_worker and branch_id=p_branch and is_active;
  if not found or manager_pin.worker_id is null or not manager_pin.is_active or manager_pin.permissions->'loyalty_redemption_approval'<>'true'::jsonb
    or not exists(select 1 from public.staff_profiles s join public.staff_branch_access a on a.user_id=s.user_id and a.branch_id=p_branch
      where s.user_id=manager.linked_auth_user_id and s.is_active and s.role='manager' and s.permissions->>'loyalty_redemption_approval'='true') then
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
      values(coalesce(cashier_name,'Cashier'),p_actor,'offline_loyalty_approval_denied','mixed_points_reservation',c.reservation_id::text,p_branch,
        jsonb_build_object('reason','approver_not_authorized','requested_worker_id',p_manager_worker,'consent_id',p_consent));
    return jsonb_build_object('ok',false,'code','approver_not_authorized'); end if;
  if manager.worker_id=cashier_session.worker_id or manager.linked_auth_user_id=p_actor then
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
      values(coalesce(cashier_name,'Cashier'),p_actor,'offline_loyalty_approval_denied','mixed_points_reservation',c.reservation_id::text,p_branch,
        jsonb_build_object('reason','cashier_cannot_approve_own_operation','requested_worker_id',p_manager_worker,'consent_id',p_consent));
    return jsonb_build_object('ok',false,'code','cashier_cannot_approve_own_operation'); end if;
  if manager_pin.locked_until>clock_timestamp() then
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
      values(coalesce(cashier_name,'Cashier'),p_actor,'offline_loyalty_approval_denied','mixed_points_reservation',c.reservation_id::text,p_branch,
        jsonb_build_object('reason','manager_pin_locked','requested_worker_id',p_manager_worker,'consent_id',p_consent));
    return jsonb_build_object('ok',false,'locked',true); end if;
  if extensions.crypt(p_manager_pin,manager_pin.pin_hash)<>manager_pin.pin_hash then
    update private.cashier_worker_pins set failed_attempts=least(5,failed_attempts+1),locked_until=case when failed_attempts+1>=5 then clock_timestamp()+interval '15 minutes' else null end,updated_at=clock_timestamp() where worker_id=p_manager_worker;
    insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details) values(p_actor,p_manager_worker,p_branch,
      case when manager_pin.failed_attempts+1>=5 then 'pin_locked' else 'pin_failed' end,jsonb_build_object('purpose','loyalty_redemption_approval'));
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
      values(coalesce(cashier_name,'Cashier'),p_actor,'offline_loyalty_approval_denied','mixed_points_reservation',c.reservation_id::text,p_branch,
        jsonb_build_object('reason',case when manager_pin.failed_attempts+1>=5 then 'manager_pin_locked' else 'manager_pin_invalid' end,
          'requested_worker_id',p_manager_worker,'consent_id',p_consent));
    return jsonb_build_object('ok',false,'locked',manager_pin.failed_attempts+1>=5);
  end if;
  update private.cashier_worker_pins set failed_attempts=0,locked_until=null,updated_at=clock_timestamp() where worker_id=p_manager_worker;
  insert into private.mixed_points_redemption_approvals(request_id,consent_id,reservation_id,branch_id,cashier_id,approver_id,approver_worker_id,approval_method)
    values(p_request,p_consent,c.reservation_id,p_branch,p_actor,manager.linked_auth_user_id,p_manager_worker,'authorized_manager_pin');
  insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details) values(p_actor,p_manager_worker,p_branch,'pin_login',jsonb_build_object('purpose','loyalty_redemption_approval','consent_id',p_consent));
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
    values(manager.full_name,manager.linked_auth_user_id,'offline_loyalty_independent_approval','mixed_points_reservation',c.reservation_id::text,p_branch,
      jsonb_build_object('approval_id',p_request,'consent_id',p_consent,'cashier_id',p_actor,'approver_worker_id',p_manager_worker,'points',c.points,'discount_egp',c.discount_egp,'final_total_egp',c.final_total_egp,'one_time',true,'payment_confirmed',false));
  return jsonb_build_object('ok',true,'approval_id',p_request,'consent_id',p_consent,'one_time',true,'payment_confirmed',false);
end$$;

create function public.approve_cashier_mixed_points_redemption(p_actor uuid,p_cashier_session_token text,p_request uuid,p_consent uuid,p_manager_worker uuid,p_manager_pin text,p_branch uuid)
returns jsonb language sql security definer set search_path=pg_catalog as $$
 select private.cashier_pin_issue_loyalty_redemption_approval(p_actor,p_cashier_session_token,p_request,p_consent,p_manager_worker,p_manager_pin,p_branch)
$$;

-- Block the former cashier-attested consent API for offline wallets.  App users
-- retain their authenticated customer-consent path unchanged.
do $$ declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.attest_mixed_points_verbal_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean)'::regprocedure);
  old_fragment:=$old$select *into strict i from private.cashier_loyalty_draft_intents where request_id=r.intent_id and branch_id=p_branch;$old$;
  new_fragment:=$new$select *into strict i from private.cashier_loyalty_draft_intents where request_id=r.intent_id and branch_id=p_branch;
 if exists(select 1 from private.cashier_draft_subjects where draft_id=i.draft_id and subject_kind='offline_profile') then
   raise exception 'Offline reward redemption requires customer signature and a separate authorized manager approval' using errcode='42501';
 end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Legacy verbal consent changed; block offline self-approval'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

-- Bind issuance to the signed consent and a different approver.  Old cashier
-- attestations are never accepted for offline profiles after this migration.
create or replace function private.lock_mixed_points_consent(p_reservation uuid,p_consent uuid)returns void
language plpgsql security definer set search_path=pg_catalog set lock_timeout='20s' as $$
declare signed private.mixed_points_signed_consents;r private.mixed_points_reservations;i private.cashier_loyalty_draft_intents;
  approval private.mixed_points_redemption_approvals;old_consent private.mixed_points_verbal_consents;
begin
  select * into signed from private.mixed_points_signed_consents where request_id=p_consent;
  if found then
    select * into r from private.mixed_points_reservations where request_id=p_reservation;
    if not found or signed.reservation_id<>p_reservation or r.actor_id<>auth.uid() or signed.cashier_id<>auth.uid() or signed.branch_id is null then raise exception 'Exact signed reservation required' using errcode='42501'; end if;
    select * into strict i from private.cashier_loyalty_draft_intents where request_id=r.intent_id;
    if i.branch_id<>signed.branch_id or private.cashier_cart_actor(i.branch_id)<>signed.cashier_id or signed.cashier_session_id is distinct from(auth.jwt()->>'session_id')::uuid then raise exception 'Original cashier session required to finish the same redemption' using errcode='42501'; end if;
    perform 1 from auth.sessions where id=signed.cashier_session_id and user_id=signed.cashier_id and(not_after is null or not_after>clock_timestamp()) for share;
    if not found then raise exception 'Cashier session expired' using errcode='42501'; end if;
    if not private.mixed_points_hold_live(p_reservation) or signed.fingerprint<>r.fingerprint or signed.points<>r.points
      or signed.discount_egp<>coalesce((r.quote->>'loyalty_payable_reduction')::numeric,0) or signed.final_total_egp<>coalesce((r.quote->>'total')::numeric,0)
      or signed.notice is distinct from private.mixed_points_signed_notice(signed.language,private.mixed_loyalty_customer_terms(r.quote)) then raise exception 'Exact current signed points and amount are required' using errcode='42501'; end if;
    if not exists(select 1 from private.mixed_points_verbal_policy_current x join private.mixed_points_verbal_policy_versions p on p.request_id=x.version_id where x.branch_id=i.branch_id and x.version_id=signed.policy_id and p.allowed) then raise exception 'Current owner redemption permission required' using errcode='42501'; end if;
    select * into approval from private.mixed_points_redemption_approvals where consent_id=p_consent and reservation_id=p_reservation and branch_id=i.branch_id and cashier_id=signed.cashier_id and approver_id<>signed.cashier_id;
    if not found or approval.consumed_invoice_id is not null then raise exception 'Independent one-use owner or manager approval required' using errcode='42501'; end if;
    if approval.approval_method<>'authorized_manager_pin' or not exists(
      select 1 from private.operational_workers ow
      join public.staff_profiles sp on sp.user_id=ow.linked_auth_user_id
      join public.staff_branch_access ba on ba.user_id=sp.user_id and ba.branch_id=i.branch_id
      join private.cashier_worker_pins cp on cp.worker_id=ow.worker_id and cp.branch_id=i.branch_id
      where ow.worker_id=approval.approver_worker_id and ow.linked_auth_user_id=approval.approver_id
        and ow.is_active and sp.is_active and sp.role='manager'
        and sp.permissions->>'loyalty_redemption_approval'='true'
        and cp.is_active and cp.permissions->'loyalty_redemption_approval'='true'::jsonb
        and coalesce(cp.locked_until,'-infinity')<clock_timestamp()
    ) then raise exception 'Approving manager authority has changed; request a fresh approval' using errcode='42501'; end if;
    return;
  end if;
  select * into r from private.mixed_points_reservations where request_id=p_reservation;
  if found then select * into i from private.cashier_loyalty_draft_intents where request_id=r.intent_id;
    if exists(select 1 from private.cashier_draft_subjects where draft_id=i.draft_id and subject_kind='offline_profile') then
      raise exception 'Offline redemption cannot use cashier self-approval' using errcode='42501'; end if;
  end if;
  select * into old_consent from private.mixed_points_verbal_consents where request_id=p_consent;
  if found then raise exception 'Cashier-attested consent is retired for redemption' using errcode='42501'; end if;
  perform private.lock_mixed_points_customer_consent(p_reservation,p_consent);
end$$;

create or replace function private.guard_mixed_points_consent_reference()returns trigger language plpgsql security definer set search_path=pg_catalog as $$begin
  if not exists(select 1 from private.mixed_points_reservation_consents where request_id=new.consent_id and reservation_id=new.reservation_id)
    and not exists(select 1 from private.mixed_points_signed_consents where request_id=new.consent_id and reservation_id=new.reservation_id and cashier_id=new.actor_id)
    and not exists(select 1 from private.mixed_points_verbal_consents where request_id=new.consent_id and reservation_id=new.reservation_id and actor_id=new.actor_id) then
    raise exception 'Exact audited financial consent required' using errcode='42501'; end if;
  return new;
end$$;

create function private.consume_mixed_points_redemption_approval()returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare approval_row private.mixed_points_redemption_approvals;s private.mixed_points_signed_consents;
begin
  select a.* into approval_row from private.mixed_points_redemption_approvals a join private.mixed_points_issue_authorizations i on i.consent_id=a.consent_id and i.reservation_id=a.reservation_id where a.reservation_id=new.reservation_id;
  if not found then return new; end if;
  select * into strict s from private.mixed_points_signed_consents where request_id=approval_row.consent_id;
  if approval_row.consumed_at is not null or s.branch_id is distinct from (select branch_id from private.cashier_loyalty_draft_intents where request_id=(select intent_id from private.mixed_points_reservations where request_id=new.reservation_id)) then
    raise exception 'Approval is already consumed or branch mismatched' using errcode='55000'; end if;
  update private.mixed_points_redemption_approvals set consumed_invoice_id=new.invoice_id,consumed_at=clock_timestamp() where request_id=approval_row.request_id and consumed_at is null;
  if not found then raise exception 'Single-use approval was already consumed' using errcode='55000'; end if;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
    values(s.cashier_name,s.cashier_id,'offline_loyalty_signed_redemption_issued','business_invoices',new.invoice_id,s.branch_id,
      jsonb_build_object('consent_id',s.request_id,'approval_id',approval_row.request_id,'approver_id',approval_row.approver_id,'approver_worker_id',approval_row.approver_worker_id,'approval_method',approval_row.approval_method,
        'points',s.points,'discount_egp',s.discount_egp,'final_total_egp',s.final_total_egp,'customer_signature_sha256',s.signature_sha256,'reservation_id',s.reservation_id,'cashier_id',s.cashier_id));
  return new;
end$$;
create trigger consume_mixed_points_redemption_approval after insert on private.mixed_points_invoice_bindings for each row execute function private.consume_mixed_points_redemption_approval();

revoke all on function private.submit_cashier_mixed_points_signed_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean,text),public.submit_cashier_mixed_points_signed_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean,text),private.mixed_points_signed_notice(text,jsonb),private.cashier_pin_loyalty_approval_roster(uuid),public.cashier_pin_loyalty_approval_roster(uuid),private.cashier_pin_issue_loyalty_redemption_approval(uuid,text,uuid,uuid,uuid,text,uuid),public.approve_cashier_mixed_points_redemption(uuid,text,uuid,uuid,uuid,text,uuid),private.lock_mixed_points_consent(uuid,uuid),private.guard_mixed_points_consent_reference(),private.consume_mixed_points_redemption_approval(),private.guard_mixed_points_signed_consent_immutable(),private.guard_mixed_points_redemption_approval_consume_once() from public,anon,authenticated,service_role;
grant execute on function private.reserve_cashier_mixed_points(uuid,uuid,uuid,uuid,bigint),private.submit_cashier_mixed_points_signed_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean,text),private.cashier_pin_loyalty_approval_roster(uuid) to authenticated;
grant execute on function public.submit_cashier_mixed_points_signed_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean,text),public.cashier_pin_loyalty_approval_roster(uuid) to authenticated;
grant execute on function public.approve_cashier_mixed_points_redemption(uuid,text,uuid,uuid,uuid,text,uuid) to service_role;
notify pgrst,'reload schema';
commit;
