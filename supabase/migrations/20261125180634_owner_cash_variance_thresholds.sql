begin;

-- Per-branch owner review thresholds for cash-count differences. Signals stay
-- human-review only; these settings never lock a till or label an employee.
create table private.owner_cash_variance_threshold_versions (
  version_id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique,
  branch_id uuid not null references public.business_branches(branch_id),
  version_no bigint not null check (version_no > 0),
  review_threshold_egp numeric(12,2) not null
    check (review_threshold_egp between 0.01 and 50000),
  high_threshold_egp numeric(12,2) not null
    check (high_threshold_egp between review_threshold_egp and 50000),
  reason text not null check (length(trim(reason)) between 5 and 500),
  changed_by uuid not null references public.staff_profiles(user_id),
  created_at timestamptz not null default clock_timestamp(),
  payload jsonb not null,
  result jsonb not null,
  unique(branch_id, version_no)
);
alter table private.owner_cash_variance_threshold_versions enable row level security;
revoke all on private.owner_cash_variance_threshold_versions
  from public, anon, authenticated, service_role;
create trigger immutable_cash_variance_threshold_version
  before update or delete on private.owner_cash_variance_threshold_versions
  for each row execute function private.immutable_loyalty_policy();
create index owner_cash_variance_threshold_latest
  on private.owner_cash_variance_threshold_versions(branch_id, version_no desc);

create function private.get_owner_cash_variance_thresholds(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare v private.owner_cash_variance_threshold_versions;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or not private.can_access_branch(p_branch)
     or not exists(select 1 from public.business_branches b
                   where b.branch_id=p_branch and b.is_active) then
    raise exception 'Owner cash variance threshold access denied' using errcode='42501';
  end if;
  select * into v from private.owner_cash_variance_threshold_versions
   where branch_id=p_branch order by version_no desc limit 1;
  return jsonb_build_object(
    'branch_id',p_branch,'scope','selected_active_branch','currency','EGP',
    'configured',v.version_id is not null,
    'version',coalesce(v.version_no,0),
    'review_threshold_egp',coalesce(v.review_threshold_egp,50),
    'high_threshold_egp',coalesce(v.high_threshold_egp,200),
    'reason',v.reason,'changed_at',v.created_at,
    'review_only',true,'blocks_transactions',false
  );
end $$;

create function private.save_owner_cash_variance_thresholds(
  p_request uuid,p_branch uuid,p_review_threshold_egp numeric,
  p_high_threshold_egp numeric,p_reason text
) returns jsonb language plpgsql volatile security definer
set search_path=pg_catalog set lock_timeout='20s' as $$
declare actor uuid:=auth.uid(); prior private.owner_cash_variance_threshold_versions;
        previous private.owner_cash_variance_threshold_versions;
        next_version bigint; payload jsonb; result jsonb;
begin
  if actor is null or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or not private.can_access_branch(p_branch)
     or not exists(select 1 from public.business_branches b
                   where b.branch_id=p_branch and b.is_active)
     or p_request is null or p_review_threshold_egp is null
     or p_high_threshold_egp is null
     or p_review_threshold_egp < 0.01 or p_review_threshold_egp > 50000
     or p_high_threshold_egp < p_review_threshold_egp or p_high_threshold_egp > 50000
     or round(p_review_threshold_egp,2)<>p_review_threshold_egp
     or round(p_high_threshold_egp,2)<>p_high_threshold_egp
     or length(trim(coalesce(p_reason,''))) not between 5 and 500 then
    raise exception 'Owner, branch and valid review thresholds with a reason are required'
      using errcode='42501';
  end if;
  payload:=jsonb_build_object('branch_id',p_branch,
    'review_threshold_egp',p_review_threshold_egp,
    'high_threshold_egp',p_high_threshold_egp,'reason',trim(p_reason));
  perform pg_advisory_xact_lock(hashtextextended('cash-variance-threshold:'||p_request::text,0));
  select * into prior from private.owner_cash_variance_threshold_versions
   where request_id=p_request;
  if found then
    if prior.changed_by<>actor or prior.payload<>payload then
      raise exception 'Threshold request is unavailable or was reused with different details'
        using errcode='22023';
    end if;
    return prior.result||jsonb_build_object('idempotent_replay',true);
  end if;
  perform pg_advisory_xact_lock(hashtextextended('cash-variance-threshold-branch:'||p_branch::text,0));
  select * into previous from private.owner_cash_variance_threshold_versions
   where branch_id=p_branch order by version_no desc limit 1 for update;
  select coalesce(max(version_no),0)+1 into next_version
    from private.owner_cash_variance_threshold_versions where branch_id=p_branch;
  result:=jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch',
    'currency','EGP','configured',true,'version',next_version,
    'review_threshold_egp',p_review_threshold_egp,
    'high_threshold_egp',p_high_threshold_egp,'reason',trim(p_reason),
    'review_only',true,'blocks_transactions',false,'idempotent_replay',false);
  insert into private.owner_cash_variance_threshold_versions(
    request_id,branch_id,version_no,review_threshold_egp,high_threshold_egp,
    reason,changed_by,payload,result
  ) values(p_request,p_branch,next_version,p_review_threshold_egp,
    p_high_threshold_egp,trim(p_reason),actor,payload,result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,
    branch_id,before_data,after_data,reason)
  values(actor::text,actor,'owner_cash_variance_threshold_saved',
    'cash_variance_review_thresholds',p_branch::text,p_branch,
    jsonb_build_object('review_threshold_egp',coalesce(previous.review_threshold_egp,50),
      'high_threshold_egp',coalesce(previous.high_threshold_egp,200),
      'version',coalesce(previous.version_no,0)),
    jsonb_build_object('review_threshold_egp',p_review_threshold_egp,
      'high_threshold_egp',p_high_threshold_egp,'version',next_version),trim(p_reason));
  return result;
