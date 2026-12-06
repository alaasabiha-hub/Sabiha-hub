-- Read-only contract assertions for the QA-only no-login worker commission path.
-- Requires the three explicitly marked operational worker fixtures in Supabase QA.
do $$
declare fixture record; estimate jsonb;
begin
  select worker_id,branch_id into strict fixture
  from private.operational_workers
  where is_test_fixture and is_active and commission_percent=10
  order by full_name limit 1;

  estimate:=private.cashier_worker_commission_estimate(
    fixture.worker_id,fixture.branch_id,'11111111-1111-4111-8111-111111111111',100,2
  );
  if (estimate->>'basis') is distinct from 'before_discount'
     or (estimate->>'rate_percent')::numeric is distinct from 10
     or (estimate->>'amount')::numeric is distinct from 5 then
    raise exception 'Pre-discount 10 percent / two-worker split contract failed: %',estimate;
  end if;

  if has_table_privilege('anon','private.operational_workers','select')
     or has_table_privilege('authenticated','private.operational_workers','select')
     or has_table_privilege('anon','private.operational_commission_ledger','select')
     or has_table_privilege('authenticated','private.operational_commission_ledger','select') then
    raise exception 'Operational worker data must not be directly selectable';
  end if;

  if not exists (
    select 1 from pg_constraint c
    where c.conrelid='private.operational_service_commissions'::regclass
      and c.contype in('p','u')
      and pg_get_constraintdef(c.oid) like '%order_id, worker_id%'
  ) then
    raise exception 'Commission snapshot idempotency constraint is missing';
  end if;
end
$$;
