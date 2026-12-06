begin;
-- A points ledger row contains fields whose direct read is intentionally
-- column-limited. Never publish the raw table. Send only a generic private
-- hint; the client must re-read the customer-owned balance/RPC.
do $$begin
 if to_regprocedure('realtime.send(jsonb,text,text,boolean)') is null
    or to_regprocedure('private.can_receive_mixed_points_hint(text)') is null then
   raise exception 'Existing customer-private Realtime hint transport required'
     using errcode='55000';
 end if;
 if not coalesce((select relrowsecurity from pg_class
      where oid='public.business_loyalty_transactions'::regclass),false)
    or not exists(select 1 from pg_policy
      where polrelid='public.business_loyalty_transactions'::regclass
        and polname='Customers read their own points') then
   raise exception 'Customer-owned points read policy required' using errcode='55000';
 end if;
 if has_table_privilege('authenticated','public.business_loyalty_transactions','select') then
   raise exception 'Keep legacy points ledger column-limited; do not expose raw realtime rows'
     using errcode='55000';
 end if;
end$$;

create function private.customer_legacy_points_private_hint()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
 perform realtime.send(
   jsonb_build_object('kind','mixed_points_changed'),
   'mixed_points_changed',
   'mixed-points:'||new.customer_id::text,
   true
 );
 return new;
exception when others then
 -- Hints are optional. A transport failure must never roll back the points
 -- ledger; customers can still refresh the authorized balance manually.
 return new;
end$$;
revoke all on function private.customer_legacy_points_private_hint()
  from public,anon,authenticated,service_role;
create trigger customer_legacy_points_private_hint
  after insert on public.business_loyalty_transactions
  for each row execute function private.customer_legacy_points_private_hint();
commit;
