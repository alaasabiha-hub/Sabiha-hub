begin;

-- The claim-to-history reader bridge exists, but stays closed until the owner
-- explicitly enables read-only history. Customer consent remains per account.
alter table private.offline_history_runtime
  add column version bigint not null default 1 check (version > 0),
  add column changed_by uuid references auth.users(id),
  add column updated_at timestamptz not null default clock_timestamp(),
  add column change_reason text;

create table private.offline_history_runtime_events (
  request_id uuid primary key,
  actor_id uuid not null references auth.users(id),
  request_payload jsonb not null,
  enabled boolean not null,
  expected_version bigint not null,
  resulting_version bigint not null,
  reason text not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.offline_history_runtime_events enable row level security;
revoke all on private.offline_history_runtime_events from public, anon, authenticated, service_role;
create trigger immutable_offline_history_runtime_event
  before update or delete on private.offline_history_runtime_events
  for each row execute function private.immutable_loyalty_policy();

-- Keep the existing request notice valid for persisted v1 retries, while new
-- requests accurately describe the owner review and separate read consents.
create or replace function private.offline_claim_notice_v2(p_language text)
returns text language sql immutable set search_path=pg_catalog as $$
select case p_language
 when 'en' then 'I request an owner review to link my reception record to this confirmed app account. Email confirmation supports account identity only; it does not prove ownership of the phone number or profile. If read-only history is enabled, I must give separate consent in the app before my reception history is shown. Points history requires separate consent and never authorizes redemption.'
 when 'ar' then 'أطلب مراجعة المالك لربط سجل الاستقبال بحساب التطبيق المؤكد. تأكيد البريد يثبت هوية الحساب فقط ولا يثبت ملكية رقم الهاتف أو ملف العميل. إذا أتاح المالك سجل الزيارات، فسأقدم موافقة منفصلة داخل التطبيق قبل عرضه. يتطلب سجل النقاط موافقة مستقلة ولا يجيز الاستبدال.'
end$$;

do $migration$
declare
  v_definition text;
  v_old text := $$p_consent->>'version'is distinct from 'offline-claim-v1'or not coalesce(p_consent->>'language'in('en','ar'),false)or p_consent->>'text'is distinct from private.offline_claim_notice(p_consent->>'language')$$;
  v_new text := $$not coalesce(p_consent->>'language'in('en','ar'),false)or not ((p_consent->>'version'='offline-claim-v1'and p_consent->>'text'=private.offline_claim_notice(p_consent->>'language'))or(p_consent->>'version'='offline-claim-v2'and p_consent->>'text'=private.offline_claim_notice_v2(p_consent->>'language')))$$;
begin
  v_definition := pg_get_functiondef('private.request_offline_customer_claim(uuid,uuid,text,text,jsonb)'::regprocedure);
  if position(v_old in v_definition)=0 then
    raise exception 'Could not locate the exact existing offline claim consent guard';
  end if;
  execute replace(v_definition,v_old,v_new);
end$migration$;

-- The secure bridge is implemented, but no history or wallet capability is
-- granted by this flag; owner enablement and independent customer consents
-- still gate every read.
alter function private.offline_claim_flags() stable;
create or replace function private.offline_claim_flags()
returns jsonb language sql stable set search_path=pg_catalog as $$
  select '{"history_visible":false,"wallet_access":false,"guest_redemption":false,"reader_bridge_implemented":true}'::jsonb
$$;

create function private.get_offline_history_runtime_context()
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare v_runtime private.offline_history_runtime;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then
    raise exception 'Active owner required' using errcode='42501';
  end if;
  select * into v_runtime from private.offline_history_runtime where id;
  if not found then raise exception 'History runtime unavailable' using errcode='55000'; end if;
  return jsonb_build_object(
    'enabled',v_runtime.enabled,
    'version',v_runtime.version,
    'updated_at',v_runtime.updated_at,
    'changed_by',v_runtime.changed_by,
    'change_reason',v_runtime.change_reason,
    'history_is_read_only',true,
    'customer_history_consent_required',true,
    'points_consent_is_separate',true,
    'redemption_enabled',false
  );
end$$;

create function private.set_offline_history_runtime(
  p_request uuid,p_enabled boolean,p_expected_version bigint,p_reason text,p_acknowledged boolean
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare
  v_actor uuid:=auth.uid();
  v_payload jsonb;
  v_event private.offline_history_runtime_events;
  v_runtime private.offline_history_runtime;
  v_result jsonb;
  v_changed boolean;
  v_before_enabled boolean;
begin
  if v_actor is null or private.active_staff_role() is distinct from 'owner' then
    raise exception 'Active owner required' using errcode='42501';
  end if;
  if p_request is null or p_enabled is null or p_expected_version is null or p_expected_version<1
     or length(trim(coalesce(p_reason,''))) not between 10 and 500 or p_acknowledged is distinct from true then
    raise exception 'Explicit owner confirmation, reason, request and current version required' using errcode='22023';
  end if;
  if current_setting('transaction_isolation')<>'read committed' then
    raise exception 'History access change requires READ COMMITTED' using errcode='55000';
  end if;
  perform set_config('lock_timeout','20s',true);
  v_payload:=jsonb_build_object('enabled',p_enabled,'expected_version',p_expected_version,
    'reason',trim(p_reason),'acknowledged',p_acknowledged);
  perform pg_advisory_xact_lock(hashtextextended('offline-history-runtime:'||p_request::text,0));
  select * into v_event from private.offline_history_runtime_events where request_id=p_request for share;
  if found then
    if v_event.actor_id<>v_actor or v_event.request_payload<>v_payload then
      raise exception 'History access request conflicts with its original payload' using errcode='22023';
    end if;
    return v_event.result||jsonb_build_object('replayed',true);
  end if;
  select * into v_runtime from private.offline_history_runtime where id for update;
  if not found then raise exception 'History runtime unavailable' using errcode='55000'; end if;
  v_before_enabled:=v_runtime.enabled;
  if v_runtime.version<>p_expected_version then
    raise exception 'History access settings changed; refresh before retrying' using errcode='40001';
  end if;
  v_changed:=v_runtime.enabled is distinct from p_enabled;
  if v_changed then
    update private.offline_history_runtime
      set enabled=p_enabled,version=version+1,changed_by=v_actor,
          updated_at=clock_timestamp(),change_reason=trim(p_reason)
      where id
      returning * into v_runtime;
  end if;
  v_result:=jsonb_build_object('request_id',p_request,'enabled',v_runtime.enabled,
    'version',v_runtime.version,'updated_at',v_runtime.updated_at,'changed_by',v_runtime.changed_by,
    'change_reason',v_runtime.change_reason,'changed',v_changed,'replayed',false,
    'history_is_read_only',true,'customer_history_consent_required',true,
    'points_consent_is_separate',true,'redemption_enabled',false);
  insert into private.offline_history_runtime_events(
    request_id,actor_id,request_payload,enabled,expected_version,resulting_version,reason,result
  ) values(p_request,v_actor,v_payload,p_enabled,p_expected_version,v_runtime.version,trim(p_reason),v_result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,before_data,after_data)
  values(v_actor::text,v_actor,
    case when v_changed then case when p_enabled then 'owner_offline_history_access_enabled' else 'owner_offline_history_access_disabled' end
      else 'owner_offline_history_access_no_change' end,
    'offline_history_runtime',p_request::text,null,trim(p_reason),
    jsonb_build_object('enabled',v_before_enabled,'version',p_expected_version),
    jsonb_build_object('enabled',v_runtime.enabled,'version',v_runtime.version,
      'changed',v_changed,'read_only',true,'customer_history_consent_required',true,
      'points_consent_is_separate',true,'redemption_enabled',false));
  return v_result;
end$$;

revoke all on function private.offline_claim_notice_v2(text),
  private.get_offline_history_runtime_context(),
  private.set_offline_history_runtime(uuid,boolean,bigint,text,boolean)
  from public,anon,service_role;
grant execute on function private.get_offline_history_runtime_context(),
  private.set_offline_history_runtime(uuid,boolean,bigint,text,boolean) to authenticated;

create function public.get_offline_history_runtime_context()
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.get_offline_history_runtime_context()
$$;
create function public.set_offline_history_runtime(
  p_request uuid,p_enabled boolean,p_expected_version bigint,p_reason text,p_acknowledged boolean
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.set_offline_history_runtime(p_request,p_enabled,p_expected_version,p_reason,p_acknowledged)
$$;
revoke all on function public.get_offline_history_runtime_context(),
  public.set_offline_history_runtime(uuid,boolean,bigint,text,boolean)
  from public,anon,service_role;
grant execute on function public.get_offline_history_runtime_context(),
  public.set_offline_history_runtime(uuid,boolean,bigint,text,boolean) to authenticated;

notify pgrst,'reload schema';
commit;
