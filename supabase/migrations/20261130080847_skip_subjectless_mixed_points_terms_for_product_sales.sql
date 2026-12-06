begin;

-- Product-only walk-in invoices deliberately have no loyalty subject. Keep
-- the private invoice-terms table strict, and skip its row for such invoices
-- instead of attempting to persist a NULL subject_id and rolling back sale.
create or replace function private.capture_mixed_points_invoice_terms()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  p private.cashier_invoice_postings;
  policy private.mixed_points_policy_versions;
  enabled boolean;
  subject_kind text;
  subject_id uuid;
begin
  select * into p
  from private.cashier_invoice_postings
  where invoice_id = new.invoice_id
    and creator_xid = txid_current();
  if not found then
    return new;
  end if;

  subject_kind := p.subject ->> 'kind';
  if subject_kind is null
     or subject_kind not in ('app_customer', 'offline_profile')
     or nullif(p.subject ->> 'id', '') is null then
    return new;
  end if;

  begin
    subject_id := (p.subject ->> 'id')::uuid;
  exception when invalid_text_representation then
    return new;
  end;
  if subject_id is null then
    return new;
  end if;

  select v.* into policy
  from private.mixed_points_policy_current c
  join private.mixed_points_policy_versions v on v.version_id = c.version_id
  where c.branch_id = new.branch_id
  for share of c;
  if not found then
    return new;
  end if;

  enabled := private.mixed_points_branch_earning_enabled(new.branch_id)
    and jsonb_array_length(private.mixed_points_runtime_blockers(new.branch_id, true, false)) = 0;

  insert into private.mixed_points_invoice_terms (
    invoice_id, branch_id, policy_id, subject_kind, subject_id,
    earning_authorized_at_issue
  ) values (
    new.invoice_id, new.branch_id, policy.version_id, subject_kind, subject_id,
    coalesce(enabled, false)
      and policy.rules ->> 'allow_walk_in' = 'true'
      and policy.rules ->> 'unit' = 'reward_points_v1'
      and policy.rules ->> 'point_value_basis' in ('gross_payable', 'pre_tax_base')
  );
  return new;
end
$$;

-- This function is trigger-only. Preserve the existing privilege boundary.
revoke all on function private.capture_mixed_points_invoice_terms()
  from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';
commit;
