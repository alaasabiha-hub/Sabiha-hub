begin;

-- An authenticated account may be linked to a legacy/offline customer profile
-- only through the existing receipt proof or owner review. This separate,
-- narrow consent controls display of that profile's mixed-points ledger. It is
-- not customer identity proof, phone ownership proof, or permission to redeem.
create table private.offline_mixed_points_read_consents (
  request_id uuid primary key,
  link_id uuid not null references private.offline_customer_trusted_links(link_id),
  actor_id uuid not null references auth.users(id),
  session_id uuid not null,
  version text not null check (version = 'offline-mixed-points-read-v1'),
  language text not null check (language in ('ar','en')),
  notice text not null,
  created_at timestamptz not null default clock_timestamp()
);

create table private.offline_mixed_points_read_revocations (
  request_id uuid primary key,
  consent_request_id uuid not null unique references private.offline_mixed_points_read_consents(request_id),
  link_id uuid not null references private.offline_customer_trusted_links(link_id),
  actor_id uuid not null references auth.users(id),
  session_id uuid not null,
  created_at timestamptz not null default clock_timestamp()
);

alter table private.offline_mixed_points_read_consents enable row level security;
alter table private.offline_mixed_points_read_revocations enable row level security;
revoke all on private.offline_mixed_points_read_consents,
  private.offline_mixed_points_read_revocations from public, anon, authenticated, service_role;
create trigger immutable_offline_mixed_points_scope before update or delete
  on private.offline_mixed_points_read_consents for each row
  execute function private.immutable_loyalty_policy();
create trigger immutable_offline_mixed_points_scope_revocation before update or delete
  on private.offline_mixed_points_read_revocations for each row
  execute function private.immutable_loyalty_policy();
create index offline_mixed_points_scope_current
  on private.offline_mixed_points_read_consents(link_id, actor_id, created_at desc);

create function private.offline_mixed_points_read_notice(p_language text)
returns text language sql immutable set search_path=pg_catalog as $$
  select case p_language
    when 'ar' then 'أوافق على عرض نقاط الولاء المسجلة في ملف الاستقبال المرتبط بحسابي بعد مراجعة الإيصال أو موافقة المالك. هذه موافقة للعرض فقط؛ لا تثبت ملكية رقم هاتف، ولا تنقل ملكية سيارة أو حساب، ولا تسمح باستبدال النقاط. يتطلب الاستبدال موافقة منفصلة عند الكاشير وفق إعدادات الفرع.'
    when 'en' then 'I agree to view loyalty points recorded on the reception profile linked to my account after receipt review or owner approval. This is read-only consent; it does not prove ownership of a phone number, transfer a vehicle or account, or authorize redemption. Redemption requires separate cashier consent under branch settings.'
  end
$$;

create function private.accept_my_offline_mixed_points_read_scope(
  p_request uuid, p_consent jsonb
) returns jsonb language plpgsql security definer
set search_path=pg_catalog set lock_timeout='20s' as $$
declare link private.offline_customer_trusted_links;
        prior private.offline_mixed_points_read_consents;
        language text;
