begin;

-- Resume only an existing, server-valid cashier PIN session. The browser may
-- retain the opaque token for the lifetime of its tab, but the database still
-- checks Auth identity, branch/device approval, worker status, revocation and
-- the original eight-hour expiry on every refresh.
create or replace function public.cashier_pin_resume_context(p_branch uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog
as $$
declare
  session_context jsonb;
  worker uuid;
  worker_name text;
begin
  if auth.uid() is null
     or not coalesce(private.has_live_invoice_session(), false)
     or not coalesce(private.can_cashier_branch(p_branch), false) then
    raise exception 'Authorized cashier device session required'
      using errcode = '42501';
  end if;

  session_context := private.require_cashier_pin_session(p_branch);
  if session_context is null then
    raise exception 'Active cashier PIN session required'
      using errcode = '42501';
  end if;
  worker := (session_context->>'worker_id')::uuid;

  select w.full_name into worker_name
  from private.operational_workers w
  join private.cashier_worker_pins p using (worker_id)
  where w.worker_id = worker
    and w.branch_id = p_branch
    and w.is_active
    and p.branch_id = p_branch
    and p.is_active;
  if worker_name is null then
    raise exception 'Cashier PIN session is no longer active'
      using errcode = '42501';
  end if;

  return jsonb_build_object(
    'worker_id', worker,
    'worker_name', worker_name,
    'expires_at', session_context->>'expires_at'
  );
end;
$$;

revoke all on function public.cashier_pin_resume_context(uuid)
  from public, anon, service_role;
grant execute on function public.cashier_pin_resume_context(uuid)
  to authenticated;

notify pgrst, 'reload schema';
commit;
