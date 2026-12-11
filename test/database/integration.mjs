Warning: truncated output (original token count: 177319)
Total output lines: 6837

import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
const here=path.dirname(fileURLToPath(import.meta.url));
const root=path.resolve(here,'../..');
const db=new PGlite({extensions:{pgcrypto}});
await db.exec('create schema extensions; create extension pgcrypto with schema extensions;');
await db.exec(fs.readFileSync(path.join(here,'pglite_supabase_service_stubs.sql'),'utf8'));
// PGlite does not load Supabase's pg_cron extension. This local-only catalog
// stub lets migrations validate their scheduler registration gates; it never
// executes scheduled jobs and is not evidence of a real cron run.
await db.exec(`create schema cron;
create table cron.job(
 jobid bigint generated always as identity primary key,
 schedule text not null, command text not null, nodename text not null default 'localhost',
 nodeport integer not null default 5432, database text not null, username text not null,
 active boolean not null default true, jobname text unique
);
create table cron.job_run_details(
 jobid bigint not null, runid bigint generated always as identity primary key,
 command text, database text, username text, status text,
 start_time timestamptz, end_time timestamptz
);
create function cron.schedule(text,text,text) returns bigint
language plpgsql as $$declare id bigint; begin
 insert into cron.job(schedule,command,database,username,jobname)
 values($2,$3,current_database(),current_user,$1) returning jobid into id;
 return id;
end$$;
select set_config('cron.log_run','on',false);`);
// Supabase-managed Realtime is also absent from PGlite. Keep only the catalog
// surface required by migration guards; this stub does not deliver messages.
await db.exec(`create schema realtime;
create table realtime.messages(extension text not null,topic text not null,event text,payload jsonb,is_private boolean);
alter table realtime.messages enable row level security;
grant usage on schema realtime to anon,authenticated;
create function realtime.topic() returns text language sql stable
 as $$select current_setting('realtime.topic',true)$$;
create function realtime.send(p_payload jsonb,p_event text,p_topic text,p_private boolean) returns void
 language plpgsql as $$begin insert into realtime.messages(extension,topic,event,payload,is_private) values('broadcast',p_topic,p_event,p_payload,p_private); return; end$$;
grant select,insert on realtime.messages to anon,authenticated;
grant execute on function realtime.topic() to anon,authenticated;
grant execute on function realtime.send(jsonb,text,text,boolean) to service_role;`);
// Supabase Vault is not part of PGlite. This process-local stub supports
// migration replay only; the generated QA key never leaves this in-memory DB.
await db.exec(`create schema vault;
create table vault.secrets(
 id uuid primary key default gen_random_uuid(), name text not null unique,
 description text, secret text not null, created_at timestamptz not null default now()
);
create view vault.decrypted_secrets as
 select id,name,description,secret as decrypted_secret,created_at from vault.secrets;
create function vault.create_secret(text,text,text default null) returns uuid
language plpgsql security definer set search_path=pg_catalog as $$
declare created_id uuid;
begin
 insert into vault.secrets(secret,name,description) values($1,$2,$3)
 on conflict(name) do update set description=excluded.description
 returning id into created_id;
 return created_id;
end$$;`);
for(const file of fs.readdirSync(`${root}/supabase/migrations`).sort()) {
 let sql=fs.readFileSync(`${root}/supabase/migrations/${file}`,'utf8');
 // PGlite cannot install PostgreSQL shared-preload extensions. The local
 // scheduler catalog above is intentionally only a migration-test stub; the
 // separate Docker acceptance run must prove pg_cron installation and runs.
 if(file==='20261114000000_enable_pg_cron_for_scheduled_consumers.sql') {
   sql="select set_config('cron.log_run','on',false);";
 }
 try {
   await db.exec(sql);
   // Supabase's captured legacy schema predates its schema-specific defaults.
   // Apply hosted defaults only after the baseline and before feature DDL.
   if(file==='20261112000000_initial_public_schema_baseline.sql') {
     await db.exec(`alter default privileges for role postgres in schema public revoke execute on functions from public;
alter default privileges for role postgres in schema public grant all on tables to anon,authenticated,service_role;
alter default privileges for role postgres in schema public grant all on sequences to anon,authenticated,service_role;
alter default privileges for role postgres in schema public grant execute on functions to anon,authenticated,service_role;`);
   }
   console.log('PASS migration',file);
 } catch(e) {console.error('FAIL migration',file,e); process.exit(1);}
}

