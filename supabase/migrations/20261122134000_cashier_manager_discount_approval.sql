begin;

create table private.cashier_discount_approvals (
  approval_id uuid primary key default gen_random_uuid(),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  auth_user_id uuid not null references auth.users(id),
  branch_id uuid not null references public.business_branches(branch_id),
  draft_id uuid not null references private.cashier_reviewed_drafts(draft_id),
  draft_version integer not null check (draft_version > 0),
  cashier_worker_id uuid not null references private.operational_workers(worker_id),
  manager_worker_id uuid not null references private.operational_workers(worker_id),
  items_hash text not null check (items_hash ~ '^[0-9a-f]{64}$'),
  vehicle_class_code text,
  discount_mode text not null check (discount_mode in ('fixed','percentage')),
  discount_value numeric not null check (discount_value > 0),
  discount_amount numeric not null check (discount_amount > 0),
  reason text not null check (length(trim(reason)) between 5 and 500),
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp() + interval '5 minutes',
  consumed_at timestamptz,
  consumed_request_id uuid,
  check (manager_worker_id <> cashier_worker_id),
  check (expires_at > created_at and expires_at <= created_at + interval '5 minutes'),
  check ((consumed_at is null) = (consumed_request_id is null))
);
alter table private.cashier_discount_approvals enable row level security;
revoke all on private.cashier_discount_approvals from public,anon,authenticated,service_role;
alter table private.cashier_discount_audit
  add column if not exists approval_id uuid references private.cashier_discount_approvals(approval_id);

create or replace function private.cashier_pin_discount_allowed(
  p_branch uuid,p_mode text,p_value numeric,p_subtotal numeric
) returns boolean language plpgsql volatile security definer set search_path=pg_catalog as $$
declare s jsonb; perms jsonb; amount numeric; approval_id uuid; request_id uuid;
begin
  if not exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required) then return false; end if;
  s:=private.require_cashier_pin_session(p_branch); perms:=s->'permissions';
  if p_mode not in('fixed','percentage') or p_value is null or p_value<=0 or p_subtotal is null or p_subtotal<=0 then return false; end if;
  amount:=case when p_mode='percentage' then round(p_subtotal*p_value/100,2) else p_value end;
  if amount>p_subtotal then return false; end if;
  if coalesce((perms->>'invoice_discount')::boolean,false)
     and coalesce((perms->>'discount_order')::boolean,false)
     and (p_mode<>'percentage' or p_value<=coalesce((perms->>'max_discount_percent')::numeric,0))
     and amount<=coalesce((perms->>'max_discount_amount')::numeric,0) then return true; end if;
  begin
    approval_id:=nullif(current_setting('app.cashier_discount_approval_id',true),'')::uuid;
    request_id:=nullif(current_setting('app.cashier_discount_request_id',true),'')::uuid;
  exception when others then return false; end;
  return exists(
    select 1 from private.cashier_discount_approvals a
    where a.approval_id=approval_id and a.consumed_request_id=request_id
      and a.auth_user_id=auth.uid() and a.branch_id=p_branch
      and a.cashier_worker_id=(s->>'worker_id')::uuid
      and a.discount_mode=p_mode and a.discount_value=p_value
      and abs(a.discount_amount-amount)<0.005 and a.expires_at>clock_timestamp()
  );
end $$;
revoke all on function private.cashier_pin_discount_allowed(uuid,text,numeric,numeric) from public,anon,authenticated,service_role;

create or replace function public.cashier_pin_discount_approval_roster(p_branch uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
begin
  if auth.uid() is null or not private.can_cashier_branch(p_branch) then
    raise exception 'Cashier branch access required' using errcode='42501';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name) order by w.full_name),'[]'::jsonb)
    from private.cashier_worker_pins p join private.operational_workers w using(worker_id)
    where p.branch_id=p_branch and p.is_active and w.is_active and w.branch_id=p_branch
      and coalesce(p.locked_until,'-infinity')<clock_timestamp()
      and coalesce((p.permissions->>'manager_discount_approval')::boolean,false));
end $$;
revoke all on function public.cashier_pin_discount_approval_roster(uuid) from public,anon;
grant execute on function public.cashier_pin_discount_approval_roster(uuid) to authenticated;

