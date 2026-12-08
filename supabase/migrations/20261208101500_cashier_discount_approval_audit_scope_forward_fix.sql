begin;

-- Resolve the PL/pgSQL actor variable/column name collision in the manager-
-- approved draft save. The prior migration exists in source but was absent from
-- the hosted QA migration history, so this forward-only migration re-applies
-- the corrected definition without altering previously recorded transactions.
create or replace function private.save_cashier_classified_reviewed_draft_with_manager_approval(
  p_request uuid,p_draft uuid,p_expected_version integer,p_branch uuid,p_items jsonb,
  p_discount_mode text,p_discount_value numeric,p_vehicle_class_code text,p_discount_reason text,
  p_manager_approval_token text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare v_actor uuid; s jsonb; cashier_worker uuid; a private.cashier_discount_approvals;
  d private.cashier_reviewed_drafts; result jsonb; subtotal numeric; amount numeric;
  audit_row private.cashier_discount_audit;
begin
  v_actor:=private.cashier_cart_actor(p_branch);
  if p_discount_value<=0 then
    return private.save_cashier_classified_reviewed_draft_with_reason(p_request,p_draft,p_expected_version,p_branch,p_items,p_discount_mode,p_discount_value,p_vehicle_class_code,p_discount_reason);
  end if;
  if length(trim(coalesce(p_discount_reason,''))) not between 5 and 500 then raise exception 'Explicit discount reason required' using errcode='22023'; end if;
  s:=private.require_cashier_pin_session(p_branch); cashier_worker:=(s->>'worker_id')::uuid;
  select * into audit_row from private.cashier_discount_audit where request_id=p_request;
  if found then
    if audit_row.actor_id<>v_actor or audit_row.draft_id<>p_draft or audit_row.reason<>trim(p_discount_reason)
       or audit_row.discount_mode<>p_discount_mode or audit_row.discount_value<>p_discount_value then raise exception 'Immutable discount retry' using errcode='22023'; end if;
    return private.save_cashier_classified_reviewed_draft_with_reason(p_request,p_draft,p_expected_version,p_branch,p_items,p_discount_mode,p_discount_value,p_vehicle_class_code,p_discount_reason);
  end if;
  if p_manager_approval_token is null or length(p_manager_approval_token)<40 or length(p_manager_approval_token)>200 then
    raise exception 'Manager approval required for this discount' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-discount-draft:'||p_draft::text,0));
  select * into d from private.cashier_reviewed_drafts where draft_id=p_draft and actor_id=v_actor and branch_id=p_branch for update;
  if not found or d.version<>p_expected_version or d.payload->'items' is distinct from p_items
     or nullif(d.payload->>'vehicle_class_code','') is distinct from nullif(p_vehicle_class_code,'') then
    raise exception 'Approved draft version or contents changed' using errcode='40001'; end if;
  subtotal:=coalesce((d.quote->>'subtotal_before_discount_exact')::numeric,0);
  amount:=case when p_discount_mode='percentage' then round(subtotal*p_discount_value/100,2) else p_discount_value end;
  if amount<=0 or amount>subtotal then raise exception 'Discount amount is outside the draft total' using errcode='22023'; end if;
  select * into a from private.cashier_discount_approvals where token_hash=encode(extensions.digest(p_manager_approval_token,'sha256'),'hex') for update;
  if not found or a.auth_user_id<>v_actor or a.branch_id<>p_branch or a.draft_id<>p_draft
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
   where action='cashier_discount_applied' and entity='cashier_reviewed_draft' and entity_id=p_draft::text and actor_id=v_actor
     and after_data->>'draft_version'=(result->>'version');
  return result;
end $$;

notify pgrst,'reload schema';
commit;
