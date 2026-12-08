begin;

-- These private command/state tables are intentionally reachable only through
-- owner-checking SECURITY DEFINER routines owned by postgres. Preserve that
-- API, but make direct reads/writes fail closed even if a grant is introduced
-- accidentally later. The table owner remains able to execute the approved RPCs
-- because FORCE ROW LEVEL SECURITY is deliberately not enabled.
alter table private.branch_inventory_sale_policies enable row level security;
alter table private.branch_inventory_sale_policy_requests enable row level security;

create policy inventory_sale_policies_deny_direct_access
  on private.branch_inventory_sale_policies
  as restrictive for all to public
  using (false) with check (false);

create policy inventory_sale_policy_requests_deny_direct_access
  on private.branch_inventory_sale_policy_requests
  as restrictive for all to public
  using (false) with check (false);

comment on policy inventory_sale_policies_deny_direct_access
  on private.branch_inventory_sale_policies is
  'Direct access is denied; use owner-authorized SECURITY DEFINER RPCs.';
comment on policy inventory_sale_policy_requests_deny_direct_access
  on private.branch_inventory_sale_policy_requests is
  'Direct access is denied; use owner-authorized SECURITY DEFINER RPCs.';

notify pgrst, 'reload schema';
commit;