create or replace function private.cashier_pin_issue_discount_approval(
  p_actor uuid,p_cashier_session_token text,p_manager_worker uuid,p_manager_pin text,
  p_branch uuid,p_draft uuid,p_draft_version integer,p_items jsonb,p_vehicle_class_code text,
  p_discount_mode text,p_discount_value numeric,p_reason text,p_token_hash text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare cashier_session private.cashier_pin_sessions; manager_pin private.cashier_worker_pins;
  manager private.operational_workers; d private.cashier_reviewed_drafts; subtotal numeric; amount numeric;
  cashier_perms jsonb; cashier_ok boolean; approval_id uuid;
begin
  if p_actor is null or p_cashier_session_token is null
     or length(p_cashier_session_token) not between 40 and 200 or p_manager_worker is null
     or p_manager_pin !~ '^[0-9]{4,6}$' or p_branch is null or p_draft is null or p_draft_version<1
     or jsonb_typeof(p_items) is distinct from 'array' or p_discount_mode not in('fixed','percentage')
     or p_discount_value is null or p_discount_value<=0 or p_discount_value::text in('NaN','Infinity','-Infinity')
     or round(p_discount_value,2)<>p_discount_value or (p_discount_mode='percentage' and p_discount_value>100)
     or length(trim(coalesce(p_reason,''))) not between 5 and 500 or p_token_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid manager discount approval request' using errcode='22023';
  end if;
  if not exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required) then
    raise exception 'Cashier PIN must be required for manager approval' using errcode='42501';
  end if;
  select * into cashier_session from private.cashier_pin_sessions s
    where s.token_hash=encode(extensions.digest(p_cashier_session_token,'sha256'),'hex')
      and s.auth_user_id=p_actor and s.branch_id=p_branch and s.revoked_at is null and s.expires_at>clock_timestamp()
      and coalesce((s.permissions->>'cashier')::boolean,false);
  if not found or not exists(select 1 from private.cashier_worker_pins p join private.operational_workers w using(worker_id)
      where p.worker_id=cashier_session.worker_id and p.branch_id=p_branch and p.is_active and w.is_active and w.branch_id=p_branch) then
    raise exception 'Active cashier PIN session required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-discount-draft:'||p_draft::text,0));
  select * into d from private.cashier_reviewed_drafts where draft_id=p_draft and actor_id=p_actor and branch_id=p_branch for update;
  if not found or d.version<>p_draft_version or d.payload->'items' is distinct from p_items
     or nullif(d.payload->>'vehicle_class_code','') is distinct from nullif(p_vehicle_class_code,'')
     or exists(select 1 from private.cashier_invoice_postings where draft_id=p_draft) then
    raise exception 'Current saved draft does not match the discount request' using errcode='40001';
  end if;
  subtotal:=coalesce((d.quote->>'subtotal_before_discount_exact')::numeric,0);
  if subtotal<=0 then raise exception 'Reviewed saved quote required' using errcode='55000'; end if;
  amount:=case when p_discount_mode='percentage' then round(subtotal*p_discount_value/100,2) else p_discount_value end;
  if amount<=0 or amount>subtotal then raise exception 'Discount amount is outside the draft total' using errcode='22023'; end if;
  cashier_perms:=cashier_session.permissions;
  cashier_ok:=coalesce((cashier_perms->>'invoice_discount')::boolean,false)
    and coalesce((cashier_perms->>'discount_order')::boolean,false)
    and (p_discount_mode<>'percentage' or p_discount_value<=coalesce((cashier_perms->>'max_discount_percent')::numeric,0))
    and amount<=coalesce((cashier_perms->>'max_discount_amount')::numeric,0);
  if cashier_ok then raise exception 'Manager approval is not needed for this discount' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-pin:'||p_manager_worker::text,0));
  select * into manager_pin from private.cashier_worker_pins where worker_id=p_manager_worker and branch_id=p_branch for update;
  select * into manager from private.operational_workers where worker_id=p_manager_worker and branch_id=p_branch and is_active;
  if not found or manager_pin.worker_id is null or not manager_pin.is_active
     or not coalesce((manager_pin.permissions->>'manager_discount_approval')::boolean,false)
     or not manager_pin.is_active then
    return jsonb_build_object('ok',false,'code','manager_not_authorized');
  end if;
  if manager_pin.locked_until>clock_timestamp() then return jsonb_build_object('ok',false,'locked',true); end if;
  if extensions.crypt(p_manager_pin,manager_pin.pin_hash)<>manager_pin.pin_hash then
    update private.cashier_worker_pins set failed_attempts=least(5,failed_attempts+1),
      locked_until=case when failed_attempts+1>=5 then clock_timestamp()+interval '15 minutes' else null end,
      updated_at=clock_timestamp() where worker_id=p_manager_worker;
    insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
      values(p_actor,p_manager_worker,p_branch,case when manager_pin.failed_attempts+1>=5 then 'pin_locked' else 'pin_failed' end,
        jsonb_build_object('purpose','manager_discount_approval'));
    return jsonb_build_object('ok',false,'locked',manager_pin.failed_attempts+1>=5);
  end if;
  update private.cashier_worker_pins set failed_attempts=0,locked_until=null,updated_at=clock_timestamp() where worker_id=p_manager_worker;
  insert into private.cashier_discount_approvals as inserted(
    token_hash,auth_user_id,branch_id,draft_id,draft_version,cashier_worker_id,manager_worker_id,
    items_hash,vehicle_class_code,discount_mode,discount_value,discount_amount,reason)
  values(p_token_hash,p_actor,p_branch,p_draft,p_draft_version,cashier_session.worker_id,p_manager_worker,
    encode(extensions.digest(p_items::text,'sha256'),'hex'),nullif(p_vehicle_class_code,''),p_discount_mode,p_discount_value,amount,trim(p_reason))
    returning inserted.approval_id into approval_id;
  return jsonb_build_object('ok',true,'approval_id',approval_id,
    'discount_amount',amount,'expires_in_seconds',300,'one_time',true);