begin
  perform private.require_typed_reward_document_session(null);
  if private.active_staff_role() is not null
     or not exists(select 1 from public.customers where id=auth.uid()) then
    raise exception 'Actual customer required' using errcode='42501';
  end if;
  link := private.resolve_my_offline_history_link();
  if p_request is null or jsonb_typeof(p_consent)<>'object'
     or not p_consent ?& array['accepted','version','language','text']
     or p_consent - array['accepted','version','language','text'] <> '{}'::jsonb
     or p_consent->'accepted' is distinct from 'true'::jsonb
     or p_consent->>'version' is distinct from 'offline-mixed-points-read-v1' then
    raise exception 'Explicit mixed points read scope required' using errcode='22023';
  end if;
  language := p_consent->>'language';
  if language not in ('ar','en')
     or p_consent->>'text' is distinct from private.offline_mixed_points_read_notice(language) then
    raise exception 'Fixed mixed points notice required' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('offline-mixed-points-consent:'||p_request::text,0));
  select * into prior from private.offline_mixed_points_read_consents where request_id=p_request;
  if found then
    if prior.actor_id<>auth.uid() or prior.link_id<>link.link_id
       or prior.version<>'offline-mixed-points-read-v1'
       or prior.language<>language or prior.notice<>p_consent->>'text' then
      raise exception 'Immutable mixed points consent request' using errcode='22023';
    end if;
  else
    if exists(select 1 from private.offline_mixed_points_read_consents active
              where active.link_id=link.link_id and active.actor_id=auth.uid()
                and not exists(select 1 from private.offline_mixed_points_read_revocations r
                               where r.consent_request_id=active.request_id)) then
      raise exception 'Mixed points display scope is already active' using errcode='40001';
    end if;
    insert into private.offline_mixed_points_read_consents
      (request_id,link_id,actor_id,session_id,version,language,notice)
    values (p_request,link.link_id,auth.uid(),(auth.jwt()->>'session_id')::uuid,
      'offline-mixed-points-read-v1',language,p_consent->>'text');
  end if;
  if private.offline_claim_contact_hash(link.profile_id) is distinct from link.contact_hash then
    raise exception 'Linked contact evidence changed' using errcode='42501';
  end if;
  return jsonb_build_object('state','read_consent_recorded','request_id',p_request,
    'points_spend_authorized',false);
end$$;

create function private.revoke_my_offline_mixed_points_read_scope(
  p_request uuid, p_consent_request uuid
) returns jsonb language plpgsql security definer
set search_path=pg_catalog set lock_timeout='20s' as $$
declare link private.offline_customer_trusted_links;
        consent private.offline_mixed_points_read_consents;
        prior private.offline_mixed_points_read_revocations;
begin
  perform private.require_typed_reward_document_session(null);
  if p_request is null or p_consent_request is null
     or private.active_staff_role() is not null
     or not exists(select 1 from public.customers where id=auth.uid()) then
    raise exception 'Actual customer and exact consent required' using errcode='42501';
  end if;
  link := private.resolve_my_offline_history_link();
  select * into consent from private.offline_mixed_points_read_consents c
   where c.request_id=p_consent_request and c.link_id=link.link_id and c.actor_id=auth.uid()
     and not exists(select 1 from private.offline_mixed_points_read_revocations r
                    where r.consent_request_id=c.request_id);
  if not found then raise exception 'Consent unavailable' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('offline-mixed-points-consent:'||p_request::text,0));
  select * into prior from private.offline_mixed_points_read_revocations where request_id=p_request;
  if found then
    if prior.actor_id<>auth.uid() or prior.link_id<>link.link_id
       or prior.consent_request_id<>p_consent_request then
      raise exception 'Immutable mixed points revocation request' using errcode='22023';
    end if;
  elsif not exists(select 1 from private.offline_mixed_points_read_revocations
                   where consent_request_id=p_consent_request) then
    insert into private.offline_mixed_points_read_revocations
      (request_id,consent_request_id,link_id,actor_id,session_id)
    values (p_request,p_consent_request,link.link_id,auth.uid(),(auth.jwt()->>'session_id')::uuid);
  end if;
  return jsonb_build_object('state','read_scope_revoked','points_spend_authorized',false);
end$$;

create or replace function private.get_my_mixed_points_earnings()
returns jsonb language plpgsql volatile security definer
set search_path=pg_catalog set lock_timeout='20s' as $$
declare linked private.offline_customer_trusted_links;
        profile uuid;
        scope_state text := 'not_linked';
        scope_request uuid;
        buckets jsonb;
