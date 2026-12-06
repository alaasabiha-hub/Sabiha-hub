begin;

-- Loyalty balances are server-posted by the canonical service/booking and
-- cashier workflows. Authenticated clients must not manufacture points by
-- inserting rows directly; the old role-only policy is not an approval path.
-- SECURITY DEFINER ledger writers keep their table-owner access, and all
-- customer/owner read policies remain unchanged.
revoke insert on table public.business_loyalty_transactions from authenticated;
drop policy if exists "Managers award or redeem points"
  on public.business_loyalty_transactions;

commit;
