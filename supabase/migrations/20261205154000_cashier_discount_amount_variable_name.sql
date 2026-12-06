begin;

-- The approval scope function's local amount variable also shadowed the
-- cashier_discount_approvals.discount_amount column. Give every scoped value
-- a distinct v_ name so the one-time approval query resolves unambiguously.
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
      and a.auth_user_id=auth.uid()
      and a.branch_id=p_branch
      and a.cashier_worker_id=(session_context->>'worker_id')::uuid
      and a.discount_mode=p_mode
      and a.discount_value=p_value
      and abs(a.discount_amount-v_discount_amount)<0.005
      and a.expires_at>clock_timestamp()
  );
end $$;

revoke all on function private.cashier_pin_discount_allowed(uuid,text,numeric,numeric)
  from public,anon,authenticated,service_role;
notify pgrst,'reload schema';
commit;