begin
  perform private.require_typed_reward_document_session(null);
  if private.active_staff_role() is not null
     or not exists(select 1 from public.customers where id=auth.uid()) then
    raise exception 'Actual customer required' using errcode='42501';
  end if;
  begin
    linked := private.resolve_my_offline_history_link();
    if private.offline_claim_contact_hash(linked.profile_id) is distinct from linked.contact_hash then
      raise exception 'Current link evidence required' using errcode='42501';
    end if;
    select c.request_id into scope_request
      from private.offline_mixed_points_read_consents c
     where c.link_id=linked.link_id and c.actor_id=auth.uid()
       and c.version='offline-mixed-points-read-v1'
       and not exists(select 1 from private.offline_mixed_points_read_revocations r
                      where r.consent_request_id=c.request_id)
     order by c.created_at desc,c.request_id desc limit 1;
    if scope_request is not null then
      profile := linked.profile_id;
      scope_state := 'consented';
    else
      scope_state := 'consent_required';
    end if;
  exception when insufficient_privilege then
    scope_state := 'not_linked';
  end;
  with owned as (
    select w.* from private.mixed_points_wallets w
     where (w.subject_kind='app_customer' and w.subject_id=auth.uid())
        or (w.subject_kind='offline_profile' and w.subject_id=profile)
  ), amounts as (
    select w.wallet_id,w.branch_id,w.subject_kind,l.policy_id,sum(l.points) earned,
      sum(coalesce(o.points,0)) offsets,
      bool_or(exists(select 1 from private.mixed_points_refund_reviews review
                     where review.lot_id=l.lot_id)) review_required
      from owned w join private.mixed_points_earned_lots l using(wallet_id)
      left join private.mixed_points_refund_offsets o using(lot_id)
     group by w.wallet_id,w.branch_id,w.subject_kind,l.policy_id
  )
  select coalesce(jsonb_agg(jsonb_build_object('wallet_id',a.wallet_id,'subject_kind',a.subject_kind,
      'branch_id',a.branch_id,'policy_version_id',a.policy_id,
      'policy_version',p.version,'earned_points',a.earned::text,
      'refund_offsets',a.offsets::text,'net_earned_points',(a.earned-a.offsets)::text,
      'review_required',a.review_required,'point_value_egp',p.rules->'point_value_egp',
      'point_value_basis',p.rules->'point_value_basis') order by a.branch_id,a.wallet_id,p.version),'[]'::jsonb)
    into buckets from amounts a join private.mixed_points_policy_versions p on p.version_id=a.policy_id;
  return jsonb_build_object('unit','reward_points_v1','has_earnings',jsonb_array_length(buckets)>0,
    'buckets',buckets,'ledger_only',true,'redemption_available',false,'legacy_converted',false,
    'offline_profile_scope',jsonb_build_object('state',scope_state,
      'version',case when scope_state='consent_required' then 'offline-mixed-points-read-v1' end,
      'notice_ar',case when scope_state='consent_required' then private.offline_mixed_points_read_notice('ar') end,
      'notice_en',case when scope_state='consent_required' then private.offline_mixed_points_read_notice('en') end,
      'consent_request',case when scope_state='consented' then scope_request end,
      'points_spend_authorized',false));
end$$;

create function public.accept_my_offline_mixed_points_read_scope(p_request uuid,p_consent jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.accept_my_offline_mixed_points_read_scope(p_request,p_consent)
$$;
create function public.revoke_my_offline_mixed_points_read_scope(p_request uuid,p_consent_request uuid)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.revoke_my_offline_mixed_points_read_scope(p_request,p_consent_request)
$$;
create or replace function public.get_my_mixed_points_earnings()
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.get_my_mixed_points_earnings()
$$;

revoke all on function private.offline_mixed_points_read_notice(text),
  private.accept_my_offline_mixed_points_read_scope(uuid,jsonb),
  private.revoke_my_offline_mixed_points_read_scope(uuid,uuid),
  private.get_my_mixed_points_earnings(),
  public.accept_my_offline_mixed_points_read_scope(uuid,jsonb),
  public.revoke_my_offline_mixed_points_read_scope(uuid,uuid),
  public.get_my_mixed_points_earnings()
  from public,anon,authenticated,service_role;
grant execute on function private.accept_my_offline_mixed_points_read_scope(uuid,jsonb),
  private.revoke_my_offline_mixed_points_read_scope(uuid,uuid),
  private.get_my_mixed_points_earnings(),
  public.accept_my_offline_mixed_points_read_scope(uuid,jsonb),
  public.revoke_my_offline_mixed_points_read_scope(uuid,uuid),
  public.get_my_mixed_points_earnings() to authenticated;
notify pgrst,'reload schema';
commit;