end $$;
revoke all on function private.cashier_pin_issue_discount_approval(uuid,text,uuid,text,uuid,uuid,integer,jsonb,text,text,numeric,text,text) from public,anon,authenticated,service_role;
grant execute on function private.cashier_pin_issue_discount_approval(uuid,text,uuid,text,uuid,uuid,integer,jsonb,text,text,numeric,text,text) to service_role;

create or replace function private.save_cashier_classified_reviewed_draft_with_manager_approval(
  p_request uuid,p_draft uuid,p_expected_version integer,p_branch uuid,p_items jsonb,
  p_discount_mode text,p_discount_value numeric,p_vehicle_class_code text,p_discount_reason text,
  p_manager_approval_token text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; s jsonb; cashier_worker uuid; a private.cashier_discount_approvals;
  d private.cashier_reviewed_drafts; result jsonb; subtotal numeric; amount numeric; audit private.cashier_discount_audit;
begin
  actor:=private.cashier_cart_actor(p_branch);
  if p_discount_value<=0 then
    return private.save_cashier_classified_reviewed_draft_with_reason(p_request,p_draft,p_expected_version,p_branch,p_items,p_discount_mode,p_discount_value,p_vehicle_class_code,p_discount_reason);
  end if;
  if length(trim(coalesce(p_discount_reason,''))) not between 5 and 500 then raise exception 'Explicit discount reason required' using errcode='22023'; end if;
  s:=private.require_cashier_pin_session(p_branch); cashier_worker:=(s->>'worker_id')::uuid;
  select * into audit from private.cashier_discount_audit where request_id=p_request;
  if found then
    if audit.actor_id<>actor or audit.draft_id<>p_draft or audit.reason<>trim(p_discount_reason)
       or audit.discount_mode<>p_discount_mode or audit.discount_value<>p_discount_value then raise exception 'Immutable discount retry' using errcode='22023'; end if;
    return private.save_cashier_classified_reviewed_draft_with_reason(p_request,p_draft,p_expected_version,p_branch,p_items,p_discount_mode,p_discount_value,p_vehicle_class_code,p_discount_reason);
  end if;
  if p_manager_approval_token is null or length(p_manager_approval_token)<40 or length(p_manager_approval_token)>200 then
    raise exception 'Manager approval required for this discount' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-discount-draft:'||p_draft::text,0));
  select * into d from private.cashier_reviewed_drafts where draft_id=p_draft and actor_id=actor and branch_id=p_branch for update;
  if not found or d.version<>p_expected_version or d.payload->'items' is distinct from p_items
     or nullif(d.payload->>'vehicle_class_code','') is distinct from nullif(p_vehicle_class_code,'') then
    raise exception 'Approved draft version or contents changed' using errcode='40001'; end if;
  subtotal:=coalesce((d.quote->>'subtotal_before_discount_exact')::numeric,0);
  amount:=case when p_discount_mode='percentage' then round(subtotal*p_discount_value/100,2) else p_discount_value end;
  if amount<=0 or amount>subtotal then raise exception 'Discount amount is outside the draft total' using errcode='22023'; end if;
  select * into a from private.cashier_discount_approvals where token_hash=encode(extensions.digest(p_manager_approval_token,'sha256'),'hex') for update;
  if not found or a.auth_user_id<>actor or a.branch_id<>p_branch or a.draft_id<>p_draft
     or a.draft_version<>p_expected_version or a.cashier_worker_id<>cashier_worker
     or a.items_hash<>encode(extensions.digest(p_items::text,'sha256'),'hex')
     or a.vehicle_class_code is distinct from nullif(p_vehicle_class_code,'')
     or a.discount_mode<>p_discount_mode or a.discount_value<>p_discount_value
     or abs(a.discount_amount-amount)>=0.005 or a.reason<>trim(p_discount_reason)
     or a.consumed_at is not null or a.expires_at<=clock_timestamp() then
    raise exception 'Manager approval is invalid, expired, or already used' using errcode='42501'; end if;
  update private.cashier_discount_approvals set consumed_at=clock_timestamp(),consumed_request_id=p_request where approval_id=a.approval_id;
  perform set_config('app.cashier_discount_approval_id',a.approval_id::text,true);
  perform set_config('app.cashier_discount_request_id',p_request::text,true);
  result:=private.save_cashier_classified_reviewed_draft_with_reason(p_request,p_draft,p_expected_version,p_branch,p_items,p_discount_mode,p_discount_value,p_vehicle_class_code,p_discount_reason);
  update private.cashier_discount_audit set approval_id=a.approval_id,approved_by_worker_id=a.manager_worker_id where request_id=p_request;
  update public.business_audit_log set after_data=after_data||jsonb_build_object('approval_id',a.approval_id,'approved_by_worker_id',a.manager_worker_id,'manager_approval_required',true)
   where action='cashier_discount_applied' and entity='cashier_reviewed_draft' and entity_id=p_draft::text and actor_id=actor
     and after_data->>'draft_version'=(result->>'version');
  return result;
end $$;
revoke all on function private.save_cashier_classified_reviewed_draft_with_manager_approval(uuid,uuid,integer,uuid,jsonb,text,numeric,text,text,text) from public,anon,authenticated,service_role;
grant execute on function private.save_cashier_classified_reviewed_draft_with_manager_approval(uuid,uuid,integer,uuid,jsonb,text,numeric,text,text,text) to authenticated;
create or replace function public.save_cashier_classified_reviewed_draft_with_manager_approval(
  p_request uuid,p_draft uuid,p_expected_version integer,p_branch uuid,p_items jsonb,
  p_discount_mode text,p_discount_value numeric,p_vehicle_class_code text,p_discount_reason text,
  p_manager_approval_token text
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.save_cashier_classified_reviewed_draft_with_manager_approval(p_request,p_draft,p_expected_version,p_branch,p_items,p_discount_mode,p_discount_value,p_vehicle_class_code,p_discount_reason,p_manager_approval_token)
$$;
revoke all on function public.save_cashier_classified_reviewed_draft_with_manager_approval(uuid,uuid,integer,uuid,jsonb,text,numeric,text,text,text) from public,anon,authenticated,service_role;
grant execute on function public.save_cashier_classified_reviewed_draft_with_manager_approval(uuid,uuid,integer,uuid,jsonb,text,numeric,text,text,text) to authenticated;

notify pgrst,'reload schema';
commit;