end $$;

revoke all on function private.get_owner_cash_variance_thresholds(uuid),
  private.save_owner_cash_variance_thresholds(uuid,uuid,numeric,numeric,text)
  from public,anon,authenticated,service_role;
grant usage on schema private to authenticated;
grant execute on function private.get_owner_cash_variance_thresholds(uuid),
  private.save_owner_cash_variance_thresholds(uuid,uuid,numeric,numeric,text)
  to authenticated;
create function public.get_owner_cash_variance_thresholds(p_branch uuid)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.get_owner_cash_variance_thresholds(p_branch)
$$;
create function public.save_owner_cash_variance_thresholds(
  p_request uuid,p_branch uuid,p_review_threshold_egp numeric,
  p_high_threshold_egp numeric,p_reason text
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.save_owner_cash_variance_thresholds(
    p_request,p_branch,p_review_threshold_egp,p_high_threshold_egp,p_reason)
$$;
revoke all on function public.get_owner_cash_variance_thresholds(uuid),
  public.save_owner_cash_variance_thresholds(uuid,uuid,numeric,numeric,text)
  from public,anon,service_role;
grant execute on function public.get_owner_cash_variance_thresholds(uuid),
  public.save_owner_cash_variance_thresholds(uuid,uuid,numeric,numeric,text)
  to authenticated;

-- Keep the existing detector intact except for its two documented cash
-- variance cutoffs and its evidence. Old cases remain visible and auditable.
do $$
declare source text; changed text;
begin
  source:=pg_get_functiondef(
    'private.refresh_owner_financial_review_cases(uuid,date,date)'::regprocedure);
  changed:=replace(source,
    'abs(coalesce(s.difference,0))>=50',
    'abs(coalesce(s.difference,0))>=coalesce((select v.review_threshold_egp from private.owner_cash_variance_threshold_versions v where v.branch_id=p_branch order by v.version_no desc limit 1),50)');
  if changed=source then raise exception 'Cash variance review threshold filter was not found'; end if;
  source:=changed;
  changed:=replace(source,
    'case when s.amount>=200 then ''high'' else ''medium'' end',
    'case when s.amount>=coalesce((select v.high_threshold_egp from private.owner_cash_variance_threshold_versions v where v.branch_id=p_branch order by v.version_no desc limit 1),200) then ''high'' else ''medium'' end');
  if changed=source then raise exception 'Cash variance high threshold was not found'; end if;
  source:=changed;
  changed:=replace(source,
    'Cash counted at close differs from the recorded expected balance by at least EGP 50; this is a reconciliation signal, not proof of cause.',
    'Cash counted at close differs from the recorded expected balance by the selected branch review threshold; this is a reconciliation signal, not proof of cause.');
  if changed=source then raise exception 'Cash variance explanation text was not found'; end if;
  source:=changed;
  changed:=replace(source,
    '''cashier_explanation'',s.difference_reason)',
    '''cashier_explanation'',s.difference_reason,''review_threshold_egp'',coalesce((select v.review_threshold_egp from private.owner_cash_variance_threshold_versions v where v.branch_id=p_branch order by v.version_no desc limit 1),50),''high_threshold_egp'',coalesce((select v.high_threshold_egp from private.owner_cash_variance_threshold_versions v where v.branch_id=p_branch order by v.version_no desc limit 1),200),''threshold_version'',coalesce((select v.version_no from private.owner_cash_variance_threshold_versions v where v.branch_id=p_branch order by v.version_no desc limit 1),0))');
  if changed=source then raise exception 'Cash variance review evidence insertion point was not found'; end if;
  execute changed;
end $$;

notify pgrst,'reload schema';
commit;
