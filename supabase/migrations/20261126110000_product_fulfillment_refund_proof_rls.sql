begin;

-- This table is an immutable, transaction-local proof consumed only by the
-- SECURITY DEFINER refund RPC and payment/refund trigger functions. Clients
-- have no direct table privileges and receive no RLS policies. Keep RLS
-- enabled (but not FORCE) so table-owner definer functions continue to work.
do $$
declare
  table_oid oid := to_regclass('private.product_fulfillment_refund_proofs');
  fn oid;
begin
  if table_oid is null then
    raise exception 'Product fulfillment refund proof table is missing';
  end if;

  if exists (
    select 1 from pg_catalog.pg_policies
    where schemaname='private' and tablename='product_fulfillment_refund_proofs'
  ) then
    raise exception 'Unexpected policies exist; review them before enabling proof-table RLS';
  end if;

  select p.oid into fn
  from pg_catalog.pg_proc p
  where p.oid='private.refund_product_fulfillment(uuid,uuid,uuid,boolean,text)'::regprocedure;
  if fn is null or not (select prosecdef from pg_catalog.pg_proc where oid=fn)
     or not exists (
       select 1 from pg_catalog.pg_proc p, unnest(p.proconfig) setting
       where p.oid=fn and setting='search_path=pg_catalog'
     ) then
    raise exception 'Canonical refund RPC lost its fixed-path definer boundary';
  end if;

  if not (select prosecdef from pg_catalog.pg_proc
      where oid='private.guard_product_fulfillment_refund()'::regprocedure)
     or not (select prosecdef from pg_catalog.pg_proc
      where oid='private.restore_product_fulfillment_stock_after_refund()'::regprocedure) then
    raise exception 'Refund proof consumers must remain SECURITY DEFINER triggers';
  end if;

  execute 'revoke all on private.product_fulfillment_refund_proofs from public, anon, authenticated, service_role';
  execute 'alter table private.product_fulfillment_refund_proofs enable row level security';

  if not (select relrowsecurity from pg_catalog.pg_class where oid=table_oid)
     or exists (
       select 1 from pg_catalog.pg_policies
       where schemaname='private' and tablename='product_fulfillment_refund_proofs'
     ) then
    raise exception 'Refund proof RLS boundary did not close as expected';
  end if;
end
$$;

commit;
