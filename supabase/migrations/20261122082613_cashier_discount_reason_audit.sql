begin;

create table private.cashier_discount_audit (
  request_id uuid primary key,
  draft_id uuid not null references private.cashier_reviewed_drafts(draft_id),
  draft_version integer not null check(draft_version>0),
  branch_id uuid not null references public.business_branches(branch_id),
  actor_id uuid not null references public.staff_profiles(user_id),
  cashier_worker_id uuid references private.operational_workers(worker_id),
  approved_by_worker_id uuid references private.operational_workers(worker_id),
  discount_mode text not null check(discount_mode in('fixed','percentage')),
  discount_value numeric not null check(discount_value>=0),
  discount_amount numeric not null check(discount_amount>=0),
  reason text not null check(length(trim(reason)) between 5 and 500),
  created_at timestamptz not null default clock_timestamp(),
  unique(draft_id,draft_version)
);
alter table private.cashier_discount_audit enable row level security;
revoke all on private.cashier_discount_audit from public,anon,authenticated,service_role;

create or replace function private.save_cashier_classified_reviewed_draft_with_reason(
  p_request uuid,p_draft uuid,p_expected_version integer,p_branch uuid,
  p_items jsonb,p_discount_mode text,p_discount_value numeric,
  p_vehicle_class_code text,p_discount_reason text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid;session_context jsonb;cashier_worker uuid;result jsonb;existing private.cashier_discount_audit;
  next_version integer;amount numeric;
begin
  actor:=private.cashier_cart_actor(p_branch);
  if exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required) then
    session_context:=private.require_cashier_pin_session(p_branch);
    cashier_worker:=(session_context->>'worker_id')::uuid;
  end if;
  select * into existing from private.cashier_discount_audit where request_id=p_request;
  result:=private.save_cashier_classified_reviewed_draft(
    p_request,p_draft,p_expected_version,p_branch,p_items,p_discount_mode,
    p_discount_value,p_vehicle_class_code);
  if p_discount_value<=0 then return result; end if;
  if length(trim(coalesce(p_discount_reason,''))) not between 5 and 500 then
    raise exception 'Explicit discount reason required' using errcode='22023';
  end if;
  next_version:=(result->>'version')::integer;
  amount:=coalesce((result->'quote'->>'invoice_discount_exact')::numeric,
    (result->'quote'->>'discount')::numeric,0);
  if amount<=0 then raise exception 'Discount quote amount missing' using errcode='55000'; end if;
  if existing.request_id is not null then
    if existing.draft_id<>p_draft or existing.draft_version<>next_version
       or existing.actor_id<>actor or existing.discount_mode<>p_discount_mode
       or existing.discount_value<>p_discount_value or existing.discount_amount<>amount
       or existing.reason<>trim(p_discount_reason) then
      raise exception 'Immutable discount audit request' using errcode='22023';
    end if;
    return result;
  end if;
  insert into private.cashier_discount_audit(
    request_id,draft_id,draft_version,branch_id,actor_id,cashier_worker_id,
    discount_mode,discount_value,discount_amount,reason
  ) values(p_request,p_draft,next_version,p_branch,actor,cashier_worker,
    p_discount_mode,p_discount_value,amount,trim(p_discount_reason));
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(actor::text,actor,'cashier_discount_applied','cashier_reviewed_draft',p_draft::text,p_branch,
      trim(p_discount_reason),jsonb_build_object('draft_version',next_version,'cashier_worker_id',cashier_worker,
        'discount_mode',p_discount_mode,'discount_value',p_discount_value,'discount_amount',amount,
        'manager_approval_required',false));
  update private.cashier_reviewed_drafts set payload=payload||jsonb_build_object('discount_reason',trim(p_discount_reason))
    where draft_id=p_draft and version=next_version;
  return result;
end $$;
revoke all on function private.save_cashier_classified_reviewed_draft_with_reason(uuid,uuid,integer,uuid,jsonb,text,numeric,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.save_cashier_classified_reviewed_draft_with_reason(uuid,uuid,integer,uuid,jsonb,text,numeric,text,text)
  to authenticated;

create or replace function public.save_cashier_classified_reviewed_draft_with_reason(
  p_request uuid,p_draft uuid,p_expected_version integer,p_branch uuid,
  p_items jsonb,p_discount_mode text,p_discount_value numeric,
  p_vehicle_class_code text,p_discount_reason text
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.save_cashier_classified_reviewed_draft_with_reason(
    p_request,p_draft,p_expected_version,p_branch,p_items,p_discount_mode,
    p_discount_value,p_vehicle_class_code,p_discount_reason)
$$;
revoke all on function public.save_cashier_classified_reviewed_draft_with_reason(uuid,uuid,integer,uuid,jsonb,text,numeric,text,text)
  from public,anon,authenticated,service_role;
grant execute on function public.save_cashier_classified_reviewed_draft_with_reason(uuid,uuid,integer,uuid,jsonb,text,numeric,text,text)
  to authenticated;

notify pgrst,'reload schema';
commit;
