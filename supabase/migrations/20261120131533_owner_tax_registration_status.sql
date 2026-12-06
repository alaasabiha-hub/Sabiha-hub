begin;
-- Owner attestation only. This does not verify legal status, change invoice
-- issuance, assess tax, or enable ETA. Default state is implicitly unconfirmed.
create table private.owner_tax_registration_status(
  branch_id uuid primary key references public.business_branches(branch_id),
  version integer not null check(version > 0),
  registration_status text not null check(registration_status in ('not_registered','registered')),
  reason text not null check(length(trim(reason)) between 5 and 500),
  actor_id uuid not null references auth.users(id),
  updated_at timestamptz not null default clock_timestamp()
);
alter table private.owner_tax_registration_status enable row level security;
revoke all on private.owner_tax_registration_status from public,anon,authenticated,service_role;

create function private.get_owner_tax_registration_status(p_branch uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; r private.owner_tax_registration_status;
begin
  actor:=private.require_owner_tax_branch(p_branch);
  select * into r from private.owner_tax_registration_status where branch_id=p_branch;
  return jsonb_build_object(
    'owner_only',true,
    'branch_id',p_branch,
    'version',coalesce(r.version,0),
    'registration_status',coalesce(r.registration_status,'unconfirmed'),
    'eta_submission_enabled',false,
    'legally_verified_by_software',false,
    'issuance_unlocked',false
  );
end$$;

create function private.save_owner_tax_registration_status(
  p_request uuid,p_branch uuid,p_expected_version integer,
  p_registration_status text,p_reason text,p_owner_acknowledged boolean
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; oldrow private.owner_tax_registration_status; payload jsonb; prior jsonb; result jsonb;
begin
  actor:=private.require_owner_tax_branch(p_branch);
  if p_expected_version is null or p_expected_version<0
    or p_registration_status not in ('not_registered','registered')
    or length(trim(coalesce(p_reason,''))) not between 5 and 500
    or p_owner_acknowledged is distinct from true then
    raise exception 'Owner status, acknowledgement and reason required' using errcode='22023';
  end if;
  payload:=jsonb_build_object('kind','registration_status','branch',p_branch,'version',p_expected_version,
    'status',p_registration_status,'reason',trim(p_reason),'acknowledged',p_owner_acknowledged);
  prior:=private.owner_tax_replay(p_request,actor,payload);
  if prior is not null then return prior; end if;
  perform pg_advisory_xact_lock(hashtextextended('owner-tax-registration:'||p_branch,0));
  select * into oldrow from private.owner_tax_registration_status where branch_id=p_branch for update;
  if coalesce(oldrow.version,0)<>p_expected_version then
    raise exception 'Registration status version conflict' using errcode='40001';
  end if;
  insert into private.owner_tax_registration_status(branch_id,version,registration_status,reason,actor_id,updated_at)
    values(p_branch,p_expected_version+1,p_registration_status,trim(p_reason),actor,clock_timestamp())
    on conflict(branch_id) do update set version=excluded.version,registration_status=excluded.registration_status,
      reason=excluded.reason,actor_id=excluded.actor_id,updated_at=excluded.updated_at;
  result:=jsonb_build_object('branch_id',p_branch,'version',p_expected_version+1,
    'registration_status',p_registration_status,'owner_attested',true,
    'legally_verified_by_software',false,'eta_submission_enabled',false,'issuance_unlocked',false);
  insert into private.owner_tax_commands(request_id,actor_id,payload,result) values(p_request,actor,payload,result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,before_data,after_data)
    values(actor::text,actor,'owner_tax_registration_status_attested','tax_registration_status',p_branch::text,p_branch,
      trim(p_reason),case when oldrow.branch_id is null then null else to_jsonb(oldrow) end,result);
  return result;
end$$;

create function public.get_owner_tax_registration_status(p_branch uuid)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.get_owner_tax_registration_status(p_branch)
$$;
create function public.save_owner_tax_registration_status(
  p_request uuid,p_branch uuid,p_expected_version integer,
  p_registration_status text,p_reason text,p_owner_acknowledged boolean
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.save_owner_tax_registration_status(p_request,p_branch,p_expected_version,p_registration_status,p_reason,p_owner_acknowledged)
$$;
revoke all on function private.get_owner_tax_registration_status(uuid),
  private.save_owner_tax_registration_status(uuid,uuid,integer,text,text,boolean),
  public.get_owner_tax_registration_status(uuid),
  public.save_owner_tax_registration_status(uuid,uuid,integer,text,text,boolean)
  from public,anon,authenticated,service_role;
grant execute on function public.get_owner_tax_registration_status(uuid),
  public.save_owner_tax_registration_status(uuid,uuid,integer,text,text,boolean),
  private.get_owner_tax_registration_status(uuid),
  private.save_owner_tax_registration_status(uuid,uuid,integer,text,text,boolean) to authenticated;
notify pgrst,'reload schema';
commit;