let passed=0;
async function test(name,run){ try { await run(); passed++; console.log('PASS',name); } catch(e) { console.error('FAIL',name,e.stack??e.message,{code:e.code,detail:e.detail,hint:e.hint,where:e.where}); await db.close(); process.exit(1); } }
async function rows(sql,args=[]){return (await db.query(sql,args)).rows;}
async function scalar(sql,args=[]){return Object.values((await rows(sql,args))[0])[0];}
await test('stale cashier quote guard is a business conflict, not a serialization retry',async()=>{
 const definition=await scalar("select pg_get_functiondef('private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure)");
 assert.match(definition,/Prices, stock or classification changed; save and confirm again'using errcode='55000'/);
 assert.doesNotMatch(definition,/Prices, stock or classification changed; save and confirm again'using errcode='40001'/);
});
await test('clean install baseline creates required business tables and Auth sync triggers',async()=>{
 assert.equal(Number(await scalar("select count(*) from information_schema.tables where table_schema='public' and table_name in ('customers','vehicles','staff_profiles','bookings','business_orders','business_invoices')")),6);
 assert.equal(Number(await scalar("select count(*) from pg_trigger where tgrelid='auth.users'::regclass and not tgisinternal and tgname in ('on_auth_user_created','on_auth_user_email_verified')")),2);
});
await test('Auth invitations skip customer phone provisioning while normal signups retain it',async()=>{
 const priorUser='00000000-0000-4000-8000-000000009901';
 const inviteUser='00000000-0000-4000-8000-000000009902';
 const customerUser='00000000-0000-4000-8000-000000009903';
 const duplicateCustomerUser='00000000-0000-4000-8000-000000009904';
 const inviteBeforeTimestampUser='00000000-0000-4000-8000-000000009905';
 // Model an Auth identity that predates profile-provisioning triggers, then
 // install a trigger for the current signup-flow assertions below.
 await db.exec('drop trigger on_auth_user_created on auth.users');
 await db.query("insert into auth.users(id,email) values($1,'qa-existing-customer@example.invalid')",[priorUser]);
 await db.query("insert into public.customers(id,full_name,phone,email) values($1,'Existing QA customer','QA-PHONE-EXISTING','qa-existing-customer@example.invalid')",[priorUser]);
 await db.exec(`create trigger qa_auth_user_customer_provision after insert on auth.users
   for each row execute function public.handle_new_auth_user()`);
 try {
   await db.query(`insert into auth.users(id,email,invited_at,raw_user_meta_data)
     values($1,'qa-invited-manager@example.invalid',clock_timestamp(),jsonb_build_object('full_name','QA manager','phone','QA-PHONE-EXISTING'))`,[inviteUser]);
   assert.equal(Number(await scalar('select count(*) from auth.users where id=$1',[inviteUser])),1,'Auth invitation identity persists');
   assert.equal(Number(await scalar('select count(*) from public.customers where id=$1',[inviteUser])),0,'staff invite is not provisioned as a customer');
   await db.query(`insert into auth.users(id,email,raw_user_meta_data)
     values($1,'qa-invited-manager-before-invited-at@example.invalid',jsonb_build_object('full_name','QA manager','phone','QA-PHONE-EXISTING','sabiha_auth_flow','staff_invite'))`,[inviteBeforeTimestampUser]);
   assert.equal(Number(await scalar('select count(*) from auth.users where id=$1',[inviteBeforeTimestampUser])),1,'marked staff invite persists while invited_at is still null');
   assert.equal(Number(await scalar('select count(*) from public.customers where id=$1',[inviteBeforeTimestampUser])),0,'marked staff invite never collides with customer phone or creates a customer profile');
   await db.query(`insert into auth.users(id,email,raw_user_meta_data)
     values($1,'qa-new-customer@example.invalid',jsonb_build_object('full_name','QA customer','phone','QA-PHONE-NEW'))`,[customerUser]);
   const customer=await scalar('select jsonb_build_object(\'name\',full_name,\'phone\',phone) from public.customers where id=$1',[customerUser]);
   assert.deepEqual(customer,{name:'QA customer',phone:'QA-PHONE-NEW'},'ordinary customer sign-up still creates its profile');
   await assert.rejects(
     db.query(`insert into auth.users(id,email,raw_user_meta_data)
       values($1,'qa-duplicate-customer@example.invalid',jsonb_build_object('full_name','Duplicate QA customer','phone','QA-PHONE-EXISTING'))`,[duplicateCustomerUser]),
     /customers_phone_key/,
     'duplicate customer phone remains rejected by the existing unique constraint',
   );
   assert.equal(Number(await scalar('select count(*) from auth.users where id=$1',[duplicateCustomerUser])),0,'duplicate-phone signup does not leave a partial Auth user');
   assert.equal(Number(await scalar('select count(*) from public.customers where phone=\'QA-PHONE-EXISTING\'')),1,'duplicate customer phone does not create a second customer profile');
 } finally {
   await db.exec('drop trigger if exists qa_auth_user_customer_provision on auth.users');
 }
});
await test('customer booking, order and fulfillment tables publish realtime under existing RLS',async()=>{
 const tables=await rows(`select tablename from pg_publication_tables
   where pubname='supabase_realtime' and schemaname='public'
   and tablename in ('bookings','business_orders','business_order_items','business_order_fulfillments','business_invoices') order by tablename`);
 assert.deepEqual(tables.map(row=>row.tablename),['bookings','business_invoices','business_order_fulfillments','business_order_items','business_orders']);
 for(const table of ['bookings','business_orders','business_order_items','business_order_fulfillments','business_invoices'])
  assert.equal(await scalar('select relrowsecurity from pg_class where oid=$1::regclass',[`public.${table}`]),true,`${table} must retain RLS`);
 assert.equal(await scalar("select qual like '%customer_id%' from pg_policies where schemaname='public' and tablename='business_order_fulfillments' and policyname='Authorized fulfillment read'"),true,'fulfillment realtime must remain protected by customer ownership');
});
await test('anonymous role has no direct writes to public tables or internal money RPCs',async()=>{
 assert.equal(Number(await scalar("select count(*) from information_schema.table_privileges where table_schema='public' and grantee='anon' and privilege_type in ('INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER')")),0);
 assert.equal(Number(await scalar("select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='S' and (has_sequence_privilege('anon',c.oid,'USAGE') or has_sequence_privilege('anon',c.oid,'SELECT') or has_sequence_privilege('anon',c.oid,'UPDATE'))")),0,'anon must not receive sequence access');
 for(const fn of ['finalize_service_loyalty(uuid,uuid,text)','reverse_service_loyalty(uuid,uuid,text)','restore_cancelled_product_order_stock()']){
  const allowed=await scalar('select has_function_privilege(\'anon\',$1,\'execute\')',[`public.${fn}`]);
  assert.equal(allowed,false,`${fn} must not be callable by anon`);
 }
 assert.equal(await scalar("select has_function_privilege('authenticated','public.place_customer_product_order(jsonb,uuid,text)','execute')"),true);
});
await test('cashier shift totals keeps an invoker API and a branch-checked private calculator',async()=>{
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.cashier_shift_totals(uuid)'::regprocedure"),true,
  'the exposed RPC must execute as its caller');
 assert.equal(await scalar("select prosecdef and 'search_path=pg_catalog'=any(proconfig) from pg_proc where oid='private.cashier_shift_totals(uuid)'::regprocedure"),true,
  'the internal ledger reader keeps a fixed-search-path privileged implementation');
 assert.equal(await scalar("select has_function_privilege('anon','public.cashier_shift_totals(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.cashier_shift_totals(uuid)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','private.cashier_shift_totals(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.cashier_shift_totals(uuid)','execute')"),true);
 const definition=await scalar("select pg_get_functiondef('private.cashier_shift_totals(uuid)'::regprocedure)");
 assert.match(definition,/private\.can_cashier_branch\(s\.branch_id\)/);
 assert.match(definition,/private\.can_manage_finance_branch\(s\.branch_id,false\)/);
 const checkoutDefinition=await scalar("select pg_get_functiondef('private.get_cashier_checkout_state_before_installments(uuid,uuid)'::regprocedure)");
 assert.match(checkoutDefinition,/cashier_has_action_permission\(p_branch,\s*'refunds'\)/);
 assert.match(checkoutDefinition,/cashier_has_action_permission\(p_branch,\s*'shift_close'\)/);
 assert.match(checkoutDefinition,/cashier_has_action_permission\(p_branch,\s*'cancel'\)/);
 assert.doesNotMatch(checkoutDefinition,/can_refund\s*:=\s*private\.active_staff_role\(\)in\s*\('owner','manager'\)/,
  'checkout UI cannot advertise manager refund authority from role alone');
 const actionPermissions=await scalar("select pg_get_functiondef('private.cashier_has_action_permission(uuid,text)'::regprocedure)");
 assert.match(actionPermissions,/p_permission not in\s*\('refunds','shift_close','cancel'\)/);
 const unpaidDraftCancel=await scalar("select pg_get_functiondef('private.cancel_cashier_draft(uuid,uuid,uuid,integer,text)'::regprocedure)");
 assert.doesNotMatch(unpaidDraftCancel,/cashier_require_pin_action|cashier_has_action_permission/,
  'owned unpaid POS drafts use the current scoped cashier session and do not require a separate cancel PIN permission');
 assert.match(unpaidDraftCancel,/cashier_cart_actor\(p_branch\)/,
  'unpaid draft cancellation remains bound to the current authorized branch cashier session');
 assert.match(unpaidDraftCancel,/cashier_invoice_postings/,
  'issued invoices remain outside direct draft cancellation and must use the financial route');
});
await test('owner, HR and cashier delegators stay invoker-only while private gates remain explicit',async()=>{
 const pairs=[
  ['public.get_cashier_cash_tender(text)','private.get_cashier_cash_tender(text)'],
  ['public.get_cashier_checkout_state(uuid,uuid)','private.get_cashier_checkout_state(uuid,uuid)'],
  ['public.get_owner_campaign_performance_for_branch(uuid,date,date)','private.owner_campaign_performance_for_branch(uuid,date,date)'],
  ['public.get_owner_inventory_purchase_summary(uuid,date,date)','private.owner_inventory_purchase_summary(uuid,date,date)'],
  ['public.get_owner_comprehensive_cash_flow_forecast(uuid,date)','private.owner_cash_flow_supplier_settlement_overlay(uuid,date)'],
  ['public.get_owner_operational_assistant_analytics(uuid,date,date)','private.owner_operational_assistant_analytics(uuid,date,date)'],
  ['public.hr_completed_service_activity(timestamp with time zone,timestamp with time zone,uuid)','private.hr_completed_service_activity(timestamp with time zone,timestamp with time zone,uuid)'],
  ['public.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid)','private.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid)'],
  ['public.owner_marketing_audience_preview(jsonb)','private.owner_marketing_audience_preview(jsonb)'],
  ['public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)','private.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)'],
 ];
 for(const [publicFn,privateFn] of pairs){
  assert.equal(await scalar('select not prosecdef from pg_proc where oid=$1::regprocedure',[publicFn]),true,`${publicFn} is invoker-only`);
  assert.equal(await scalar('select has_function_privilege(\'authenticated\',$1,\'execute\')',[publicFn]),true,`${publicFn} remains callable to signed-in UI`);
  assert.equal(await scalar('select not has_function_privilege(\'anon\',$1,\'execute\')',[publicFn]),true,`${publicFn} denies anon`);
  assert.equal(await scalar('select prosecdef and \'search_path=pg_catalog\'=any(proconfig) from pg_proc where oid=$1::regprocedure',[privateFn]),true,`${privateFn} retains a fixed-search-path guard`);
  assert.equal(await scalar('select has_function_privilege(\'authenticated\',$1,\'execute\')',[privateFn]),true,`${privateFn} is callable only through its explicit authenticated ACL`);
  assert.equal(await scalar('select not has_function_privilege(\'anon\',$1,\'execute\')',[privateFn]),true,`${privateFn} denies anon`);
 }
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_customer_lifecycle_metrics(uuid,date)','execute')"),true);
});
await test('Walk-in vehicle inspection RPCs keep branch authorization and deny direct access',async()=>{
 const publicFns=[
  'public.walk_in_inspection_context(uuid)',
  'public.begin_walk_in_vehicle_inspection(uuid,text,uuid,text)',
  'public.save_vehicle_inspection(uuid,bigint,text,text,integer,jsonb,boolean,text)',
  'public.register_inspection_media(uuid,text,text,text)',
  'public.approve_vehicle_inspection(uuid,bigint)',
 ];
 for(const fn of publicFns){
  assert.equal(await scalar('select has_function_privilege(\'authenticated\',$1,\'execute\')',[fn]),true,`${fn} is available to signed-in staff through the wrapper`);
  assert.equal(await scalar('select has_function_privilege(\'anon\',$1,\'execute\')',[fn]),false,`${fn} denies anonymous calls`);
  assert.equal(await scalar('select not prosecdef from pg_proc where oid=$1::regprocedure',[fn]),true,`${fn} is an invoker wrapper`);
 }
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='public.vehicle_inspections'::regclass"),true);
 const readPolicy=await scalar("select qual from pg_policies where schemaname='public' and tablename='vehicle_inspections' and policyname='Staff and approved customer inspection reads'");
 assert.match(readPolicy,/can_inspect_walk_in\(vehicle_inspections\.walk_in_order_id\)/);
 assert.equal(await scalar("select not has_function_privilege('authenticated','private.can_inspect_vehicle_record(uuid)','execute')"),true,
  'media authorization helper is callable only through fixed-path policies and definer RPCs');
 const contextDefinition=await scalar("select pg_get_functiondef('private.get_service_work_context(uuid,uuid)'::regprocedure)");
 assert.match(contextDefinition,/walk_in_before_inspection_required/);
 assert.match(contextDefinition,/walk_in_before_after_inspections_required/);
 assert.doesNotMatch(contextDefinition,/typed_inspection_adapter_required/);
 const resourceDefinition=await scalar("select pg_get_functiondef('private.assert_service_resource_start(uuid,text,timestamp with time zone,timestamp with time zone,uuid,uuid)'::regprocedure)");
 assert.match(resourceDefinition,/Approved Walk-in intake inspection required before starting service/);
 const completionDefinition=await scalar("select pg_get_functiondef('private.complete_service_source(uuid,uuid,uuid)'::regprocedure)");
 assert.match(completionDefinition,/Approve actual before and after Walk-in inspections before completing service/);
 assert.equal(Number(await scalar("select count(*) from pg_trigger where tgrelid='public.business_orders'::regclass and tgname='walk_in_inspection_completion_guard' and not tgisinternal")),1);
});
await test('product fulfillment refund proof is RLS-closed while canonical refunds retain their definer path',async()=>{
 const table='private.product_fulfillment_refund_proofs';
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='private.product_fulfillment_refund_proofs'::regclass"),true);
 assert.equal(Number(await scalar("select count(*) from pg_policies where schemaname='private' and tablename='product_fulfillment_refund_proofs'")),0,'no direct-read policies are installed for transaction-local proof data');
 for(const role of ['anon','authenticated','service_role']){
  assert.equal(await scalar('select has_table_privilege($1,$2,\'select\')',[role,table]),false,`${role} cannot read refund proof rows directly`);
  assert.equal(await scalar('select has_table_privilege($1,$2,\'insert\')',[role,table]),false,`${role} cannot write refund proof rows directly`);
 }
 assert.equal(await scalar("select has_function_privilege('anon','public.refund_product_fulfillment(uuid,uuid,uuid,boolean,text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.refund_product_fulfillment(uuid,uuid,uuid,boolean,text)','execute')"),true,'authenticated refund requests remain available through the guarded RPC');
 assert.equal(await scalar("select p.prosecdef and 'search_path=pg_catalog'=any(p.proconfig) from pg_proc p where p.oid='private.refund_product_fulfillment(uuid,uuid,uuid,boolean,text)'::regprocedure"),true);
});
await test('original booking full-refund proof is private and callable only through owner-checked RPCs',async()=>{
 const table='private.customer_booking_full_cash_refunds';
 assert.equal(await scalar("select relrowsecurity from pg_class where oid=$1::regclass",[table]),true);
 assert.equal(Number(await scalar("select count(*) from pg_policies where schemaname='private' and tablename='customer_booking_full_cash_refunds'")),0);
 for(const role of ['anon','authenticated','service_role']){
  assert.equal(await scalar('select has_table_privilege($1,$2,\'select\')',[role,table]),false,`${role} cannot read owner refund proof`);
  assert.equal(await scalar('select has_table_privilege($1,$2,\'insert\')',[role,table]),false,`${role} cannot create owner refund proof`);
 }
 assert.equal(await scalar("select has_function_privilege('anon','public.preview_customer_booking_full_cash_refund(text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.refund_customer_booking_full_cash(uuid,uuid,text,text,text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.preview_customer_booking_full_cash_refund(text)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.refund_customer_booking_full_cash(uuid,uuid,text,text,text)','execute')"),true);
 assert.equal(await scalar("select p.prosecdef and 'search_path=pg_catalog'=any(p.proconfig) from pg_proc p where p.oid='private.refund_customer_booking_full_cash(uuid,uuid,text,text,text)'::regprocedure"),true);
});
await test('future public objects default closed to anon and public execution',async()=>{
 await db.exec('create table public._qa_future_acl_probe(id integer); create function public._qa_future_acl_probe() returns integer language sql as $$select 1$$');
 assert.equal(await scalar("select has_table_privilege('anon','public._qa_future_acl_probe','insert')"),false,'future table insert must not be granted to anon');
 assert.equal(await scalar("select has_function_privilege('anon','public._qa_future_acl_probe()','execute')"),false,'future RPC execute must not be granted to anon');
 assert.equal(await scalar("select not exists(select 1 from pg_proc p cross join lateral aclexplode(p.proacl) a where p.oid='public._qa_future_acl_probe()'::regprocedure and a.grantee=0 and a.privilege_type='EXECUTE')"),true,'future RPC execute must not be granted to PUBLIC');
 await db.exec('drop function public._qa_future_acl_probe(); drop table public._qa_future_acl_probe');
 await db.exec('create sequence public._qa_future_acl_sequence');
 assert.equal(await scalar("select has_sequence_privilege('anon','public._qa_future_acl_sequence','USAGE')"),false,'future sequence usage must not be granted to anon');
 await db.exec('drop sequence public._qa_future_acl_sequence');
});
async function identity(id='',role='postgres') {
  await db.exec('reset role');
  const session=sessionFor.get(id);
  if(role!=='postgres'&&id&&session) await db.query('insert into auth.sessions(id,user_id) values($1,$2) on conflict(id) do update set not_after=null',[session,id]);
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[id]);
  await db.query("select set_config('request.jwt.claim.role',$1,false)",[role]);
  await db.query("select set_config('request.jwt.claims',$1,false)",[JSON.stringify({sub:id,role,...(session?{session_id:session}:{})})]);
  if(role!=='postgres') await db.exec(`set role ${role}`);
}
async function moveBookingToSyntheticServiceWindow(bookingId,serviceId) {
  const branch=await scalar('select branch_id from public.bookings where id=$1',[bookingId]);
  await db.query("update public.business_branch_hours set is_open=true,opens_at='00:00',closes_at='23:59' where branch_id=$1",[branch]);
  await db.query('update public.business_catalog_items set duration_minutes=10 where item_id=$1',[serviceId]);
  await db.query(`update public.bookings set booking_date=(clock_timestamp() at time zone 'Africa/Cairo')::date,
      booking_time=((clock_timestamp() at time zone 'Africa/Cairo')::time+interval '15 minutes')::time
    where id=$1`,[bookingId]);
}
const alice='00000000-0000-4000-8000-000000000001';
const bob='00000000-0000-4000-8000-000000000002';
const owner='00000000-0000-4000-8000-000000000003';
const employee='00000000-0000-4000-8000-000000000004';
const qualityManager='00000000-0000-4000-8000-000000000221';
const qualityManagerNoPermission='00000000-0000-4000-8000-000000000225';
const activeStaffCustomer='00000000-0000-4000-8000-000000000271';
const inactiveStaffCustomer='00000000-0000-4000-8000-000000000272';
const product='00000000-0000-4000-8000-000000000010';
const service='00000000-0000-4000-8000-000000000011';
const vehicle='00000000-0000-4000-8000-000000000020';
const request='00000000-0000-4000-8000-000000000030';
const bookingRequest='00000000-0000-4000-8000-000000000031';
const sessionFor=new Map([
 [alice,'00000000-0000-4000-8000-000000000101'],
 [bob,'00000000-0000-4000-8000-000000000102'],
 [owner,'00000000-0000-4000-8000-000000000103'],
 [employee,'00000000-0000-4000-8000-000000000104'],
 [qualityManager,'00000000-0000-4000-8000-000000000222'],
 [qualityManagerNoPermission,'00000000-0000-4000-8000-000000000226'],
 [activeStaffCustomer,'00000000-0000-4000-8000-000000000273'],
 [inactiveStaffCustomer,'00000000-0000-4000-8000-000000000274'],
]);
await test('cash tender evidence is private, append-only and reached through invoker RPC plus guarded helper',async()=>{
 assert.equal(await scalar("select has_table_privilege('anon','private.cashier_cash_tender_details','select')"),false);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.cashier_cash_tender_details','select')"),false);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.cashier_cash_tender_details','insert')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.confirm_cashier_cash_payment_with_tender(uuid,uuid,text,numeric,numeric,text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.confirm_cashier_cash_payment_with_tender(uuid,uuid,text,numeric,numeric,text)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.confirm_cashier_cash_payment_with_tender(uuid,uuid,text,numeric,numeric,text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.confirm_cashier_refund(uuid,uuid,text,jsonb,text,text)','execute')"),false,'refund implementation is reachable only through its guarded wrapper');
 assert.equal(await scalar("select has_function_privilege('authenticated','private.confirm_cashier_terminal_payment(uuid,uuid,text,text,text,boolean,text,numeric,text)','execute')"),false,'terminal implementation is reachable only through its guarded wrapper');
 assert.equal(await scalar("select has_function_privilege('authenticated','public.confirm_cashier_refund(uuid,uuid,text,jsonb,text,text)','execute')"),true,'authorized refund UI keeps its public RPC');
 assert.equal(await scalar("select has_function_privilege('authenticated','public.confirm_cashier_terminal_payment(uuid,uuid,text,text,text,boolean,text,numeric,text)','execute')"),true,'authorized terminal UI keeps its public RPC');
 assert.equal(await scalar("select prosecdef from pg_proc where oid='public.confirm_cashier_refund(uuid,uuid,text,jsonb,text,text)'::regprocedure"),true,'refund wrapper performs the branch/session guard as its owner');
 assert.equal(await scalar("select prosecdef from pg_proc where oid='public.confirm_cashier_terminal_payment(uuid,uuid,text,text,text,boolean,text,numeric,text)'::regprocedure"),true,'terminal wrapper performs the branch/session guard as its owner');
 assert.equal(await scalar("select has_function_privilege('anon','private.invoice_document_data(uuid,boolean)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.invoice_document_data(uuid,boolean)','execute')"),false);
 assert.equal(await scalar("select prosecdef from pg_proc where oid='public.confirm_cashier_cash_payment_with_tender(uuid,uuid,text,numeric,numeric,text)'::regprocedure"),true);
 assert.equal(await scalar("select prosecdef from pg_proc where oid='public.get_cashier_cash_tender(text)'::regprocedure"),false);
 assert.equal(await scalar("select has_function_privilege('anon','private.get_cashier_cash_tender(text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.get_cashier_cash_tender(text)','execute')"),true);
 assert.equal(await scalar("select provolatile='v' from pg_proc where oid='private.get_cashier_cash_tender(text)'::regprocedure"),true);
 assert.equal(Number(await scalar('select count(*) from private.cashier_cash_tender_details')),0);
 assert.equal(await scalar("select exists(select 1 from pg_trigger where tgname='immutable_cashier_cash_tender')"),true);
});
await db.exec(`insert into auth.users values ('${alice}'),('${bob}'),('${owner}'),('${employee}');
update auth.users set email_confirmed_at=clock_timestamp();
insert into public.customers(id,full_name,phone,email) values('${alice}','Alice','LOCAL-ALICE','alice@example.test'),('${bob}','Bob','LOCAL-BOB','bob@example.test');
insert into public.staff_profiles(user_id,full_name,role) values('${owner}','Owner','owner'),('${employee}','Technician','employee');
insert into public.vehicles(id,customer_id,brand,model,plate_number,vehicle_class_code) values('${vehicle}','${alice}','Test','Car','LOCAL-1','sedan');
insert into public.business_catalog_items(item_id,item_type,name,price,stock_quantity) values('${product}','product','Test product',100,10),('${service}','service','Test wash',150,null);
update public.business_catalog_items set duration_minutes=60 where item_id='${service}';
insert into private.business_service_vehicle_prices(branch_id,item_id,class_code,price,updated_by)
values(default_branch_id(),'${service}','sedan',150,'${owner}');
insert into public.business_coupons(code,title,discount_type,discount_value) values('LOCAL10','Local coupon','percentage',10);`);
await db.exec('insert into staff_branch_access(user_id,branch_id) select user_id,default_branch_id() from staff_profiles');
await test('fleet activated terms are owner-only, immutable snapshots, idempotent and date/branch scoped',async()=>{
 await db.exec('begin');
 try{
  const reject=async(run,pattern)=>{await db.exec('savepoint fleet_expected_failure');try{await assert.rejects(run,pattern);}finally{await db.exec('rollback to savepoint fleet_expected_failure');await db.exec('release savepoint fleet_expected_failure');}};
  const branch=await scalar('select default_branch_id()');
  const rawToday=await scalar('select private.fleet_current_business_day($1)',[branch]);
  const today=rawToday instanceof Date?rawToday.toISOString().slice(0,10):String(rawToday).slice(0,10);
  const plus=(d,n)=>{const day=d instanceof Date?d.toISOString().slice(0,10):String(d).slice(0,10);const x=new Date(`${day}T12:00:00Z`);x.setUTCDate(x.getUTCDate()+n);return x.toISOString().slice(0,10);};
  const company='00000000-0000-4000-8000-000000000b01';
  const companyRequest='00000000-0000-4000-8000-000000000b04';
  const draftA='00000000-0000-4000-8000-000000000b05';
  const activateA='00000000-0000-4000-8000-000000000b06';
  const suspendA='00000000-0000-4000-8000-000000000b07';
  const draftB='00000000-0000-4000-8000-000000000b08';
  const activateB='00000000-0000-4000-8000-000000000b09';
  const resumeA='00000000-0000-4000-8000-000000000b10';
  const endB='00000000-0000-4000-8000-000000000b11';
  const resumeAAfter='00000000-0000-4000-8000-000000000b12';
  const fleetVehicle='00000000-0000-4000-8000-000000000b13';
  const fleetVehicleRequest='00000000-0000-4000-8000-000000000b14';
  const fleetCashierDraft='00000000-0000-4000-8000-000000000b15';
  const fleetBindingRequest='00000000-0000-4000-8000-000000000b16';
  const fleetTaxProposal='00000000-0000-4000-8000-000000000b20';
  const fleetTaxReview='00000000-0000-4000-8000-000000000b21';
  const fleetCommissionPolicy='00000000-0000-4000-8000-000000000b22';
  await identity(owner,'authenticated');
  const partyData={legal_name:'Isolated fleet company',trading_name:null,registration_country:'EG',tax:null,address:null,contacts:[],representative:null};
  await scalar('select public.prepare_fleet_catalog_command($1,$2,$3,$4,null,$5::jsonb,$6)',[companyRequest,'party_create',company,company,JSON.stringify(partyData),'Synthetic isolated fleet fixture']);
  assert.equal((await scalar('select public.apply_fleet_catalog_command($1)',[companyRequest])).result.entity.party_id,company);
  const fleetVehicleTerms={plate_country:'EG',plate_number:'QA-FLEET-001',make:'Synthetic',model:'Fleet van',year:2022,color:'White',fleet_reference:'QA-VEHICLE-001'};
  await scalar('select public.prepare_fleet_catalog_command($1,$2,$3,$4,null,$5::jsonb,$6)',[fleetVehicleRequest,'vehicle_create',fleetVehicle,company,JSON.stringify(fleetVehicleTerms),'Synthetic isolated fleet vehicle']);
  assert.equal((await scalar('select public.apply_fleet_catalog_command($1)',[fleetVehicleRequest])).result.entity.vehicle_id,fleetVehicle);
  const makeDraft=async(requestId,from,to,price)=>scalar('select public.save_fleet_contract_draft($1,$2,$3,null,null,$4::jsonb,false,$5)',[
   requestId,company,branch,JSON.stringify({name_ar:'عقد شركة تجريبي',name_en:'Synthetic fleet agreement',starts_on:from,ends_on:to,billing_cycle:'per_visit',payment_method:'credit',due_days:21,services:[{service_id:service,price_egp:price}],notes_ar:null,notes_en:null}), 'Synthetic owner-approved terms fixture']);
  const contractA=(await makeDraft(draftA,today,plus(today,8),250)).entity.contract_id;
  const termsA={effective_from:today,effective_to:plus(today,8),billing_cycle:'custom_days',billing_interval_days:17,payment_method:'credit',due_days:30,credit_limit_egp:50000,discounts:[{service_id:service,mode:'percent',value:10}]};
  const first=await scalar('select public.activate_fleet_contract($1,$2,1,$3::jsonb,$4)',[activateA,contractA,JSON.stringify(termsA),'Owner approved synthetic fleet credit terms']);
  assert.equal(first.status,'active');assert.equal(first.billing_cycle,'custom_days');assert.equal(first.billing_interval_days,17);
  assert.equal(first.payment_method,'credit');assert.equal(first.due_days,30);assert.equal(first.credit_limit_egp,50000);
  assert.equal(first.tax_configuration,'use_branch_policy_at_invoice_time');
  assert.equal(first.service_terms[0].price_egp,250);assert.equal(first.service_terms[0].payable_egp,225);
  assert.equal(first.service_terms[0].discount_value,10);
  const exactRetry=await scalar('select public.activate_fleet_contract($1,$2,1,$3::jsonb,$4)',[activateA,contractA,JSON.stringify(termsA),'Owner approved synthetic fleet credit terms']);
  assert.equal(exactRetry.idempotent_replay,true);assert.equal(exactRetry.activation_id,first.activation_id);
  await reject(()=>db.query('select public.activate_fleet_contract($1,$2,1,$3::jsonb,$4)',[activateA,contractA,JSON.stringify({...termsA,credit_limit_egp:1}),'Owner approved synthetic fleet credit terms']),/reused with different details/);
  const priceNow=await scalar('select public.get_fleet_contract_service_price($1,$2,$3,$4)',[company,branch,service,today]);
  assert.equal(priceNow.available,true);assert.equal(priceNow.price_egp,250);assert.equal(priceNow.payable_egp,225);
  assert.equal(priceNow.invoice_snapshot_required,true);assert.equal(priceNow.tax_configuration,'use_branch_policy_at_invoice_time');
  await identity('','postgres');
  await db.query("update public.staff_profiles set permissions=coalesce(permissions,'{}'::jsonb)||'{\"cashier\":true}'::jsonb where user_id=$1",[employee]);
  await db.query("insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on) values($1,0,10,'EGP',current_date) on conflict(staff_id) do update set currency='EGP',starts_on=current_date,ends_on=null,commission_percent=10",[employee]);
  await db.query(`insert into private.owner_tax_proposals(proposal_id,branch_id,item_id,base_version,spec,actor_id)
    values($1,$2,$3,0,'{"tax_mode":"non_taxable","rate_percent":0,"tax_type":"T1","eta_subtype":"V004","legal_basis":"Synthetic QA-only non-taxable classification","evidence_reference":"SYNTHETIC-QA-FLEET-TAX"}'::jsonb,$4)`,[fleetTaxProposal,branch,service,owner]);
  await db.query(`insert into private.owner_tax_reviews(review_id,proposal_id,decision,reason,acknowledgement,actor_id,session_id)
    values($1,$2,'approve','Synthetic QA fixture only','{"version":"tax-review-v1","reviewed":true,"language":"en","text":"I confirm the tax classification, rate and legal basis were reviewed with the responsible specialist and the referenced evidence applies to this item. This is not ETA approval."}'::jsonb,$3,gen_random_uuid())`,[fleetTaxReview,fleetTaxProposal,owner]);
  await db.query('insert into private.owner_tax_active(branch_id,item_id,version,proposal_id,actor_id) values($1,$2,1,$3,$4)',[branch,service,fleetTaxProposal,owner]);
  await db.query("insert into private.owner_tax_registration_status(branch_id,version,registration_status,reason,actor_id) values($1,1,'not_registered','Synthetic QA-only branch scenario',$2) on conflict(branch_id) do update set version=1,registration_status='not_registered',reason='Synthetic QA-only branch scenario',actor_id=excluded.actor_id",[branch,owner]);
  await db.query(`insert into private.owner_service_commission_policies(policy_id,branch_id,item_id,version,enabled,mode,value,split_mode,shares,reason,actor_id)
    values($1,$2,$3,1,true,'percentage',10,'equal','[]'::jsonb,'Synthetic QA-only commission fixture', $4)`,[fleetCommissionPolicy,branch,service,owner]);
  await identity(employee,'authenticated');
  const fleetOptions=await scalar('select public.list_cashier_fleet_contract_options($1)',[branch]);
  assert.equal(fleetOptions.read_only_context,true);assert.equal(fleetOptions.invoice_issue_ready,false);assert.equal(fleetOptions.credit_posting_ready,false);
  assert.equal(fleetOptions.items.length,1);assert.equal(fleetOptions.items[0].party_id,company);assert.equal(fleetOptions.items[0].vehicles[0].vehicle_id,fleetVehicle);
  assert.equal(fleetOptions.items[0].service_rates[0].service_id,service);assert.equal(fleetOptions.items[0].service_rates[0].payable_egp,225);
  assert.equal(JSON.stringify(fleetOptions).includes('tax_number'),false);
  assert.equal(await scalar("select has_function_privilege('anon','public.list_cashier_fleet_contract_options(uuid)','execute')"),false);
  await identity('','postgres');
  await identity(employee,'authenticated');
  await identity(employee,'postgres');
  const fleetCommissionRate=await scalar('select private.cashier_worker_commission_rate($1,$2)',[employee,branch]);
  assert.equal(Number(fleetCommissionRate),10,'synthetic fleet commission fixture is active and branch-scoped');
  await identity(employee,'authenticated');
  const fleetReviewedQuote=await scalar("select private.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[branch,JSON.stringify([{item_id:service,quantity:1,staff_ids:[employee]}])]);
  await identity(employee,'postgres');
  await db.query(`insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote)
    values($1,$2,$3,1,$4::jsonb,$5::jsonb)`,[fleetCashierDraft,employee,branch,JSON.stringify({items:[{item_id:service,quantity:1,staff_ids:[employee]}],discount_mode:'fixed',discount_value:0}),JSON.stringify(fleetReviewedQuote)]);
  await identity(employee,'authenticated');
  const bound=await scalar('select public.bind_cashier_fleet_draft($1,$2,$3,1,0,$4,$5,$6)',[fleetBindingRequest,branch,fleetCashierDraft,company,fleetVehicle,first.activation_id]);
  assert.equal(bound.bound,true);assert.equal(bound.invoice_issue_ready,true);assert.equal(bound.credit_posting_ready,false);
  assert.equal(bound.snapshot.party_id,company);assert.equal(bound.snapshot.vehicle_id,fleetVehicle);
  assert.equal(bound.snapshot.service_rates[0].contract_price_egp,225);
  assert.equal(bound.contract_quote.kind,'cashier_fleet_reviewed_quote_v1');
  assert.equal(bound.contract_quote.total,225,'contract rate is used instead of the $150 catalogue price');
  assert.equal(bound.contract_quote.lines[0].unit_price,250,'invoice keeps the contract base price for transparent discount reporting');
  assert.equal(bound.contract_quote.lines[0].item_discount_exact,25,'contract discount is itemized in the reviewed quote');
  assert.equal(bound.contract_quote.lines[0].commission_basis_exact,250,'commission remains based on pre-discount contracted price');
  assert.equal(bound.contract_quote.lines[0].commission_estimate,null,'cashier quote does not expose the owner-only commission estimate');
  assert.equal(bound.contract_quote.fleet_contract_snapshot.payment_method,'credit');
  assert.equal(bound.contract_quote.fleet_contract_snapshot.tax_configuration,'use_branch_policy_at_invoice_time');
  assert.equal(JSON.stringify(bound).includes('credit_limit_egp'),false,'cashier quote and bind response never disclose company credit limit');
  assert.equal(await scalar("select not has_function_privilege('authenticated','private.quote_cashier_fleet_draft(uuid,uuid,jsonb,date)','execute')"),true,'the internal contract repricer is not directly callable');
  assert.equal(await scalar("select exists(select 1 from pg_trigger where tgname='guard_business_invoice_fleet_links')"),true,'company invoice metadata is server-bound and immutable');
  assert.equal((await scalar('select public.get_cashier_reviewed_draft($1,$2)',[branch,fleetCashierDraft])).quote.fleet_contract_snapshot.party_id,company);
  const bindingRead=await scalar('select public.get_cashier_fleet_draft_binding($1,$2)',[branch,fleetCashierDraft]);
  assert.equal(bindingRead.state,'bound');assert.equal(bindingRead.snapshot.activation_id,first.activation_id);
  const bindingRetry=await scalar('select public.bind_cashier_fleet_draft($1,$2,$3,1,0,$4,$5,$6)',[fleetBindingRequest,branch,fleetCashierDraft,company,fleetVehicle,first.activation_id]);
  assert.equal(bindingRetry.idempotent_replay,true);
  await identity(employee,'postgres');
  assert.equal(Number(await scalar('select count(*) from private.cashier_fleet_binding_events where draft_id=$1',[fleetCashierDraft])),1);
  await db.query("update private.cashier_reviewed_drafts set version=2,payload=payload||jsonb_build_object('version',2) where draft_id=$1",[fleetCashierDraft]);
  await identity(employee,'authenticated');
  assert.equal((await scalar('select public.get_cashier_fleet_draft_binding($1,$2)',[branch,fleetCashierDraft])).state,'stale');
  const rebound=await scalar('select public.bind_cashier_fleet_draft($1,$2,$3,2,1,$4,$5,$6)',
    ['00000000-0000-4000-8000-000000000b19',branch,fleetCashierDraft,company,fleetVehicle,first.activation_id]);
  assert.equal(rebound.binding_version,2);assert.equal(rebound.draft_version,2);
  await reject(()=>db.query('select public.bind_cashier_fleet_draft($1,$2,$3,2,1,$4,$5,$6)',['00000000-0000-4000-8000-000000000b17',branch,fleetCashierDraft,company,fleetVehicle,first.activation_id]),/Fleet binding version changed/);
  await reject(()=>db.query('select public.bind_cashier_fleet_draft($1,$2,$3,2,2,$4,$5,$6)',['00000000-0000-4000-8000-000000000b18',branch,fleetCashierDraft,company,'99999999-9999-4999-8999-999999999999',first.activation_id]),/Fleet vehicle does not belong to selected company/);
  await identity(employee,'postgres');
  await db.query("insert into public.business_branch_hours(branch_id,weekday,is_open,opens_at,closes_at) select $1,d,true,'09:00','23:59' from generate_series(0,6)d on conflict(branch_id,weekday) do update set is_open=true,opens_at='09:00',closes_at='23:59'",[branch]);
  await identity(employee,'authenticated');
  const fleetSubjectBind='00000000-0000-4000-8000-000000000b23';
  const fleetInvoiceIssue='00000000-0000-4000-8000-000000000b24';
  await scalar("select public.bind_cashier_draft_subject($1,$2,$3,2,0,'app_customer',$4,$5)",[fleetSubjectBind,branch,fleetCashierDraft,alice,vehicle]);
  const fleetSubjectDraft=await scalar('select public.get_cashier_reviewed_draft($1,$2)',[branch,fleetCashierDraft]);
  assert.equal(fleetSubjectDraft.quote.staff_configuration_complete,true,
    `contracted service quote has a configured worker: ${JSON.stringify(fleetSubjectDraft.quote)}`);
  // Use a deterministic future opening slot rather than depending on the
  // integration runner's wall-clock time (which may be outside branch hours).
  const fleetServiceDate=plus(today,1);
  await identity(employee,'postgres');
  await db.query(`insert into public.business_branch_exceptions(branch_id,exception_date,is_closed,opens_at,closes_at,reason)
    values($1,$2::date,false,'09:00','23:59','Synthetic integration opening-hours fixture')
    on conflict(branch_id,exception_date) do update set is_closed=false,opens_at='09:00',closes_at='23:59',reason=excluded.reason`,[branch,fleetServiceDate]);
  await identity(employee,'authenticated');
  const fleetServiceStart=await scalar(`
    select (($2::date+time '10:00') at time zone time_zone)::text
    from public.business_branches where branch_id=$1`,[branch,fleetServiceDate]);
  await identity(employee,'postgres');
  await identity(employee,'authenticated');
  assert.equal(await scalar('select duration_minutes from public.business_catalog_items where item_id=$1',[service]),60,
    'the fleet invoice fixture uses one bounded service slot');
  assert.equal(await scalar('select isfinite($1::timestamptz) and $1::timestamptz>clock_timestamp()',[fleetServiceStart]),true,
    'the synthetic service start remains finite and future-dated on the integration database clock');
  const fleetCurrentQuote=await scalar("select private.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[branch,JSON.stringify([{item_id:service,quantity:1,staff_ids:[employee]}])]);
  assert.equal(fleetCurrentQuote.staff_configuration_complete,true,
    'the canonical quote still identifies the configured synthetic service worker at issue time');
  await identity('','postgres');
  await identity(employee,'authenticated');
  const fleetIssued=await scalar('select public.issue_cashier_mixed_invoice($1,$2,$3,2,1,$4::timestamptz)',[fleetInvoiceIssue,branch,fleetCashierDraft,fleetServiceStart]);
  assert.equal(fleetIssued.issued,true,'the saved contracted quote reaches the canonical invoice issuer');
  await identity(employee,'postgres');
  const fleetInvoice=await scalar('select to_jsonb(i) from public.business_invoices i where i.invoice_id=$1',[fleetIssued.invoice_id]);
  assert.equal(Number(fleetInvoice.total),225);assert.equal(Number(fleetInvoice.discount),25);
  assert.equal(fleetInvoice.payment_method,'credit');
  assert.equal(fleetInvoice.fleet_party_id,company);assert.equal(fleetInvoice.fleet_vehicle_id,fleetVehicle);
  assert.equal(fleetInvoice.fleet_contract_activation_id,first.activation_id);
  assert.equal(fleetInvoice.fleet_terms_snapshot.effective_on,fleetServiceDate,
    'the immutable invoice snapshot records the selected service date, not the earlier quote date');
  assert.equal(Object.hasOwn(fleetInvoice.fleet_terms_snapshot,'credit_limit_egp'),false,'customer-visible invoice snapshot withholds the company credit limit');
  assert.equal(Number(await scalar('select base_before_discount_exact from private.cashier_service_worklines where invoice_id=$1',[fleetIssued.invoice_id])),250,
    'service commission basis is frozen before the contract discount');
  assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[fleetIssued.invoice_id])),0,
    'issuing an approved credit invoice does not create a payment');
  const charge=(await rows("select amount,due_on from private.fleet_receivable_events where invoice_id=$1 and event_type='credit_charge'",[fleetIssued.invoice_id]))[0];
  assert.equal(Number(charge.amount),225,'the contract invoice posts one exact receivable charge');
  assert.equal(charge.due_on instanceof Date?charge.due_on.toISOString().slice(0,10):String(charge.due_on).slice(0,10),
    plus(today,30),'due date is based on the approved contract terms');
  assert.equal(Number(await scalar('select private.fleet_receivable_balance($1)',[fleetIssued.invoice_id])),225);
  await identity(employee,'authenticated');
  const fleetShift='00000000-0000-4000-8000-000000000b25';
  await scalar('select public.open_cashier_shift($1,$2,0)',[fleetShift,branch]);
  await reject(()=>db.query("select public.record_cashier_installment($1,$2,$3,'cash',100,100,null,null,false,null)",
    ['00000000-0000-4000-8000-000000000b28',fleetShift,fleetIssued.invoice_id]),/Credit-term invoices require the audited receivable settlement path/);
  await identity(employee,'postgres');
  assert.equal(Number(await scalar('select count(*) from private.cashier_invoice_payment_parts where invoice_id=$1',[fleetIssued.invoice_id])),0,
    'ordinary cashier installments cannot bypass the company account settlement ledger');
  await identity(employee,'authenticated');
  const firstSettlement=await scalar("select public.record_fleet_receivable_settlement($1,$2,$3,'cash',100,100,null,null,false,null)",
    ['00000000-0000-4000-8000-000000000b26',fleetShift,fleetIssued.invoice_id]);
  assert.equal(firstSettlement.kind,'fleet_receivable_settlement_v1');
  assert.equal(Number(firstSettlement.remaining_balance),125);
  const settlementRetry=await scalar("select public.record_fleet_receivable_settlement($1,$2,$3,'cash',100,100,null,null,false,null)",
    ['00000000-0000-4000-8000-000000000b26',fleetShift,fleetIssued.invoice_id]);
  assert.equal(settlementRetry.idempotent_replay,true,'exact settlement retry does not duplicate cash or ledger entries');
  await identity(owner,'authenticated');
  const receivables=await scalar("select public.list_fleet_receivables($1,$2,null,25)",[branch,company]);
  assert.equal(receivables.count,1);assert.equal(Number(receivables.items[0].balance),125);
  assert.equal(receivables.items[0].status,'partially_settled');
  assert.equal(Number(receivables.items[0].credit_limit_egp),50000,'only the owner account view contains credit limits');
  const statement=await scalar('select public.create_fleet_billing_statement($1,$2,$3,$4,$5)',[
    '00000000-0000-4000-8000-000000000b27',first.activation_id,today,plus(today,16),'Synthetic statement review for the approved custom billing period']);
  assert.equal(statement.kind,'fleet_account_statement_v1');assert.equal(statement.is_tax_invoice,false);
  assert.equal(statement.tax_invoice_created,false);assert.equal(statement.invoice_count,1);
  assert.equal(Number(statement.items[0].balance_as_of_statement),125);
  assert.equal(Number(statement.total_outstanding),125,'statement groups the open balance without creating a second receivable charge');
  const statementRetry=await scalar('select public.create_fleet_billing_statement($1,$2,$3,$4,$5)',[
    '00000000-0000-4000-8000-000000000b27',first.activation_id,today,plus(today,16),'Synthetic statement review for the approved custom billing period']);
  assert.equal(statementRetry.idempotent_replay,true,'statement retry does not duplicate the document');
  const statementRead=await scalar('select public.get_fleet_billing_statement($1)',['00000000-0000-4000-8000-000000000b27']);
  assert.equal(statementRead.items.length,1);assert.equal(statementRead.source_invoices_remain_authoritative,true);
  await identity(employee,'authenticated');
  const finalSettlement=await scalar("select public.record_fleet_receivable_settlement($1,$2,$3,'cash',125,125,null,null,false,null)",
    ['00000000-0000-4000-8000-000000000b29',fleetShift,fleetIssued.invoice_id]);
  assert.equal(Number(finalSettlement.remaining_balance),0);
  assert.equal(Number(await scalar('select count(*) from public.business_payment_events where invoice_id=$1 and event_type=\'sale\'',[fleetIssued.invoice_id])),1,
    'final company settlement writes exactly one canonical sale event');
  await identity(owner,'authenticated');
  const settledAccounts=await scalar("select public.list_fleet_receivables($1,$2,'settled',25)",[branch,company]);
  assert.equal(settledAccounts.count,1);assert.equal(Number(settledAccounts.items[0].balance),0);
  await identity(employee,'authenticated');
  await identity(employee,'authenticated');
  assert.deepEqual(await scalar('select public.issue_cashier_mixed_invoice($1,$2,$3,2,1,$4::timestamptz)',[fleetInvoiceIssue,branch,fleetCashierDraft,fleetServiceStart]),fleetIssued,
    'exact retry returns one company invoice and no additional work');
  await identity(employee,'postgres');
  assert.equal(Number(await scalar('select count(*) from private.cashier_fleet_binding_events where draft_id=$1',[fleetCashierDraft])),2);
  await identity(employee,'authenticated');
  assert.equal(await scalar("select has_table_privilege('authenticated','private.cashier_fleet_draft_bindings','select')"),false);
  assert.equal(await scalar("select has_table_privilege('authenticated','private.cashier_fleet_binding_events','select')"),false);
  await identity(employee,'postgres');
  await db.query("update public.staff_profiles set permissions=coalesce(permissions,'{}'::jsonb)-'cashier' where user_id=$1",[employee]);
  await identity(employee,'authenticated');
  await reject(()=>db.query('select public.list_cashier_fleet_contract_options($1)',[branch]),/Current authorized cashier session required/);
  await identity(owner,'authenticated');
  const wrongBranch=await scalar('select public.get_fleet_contract_service_price($1,$2,$3,$4)',[company,'99999999-9999-4999-8999-999999999999',service,today]);
  assert.equal(wrongBranch.available,false);assert.equal(wrongBranch.reason,'inactive_company_or_branch');assert.equal(wrongBranch.price_egp,null);
  const suspended=await scalar('select public.change_fleet_contract_status($1,$2,$3,$4,$5)',[suspendA,first.activation_id,'suspend',today,'Synthetic approved suspension date']);
  assert.equal(suspended.status,'suspended');
  const contractB=(await makeDraft(draftB,today,plus(today,4),275)).entity.contract_id;
  const termsB={effective_from:today,effective_to:plus(today,4),billing_cycle:'weekly',billing_interval_days:null,payment_method:'cash',due_days:0,credit_limit_egp:0,discounts:[{service_id:service,mode:'none',value:0}]};
  const second=await scalar('select public.activate_fleet_contract($1,$2,1,$3::jsonb,$4)',[activateB,contractB,JSON.stringify(termsB),'Synthetic replacement fleet terms after suspension']);
  assert.equal(second.status,'active');
  const fleetVehicleCash='00000000-0000-4000-8000-000000000b36';
  const fleetVehicleCashRequest='00000000-0000-4000-8000-000000000b37';
  const cashFleetVehicleTerms={plate_country:'EG',plate_number:'QA-FLEET-002',make:'Synthetic',model:'Fleet car',year:2023,color:'Black',fleet_reference:'QA-VEHICLE-002'};
  await scalar('select public.prepare_fleet_catalog_command($1,$2,$3,$4,null,$5::jsonb,$6)',
    [fleetVehicleCashRequest,'vehicle_create',fleetVehicleCash,company,JSON.stringify(cashFleetVehicleTerms),'Synthetic isolated second fleet vehicle']);
  assert.equal((await scalar('select public.apply_fleet_catalog_command($1)',[fleetVehicleCashRequest])).result.entity.vehicle_id,fleetVehicleCash);
  const cashCustomer='00000000-0000-4000-8000-000000000b38';
  const cashCustomerVehicle='00000000-0000-4000-8000-000000000b39';
  const cashDraft='00000000-0000-4000-8000-000000000b30';
  const cashBind='00000000-0000-4000-8000-000000000b31';
  const cashSubject='00000000-0000-4000-8000-000000000b32';
  const cashIssue='00000000-0000-4000-8000-000000000b33';
  const cashCollection='00000000-0000-4000-8000-000000000b34';
  await identity(employee,'postgres');
  await db.query("insert into auth.users(id) values($1)",[cashCustomer]);
  await db.query("insert into public.customers(id,full_name,phone,email) values($1,'Synthetic Fleet Cash Customer','QA-FLEET-CASH','fleet-cash@example.test')",[cashCustomer]);
  await db.query("insert into public.vehicles(id,customer_id,brand,model,plate_number,vehicle_class_code) values($1,$2,'Synthetic','Fleet car','QA-FLEET-CLIENT-002','sedan')",[cashCustomerVehicle,cashCustomer]);
  await db.query("update public.staff_profiles set permissions=coalesce(permissions,'{}'::jsonb)||'{\"cashier\":true}'::jsonb where user_id=$1",[employee]);
  await identity(employee,'authenticated');
  const cashQuote=await scalar("select private.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[branch,JSON.stringify([{item_id:service,quantity:1,staff_ids:[employee]}])]);
  await identity(employee,'postgres');
  await db.query(`insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote)
    values($1,$2,$3,1,$4::jsonb,$5::jsonb)`,[cashDraft,employee,branch,JSON.stringify({items:[{item_id:service,quantity:1,staff_ids:[employee]}],discount_mode:'fixed',discount_value:0}),JSON.stringify(cashQuote)]);
  await identity(employee,'authenticated');
  const cashBound=await scalar('select public.bind_cashier_fleet_draft($1,$2,$3,1,0,$4,$5,$6)',[cashBind,branch,cashDraft,company,fleetVehicleCash,second.activation_id]);
  assert.equal(cashBound.bound,true);assert.equal(cashBound.contract_quote.fleet_contract_snapshot.payment_method,'cash');
  await scalar("select public.bind_cashier_draft_subject($1,$2,$3,1,0,'app_customer',$4,$5)",[cashSubject,branch,cashDraft,cashCustomer,cashCustomerVehicle]);
  await identity(employee,'postgres');
  const cashServiceStart=await scalar("select (clock_timestamp()+interval '1 hour')::text");
  await identity(employee,'authenticated');
  const cashIssued=await scalar('select public.issue_cashier_mixed_invoice($1,$2,$3,1,1,$4::timestamptz)',[cashIssue,branch,cashDraft,cashServiceStart]);
  assert.equal(cashIssued.issued,true,'approved cash terms issue against the contract rate without using …147319 tokens truncated…1,1,'employee attempt')`,[branch]),/Owner cash-flow snapshot details and access are required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_comprehensive_cash_flow_forecast($1,current_date)',[branch]),/permission denied/);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.owner_cashflow_balance_snapshots','select')"),false);
 assert.equal(await scalar("select has_table_privilege('anon','private.owner_cashflow_balance_snapshots','select')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_comprehensive_cash_flow_forecast(uuid,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.record_owner_cashflow_balance_snapshot(uuid,uuid,timestamptz,numeric,numeric,text)','execute')"),false);
 await identity('','postgres');
});
await test('employee dashboard reader is authenticated, self-only, and returns only independent capabilities',async()=>{
 await identity('','postgres');
 await db.query(`insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on)
   values($1,6000,0,'EGP',current_date) on conflict(staff_id) do nothing`,[employee]);
 await identity(employee,'authenticated');
 const dashboard=await scalar('select public.get_my_staff_dashboard()');
 assert.equal(dashboard.scope,'self_only');
 assert.equal(dashboard.profile.user_id,employee);
 assert.equal(dashboard.profile.role,'employee');
 assert.equal(dashboard.profile.permissions.cashier,false);
 assert.equal(dashboard.profile.permissions.manager_discount_approval,false);
 assert.equal(Object.hasOwn(dashboard.profile.permissions,'financial_reports'),false);
 assert.equal(Array.isArray(dashboard.tasks.bookings),true);
 assert.equal(dashboard.tasks.bookings.some(row=>row.customers||row.phone||row.customer_phone),false);
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query('select public.get_my_staff_dashboard()'),/Active employee profile required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_my_staff_dashboard()'),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_my_staff_dashboard()','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.get_my_staff_dashboard()','execute')"),true);
 await identity('','postgres');
});
await test('offline-profile points stay hidden without an owner-reviewed link and a separate points-read consent',async()=>{
 await identity(alice,'authenticated');
 const result=await scalar('select public.get_my_mixed_points_earnings()');
 assert.equal(result.unit,'reward_points_v1');
 assert.equal(result.offline_profile_scope.state,'not_linked',
   'email-confirmed customer and phone match alone do not attach an offline wallet');
 assert.equal(result.offline_profile_scope.points_spend_authorized,false);
 assert.equal(result.buckets.some(row=>row.subject_kind==='offline_profile'),false);
 await assert.rejects(()=>db.query(`select public.accept_my_offline_mixed_points_read_scope(
   gen_random_uuid(),jsonb_build_object('accepted',true,'version','offline-mixed-points-read-v1',
   'language','en','text','Points display only'))`),/History unavailable/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_my_mixed_points_earnings()'),/permission denied/);
 await assert.rejects(()=>db.query(`select public.accept_my_offline_mixed_points_read_scope(
   gen_random_uuid(),'{}'::jsonb)`),/permission denied/);
 await identity('','postgres');
 assert.equal(await scalar("select has_function_privilege('anon','public.accept_my_offline_mixed_points_read_scope(uuid,jsonb)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.revoke_my_offline_mixed_points_read_scope(uuid,uuid)','execute')"),false);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.offline_mixed_points_read_consents','select')"),false);
 assert.equal(await scalar("select has_table_privilege('anon','private.offline_mixed_points_read_revocations','select')"),false);
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='private.offline_mixed_points_read_consents'::regclass"),true);
});
await test('offline wallet redemption requires invoice-specific signature and separate current manager authority',async()=>{
 await identity(owner,'postgres');
 const signed=await scalar("select pg_get_functiondef('private.submit_cashier_mixed_points_signed_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean,text)'::regprocedure)");
 assert.ok(signed.includes("b.subject_kind<>'offline_profile'"));
 assert.ok(signed.includes('identity_invoice'));
 assert.ok(signed.includes('signature_png'));
 assert.match(signed,/signature_is_ownership_proof',false/);
 assert.match(signed,/phone_is_identity_proof',false/);
 const approve=await scalar("select pg_get_functiondef('private.cashier_pin_issue_loyalty_redemption_approval(uuid,text,uuid,uuid,uuid,text,uuid)'::regprocedure)");
 assert.ok(approve.includes("s.role='manager'"));
 assert.ok(approve.includes("s.permissions->>'loyalty_redemption_approval'='true'"));
 assert.ok(approve.includes('cashier_cannot_approve_own_operation'));
 assert.ok(approve.includes('cashier_pin_audit'));
 assert.ok(approve.includes('offline_loyalty_approval_denied'));
 const issue=await scalar("select pg_get_functiondef('private.lock_mixed_points_consent(uuid,uuid)'::regprocedure)");
 assert.ok(issue.includes('mixed_points_redemption_approvals'));
 assert.ok(issue.includes('Approving manager authority has changed'));
 const legacy=await scalar("select pg_get_functiondef('private.attest_mixed_points_verbal_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean)'::regprocedure)");
 assert.ok(legacy.includes('Offline reward redemption requires customer signature'));
 const earn=await scalar("select pg_get_functiondef('private.reconcile_mixed_points_earning(text,uuid)'::regprocedure)");
 assert.ok(earn.includes('terms.subject_kind,terms.subject_id'));
 assert.ok(earn.includes('on conflict(order_id)do nothing'));
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='private.mixed_points_signed_consents'::regclass"),true);
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='private.mixed_points_redemption_approvals'::regclass"),true);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.mixed_points_signed_consents','select')"),false);
 assert.equal(await scalar("select has_table_privilege('service_role','private.mixed_points_redemption_approvals','select')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.submit_cashier_mixed_points_signed_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean,text)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.submit_cashier_mixed_points_signed_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean,text)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','private.submit_cashier_mixed_points_signed_consent(uuid,uuid,uuid,text,text,text,text,text,text,boolean,text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.reserve_cashier_mixed_points(uuid,uuid,uuid,uuid,bigint)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','private.cashier_pin_loyalty_approval_roster(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.approve_cashier_mixed_points_redemption(uuid,text,uuid,uuid,uuid,text,uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('service_role','public.approve_cashier_mixed_points_redemption(uuid,text,uuid,uuid,uuid,text,uuid)','execute')"),true);
 assert.equal(Number(await scalar("select count(*) from pg_trigger where tgrelid='private.mixed_points_signed_consents'::regclass and tgname='mixed_points_signed_consent_immutable' and not tgisinternal")),1);
 assert.equal(Number(await scalar("select count(*) from pg_trigger where tgrelid='private.mixed_points_redemption_approvals'::regclass and tgname='mixed_points_redemption_approval_consume_once' and not tgisinternal")),1);
 await identity('','postgres');
});
await test('recruitment review, employee preparation and activation are owner-audited without candidate contact data',async()=>{
 const branch=await scalar('select default_branch_id()');
 await db.query("update auth.users set email='bob@example.test',email_confirmed_at=clock_timestamp() where id=$1",[bob]);
 await identity(owner,'authenticated');
 const job=await scalar(`select (public.recruitment_action('save_job',jsonb_build_object(
  'request_id',gen_random_uuid(),'branch_id',$1::uuid,'title_ar','فني غسيل','title_en','Wash Technician',
  'details_ar','تفاصيل الوظيفة','details_en','Role details','published',true))->>'job_id')::uuid`,[branch]);
 await identity('','anon');
 const application=await scalar(`select (public.recruitment_action('submit',jsonb_build_object(
  'request_id',gen_random_uuid(),'job_id',$1::uuid,'name','QA Candidate','email','bob@example.test',
  'message','Synthetic integration fixture')))->>'application_id'`,[job]);
 await identity(owner,'authenticated');
 await db.query(`select public.recruitment_action('review',jsonb_build_object(
  'request_id',gen_random_uuid(),'application_id',$1::uuid,'status','accepted','owner_note','Synthetic review'))`,[application]);
 await db.query(`select public.recruitment_action('prepare_employee',jsonb_build_object(
  'request_id',gen_random_uuid(),'application_id',$1::uuid,'user_id',$2::uuid,'branch_id',$3::uuid,
  'salary',12000,'commission_percent',5,'currency','EGP','starts_on',current_date))`,[application,bob,branch]);
 await identity(owner,'postgres');
 assert.equal(await scalar('select is_active from public.staff_profiles where user_id=$1',[bob]),false,
   'preparation must not activate the employee');
 assert.equal(await scalar("select permissions='{}'::jsonb from public.staff_profiles where user_id=$1",[bob]),true,
   'preparation must not grant permissions');
 assert.equal(await scalar('select branch_id=$2 from public.staff_branch_access where user_id=$1',[bob,branch]),true);
 assert.equal(Number(await scalar('select salary from private.hr_employment where staff_id=$1',[bob])),12000);
 await identity(owner,'authenticated');
 await db.query(`select public.recruitment_action('activate_employee',jsonb_build_object(
  'request_id',gen_random_uuid(),'application_id',$1::uuid))`,[application]);
 assert.equal(await scalar('select is_active from public.staff_profiles where user_id=$1',[bob]),true);
 const audit=await rows(`select action,branch_id,after_data from public.business_audit_log
  where entity='recruitment_applications' and entity_id=$1 order by audit_id`,[application]);
 assert.deepEqual(audit.map(row=>row.action),[
  'recruitment_review','recruitment_prepare_employee','recruitment_activate_employee']);
 assert.ok(audit.every(row=>row.branch_id===branch));
 assert.equal(audit[1].after_data.branch_id,branch);
 assert.equal(audit[2].after_data.employee_id,bob);
 assert.ok(audit.every(row=>!('email' in row.after_data)&&!('phone' in row.after_data)&&!('message' in row.after_data)),
   'audit events must not copy applicant PII');
 await identity(bob,'authenticated');
 await assert.rejects(()=>db.query(`select public.recruitment_action('prepare_employee',jsonb_build_object(
  'request_id',gen_random_uuid(),'application_id',$1::uuid,'user_id',$2::uuid,'branch_id',$3::uuid,
  'salary',12000,'commission_percent',5,'currency','EGP','starts_on',current_date))`,[application,alice,branch]),
  /Active owner required/,'employees cannot prepare a second employee');
 await identity(owner,'postgres');
});
await test('recruitment CV malware results are owner-readable, service-written, append-only and idempotent',async()=>{
 const branch=await scalar('select default_branch_id()');
 const job='00000000-0000-4000-8000-000000000cc1',application='00000000-0000-4000-8000-000000000cc2';
 const request='00000000-0000-4000-8000-000000000cc3',digest='a'.repeat(64);
 await identity(owner,'postgres');
 await db.query(`insert into private.recruitment_jobs(id,title_ar,title_en,details_ar,details_en,branch_id,created_by)
  values($1,'سيرة اختبار','CV scan fixture','متطلبات الاختبار','Test requirements',$2,$3)`,[job,branch,owner]);
 await db.query(`insert into private.recruitment_applications(id,job_id,name,email,message)
  values($1,$2,'Synthetic CV candidate','cv-scan@example.test','Synthetic only')`,[application,job]);
 await db.query(`insert into private.recruitment_cv(application_id,capability_hash,state,object_path,size_bytes,sha256,claimed_at,uploaded_at)
  values($1,$2,'quarantined_unscanned',$3,128,$4,clock_timestamp(),clock_timestamp())`,[application,'b'.repeat(64),`${application}/${digest}.pdf`,digest]);
 await identity(owner,'authenticated');
 const before=await scalar('select public.owner_recruitment_cv($1)',[application]);
 assert.equal(before.state,'quarantined_unscanned');
 assert.equal(before.scan,null);
 await assert.rejects(()=>db.query(`select public.record_recruitment_cv_scan($1,$2,$3,$4,'clean','ClamAV','1.4','27750')`,[request,application,owner,digest]),/permission denied/,
  'authenticated owner must not forge scanner receipts');
 await identity(employee,'service_role');
 const clean=await scalar(`select public.record_recruitment_cv_scan($1,$2,$3,$4,'clean','ClamAV','1.4.2','27750')`,[request,application,owner,digest]);
 assert.equal(clean.state,'quarantined_clean');assert.equal(clean.idempotent_replay,false);
 const replay=await scalar(`select public.record_recruitment_cv_scan($1,$2,$3,$4,'clean','ClamAV','1.4.2','27750')`,[request,application,owner,digest]);
 assert.equal(replay.idempotent_replay,true);
 await assert.rejects(()=>db.query(`select public.record_recruitment_cv_scan($1,$2,$3,$4,'infected','ClamAV','1.4.2','27750')`,[request,application,owner,digest]),/reused with different result/);
 await assert.rejects(()=>db.query('select * from private.recruitment_cv_scan_events'),/permission denied/,
  'service role must write receipts only through the private RPC');
 await identity(owner,'postgres');
 assert.equal(await scalar("select count(*) from private.recruitment_cv_scan_events where application_id=$1",[application]),1);
 const infectedRequest='00000000-0000-4000-8000-000000000cc4';
 await identity(employee,'service_role');
 const infected=await scalar(`select public.record_recruitment_cv_scan($1,$2,$3,$4,'infected','ClamAV','1.4.2','27751')`,[infectedRequest,application,owner,digest]);
 assert.equal(infected.state,'quarantined_infected');
 await identity(owner,'authenticated');
 const result=await scalar('select public.owner_recruitment_cv($1)',[application]);
 assert.equal(result.state,'quarantined_infected');
 assert.equal(result.scan.outcome,'infected');assert.equal(result.scan.signature_version,'27751');
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.owner_recruitment_cv($1)',[application]),/Active owner required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.owner_recruitment_cv($1)',[application]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.record_recruitment_cv_scan(uuid,uuid,uuid,text,text,text,text,text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('service_role','public.record_recruitment_cv_scan(uuid,uuid,uuid,text,text,text,text,text)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','public.owner_recruitment_cv(uuid)','execute')"),false);
 await identity(owner,'postgres');
 await assert.rejects(()=>db.exec(`update private.recruitment_cv_scan_events set outcome='clean' where request_id='${infectedRequest}'`),/append-only/);
 await identity(owner,'postgres');
});
await test('owner sync health reports recorded queue failures without exposing identities or error text',async()=>{
 assert.equal(await scalar("select provolatile from pg_proc where oid='private.owner_sync_queue_health(uuid)'::regprocedure"),'v',
  'the row-locking authorization guard requires a read-write PostgREST transaction');
 assert.equal(await scalar("select provolatile from pg_proc where oid='public.get_owner_sync_queue_health(uuid)'::regprocedure"),'v',
  'the public RPC wrapper must preserve the write-capable transaction mode');
 const branch=await scalar("select branch_id from public.business_invoices where invoice_id='QR-INV'");
 await identity(owner,'postgres');
 const notification=await scalar(`insert into private.customer_operational_notifications(
  customer_id,branch_id,event_type,source_kind,source_id,event_key,payload)
  values($1,$2,'booking_received','booking',gen_random_uuid(),'qa-sync-health-'||gen_random_uuid()::text,'{}'::jsonb)
  returning notification_id`,[alice,branch]);
 await db.query(`insert into private.customer_operational_push_outbox(
  notification_id,customer_id,state,attempt_count,next_attempt_at,error_code)
  values($1,$2,'failed',3,clock_timestamp(),'provider_failure')`,[notification,alice]);
 const printJob=await scalar(`insert into public.business_print_jobs(
  job_id,invoice_id,branch_id,purpose,requested_by,status,attempt_count,last_error)
  values(gen_random_uuid(),'QR-INV',$1,'manual',$2,'failed',2,'print_driver_failure_secret')
  returning job_id`,[branch,owner]);
 await db.query(`insert into public.business_print_attempts(
  job_id,attempt_number,actor_id,finished_at,outcome,error_code)
  values($1,1,$2,clock_timestamp(),'failed','print_driver_failure_secret'),
        ($1,2,$2,clock_timestamp(),'failed','print_driver_failure_secret')`,[printJob,owner]);
 await identity(owner,'authenticated');
 const report=await scalar('select public.get_owner_sync_queue_health($1)',[branch]);
 assert.equal(report.scope,'queue_state_counts_only');
 assert.equal(report.branch_id,branch);
 assert.equal(report.queues.customer_push.state,'needs_review');
 assert.equal(report.queues.customer_push.failed_count,1);
 const distinctFailedPrintJobs=Number(await scalar(`select count(distinct job_id)
  from public.business_print_jobs where branch_id=$1 and status='failed'`,[branch]));
 assert.equal(report.queues.receipt_print.failed_count,distinctFailedPrintJobs,
  'print retry attempts must not inflate failed job counts');
 assert.equal(JSON.stringify(report).includes(alice),false,'customer identity must not be exposed');
 assert.equal(JSON.stringify(report).includes('provider_failure'),false,'provider error text/code must not be exposed');
 assert.equal(JSON.stringify(report).includes('print_driver_failure_secret'),false,'printer error text must not be exposed');
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_sync_queue_health($1)',[branch]),/Current owner session required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_sync_queue_health($1)',[branch]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_sync_queue_health(uuid)','execute')"),false);
 await identity(owner,'postgres');
});
await test('authenticated clients cannot write loyalty points directly; server posting remains the only path',async()=>{
 assert.equal(await scalar("select has_table_privilege('authenticated','public.business_loyalty_transactions','insert')"),false,
  'loyalty points must not be directly insertable by signed-in clients');
 assert.equal(await scalar("select count(*) from pg_policies where schemaname='public' and tablename='business_loyalty_transactions' and policyname='Managers award or redeem points'"),0,
  'the legacy role-only insert policy is removed');
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query(`insert into public.business_loyalty_transactions(customer_id,points,reason)
  values($1,999,'synthetic direct-write attempt')`,[alice]),/permission denied/);
 await identity(owner,'postgres');
 assert.equal(await scalar("select has_function_privilege('authenticated','public.finalize_service_loyalty(uuid,uuid,text)','execute')"),false,
  'the internal legacy posting function stays unavailable to clients');
 assert.equal(await scalar("select has_function_privilege('authenticated','public.reverse_service_loyalty(uuid,uuid,text)','execute')"),false,
  'the internal loyalty reversal function stays unavailable to clients');
});
await test('owner employee service evidence is branch-scoped, owner-only and suppresses small review samples',async()=>{
 await identity(owner,'authenticated');
 const report=await scalar(`select public.get_owner_employee_service_evidence(current_date-1,current_date)`);
 assert.equal(report.scope,'active_default_branch');
 assert.equal(report.review_minimum_sample,3);
 assert.equal(report.basis,'assigned_completed_bookings_and_voluntary_employee_reviews');
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.get_owner_employee_service_evidence(date,date)'::regprocedure"),true,
  'legacy public endpoint must be SECURITY INVOKER');
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_employee_service_evidence(date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_employee_service_evidence_default_branch_live(date,date)','execute')"),true,
  'authenticated reaches only the owner-checking private boundary');
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_employee_service_evidence(date,date)','execute')"),false,
  'authenticated cannot invoke the private aggregate directly');
 assert.equal(JSON.stringify(report).includes(alice),false,'customer identity must not be returned');
 for(const row of report.employees){
  if(row.review_count<3){assert.equal(row.average_stars,null);assert.equal(row.rating_suppressed,true);}
  else {assert.equal(typeof row.average_stars,'number');assert.equal(row.rating_suppressed,false);}
 }
 assert.equal(report.employees.some(x=>x.employee_id===employee),true,'branch employee should be present');
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query(`select public.get_owner_employee_service_evidence(current_date-1,current_date)`),/Current owner session required/);
 await identity('','anon');
 await assert.rejects(()=>db.query(`select public.get_owner_employee_service_evidence(current_date-1,current_date)`),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_employee_service_evidence(date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_employee_service_evidence(date,date)','execute')"),false);
 await identity(owner,'postgres');
});
await test('selected-branch employee evidence follows branch assignments and is owner-only',async()=>{
 const defaultBranch=await scalar('select default_branch_id()');
 const otherBranch='00000000-0000-4000-8000-0000000000b2';
 const otherEmployee='00000000-0000-4000-8000-0000000000e2';
 await identity(owner,'postgres');
 await db.query(`insert into public.business_branches(branch_id,name_ar,name_en,is_default)
   values($1,'فرع الأدلة الثاني','Evidence branch two',false)`,[otherBranch]);
 await db.query('insert into auth.users values ($1)',[otherEmployee]);
 await db.query('insert into public.staff_profiles(user_id,full_name,role) values($1,$2,$3)',
   [otherEmployee,'Other branch technician','employee']);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',
   [otherEmployee,otherBranch]);

 await identity(owner,'authenticated');
 const primary=await scalar(`select public.get_owner_employee_service_evidence_for_branch($1,current_date-1,current_date)`,[defaultBranch]);
 assert.equal(primary.scope,'selected_active_branch');
 assert.equal(primary.branch_id,defaultBranch);
 assert.equal(primary.employees.some(row=>row.employee_id===employee),true);
 assert.equal(primary.employees.some(row=>row.employee_id===otherEmployee),false,
   'employees from other branches must not leak into the selected branch');
 const secondary=await scalar(`select public.get_owner_employee_service_evidence_for_branch($1,current_date-1,current_date)`,[otherBranch]);
 assert.equal(secondary.scope,'selected_active_branch');
 assert.equal(secondary.branch_id,otherBranch);
 assert.equal(secondary.employees.some(row=>row.employee_id===otherEmployee),true);
 assert.equal(secondary.employees.some(row=>row.employee_id===employee),false,
   'employees without access to the selected branch must be excluded');
 assert.equal(JSON.stringify(secondary).includes(alice),false,'customer identities must not be exposed');

 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query(`select public.get_owner_employee_service_evidence_for_branch($1,current_date-1,current_date)`,[otherBranch]),/Current owner session required/);
 await identity('','anon');
 await assert.rejects(()=>db.query(`select public.get_owner_employee_service_evidence_for_branch($1,current_date-1,current_date)`,[otherBranch]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_employee_service_evidence_for_branch(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_employee_service_evidence_for_branch(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_employee_service_evidence_for_branch_live(uuid,date,date)','execute')"),true,
   'authenticated execution is limited to the owner-checking live wrapper');
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query(`select public.get_owner_employee_service_evidence_for_branch($1,current_date-1,current_date)`,['00000000-0000-4000-8000-0000000000ff']),/Active branch required/);
 await identity(owner,'postgres');
});
await test('service quality templates stay private, branch-scoped, versioned and owner-managed',async()=>{
 const branch=await scalar('select branch_id from public.business_catalog_items where item_id=$1',[service]);
 const template='00000000-0000-4000-8000-000000009901';
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='private.service_quality_service_templates'::regclass"),true);
 assert.equal(Number(await scalar("select count(*) from pg_policies where schemaname='private' and tablename='service_quality_service_templates'")),0);
 for(const role of ['anon','authenticated','service_role']){
  assert.equal(await scalar('select has_table_privilege($1,$2,\'select\')',[role,'private.service_quality_service_templates']),false);
  assert.equal(await scalar('select has_table_privilege($1,$2,\'insert\')',[role,'private.service_quality_service_templates']),false);
 }
 for(const fn of [
  'public.get_quality_service_options(uuid)',
  'public.get_quality_service_template(uuid,uuid)',
  'public.save_quality_service_template(uuid,uuid,uuid,integer,boolean,jsonb,text)',
  'public.submit_service_quality_steps(uuid,uuid,jsonb,jsonb,text)',
  'public.get_owner_service_quality_patterns(uuid,date,date)',
 ]){
  assert.equal(await scalar('select not prosecdef from pg_proc where oid=$1::regprocedure',[fn]),true,`${fn} must remain invoker-only`);
  assert.equal(await scalar('select has_function_privilege(\'anon\',$1,\'execute\')',[fn]),false,`${fn} denies anon`);
  assert.equal(await scalar('select has_function_privilege(\'authenticated\',$1,\'execute\')',[fn]),true,`${fn} remains available to signed-in screens`);
 }
 assert.equal(await scalar("select prosecdef and 'search_path=pg_catalog'=any(proconfig) from pg_proc where oid='private.save_quality_service_template(uuid,uuid,uuid,integer,boolean,jsonb,text)'::regprocedure"),true);
 assert.equal(await scalar("select prosecdef and 'search_path=pg_catalog'=any(proconfig) from pg_proc where oid='private.owner_service_quality_patterns_live(uuid,date,date)'::regprocedure"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_service_quality_patterns(uuid,date,date)','execute')"),false,'authenticated may only enter through the owner-checking wrapper');
 await identity(owner,'authenticated');
 const options=await scalar('select public.get_quality_service_options($1)',[branch]);
 assert.equal(options.branch_id,branch);
 assert.equal(options.services.some(x=>x.service_item_id===service),true);
 const items=[{id:'body',ar:'فحص الهيكل',en:'Inspect the body'}];
 const saved=await scalar('select public.save_quality_service_template($1,$2,$3,0,true,$4,$5)',[template,branch,service,JSON.stringify(items),'Synthetic service checklist']);
 assert.equal(saved.version,1);
 assert.equal(saved.replayed,false);
 const current=await scalar('select public.get_quality_service_template($1,$2)',[branch,service]);
 assert.equal(current.version,1);assert.equal(current.enabled,true);assert.deepEqual(current.items,[{...items[0],safety_critical:true}]);assert.equal(current.future_starts_only,true);
 const replay=await scalar('select public.save_quality_service_template($1,$2,$3,0,true,$4,$5)',[template,branch,service,JSON.stringify(items),'Synthetic service checklist']);
 assert.equal(replay.version,1);assert.equal(replay.replayed,true);
 await assert.rejects(()=>db.query('select public.save_quality_service_template($1,$2,$3,0,true,$4,$5)',[template,branch,service,JSON.stringify(items),'Changed reused request']),/Service checklist command conflicts/);
 await assert.rejects(()=>db.query('select public.save_quality_service_template(gen_random_uuid(),$1,$2,0,true,$3,$4)',[branch,service,JSON.stringify(items),'Stale version']),/Service checklist version changed/);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.save_quality_service_template(gen_random_uuid(),$1,$2,1,true,$3,$4)',[branch,service,JSON.stringify(items),'Worker attempt']),/Quality permission required/);
 await identity('','anon');
 assert.equal(await scalar("select has_function_privilege('anon','public.save_quality_service_template(uuid,uuid,uuid,integer,boolean,jsonb,text)','execute')"),false);
 await identity(owner,'postgres');
});
await test('owner evidence proposals can be deferred without mutating the evidence snapshot',async()=>{
 const task='00000000-0000-4000-8000-0000000000d1';
 const request='00000000-0000-4000-8000-0000000000d2';
 const nextRequest='00000000-0000-4000-8000-0000000000d3';
 const evidence={metrics:[{code:'active_products',value:3,unit:'count'}]};
 const branch=await scalar('select default_branch_id()');
 assert.equal(await scalar("select pg_get_constraintdef(oid) like '%deferred%' from pg_constraint where conrelid='private.owner_evidence_tasks'::regclass and conname='owner_evidence_tasks_state_check'"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.save_owner_evidence_task(uuid,text,date,date,uuid,integer,text,text)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','public.save_owner_evidence_task(uuid,text,date,date,uuid,integer,text,text)','execute')"),false);
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.save_owner_evidence_task(uuid,text,date,date,uuid,integer,text,text)'::regprocedure"),true);
 assert.equal(await scalar("select prosecdef and 'search_path=pg_catalog'=any(proconfig) from pg_proc where oid='private.save_owner_evidence_task(uuid,text,date,date,uuid,integer,text,text)'::regprocedure"),true);
 await identity(owner,'postgres');
 await db.query(`insert into private.owner_evidence_tasks(task_id,action,period_from,period_to,branch_id,evidence,evidence_hash,state,version,created_by,updated_by)
   values($1,'verify_stock_counts',current_date-14,current_date-1,$2,$3::jsonb,md5(($3::jsonb)::text),'proposed',1,$4,$4)`,
   [task,branch,JSON.stringify(evidence),owner]);
 await identity(owner,'authenticated');
 const result=await scalar(`select public.save_owner_evidence_task($1,'verify_stock_counts',current_date-14,current_date-1,$2,1,'deferred','Wait for current period')`,[request,task]);
 assert.equal(result.state,'deferred');
 assert.equal(result.version,2);
 assert.equal(result.evidence.metrics[0].value,3,'deferral preserves the original evidence snapshot');
 const retry=await scalar(`select public.save_owner_evidence_task($1,'verify_stock_counts',current_date-14,current_date-1,$2,1,'deferred','Wait for current period')`,[request,task]);
 assert.deepEqual(retry,result,'exact retry returns the same saved outcome');
 await assert.rejects(()=>db.query(`select public.save_owner_evidence_task($1,'verify_stock_counts',current_date-14,current_date-1,$2,2,'approved','Approve old evidence')`,[nextRequest,task]),/Invalid review transition/);
 const history=await scalar('select public.get_owner_evidence_task_history($1)',[task]);
 assert.equal(history.length,1);
 assert.equal(history[0].before_state,'proposed');
 assert.equal(history[0].after_state,'deferred');
 assert.equal(history[0].reason,'Wait for current period');
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query(`select public.save_owner_evidence_task($1,'verify_stock_counts',current_date-14,current_date-1,$2,1,'deferred','Worker attempt')`,[nextRequest,task]),/Current owner session required/);
 await identity(owner,'postgres');
});
await test('owner recurring service delays and complaints are branch-scoped, sample-gated and identity-free',async()=>{
 await db.exec('begin');
 try{
  const branch=await scalar('select default_branch_id()');
  const item=await scalar(`insert into public.business_catalog_items(branch_id,item_type,name,name_en,price,duration_minutes,resource_key,is_active,is_public)
   values($1,'service','Synthetic delay complaint service','Synthetic delay complaint service',100,30,'wash',true,true) returning item_id`,[branch]);
  const vehicleClass=await scalar('select vehicle_class_code from public.vehicles where id=$1',[vehicle]);
  await db.query(`insert into private.business_service_vehicle_prices(branch_id,item_id,class_code,price,updated_by)
   values($1,$2,$3,100,$4)`,[branch,item,vehicleClass,owner]);
  const currentFrom=await scalar('select (current_date-1)::text');
  const currentTo=await scalar('select current_date::text');
  await db.query('alter table public.bookings disable trigger z_enforce_booking_capacity');
  await db.query('alter table public.bookings disable trigger guard_service_work_insert');
  const visits=[];
  for(const period of ['previous','current'])for(let n=0;n<5;n++){
   const day=period==='previous'
    ? await scalar(`select (current_date-3+($1::integer/3))::text`,[n])
    : await scalar(`select (current_date-1+($1::integer/3))::text`,[n]);
   const time=`${String(8+n).padStart(2,'0')}:00`;
   const booking=await scalar(`insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status,duration_minutes,resource_key,quoted_price)
    values(gen_random_uuid(),$1,$2,$3,$4,'Synthetic operational visit',$5::date,$6::time,'completed',30,'wash',100) returning id`,[alice,branch,vehicle,item,day,time]);
   visits.push({period,day,time,booking});
  }
  await db.query('alter table public.bookings enable trigger z_enforce_booking_capacity');
  await db.query('alter table public.bookings enable trigger guard_service_work_insert');
  await identity(employee,'postgres');
  for(const visit of visits){
   const late=visit.period==='current'?15:0;
   const started=await scalar(`select (($1::date+$2::time) at time zone 'Africa/Cairo')+make_interval(mins=>$3)`,[visit.day,visit.time,late]);
   const ended=await scalar(`select $1::timestamptz+interval '25 minutes'`,[started]);
   const startEvent=await scalar(`insert into private.service_resource_events(event_id,request_id,actor_id,source_kind,booking_id,action,payload,occurred_at,creator_xid)
    values(gen_random_uuid(),gen_random_uuid(),$1,'booking',$2,'start','{}'::jsonb,$3,txid_current()) returning event_id`,[employee,visit.booking,started]);
   await db.query(`insert into private.service_resource_spans(span_id,source_kind,booking_id,branch_id,resource_key,duration_minutes,started_at,expected_end_at,start_event_id)
    values(gen_random_uuid(),'booking',$1,$2,'wash',30,$3,$3::timestamptz+interval '30 minutes',$4)`,[visit.booking,branch,started,startEvent]);
   const endEvent=await scalar(`insert into private.service_resource_events(event_id,request_id,actor_id,source_kind,booking_id,action,payload,occurred_at,creator_xid)
    values(gen_random_uuid(),gen_random_uuid(),$1,'booking',$2,'complete','{}'::jsonb,$3,txid_current()) returning event_id`,[employee,visit.booking,ended]);
   await db.query('update private.service_resource_spans set ended_at=$1,end_event_id=$2 where booking_id=$3',[ended,endEvent,visit.booking]);
  }
  for(let n=0;n<2;n++){
   const visit=visits.find((row)=>row.period==='current'&&row.booking);
   const reference=`QA-OPS-${n}-${await scalar('select gen_random_uuid()')}`;
   await db.query(`insert into public.customer_complaints(complaint_id,reference,request_id,customer_id,booking_id,branch_id,details,created_at)
    values(gen_random_uuid(),$1,gen_random_uuid(),$2,$3,$4,$5,((current_date::timestamp+interval '12 hours') at time zone 'Africa/Cairo'))`,[
     reference,alice,visit.booking,branch,`Synthetic private complaint narrative ${n}`]);
  }
  await identity(owner,'authenticated');
  const report=await scalar('select public.get_owner_service_operations_patterns($1,$2::date,$3::date)',[branch,currentFrom,currentTo]);
  assert.equal(report.scope,'selected_active_branch');assert.equal(report.minimum_sample,5);
  assert.equal(report.comparison_period.from,await scalar('select (current_date-3)::text'));
  assert.equal(report.comparison_period.to,await scalar('select (current_date-2)::text'));
  const row=report.services.find((entry)=>entry.service_item_id===item);
  assert.ok(row,'synthetic service should meet both comparison sample minimums');
  assert.equal(row.delay.previous_samples,5);assert.ok(row.delay.current_samples>=5);
  assert.equal(row.delay.previous_late_starts,0);assert.equal(row.delay.current_late_starts,5);
  assert.ok(Number(row.delay.current_median_delay_minutes)>Number(row.delay.previous_median_delay_minutes));
  assert.equal(row.complaints.previous_count,0);assert.equal(row.complaints.current_count,2);
  assert.equal(Number(row.complaints.current_per_100_completed),40);
  assert.ok(report.recommendations.some((entry)=>entry.code==='review_service_scheduling_and_team_coverage'));
  assert.ok(report.recommendations.some((entry)=>entry.code==='review_service_handling_and_team_training'));
  const json=JSON.stringify(report);
  assert.equal(json.includes(alice),false,'customer identity is never returned');
  assert.equal(json.includes(employee),false,'employee identity is never returned');
  assert.equal(json.includes('Synthetic private complaint narrative'),false,'complaint narratives are never read into the report');
  assert.equal(await scalar("select relrowsecurity from pg_class where oid='public.customer_complaints'::regclass"),true);
  assert.equal(await scalar("select has_table_privilege('authenticated','public.customer_complaints','select')"),true,'owners see complaint rows only through the existing complaint-management RLS policy, not the analyzer');
  assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.get_owner_service_operations_patterns(uuid,date,date)'::regprocedure"),true);
  assert.equal(await scalar("select prosecdef and 'search_path=pg_catalog'=any(proconfig) from pg_proc where oid='private.owner_service_operations_patterns_live(uuid,date,date)'::regprocedure"),true);
  assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_service_operations_patterns(uuid,date,date)','execute')"),false);
  await identity(employee,'authenticated');
  await db.exec('savepoint service_operations_employee_denied');
  await assert.rejects(()=>db.query('select public.get_owner_service_operations_patterns($1,$2::date,$3::date)',[branch,currentFrom,currentTo]),/Current owner session required/);
  await db.exec('rollback to savepoint service_operations_employee_denied');await db.exec('release savepoint service_operations_employee_denied');
  await identity('','anon');
  assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_service_operations_patterns(uuid,date,date)','execute')"),false);
  await db.exec('savepoint service_operations_anon_denied');
  await assert.rejects(()=>db.query('select public.get_owner_service_operations_patterns($1,$2::date,$3::date)',[branch,currentFrom,currentTo]),/permission denied/);
  await db.exec('rollback to savepoint service_operations_anon_denied');await db.exec('release savepoint service_operations_anon_denied');
 }finally{
  await db.exec('rollback');
  await identity(owner,'postgres');
 }
});
await test('offline customer history runtime is owner-controlled, default-off, audited and consent-gated',async()=>{
 const enableRequest='00000000-0000-4000-8000-0000000000e1';
 const staleRequest='00000000-0000-4000-8000-0000000000e2';
 const disableRequest='00000000-0000-4000-8000-0000000000e3';
 assert.equal(await scalar("select enabled from private.offline_history_runtime where id"),false);
 assert.equal(Number(await scalar("select version from private.offline_history_runtime where id")),1);
 for(const fn of ['public.get_offline_history_runtime_context()','public.set_offline_history_runtime(uuid,boolean,bigint,text,boolean)']){
  assert.equal(await scalar('select not prosecdef from pg_proc where oid=$1::regprocedure',[fn]),true,fn+' must stay an invoker wrapper');
  assert.equal(await scalar('select has_function_privilege(\'authenticated\',$1,\'execute\')',[fn]),true,fn+' must be callable by the signed-in owner UI');
  assert.equal(await scalar('select not has_function_privilege(\'anon\',$1,\'execute\')',[fn]),true,fn+' must deny anonymous callers');
 }
 assert.equal(await scalar("select prosecdef and 'search_path=pg_catalog'=any(proconfig) from pg_proc where oid='private.set_offline_history_runtime(uuid,boolean,bigint,text,boolean)'::regprocedure"),true);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.offline_history_runtime_events','select')"),false);
 assert.equal(await scalar("select has_table_privilege('anon','private.offline_history_runtime_events','select')"),false);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_offline_history_runtime_context()'),/Active owner required/);
 await assert.rejects(()=>db.query('select public.set_offline_history_runtime($1,true,1,$2,true)',[enableRequest,'Employee attempt reason']),/Active owner required/);
 await identity(owner,'authenticated');
 const initial=await scalar('select public.get_offline_history_runtime_context()');
 assert.equal(initial.enabled,false);assert.equal(initial.version,1);
 assert.equal(initial.customer_history_consent_required,true);
 assert.equal(initial.points_consent_is_separate,true);
 assert.equal(initial.redemption_enabled,false);
 const enabled=await scalar('select public.set_offline_history_runtime($1,true,1,$2,true)',[enableRequest,'Enable after privacy review']);
 assert.equal(enabled.enabled,true);assert.equal(enabled.version,2);assert.equal(enabled.changed,true);assert.equal(enabled.replayed,false);
 const replay=await scalar('select public.set_offline_history_runtime($1,true,1,$2,true)',[enableRequest,'Enable after privacy review']);
 assert.equal(replay.enabled,true);assert.equal(replay.version,2);assert.equal(replay.replayed,true);
 await assert.rejects(()=>db.query('select public.set_offline_history_runtime($1,false,1,$2,true)',[enableRequest,'Changed request payload']),/conflicts with its original payload/);
 await assert.rejects(()=>db.query('select public.set_offline_history_runtime($1,false,1,$2,true)',[staleRequest,'Try stale owner version']),/settings changed; refresh/);
 const disabled=await scalar('select public.set_offline_history_runtime($1,false,2,$2,true)',[disableRequest,'Disable after acceptance test']);
 assert.equal(disabled.enabled,false);assert.equal(disabled.version,3);assert.equal(disabled.changed,true);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from private.offline_history_runtime_events')),2,'exact retry cannot duplicate the audit event');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where entity='offline_history_runtime' and action in ('owner_offline_history_access_enabled','owner_offline_history_access_disabled')")),2);
 assert.equal(await scalar("select before_data->>'enabled' from public.business_audit_log where entity_id=$1",[enableRequest]),'false');
 assert.equal(await scalar("select after_data->>'enabled' from public.business_audit_log where entity_id=$1",[enableRequest]),'true');
 const consentPatch=await scalar("select pg_get_functiondef('private.request_offline_customer_claim(uuid,uuid,text,text,jsonb)'::regprocedure)");
 assert.match(consentPatch,/offline-claim-v1/);assert.match(consentPatch,/offline-claim-v2/);
 await identity(owner,'postgres');
 const flags=await scalar('select private.offline_claim_flags()');
 assert.equal(flags.reader_bridge_implemented,true);
 assert.equal(flags.history_visible,false);
 assert.equal(flags.wallet_access,false);
 assert.equal(flags.guest_redemption,false);
 await identity('','anon');
 assert.equal(await scalar("select has_function_privilege('anon','public.get_offline_history_runtime_context()','execute')"),false);
});
await test('cross-module branch isolation matrix keeps staff reads and writes in assigned branches',async()=>{
 const unprotectedBranchTables=await rows(`select c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public' and c.relkind in ('r','p') and exists(
     select 1 from pg_attribute a where a.attrelid=c.oid and a.attname='branch_id' and a.attnum>0 and not a.attisdropped)
     and not c.relrowsecurity order by c.relname`);
 assert.deepEqual(unprotectedBranchTables,[],
   'every public tenant table with a branch key retains row-level security');
 const branchA=await scalar('select default_branch_id()');
 const branchB='00000000-0000-4000-8000-0000000000f1';
 const manager='00000000-0000-4000-8000-0000000000f2';
 const worker='00000000-0000-4000-8000-0000000000f3';
 const foreignItem='00000000-0000-4000-8000-0000000000f4';
 const ownItem='00000000-0000-4000-8000-0000000000f7';
 const invoiceA='BRANCH-MATRIX-A';
 const invoiceB='BRANCH-MATRIX-B';
 await db.exec('begin');
 await identity(owner,'postgres');
 await db.query(`insert into public.business_branches(branch_id,name_ar,name_en,is_default)
   values($1,'فرع مصفوفة العزل','Isolation matrix branch',false)`,[branchB]);
 await db.query('insert into auth.users values($1),($2)',[manager,worker]);
 await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id in ($1,$2)',[manager,worker]);
 await db.query(`insert into public.staff_profiles(user_id,full_name,role,permissions) values
   ($1,'Matrix branch manager','manager','{"cashier":true,"booking_management":true,"inventory":true,"financial_reports":true}'::jsonb),
   ($2,'Matrix branch employee','employee','{}'::jsonb)`,[manager,worker]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id,can_edit_prices) values($1,$2,true),($3,$2,false)',[manager,branchA,worker]);
 await db.query(`insert into public.business_catalog_items(item_id,branch_id,item_type,name,price,stock_quantity)
   values($1,$2,'product','Foreign branch matrix item',17,4)`,[foreignItem,branchB]);
 await db.query(`insert into public.business_catalog_items(item_id,branch_id,item_type,name,price,stock_quantity)
   values($1,$2,'product','Assigned branch matrix item',13,2)`,[ownItem,branchA]);
 await db.query(`insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id) values
   (gen_random_uuid(),$1,$2,'count',0,2,'Synthetic branch matrix stock row',$4),
   (gen_random_uuid(),$3,$5,'count',0,4,'Synthetic branch matrix stock row',$4)`,[branchA,ownItem,branchB,owner,foreignItem]);
 await db.query(`insert into public.business_invoices(invoice_id,service_name,total,branch_id,issued_at) values
   ($1,'Matrix branch A synthetic invoice',31,$2,'2040-02-01 10:10+02'),
   ($3,'Matrix branch B synthetic invoice',79,$4,'2040-02-01 10:10+02')`,[invoiceA,branchA,invoiceB,branchB]);
 sessionFor.set(manager,'00000000-0000-4000-8000-0000000000f5');
 sessionFor.set(worker,'00000000-0000-4000-8000-0000000000f6');
 await identity(manager,'authenticated');
 for(const [guard,expected] of [
   ['private.can_access_branch',true],['private.can_cashier_branch',true],
   ['private.can_inventory_branch',true],['private.can_manage_finance_branch',true],
 ]) assert.equal(await scalar(`select ${guard}($1)`,[branchA]),expected,`${guard} permits the assigned branch`);
 assert.equal(await scalar('select private.can_price_branch($1)',[branchA]),true,
   'price-edit membership is branch-specific and explicitly granted');
 for(const guard of ['private.can_access_branch','private.can_cashier_branch','private.can_inventory_branch'])
   assert.equal(await scalar(`select ${guard}($1)`,[branchB]),false,`${guard} rejects the unassigned branch`);
 assert.equal(await scalar('select private.can_price_branch($1)',[branchB]),false,
   'price-edit grant does not transfer to a different branch');
 assert.equal(await scalar('select private.can_manage_finance_branch($1,false)',[branchB]),false,
   'finance capability does not cross the manager branch assignment');
 assert.equal(await scalar('select count(*) from public.staff_branch_access where branch_id=$1',[branchB]),0,
   'staff membership reads cannot reveal foreign branch assignments');
 assert.equal(Number(await scalar('select count(*) from public.business_inventory_movements where branch_id=$1 and item_id=$2',[branchA,ownItem])),1,
   'inventory readers can see the assigned branch ledger');
 assert.equal(Number(await scalar('select count(*) from public.business_inventory_movements where branch_id=$1 and item_id=$2',[branchB,foreignItem])),0,
   'inventory RLS hides the unassigned branch ledger');
 const updateForeign=await rows(`update public.business_catalog_items set price=price+1 where item_id=$1 returning item_id`,[foreignItem]);
 assert.equal(updateForeign.length,0,'catalog mutation cannot cross the assigned branch');
 const rejectWithSavepoint=async(run,pattern)=>{
   await db.exec('savepoint branch_matrix_failure');
   try { await assert.rejects(run,pattern); }
   finally { await db.exec('rollback to savepoint branch_matrix_failure'); await db.exec('release savepoint branch_matrix_failure'); }
 };
 await rejectWithSavepoint(()=>db.query('select public.list_cashier_existing_bookings($1)',[branchB]),/Scoped cashier branch access required/);
 await rejectWithSavepoint(()=>db.query('select public.get_owner_inventory_cost_context($1,current_date,current_date)',[branchB]),/Owner inventory cost report access/);
 await rejectWithSavepoint(()=>db.query("select public.get_owner_sales_window('2040-02-01 10:00','2040-02-01 11:00',$1)",[branchB]),/owner/i);

 await identity(worker,'authenticated');
 assert.equal(await scalar('select private.can_access_branch($1)',[branchA]),true);
 assert.equal(await scalar('select private.can_access_branch($1)',[branchB]),false);
 assert.equal(await scalar('select private.can_cashier_branch($1)',[branchA]),false,
   'employee role without cashier grant cannot enter branch POS');
 assert.equal(await scalar('select private.can_inventory_branch($1)',[branchA]),false,
   'employee role cannot read the purchasing ledger from a membership alone');
 const employeeOrders=await scalar('select count(*) from public.business_orders where branch_id=$1',[branchB]);
 assert.equal(Number(employeeOrders),0,'branch-bound staff row policies hide the other branch operational rows');

 await identity(owner,'authenticated');
 const reportA=await scalar("select public.get_owner_sales_window('2040-02-01 10:00','2040-02-01 11:00',$1)",[branchA]);
 const reportB=await scalar("select public.get_owner_sales_window('2040-02-01 10:00','2040-02-01 11:00',$1)",[branchB]);
 assert.equal(Number(reportA.net_billed),31,'owner switching to branch A returns only branch A financial data');
 assert.equal(Number(reportB.net_billed),79,'owner switching to branch B returns only branch B financial data');
 await db.exec('rollback');
 await identity('','postgres');
});

await test('offline claim accepts accurate v2 identity consent and preserves exact v1 retries',async()=>{
 const v1Request='00000000-0000-4000-8000-0000000000e4';
 const v2Request='00000000-0000-4000-8000-0000000000e5';
 const v1Receipt='00000000-0000-4000-8000-0000000000e6';
 const v2Receipt='00000000-0000-4000-8000-0000000000e7';
 await identity(owner,'postgres');
 const v1Text=await scalar("select private.offline_claim_notice('en')");
 const v2Text=await scalar("select private.offline_claim_notice_v2('en')");
 assert.match(v2Text,/does not prove ownership of the phone number/);
 assert.match(v2Text,/separate consent in the app/);
 assert.match(v2Text,/never authorizes redemption/);
 await identity(alice,'authenticated');
 const v1=await scalar("select public.request_offline_customer_claim($1,$2,null,'lost_secret_review',$3::jsonb)",[
  v1Request,v1Receipt,JSON.stringify({accepted:true,version:'offline-claim-v1',text:v1Text,language:'en'})]);
 const v2=await scalar("select public.request_offline_customer_claim($1,$2,null,'lost_secret_review',$3::jsonb)",[
  v2Request,v2Receipt,JSON.stringify({accepted:true,version:'offline-claim-v2',text:v2Text,language:'en'})]);
 assert.equal(v1.status,'pending_owner_review');
 assert.equal(v2.status,'pending_owner_review');
 assert.equal(v1.capabilities.reader_bridge_implemented,true);
 assert.equal(v2.capabilities.history_visible,false);
 assert.equal(v2.capabilities.wallet_access,false);
 await identity(owner,'postgres');
});

await test('QA split tender applies simulated inventory and commission exactly once and void reverses both',async()=>{
 const qaBranch='cdfebc95-f914-46a7-af66-25feb5e472ee';
 const qaProduct='1ff94497-fcd6-4364-a26f-cbe182e50ebe';
 const qaService='49f44701-d862-4dcd-a305-7833fed9bd3e';
 const qaWorker='00000000-0000-4000-8000-00000000a301';
 const qaSimulation='00000000-0000-4000-8000-00000000a302';
 const qaSave='00000000-0000-4000-8000-00000000a303';
 const qaTender='00000000-0000-4000-8000-00000000a304';
 const qaVoid='00000000-0000-4000-8000-00000000a305';
 const qaRepeatVoid='00000000-0000-4000-8000-00000000a306';
 await identity(owner,'postgres');
  await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع محاكاة','Simulation branch',false)",[qaBranch]);
  await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,stock_quantity) values($1,$3,'product','منتج اختبار محاكاة','Simulation test product',35,10),($2,$3,'service','خدمة اختبار محاكاة','Simulation test service',145,null)",[qaProduct,qaService,qaBranch]);
  await db.query("insert into private.business_service_vehicle_prices(branch_id,item_id,class_code,price,updated_by) values($1,$2,'sedan',145,$3)",[qaBranch,qaService,owner]);
  await db.query("insert into private.operational_workers(worker_id,branch_id,full_name,job_title,commission_percent,is_test_fixture,created_by) values($1,$2,'QA Simulation Worker','Technician',10,true,$3)",[qaWorker,qaBranch,owner]);
  await db.query("insert into private.owner_tax_registration_status(branch_id,version,registration_status,reason,actor_id) values($1,1,'not_registered','Synthetic local QA status only',$2)",[qaBranch,owner]);
  await db.query("insert into private.qa_pos_simulation_inventory_baselines(branch_id,item_id,initial_quantity,fixture_label) values($1,$2,10,'Synthetic test baseline; never branch stock')",[qaBranch,qaProduct]);
  await identity(owner,'authenticated');
  const lines=[
   {item_id:qaProduct,quantity:1,vehicle_class_code:null,worker_ids:[]},
   {item_id:qaService,quantity:1,vehicle_class_code:'sedan',worker_ids:[qaWorker]}
  ];
  const saved=await scalar('select public.save_qa_pos_simulation($1,$2,0,$3,$4,$5::jsonb,10)',[qaSave,qaSimulation,qaBranch,'save',JSON.stringify(lines)]);
  assert.equal(saved.total,162);
  const paid=await scalar('select public.record_qa_pos_simulation_payment($1,$2,1,$3,100,62,null)',[qaTender,qaSimulation,qaBranch]);
  assert.equal(paid.paid_amount,162);
  assert.equal(paid.payment_status,'sandbox_succeeded');
  assert.equal(paid.canonical_payment_created,false);
  assert.deepEqual(await scalar('select public.record_qa_pos_simulation_payment($1,$2,1,$3,100,62,null)',[qaTender,qaSimulation,qaBranch]),paid,'an exact retry returns the original simulated payment');
  await assert.rejects(()=>scalar('select public.record_qa_pos_simulation_payment($1,$2,2,$3,100,62,null)',['00000000-0000-4000-8000-00000000a307',qaSimulation,qaBranch]),/Open simulation required/);
  await identity(owner,'postgres');
  assert.equal(Number(await scalar('select count(*) from private.qa_pos_simulation_payments where simulation_id=$1',[qaSimulation])),1);
  assert.equal(Number(await scalar('select sum(-quantity_delta) from private.qa_pos_simulation_inventory where simulation_id=$1',[qaSimulation])),1);
  assert.equal(Number(await scalar('select sum(amount) from private.qa_pos_simulation_commissions where simulation_id=$1',[qaSimulation])),14.5);
  assert.equal(await scalar('select state from private.qa_pos_simulation_sales where simulation_id=$1',[qaSimulation]),'paid_simulated');
  assert.equal(Number(await scalar('select version from private.qa_pos_simulation_sales where simulation_id=$1',[qaSimulation])),2);
  await identity(owner,'authenticated');
  const voided=await scalar('select public.void_qa_pos_simulation($1,$2,$3,2)',[qaVoid,qaBranch,qaSimulation]);
  assert.equal(voided.state,'void');
  assert.deepEqual(await scalar('select public.void_qa_pos_simulation($1,$2,$3,2)',[qaVoid,qaBranch,qaSimulation]),voided,'an exact void retry returns the original reversal');
  await assert.rejects(()=>scalar('select public.void_qa_pos_simulation($1,$2,$3,3)',[qaRepeatVoid,qaBranch,qaSimulation]),/Only a paid QA simulation can be reversed/);
  await identity(owner,'postgres');
  assert.equal(Number(await scalar('select count(*) from private.qa_pos_simulation_inventory_reversals where simulation_id=$1',[qaSimulation])),1);
  assert.equal(Number(await scalar('select count(*) from private.qa_pos_simulation_commission_reversals where simulation_id=$1',[qaSimulation])),1);
  assert.equal(Number(await scalar('select count(*) from public.business_invoices where invoice_id=$1',[saved.invoice_number])),0);
  assert.equal(Number(await scalar('select count(*) from public.business_payment_events where invoice_id=$1',[saved.invoice_number])),0);
  assert.equal(Number(await scalar('select count(*) from public.business_inventory_movements where item_id=$1',[qaProduct])),0);
 await identity('','postgres');
});

console.log(`${passed} database integration scenarios passed. Test fixtures only; no network or hosted data used.`);
await db.close();
