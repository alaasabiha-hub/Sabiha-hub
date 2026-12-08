begin;

-- A manager PIN authorizes the saved, immutable discounted draft, not only the
-- five-minute window in which the PIN was entered. Revalidation during a later
-- cash checkout must restore that already-consumed approval context from the
-- exact draft and audit record. It must never infer approval from a matching
-- amount alone.
create or replace function private.cashier_pin_discount_allowed(
  p_branch uuid,p_mode text,p_value numeric,p_subtotal numeric
) returns boolean
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  session_context jsonb;
  permissions jsonb;
  v_discount_amount numeric;
  v_approval_id uuid;
  v_request_id uuid;
begin
  if not exists(
    select 1 from private.cashier_pin_branch_policy b
    where b.branch_id=p_branch and b.pin_required
  ) then return false; end if;
  session_context:=private.require_cashier_pin_session(p_branch);
  permissions:=session_context->'permissions';
  if p_mode not in('fixed','percentage') or p_value is null or p_value<=0
     or p_subtotal is null or p_subtotal<=0 then return false; end if;
  v_discount_amount:=case when p_mode='percentage'
    then round(p_subtotal*p_value/100,2) else p_value end;
  if v_discount_amount>p_subtotal then return false; end if;
  if coalesce((permissions->>'invoice_discount')::boolean,false)
     and coalesce((permissions->>'discount_order')::boolean,false)
     and (p_mode<>'percentage' or p_value<=coalesce((permissions->>'max_discount_percent')::numeric,0))
     and v_discount_amount<=coalesce((permissions->>'max_discount_amount')::numeric,0)
  then return true; end if;
  begin
    v_approval_id:=nullif(current_setting('app.cashier_discount_approval_id',true),'')::uuid;
    v_request_id:=nullif(current_setting('app.cashier_discount_request_id',true),'')::uuid;
  exception when others then return false; end;
  return exists(
    select 1 from private.cashier_discount_approvals a
    where a.approval_id=v_approval_id
      and a.consumed_request_id=v_request_id
      and a.consumed_at is not null
      and a.expires_at>a.consumed_at
      and a.auth_user_id=auth.uid()
      and a.branch_id=p_branch
      and a.cashier_worker_id=(session_context->>'worker_id')::uuid
      and a.discount_mode=p_mode
      and a.discount_value=p_value
      and abs(a.discount_amount-v_discount_amount)<0.005
  );
end $$;
revoke all on function private.cashier_pin_discount_allowed(uuid,text,numeric,numeric)
  from public,anon,authenticated,service_role;

create or replace function private.cashier_restore_saved_manager_discount_context(
  p_branch uuid,p_draft uuid,p_expected_draft_version integer
) returns void
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  v_actor uuid;
  v_session jsonb;
  v_draft private.cashier_reviewed_drafts;
  v_audit private.cashier_discount_audit;
  v_approval private.cashier_discount_approvals;
  v_mode text;
  v_value numeric;
  v_amount numeric;
begin
  -- Prevent a caller from accidentally reusing a transaction-local approval
  -- context from another draft or operation.
  perform set_config('app.cashier_discount_approval_id','',true);
  perform set_config('app.cashier_discount_request_id','',true);

  if p_branch is null or p_draft is null or p_expected_draft_version is null
     or p_expected_draft_version<1
     or not exists(select 1 from private.cashier_pin_branch_policy b
       where b.branch_id=p_branch and b.pin_required) then return; end if;

  v_actor:=private.cashier_cart_actor(p_branch);
  v_session:=private.require_cashier_pin_session(p_branch);
  select d.* into v_draft
  from private.cashier_reviewed_drafts d
  where d.draft_id=p_draft and d.actor_id=v_actor and d.branch_id=p_branch
  for update;
  if not found or v_draft.version<>p_expected_draft_version then return; end if;

  v_mode:=v_draft.payload->>'discount_mode';
  v_value:=nullif(v_draft.payload->>'discount_value','')::numeric;
  v_amount:=nullif(v_draft.quote->>'invoice_discount_exact','')::numeric;
  if v_mode not in('fixed','percentage') or v_value is null or v_value<=0
     or v_amount is null or v_amount<=0 then return; end if;

  select a.* into v_audit
  from private.cashier_discount_audit a
  where a.draft_id=p_draft and a.draft_version=p_expected_draft_version
    and a.branch_id=p_branch and a.actor_id=v_actor
    and a.cashier_worker_id=(v_session->>'worker_id')::uuid
    and a.discount_mode=v_mode and a.discount_value=v_value
    and abs(a.discount_amount-v_amount)<0.005
    and a.reason=trim(coalesce(v_draft.payload->>'discount_reason',''))
    and a.approval_id is not null and a.approved_by_worker_id is not null
  order by a.created_at desc limit 1;
  if not found then return; end if;

  select a.* into v_approval
  from private.cashier_discount_approvals a
  where a.approval_id=v_audit.approval_id
    and a.auth_user_id=v_actor and a.branch_id=p_branch and a.draft_id=p_draft
    and a.draft_version=v_draft.version-1
    and a.cashier_worker_id=(v_session->>'worker_id')::uuid
    and a.manager_worker_id=v_audit.approved_by_worker_id
    and a.discount_mode=v_mode and a.discount_value=v_value
    and abs(a.discount_amount-v_amount)<0.005
    and a.reason=v_audit.reason
    and a.items_hash=encode(extensions.digest((v_draft.payload->'items')::text,'sha256'),'hex')
    and a.vehicle_class_code is not distinct from nullif(v_draft.payload->>'vehicle_class_code','')
    and a.consumed_at is not null and a.consumed_request_id=v_audit.request_id
    and a.expires_at>a.consumed_at and a.consumed_at<=v_audit.created_at
  for share;
  if not found then return; end if;

  perform set_config('app.cashier_discount_approval_id',v_approval.approval_id::text,true);
  perform set_config('app.cashier_discount_request_id',v_approval.consumed_request_id::text,true);
end $$;
revoke all on function private.cashier_restore_saved_manager_discount_context(uuid,uuid,integer)
  from public,anon,authenticated,service_role;

-- Cash checkout is the shared issuance path for product-only, service, and
-- walk-in sales. Restore approval only after the authenticated cashier and
-- exact saved draft/version are validated, before any invoice is issued.
do $$
declare
  definition text;
  old_fragment text;
  new_fragment text;
begin
  definition:=pg_get_functiondef(
    'private.cashier_checkout_draft_with_cash(uuid,uuid,text,uuid,uuid,integer,integer,uuid,numeric,numeric,timestamp with time zone,uuid,uuid,uuid)'::regprocedure
  );
  old_fragment:=$old$
 case p_issue_mode
  when 'product' then issuance:=private.issue_cashier_invoice(p_issue_request,p_branch,p_draft,p_expected_draft_version,p_expected_binding_version);
$old$;
  new_fragment:=$new$
 perform private.cashier_restore_saved_manager_discount_context(p_branch,p_draft,p_expected_draft_version);
 case p_issue_mode
  when 'product' then issuance:=private.issue_cashier_invoice(p_issue_request,p_branch,p_draft,p_expected_draft_version,p_expected_binding_version);
$new$;
  if position(old_fragment in definition)=0 then
    raise exception 'Cashier checkout issue dispatch changed; review before applying';
  end if;
  execute replace(definition,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
