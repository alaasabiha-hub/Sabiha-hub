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
  await db.query(`insert into public.business_branch_hours(branch_id,weekday,is_open,opens_at,closes_at)
      select $1,d,true,'00:00','24:00' from generate_series(0,6) d
      on conflict(branch_id,weekday) do update set is_open=true,opens_at='00:00',closes_at='24:00'`,[branch]);
  await db.query('update public.business_catalog_items set duration_minutes=10 where item_id=$1',[serviceId]);
  await db.query(`update public.bookings k
      set booking_date=local.local_start::date, booking_time=local.local_start::time
      from public.business_branches b
      cross join lateral (select (clock_timestamp()+interval '15 minutes') at time zone b.time_zone as local_start) local
      where k.id=$1 and b.branch_id=k.branch_id`,[bookingId]);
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
  await db.query("insert into public.business_branch_hours(branch_id,weekday,is_open,opens_at,closes_at) select $1,d,true,'00:00','23:59' from generate_series(0,6)d on conflict(branch_id,weekday) do update set is_open=true,opens_at='00:00',closes_at='23:59'",[branch]);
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
    values($1,$2::date,false,'00:00','23:59','Synthetic integration opening-hours fixture')
    on conflict(branch_id,exception_date) do update set is_closed=false,opens_at='00:00',closes_at='23:59',reason=excluded.reason`,[branch,fleetServiceDate]);
  await identity(employee,'authenticated');
  await identity(employee,'postgres');
  await identity(employee,'authenticated');
  assert.equal(await scalar('select duration_minutes from public.business_catalog_items where item_id=$1',[service]),60,
    'the fleet invoice fixture uses one bounded service slot');
  assert.equal(await scalar("select isfinite(($2::date+time '10:00') at time zone time_zone) and (($2::date+time '10:00') at time zone time_zone)>clock_timestamp() from public.business_branches where branch_id=$1",[branch,fleetServiceDate]),true,
    'the synthetic service start remains finite and future-dated on the integration database clock');
  const fleetCurrentQuote=await scalar("select private.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[branch,JSON.stringify([{item_id:service,quantity:1,staff_ids:[employee]}])]);
  assert.equal(fleetCurrentQuote.staff_configuration_complete,true,
    'the canonical quote still identifies the configured synthetic service worker at issue time');
  await identity('','postgres');
  await identity(employee,'authenticated');
  const expectedFleetLocalStart=await scalar("select to_char((($2::date+time '10:00') at time zone time_zone) at time zone time_zone,'YYYY-MM-DD HH24:MI:SS') from public.business_branches where branch_id=$1",[branch,fleetServiceDate]);
  assert.equal(expectedFleetLocalStart,`${fleetServiceDate} 10:00:00`,'the fixture is constructed directly in the branch timezone');
  await identity('','postgres');
  await identity(employee,'authenticated');
  assert.equal(await scalar("select (($2::date+time '10:00') at time zone time_zone)>clock_timestamp() from public.business_branches where branch_id=$1",[branch,fleetServiceDate]),true,
    'the synthetic service start remains finite and future-dated on the integration database clock');
  const fleetIssued=await scalar("select public.issue_cashier_mixed_invoice($1,$2,$3,2,1,($4::date+time '10:00') at time zone (select time_zone from public.business_branches where branch_id=$2))",[fleetInvoiceIssue,branch,fleetCashierDraft,fleetServiceDate]);
  assert.equal(fleetIssued.issued,true,'the saved contracted quote reaches the canonical invoice issuer');
  await identity(employee,'postgres');
  const fleetInvoice=await scalar('select to_jsonb(i) from public.business_invoices i where i.invoice_id=$1',[fleetIssued.invoice_id]);
  assert.equal(Number(fleetInvoice.total),225);assert.equal(Number(fleetInvoice.discount),25);
  assert.equal(fleetInvoice.payment_method,'credit');
  assert.equal(fleetInvoice.fleet_party_id,company);assert.equal(fleetInvoice.fleet_vehicle_id,fleetVehicle);
  assert.equal(fleetInvoice.fleet_contract_activation_id,first.activation_id);
  assert.equal(await scalar("select to_char(booking_date+booking_time,'YYYY-MM-DD HH24:MI:SS') from public.bookings k where k.id=(select booking_id from private.cashier_service_worklines where invoice_id=$1 limit 1)",[fleetIssued.invoice_id]),`${fleetServiceDate} 10:00:00`,
    'the issued service appointment preserves the caller-selected branch-local time');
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
  assert.deepEqual(await scalar("select public.issue_cashier_mixed_invoice($1,$2,$3,2,1,($4::date+time '10:00') at time zone (select time_zone from public.business_branches where branch_id=$2))",[fleetInvoiceIssue,branch,fleetCashierDraft,fleetServiceDate]),fleetIssued,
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
  assert.equal(cashIssued.issued,true,'approved cash terms issue against the contract rate without using the catalogue price');
  await identity(employee,'postgres');
  const cashInvoice=await scalar('select to_jsonb(i) from public.business_invoices i where i.invoice_id=$1',[cashIssued.invoice_id]);
  assert.equal(cashInvoice.fleet_terms_snapshot.payment_method,'cash');
  await reject(()=>db.query(`insert into private.cashier_invoice_payment_parts(request_id,invoice_id,shift_id,branch_id,actor_id,method,amount,
    cash_tendered,change_amount,terminal_id,terminal_reference,payload,result,creator_xid)
    values('00000000-0000-4000-8000-000000000b35',$1,$2,$3,$4,'card_terminal',$5,0,0,'QA-TERM','QA-REF-0001','{}'::jsonb,'{}'::jsonb,txid_current())`,
    [cashIssued.invoice_id,fleetShift,branch,employee,Number(cashInvoice.total)]),/Collection method does not match the approved company contract terms/);
  await identity(employee,'authenticated');
  const cashPaid=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',$4,$4,null,null,false,'en')",[cashCollection,fleetShift,cashIssued.invoice_id,Number(cashInvoice.total)]);
  assert.equal(cashPaid.payment_status,'paid');assert.equal(cashPaid.sale_recorded,true);
  assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[cashIssued.invoice_id])),1,
    'immediate contracted cash collection records the canonical sale exactly once');
  await identity(owner,'authenticated');
  const futurePrice=await scalar('select public.get_fleet_contract_service_price($1,$2,$3,$4)',[company,branch,service,plus(today,2)]);
  assert.equal(futurePrice.available,true);assert.equal(futurePrice.price_egp,275);assert.equal(futurePrice.payable_egp,275);
  await reject(()=>db.query('select public.change_fleet_contract_status($1,$2,$3,$4,$5)',[resumeA,first.activation_id,'resume',plus(today,2),'Attempt overlapping price resumption']),/overlap another active company service price/);
  const ended=await scalar('select public.change_fleet_contract_status($1,$2,$3,$4,$5)',[endB,second.activation_id,'end',plus(today,4),'Synthetic agreement end after test period']);
  assert.equal(ended.status,'ended');
  const resumed=await scalar('select public.change_fleet_contract_status($1,$2,$3,$4,$5)',[resumeAAfter,first.activation_id,'resume',plus(today,5),'Resume after the second agreement ends']);
  assert.equal(resumed.status,'active');
  const activePrice=await scalar('select public.get_fleet_contract_service_price($1,$2,$3,$4)',[company,branch,service,plus(today,6)]);
  assert.equal(activePrice.available,true);assert.equal(activePrice.price_egp,250);assert.equal(activePrice.payable_egp,225);
  const expiredPrice=await scalar('select public.get_fleet_contract_service_price($1,$2,$3,$4)',[company,branch,service,plus(today,9)]);
  assert.equal(expiredPrice.available,false);assert.equal(expiredPrice.reason,'no_active_company_rate');
  await identity(owner,'postgres');
  const expiredContract=await scalar('select private.fleet_activation_snapshot($1,$2)',[first.activation_id,plus(today,9)]);
  assert.equal(expiredContract.status,'expired');
  await identity(owner,'authenticated');
  assert.equal(await scalar("select has_function_privilege('anon','public.get_fleet_contract_service_price(uuid,uuid,uuid,date)','execute')"),false);
  assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.activate_fleet_contract(uuid,uuid,integer,jsonb,text)'::regprocedure"),true);
  for(const table of ['private.fleet_contract_activations','private.fleet_contract_service_rates','private.fleet_contract_lifecycle_commands','private.fleet_contract_lifecycle_events'])
   for(const role of ['anon','authenticated','service_role']) assert.equal(await scalar('select not has_table_privilege($1,$2,\'select\')',[role,table]),true,`${role} cannot read ${table} directly`);
  await identity(employee,'authenticated');
  await reject(()=>db.query('select public.get_fleet_contract_activation($1)',[contractA]),/Current owner.*required/);
  await reject(()=>db.query('select public.get_fleet_contract_service_price($1,$2,$3,$4)',[company,branch,service,today]),/Current owner.*required/);
  await identity(owner,'authenticated');
  await reject(()=>db.query('update private.fleet_contract_activations set credit_limit_egp=1 where activation_id=$1',[first.activation_id]),/permission denied|row-level security/i);
  await identity(owner,'postgres');
  assert.equal(Number(await scalar("select count(*) from private.fleet_contract_lifecycle_events where activation_id in($1,$2)",[first.activation_id,second.activation_id])),5);
  assert.equal(Number(await scalar("select count(*) from public.business_audit_log where entity='fleet_contracts' and action like 'fleet_contract_%'")),5);
 }finally{await db.exec('rollback');await identity(owner,'postgres');}
});
await test('authenticated customer cannot read or forge product refund proof rows',async()=>{
 const table='private.product_fulfillment_refund_proofs';
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query(`select * from ${table}`),/permission denied|row-level security/i,'an authenticated customer cannot read proof rows');
 await assert.rejects(()=>db.query(`insert into ${table}(request_id,actor_id,order_id,invoice_id,shift_id,restock,reason,payload,creator_xid) values(gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),'x',gen_random_uuid(),false,'fake proof','{}',0)`),/permission denied|row-level security/i,'an authenticated customer cannot forge refund proof');
 await identity(owner,'postgres');
});
await test('fleet receivables and statements are finance-branch-scoped with private ledgers',async()=>{
 for(const role of ['anon','authenticated','service_role']) for(const table of [
  'private.fleet_receivable_events','private.fleet_receivable_settlement_authorizations',
  'private.fleet_billing_statement_commands','private.fleet_billing_statement_items',
  'private.fleet_bank_transfer_proofs','private.fleet_receivable_alert_policies','private.fleet_receivable_alert_outbox'])
   assert.equal(await scalar('select not has_table_privilege($1,$2,\'select\')',[role,table]),true,`${role} cannot read ${table}`);
 for(const fn of [
  'public.get_fleet_receivable_context()','public.list_fleet_receivables(uuid,uuid,text,integer)',
  'public.create_fleet_billing_statement(uuid,uuid,date,date,text)','public.get_fleet_billing_statement(uuid)',
  'public.record_fleet_receivable_settlement(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text)'])
  assert.equal(await scalar('select not has_function_privilege(\'anon\',$1,\'execute\')',[fn]),true,`anon cannot execute ${fn}`);
 await identity(employee,'authenticated');
 let scoped=await scalar('select public.get_fleet_receivable_context()');
 assert.deepEqual(scoped.branches,[],'unassigned employee receives no branch finance context');
 assert.deepEqual((await scalar('select public.list_fleet_receivables(null,null,null,25)')).items,[],'unassigned employee receives no receivables');
 await assert.rejects(()=>db.query('select public.create_fleet_billing_statement(gen_random_uuid(),gen_random_uuid(),current_date,current_date,$1)',[
  'Unauthorized employee statement attempt']),/Company billing finance permission required/i);
 await identity(owner,'postgres');
 const financeBranch=await scalar('select default_branch_id()');
 const priorEmployeeProfile=(await rows('select role,permissions from staff_profiles where user_id=$1',[employee]))[0];
 const hadFinanceBranch=Number(await scalar('select count(*) from staff_branch_access where user_id=$1 and branch_id=$2',[employee,financeBranch]))>0;
 await db.query("update staff_profiles set role='manager',permissions=coalesce(permissions,'{}'::jsonb)||'{\"financial_reports\":true,\"manage_expenses\":true}'::jsonb where user_id=$1",[employee]);
 await db.query('insert into staff_branch_access(user_id,branch_id) values($1,$2) on conflict do nothing',[employee,financeBranch]);
 await identity(employee,'authenticated');
 scoped=await scalar('select public.get_fleet_receivable_context()');
 assert.ok(scoped.branches.some(x=>x.branch_id===financeBranch),'authorized finance manager sees only their assigned branch');
 assert.ok(scoped.credit_accounts.every(x=>x.branch_id===financeBranch));
 await identity(owner,'postgres');
 if(priorEmployeeProfile) await db.query('update staff_profiles set role=$2,permissions=$3 where user_id=$1',[employee,priorEmployeeProfile.role,priorEmployeeProfile.permissions]);
 if(!hadFinanceBranch) await db.query('delete from staff_branch_access where user_id=$1 and branch_id=$2',[employee,financeBranch]);
 await identity(alice,'authenticated');
 scoped=await scalar('select public.get_fleet_receivable_context()');
 assert.deepEqual(scoped.branches,[],'customer cannot see fleet finance context');
 await assert.rejects(()=>db.query('select * from private.fleet_receivable_events'),/permission denied|row-level security/i);
 await identity(owner,'postgres');
 assert.equal(await scalar("select has_function_privilege('authenticated','public.record_fleet_receivable_settlement(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.create_fleet_receivable_for_credit_invoice()','execute')"),false);
 assert.equal(await scalar("select exists(select 1 from pg_trigger where tgname='guard_fleet_credit_invoice_installment')"),true);
 assert.equal(await scalar("select exists(select 1 from pg_trigger where tgname='create_fleet_receivable_after_invoice')"),true);
 assert.equal(await scalar("select private.valid_fleet_overdue_schedule(array[1,7,30])"),true);
 assert.equal(await scalar("select not private.valid_fleet_overdue_schedule(array[7,7])"),true);
 assert.equal(await scalar("select not private.valid_fleet_overdue_schedule(array[0,7])"),true);
 const statementDef=await scalar("select pg_get_functiondef('private.create_fleet_billing_statement(uuid,uuid,date,date,text)'::regprocedure)");
 assert.match(statementDef,/source_transactions/,'periodic documents retain the receivable ledger lineage');
 assert.match(statementDef,/source_payment_events/,'bank-transfer settlements link to original payment events');
 assert.match(statementDef,/fleet_terms_snapshot->>'payment_method'='bank_transfer'/,'bank-transfer source invoices can appear without a second charge');
 assert.equal(Number(await scalar("select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='private' and c.relname in('fleet_bank_transfer_proofs','fleet_receivable_alert_outbox') and c.relrowsecurity")),2);
 for(const fn of [
  'public.get_fleet_receivable_alerts(uuid,integer)',
  'public.update_fleet_receivable_alert_policy(uuid,boolean,integer,integer[],integer)',
  'public.prepare_fleet_receivable_alerts(uuid)',
 ]) assert.equal(await scalar('select not has_function_privilege(\'anon\',$1,\'execute\')',[fn]),true,`${fn} denies anonymous access`);
 const alertDefinition=await scalar("select pg_get_functiondef('private.prepare_fleet_receivable_alerts(uuid)'::regprocedure)");
 assert.match(alertDefinition,/external_dispatch_enabled',false/,'notification preparation cannot send externally');
 const snapshotDef=await scalar("select pg_get_functiondef('private.invoice_snapshot(text)'::regprocedure)");
 assert.match(snapshotDef,/collected_amount/,'approved transfer appears as collected in invoice details');
});
await test('fleet collection enforces contract tender and branch-local overdue dates',async()=>{
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('cash','cash')"),true);
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('cash','card_terminal')"),false,
  'cash-only company terms cannot be settled by card');
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('electronic','card_terminal')"),true);
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('electronic','cash')"),false,
  'electronic-only company terms cannot be settled in cash');
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('credit','cash')"),true);
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('credit','card_terminal')"),true);
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('bank_transfer','cash')"),false,
  'a transfer without its own verified evidence workflow cannot be recorded as cash');
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('bank_transfer','bank_transfer')"),true,
  'bank-transfer terms accept only the dedicated reviewed transfer method');
 assert.equal(await scalar("select not has_function_privilege('authenticated','private.fleet_contract_tender_method_allowed(text,text)','execute')"),true);
 assert.equal(await scalar("select not has_function_privilege('authenticated','private.guard_fleet_contract_tender_method()','execute')"),true);
 assert.equal(await scalar("select exists(select 1 from pg_trigger where tgname='guard_fleet_contract_tender_method')"),true);
 assert.equal(await scalar("select to_regclass('private.fleet_receivable_branch_date') is not null"),true,
  'the branch-scoped owner list has a covering ledger index');
 const overdueDefinition=await scalar("select pg_get_functiondef('private.list_fleet_receivables(uuid,uuid,text,integer)'::regprocedure)");
 assert.match(overdueDefinition,/c\.due_on<private\.fleet_current_business_day\(c\.branch_id\)/,
  'all-branch overdue states are evaluated in each branch timezone');
 assert.doesNotMatch(overdueDefinition,/c\.due_on<today_value/);
 const accountContextDefinition=await scalar("select pg_get_functiondef('private.get_fleet_receivable_context()'::regprocedure)");
 assert.match(accountContextDefinition,/'business_day',private\.fleet_current_business_day\(a\.branch_id\)/,
  'statement defaults are based on the contract branch business day');
 const issuerDefinition=await scalar("select pg_get_functiondef('private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure)");
 const transferGate=issuerDefinition.indexOf("current_quote#>>'{fleet_contract_snapshot,payment_method}'='bank_transfer' then");
 const invoiceWrite=issuerDefinition.indexOf('insert into public.business_invoices');
 assert.equal(transferGate,-1,
  'bank-transfer invoices can issue as unpaid source invoices once the reviewed evidence workflow exists');
 assert.ok(invoiceWrite>=0);
});
await test('fleet transfer evidence stays private, independent-review gated and idempotent',async()=>{
 const table='private.fleet_bank_transfer_proofs';
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='private.fleet_bank_transfer_proofs'::regclass"),true);
 assert.equal(Number(await scalar("select count(*) from pg_policies where schemaname='private' and tablename='fleet_bank_transfer_proofs'")),0);
 for(const role of ['anon','authenticated','service_role']){
  assert.equal(await scalar('select not has_table_privilege($1,$2,\'select\')',[role,table]),true,`${role} cannot read raw bank proof rows`);
  assert.equal(await scalar('select not has_table_privilege($1,$2,\'insert\')',[role,table]),true,`${role} cannot forge bank proof rows`);
 }
 for(const fn of [
  'public.begin_fleet_bank_transfer_proof(uuid,text,text,numeric,text)',
  'public.submit_fleet_bank_transfer_proof(uuid)',
  'public.list_fleet_bank_transfer_invoices(uuid,integer)',
  'public.list_fleet_bank_transfer_proofs(uuid,text,integer)',
  'public.review_fleet_bank_transfer_proof(uuid,text,text)',
 ]){
  assert.equal(await scalar('select not prosecdef from pg_proc where oid=$1::regprocedure',[fn]),true,`${fn} is a thin invoker wrapper`);
  assert.equal(await scalar('select not has_function_privilege(\'anon\',$1,\'execute\')',[fn]),true,`${fn} denies anonymous access`);
 }
 assert.equal(await scalar("select exists(select 1 from pg_trigger where tgname='guard_approved_bank_transfer_sale')"),true);
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('bank_transfer','cash')"),false);
 assert.equal(await scalar("select private.fleet_contract_tender_method_allowed('bank_transfer','card_terminal')"),false);
 const review=await scalar("select pg_get_functiondef('private.review_fleet_bank_transfer_proof(uuid,text,text)'::regprocedure)");
 assert.match(review,/submitter_id=actor/,'maker cannot approve their own transfer');
 assert.match(review,/state='approved'/,'approval is explicit and terminal');
 assert.match(review,/insert into public\.business_payment_events\(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id\)/, 'only reviewed evidence posts a canonical sale event');
 assert.match(review,/method='bank_transfer'/);
 const ai=await scalar("select pg_get_functiondef('private.owner_operational_assistant_analytics(uuid,date,date)'::regprocedure)");
 assert.match(ai,/fleet_receivables/,'owner AI receives evidence-based fleet balance and pending-review metrics');
});
await test('fleet due, overdue and credit alerts prepare once without external dispatch',async()=>{
 await db.exec('begin');
 await identity(owner,'postgres');
 // Seed guarded, synthetic rows in the throwaway PGlite database only. The
 // exercised alert RPCs run again under the normal authenticated owner role.
 await db.exec('set session_replication_role = replica');
 const branch=await scalar('select default_branch_id()');
 const day=await scalar('select private.fleet_current_business_day($1)',[branch]);
 const catalogRequest=await scalar('select gen_random_uuid()');
 const contractRequest=await scalar('select gen_random_uuid()');
 const party=await scalar('select gen_random_uuid()');
 const contract=await scalar('select gen_random_uuid()');
 const activation=await scalar('select gen_random_uuid()');
 const dueInvoice='QA-FLEET-DUE-'+await scalar('select substr(gen_random_uuid()::text,1,8)');
 const overdueInvoice='QA-FLEET-OVERDUE-'+await scalar('select substr(gen_random_uuid()::text,1,8)');
 await db.query(`insert into private.fleet_catalog_commands(request_id,actor_id,payload,state,result)
  values($1,$2,'{}','succeeded','{}')`,[catalogRequest,owner]);
 await db.query(`insert into private.fleet_parties(party_id,version,terms,archived,created_by,created_at,updated_by,updated_at,last_request)
  values($1,1,'{"legal_name":"Synthetic QA Fleet"}',false,$2,clock_timestamp(),$2,clock_timestamp(),$3)`,[party,owner,catalogRequest]);
 await db.query(`insert into private.fleet_contract_commands(request_id,actor_id,payload,state,result,creator_xid)
  values($1,$2,'{}','succeeded','{}',txid_current())`,[contractRequest,owner]);
 await db.query(`insert into private.fleet_contracts(contract_id,party_id,branch_id,version,state,terms,created_at,created_by,updated_at,updated_by,last_request)
  values($1,$2,$3,1,'draft','{}',clock_timestamp(),$4,clock_timestamp(),$4,$5)`,[contract,party,branch,owner,contractRequest]);
 await db.query(`insert into private.fleet_contract_activations(activation_id,contract_id,party_id,branch_id,source_version,effective_from,billing_cycle,billing_interval_days,payment_method,due_days,credit_limit_egp,service_terms,tax_configuration,created_by)
  values($1,$2,$3,$4,1,$5,'monthly',null,'credit',30,400,'[]','use_branch_policy_at_invoice_time',$6)`,[activation,contract,party,branch,day,owner]);
 await db.query(`insert into public.business_invoices(invoice_id,service_name,total,discount,sale_type,payment_method,branch_id,created_by)
  values($1,'Synthetic QA due invoice',150,0,'service','credit_on_account',$3,$4),
        ($2,'Synthetic QA overdue invoice',350,0,'service','credit_on_account',$3,$4)`,[dueInvoice,overdueInvoice,branch,owner]);
 await db.query(`insert into private.fleet_receivable_events(request_id,invoice_id,party_id,activation_id,branch_id,actor_id,event_type,amount,due_on,payload,result,creator_xid)
  values(gen_random_uuid(),$1,$3,$4,$5,$6,'credit_charge',150,$7::date+1,'{}','{}',txid_current()),
        (gen_random_uuid(),$2,$3,$4,$5,$6,'credit_charge',350,$7::date-1,'{}','{}',txid_current())`,[dueInvoice,overdueInvoice,party,activation,branch,owner,day]);
 await db.exec('set session_replication_role = origin');
 await identity(owner,'authenticated');
 await db.query('select public.update_fleet_receivable_alert_policy($1,true,3,array[1,7,30],90)',[branch]);
 const first=await scalar('select public.prepare_fleet_receivable_alerts($1)',[branch]);
 const second=await scalar('select public.prepare_fleet_receivable_alerts($1)',[branch]);
 const alertContext=await scalar('select public.get_fleet_receivable_alerts($1,25)',[branch]);
 assert.equal(first.new_alerts,3);
 assert.equal(first.external_notifications_sent,false);
 assert.equal(first.external_dispatch_enabled,false);
 assert.equal(second.new_alerts,0,'repeated preparation is idempotent');
 assert.equal(alertContext.alerts.length,3);
 assert.deepEqual(alertContext.alerts.map(x=>x.category).sort(),['credit_limit','due_soon','overdue']);
 assert.ok(alertContext.alerts.every(x=>x.delivery_state==='prepared'&&x.external_dispatch_enabled===false));
 assert.equal(await scalar('select count(*) from public.business_payment_events where invoice_id in($1,$2)',[dueInvoice,overdueInvoice]),0,'alert preparation never records payment');
 await identity(owner,'postgres');
 await db.exec('rollback');
});
await test('legacy points emit only the existing customer-private generic Realtime hint',async()=>{
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='public.business_loyalty_transactions'::regclass"),true);
 assert.equal(await scalar("select has_table_privilege('authenticated','public.business_loyalty_transactions','select')"),false,'column-limited points access must not become whole-row access');
 assert.equal(await scalar("select exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='business_loyalty_transactions')"),false,'raw points rows must not enter Postgres Changes');
 assert.equal(await scalar("select qual like '%auth.uid%' from pg_policies where schemaname='public' and tablename='business_loyalty_transactions' and policyname='Customers or managers read points'"),true);
 assert.equal(await scalar("select exists(select 1 from pg_trigger where tgrelid='public.business_loyalty_transactions'::regclass and tgname='customer_legacy_points_private_hint' and not tgisinternal)"),true);
 assert.equal(await scalar("select prosecdef from pg_proc where oid='private.customer_legacy_points_private_hint()'::regprocedure"),true);
 await db.exec('truncate realtime.messages');
 await identity(owner,'postgres');
 await db.query("insert into business_loyalty_transactions(customer_id,points,reason) values($1,5,'QA generic hint')",[alice]);
 assert.deepEqual((await rows("select topic from realtime.messages where topic like 'mixed-points:%'")).map(r=>r.topic),[`mixed-points:${alice}`]);
 assert.deepEqual(await rows("select event,payload,is_private from realtime.messages where topic=$1",[`mixed-points:${alice}`]),[{event:'mixed_points_changed',payload:{kind:'mixed_points_changed'},is_private:true}]);
 await identity(alice,'authenticated');
 await db.query('select set_config(\'realtime.topic\',$1,false)',[`mixed-points:${alice}`]);
 assert.equal(await scalar('select private.can_receive_mixed_points_hint(realtime.topic())'),true,'customer receives only their own generic hint');
 await db.query('select set_config(\'realtime.topic\',$1,false)',[`mixed-points:${bob}`]);
 assert.equal(await scalar('select private.can_receive_mixed_points_hint(realtime.topic())'),false,'customer cannot receive another customer hint');
 await identity(owner,'postgres');
});
await test('admin notification Realtime emits generic hints only to configured staff topics',async()=>{
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='realtime.messages'::regclass"),true);
 assert.equal(await scalar("select has_function_privilege('anon','private.can_receive_admin_notification_hint(text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.can_receive_admin_notification_hint(text)','execute')"),true);
 const branch=await scalar('select default_branch_id()');
 await identity(owner,'postgres');
 await db.query(`insert into private.admin_notification_events(category,template_code,source_kind,source_id,source_revision,branch_id)
   values('bookings','booking_created','qa_realtime',gen_random_uuid(),'owner-only', $1)`,[branch]);
 let topics=await rows("select topic from realtime.messages where topic like 'admin-notifications:%' order by topic");
 assert.deepEqual(topics.map(row=>row.topic),[`admin-notifications:${owner}`],'default delivery targets only the active owner');
 await db.query("update private.admin_notification_settings set recipient_roles=array['owner','employee']::text[] where category='bookings'");
 await db.query(`insert into private.admin_notification_events(category,template_code,source_kind,source_id,source_revision,branch_id)
   values('bookings','booking_created','qa_realtime',gen_random_uuid(),'branch-staff', $1)`,[branch]);
 topics=await rows("select topic from realtime.messages where topic like 'admin-notifications:%' order by topic");
 assert.deepEqual(topics.map(row=>row.topic),[`admin-notifications:${owner}`,`admin-notifications:${owner}`,`admin-notifications:${employee}`]);
 await db.query('delete from public.staff_branch_access where user_id=$1 and branch_id=$2',[employee,branch]);
 await db.query(`insert into private.admin_notification_events(category,template_code,source_kind,source_id,source_revision,branch_id)
   values('bookings','booking_created','qa_realtime',gen_random_uuid(),'foreign-branch', $1)`,[branch]);
 topics=await rows("select topic from realtime.messages where topic like 'admin-notifications:%' order by topic");
 assert.deepEqual(topics.map(row=>row.topic),[`admin-notifications:${owner}`,`admin-notifications:${owner}`,`admin-notifications:${owner}`,`admin-notifications:${employee}`], 'branch-unassigned employee receives no hint');
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[employee,branch]);
 await db.query("update private.admin_notification_settings set recipient_roles=array['owner']::text[] where category='bookings'");

 await identity(employee,'authenticated');
 await db.query("select set_config('realtime.topic',$1,false)",[ `admin-notifications:${employee}` ]);
 assert.equal(Number(await scalar("select count(*) from realtime.messages where topic=(select realtime.topic())")),1,'staff sees only their own generic hint');
 await db.query("select set_config('realtime.topic',$1,false)",[ `admin-notifications:${owner}` ]);
 assert.equal(Number(await scalar("select count(*) from realtime.messages where topic=(select realtime.topic())")),0,'staff cannot subscribe to owner hints');
 await assert.rejects(()=>db.query("insert into realtime.messages(extension,topic) values('broadcast',$1)",[ `admin-notifications:${employee}` ]),/row-level security/,'clients cannot publish admin hints');

 await identity(alice,'authenticated');
 await db.query("select set_config('realtime.topic',$1,false)",[ `admin-notifications:${owner}` ]);
 assert.equal(Number(await scalar("select count(*) from realtime.messages where topic=(select realtime.topic())")),0,'customer sessions cannot receive staff hints');
 await identity(owner,'postgres');
});
await db.exec(`insert into auth.users(id) values ('${activeStaffCustomer}'),('${inactiveStaffCustomer}');
update auth.users set email_confirmed_at=clock_timestamp() where id in ('${activeStaffCustomer}','${inactiveStaffCustomer}');
insert into public.customers(id,full_name,phone,email) values
 ('${activeStaffCustomer}','Active staff customer','LOCAL-STAFF-A','staff-a@example.test'),
 ('${inactiveStaffCustomer}','Inactive staff customer','LOCAL-STAFF-I','staff-i@example.test');
insert into public.staff_profiles(user_id,full_name,role,is_active) values
 ('${activeStaffCustomer}','Active staff customer','employee',true),
 ('${inactiveStaffCustomer}','Inactive staff customer','employee',false);
insert into public.staff_branch_access(user_id,branch_id)
 select '${activeStaffCustomer}',default_branch_id();`);
await test('server customer actor boundary rejects active and inactive staff on self-service routes',async()=>{
 await identity(alice,'authenticated');
 assert.equal(await scalar('select private.is_current_customer_actor()'),true,'regular customer remains eligible');
 await identity(owner,'postgres');
 const invoiceTermsDefinition=await scalar("select pg_get_functiondef('private.get_booking_invoice_terms(text)'::regprocedure)");
 assert.ok(invoiceTermsDefinition.includes('private.is_current_customer_actor() and o.customer_id=auth.uid()'),
   'booking-invoice customer access does not fall back to an Auth-provisioned staff customer row');
 await identity(alice,'authenticated');
 assert.equal(await scalar("select has_function_privilege('authenticated','private.place_customer_service_booking(uuid,uuid,uuid,uuid,date,time,numeric,text)','execute')"),false,'private service booking implementation is not directly callable');
 assert.equal(await scalar("select has_function_privilege('authenticated','private.change_customer_booking(uuid,uuid,text,date,time)','execute')"),false,'private booking change implementation is not directly callable');
 for (const [staffId,phone] of [[activeStaffCustomer,'LOCAL-STAFF-A'],[inactiveStaffCustomer,'LOCAL-STAFF-I']]) {
  await identity(staffId,'authenticated');
  assert.equal(await scalar('select private.is_current_customer_actor()'),false,'a linked employee profile is never a customer session');
  assert.equal(Number(await scalar('select count(*) from public.customers where id=$1',[staffId])),0,'customer profile self-read is blocked');
  assert.equal(Number(await scalar('select count(*) from public.vehicles where customer_id=$1',[staffId])),0,'vehicle self-read is blocked');
  const customerOnly=/(?:Customer (?:account|authentication|sign-in|sign in) required|Sign in required)/i;
  await assert.rejects(()=>db.query("select public.save_customer_profile('Staff account',$1,null)",[phone]),customerOnly);
  await assert.rejects(()=>db.query("select public.place_customer_service_booking(gen_random_uuid(),$1,default_branch_id(),$2,current_date+60,'10:00'::time,150,null)",[service,vehicle]),customerOnly);
  await assert.rejects(()=>db.query("select public.change_customer_booking(gen_random_uuid(),gen_random_uuid(),'cancel',null,null)"),customerOnly,
    'booking change wrapper rejects a staff identity before resolving the target booking');
  await assert.rejects(()=>db.query("select public.create_customer_complaint(gen_random_uuid(),null,null,'staff must not use customer complaint intake')"),customerOnly,
    'complaint wrapper rejects a staff identity before creating a customer case');
  await assert.rejects(()=>db.query("select public.create_customer_warranty_request(gen_random_uuid(),gen_random_uuid(),'staff must not use customer warranty intake')"),customerOnly,
    'warranty wrapper rejects a staff identity before creating a customer request');
  await assert.rejects(()=>db.query("select * from public.place_customer_product_order($1::jsonb,gen_random_uuid(),'staff checkout')",[JSON.stringify([{item_id:product,quantity:1}])]),customerOnly);
  await assert.rejects(()=>db.query("select * from public.place_customer_product_order($1::jsonb,gen_random_uuid(),'staff checkout',null)",[JSON.stringify([{item_id:product,quantity:1}])]),customerOnly);
  await assert.rejects(()=>db.query("select public.place_product_order_with_payment($1::jsonb,gen_random_uuid(),'staff checkout',null,'cash_on_receipt')",[JSON.stringify([{item_id:product,quantity:1}])]),customerOnly);
  await assert.rejects(()=>db.query("select public.prepare_checkout_retry(gen_random_uuid(),$1::jsonb)",[JSON.stringify({})]),customerOnly);
  await assert.rejects(()=>db.query("select public.prepare_service_booking_attempt(gen_random_uuid(),'normal',$1::jsonb)",[JSON.stringify({})]),customerOnly);
  await assert.rejects(()=>db.query("select public.get_service_booking_attempt(null)"),customerOnly);
  await assert.rejects(()=>db.query('select public.get_customer_booking_history()'),customerOnly);
  await assert.rejects(()=>db.query("select public.get_customer_booking_points_options('NO-STAFF-INVOICE')"),customerOnly);
  await assert.rejects(()=>db.query("select public.reserve_customer_booking_points(gen_random_uuid(),'NO-STAFF-INVOICE',gen_random_uuid(),1)"),customerOnly);
  await assert.rejects(()=>db.query("select public.accept_customer_booking_points(gen_random_uuid(),gen_random_uuid(),'no-fingerprint','en','staff cannot accept a points redemption')"),customerOnly);
  await assert.rejects(()=>db.query("select public.apply_customer_booking_points(gen_random_uuid(),gen_random_uuid(),gen_random_uuid())"),customerOnly);
  await assert.rejects(()=>db.query('select public.get_my_mixed_points_earnings()'),customerOnly,
    'offline-profile points must reject active and inactive staff identities');
  await assert.rejects(()=>db.query(`select public.accept_my_offline_mixed_points_read_scope(
    gen_random_uuid(),jsonb_build_object('accepted',true,'version','offline-mixed-points-read-v1',
    'language','en','text','Any consent text'))`),customerOnly,
    'read-only points consent is still a customer-only operation');
  await assert.rejects(()=>db.query(`select public.revoke_my_offline_mixed_points_read_scope(
    gen_random_uuid(),gen_random_uuid())`),customerOnly,
    'offline points consent revocation is still scoped to the current customer');
  assert.equal(Number(await scalar('select count(*) from public.customer_marketing_preferences where customer_id=$1',[staffId])),0,
    'staff cannot read the customer marketing preference row');
  assert.equal(Number(await scalar("select count(*) from public.push_device_tokens where user_id=$1 and audience='customer'",[staffId])),0,
    'staff cannot attach or inspect a customer-audience device');
  await assert.rejects(()=>db.query("insert into public.customer_marketing_preferences(customer_id,marketing_push_enabled,consent_updated_at) values($1,true,clock_timestamp())",[staffId]),
    /row-level security/,'staff cannot create customer marketing consent');
  await assert.rejects(()=>db.query("insert into public.push_device_tokens(user_id,audience,device_token,platform) values($1,'customer','synthetic-staff-customer-token','ios')",[staffId]),
    /row-level security/,'staff cannot register a customer-audience push token');
  await assert.rejects(()=>db.query('select * from public.claim_customer_product_ad()'),customerOnly);
  await assert.rejects(()=>db.query("select public.record_customer_product_ad_event(gen_random_uuid(),'click')"),customerOnly);
  await assert.rejects(()=>db.query("select * from public.place_customer_ad_product_order(gen_random_uuid(),gen_random_uuid(),'staff ad order')"),customerOnly);
  await assert.rejects(()=>db.query("select public.preview_customer_coupon('STAFFONLY','[]'::jsonb)"),customerOnly);
  await assert.rejects(()=>db.query('select public.get_my_reward_wallet()'),customerOnly);
  await assert.rejects(()=>db.query('select public.get_customer_vehicle_class_options()'),customerOnly);
  await assert.rejects(()=>db.query('select public.get_customer_service_price_options(default_branch_id(),gen_random_uuid())'),customerOnly);
  await assert.rejects(()=>db.query('select public.get_service_reward_options(gen_random_uuid(),default_branch_id())'),customerOnly);
  await assert.rejects(()=>db.query("select public.quote_service_reward(gen_random_uuid(),gen_random_uuid(),default_branch_id(),gen_random_uuid(),current_date+40,'11:00'::time,gen_random_uuid(),gen_random_uuid(),null)"),customerOnly);
  await assert.rejects(()=>db.query("select public.save_service_review(gen_random_uuid(),gen_random_uuid(),5,'Staff cannot write a customer review')"),customerOnly);
  await assert.rejects(()=>db.query("select public.quote_product_fulfillment('[]'::jsonb,'pickup',null,null)"),customerOnly);
  await assert.rejects(()=>db.query('select public.list_my_marketing_notifications()'),/Inbox unavailable/);
  await assert.rejects(()=>db.query('select public.mark_my_marketing_notification_read(gen_random_uuid())'),/Inbox unavailable/);
  await assert.rejects(()=>db.query('select public.record_marketing_open(gen_random_uuid())'),customerOnly);
  await assert.rejects(()=>db.query('select public.get_customer_booking_service_addon_quote(gen_random_uuid())'),customerOnly);
  await assert.rejects(()=>db.query("select public.accept_customer_booking_service_addon(gen_random_uuid(),'not-a-quote-hash')"),customerOnly);
  await assert.rejects(()=>db.query("select public.list_customer_booking_service_addon_quotes('NO-STAFF-INVOICE')"),customerOnly);
  await assert.rejects(()=>db.query("select public.accept_customer_booking_tax_quote(gen_random_uuid(),'NO-STAFF-INVOICE','not-a-terms-hash')"),customerOnly);
  await assert.rejects(()=>db.query('select public.list_my_app_inbox(null,null,25)'),/Inbox unavailable/);
  await assert.rejects(()=>db.query('select public.dismiss_my_app_inbox_event(gen_random_uuid(),gen_random_uuid())'),/Inbox unavailable/);
  if (staffId===activeStaffCustomer) {
    await db.query("insert into public.push_device_tokens(user_id,audience,device_token,platform) values($1,'staff','synthetic-staff-audience-token','ios')",[staffId]);
    assert.equal(Number(await scalar("select count(*) from public.push_device_tokens where user_id=$1 and audience='staff'",[staffId])),1,
      'active staff can retain the separate staff push audience');
  } else {
    await assert.rejects(()=>db.query("insert into public.push_device_tokens(user_id,audience,device_token,platform) values($1,'staff','synthetic-inactive-staff-token','ios')",[staffId]),
      /row-level security/,'inactive staff cannot attach a staff-audience device');
  }
  assert.equal(await scalar("select has_function_privilege('authenticated','private.require_offline_financial_customer()','execute')"),false,
    'offline financial customer resolver remains private');
  await assert.rejects(()=>db.query("select public.create_customer_complaint(gen_random_uuid(),null,null,'A complaint submitted from a staff account')"),customerOnly);
  await assert.rejects(()=>db.query("select public.create_customer_warranty_request(gen_random_uuid(),gen_random_uuid(),'A warranty request submitted from a staff account')"),customerOnly);
  assert.equal(await scalar("select private.can_read_invoice('NO-STAFF-INVOICE')"),false,'staff cannot use customer-owned invoice document access');
 }
 await identity(alice,'authenticated');
 assert.equal(Number(await scalar('select count(*) from public.customers where id=$1',[alice])),1,'ordinary customer self-read remains available');
 assert.equal(Number(await scalar('select count(*) from public.vehicles where customer_id=$1',[alice])),1,'ordinary customer vehicle access remains available');
 await db.query('insert into public.customer_marketing_preferences(customer_id,marketing_push_enabled,consent_updated_at) values($1,true,clock_timestamp()) on conflict(customer_id) do update set marketing_push_enabled=true,consent_updated_at=excluded.consent_updated_at',[alice]);
 await db.query("insert into public.push_device_tokens(user_id,audience,device_token,platform) values($1,'customer','synthetic-customer-audience-token','ios')",[alice]);
 assert.equal(Number(await scalar("select count(*) from public.push_device_tokens where user_id=$1 and audience='customer'",[alice])),1,'ordinary customer can still register their own customer-audience device');
 await identity(alice,'postgres');
 await db.query('delete from public.customer_marketing_preferences where customer_id=$1',[alice]);
 await db.query("delete from public.push_device_tokens where device_token='synthetic-customer-audience-token'");
 assert.equal(await scalar("select has_function_privilege('authenticated','public.place_customer_service_booking(uuid,uuid,uuid,uuid,date,time,numeric,text)','execute')"),true,'guarded public booking RPC stays available to customers');
 await identity(owner,'postgres');
 await db.query('delete from public.staff_branch_access where user_id in ($1,$2)',[activeStaffCustomer,inactiveStaffCustomer]);
 await db.query('delete from public.staff_profiles where user_id in ($1,$2)',[activeStaffCustomer,inactiveStaffCustomer]);
 await db.query('delete from public.customers where id in ($1,$2)',[activeStaffCustomer,inactiveStaffCustomer]);
});
await test('saved delivery addresses are private, authenticated customer-owned records',async()=>{
 assert.equal(await scalar("select relrowsecurity from pg_class where oid='public.customer_delivery_addresses'::regclass"),true);
 assert.equal(await scalar("select has_table_privilege('anon','public.customer_delivery_addresses','select')"),false);
 for(const privilege of ['select','insert','update','delete']) assert.equal(await scalar(`select has_table_privilege('authenticated','public.customer_delivery_addresses','${privilege}')`),true,`authenticated may ${privilege} own saved addresses under RLS`);
 await identity(alice,'authenticated');
 const own=(await rows("insert into public.customer_delivery_addresses(customer_id,label,address,phone) values($1,'Home','Cairo, Nasr City, 12 Example Street','+201000000111') returning address_id",[alice]))[0].address_id;
 assert.equal(Number(await scalar('select count(*) from public.customer_delivery_addresses')),1);
 await identity(bob,'authenticated');
 assert.equal(Number(await scalar('select count(*) from public.customer_delivery_addresses')),0,'another customer cannot read the saved address');
 await assert.rejects(()=>db.query("insert into public.customer_delivery_addresses(customer_id,label,address,phone) values($1,'Stolen','Cairo, Nasr City, 12 Example Street','+201000000111')",[alice]),/row-level security/);
 assert.equal((await rows('delete from public.customer_delivery_addresses where address_id=$1 returning 1',[own])).length,0,'another customer cannot delete the saved address');
 await identity(employee,'authenticated');
 assert.equal(Number(await scalar('select count(*) from public.customer_delivery_addresses')),0,'staff cannot read customer address books');
 await assert.rejects(()=>db.query("insert into public.customer_delivery_addresses(customer_id,label,address,phone) values($1,'Staff','Cairo, Nasr City, 12 Example Street','+201000000111')",[employee]),/row-level security|foreign key/);
 await identity(owner,'postgres');
 await db.query('delete from public.customer_delivery_addresses where address_id=$1',[own]);
});
await test('customer phone changes require a verified Auth phone and ordinary profile fields still save',async()=>{
 assert.equal(await scalar("select has_column_privilege('authenticated','public.customers','phone','update')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.save_customer_profile(text,text,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.save_customer_profile(text,text,date)','execute')"),true);
 await identity(alice,'authenticated');
 await db.query("select public.save_customer_profile('Alice Updated','LOCAL-ALICE','1990-01-02')");
 await assert.rejects(()=>db.query("update public.customers set phone='+201000000111' where id=$1",[alice]),/permission denied/);
 await assert.rejects(()=>db.query("select public.save_customer_profile('Alice Updated','+201000000111',null)"),/Phone ownership verification required/);
 await identity(alice,'postgres');
 await db.query("update auth.users set phone='+201000000111',phone_confirmed_at=clock_timestamp() where id=$1",[alice]);
 await identity(alice,'authenticated');
 const result=await scalar("select public.save_customer_profile('Alice Verified','+201000000111','1990-01-02')");
 assert.equal(result.saved,true);assert.equal(result.phone_verified,true);
 const stored=await rows('select full_name,phone,date_of_birth from public.customers where id=$1',[alice]);
 assert.equal(stored[0].phone,'+201000000111');assert.equal(stored[0].full_name,'Alice Verified');assert.equal(new Date(stored[0].date_of_birth).toISOString().slice(0,10),'1990-01-02');
 await identity(owner,'postgres');
});
await test('customer phone-change requests require recent verified-email reauthentication and owner control evidence',async()=>{
 const change='00000000-0000-4000-8000-000000000951';
 const rejected='00000000-0000-4000-8000-000000000952';
 await identity('','postgres');
 await db.query("update auth.users set email='alice@example.test',email_confirmed_at=clock_timestamp(),last_sign_in_at=clock_timestamp() where id=$1",[alice]);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.customer_phone_change_requests','select')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.request_customer_phone_change(uuid,text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.request_customer_phone_change(uuid,text)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.decide_customer_phone_change(uuid,text,text,text)','execute')"),true);
 await identity(alice,'authenticated');
 const pending=await scalar("select public.request_customer_phone_change($1,'+201000000951')",[change]);
 assert.equal(pending.status,'pending_owner_review');
 assert.equal(pending.phone_changed,false);
 assert.equal(pending.email_proves_phone_ownership,false);
 const [stillOld]=await rows('select phone from public.customers where id=$1',[alice]);
 assert.equal(stillOld.phone,'+201000000111');
 const retry=await scalar("select public.request_customer_phone_change($1,'+201000000951')",[change]);
 assert.deepEqual(retry,pending);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_my_customer_phone_change_status()','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.get_my_customer_phone_change_status()','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.get_my_customer_phone_change_status()','execute')"),true);
 assert.equal(await scalar("select (select not prosecdef from pg_proc where oid='public.get_my_customer_phone_change_status()'::regprocedure)"),true,'public status wrapper stays invoker-scoped');
 const ownStatus=await scalar('select public.get_my_customer_phone_change_status()');
 assert.equal(ownStatus.request_id,change);
 assert.equal(ownStatus.status,'pending');
 assert.equal(ownStatus.requested_phone_last4,'0951');
 assert.equal(Object.hasOwn(ownStatus,'requested_phone'),false,'self status never returns the full phone');
 await identity(bob,'authenticated');
 assert.equal(await scalar('select public.get_my_customer_phone_change_status()'),null,'another customer cannot observe the request');
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_my_customer_phone_change_status()'),/Customer (?:account|authentication) required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_my_customer_phone_change_status()'),/permission denied/);
 await identity(alice,'postgres');
 const [expiry]=await rows('select expires_at from private.customer_phone_change_requests where request_id=$1',[change]);
 await db.query("update private.customer_phone_change_requests set expires_at=clock_timestamp()-interval '1 hour' where request_id=$1",[change]);
 await identity(alice,'authenticated');
 assert.equal((await scalar('select public.get_my_customer_phone_change_status()')).status,'expired','expired requests remain visible to their owner');
 await identity(alice,'postgres');
 await db.query('update private.customer_phone_change_requests set expires_at=$2 where request_id=$1',[change,expiry.expires_at]);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query("select public.request_customer_phone_change($1,'+201000000952')",[change]),/Request ID reused/);
 await assert.rejects(()=>db.query("update public.customers set phone='+201000000953' where id=$1",[alice]),/permission denied/);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.list_customer_phone_change_requests()'),/Active owner required/);
 await identity(owner,'authenticated');
 const queue=await scalar('select public.list_customer_phone_change_requests()');
 assert.equal(queue.length,1);
 assert.equal(queue[0].requested_phone,'+201000000951');
 await identity('','postgres');
 const priorLinks=await scalar('select count(*) from private.offline_customer_trusted_links where auth_user_id=$1',[alice]);
 const priorVisits=await scalar('select count(*) from private.canonical_loyalty_visits where customer_id=$1',[alice]);
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query("select public.decide_customer_phone_change($1,null,null,'Owner reviewed this contact request')",[change]),/Decision and review reason required/);
 await assert.rejects(()=>db.query("select public.decide_customer_phone_change($1,'approve',null,'Checked customer in person')",[change]),/Independent in-person/);
 const approval=await scalar("select public.decide_customer_phone_change($1,'approve','in_person_customer_control','Customer demonstrated control of the new number in person')",[change]);
 assert.equal(approval.phone_changed,true);
 await identity('','postgres');
 const [updated]=await rows('select phone from public.customers where id=$1',[alice]);
 assert.equal(updated.phone,'+201000000951');
 assert.equal(await scalar('select count(*) from private.offline_customer_trusted_links where auth_user_id=$1',[alice]),priorLinks);
 assert.equal(await scalar('select count(*) from private.canonical_loyalty_visits where customer_id=$1',[alice]),priorVisits);
 assert.equal(Number(await scalar('select count(*) from private.customer_phone_change_audit where request_id=$1',[change])),2);
 await db.query('update auth.users set last_sign_in_at=clock_timestamp() where id=$1',[alice]);
 await identity(alice,'authenticated');
 await db.query("select public.request_customer_phone_change($1,'+201000000952')",[rejected]);
 await identity(owner,'authenticated');
 const decline=await scalar("select public.decide_customer_phone_change($1,'reject',null,'The in-person evidence was not sufficient')",[rejected]);
 assert.equal(decline.phone_changed,false);
 await identity('','postgres');
 const [unchanged]=await rows('select phone from public.customers where id=$1',[alice]);
 assert.equal(unchanged.phone,'+201000000951');
 assert.equal(Number(await scalar('select count(*) from private.customer_phone_change_audit where request_id=$1',[rejected])),2);
 await identity(owner,'postgres');
});
await test('approved payroll snapshots have capped owner-only partial payout records and report totals',async()=>{
 const payroll='00000000-0000-4000-8000-000000000901';
 const part='00000000-0000-4000-8000-000000000902';
 const final='00000000-0000-4000-8000-000000000903';
 const branch=await scalar('select default_branch_id()');
 await identity(owner,'postgres');
 await db.query("insert into private.hr_payroll(id,staff_id,from_date,to_date,scheduled_minutes,snapshot,request_id,approved_by) values($1,$2,'2026-11-01','2026-11-15',2400,'{\"net\":150,\"base_earned\":120,\"commission\":30}'::jsonb,gen_random_uuid(),$3)",[payroll,employee,owner]);
 await identity(owner,'authenticated');
 const initial=await scalar("select public.get_owner_payroll_payout_context($1,'2026-11-01','2026-11-30')",[branch]);
 assert.equal(Number(initial.approved_net),150);assert.equal(Number(initial.paid_total),0);assert.equal(Number(initial.remaining_total),150);assert.equal(initial.payouts[0].can_record_payout,true);
 const hrBefore=await scalar("select public.hr_action('read',$1::jsonb)",[JSON.stringify({staff_id:employee})]);
 const hrPayrollBefore=hrBefore.payroll.find(row=>row.id===payroll);
 assert.equal(Number(hrPayrollBefore.paid_amount),0);assert.equal(Number(hrPayrollBefore.remaining_amount),150);
 const partial=await scalar("select public.record_owner_payroll_payout($1,$2,$3,70,'cash','PAY-CASH-1','Local payroll payout fixture')",[part,payroll,branch]);
 assert.equal(partial.status,'recorded');assert.equal(partial.idempotent_replay,false);
 assert.deepEqual(await scalar("select public.record_owner_payroll_payout($1,$2,$3,70,'cash','PAY-CASH-1','Local payroll payout fixture')",[part,payroll,branch]),{...partial,idempotent_replay:true});
 const hrPartial=await scalar("select public.hr_action('read',$1::jsonb)",[JSON.stringify({staff_id:employee})]);
 const hrPayrollPartial=hrPartial.payroll.find(row=>row.id===payroll);
 assert.equal(Number(hrPayrollPartial.paid_amount),70);assert.equal(Number(hrPayrollPartial.remaining_amount),80);
 await assert.rejects(()=>db.query("select public.record_owner_payroll_payout($1,$2,$3,71,'cash','PAY-CASH-1','Changed payroll payout')",[part,payroll,branch]),/already used with different details/);
 await assert.rejects(()=>db.query("select public.record_owner_payroll_payout(gen_random_uuid(),$1,$2,81,'cash',null,'Overpayment')",[payroll,branch]),/exceeds approved payroll remaining/);
 const settled=await scalar("select public.record_owner_payroll_payout($1,$2,$3,80,'bank_transfer','PAY-BANK-1','Local payroll final payout')",[final,payroll,branch]);
 assert.equal(settled.status,'recorded');
 const finalContext=await scalar("select public.get_owner_payroll_payout_context($1,'2026-11-01','2026-11-30')",[branch]);
 assert.equal(Number(finalContext.paid_total),150);assert.equal(Number(finalContext.paid_in_branch),150);assert.equal(Number(finalContext.remaining_total),0);assert.equal(finalContext.payout_status,'paid');
 const hrSettled=await scalar("select public.hr_action('read',$1::jsonb)",[JSON.stringify({staff_id:employee})]);
 const hrPayrollSettled=hrSettled.payroll.find(row=>row.id===payroll);
 assert.equal(Number(hrPayrollSettled.paid_amount),150);assert.equal(Number(hrPayrollSettled.remaining_amount),0);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query("select public.record_owner_payroll_payout(gen_random_uuid(),$1,$2,1,'cash',null,'Manager attempt')",[payroll,branch]),/Owner payroll payout permission required/);
 await assert.rejects(()=>db.query("select public.get_owner_payroll_payout_context($1,'2026-11-01','2026-11-30')",[branch]),/Owner payroll payout report access/);
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select public.record_owner_payroll_payout(gen_random_uuid(),$1,$2,1,'cash',null,'Customer attempt')",[payroll,branch]),/Owner payroll payout permission required/);
 await identity(owner,'postgres');
 assert.equal(await scalar("select has_function_privilege('anon','public.record_owner_payroll_payout(uuid,uuid,uuid,numeric,text,text,text)','execute')"),false);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.owner_payroll_payouts','select')"),false);
 assert.equal(Number(await scalar('select count(*) from private.owner_payroll_payout_audit where payout_id in ($1,$2)',[partial.payout_id,settled.payout_id])),2);
 await assert.rejects(()=>db.query("update private.owner_payroll_payouts set amount=1 where payout_id=$1",[partial.payout_id]),/immutable/);
});
await test('approval-only PIN stays out of cashier login and cannot issue a cashier session',async()=>{
 const walkInIssuerDefinition=await scalar("select pg_get_functiondef('private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure)");
 assert.match(walkInIssuerDefinition,/cashier_walk_in_services_enabled/,'the latest cashier issuer enforces the owner policy');
 assert.doesNotMatch(walkInIssuerDefinition,/Future service start and configured service workers required/,'direct service issuance no longer requires a future booking time');
 const cashierWorker='00000000-0000-4000-8000-000000000041';
 const approvalWorker='00000000-0000-4000-8000-000000000042';
 const terminalAuth='00000000-0000-4000-8000-000000000043';
 const pairing='00000000-0000-4000-8000-000000000044';
 const vatProduct='00000000-0000-4000-8000-000000000049';
 const vatCashierSession='00000000-0000-4000-8000-000000000050';
 const vatSessionToken='qa-vat-cashier-session-00000000000000000000000000000000000000000000';
 await identity(owner,'postgres');
 const originalEmployeePermissions=await scalar('select permissions from public.staff_profiles where user_id=$1',[employee]);
 const hadEmployeeBranchAccess=await scalar('select exists(select 1 from public.staff_branch_access where user_id=$1 and branch_id=default_branch_id())',[employee]);
 const previousPinPolicyRows=await rows('select to_jsonb(p) as policy from private.cashier_pin_branch_policy p where branch_id=default_branch_id()');
 const previousPinPolicy=previousPinPolicyRows[0]?.policy ?? null;
 await db.query("update public.staff_profiles set permissions='{\"manager_discount_approval\":true}'::jsonb where user_id=$1",[employee]);
 await db.query(`insert into private.operational_workers(worker_id,branch_id,full_name,job_title,created_by)
   values($1,default_branch_id(),'QA cashier fixture','Cashier',$3),
         ($2,default_branch_id(),'QA approver fixture','Approver',$3)`,[cashierWorker,approvalWorker,owner]);
 await db.query("update private.operational_workers set linked_auth_user_id=$1 where worker_id=$2",[employee,approvalWorker]);
 await db.query(`insert into private.cashier_worker_pins(worker_id,branch_id,pin_hash,permissions,created_by,updated_by)
   values($1,default_branch_id(),extensions.crypt('111111',extensions.gen_salt('bf',4)),'{"cashier":true}'::jsonb,$2,$2)`,[cashierWorker,owner]);
 const pinSetup=await scalar(`select private.cashier_pin_owner_apply($1::uuid,'set',$2::uuid,'222222',
   '{"cashier":false,"invoice_discount":false,"discount_order":false,"refunds":false,"cancel":false,"price_edit":false,"manager_discount_approval":true,"max_discount_percent":0,"max_discount_amount":0}'::jsonb)`,[owner,approvalWorker]);
 assert.equal(pinSetup.ok,true);
 assert.equal(pinSetup.permissions.cashier,false);
 assert.equal(pinSetup.permissions.manager_discount_approval,true);
 await assert.rejects(()=>db.query(`select private.cashier_pin_owner_apply($1,'set',$2,'222223',
   '{"cashier":true,"booking_management":true}'::jsonb)`,[owner,approvalWorker]),
   /Linked employee booking-management and cashier permissions required/,
   'PIN booking authority is unavailable until the linked employee has both owner-granted capabilities');
 const rotated=await scalar(`select private.cashier_pin_owner_set_recoverable($1::uuid,$2::uuid,'333333',
   '{"cashier":false,"invoice_discount":false,"discount_order":false,"refunds":false,"cancel":false,"price_edit":false,"manager_discount_approval":true,"max_discount_percent":0,"max_discount_amount":0}'::jsonb)`,[owner,approvalWorker]);
 assert.equal(rotated.ok,true);
 assert.equal(await scalar('select pin_ciphertext from private.cashier_worker_pins where worker_id=$1',[approvalWorker]),null,
   'PIN rotation must not leave a decryptable copy');
 await identity(owner,'authenticated');
 assert.equal(await scalar("select has_function_privilege('authenticated','public.cashier_pin_owner_reveal(uuid)','execute')"),false,
   'authenticated owners cannot recover a current PIN');
 assert.equal(await scalar("select has_function_privilege('anon','public.cashier_pin_owner_reveal(uuid)','execute')"),false);
 await identity(owner,'postgres');
 await assert.rejects(()=>db.query(`select private.cashier_pin_owner_set_recoverable($1,$2,'11111','{"cashier":true}'::jsonb)`,[owner,approvalWorker]),/exactly six digits/);
 await assert.rejects(()=>db.query(`select private.cashier_pin_owner_set_recoverable($1,$2,'111111','{"cashier":true}'::jsonb)`,[owner,approvalWorker]),/already assigned/);
 await db.query(`insert into auth.users(id,email,email_confirmed_at) values($1,'qa-cashier-terminal@example.invalid',clock_timestamp())`,[terminalAuth]);
 await db.query(`insert into public.staff_profiles(user_id,full_name,role,permissions,is_active)
   values($1,'QA paired terminal','employee','{"cashier":true}'::jsonb,true)`,[terminalAuth]);
 await db.query(`insert into public.staff_branch_access(user_id,branch_id,can_edit_prices)
   values($1,default_branch_id(),false)`,[terminalAuth]);
 await db.query(`insert into private.cashier_terminal_pairings(pairing_id,pairing_hash,branch_id,device_label,owner_user_id,expires_at,consumed_at)
   values($1,repeat('f',64),default_branch_id(),'QA PIN fixture',$2,clock_timestamp()+interval '1 hour',clock_timestamp())`,[pairing,owner]);
 await db.query(`insert into private.cashier_terminals(auth_user_id,pairing_id,branch_id,device_label,created_by)
   values($1,$2,default_branch_id(),'QA PIN fixture',$3)`,[terminalAuth,pairing,owner]);
 await identity(owner,'authenticated');
 const context=await scalar('select public.cashier_pin_context(default_branch_id())');
 assert.deepEqual(context,{pin_required:true});
 assert.equal(await scalar("select has_function_privilege('authenticated','public.cashier_pin_roster(uuid)','execute')"),false);
 await identity(owner,'postgres');
 const denied=await scalar(`select private.cashier_pin_verify_and_issue($1::uuid,default_branch_id(),'222222',repeat('a',64))`,[terminalAuth]);
 assert.equal(denied.ok,false);
 assert.equal(Number(await scalar('select count(*) from private.cashier_pin_sessions where worker_id=$1',[approvalWorker])),0);
 // A paired branch with no active cashier-enabled worker still accepts input
 // on the keypad, but never creates a session or discloses the missing roster.
 await db.query("update private.cashier_worker_pins set is_active=false where worker_id=$1",[cashierWorker]);
 await db.query("update private.cashier_pin_branch_policy set pin_required=false where branch_id=default_branch_id()");
 const failedBeforeNoPin=Number(await scalar('select failed_attempts from private.cashier_pin_terminal_attempts where auth_user_id=$1 and branch_id=default_branch_id()',[terminalAuth]));
 const noActiveCashierPin=await scalar(`select private.cashier_pin_verify_and_issue($1::uuid,default_branch_id(),'999999',repeat('b',64))`,[terminalAuth]);
 assert.deepEqual(noActiveCashierPin,{ok:false,locked:false});
 assert.equal(Number(await scalar('select failed_attempts from private.cashier_pin_terminal_attempts where auth_user_id=$1 and branch_id=default_branch_id()',[terminalAuth])),failedBeforeNoPin+1);
 await db.query("update private.cashier_worker_pins set is_active=true where worker_id=$1",[cashierWorker]);
 await db.query("update private.cashier_pin_branch_policy set pin_required=true where branch_id=default_branch_id()");
 const terminalPinSession='qa-cashier-terminal-session-000000000000000000000000000000000000000000';
 const terminalPinSessionHash=await scalar("select encode(extensions.digest($1,'sha256'),'hex')",[terminalPinSession]);
 const allowed=await scalar(`select private.cashier_pin_verify_and_issue($1::uuid,default_branch_id(),'111111',$2)`,[terminalAuth,terminalPinSessionHash]);
 assert.equal(allowed.ok,true);
 assert.equal(allowed.worker_id,cashierWorker);
 assert.equal(allowed.worker_name,'QA cashier fixture');
 assert.equal(allowed.permissions.cashier,true);
 assert.equal(Number(await scalar('select count(*) from private.cashier_pin_sessions where worker_id=$1 and auth_user_id=$2',[cashierWorker,terminalAuth])),1);
 await identity(terminalAuth,'postgres');
 await db.query("select set_config('request.headers',$1,false)",[JSON.stringify({'x-cashier-pin-session':terminalPinSession})]);
 assert.equal(await scalar('select private.current_cashier_worker_id(default_branch_id())'),cashierWorker);
 // Exercise the production quote gate with a synthetic 180 EGP SKU. Unknown
 // owner status fails closed; owner-attested non-registration enables a zero-
 // VAT ordinary sale without an ETA connection; a registered owner state uses
 // the reviewed item classification and still does not depend on ETA.
 const vatBranch=await scalar('select default_branch_id()');
 await identity(owner,'postgres');
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,stock_quantity,is_active,is_public) values($1,$2,'product','QA VAT independence item','QA VAT independence item',180,5,true,false)",[vatProduct,vatBranch]);
 const invoicesBeforeVatQuote=Number(await scalar('select count(*) from public.business_invoices'));
 const vatSessionHash=await scalar("select encode(extensions.digest($1,'sha256'),'hex')",[vatSessionToken]);
 await db.query("insert into private.cashier_pin_sessions(token_hash,auth_user_id,worker_id,branch_id,permissions,expires_at) values($1,$2,$3,$4,'{\"cashier\":true}'::jsonb,clock_timestamp()+interval '10 minutes')",[vatSessionHash,terminalAuth,cashierWorker,vatBranch]);
 sessionFor.set(terminalAuth,vatCashierSession);
 await identity(terminalAuth,'authenticated');
 await db.query("select set_config('request.headers',$1,false)",[JSON.stringify({'x-cashier-pin-session':vatSessionToken})]);
 const vatCart=JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}]);
 await assert.rejects(()=>db.query("select public.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[vatBranch,vatCart]),/Owner must review and save the branch VAT registration status/);
 await identity(owner,'authenticated');
 const nonRegistered=await scalar("select public.save_owner_tax_registration_status(gen_random_uuid(),$1,0,'not_registered','Synthetic QA owner attestation only',true)",[vatBranch]);
 assert.equal(nonRegistered.registration_status,'not_registered');
 assert.equal(nonRegistered.owner_attested,true);assert.equal(nonRegistered.eta_submission_enabled,false);
 assert.ok(nonRegistered.vat_effective_at,'owner save returns an effective timestamp');
 await identity(terminalAuth,'authenticated');
 const nonRegisteredQuote=await scalar("select public.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[vatBranch,vatCart]);
 assert.equal(nonRegisteredQuote.total,180);assert.equal(nonRegisteredQuote.not_registered_net_amount_exact,180);
 assert.equal(nonRegisteredQuote.tax_amount_exact,0);assert.equal(nonRegisteredQuote.tax_status,'not_charged_owner_attested_not_registered');
 assert.equal(nonRegisteredQuote.document_kind,'commercial_sales_receipt');assert.equal(nonRegisteredQuote.vat_charged,false);
 assert.equal(nonRegisteredQuote.eta_submission_enabled,false);assert.equal(nonRegisteredQuote.eta_submission_state,'not_configured');
 assert.equal(nonRegisteredQuote.can_issue,true);assert.equal(nonRegisteredQuote.quote_only,true);
 assert.equal(nonRegisteredQuote.legally_verified_by_software,false);
 // Complete one real issuance path inside the rollback-isolated PGlite fixture:
 // save the quote, bind the customer/car, issue once, collect cash once, and
 // verify the ordinary receipt and stock movement without invoking ETA.
 await db.exec('begin');
 const draft='00000000-0000-4000-8000-000000000055';
 const startDraft='00000000-0000-4000-8000-000000000056';
 const saveDraft='00000000-0000-4000-8000-000000000057';
 const bindDraft='00000000-0000-4000-8000-000000000058';
 const issueRequest='00000000-0000-4000-8000-000000000059';
 const saleShift='00000000-0000-4000-8000-000000000060';
 const collect='00000000-0000-4000-8000-000000000061';
 const draftStart=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[startDraft,draft,vatBranch]);
 assert.equal(draftStart.version,1);
 const bound=await scalar("select public.bind_cashier_draft_subject($1,$2,$3,1,0,'app_customer',$4,$5)",[bindDraft,vatBranch,draft,alice,vehicle]);
 assert.equal(bound.binding_version,1);
 const saved=await scalar("select public.save_cashier_classified_reviewed_draft_with_reason($1,$2,1,$3,$4::jsonb,'fixed',0,null,null)",[
   saveDraft,draft,vatBranch,JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}])]);
 assert.equal(saved.quote.can_issue,true);assert.equal(saved.quote.total,180);
 assert.equal(saved.quote.tax_amount_exact,0);assert.equal(saved.quote.business_tax_status,'not_registered');
 const freshQuote=await scalar("select public.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[vatBranch,JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}])]);
 const withoutAsOf=(value)=>{const copy={...value};delete copy.as_of;return copy;};
 assert.deepEqual(withoutAsOf(freshQuote),withoutAsOf(saved.quote),'the current owner-reviewed VAT quote must match the quote stored on the draft');
 await identity(owner,'postgres');
 const savedPayload=await scalar('select payload from private.cashier_reviewed_drafts where draft_id=$1',[draft]);
 await identity(terminalAuth,'authenticated');
 const issueQuote=await scalar('select public.quote_cashier_cart_reviewed($1,$2::jsonb,$3,$4::numeric)',[
   vatBranch,JSON.stringify(savedPayload.items),savedPayload.discount_mode,savedPayload.discount_value]);
 assert.deepEqual(withoutAsOf(issueQuote),withoutAsOf(saved.quote),'issue RPC quote inputs must match the saved draft quote');
 await identity(owner,'postgres');
 const persistedQuote=await scalar('select quote from private.cashier_reviewed_drafts where draft_id=$1',[draft]);
 await identity(terminalAuth,'authenticated');
 assert.deepEqual(withoutAsOf(issueQuote),withoutAsOf(persistedQuote),'issue RPC quote must match the persisted draft quote');
 const boundQuote=await scalar("select public.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[vatBranch,JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}])]);
 assert.deepEqual(withoutAsOf(boundQuote),withoutAsOf(saved.quote),'customer binding must not silently change the tax/price quote');
 const issued=await scalar('select public.issue_cashier_invoice($1,$2,$3,2,1)',[issueRequest,vatBranch,draft]);
 assert.equal(issued.issued,true);assert.equal(issued.payment_requires_cashier_confirmation,true);
 assert.deepEqual(await scalar('select public.issue_cashier_invoice($1,$2,$3,2,1)',[issueRequest,vatBranch,draft]),issued,
   'exact issuance retry does not issue or decrement inventory twice');
 await db.query('select public.open_cashier_shift($1,$2,10)',[saleShift,vatBranch]);
 const collected=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',180,180,null,null,false,null)",[collect,saleShift,issued.invoice_id]);
 assert.equal(collected.payment_status,'paid');assert.equal(collected.sale_recorded,true);
 // Cash-first checkout creates an invoice and its first cash part atomically,
 // without requiring a separate unpaid-invoice action. Exact retries cannot
 // duplicate the payment event, payment part, or stock movement.
 const combinedDraft='00000000-0000-4000-8000-000000000062';
 const combinedStart='00000000-0000-4000-8000-000000000063';
 const combinedSave='00000000-0000-4000-8000-000000000064';
 const combinedBind='00000000-0000-4000-8000-000000000065';
 const combinedIssue='00000000-0000-4000-8000-000000000066';
 const combinedPayment='00000000-0000-4000-8000-000000000067';
 const combinedStarted=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[combinedStart,combinedDraft,vatBranch]);
 assert.equal(combinedStarted.version,1);
 const combinedBound=await scalar("select public.bind_cashier_draft_subject($1,$2,$3,1,0,'app_customer',$4,$5)",[combinedBind,vatBranch,combinedDraft,alice,vehicle]);
 assert.equal(combinedBound.binding_version,1);
 const combinedSaved=await scalar("select public.save_cashier_classified_reviewed_draft_with_reason($1,$2,1,$3,$4::jsonb,'fixed',0,null,null)",[
   combinedSave,combinedDraft,vatBranch,JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}])]);
 assert.equal(combinedSaved.quote.can_issue,true);assert.equal(combinedSaved.quote.total,180);
 const cashFirst=await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,2,1,$5,180,200,null,null,null,null)",[
   combinedIssue,combinedPayment,vatBranch,combinedDraft,saleShift]);
 assert.equal(cashFirst.kind,'cashier_draft_cash_checkout_v1');assert.equal(cashFirst.issued,true);
 assert.equal(cashFirst.payment_status,'paid');assert.equal(cashFirst.sale_recorded,true);
 assert.equal(Number(cashFirst.collected_amount),180);assert.equal(Number(cashFirst.cash_tendered),200);assert.equal(Number(cashFirst.change_given),20);
 assert.equal(cashFirst.payment_gateway_invoked,false);
 assert.deepEqual(await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,2,1,$5,180,200,null,null,null,null)",[
   combinedIssue,combinedPayment,vatBranch,combinedDraft,saleShift]),cashFirst,'exact combined checkout retry returns the same sale and receipt');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[vatProduct])),3);
 assert.equal(Number(await scalar("select count(*) from public.business_inventory_movements where invoice_id=$1 and event_type='pos_sale'",[issued.invoice_id])),1);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[issued.invoice_id])),1);
 assert.equal(Number(await scalar("select count(*) from public.business_inventory_movements where invoice_id=$1 and event_type='pos_sale'",[cashFirst.invoice_id])),1);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[cashFirst.invoice_id])),1);
 assert.equal(Number(await scalar('select count(*) from private.cashier_invoice_payment_parts where invoice_id=$1',[cashFirst.invoice_id])),1);
 // Anonymous product-only sale: no customer/car subject or employee is needed,
 // while the normal same-branch cashier PIN session, open shift, reviewed
 // quote, stock movement and idempotent cash collection remain mandatory.
 const productOnlyDraft='00000000-0000-4000-8000-000000000080';
 const productOnlyStart='00000000-0000-4000-8000-000000000081';
 const productOnlySave='00000000-0000-4000-8000-000000000082';
 const productOnlyIssue='00000000-0000-4000-8000-000000000083';
 const productOnlyPayment='00000000-0000-4000-8000-000000000084';
 await identity(owner,'postgres');
 await db.query('update public.business_catalog_items set price=35 where item_id=$1',[vatProduct]);
 await identity(terminalAuth,'authenticated');
 const productOnlyStarted=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[productOnlyStart,productOnlyDraft,vatBranch]);
 assert.equal(productOnlyStarted.version,1);
 const productOnlySaved=await scalar("select public.save_cashier_classified_reviewed_draft_with_reason($1,$2,1,$3,$4::jsonb,'fixed',0,null,null)",[productOnlySave,productOnlyDraft,vatBranch,JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}])]);
 assert.equal(productOnlySaved.quote.can_issue,true);
 assert.equal(Number(productOnlySaved.quote.total),35,'a product-only quote uses product price without requiring a vehicle-class service price');
 const productOnlySale=await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,2,0,$5,35,100,null,null,null,null)",[productOnlyIssue,productOnlyPayment,vatBranch,productOnlyDraft,saleShift]);
 assert.equal(productOnlySale.issued,true);assert.equal(productOnlySale.payment_status,'paid');assert.equal(productOnlySale.payment_gateway_invoked,false);
 assert.equal(Number(productOnlySale.collected_amount),35);assert.equal(Number(productOnlySale.cash_tendered),100);assert.equal(Number(productOnlySale.change_given),65);
 assert.deepEqual(await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,2,0,$5,35,100,null,null,null,null)",[productOnlyIssue,productOnlyPayment,vatBranch,productOnlyDraft,saleShift]),productOnlySale,'unbound product checkout retries do not duplicate invoice, payment or stock');
 await identity(owner,'postgres');
 const productOnlyProof=await scalar("select jsonb_build_object('subject',p.subject,'customer_id',o.customer_id,'plate_number',o.plate_number,'sales', (select count(*) from public.business_payment_events e where e.invoice_id=p.invoice_id and e.event_type='sale'),'stock_moves',(select count(*) from public.business_inventory_movements m where m.invoice_id=p.invoice_id and m.event_type='pos_sale')) from private.cashier_invoice_postings p join public.business_orders o using(order_id) where p.request_id=$1",[productOnlyIssue]);
 assert.equal(productOnlyProof.subject.kind,'walk_in_product');assert.equal(productOnlyProof.customer_id,null);assert.equal(productOnlyProof.plate_number,null);assert.equal(Number(productOnlyProof.sales),1);assert.equal(Number(productOnlyProof.stock_moves),1);
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_invoice_terms where invoice_id=$1',[productOnlySale.invoice_id])),0,
   'an anonymous product-only sale has no loyalty subject and must not create a loyalty-terms row');
 assert.equal(Number(await scalar('select total from public.business_invoices where invoice_id=$1',[productOnlySale.invoice_id])),35);
 assert.equal(Number(await scalar('select count(*) from public.business_payment_events where invoice_id=$1 and event_type=\'sale\'',[productOnlySale.invoice_id])),1,'product sale collection is recorded exactly once');
 assert.equal(Number(await scalar('select count(*) from public.business_inventory_movements where invoice_id=$1 and event_type=\'pos_sale\'',[productOnlySale.invoice_id])),1,'product stock decreases exactly once');
 // A manager-approved discount is consumed when it is saved to the immutable
 // quote. Issuance happens later, potentially after the five-minute PIN
 // challenge expires, and must rehydrate only that exact saved approval.
 const managerDiscountDraft=await scalar('select gen_random_uuid()');
 const managerDiscountStart=await scalar('select gen_random_uuid()');
 const managerDiscountSave=await scalar('select gen_random_uuid()');
 const managerDiscountApprovedSave=await scalar('select gen_random_uuid()');
 const managerDiscountIssue=await scalar('select gen_random_uuid()');
 const managerDiscountPayment=await scalar('select gen_random_uuid()');
 const managerDiscountToken='qa-manager-approved-cashier-discount-token-000000000000000000000000000000000000000000000000';
 const managerDiscountTokenHash=await scalar("select encode(extensions.digest($1,'sha256'),'hex')",[managerDiscountToken]);
 const managerDiscountItems=JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}]);
 await identity(terminalAuth,'authenticated');
 const managerDiscountStarted=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[
   managerDiscountStart,managerDiscountDraft,vatBranch]);
 assert.equal(managerDiscountStarted.version,1);
 const managerDiscountInitial=await scalar("select public.save_cashier_classified_reviewed_draft_with_reason($1,$2,1,$3,$4::jsonb,'fixed',0,null,null)",[
   managerDiscountSave,managerDiscountDraft,vatBranch,managerDiscountItems]);
 assert.equal(managerDiscountInitial.version,2);assert.equal(Number(managerDiscountInitial.quote.total),35);
 await identity(terminalAuth,'postgres');
 const managerDiscountApproval=await scalar(`select private.cashier_pin_issue_discount_approval(
   $1,$2,$3,'333333',$4,$5,2,$6::jsonb,null,'fixed',1,
   'QA manager approved cash checkout discount',$7)`,[
   terminalAuth,vatSessionToken,approvalWorker,vatBranch,managerDiscountDraft,
   managerDiscountItems,managerDiscountTokenHash]);
 assert.equal(managerDiscountApproval.ok,true,'manager PIN authorizes the exact draft discount independently of cashier limits');
 await identity(terminalAuth,'authenticated');
 const managerDiscountSaved=await scalar(`select public.save_cashier_classified_reviewed_draft_with_manager_approval(
   $1,$2,2,$3,$4::jsonb,'fixed',1,null,'QA manager approved cash checkout discount',$5)`,[
   managerDiscountApprovedSave,managerDiscountDraft,vatBranch,managerDiscountItems,managerDiscountToken]);
 assert.equal(managerDiscountSaved.version,3);assert.equal(Number(managerDiscountSaved.quote.total),34);
 await identity(owner,'postgres');
 const managerDiscountStockBefore=Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[vatProduct]));
 await identity(terminalAuth,'authenticated');
 const managerDiscountSale=await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,3,0,$5,34,40,null,null,null,null)",[
   managerDiscountIssue,managerDiscountPayment,vatBranch,managerDiscountDraft,saleShift]);
 assert.equal(managerDiscountSale.issued,true);assert.equal(managerDiscountSale.payment_status,'paid');
 assert.equal(Number(managerDiscountSale.collected_amount),34);assert.equal(Number(managerDiscountSale.cash_tendered),40);
 assert.equal(Number(managerDiscountSale.change_given),6);assert.equal(managerDiscountSale.payment_gateway_invoked,false);
 assert.deepEqual(await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,3,0,$5,34,40,null,null,null,null)",[
   managerDiscountIssue,managerDiscountPayment,vatBranch,managerDiscountDraft,saleShift]),managerDiscountSale,
   'manager-approved discounted checkout retry returns the same invoice and payment');
 await identity(owner,'postgres');
 const managerDiscountProof=await scalar(`select jsonb_build_object(
   'subject',p.subject,'total',(select total from public.business_invoices where invoice_id=p.invoice_id),
   'sales',(select count(*) from public.business_payment_events e where e.invoice_id=p.invoice_id and e.event_type='sale'),
   'payment_parts',(select count(*) from private.cashier_invoice_payment_parts e where e.invoice_id=p.invoice_id),
   'stock_moves',(select count(*) from public.business_inventory_movements m where m.invoice_id=p.invoice_id and m.event_type='pos_sale'),
   'manager',(select approved_by_worker_id from private.cashier_discount_audit where draft_id=p.draft_id and approval_id is not null))
   from private.cashier_invoice_postings p where p.request_id=$1`,[managerDiscountIssue]);
 assert.equal(managerDiscountProof.subject.kind,'walk_in_product');assert.equal(Number(managerDiscountProof.total),34);
 assert.equal(Number(managerDiscountProof.sales),1);assert.equal(Number(managerDiscountProof.payment_parts),1);
 assert.equal(Number(managerDiscountProof.stock_moves),1);assert.equal(managerDiscountProof.manager,approvalWorker);
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[vatProduct])),managerDiscountStockBefore-1,
   'approved discount checkout decrements inventory exactly once');
 const cancelDraft='00000000-0000-4000-8000-000000000085';
 const cancelStart='00000000-0000-4000-8000-000000000086';
 const cancelSave='00000000-0000-4000-8000-000000000087';
 const cancelCommand='00000000-0000-4000-8000-000000000088';
 await identity(terminalAuth,'authenticated');
 await db.query("select set_config('request.headers',$1,false)",[JSON.stringify({'x-cashier-pin-session':vatSessionToken})]);
 const cancelStarted=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[cancelStart,cancelDraft,vatBranch]);
 assert.equal(cancelStarted.version,1);
 const cancelSaved=await scalar("select public.save_cashier_classified_reviewed_draft($1,$2,1,$3,$4::jsonb,'fixed',0,null)",[
   cancelSave,cancelDraft,vatBranch,JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}])]);
 assert.equal(cancelSaved.version,2);
 const cancelReceipt=await scalar("select public.cancel_cashier_draft($1,$2,$3,2,'Cashier cancelled unpaid draft')",[
   cancelCommand,vatBranch,cancelDraft]);
 assert.deepEqual(cancelReceipt,{draft_id:cancelDraft,state:'cancelled',financial_operation:false},
   'an owned unpaid draft cancels without a separate cancel PIN action permission');
 assert.deepEqual(await scalar("select public.cancel_cashier_draft($1,$2,$3,2,'Cashier cancelled unpaid draft')",[
   cancelCommand,vatBranch,cancelDraft]),cancelReceipt,'same cancellation request is idempotent');
 const openAfterCancel=await scalar('select public.list_cashier_open_drafts($1)',[vatBranch]);
 assert.equal(openAfterCancel.drafts.some(row=>row.draft_id===cancelDraft),false,
   'a cancelled draft disappears from the open list immediately');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from private.cashier_invoice_postings where draft_id=$1',[cancelDraft])),0,
   'cancelling an unpaid draft never creates an invoice posting or financial event');
 // A zero-stock product remains sellable under the owner default `allow`
 // policy. The receipt records a negative balance and an explicit, auditable
 // shortage movement; an exact cash-checkout retry is idempotent.
 const deficitProduct=await scalar('select gen_random_uuid()');
 const deficitDraft=await scalar('select gen_random_uuid()');
 const deficitStart=await scalar('select gen_random_uuid()');
 const deficitSave=await scalar('select gen_random_uuid()');
 const deficitIssue=await scalar('select gen_random_uuid()');
 const deficitPayment=await scalar('select gen_random_uuid()');
 await identity(owner,'postgres');
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,stock_quantity,is_active,is_public) values($1,$2,'product','QA zero stock sale','QA zero stock sale',35,0,true,false)",[deficitProduct,vatBranch]);
 assert.equal(await scalar('select private.cashier_inventory_sale_policy($1)',[vatBranch]),'allow');
 await identity(terminalAuth,'authenticated');
 const deficitStarted=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[deficitStart,deficitDraft,vatBranch]);
 assert.equal(deficitStarted.version,1);
 const deficitSaved=await scalar("select public.save_cashier_classified_reviewed_draft_with_reason($1,$2,1,$3,$4::jsonb,'fixed',0,null,null)",[deficitSave,deficitDraft,vatBranch,JSON.stringify([{item_id:deficitProduct,quantity:1,staff_ids:[]}])]);
 assert.equal(deficitSaved.quote.can_issue,true);
 assert.equal(deficitSaved.quote.inventory_policy,'allow');
 assert.equal(deficitSaved.quote.inventory_shortages.length,1);
 assert.equal(Number(deficitSaved.quote.inventory_shortages[0].available_quantity),0);
 const deficitSale=await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,2,0,$5,35,100,null,null,null,null)",[deficitIssue,deficitPayment,vatBranch,deficitDraft,saleShift]);
 assert.equal(deficitSale.issued,true);assert.equal(deficitSale.payment_status,'paid');
 assert.equal(Number(deficitSale.collected_amount),35);assert.equal(Number(deficitSale.cash_tendered),100);assert.equal(Number(deficitSale.change_given),65);
 assert.deepEqual(await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,2,0,$5,35,100,null,null,null,null)",[deficitIssue,deficitPayment,vatBranch,deficitDraft,saleShift]),deficitSale,'zero-stock sale retry returns the original invoice and payment');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[deficitProduct])),-1);
 const deficitMovement=await scalar("select jsonb_build_object('count',count(*),'before',min(before_quantity),'after',min(after_quantity),'untracked',bool_or(before_quantity_was_untracked)) from public.business_inventory_movements where invoice_id=$1 and item_id=$2 and event_type='pos_sale'",[deficitSale.invoice_id,deficitProduct]);
 assert.equal(Number(deficitMovement.count),1);assert.equal(Number(deficitMovement.before),0);assert.equal(Number(deficitMovement.after),-1);assert.equal(deficitMovement.untracked,false);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[deficitSale.invoice_id])),1);
 assert.equal(Number(await scalar("select count(*) from private.admin_notification_events e join public.business_inventory_movements m on m.movement_id=e.source_id where e.category='inventory' and e.template_code='inventory_zero' and m.invoice_id=$1",[deficitSale.invoice_id])),1,'crossing from zero into deficit emits one owner inventory notification');
 // Owner warning mode still permits checkout and exposes the shortage. Block
 // mode is enforced by the server quote gate; switching policies is audited.
 await identity(owner,'authenticated');
 await scalar('select public.save_inventory_sale_policy(gen_random_uuid(),$1,\'warn\')',[vatBranch]);
 await identity(terminalAuth,'authenticated');
 const warningQuote=await scalar("select public.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[vatBranch,JSON.stringify([{item_id:deficitProduct,quantity:1,staff_ids:[]}])]);
 assert.equal(warningQuote.can_issue,true);assert.equal(warningQuote.inventory_policy,'warn');assert.equal(warningQuote.inventory_shortages.length,1);
 await identity(owner,'authenticated');
 await scalar('select public.save_inventory_sale_policy(gen_random_uuid(),$1,\'block\')',[vatBranch]);
 await identity(terminalAuth,'authenticated');
 const blockedQuote=await scalar("select public.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[vatBranch,JSON.stringify([{item_id:deficitProduct,quantity:1,staff_ids:[]}])]);
 assert.equal(blockedQuote.can_issue,false);assert.equal(blockedQuote.inventory_policy,'block');
 await identity(owner,'authenticated');
 await scalar('select public.save_inventory_sale_policy(gen_random_uuid(),$1,\'allow\')',[vatBranch]);
 // Keep the inventory state tables private even if a future grant is added.
 // The approved SECURITY DEFINER paths remain functional as owner/cashier.
 for(const table of ['branch_inventory_sale_policies','branch_inventory_sale_policy_requests']){
  assert.equal(await scalar('select relrowsecurity from pg_class where oid=$1::regclass',[`private.${table}`]),true,
   `${table} must have RLS enabled`);
  assert.equal(Number(await scalar(`select count(*) from pg_policies where schemaname='private' and tablename=$1 and policyname like '%deny_direct_access'`,[table])),1,
   `${table} must have an explicit deny-direct policy`);
  for(const role of ['anon','authenticated','service_role']){
   for(const privilege of ['select','insert','update','delete']){
    assert.equal(await scalar('select has_table_privilege($1,$2,$3)',[role,`private.${table}`,privilege]),false,
     `${role} must not have direct ${privilege} on private.${table}`);
   }
  }
 }
 await identity(terminalAuth,'authenticated');
 await db.exec('savepoint inventory_policy_direct_read_denial');
 try {
  await assert.rejects(()=>db.query('select policy from private.branch_inventory_sale_policies'),/permission denied/i,
   'cashier JWT cannot read private inventory policy state directly');
 } finally {
  await db.exec('rollback to inventory_policy_direct_read_denial');
  await db.exec('release inventory_policy_direct_read_denial');
 }
 const rlsProtectedQuote=await scalar("select public.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[
  vatBranch,JSON.stringify([{item_id:deficitProduct,quantity:1,staff_ids:[]}]),
 ]);
 assert.equal(rlsProtectedQuote.inventory_policy,'allow',
  'cashier still reaches the policy through the approved server function after RLS is enabled');
 await identity(owner,'authenticated');
 const rlsProtectedPolicy=await scalar('select public.get_inventory_sale_policy($1)',[vatBranch]);
 assert.equal(rlsProtectedPolicy.policy,'allow','owner read RPC still works through the security-definer boundary');
 await identity(owner,'postgres');
 await db.query('update public.business_catalog_items set price=180 where item_id=$1',[vatProduct]);
 // Marketing coupons run inside the authorized cashier path. The customer is
 // bound, discount is server-computed, redemption is written with issuance,
 // and an exact cash-checkout retry cannot redeem twice.
 const posCoupon='00000000-0000-4000-8000-0000000000c0';
 const posCouponDraft='00000000-0000-4000-8000-0000000000c1';
 const posCouponStart='00000000-0000-4000-8000-0000000000c2';
 const posCouponBind='00000000-0000-4000-8000-0000000000c3';
 const posCouponSave='00000000-0000-4000-8000-0000000000c4';
 const posCouponApply='00000000-0000-4000-8000-0000000000c5';
 const posCouponIssue='00000000-0000-4000-8000-0000000000c6';
 const posCouponPayment='00000000-0000-4000-8000-0000000000c7';
 await identity(owner,'postgres');
 await db.query('update public.business_catalog_items set is_public=true where item_id=$1',[vatProduct]);
 await db.query(`insert into public.business_coupons(
   coupon_id,code,title,discount_type,discount_value,minimum_subtotal,per_customer_limit,
   excluded_item_ids,first_purchase_only,target_customer_ids,is_public,is_active,branch_id,created_by,starts_at,ends_at
 ) values($1,'QA-CASH-10-POS','QA cashier coupon','percentage',10,1,1,'{}',false,array[$2]::uuid[],true,true,$3,$4,now()-interval '1 hour',now()+interval '1 day')`,
   [posCoupon,alice,vatBranch,owner]);
 assert.equal(await scalar('select is_public from public.business_catalog_items where item_id=$1',[vatProduct]),true,
   'cashier coupon test uses an item already eligible for published marketing offers');
 await identity(terminalAuth,'authenticated');
 const posCouponStarted=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[posCouponStart,posCouponDraft,vatBranch]);
 assert.equal(posCouponStarted.version,1);
 const posCouponBound=await scalar("select public.bind_cashier_draft_subject($1,$2,$3,1,0,'app_customer',$4,$5)",
   [posCouponBind,vatBranch,posCouponDraft,alice,vehicle]);
 assert.equal(posCouponBound.binding_version,1);
 const posCouponSaved=await scalar("select public.save_cashier_classified_reviewed_draft_with_reason($1,$2,1,$3,$4::jsonb,'fixed',0,null,null)",
   [posCouponSave,posCouponDraft,vatBranch,JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}])]);
 assert.equal(posCouponSaved.quote.can_issue,true);
 const posCouponApplied=await scalar('select public.apply_cashier_coupon_to_draft($1,$2,$3,2,$4)',
   [posCouponApply,vatBranch,posCouponDraft,'QA-CASH-10-POS']);
 assert.equal(posCouponApplied.version,3);assert.equal(posCouponApplied.coupon_code,'QA-CASH-10-POS');
 assert.equal(Number(posCouponApplied.discount_amount),18);assert.equal(Number(posCouponApplied.quote.total),162);
 assert.deepEqual(await scalar('select public.apply_cashier_coupon_to_draft($1,$2,$3,2,$4)',
   [posCouponApply,vatBranch,posCouponDraft,'QA-CASH-10-POS']),posCouponApplied,'same coupon request is idempotent');
 const posCouponSale=await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,3,1,$5,162,200,null,null,null,null)",
   [posCouponIssue,posCouponPayment,vatBranch,posCouponDraft,saleShift]);
 assert.equal(posCouponSale.payment_status,'paid');assert.equal(posCouponSale.sale_recorded,true);
 assert.equal(Number(posCouponSale.collected_amount),162);assert.equal(Number(posCouponSale.change_given),38);
 assert.deepEqual(await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'product',$3,$4,3,1,$5,162,200,null,null,null,null)",
   [posCouponIssue,posCouponPayment,vatBranch,posCouponDraft,saleShift]),posCouponSale,'coupon checkout retry returns the original receipt');
 await identity(owner,'postgres');
 const posCouponProof=await scalar(`select jsonb_build_object(
   'sales',(select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'),
   'stock_moves',(select count(*) from public.business_inventory_movements where invoice_id=$1 and event_type='pos_sale'),
   'redemptions',(select count(*) from public.business_coupon_redemptions where order_id=(select order_id from public.business_invoices where invoice_id=$1)),
   'order_coupon',(select jsonb_build_object('code',coupon_code,'amount',coupon_discount) from public.business_orders where order_id=(select order_id from public.business_invoices where invoice_id=$1)),
   'invoice_order_id',(select order_id from public.business_invoices where invoice_id=$1),
   'application_status',(select status from private.cashier_coupon_applications where draft_id=$2))`,
   [posCouponSale.invoice_id,posCouponDraft]);
 assert.equal(Number(posCouponProof.sales),1);assert.equal(Number(posCouponProof.stock_moves),1);
 assert.equal(Number(posCouponProof.redemptions),1,JSON.stringify(posCouponProof));assert.equal(posCouponProof.order_coupon.code,'QA-CASH-10-POS');
 assert.equal(Number(posCouponProof.order_coupon.amount),18);assert.equal(posCouponProof.application_status,'redeemed');
 await identity(terminalAuth,'authenticated');
 const posCouponAgain=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[
   '00000000-0000-4000-8000-0000000000c8','00000000-0000-4000-8000-0000000000c9',vatBranch]);
 assert.equal(posCouponAgain.version,1);
 await scalar("select public.bind_cashier_draft_subject($1,$2,$3,1,0,'app_customer',$4,$5)",[
   '00000000-0000-4000-8000-0000000000ca',vatBranch,'00000000-0000-4000-8000-0000000000c9',alice,vehicle]);
 await scalar("select public.save_cashier_classified_reviewed_draft($1,$2,1,$3,$4::jsonb,'fixed',0,null)",[
   '00000000-0000-4000-8000-0000000000cb','00000000-0000-4000-8000-0000000000c9',vatBranch,
   JSON.stringify([{item_id:vatProduct,quantity:1,staff_ids:[]}])]);
 await db.exec('savepoint coupon_customer_limit');
 try {
   await assert.rejects(()=>scalar('select public.apply_cashier_coupon_to_draft($1,$2,$3,2,$4)',[
     '00000000-0000-4000-8000-0000000000cc',vatBranch,'00000000-0000-4000-8000-0000000000c9','QA-CASH-10-POS']),/Coupon not eligible|usage limit/,
     'customer usage limits are rechecked by the server');
 } finally {
   await db.exec('rollback to coupon_customer_limit');await db.exec('release coupon_customer_limit');
 }
 await identity(owner,'postgres');
 await identity(terminalAuth,'authenticated');
 // Direct service sale uses server-generated Cairo time, not the booking
 // calendar. It still uses an authorized same-branch cashier shift and the
 // owner's per-branch policy. The same service remains subject to appointment
 // hours when inserted as an advance booking.
 const walkDraft='00000000-0000-4000-8000-000000000068';
 const walkStart='00000000-0000-4000-8000-000000000069';
 const walkSave='00000000-0000-4000-8000-000000000070';
 const walkIssue='00000000-0000-4000-8000-000000000072';
 const walkPayment='00000000-0000-4000-8000-000000000073';
 await identity(owner,'postgres');
 await db.query('update public.business_branches set cashier_walk_in_services_enabled=false where branch_id=$1',[vatBranch]);
 await db.query('update public.business_branch_hours set is_open=false where branch_id=$1',[vatBranch]);
 await db.query("insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on) values($1,0,0,'EGP',current_date) on conflict(staff_id) do nothing",[employee]);
 await identity(terminalAuth,'authenticated');
 const walkStarted=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[walkStart,walkDraft,vatBranch]);
 assert.equal(walkStarted.version,1);
 const walkItems=JSON.stringify([{item_id:service,quantity:1,staff_ids:[employee],vehicle_class_code:'sedan'}]);
 const walkSaved=await scalar("select public.save_cashier_classified_reviewed_draft_with_reason($1,$2,1,$3,$4::jsonb,'fixed',0,'sedan',null)",[
   walkSave,walkDraft,vatBranch,walkItems]);
 assert.equal(walkSaved.quote.can_issue,true,'the synthetic service has owner-reviewed price, car class, staffing and tax terms');
 await db.exec('savepoint walk_in_owner_policy_denial');
 let walkPolicyFailure;
 try { await db.query("select public.cashier_checkout_draft_with_cash($1,$2,'walk_in_service',$3,$4,2,0,$5,$6,$6,null,null,null,null)",[
   walkIssue,walkPayment,vatBranch,walkDraft,saleShift,walkSaved.quote.total,
 ]); } catch(error) { walkPolicyFailure=error; }
 await db.exec('rollback to savepoint walk_in_owner_policy_denial');
 await db.exec('release savepoint walk_in_owner_policy_denial');
 assert.match(String(walkPolicyFailure?.message),/Cashier Walk-in service sales are disabled or require an open cashier shift/);
 await identity(owner,'postgres');
 await db.query('update public.business_branches set cashier_walk_in_services_enabled=true where branch_id=$1',[vatBranch]);
 await identity(terminalAuth,'authenticated');
 const walkSale=await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'walk_in_service',$3,$4,2,0,$5,$6,$6,null,null,null,null)",[
   walkIssue,walkPayment,vatBranch,walkDraft,saleShift,walkSaved.quote.total,
 ]);
 assert.equal(walkSale.issued,true);assert.equal(walkSale.payment_status,'paid');assert.equal(walkSale.payment_gateway_invoked,false);
 assert.deepEqual(await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'walk_in_service',$3,$4,2,0,$5,$6,$6,null,null,null,null)",[
   walkIssue,walkPayment,vatBranch,walkDraft,saleShift,walkSaved.quote.total,
 ]),walkSale,'an exact direct-sale retry returns one invoice and one collection');
 await identity(owner,'postgres');
 const walkRows=await rows(`select b.booking_source,b.booking_date,b.booking_time,b.customer_id,b.vehicle_id,b.vehicle_class_code,i.issued_at,i.invoice_id
   from private.cashier_invoice_postings p join public.business_invoices i on i.invoice_id=p.invoice_id
   join private.cashier_service_worklines w on w.invoice_id=i.invoice_id
   join public.bookings b on b.id=w.booking_id where p.request_id=$1`,[walkIssue]);
 assert.equal(walkRows.length,1);assert.equal(walkRows[0].booking_source,'cashier_walk_in');
 assert.equal(walkRows[0].customer_id,null,'direct service sale does not create or require a customer record');
 assert.equal(walkRows[0].vehicle_id,null,'direct service sale does not create or require a vehicle record');
 assert.equal(walkRows[0].vehicle_class_code,'sedan','class-based service price is frozen without a vehicle record');
 const localWalkTime=await scalar("select (($1::timestamptz at time zone 'Africa/Cairo')::date=$2 and ($1::timestamptz at time zone 'Africa/Cairo')::time=$3::time)",[
   walkRows[0].issued_at,walkRows[0].booking_date,walkRows[0].booking_time,
 ]);
 assert.equal(localWalkTime,true,'the service visit time comes from the server and matches the invoice in Cairo time');
 const walkSnapshot=await scalar('select private.invoice_snapshot($1)',[walkSale.invoice_id]);
 assert.equal(walkSnapshot.service_appointments?.length,1,'the immutable invoice snapshot retains its service date and time');
 assert.equal(walkSnapshot.service_appointments[0].service_date,new Date(walkRows[0].booking_date).toISOString().slice(0,10));
 assert.equal(walkSnapshot.service_appointments[0].service_time,String(walkRows[0].booking_time));
 assert.equal(walkSnapshot.service_appointments[0].booking_source,'cashier_walk_in');
 // Scheduled appointments use the same cashier collection route while the
 // branch's Walk-in policy stays disabled. Their selected Cairo slot remains
 // subject to business hours and is frozen into the receipt independently of
 // the invoice issue time.
 const scheduledDraft='00000000-0000-4000-8000-000000000074';
 const scheduledStart='00000000-0000-4000-8000-000000000075';
 const scheduledSave='00000000-0000-4000-8000-000000000076';
 const scheduledBind='00000000-0000-4000-8000-000000000077';
 const scheduledIssue='00000000-0000-4000-8000-000000000078';
 const scheduledPayment='00000000-0000-4000-8000-000000000079';
 await identity(owner,'postgres');
 await db.query('update public.business_branches set cashier_walk_in_services_enabled=false where branch_id=$1',[vatBranch]);
 await db.query('update public.business_branch_hours set is_open=true,opens_at=$2,closes_at=$3 where branch_id=$1',[vatBranch,'09:00','22:00']);
 assert.equal(await scalar('select cashier_walk_in_services_enabled from public.business_branches where branch_id=$1',[vatBranch]),false,
   'scheduled service checkout does not require the owner to enable Walk-in sales');
 await identity(terminalAuth,'authenticated');
 const scheduledStarted=await scalar('select public.start_cashier_reviewed_draft($1,$2,$3)',[scheduledStart,scheduledDraft,vatBranch]);
 assert.equal(scheduledStarted.version,1);
 const scheduledBound=await scalar("select public.bind_cashier_draft_subject($1,$2,$3,1,0,'app_customer',$4,$5)",[scheduledBind,vatBranch,scheduledDraft,alice,vehicle]);
 assert.equal(scheduledBound.binding_version,1);
 const scheduledSaved=await scalar("select public.save_cashier_classified_reviewed_draft_with_reason($1,$2,1,$3,$4::jsonb,'fixed',0,null,null)",[
   scheduledSave,scheduledDraft,vatBranch,walkItems]);
 const scheduledSale=await scalar("select public.cashier_checkout_draft_with_cash($1,$2,'service',$3,$4,2,1,$5,$6,$6,((current_timestamp at time zone 'Africa/Cairo')::date+2+time '12:00') at time zone 'Africa/Cairo',null,null,null)",[
   scheduledIssue,scheduledPayment,vatBranch,scheduledDraft,saleShift,scheduledSaved.quote.total,
 ]);
 assert.equal(scheduledSale.issued,true);assert.equal(scheduledSale.payment_status,'paid');
 assert.equal(scheduledSale.payment_gateway_invoked,false);
 await identity(owner,'postgres');
 const scheduledReceipt=await scalar('select private.invoice_snapshot($1)',[scheduledSale.invoice_id]);
 assert.equal(scheduledReceipt.service_appointments?.length,1);
 assert.equal(scheduledReceipt.service_appointments[0].booking_source,'scheduled');
 assert.equal(scheduledReceipt.service_appointments[0].service_time,'12:00:00');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[scheduledSale.invoice_id])),1);
 await identity(owner,'postgres');
 await db.query('update public.business_branch_hours set is_open=false where branch_id=$1',[vatBranch]);
 const advanceBooking=await scalar('select gen_random_uuid()');
 await db.exec('savepoint scheduled_booking_hours_denial');
 let scheduledBookingFailure;
 try { await db.query(`insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status,assigned_staff_ids,assigned_workers,duration_minutes,resource_key)
   values($1,$2,$3,$4,$5,'Advance appointment test',current_date+1,'12:00','confirmed',array[$6::uuid],'[]'::jsonb,10,'wash')`,[
   advanceBooking,alice,vatBranch,vehicle,service,employee,
 ]); } catch(error) { scheduledBookingFailure=error; }
 await db.exec('rollback to savepoint scheduled_booking_hours_denial');
 await db.exec('release savepoint scheduled_booking_hours_denial');
 assert.match(String(scheduledBookingFailure?.message),/Branch closed on this weekday|Branch hours not configured/,
  `advance bookings still require an open schedule even though direct cashier service sales do not; got ${String(scheduledBookingFailure?.message)}`);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[walkSale.invoice_id])),1);
 assert.equal(Number(await scalar('select count(*) from private.cashier_invoice_payment_parts where invoice_id=$1',[walkSale.invoice_id])),1);
 const standaloneReceipt=await scalar('select private.invoice_snapshot($1)',[issued.invoice_id]);
 assert.equal(Number(standaloneReceipt.total),180);assert.equal(Number(standaloneReceipt.tax_amount),0);
 assert.equal(standaloneReceipt.tax_status,'not_charged_owner_attested_not_registered');
 assert.equal(standaloneReceipt.eta_submission_enabled,false);
 assert.equal(standaloneReceipt.document_kind,'commercial_sales_receipt');
 // A walk-in car is deliberately not a public.vehicles row. The booking
 // trigger may derive its class only from the same transaction's trusted
 // cashier quote/workline witness; it must not create or link an Auth vehicle.
 const offlineProfile=await scalar('select gen_random_uuid()');
 const offlineCar=await scalar('select gen_random_uuid()');
 const offlineDraft=await scalar('select gen_random_uuid()');
 const offlineParent=await scalar('select gen_random_uuid()');
 const offlineChild=await scalar('select gen_random_uuid()');
 const offlineBooking=await scalar('select gen_random_uuid()');
 const offlineInvoice=`QA-OFFLINE-${await scalar('select gen_random_uuid()')}`;
 const offlineIssue=await scalar('select gen_random_uuid()');
 await db.query(`insert into private.offline_customer_profiles(profile_id,full_name,name_key,created_branch_id,created_by)
   values($1,'Synthetic walk-in','synthetic walk-in',$2,$3)`,[offlineProfile,vatBranch,owner]);
 await db.query(`insert into private.offline_customer_car_refs(car_ref_id,profile_id,plate_key,car_snapshot)
   values($1,$2,'QA-OFFLINE-CLASS','{"plate_number":"QA-OFFLINE-CLASS"}'::jsonb)`,[offlineCar,offlineProfile]);
 await db.query(`insert into private.business_offline_vehicle_classes(car_ref_id,branch_id,class_code,updated_by)
   values($1,$2,'sedan',$3)`,[offlineCar,vatBranch,owner]);
 await db.query(`insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote)
   values($1,$2,$3,1,'{}'::jsonb,$4::jsonb)`,[offlineDraft,owner,vatBranch,JSON.stringify({total:150,lines:[{
     line_id:'offline-class-line',item_id:service,item_type:'service',unit_price:150,vehicle_class_code:'sedan',
   }]})]);
 const offlineQuote={total:150,lines:[{
   line_id:'offline-class-line',item_id:service,item_type:'service',unit_price:150,vehicle_class_code:'sedan',
 }]};
 const offlineSubject={kind:'offline_profile',id:offlineProfile,car_id:offlineCar};
 await db.query(`insert into public.business_orders(order_id,order_number,service_name,order_type,branch_id,created_by)
   values($1,$2,'Synthetic cashier services','mixed',$3,$4)`,[offlineParent,offlineInvoice,vatBranch,owner]);
 await db.query(`insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid)
   values($1,$2,'{}'::jsonb,$3,$4,$5,$6,$7::jsonb,$8::jsonb,txid_current())`,[
   offlineIssue,owner,offlineDraft,offlineInvoice,offlineParent,vatBranch,JSON.stringify(offlineQuote),JSON.stringify(offlineSubject),
 ]);
 await db.query(`insert into private.cashier_offline_invoice_subjects(invoice_id,profile_id,car_ref_id,branch_id,creator_xid)
   values($1,$2,$3,$4,txid_current())`,[offlineInvoice,offlineProfile,offlineCar,vatBranch]);
 await db.query(`insert into private.cashier_service_worklines(order_id,booking_id,invoice_id,line_id,unit_number,branch_id,item_id,base_before_discount_exact,allocated_payable,creator_xid)
   values($1,$2,$3,'offline-class-line',1,$4,$5,150,150,txid_current())`,[
   offlineChild,offlineBooking,offlineInvoice,vatBranch,service,
 ]);
 await db.query(`insert into private.cashier_offline_work_subjects(order_id,booking_id,invoice_id)
   values($1,$2,$3)`,[offlineChild,offlineBooking,offlineInvoice]);
 await db.query(`insert into public.business_invoices(invoice_id,order_id,service_name,total,sale_type,payment_method,branch_id,created_by,commission_model)
   values($1,$2,'Synthetic cashier services',150,'mixed','cash_on_receipt',$3,$4,'cashier_frozen_lines')`,[offlineInvoice,offlineParent,vatBranch,owner]);
 await db.exec('savepoint offline_booking_fixture');
 await db.query('alter table public.bookings disable trigger z_enforce_booking_capacity');
 await db.query('alter table public.bookings disable trigger guard_service_work_insert');
 let offlineBookingRow;
 let offlineBookingFailure;
 try {
   const created=await rows(`insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status,assigned_staff_ids,assigned_workers,duration_minutes,resource_key)
     values($1,null,$2,null,$3,'Synthetic walk-in service',current_date+2,'12:00','confirmed','{}','[]'::jsonb,10,'wash')
     returning vehicle_class_code,quoted_price,customer_id,vehicle_id`,[
       offlineBooking,vatBranch,service,
     ]);
   offlineBookingRow=created[0];
 } catch (error) {
   offlineBookingFailure=error;
 } finally {
   if (offlineBookingFailure) {
     await db.exec('rollback to savepoint offline_booking_fixture');
   } else {
     await db.query('alter table public.bookings enable trigger z_enforce_booking_capacity');
     await db.query('alter table public.bookings enable trigger guard_service_work_insert');
   }
 }
 await db.exec('release savepoint offline_booking_fixture');
 if (offlineBookingFailure) throw offlineBookingFailure;
 assert.equal(offlineBookingRow.vehicle_class_code,'sedan');
 assert.equal(Number(offlineBookingRow.quoted_price),150);
 assert.equal(offlineBookingRow.customer_id,null);
 assert.equal(offlineBookingRow.vehicle_id,null);
 await db.query(`insert into public.business_orders(order_id,order_number,service_name,booking_id,order_type,branch_id,created_by)
   values($1,$2,'Synthetic offline service unit',$3,'service',$4,$5)`,[
   offlineChild,`WORK-${offlineBooking}`,offlineBooking,vatBranch,owner,
 ]);
 await db.exec('set constraints all immediate');
 assert.equal(Number(await scalar('select count(*) from public.vehicles where id=$1',[offlineCar])),0);
 await identity(terminalAuth,'authenticated');
 const saleShiftTotals=await scalar('select public.cashier_shift_totals($1)',[saleShift]);
 await db.query('select public.close_cashier_shift($1,$2,null)',[saleShift,saleShiftTotals.expected_cash]);
 await identity(owner,'authenticated');await db.query('select public.approve_cashier_shift($1)',[saleShift]);
 await identity(owner,'postgres');await db.exec('rollback');
 await identity(owner,'authenticated');
 const registered=await scalar("select public.save_owner_tax_registration_status(gen_random_uuid(),$1,1,'registered','Synthetic QA owner attestation only',true)",[vatBranch]);
 assert.equal(registered.registration_status,'registered');assert.ok(registered.vat_effective_at);
 const vatProposal='00000000-0000-4000-8000-000000000052',vatReview='00000000-0000-4000-8000-000000000053';
 await identity(owner,'postgres');
 await db.query("insert into private.owner_tax_proposals(proposal_id,branch_id,item_id,base_version,spec,actor_id) values($1,$2,$3,0,'{\"tax_mode\":\"exclusive\",\"rate_percent\":5,\"tax_type\":\"T1\",\"eta_subtype\":\"V009\",\"legal_basis\":\"Synthetic QA-only tax test\",\"evidence_reference\":\"LOCAL-TEST-ONLY\"}'::jsonb,$4)",[vatProposal,vatBranch,vatProduct,owner]);
 await db.query("insert into private.owner_tax_reviews(review_id,proposal_id,decision,reason,actor_id,session_id) values($1,$2,'approve','Synthetic QA-only tax test',$3,$4)",[vatReview,vatProposal,owner,sessionFor.get(owner)]);
 await db.query('insert into private.owner_tax_active(branch_id,item_id,version,proposal_id,actor_id) values($1,$2,1,$3,$4)',[vatBranch,vatProduct,vatProposal,owner]);
 await identity(terminalAuth,'authenticated');
 const registeredQuote=await scalar("select public.quote_cashier_cart_reviewed($1,$2::jsonb,'fixed',0)",[vatBranch,vatCart]);
 assert.equal(registeredQuote.total,189);assert.equal(registeredQuote.tax_amount_exact,9);
 assert.equal(registeredQuote.tax_status,'owner_reviewed_registered');assert.equal(registeredQuote.vat_charged,true);
 assert.equal(registeredQuote.eta_submission_enabled,false);assert.equal(registeredQuote.can_issue,true);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='owner_tax_registration_status_attested' and branch_id=$1",[vatBranch])),2,
   'both synthetic owner status changes stay in the audit log');
 assert.equal(Number(await scalar('select count(*) from public.business_invoices')),invoicesBeforeVatQuote,
   'quote and tax scenario tests do not create a sale or payment');
 await identity(terminalAuth,'postgres');
 await db.query("select set_config('request.headers',$1,false)",[JSON.stringify({'x-cashier-pin-session':terminalPinSession})]);
 await db.query(`insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id)
   values('Terminal fixture',$1,'qa_cashier_actor_fixture','business_invoices','QA-PIN-ATTRIBUTION',default_branch_id())`,[terminalAuth]);
 const attributedAudit=await scalar("select to_jsonb(a) from public.business_audit_log a where action='qa_cashier_actor_fixture' and entity_id='QA-PIN-ATTRIBUTION'");
 assert.equal(attributedAudit.cashier_worker_id,cashierWorker);
 assert.equal(attributedAudit.actor,'QA cashier fixture');
 assert.equal(attributedAudit.after_data.cashier_worker_id,cashierWorker);
 await identity(owner,'postgres');
 for(let attempt=1;attempt<=5;attempt++) {
  const failed=await scalar(`select private.cashier_pin_verify_and_issue($1::uuid,default_branch_id(),'999999',repeat($2::text,64))`,[terminalAuth,String(attempt)]);
  assert.equal(failed.ok,false);
  assert.equal(failed.locked,attempt===5);
 }
 const rateLimited=await scalar(`select private.cashier_pin_verify_and_issue($1::uuid,default_branch_id(),'111111',repeat('c',64))`,[terminalAuth]);
 assert.deepEqual(rateLimited,{ok:false,locked:true});
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions=permissions||'{\"cashier\":true,\"booking_management\":true}'::jsonb where user_id=$1",[employee]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,default_branch_id()) on conflict do nothing',[employee]);
 const bookingPermissionWorker=approvalWorker;
 const bookingPinSetup=await scalar(`select private.cashier_pin_owner_set_recoverable($1,$2,'444444',
   '{"cashier":true,"booking_management":true,"max_discount_percent":0,"max_discount_amount":0}'::jsonb)`,[owner,bookingPermissionWorker]);
 assert.equal(bookingPinSetup.ok,true);
 const bookingPinToken='qa-pin-booking-permission-session-000000000000000000000000000000';
 const bookingPinTokenWithoutPermission='qa-pin-no-booking-permission-session-00000000000000000000000000000000';
 const bookingPinHash=await scalar("select encode(extensions.digest($1,'sha256'),'hex')",[bookingPinToken]);
 const bookingPinHashWithoutPermission=await scalar("select encode(extensions.digest($1,'sha256'),'hex')",[bookingPinTokenWithoutPermission]);
 await db.query(`insert into private.cashier_pin_sessions(token_hash,auth_user_id,worker_id,branch_id,permissions,expires_at)
   values($1,$2,$3,default_branch_id(),'{"cashier":true,"booking_management":true}'::jsonb,clock_timestamp()+interval '10 minutes'),
         ($4,$2,$3,default_branch_id(),'{"cashier":true,"booking_management":false}'::jsonb,clock_timestamp()+interval '10 minutes')`,
   [bookingPinHash,employee,bookingPermissionWorker,bookingPinHashWithoutPermission]);
 await identity(employee,'authenticated');
 await identity(employee,'postgres');
 await db.query("select set_config('request.headers',$1,false)",[JSON.stringify({'x-cashier-pin-session':bookingPinToken})]);
 assert.equal(await scalar('select private.cashier_has_booking_management(default_branch_id())'),true,
   'a signed PIN session carries its assigned booking-management action');
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions=permissions-'booking_management' where user_id=$1",[employee]);
 await identity(employee,'authenticated');
 await identity(employee,'postgres');
 await db.query("select set_config('request.headers',$1,false)",[JSON.stringify({'x-cashier-pin-session':bookingPinToken})]);
 assert.equal(await scalar('select private.cashier_has_booking_management(default_branch_id())'),false,
   'removing the linked employee grant takes effect immediately even for an unexpired PIN session');
 await db.query("select set_config('request.headers',$1,false)",[JSON.stringify({'x-cashier-pin-session':bookingPinTokenWithoutPermission})]);
 assert.equal(await scalar('select private.cashier_has_booking_management(default_branch_id())'),false,
   'the same cashier PIN cannot manage bookings unless explicitly granted');
 await identity(terminalAuth,'authenticated');
 await assert.rejects(()=>scalar('select public.cashier_pin_roster(default_branch_id())'),/permission denied|not allowed/);
 await identity(owner,'postgres');
 await db.query('update private.cashier_worker_pins set is_active=false where worker_id in ($1,$2)',[cashierWorker,approvalWorker]);
 await db.query('update private.cashier_terminals set is_active=false,revoked_at=clock_timestamp() where auth_user_id=$1',[terminalAuth]);
 await db.query('update public.staff_profiles set is_active=false where user_id=$1',[terminalAuth]);
 await db.query('update public.staff_profiles set permissions=$1::jsonb where user_id=$2',[JSON.stringify(originalEmployeePermissions),employee]);
 if(!hadEmployeeBranchAccess) await db.query('delete from public.staff_branch_access where user_id=$1 and branch_id=default_branch_id()',[employee]);
 if(previousPinPolicy){
  await db.query(`update private.cashier_pin_branch_policy set pin_required=$1::boolean,
    updated_by=$2::uuid where branch_id=default_branch_id()`,[previousPinPolicy.pin_required,owner]);
 } else {
  await db.exec('delete from private.cashier_pin_branch_policy where branch_id=default_branch_id()');
 }
});
await test('non-registration loyalty arithmetic reduces the original payable without VAT or an exemption claim',async()=>{
 await identity(owner,'postgres');
 const itemId='00000000-0000-4000-8000-000000000070';
 const quote={kind:'cashier_cart_reviewed_quote_v2',currency:'EGP',discount_source:'authorized_manual_invoice_only',
   invoice_discount_exact:0,total:100,lines:[{line_id:'booking-line-1',item_id:itemId,quantity:1,
     net_amount_exact:100,tax_amount_exact:0,line_total_exact:100,tax_rate:0,
     tax_mode:'not_applicable_owner_attested_not_registered',tax_status:'verified',
     item_discount_exact:0,invoice_discount_exact:0}]};
 const rules={maximum_discount_egp:100,maximum_discount_percent:100,minimum_invoice_egp:0,
   allow_manual_discount:false,eligible_item_ids:[itemId],unit:'reward_points_v1',
   point_value_basis:'gross_payable',point_value_egp:1,minimum_points:1,maximum_points:100};
 const discounted=await scalar('select private.mixed_loyalty_discount_core($1::jsonb,$2::jsonb,10)',[JSON.stringify(quote),JSON.stringify(rules)]);
 assert.equal(Number(discounted.total),90);assert.equal(Number(discounted.tax_amount_exact),0);
 assert.equal(discounted.lines[0].tax_mode,'not_applicable_owner_attested_not_registered');
 assert.equal(Number(discounted.lines[0].tax_amount_exact),0);
 assert.equal(Number(discounted.loyalty_points),10);
 assert.equal(discounted.lines[0].legal_basis,undefined,'no exemption basis is manufactured for a non-registered branch');
});
// The assigned-work fixture needs an explicitly eligible employee record;
// this stays inside PGlite and uses no real payroll data.
await db.query(`insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on)
 values($1,0,0,'EGP',current_date)`,[employee]);
const cart=[{item_id:product,quantity:2}];
await identity(alice,'authenticated');
await test('booking fixture tax is explicitly owner-reviewed and synthetic',async()=>{
 const branch=await scalar('select default_branch_id()');
 const proposal='00000000-0000-4000-8000-000000000206';
 const review='00000000-0000-4000-8000-000000000207';
 await identity(owner,'postgres');
 await db.query("insert into private.owner_tax_registration_status(branch_id,version,registration_status,reason,actor_id) values($1,1,'registered','Synthetic local-only booking tax fixture',$2) on conflict(branch_id) do update set version=excluded.version,registration_status=excluded.registration_status,reason=excluded.reason,actor_id=excluded.actor_id,updated_at=clock_timestamp()",[branch,owner]);
 await db.query("insert into private.owner_tax_proposals(proposal_id,branch_id,item_id,base_version,spec,actor_id) values($1,$2,$3,0,'{\"tax_mode\":\"inclusive\",\"rate_percent\":5,\"tax_type\":\"T1\",\"eta_subtype\":\"V009\",\"legal_basis\":\"Synthetic local-only integration fixture\",\"evidence_reference\":\"local-test-only\"}',$4)",[proposal,branch,service,owner]);
 await db.query("insert into private.owner_tax_reviews(review_id,proposal_id,decision,reason,actor_id,session_id) values($1,$2,'approve','Synthetic local-only booking tax fixture',$3,$4)",[review,proposal,owner,sessionFor.get(owner)]);
 await db.query('insert into private.owner_tax_active(branch_id,item_id,version,proposal_id,actor_id) values($1,$2,1,$3,$4)',[branch,service,proposal,owner]);
 assert.equal(await scalar("select private.resolve_owner_reviewed_tax($1,$2)->>'tax_mode'",[branch,service]),'inclusive');
 await identity(alice,'authenticated');
});
await test('customer booking add-on appends a service unit to the original invoice once',async()=>{
 await db.exec('begin');
 const branch=await scalar('select default_branch_id()');
 const addonService='00000000-0000-4000-8000-000000000991';
 const proposal='00000000-0000-4000-8000-000000000992';
 const review='00000000-0000-4000-8000-000000000993';
 const bookingRequest='00000000-0000-4000-8000-000000000994';
 const quoteRequest='00000000-0000-4000-8000-000000000995';
 const acceptRequest='00000000-0000-4000-8000-000000000996';
 const secondQuote='00000000-0000-4000-8000-000000000997';
 const secondAccept='00000000-0000-4000-8000-000000000998';
 const bookingDay=await scalar("select (clock_timestamp() at time zone 'Africa/Cairo')::date+1");
 await identity(owner,'postgres');
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,is_active,is_public,resource_key,duration_minutes) values($1,$2,'service','QA polish addon','QA polish addon',80,true,true,'polish',10)",[addonService,branch]);
 await db.query("insert into private.business_service_vehicle_prices(branch_id,item_id,class_code,price,updated_by) values($1,$2,'sedan',80,$3)",[branch,addonService,owner]);
 await db.query("insert into private.owner_tax_proposals(proposal_id,branch_id,item_id,base_version,spec,actor_id) values($1,$2,$3,0,'{\"tax_mode\":\"inclusive\",\"rate_percent\":5,\"tax_type\":\"T1\",\"eta_subtype\":\"V009\",\"legal_basis\":\"Synthetic local-only addon fixture\",\"evidence_reference\":\"local-test-only\"}',$4)",[proposal,branch,addonService,owner]);
 await db.query("insert into private.owner_tax_reviews(review_id,proposal_id,decision,reason,actor_id,session_id) values($1,$2,'approve','Synthetic local-only addon tax fixture',$3,$4)",[review,proposal,owner,sessionFor.get(owner)]);
 await db.query('insert into private.owner_tax_active(branch_id,item_id,version,proposal_id,actor_id) values($1,$2,1,$3,$4)',[branch,addonService,proposal,owner]);
 const material='00000000-0000-4000-8000-000000000999';
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,price,stock_quantity) values($1,$2,'product','QA add-on material',10,10)",[material,branch]);
 await db.query("update private.hr_employment set commission_percent=10 where staff_id=$1",[employee]);
 await identity(alice,'authenticated');
 const booking=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,$5,'10:00'::time,150,null)",[bookingRequest,service,branch,vehicle,bookingDay]);
 const startAt=await scalar("select (((clock_timestamp() at time zone 'Africa/Cairo')::date+1)::timestamp+time '14:00') at time zone 'Africa/Cairo'");
 await identity(owner,'authenticated');
 const quote=await scalar('select public.quote_customer_booking_service_addon($1,$2,$3,$4,$5::uuid[])',[
   quoteRequest,booking.invoice_id,addonService,startAt,[employee]]);
 assert.equal(quote.quote_only,true);assert.equal(quote.booking_created,false);assert.equal(quote.payment_recorded,false);
 assert.equal(quote.quote.quote.lines.length,2,'the quote recomputes the original service and the additional service together');
 assert.equal(Number(quote.quote.quote.total),230);
 await identity(alice,'authenticated');
 const accepted=await scalar('select public.accept_customer_booking_service_addon($1,$2)',[quoteRequest,quote.quote_hash]);
 assert.equal(accepted.invoice_id,booking.invoice_id);assert.equal(accepted.invoice_reused,true);
 assert.equal(accepted.booking_created,true);assert.equal(accepted.payment_recorded,false);
 assert.equal(Number(accepted.total),230);
 assert.deepEqual(await scalar('select public.accept_customer_booking_service_addon($1,$2)',[quoteRequest,quote.quote_hash]),{...accepted,replayed:true},'acceptance retry returns its original service and invoice');
 await identity(owner,'postgres');
 const invoiceLines=await rows('select item_id,unit_price from public.business_order_items where order_id=$1 order by created_at,order_item_id',[booking.order_id]);
 assert.deepEqual(invoiceLines.map(x=>Number(x.unit_price)).sort((a,b)=>a-b),[80,150]);
 assert.equal(Number(await scalar('select count(*) from public.business_invoices where order_id=$1',[booking.order_id])),1,'additional service must not create a second invoice');
 assert.equal(Number(await scalar('select count(*) from public.business_payment_events where invoice_id=$1',[booking.invoice_id])),0,'accepting service does not record collection');
 assert.equal(Number(await scalar('select count(*) from public.bookings where customer_id=$1 and branch_id=$2',[alice,branch])),2,'one original appointment plus exactly one separately scheduled service unit');
 const terms=await scalar('select current_terms_snapshot from public.business_invoices where invoice_id=$1',[booking.invoice_id]);
 assert.equal(terms.lines.length,2);assert.equal(terms.state,'customer_accepted');assert.equal(Number(terms.quote.total),230);
 assert.equal((await scalar('select document_snapshot from public.business_invoices where invoice_id=$1',[booking.invoice_id])).lines.length,2,'receipt lines follow the canonical invoice update');
 await identity(alice,'authenticated');
 const startAt2=await scalar("select $1::timestamptz+interval '1 day'",[startAt]);
 await identity(owner,'authenticated');
 const quote2=await scalar('select public.quote_customer_booking_service_addon($1,$2,$3,$4,$5::uuid[])',[secondQuote,booking.invoice_id,addonService,startAt2,[employee]]);
 assert.equal(quote2.quote.quote.lines.length,3,'later additions include every previously accepted service line');
 assert.equal(Number(quote2.quote.quote.total),310);
 await identity(alice,'authenticated');
 const accepted2=await scalar('select public.accept_customer_booking_service_addon($1,$2)',[secondQuote,quote2.quote_hash]);
 assert.equal(accepted2.invoice_id,booking.invoice_id);assert.equal(accepted2.invoice_reused,true);
 assert.equal(Number(accepted2.total),310);
 assert.deepEqual(await scalar('select public.accept_customer_booking_service_addon($1,$2)',[secondQuote,quote2.quote_hash]),{...accepted2,replayed:true});
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from public.business_invoices where order_id=$1',[booking.order_id])),1,'multiple services still retain a single original invoice');
 assert.equal(Number(await scalar('select count(*) from public.business_order_items where order_id=$1',[booking.order_id])),3);
 assert.equal(Number(await scalar('select count(*) from public.bookings where customer_id=$1 and branch_id=$2',[alice,branch])),3);
 assert.equal((await scalar('select document_snapshot from public.business_invoices where invoice_id=$1',[booking.invoice_id])).lines.length,3,'receipt refresh remains tied to the original QR/document identity');

 // The additional service remains independently actionable while its sale,
 // tax line, recipe cost and payroll commission belong to the original invoice.
 const addonOrder=await scalar('select service_order_id from private.customer_booking_service_addons where request_id=$1',[quoteRequest]);
 const addonBooking=await scalar('select service_booking_id from private.customer_booking_service_addons where request_id=$1',[quoteRequest]);
 await db.query('select public.save_service_material_recipe($1,$2,$3,$4::jsonb,$5,true)',[
   '00000000-0000-4000-8000-000000000981',branch,addonService,JSON.stringify([{item_id:material,quantity:1}]),'Local QA add-on recipe']);
 await moveBookingToSyntheticServiceWindow(addonBooking,addonService);
 const start='00000000-0000-4000-8000-000000000982',quality='00000000-0000-4000-8000-000000000983',complete='00000000-0000-4000-8000-000000000984';
 await identity(employee,'authenticated');
 await db.query("select public.prepare_service_work($1,$2,'received','in_progress',$3)",[start,addonOrder,'Start synthetic add-on service']);
 await db.query('select public.place_service_work($1)',[start]);await db.query('select public.ack_service_work_command($1)',[start]);
 await identity(owner,'postgres');
 const commission=await scalar('select to_jsonb(c) from private.cashier_service_commissions c where c.order_id=$1 and c.staff_id=$2',[addonOrder,employee]);
 const addonBase=Number(await scalar('select pre_tax_base from private.customer_booking_service_addons where service_order_id=$1',[addonOrder]));
 assert.ok(commission,'add-on commission is frozen when the assigned employee starts the service');
 assert.equal(Number(commission.base_before_discount_exact),addonBase,'commission uses add-on pre-tax base before loyalty/manual discounts');
 assert.equal(Number(commission.amount),Number((addonBase*0.1).toFixed(2)));
 assert.equal(Number(await scalar('select count(*) from private.cashier_service_earnings where order_id=$1',[addonOrder])),0,'commission is not earned before completion');
 await identity(employee,'authenticated');
 await db.query("select public.prepare_service_work($1,$2,'in_progress','quality_check',$3)",[quality,addonOrder,'Inspect synthetic add-on service']);
 await db.query('select public.place_service_work($1)',[quality]);await db.query('select public.ack_service_work_command($1)',[quality]);
 await db.query("select public.prepare_service_work($1,$2,'quality_check','completed',$3)",[complete,addonOrder,'Complete synthetic add-on service']);
 await db.query('select public.place_service_work($1)',[complete]);await db.query('select public.ack_service_work_command($1)',[complete]);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[material])),9,'add-on recipe consumes its own material once');
 assert.equal(Number(await scalar("select count(*) from public.business_inventory_movements where invoice_id=$1 and item_id=$2 and event_type='service_use'",[booking.invoice_id,material])),1);
 assert.equal(Number(await scalar('select count(*) from private.cashier_service_earnings where order_id=$1',[addonOrder])),1,'employee earns the frozen add-on commission once after completion');
 assert.equal(Number(await scalar("select known_cost_egp from private.service_material_cost_assessments where order_id=$1",[addonOrder])),0,'unpriced local opening stock is not invented as COGS');
 await identity(owner,'postgres');await db.exec('rollback');await identity(alice,'authenticated');
});
await test('manager PIN discount approval stays bound to the original booking invoice and applies once',async()=>{
 await db.exec('begin');
 await identity(owner,'postgres');
 const branch=await scalar('select default_branch_id()');
 const cashierWorker='00000000-0000-4000-8000-000000000901';
 const managerWorker=await scalar('select worker_id from private.operational_workers where linked_auth_user_id=$1 and branch_id=$2 and is_active limit 1',[employee,branch]);
 const sessionToken='qa-original-booking-discount-session-00000000000000000000000000000000';
 const sessionHash=await scalar("select encode(extensions.digest($1,'sha256'),'hex')",[sessionToken]);
 const invoiceAReq='00000000-0000-4000-8000-000000000903';
 const invoiceBReq='00000000-0000-4000-8000-000000000904';
 const approvalReq='00000000-0000-4000-8000-000000000905';
 const approvalToken='a'.repeat(64);
 const approvalHash=await scalar("select encode(extensions.digest($1,'sha256'),'hex')",[approvalToken]);
 const applyReq='00000000-0000-4000-8000-000000000906';
 await identity(owner,'postgres');
 await db.query(`insert into private.operational_workers(worker_id,branch_id,full_name,job_title,created_by)
   values($1,$2,'Original invoice QA cashier','Cashier',$3)`,[cashierWorker,branch,owner]);
 await db.query("update public.staff_profiles set permissions=permissions||'{\"manager_discount_approval\":true}'::jsonb where user_id=$1",[employee]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2) on conflict do nothing',[employee,branch]);
 await db.query(`select private.cashier_pin_owner_apply($1,'set',$2,'345678',
   '{"cashier":true,"invoice_discount":true,"discount_order":true,"manager_discount_approval":false,"max_discount_percent":2,"max_discount_amount":3}'::jsonb)`,[owner,cashierWorker]);
 await db.query(`select private.cashier_pin_owner_apply($1,'set',$2,'654321',
   '{"cashier":false,"invoice_discount":false,"discount_order":false,"refunds":false,"cancel":false,"price_edit":false,"manager_discount_approval":true,"max_discount_percent":0,"max_discount_amount":0}'::jsonb)`,[owner,managerWorker]);
 await db.query('insert into private.cashier_pin_branch_policy(branch_id,pin_required,updated_by) values($1,true,$2) on conflict(branch_id) do update set pin_required=true,updated_by=excluded.updated_by',[branch,owner]);
 await db.query(`insert into private.cashier_pin_sessions(token_hash,auth_user_id,worker_id,branch_id,permissions,expires_at)
   values($1,$2,$3,$4,'{"cashier":true,"invoice_discount":true,"discount_order":true,"max_discount_percent":2,"max_discount_amount":3}'::jsonb,clock_timestamp()+interval '10 minutes')`,[sessionHash,owner,cashierWorker,branch]);
 await identity(alice,'authenticated');
 const bookingA=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,current_date+1,'12:15'::time,150,null)",[invoiceAReq,service,branch,vehicle]);
 const bookingB=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,current_date+1,'15:00'::time,150,null)",[invoiceBReq,service,branch,vehicle]);
 await identity(owner,'postgres');
 const invoiceA=bookingA.invoice_id, invoiceB=bookingB.invoice_id;
 const revisedProposal='00000000-0000-4000-8000-000000000908';
 const revisedReview='00000000-0000-4000-8000-000000000909';
 await db.query("insert into private.owner_tax_proposals(proposal_id,branch_id,item_id,base_version,spec,actor_id) values($1,$2,$3,1,'{\"tax_mode\":\"inclusive\",\"rate_percent\":8,\"tax_type\":\"T1\",\"eta_subtype\":\"V009\",\"legal_basis\":\"Synthetic revised local-only test policy\",\"evidence_reference\":\"local-test-only\"}',$4)",[revisedProposal,branch,service,owner]);
 await db.query("insert into private.owner_tax_reviews(review_id,proposal_id,decision,reason,actor_id,session_id) values($1,$2,'approve','Synthetic revised policy fixture',$3,$4)",[revisedReview,revisedProposal,owner,sessionFor.get(owner)]);
 await db.query('update private.owner_tax_active set version=2,proposal_id=$1,actor_id=$2 where branch_id=$3 and item_id=$4',[revisedProposal,owner,branch,service]);
 const frozenTax=await scalar('select tax_terms_snapshot from public.business_invoices where invoice_id=$1',[invoiceA]);
 assert.equal(Number(frozenTax.quote.total),150,'new owner terms do not rewrite the original invoice quote');
 assert.equal(Number(frozenTax.quote.tax_amount_exact),Number((150-150/1.05).toFixed(5)),'invoice retains its creation-time tax rate');
 await identity(owner,'authenticated');
 await db.query("select set_config('request.headers',$1,false)",[JSON.stringify({'x-cashier-pin-session':sessionToken})]);
 const quote=await scalar("select public.quote_customer_booking_invoice_discount($1,'percentage',10)",[invoiceA]);
 assert.equal(quote.invoice_id,invoiceA);assert.equal(quote.cashier_can_apply,false);
 assert.equal(quote.original_terms_hash.length,64);assert.ok(Number(quote.discount_amount)>3);
 const bad=await scalar("select public.issue_cashier_booking_discount_approval($1,$2,$3,$4,$5,'percentage',10,'Synthetic QA courtesy',$6)",[approvalReq,invoiceA,branch,managerWorker,'111111',approvalHash]);
 assert.equal(bad.ok,false,'wrong manager PIN is rejected without producing an approval');
 const issued=await scalar("select public.issue_cashier_booking_discount_approval($1,$2,$3,$4,$5,'percentage',10,'Synthetic QA courtesy',$6)",[approvalReq,invoiceA,branch,managerWorker,'654321',approvalHash]);
 assert.equal(issued.ok,true);assert.equal(issued.invoice_id,invoiceA);assert.equal(issued.single_use,true);
 await db.exec('savepoint reject_cross_invoice_approval');
 await assert.rejects(()=>scalar("select public.apply_cashier_booking_invoice_discount($1,$2,'percentage',10,'Synthetic QA courtesy',$3)",[applyReq,invoiceB,approvalToken]),/bound to another invoice/);
 await db.exec('rollback to savepoint reject_cross_invoice_approval');await db.exec('release savepoint reject_cross_invoice_approval');
 const original=await scalar('select total from public.business_invoices where invoice_id=$1',[invoiceA]);
 const applied=await scalar("select public.apply_cashier_booking_invoice_discount($1,$2,'percentage',10,'Synthetic QA courtesy',$3)",[applyReq,invoiceA,approvalToken]);
 assert.equal(applied.invoice_id,invoiceA);assert.equal(applied.booking_invoice_reused,true);
 assert.equal(applied.manager_worker_id,managerWorker);assert.equal(applied.cashier_worker_id,cashierWorker);
 assert.equal(applied.payment_recorded,false);assert.equal(applied.stock_changed,false);
 assert.ok(Number(applied.total)<Number(original));
 assert.deepEqual(await scalar("select public.apply_cashier_booking_invoice_discount($1,$2,'percentage',10,'Synthetic QA courtesy',$3)",[applyReq,invoiceA,approvalToken]),applied,'exact discount retry returns its original result');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from private.customer_booking_invoice_financial_revisions where invoice_id=$1',[invoiceA])),1);
 assert.equal(Number(await scalar('select count(*) from private.customer_booking_invoice_financial_revisions where invoice_id=$1',[invoiceB])),0);
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='cashier_booking_invoice_discount' and entity_id=$1",[invoiceA])),1);
 assert.equal(Number(await scalar('select count(*) from private.cashier_invoice_payment_parts where invoice_id=$1',[invoiceA])),0,'discount does not create a payment');
 const approvalId=await scalar('select approval_id from private.customer_booking_invoice_discount_approvals where approval_request_id=$1',[approvalReq]);
 await db.exec('savepoint reject_mutable_discount_approval');
 await assert.rejects(()=>db.query("update private.customer_booking_invoice_discount_approvals set reason='Forged approval' where approval_id=$1",[approvalId]),/immutable except for its single consumption/);
 await db.exec('rollback to savepoint reject_mutable_discount_approval');await db.exec('release savepoint reject_mutable_discount_approval');
 await db.exec('savepoint reject_delete_discount_approval');
 await assert.rejects(()=>db.query('delete from private.customer_booking_invoice_discount_approvals where approval_id=$1',[approvalId]),/approvals are retained/);
 await db.exec('rollback to savepoint reject_delete_discount_approval');await db.exec('release savepoint reject_delete_discount_approval');
 await db.exec('rollback');await identity(alice,'authenticated');
});
await test('customer only sees own profile',async()=>assert.equal(await scalar('select count(*) from customers'),1));
let customerBooking;
await test('catalog booking snapshots server price',async()=> {
 const [result]=await rows('select public.place_customer_service_booking($1,$2,default_branch_id(),$3,current_date+1,\'10:00\'::time,$4,null) as result',[bookingRequest,service,vehicle,150]);
 customerBooking=result.result;
 assert.equal(Number(customerBooking.quoted_price),150);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select quoted_price from bookings where id=$1',[customerBooking.booking_id])),150);
 const terms=await scalar('select tax_terms_snapshot from business_invoices where invoice_id=$1',[customerBooking.invoice_id]);
 assert.equal(terms.state,'owner_reviewed_quote');
 assert.equal(terms.tax_assumed,false);
 assert.equal(terms.tax_snapshot_required_before_collection,true);
 assert.equal(Number(terms.quote.total),150,'inclusive tax preserves the accepted booking price');
 assert.equal(Number(terms.quote.tax_amount_exact),Number((150-150/1.05).toFixed(5)));
 assert.equal(Number(await scalar("select document_snapshot->>'tax_amount' from business_invoices where invoice_id=$1",[customerBooking.invoice_id])),Number(terms.quote.tax_amount_exact));
 await identity(alice,'authenticated');
});
await test('cashier discovers and settles the existing customer booking invoice exactly once',async()=>{
 const branch=await scalar('select default_branch_id()');
 const shift='00000000-0000-4000-8000-000000000441';
 const payment='00000000-0000-4000-8000-000000000442';
 await identity(owner,'postgres');
 await db.query('update public.bookings set assigned_staff_ids=array[$1]::uuid[] where id=$2',[employee,customerBooking.booking_id]);
 await identity(owner,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,25)',[shift,branch]);
 await identity(owner,'postgres');
 await db.query("update public.bookings set status='confirmed' where id=$1",[customerBooking.booking_id]);
 await identity(owner,'authenticated');
 const queue=await scalar('select public.list_cashier_existing_bookings($1)',[branch]);
 assert.equal(queue.terminal_manual_enabled,false,'QA card readiness stays off until terminal approval');
 const row=queue.items.find(x=>x.booking_id===customerBooking.booking_id);
 assert.ok(row,'customer app booking appears in its original branch cashier queue');
 assert.equal(row.invoice_id,customerBooking.invoice_id);
 assert.equal(row.order_id,customerBooking.order_id);
 assert.equal(row.customer_id,alice);
 assert.equal(row.vehicle_id,vehicle);
 assert.deepEqual(row.assigned_staff_names,['Technician']);
 assert.equal(row.reward_covered,false);
 assert.equal(Number(row.invoice_total),150);
 const request={p_request:payment,p_branch:branch,p_shift:shift,p_booking:customerBooking.booking_id,p_cash_tendered:200,p_expected_total:150};
 const settled=await scalar('select public.confirm_cashier_existing_booking_cash($1,$2,$3,$4,$5,$6)',Object.values(request));
 assert.equal(settled.booking_id,customerBooking.booking_id);
 assert.equal(settled.invoice_id,customerBooking.invoice_id);
 assert.equal(settled.order_id,customerBooking.order_id);
 assert.equal(settled.booking_created,false);
 assert.equal(Number(settled.collected_amount),150);
 assert.equal(Number(settled.change_given),50);
 const retry=await scalar('select public.confirm_cashier_existing_booking_cash($1,$2,$3,$4,$5,$6)',Object.values(request));
 assert.equal(retry.payment_id,settled.payment_id);
 assert.equal(retry.idempotent,true);
 await assert.rejects(()=>db.query('select public.confirm_cashier_existing_booking_cash($1,$2,$3,$4,$5,$6)',[payment,branch,shift,customerBooking.booking_id,201,150]),/already collected|different or incomplete/);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from public.bookings where customer_id=$1 and branch_id=$2',[alice,branch])),1,'no duplicate booking was created');
 assert.equal(Number(await scalar('select count(*) from public.business_invoices where order_id=$1',[customerBooking.order_id])),1,'original linked invoice was retained');
 assert.equal(Number(await scalar('select count(*) from public.business_payment_events where invoice_id=$1 and event_type=\'sale\'',[customerBooking.invoice_id])),1,'only one sale payment was recorded');
 assert.equal(Number(await scalar('select count(*) from private.cashier_cash_tender_details where invoice_id=$1',[customerBooking.invoice_id])),1,'tender and change are recorded once');
 await identity(owner,'authenticated');
 const shiftTotals=await scalar('select public.cashier_shift_totals($1)',[shift]);
 assert.equal(Number(shiftTotals.cash_payments_net),150);
 const otherBranch=await scalar("insert into public.business_branches(name_ar,name_en) values('فرع معزول','Isolated booking branch') returning branch_id");
 assert.deepEqual((await scalar('select public.list_cashier_existing_bookings($1)',[otherBranch])).items,[],'another branch does not see this booking');
 await db.query('select public.close_cashier_shift($1,175,null)',[shift]);
 await db.query('select public.approve_cashier_shift($1)',[shift]);
 await identity(owner,'postgres');
});
await test('unreviewed original booking records no guessed tax and cannot collect',async()=>{
 await db.exec('begin');
 const branch=await scalar('select default_branch_id()');
 const qualityDay=await scalar('select private.fleet_current_business_day($1)::text',[branch]);
 const serviceNoTax='00000000-0000-4000-8000-000000000208';
 const request='00000000-0000-4000-8000-000000000209';
 const shift='00000000-0000-4000-8000-000000000212';
 await identity(owner,'postgres');
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,price,is_active,is_public) values($1,$2,'service','Unreviewed synthetic service',40,true,true)",[serviceNoTax,branch]);
 await db.query("insert into private.business_service_vehicle_prices(branch_id,item_id,class_code,price,updated_by) values($1,$2,'sedan',40,$3)",[branch,serviceNoTax,owner]);
 await identity(alice,'authenticated');
 const booking=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,current_date+1,'12:30'::time,40,null)",[request,serviceNoTax,branch,vehicle]);
 await identity(owner,'postgres');
 const terms=await scalar('select tax_terms_snapshot from public.business_invoices where invoice_id=$1',[booking.invoice_id]);
 assert.equal(terms.state,'review_required');
 assert.equal(terms.tax_assumed,false);
 assert.equal(terms.tax_snapshot_required_before_collection,true);
 assert.equal(terms.quote,undefined,'an incomplete item classification must not produce a fabricated quote');
 assert.equal(await scalar("select document_snapshot->>'tax_amount' from public.business_invoices where invoice_id=$1",[booking.invoice_id]),null);
 const worker='00000000-0000-4000-8000-000000000213';
 const start='00000000-0000-4000-8000-000000000214';
 const quality='00000000-0000-4000-8000-000000000215';
 const complete='00000000-0000-4000-8000-000000000216';
 const qualityTemplate='00000000-0000-4000-8000-000000000218';
 const qualityCheck='00000000-0000-4000-8000-000000000219';
 sessionFor.set(worker,'00000000-0000-4000-8000-000000000217');
 await db.query("insert into auth.users values($1)",[worker]);
 await db.query("update auth.users set email_confirmed_at=clock_timestamp() where id=$1",[worker]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role) values($1,'Unreviewed Booking Worker','employee')",[worker]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[worker,branch]);
 await db.query("insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on) values($1,0,10,'EGP',current_date)",[worker]);
 for(const [id,name,permissions] of [
  [qualityManager,'Quality Manager',JSON.stringify({booking_management:true,service_quality_override:true})],
  [qualityManagerNoPermission,'Manager Without Override',JSON.stringify({booking_management:true})],
 ]){
  await db.query('insert into auth.users values($1)',[id]);
  await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[id]);
  await db.query('insert into public.staff_profiles(user_id,full_name,role,permissions) values($1,$2,\'manager\',$3::jsonb)',[id,name,permissions]);
  await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[id,branch]);
 }
 await identity(owner,'authenticated');
 const savedQuality=await scalar(
   'select public.save_quality_service_template($1,$2,$3,0,true,$4,$5)',
   [qualityTemplate,branch,serviceNoTax,JSON.stringify([
    {id:'body',ar:'فحص الهيكل',en:'Inspect the body',safety_critical:false},
    {id:'safety',ar:'متطلب سلامة',en:'Safety requirement'},
   ]),'Synthetic service-specific QA checklist']);
 assert.equal(savedQuality.version,1);
 await identity(owner,'postgres');
 await db.query('update public.bookings set assigned_staff_ids=array[$1]::uuid[] where id=$2',[worker,booking.booking_id]);
 await db.query('update public.business_orders set assigned_staff_ids=array[$1]::uuid[] where order_id=$2',[worker,booking.order_id]);
 await db.query("update public.bookings set status='confirmed' where id=$1",[booking.booking_id]);
 await moveBookingToSyntheticServiceWindow(booking.booking_id,serviceNoTax);
 await identity(worker,'authenticated');
 await db.query("select public.prepare_service_work($1,$2,'received','in_progress',$3)",[start,booking.order_id,'Start unreviewed synthetic booking']);
 await db.query('select public.place_service_work($1)',[start]);
 await db.query('select public.ack_service_work_command($1)',[start]);
 await identity(owner,'postgres');
 const frozenQuality=await scalar('select to_jsonb(q) from private.service_quality_bindings q where order_id=$1',[booking.order_id]);
 assert.equal(frozenQuality.service_item_id,serviceNoTax,'the started visit freezes its service identity');
 assert.equal(frozenQuality.service_policy_request,qualityTemplate,'the service template is frozen at start');
 assert.equal(frozenQuality.step_tracking_required,true);
 assert.deepEqual(frozenQuality.items,[
  {id:'body',ar:'فحص الهيكل',en:'Inspect the body',safety_critical:false},
  {id:'safety',ar:'متطلب سلامة',en:'Safety requirement',safety_critical:true},
 ]);
 assert.deepEqual(frozenQuality.safety_critical_ids,['safety']);
 assert.equal(Number(await scalar('select count(*) from private.customer_booking_commission_holds where order_id=$1',[booking.order_id])),1,'unknown tax basis creates a private owner review hold instead of an assumed commission');
 assert.equal(Number(await scalar('select count(*) from private.cashier_service_commissions where order_id=$1',[booking.order_id])),0,'no payable commission is guessed without a reviewed pre-tax base');
 await identity(worker,'authenticated');
 await db.query("select public.prepare_service_work($1,$2,'in_progress','quality_check',$3)",[quality,booking.order_id,'Begin unreviewed quality check']);
 await db.query('select public.place_service_work($1)',[quality]);
 await db.query('select public.ack_service_work_command($1)',[quality]);
 const qualityContext=await scalar('select public.get_service_quality($1)',[booking.order_id]);
 assert.equal(qualityContext.service_item_id,serviceNoTax);
 assert.equal(qualityContext.step_tracking_required,true);
 assert.deepEqual(qualityContext.crew,[{id:worker,name:'Unreviewed Booking Worker'}]);
 await db.exec('savepoint reject_unassigned_quality_worker');
 await assert.rejects(()=>db.query(
   'select public.submit_service_quality_steps($1,$2,$3,$4,$5)',
   [qualityCheck,booking.order_id,JSON.stringify({body:true,safety:true}),JSON.stringify({body:owner,safety:owner}),'Missing assigned worker'],
 ),/Quality step worker must be active and assigned/);
 await db.exec('rollback to savepoint reject_unassigned_quality_worker');
 await db.exec('release savepoint reject_unassigned_quality_worker');
 const check=await scalar('select public.submit_service_quality_steps($1,$2,$3,$4,$5)',[
   qualityCheck,booking.order_id,JSON.stringify({body:false,safety:true}),JSON.stringify({body:worker,safety:worker}),'Synthetic checklist has a failed non-safety step']);
 assert.equal(check.passed,false);assert.equal(check.step_count,2);
 assert.deepEqual(await scalar('select public.submit_service_quality_steps($1,$2,$3,$4,$5)',[
   qualityCheck,booking.order_id,JSON.stringify({body:false,safety:true}),JSON.stringify({body:worker,safety:worker}),'Synthetic checklist has a failed non-safety step']),check,'a lost reply retry cannot duplicate inspection steps');
 await identity(owner,'postgres');
 const stepEvent=await scalar('select step_events->0 from private.service_quality_checks where request_id=$1',[qualityCheck]);
 assert.equal(stepEvent.item_id,'body');assert.equal(stepEvent.worker_id,worker);assert.equal(stepEvent.recorded_by,worker);
 assert.equal(typeof stepEvent.recorded_at,'string');assert.equal(stepEvent.passed,false);
 const safetyEvent=await scalar("select step_events->1 from private.service_quality_checks where request_id=$1",[qualityCheck]);
 assert.equal(safetyEvent.item_id,'safety');assert.equal(safetyEvent.passed,true);
 await identity(qualityManagerNoPermission,'authenticated');
 await db.exec('savepoint reject_manager_without_override_permission');
 await assert.rejects(()=>db.query('select public.override_service_quality_steps($1,$2,$3,$4,$5)',[
  '00000000-0000-4000-8000-000000000227',booking.order_id,qualityCheck,['body'],'Manager role alone is not permission']),/explicit quality override permission|required/i);
 await db.exec('rollback to savepoint reject_manager_without_override_permission');
 await db.exec('release savepoint reject_manager_without_override_permission');
 await identity(qualityManager,'authenticated');
 await db.exec('savepoint reject_safety_override');
 await assert.rejects(()=>db.query('select public.override_service_quality_steps($1,$2,$3,$4,$5)',[
  '00000000-0000-4000-8000-000000000228',booking.order_id,qualityCheck,['body','safety'],'Safety requirement cannot be overridden']),/non-safety|safety/i);
 await db.exec('rollback to savepoint reject_safety_override');
 await db.exec('release savepoint reject_safety_override');
 const overrideRequest='00000000-0000-4000-8000-000000000229';
 const override=await scalar('select public.override_service_quality_steps($1,$2,$3,$4,$5)',[
  overrideRequest,booking.order_id,qualityCheck,['body'],'Approved non-safety deviation after physical rework review']);
 assert.equal(override.passed,false);assert.deepEqual(override.step_ids,['body']);
 const visibleAfterOverride=await scalar('select public.get_service_quality($1)',[booking.order_id]);
 assert.equal(visibleAfterOverride.checks.find(row=>row.request_id===qualityCheck).passed,false,'override never rewrites the failed inspection result');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from public.business_audit_log where action=\'service_quality_step_override\' and entity_id=$1',[qualityCheck])),1);
 const overrideAudit=await scalar("select jsonb_build_object('actor_id',actor_id,'branch_id',branch_id,'reason',reason,'after_data',after_data) from public.business_audit_log where action='service_quality_step_override' and entity_id=$1",[qualityCheck]);
 assert.equal(overrideAudit.actor_id,qualityManager);assert.equal(overrideAudit.branch_id,branch);
 assert.equal(overrideAudit.after_data.passed_remains_false,true);assert.equal(overrideAudit.reason,'Approved non-safety deviation after physical rework review');
 await identity(qualityManager,'authenticated');
 const replay=await scalar('select public.override_service_quality_steps($1,$2,$3,$4,$5)',[
  overrideRequest,booking.order_id,qualityCheck,['body'],'Approved non-safety deviation after physical rework review']);
 assert.equal(replay.replayed,true);assert.equal(replay.request_id,override.request_id);
 assert.equal(replay.created_at,override.created_at,'exact retries return the same immutable override timestamp');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='service_quality_step_override' and entity_id=$1",[qualityCheck])),1,'retry cannot duplicate the audit trail');
 await identity(worker,'authenticated');
 const completedStatus=await scalar('select public.prepare_service_work($1,$2,\'quality_check\',\'completed\',$3)',[complete,booking.order_id,'Finish with audited non-safety override']);
 assert.equal(completedStatus.request_id,complete);
 await db.query('select public.place_service_work($1)',[complete]);
 await db.query('select public.ack_service_work_command($1)',[complete]);
 await identity(owner,'postgres');
 const finalQuality=await scalar('select public.get_service_quality($1)',[booking.order_id]);
 assert.equal(finalQuality.checks.some(row=>row.override?.step_ids?.includes('body')),true);
 assert.equal(finalQuality.checks.find(row=>row.request_id===qualityCheck).passed,false);
 const walkinRegistration='00000000-0000-4000-8000-000000000230';
 const walkinCommand='00000000-0000-4000-8000-000000000231';
 const walkinStart='00000000-0000-4000-8000-000000000232';
 const walkinQuality='00000000-0000-4000-8000-000000000233';
 const walkinFailedCheck='00000000-0000-4000-8000-000000000234';
 const walkinUnsafeCompletion='00000000-0000-4000-8000-000000000235';
 await identity(owner,'authenticated');
 await db.query('update public.business_branches set inspection_required=true where branch_id=$1',[branch]);
 const registration=await scalar('select public.register_offline_customer($1,$2,$3,$4,$5,$6,$7)',[
  walkinRegistration,branch,'Quality Walk-in Guest','01000000010','EG',
  JSON.stringify({plate_number:'QW1',vehicle_class_code:'sedan'}),
  JSON.stringify({accepted:true,version:'offline-registration-v1',language:'en',text:'I agree to record my name, phone and car details for service reception. This does not authorize marketing, app account linking or reward redemption.'})
 ]);
 assert.equal(registration.status,'created_unverified');
 const walkinPrice=Number(await scalar('select price from public.business_catalog_items where item_id=$1',[serviceNoTax]));
 await db.query("update public.business_branch_hours set is_open=true,opens_at='00:00',closes_at='23:59' where branch_id=$1",[branch]);
 await db.query('select public.prepare_offline_walk_in($1,$2,$3,$4,$5,$6,$7)',[
  walkinCommand,walkinRegistration,serviceNoTax,walkinPrice,owner,[worker],'Synthetic quality Walk-in']);
 await db.query('select public.place_offline_walk_in($1)',[walkinCommand]);
 await identity(owner,'postgres');
 const walkinOrder=await scalar('select order_id from private.offline_walk_in_commands where request_id=$1',[walkinCommand]);
 await identity(worker,'authenticated');
 const walkInInspectionContext=await scalar('select public.walk_in_inspection_context($1)',[walkinOrder]);
 assert.equal(walkInInspectionContext.source_kind,'walk_in');
 assert.equal(walkInInspectionContext.walk_in_order_id,walkinOrder);
 assert.equal(walkInInspectionContext.plate_number,'QW1');
 assert.equal('customer_phone' in walkInInspectionContext,false,'staff inspection view does not expose the intake phone');
 assert.equal('customer_id' in walkInInspectionContext,false,'typed Walk-in profile identity stays private');
 const missingWalkInStart=await scalar('select public.get_service_work_context($1,null)',[walkinOrder]);
 assert.equal(missingWalkInStart.source_kind,'walk_in');
 assert(missingWalkInStart.blockers.includes('walk_in_before_inspection_required'));
 await db.exec('savepoint reject_walkin_start_before_intake_approval');
 await assert.rejects(async()=>{
  await db.query("select public.prepare_service_work($1,$2,'received','in_progress',$3)",[
   '00000000-0000-4000-8000-000000000237',walkinOrder,'Must have approved intake inspection']);
  await db.query('select public.place_service_work($1)',['00000000-0000-4000-8000-000000000237']);
 },/approved|inspection/i);
 await db.exec('rollback to savepoint reject_walkin_start_before_intake_approval');
 await db.exec('release savepoint reject_walkin_start_before_intake_approval');
 const walkInBeforeInspection=await scalar("select public.begin_walk_in_vehicle_inspection($1,'before')",[walkinOrder]);
 assert.equal(await scalar("select public.begin_walk_in_vehicle_inspection($1,'before')",[walkinOrder]),walkInBeforeInspection,
  'retry resumes the same typed Walk-in inspection draft');
 await db.exec('savepoint reject_walkin_after_before_start');
 await assert.rejects(()=>db.query("select public.begin_walk_in_vehicle_inspection($1,'after')",[walkinOrder]),/actually started/,
  'an after-service inspection cannot be created before work starts');
 await db.exec('rollback to savepoint reject_walkin_after_before_start');
 await db.exec('release savepoint reject_walkin_after_before_start');
 await inspectionMedia(walkInBeforeInspection);
 let walkInVersion=await scalar('select version from public.vehicle_inspections where inspection_id=$1',[walkInBeforeInspection]);
 await db.query("select public.save_vehicle_inspection($1,$2,'Walk-in intake photos','Synthetic Walk-in vehicle condition',700,'[]',false,'Synthetic customer signature unavailable')",[walkInBeforeInspection,walkInVersion]);
 walkInVersion=await scalar('select version from public.vehicle_inspections where inspection_id=$1',[walkInBeforeInspection]);
 await db.query('select public.approve_vehicle_inspection($1,$2)',[walkInBeforeInspection,walkInVersion]);
 const readyWalkInStart=await scalar('select public.get_service_work_context($1,null)',[walkinOrder]);
 assert.equal(readyWalkInStart.blockers.includes('walk_in_before_inspection_required'),false,
  'the actual assigned Walk-in inspection satisfies the start gate');
 await identity(alice,'authenticated');
 assert.equal(Number(await scalar('select count(*) from public.vehicle_inspections where walk_in_order_id=$1',[walkinOrder])),0,
  'Walk-in inspection evidence is private to authorized branch staff');
 await db.exec('savepoint reject_unassigned_walkin_inspection');
 await assert.rejects(()=>db.query("select public.begin_walk_in_vehicle_inspection($1,'after')",[walkinOrder]),/Authorized assigned or branch intake/);
 await db.exec('rollback to savepoint reject_unassigned_walkin_inspection');
 await db.exec('release savepoint reject_unassigned_walkin_inspection');
 await identity(worker,'authenticated');
 await db.query("select public.prepare_service_work($1,$2,'received','in_progress',$3)",[
  walkinStart,walkinOrder,'Start typed synthetic Walk-in']);
 await db.query('select public.place_service_work($1)',[walkinStart]);
 await db.query('select public.ack_service_work_command($1)',[walkinStart]);
 await identity(owner,'postgres');
 const walkinBinding=await scalar('select to_jsonb(q) from private.service_quality_bindings q where order_id=$1',[walkinOrder]);
 assert.equal(walkinBinding.service_item_id,serviceNoTax,'typed Walk-in service identity resolves to its catalog service');
 assert.equal(walkinBinding.service_policy_request,qualityTemplate,'Walk-in start freezes the matching branch/service checklist');
 assert.deepEqual(walkinBinding.safety_critical_ids,['safety']);
 await identity(worker,'authenticated');
 await db.query("select public.prepare_service_work($1,$2,'in_progress','quality_check',$3)",[walkinQuality,walkinOrder,'Open quality phase for typed Walk-in']);
 await db.query('select public.place_service_work($1)',[walkinQuality]);
 await db.query('select public.ack_service_work_command($1)',[walkinQuality]);
 const missingWalkInAfter=await scalar('select public.get_service_work_context($1,null)',[walkinOrder]);
 assert(missingWalkInAfter.blockers.includes('walk_in_before_after_inspections_required'));
 const walkinQualityContext=await scalar('select public.get_service_quality($1)',[walkinOrder]);
 assert.equal(walkinQualityContext.service_item_id,serviceNoTax);
 assert.equal(walkinQualityContext.required,true);
 assert.equal(walkinQualityContext.step_tracking_required,true);
 const walkinFail=await scalar('select public.submit_service_quality_steps($1,$2,$3,$4,$5)',[
  walkinFailedCheck,walkinOrder,JSON.stringify({body:false,safety:false}),
  JSON.stringify({body:worker,safety:worker}),'Walk-in safety step failed synthetic review']);
 assert.equal(walkinFail.passed,false);
 await identity(qualityManager,'authenticated');
 const walkinOverride=await scalar('select public.override_service_quality_steps($1,$2,$3,$4,$5)',[
  '00000000-0000-4000-8000-000000000236',walkinOrder,walkinFailedCheck,['body'],
  'Record non-safety Walk-in deviation; safety remains blocking']);
 assert.equal(walkinOverride.passed,false);
 await identity(worker,'authenticated');
 await db.exec('savepoint block_failed_walkin_safety_completion');
 await assert.rejects(async()=>{
  const unsafePrepared=await scalar("select public.prepare_service_work($1,$2,'quality_check','completed',$3)",[
   walkinUnsafeCompletion,walkinOrder,'Attempt Walk-in completion with failed safety checklist']);
  assert.equal(unsafePrepared.request_id,walkinUnsafeCompletion);
  await db.query('select public.place_service_work($1)',[walkinUnsafeCompletion]);
 },/Required safety steps must pass/);
 await db.exec('rollback to savepoint block_failed_walkin_safety_completion');
 await db.exec('release savepoint block_failed_walkin_safety_completion');
 assert.equal(await scalar('select status from public.business_orders where order_id=$1',[walkinOrder]),'quality_check');
 const walkinCorrectedCheck=await scalar('select public.submit_service_quality_steps($1,$2,$3,$4,$5)',[
  '00000000-0000-4000-8000-000000000238',walkinOrder,JSON.stringify({body:true,safety:true}),
  JSON.stringify({body:worker,safety:worker}),'Synthetic reinspection after completing all service requirements']);
 assert.equal(walkinCorrectedCheck.passed,true,'a real passing reinspection, not an override, permits progress');
 await db.exec('savepoint reject_walkin_completion_before_after_inspection');
 await assert.rejects(async()=>{
  await db.query("select public.prepare_service_work($1,$2,'quality_check','completed',$3)",[
   walkinUnsafeCompletion,walkinOrder,'Must have approved after inspection']);
  await db.query('select public.place_service_work($1)',[walkinUnsafeCompletion]);
 },/Approve actual before and after Walk-in inspections/);
 await db.exec('rollback to savepoint reject_walkin_completion_before_after_inspection');
 await db.exec('release savepoint reject_walkin_completion_before_after_inspection');
 const walkInAfterInspection=await scalar("select public.begin_walk_in_vehicle_inspection($1,'after')",[walkinOrder]);
 await inspectionMedia(walkInAfterInspection);
 let walkInAfterVersion=await scalar('select version from public.vehicle_inspections where inspection_id=$1',[walkInAfterInspection]);
 await db.query("select public.save_vehicle_inspection($1,$2,'Walk-in delivery photos','Synthetic completed Walk-in condition',701,'[]',false,'Synthetic customer signature unavailable')",[walkInAfterInspection,walkInAfterVersion]);
 walkInAfterVersion=await scalar('select version from public.vehicle_inspections where inspection_id=$1',[walkInAfterInspection]);
 await db.query('select public.approve_vehicle_inspection($1,$2)',[walkInAfterInspection,walkInAfterVersion]);
 const readyWalkInCompletion=await scalar('select public.get_service_work_context($1,null)',[walkinOrder]);
 assert.equal(readyWalkInCompletion.blockers.includes('walk_in_before_after_inspections_required'),false,
  'approved before and after Walk-in evidence satisfies the inspection completion gate');
 await db.query("select public.prepare_service_work($1,$2,'quality_check','completed',$3)",[
  walkinUnsafeCompletion,walkinOrder,'Complete after approved inspection and passing reinspection']);
 await db.query('select public.place_service_work($1)',[walkinUnsafeCompletion]);
 await db.query('select public.ack_service_work_command($1)',[walkinUnsafeCompletion]);
 assert.equal(await scalar('select status from public.business_orders where order_id=$1',[walkinOrder]),'completed');
 await identity(owner,'postgres');
 await db.exec('savepoint quality_pattern_fixtures');
 try{for(let n=0;n<4;n++){
  const id=`00000000-0000-4000-8000-0000000002${20+n}`;
  const passed=n<2;
  await db.query(`insert into private.service_quality_checks(request_id,order_id,actor_id,payload,passed,crew_snapshot,step_events)
   select $1,$2,$3,jsonb_build_object('synthetic_quality_sample',true),$4,crew_snapshot,
    jsonb_build_array(jsonb_build_object('item_id','body','passed',$4::boolean,'worker_id',$3::uuid,'worker_name','Synthetic worker','recorded_by',$3::uuid,'recorded_at',clock_timestamp()))
   from private.service_quality_checks where request_id=$5`,[id,booking.order_id,worker,passed,qualityCheck]);
 }}catch(error){await db.exec('rollback to savepoint quality_pattern_fixtures');await db.exec('release savepoint quality_pattern_fixtures');throw error;}
 await db.exec('release savepoint quality_pattern_fixtures');
 // Five prior-period observations enable an equal-window comparison. The
 // comparison is aggregate-only and must not infer an employee cause.
 await db.exec('savepoint quality_comparison_fixtures');
 try{for(let n=0;n<5;n++){
  const id=`00000000-0000-4000-8000-00000000024${n}`;
  const passed=n<4;
  await db.query(`insert into private.service_quality_checks(request_id,order_id,actor_id,payload,passed,crew_snapshot,step_events,created_at)
   select $1,$2,$3,jsonb_build_object('synthetic_quality_comparison',true),$4,crew_snapshot,
    jsonb_build_array(jsonb_build_object('item_id','body','passed',$4::boolean,'worker_id',$3::uuid,'worker_name','Synthetic worker','recorded_by',$3::uuid,'recorded_at',$6::timestamptz)),
    (($6::date-3)::timestamp at time zone 'Africa/Cairo')+interval '12 hours'
   from private.service_quality_checks where request_id=$5`,[id,booking.order_id,worker,passed,qualityCheck,qualityDay]);
 }}catch(error){await db.exec('rollback to savepoint quality_comparison_fixtures');await db.exec('release savepoint quality_comparison_fixtures');throw error;}
 await db.exec('release savepoint quality_comparison_fixtures');
 await identity(owner,'authenticated');
 await db.exec('savepoint quality_pattern_call');
 let pattern;
 try{pattern=await scalar('select public.get_owner_service_quality_patterns($1,$2::date-1,$2::date)',[branch,qualityDay]);}
 catch(error){await db.exec('rollback to savepoint quality_pattern_call');await db.exec('release savepoint quality_pattern_call');throw error;}
 await db.exec('release savepoint quality_pattern_call');
 assert.equal(pattern.scope,'selected_active_branch');assert.equal(pattern.minimum_sample,5);
 const servicePattern=pattern.services.find(row=>row.service_item_id===serviceNoTax);
 assert.equal(servicePattern.checks,7);assert.equal(servicePattern.passed,3);assert.equal(servicePattern.failures,4);
 assert.equal(Number(servicePattern.pass_rate_percent),42.86);
 assert.equal(servicePattern.steps[0].checks,7);assert.equal(servicePattern.steps[0].failures,4);
 assert.equal(JSON.stringify(pattern).includes(worker),false,'quality pattern reader does not expose worker identity');
 assert.equal(pattern.comparison_period.from,await scalar('select ($1::date-3)::text',[qualityDay]));
 assert.equal(pattern.comparison_period.to,await scalar('select ($1::date-2)::text',[qualityDay]));
 const serviceTrend=pattern.comparison.services.find(row=>row.service_item_id===serviceNoTax);
 assert.equal(serviceTrend.previous_checks,5);assert.equal(serviceTrend.current_checks,7);
 assert.equal(Number(serviceTrend.previous_pass_rate_percent),80);
 assert.equal(Number(serviceTrend.current_pass_rate_percent),42.86);
 assert.equal(Number(serviceTrend.change_percentage_points),-37.14);
 assert.equal(pattern.comparison.steps[0].previous_checks,5);
 assert.equal(pattern.comparison.steps[0].current_checks,7);
 assert.equal(JSON.stringify(pattern.comparison).includes(worker),false,'quality comparison never returns worker identity');
 await identity('','anon');
 await db.exec('savepoint quality_pattern_anon_denied');
 await assert.rejects(()=>db.query('select public.get_owner_service_quality_patterns($1,$2::date-1,$2::date)',[branch,qualityDay]),/permission denied/);
 await db.exec('rollback to savepoint quality_pattern_anon_denied');await db.exec('release savepoint quality_pattern_anon_denied');
 await identity(employee,'authenticated');
 await db.exec('savepoint quality_pattern_employee_denied');
 await assert.rejects(()=>db.query('select public.get_owner_service_quality_patterns($1,$2::date-1,$2::date)',[branch,qualityDay]),/Current owner session required/);
 await db.exec('rollback to savepoint quality_pattern_employee_denied');await db.exec('release savepoint quality_pattern_employee_denied');
 await identity(worker,'authenticated');
 assert.equal(await scalar('select status from public.business_orders where order_id=$1',[booking.order_id]),'completed',
   'assigned worker may complete only after the failed non-safety step has an audited override');
 await identity(owner,'authenticated');
 const reviewContext=await scalar('select public.get_owner_commission_payout_context($1,$2::date,$2::date)',[branch,qualityDay]);
 assert.equal(reviewContext.commission_review_holds[0].invoice_id,booking.invoice_id,'owner report makes the blocked commission visible without exposing private rows');
 await identity(owner,'postgres');
 await identity(owner,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,0)',[shift,branch]);
 await db.exec('savepoint tax_collection_block');
 await assert.rejects(()=>scalar("select public.record_cashier_installment($1,$2,$3,'cash',1,1,null,null,false,null)",['00000000-0000-4000-8000-000000000211',shift,booking.invoice_id]),/Owner-reviewed tax snapshot and, when needed, customer acceptance are required/);
 await db.exec('rollback to savepoint tax_collection_block');
 await db.exec('release savepoint tax_collection_block');
 await db.query('select public.close_cashier_shift($1,0,null)',[shift]);
 await db.query('select public.approve_cashier_shift($1)',[shift]);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from private.cashier_invoice_payment_parts where invoice_id=$1',[booking.invoice_id])),0);
 assert.equal(Number(await scalar('select count(*) from public.business_payment_events where invoice_id=$1',[booking.invoice_id])),0);
 await db.exec('rollback');
 await identity(alice,'authenticated');
});
await test('exclusive booking tax change requires the customer to accept the exact quote before cash collection',async()=>{
 await db.exec('begin');
 const branch=await scalar('select default_branch_id()');
 const proposal='00000000-0000-4000-8000-000000000213';
 const review='00000000-0000-4000-8000-000000000214';
 const bookingRequest='00000000-0000-4000-8000-000000000215';
 const acceptance='00000000-0000-4000-8000-000000000216';
 const shift='00000000-0000-4000-8000-000000000217';
 await identity(owner,'postgres');
 await db.query("insert into private.owner_tax_proposals(proposal_id,branch_id,item_id,base_version,spec,actor_id) values($1,$2,$3,1,'{\"tax_mode\":\"exclusive\",\"rate_percent\":5,\"tax_type\":\"T1\",\"eta_subtype\":\"V009\",\"legal_basis\":\"Synthetic local-only integration fixture\",\"evidence_reference\":\"local-test-only\"}',$4)",[proposal,branch,service,owner]);
 await db.query("insert into private.owner_tax_reviews(review_id,proposal_id,decision,reason,actor_id,session_id) values($1,$2,'approve','Synthetic local-only booking tax fixture',$3,$4)",[review,proposal,owner,sessionFor.get(owner)]);
 await db.query('update private.owner_tax_active set version=2,proposal_id=$1,actor_id=$2 where branch_id=$3 and item_id=$4',[proposal,owner,branch,service]);
 await identity(alice,'authenticated');
 const booking=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,current_date+1,'13:00'::time,150,null)",[bookingRequest,service,branch,vehicle]);
 await identity(owner,'postgres');
 const terms=await scalar('select tax_terms_snapshot from public.business_invoices where invoice_id=$1',[booking.invoice_id]);
 assert.equal(terms.state,'customer_acceptance_required');
 assert.equal(terms.original_invoice_total,150);
 assert.equal(Number(terms.proposed_invoice_total),157.5);
 assert.equal(Number(terms.quote.tax_amount_exact),7.5);
 assert.equal(await scalar('select private.customer_booking_tax_terms_collectible($1)',[booking.invoice_id]),false);
 await identity(owner,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,0)',[shift,branch]);
 await db.exec('savepoint reject_before_tax_acceptance');
 await assert.rejects(()=>scalar("select public.record_cashier_installment($1,$2,$3,'cash',50,50,null,null,false,null)",['00000000-0000-4000-8000-000000000218',shift,booking.invoice_id]),/Owner-reviewed tax snapshot and, when needed, customer acceptance are required/);
 await db.exec('rollback to savepoint reject_before_tax_acceptance');await db.exec('release savepoint reject_before_tax_acceptance');
 await identity(alice,'authenticated');
 const context=await scalar('select public.get_booking_invoice_terms($1)',[booking.invoice_id]);
 assert.equal(context.customer_acceptance_available,true);
 assert.equal(context.state,'customer_acceptance_required');
 await db.exec('savepoint reject_changed_tax_quote');
 await assert.rejects(()=>scalar('select public.accept_customer_booking_tax_quote($1,$2,$3)',[acceptance,booking.invoice_id,'a'.repeat(64)]),/unavailable, changed, unreviewed, or already used/);
 await db.exec('rollback to savepoint reject_changed_tax_quote');await db.exec('release savepoint reject_changed_tax_quote');
 const accepted=await scalar('select public.accept_customer_booking_tax_quote($1,$2,$3)',[acceptance,booking.invoice_id,terms.terms_hash]);
 assert.equal(accepted.state,'customer_accepted');assert.equal(Number(accepted.total),157.5);assert.equal(Number(accepted.tax_amount),7.5);
 assert.deepEqual(await scalar('select public.accept_customer_booking_tax_quote($1,$2,$3)',[acceptance,booking.invoice_id,terms.terms_hash]),accepted,'exact acceptance retry returns its original result');
 const updated=await scalar('select public.get_booking_invoice_terms($1)',[booking.invoice_id]);
 assert.equal(updated.state,'customer_accepted');assert.equal(updated.collection_allowed,true);assert.equal(Number(updated.invoice_total),157.5);
 await identity(owner,'authenticated');
 const collected=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',157.5,160,null,null,false,null)",['00000000-0000-4000-8000-000000000219',shift,booking.invoice_id]);
 assert.equal(collected.payment_status,'paid');assert.equal(collected.sale_recorded,true);assert.equal(Number(collected.remaining_amount),0);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[booking.invoice_id])),1);
 assert.equal(Number(await scalar('select count(*) from private.customer_booking_tax_acceptances where invoice_id=$1',[booking.invoice_id])),1);
 assert.equal(Number(await scalar("select document_snapshot->>'tax_amount' from public.business_invoices where invoice_id=$1",[booking.invoice_id])),7.5);
 await identity(owner,'authenticated');
 await db.query('select public.close_cashier_shift($1,157.5,null)',[shift]);await db.query('select public.approve_cashier_shift($1)',[shift]);
 await identity(owner,'postgres');await db.exec('rollback');await identity(alice,'authenticated');
});
await test('owner-attested non-registration allows original booking cash installments without ETA and freezes its receipt tax snapshot',async()=>{
 await db.exec('begin');
 const branch=await scalar('select default_branch_id()');
 const bookingRequest='00000000-0000-4000-8000-000000000261';
 const shift='00000000-0000-4000-8000-000000000262';
 const partial='00000000-0000-4000-8000-000000000263';
 const final='00000000-0000-4000-8000-000000000264';
 const day=await scalar("select (now() at time zone 'Africa/Cairo')::date+23");
 await identity(owner,'postgres');
 const currentTaxVersion=Number(await scalar('select coalesce((select version from private.owner_tax_registration_status where branch_id=$1),0)',[branch]));
 await identity(owner,'authenticated');
 const status=await scalar("select public.save_owner_tax_registration_status(gen_random_uuid(),$1,$2,'not_registered','Synthetic QA-only unregistered scenario',true)",[branch,currentTaxVersion]);
 assert.equal(status.registration_status,'not_registered');assert.equal(status.eta_submission_enabled,false);
 await identity(alice,'authenticated');
 const booking=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,$5,'19:20'::time,150,null)",[bookingRequest,service,branch,vehicle,day]);
 const terms=await scalar('select public.get_booking_invoice_terms($1)',[booking.invoice_id]);
 assert.equal(terms.snapshot.business_tax_status,'not_registered');
 assert.equal(terms.state,'owner_reviewed_quote');assert.equal(terms.collection_allowed,true);
 assert.equal(Number(terms.invoice_total),150);assert.equal(Number(terms.tax_amount),0);
 assert.equal(terms.customer_acceptance_available,false);
 assert.equal(terms.snapshot.eta_submission_enabled,false);
 assert.equal(terms.snapshot.quote.document_kind,'commercial_sales_receipt');
 assert.equal(terms.snapshot.quote.tax_status,'not_charged_owner_attested_not_registered');
 assert.equal(terms.snapshot.legally_verified_by_software,false);
 await identity(owner,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,10)',[shift,branch]);
 const first=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',50,50,null,null,false,null)",[partial,shift,booking.invoice_id]);
 assert.equal(first.payment_status,'partially_paid');assert.equal(first.sale_recorded,false);
 assert.equal(Number(first.remaining_amount),100);
 assert.deepEqual(await scalar("select public.record_cashier_installment($1,$2,$3,'cash',50,50,null,null,false,null)",[partial,shift,booking.invoice_id]),first);
 const settled=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',100,100,null,null,false,null)",[final,shift,booking.invoice_id]);
 assert.equal(settled.payment_status,'paid');assert.equal(settled.sale_recorded,true);
 assert.equal(Number(settled.remaining_amount),0);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select total from public.business_invoices where invoice_id=$1',[booking.invoice_id])),150);
 const frozen=await scalar('select document_snapshot from public.business_invoices where invoice_id=$1',[booking.invoice_id]);
 assert.equal(Number(frozen.tax_amount),0);assert.equal(frozen.tax_snapshot.business_tax_status,'not_registered');
 assert.equal(frozen.tax_snapshot.quote.tax_status,'not_charged_owner_attested_not_registered');
 assert.equal(frozen.tax_snapshot.eta_submission_enabled,false);assert.equal(frozen.document_kind,'commercial_sales_receipt');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[booking.invoice_id])),1);
 assert.equal(Number(await scalar('select count(*) from private.cashier_invoice_payment_parts where invoice_id=$1',[booking.invoice_id])),2);
 await identity(owner,'authenticated');
 await db.query('select public.close_cashier_shift($1,160,null)',[shift]);await db.query('select public.approve_cashier_shift($1)',[shift]);
 await identity(owner,'authenticated');
 const switched=await scalar("select public.save_owner_tax_registration_status(gen_random_uuid(),$1,$2,'registered','Synthetic QA-only registered scenario',true)",[branch,Number(status.version)]);
 assert.equal(switched.registration_status,'registered');
 await identity(owner,'postgres');
 const stillFrozen=await scalar('select document_snapshot from public.business_invoices where invoice_id=$1',[booking.invoice_id]);
 assert.deepEqual(stillFrozen,frozen,'an owner tax-status change cannot rewrite a previously issued receipt');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where branch_id=$1 and action='owner_tax_registration_status_attested'",[branch]))>=2,true);
 await db.exec('rollback');await identity(alice,'authenticated');
});
await test('original customer booking invoice accepts idempotent cash installments without a duplicate sale',async()=>{
 const branch=await scalar('select default_branch_id()');
 const day=await scalar("select (now() at time zone 'Africa/Cairo')::date::text");
 const nextDay=new Date(Date.parse(`${day}T00:00:00Z`)+86400000).toISOString().slice(0,19);
 await identity(owner,'authenticated');
 const reportBefore=await scalar("select public.get_admin_console($1::timestamp,$2::timestamp,$3,null,null,null,'')",[`${day}T00:00:00`,nextDay,branch]);
 const netBilledBefore=Number(reportBefore.report.net_billed);
 const installmentCashBefore=Number(reportBefore.report.installment_cash_collected);
 const request='00000000-0000-4000-8000-000000000452';
 const shift='00000000-0000-4000-8000-000000000453';
 const first='00000000-0000-4000-8000-000000000454';
 const second='00000000-0000-4000-8000-000000000455';
 const bypass='00000000-0000-4000-8000-000000000456';
 const refund='00000000-0000-4000-8000-000000000458';
 await db.exec('begin');
 const expectReject=async(run,pattern)=>{
  await db.exec('savepoint expected_failure');
  try { await assert.rejects(run,pattern); }
  finally { await db.exec('rollback to savepoint expected_failure'); await db.exec('release savepoint expected_failure'); }
 };
 await identity(alice,'authenticated');
 const booking=(await rows("select public.place_customer_service_booking($1,$2,$3,$4,current_date+1,'11:00'::time,$5,null) result",[request,service,branch,vehicle,150]))[0].result;
 await identity(owner,'postgres');
 await db.query('update public.bookings set assigned_staff_ids=array[$1]::uuid[] where id=$2',[employee,booking.booking_id]);
 await db.query("update public.bookings set status='confirmed' where id=$1",[booking.booking_id]);
 await identity(owner,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,10)',[shift,branch]);
 const queue=await scalar('select public.list_cashier_existing_bookings($1)',[branch]);
 const item=queue.items.find(x=>x.booking_id===booking.booking_id);
 assert.equal(item.invoice_id,booking.invoice_id);assert.equal(Number(item.remaining_amount),150);
 const part=(id,amount,tender)=>scalar("select public.record_cashier_installment($1,$2,$3,'cash',$4,$5,null,null,false,null)",[id,shift,booking.invoice_id,amount,tender]);
 const firstResult=await part(first,50,50);
 assert.equal(firstResult.booking_invoice_reused,true);assert.equal(firstResult.payment_status,'partially_paid');
 assert.equal(Number(firstResult.remaining_amount),100);assert.equal(firstResult.sale_recorded,false);
 assert.deepEqual(await part(first,50,50),firstResult,'exact request retry returns its original result');
 await expectReject(()=>part(first,51,51),/already used with different details/);
 const afterFirst=await scalar('select public.list_cashier_existing_bookings($1)',[branch]);
 assert.equal(Number(afterFirst.items.find(x=>x.booking_id===booking.booking_id).collected_amount),50);
 assert.equal(Number(afterFirst.items.find(x=>x.booking_id===booking.booking_id).remaining_amount),100);
 assert.equal(Number(afterFirst.items.find(x=>x.booking_id===booking.booking_id).refundable_cash_amount),50);
 assert.equal(afterFirst.items.find(x=>x.booking_id===booking.booking_id).can_return_cash,true);
 const refundQuote=await scalar("select public.preview_cashier_installment_refund($1,'cash',20)",[booking.invoice_id]);
 const returned=await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'cash',20,'Synthetic till correction',$4,false)",[refund,shift,booking.invoice_id,refundQuote.quote_hash]);
 assert.equal(returned.booking_invoice_reused,true);
 assert.deepEqual(await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'cash',20,'Synthetic till correction',$4,false)",[refund,shift,booking.invoice_id,refundQuote.quote_hash]),returned);
 const afterReturn=await scalar('select public.list_cashier_existing_bookings($1)',[branch]);
 const returnedBooking=afterReturn.items.find(x=>x.booking_id===booking.booking_id);
 assert.equal(Number(returnedBooking.collected_amount),30);
 assert.equal(Number(returnedBooking.remaining_amount),120);
 assert.equal(Number(returnedBooking.refundable_cash_amount),30);
 assert.equal(returnedBooking.can_return_cash,true);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[booking.invoice_id])),0);
 await expectReject(()=>db.query('select public.confirm_cashier_existing_booking_cash($1,$2,$3,$4,$5,$6)',[bypass,branch,shift,booking.booking_id,150,150]),/Installment-backed invoice must settle through its exact final installment/);
 const final=await part(second,120,120);
 assert.equal(final.payment_status,'paid');assert.equal(final.sale_recorded,true);assert.equal(Number(final.remaining_amount),0);
 assert.equal(Number(final.change_given),0);
 assert.equal(Number(await scalar('select count(*) from public.bookings where id=$1',[booking.booking_id])),1);
 assert.equal(Number(await scalar('select count(*) from public.business_invoices where invoice_id=$1 and order_id=$2',[booking.invoice_id,booking.order_id])),1);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[booking.invoice_id])),1);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from private.cashier_invoice_payment_parts where invoice_id=$1',[booking.invoice_id])),2);
 await identity(owner,'authenticated');
 const totals=await scalar('select public.cashier_shift_totals($1)',[shift]);
 assert.equal(Number(totals.cash_payments_net),150);assert.equal(Number(totals.cash_tendered_total),170);
 assert.equal(Number(totals.change_given_total),0);assert.equal(Number(totals.installment_cash_collected),150);
 assert.equal(Number(totals.expected_cash),160);
 const report=await scalar("select public.get_admin_console($1::timestamp,$2::timestamp,$3,null,null,null,'')",[`${day}T00:00:00`,nextDay,branch]);
 const reportInvoices=report.invoices.filter(x=>x.invoice_id===booking.invoice_id);
 assert.equal(reportInvoices.length,1,'owner report keeps one original booking invoice');
 assert.equal(Number(reportInvoices[0].total),150);
 assert.equal(Number(report.report.net_billed),netBilledBefore+150,'installment parts do not add sales a second time');
 assert.equal(Number(report.report.installment_cash_collected),installmentCashBefore+150,'owner report reconciles the tender ledger');
 const repeatedSale=await scalar('select count(*) from public.business_payment_events where invoice_id=$1 and event_type=\'sale\'',[booking.invoice_id]);
 assert.equal(Number(repeatedSale),1,'installment parts produce only one revenue event');
 const closed=await scalar('select public.close_cashier_shift($1,160,null)',[shift]);
 assert.equal(closed.status,'awaiting_approval','exact tender reconciliation submits the shift close');
 assert.equal(Number(closed.expected_cash),160,'net cash plus change-on-tender reconciliation is stable');
 const closeAuditBeforeRetry=Number(await scalar("select count(*) from public.business_audit_log where action='close_shift' and entity_id=$1",[shift]));
 assert.deepEqual(await scalar('select public.close_cashier_shift($1,160,null)',[shift]),closed,'exact close retry returns the sealed reconciliation');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='close_shift' and entity_id=$1",[shift])),closeAuditBeforeRetry,'close retry does not append duplicate audit records');
 await expectReject(()=>db.query("select public.close_cashier_shift($1,159,'Changed close retry')",[shift]),/already sealed/);
 await expectReject(()=>part('00000000-0000-4000-8000-000000000457',1,1),/Authorized open branch shift required/);
 await db.query('select public.approve_cashier_shift($1)',[shift]);
 await db.query('select public.approve_cashier_shift($1)',[shift]);
 assert.equal(await scalar('select status from public.business_cashier_shifts where shift_id=$1',[shift]),'closed');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='approve_shift' and entity_id=$1",[shift])),1,
   'approval retry is idempotent and produces one audit record');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[booking.invoice_id])),1,
   'shift close and approval do not duplicate the booking sale');
 await identity(owner,'postgres');
 await db.exec('rollback');
 await identity('','postgres');
});
await test('cashier installment refund and other-shift access require explicit manager permissions',async()=>{
 const branch=await scalar('select default_branch_id()');
 const manager='00000000-0000-4000-8000-000000000851';
 const managerSession='00000000-0000-4000-8000-000000000852';
 const ownerShift='00000000-0000-4000-8000-000000000853';
 const managerShift='00000000-0000-4000-8000-000000000854';
 const ownerCloseShift='00000000-0000-4000-8000-000000000885';
 const closeCashier='00000000-0000-4000-8000-000000000887';
 const closeCashierSession='00000000-0000-4000-8000-000000000888';
 const bookingRequest='00000000-0000-4000-8000-000000000855';
 const firstPart='00000000-0000-4000-8000-000000000856';
 const crossShiftPart='00000000-0000-4000-8000-000000000857';
 await identity(owner,'postgres');
 await db.exec('begin');
 await db.query('insert into auth.users values($1)',[manager]);
 await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[manager]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role,permissions) values($1,'QA Permissioned Manager','manager',$2::jsonb)",[manager,JSON.stringify({cashier:true,booking_management:true,financial_reports:true})]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[manager,branch]);
 sessionFor.set(manager,managerSession);
 await identity(owner,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,10)',[ownerShift,branch]);
 await identity('','postgres');
 await db.query('insert into auth.users values($1)',[closeCashier]);
 await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[closeCashier]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role,permissions) values($1,'QA Close Target Cashier','employee','{\"cashier\":true}'::jsonb)",[closeCashier]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[closeCashier,branch]);
 sessionFor.set(closeCashier,closeCashierSession);
 await identity(closeCashier,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,10)',[ownerCloseShift,branch]);
 await identity(alice,'authenticated');
 const booking=(await rows("select public.place_customer_service_booking($1,$2,$3,$4,current_date+1,'11:15'::time,$5,null) result",[bookingRequest,service,branch,vehicle,150]))[0].result;
 await identity(owner,'postgres');
 await db.query("update public.bookings set status='confirmed' where id=$1",[booking.booking_id]);
 await identity(manager,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,10)',[managerShift,branch]);
 let queue=await scalar('select public.list_cashier_existing_bookings($1)',[branch]);
 let item=queue.items.find(x=>x.booking_id===booking.booking_id);
 assert.equal(item.can_return_cash,false,'manager role alone never enables refunds');
 assert.ok(queue.open_shifts.some(x=>x.id===managerShift),'manager sees their own open shift');
 assert.equal(queue.open_shifts.some(x=>x.id===ownerShift),false,'manager does not see another cashier shift without shift_close');
 assert.equal(queue.open_shifts.some(x=>x.id===ownerCloseShift),false,'financial reports do not reveal another cashier shift');
 const expectReject=async(run,pattern)=>{
  await db.exec('savepoint expected_failure');
  try { await assert.rejects(run,pattern); }
  finally { await db.exec('rollback to savepoint expected_failure'); await db.exec('release savepoint expected_failure'); }
 };
 await expectReject(()=>scalar('select public.confirm_cashier_existing_booking_cash($1,$2,$3,$4,150,150)',[
  '00000000-0000-4000-8000-000000000891',branch,ownerShift,booking.booking_id]),
  /Open same-branch cashier shift required/);
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions=permissions-'booking_management' where user_id=$1",[manager]);
 await identity(manager,'authenticated');
 await expectReject(()=>scalar('select public.confirm_cashier_existing_booking_cash($1,$2,$3,$4,150,150)',[
  '00000000-0000-4000-8000-000000000892',branch,managerShift,booking.booking_id]),
  /Cashier booking-management permission required/);
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions=permissions||'{\"booking_management\":true}'::jsonb where user_id=$1",[manager]);
 await identity(alice,'authenticated');
 const directBookingRequest='00000000-0000-4000-8000-000000000893';
 const directBooking=(await rows("select public.place_customer_service_booking($1,$2,$3,$4,current_date+20,'10:00'::time,$5,null) result",
   [directBookingRequest,service,branch,vehicle,150]))[0].result;
 await identity(owner,'postgres');
 await db.query("update public.bookings set status='confirmed' where id=$1",[directBooking.booking_id]);
 await identity(manager,'authenticated');
 const directPayment='00000000-0000-4000-8000-000000000894';
 const directSale=await scalar('select public.confirm_cashier_existing_booking_cash($1,$2,$3,$4,150,150)',
   [directPayment,branch,managerShift,directBooking.booking_id]);
 assert.equal(directSale.booking_id,directBooking.booking_id,'explicit booking management allows direct settlement on own shift');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[directBooking.invoice_id])),1);
 const first=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',20,20,null,null,false,null)",[firstPart,managerShift,booking.invoice_id]);
 assert.equal(first.payment_status,'partially_paid');
 await expectReject(()=>scalar("select public.record_shift_movement(gen_random_uuid(),$1,'deposit',1,'Unauthorized cross-shift movement')",[ownerShift]),/Shift access denied/);
 await expectReject(()=>scalar("select public.close_cashier_shift($1,10,'')",[ownerCloseShift]),/Shift close permission required/);
 await expectReject(()=>scalar("select public.preview_cashier_installment_refund($1,'cash',10)",[booking.invoice_id]),/Explicit refund permission required/);
 await expectReject(()=>scalar("select public.record_cashier_installment($1,$2,$3,'cash',10,10,null,null,false,null)",[crossShiftPart,ownerShift,booking.invoice_id]),/Authorized open branch shift required/);
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions=permissions||'{\"refunds\":true}'::jsonb where user_id=$1",[manager]);
 await identity(manager,'authenticated');
 queue=await scalar('select public.list_cashier_existing_bookings($1)',[branch]);
 item=queue.items.find(x=>x.booking_id===booking.booking_id);
 assert.equal(item.can_return_cash,true,'explicit refunds permission enables the scoped refund action');
 assert.equal(queue.open_shifts.some(x=>x.id===ownerShift),false,'refund permission does not grant visibility into another cashier shift');
 assert.equal((await scalar("select public.preview_cashier_installment_refund($1,'cash',10)",[booking.invoice_id])).quote_only,true);
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions=permissions||'{\"shift_close\":true}'::jsonb where user_id=$1",[manager]);
 await identity(manager,'authenticated');
 queue=await scalar('select public.list_cashier_existing_bookings($1)',[branch]);
 assert.ok(queue.open_shifts.some(x=>x.id===ownerShift),'explicit shift_close unlocks branch shift visibility');
 assert.ok(queue.open_shifts.some(x=>x.id===ownerCloseShift),'shift_close exposes the other shift only while granted');
 const movementRequest='00000000-0000-4000-8000-000000000886';
 await db.query("select public.record_shift_movement($1,$2,'deposit',1,'Authorized shift-close test')",[movementRequest,ownerShift]);
 await db.query("select public.record_shift_movement($1,$2,'deposit',1,'Authorized shift-close test')",[movementRequest,ownerShift]);
 const closedOwnerShift=await scalar("select public.close_cashier_shift($1,10,'')",[ownerCloseShift]);
 assert.equal(closedOwnerShift.status,'awaiting_approval','shift_close can close another cashier shift when explicitly granted');
 const crossShift=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',10,10,null,null,false,null)",[crossShiftPart,ownerShift,booking.invoice_id]);
 assert.equal(crossShift.payment_status,'partially_paid');
 await identity(manager,'authenticated');
 await expectReject(()=>db.query('select public.approve_cashier_shift($1)',[ownerCloseShift]),/Owner approval required/);
 await identity(owner,'authenticated');
 await db.query('select public.approve_cashier_shift($1)',[ownerCloseShift]);
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions=permissions-'shift_close' where user_id=$1",[manager]);
 await identity(manager,'authenticated');
 await expectReject(()=>scalar("select public.record_cashier_installment($1,$2,$3,'cash',10,10,null,null,false,null)",[crossShiftPart,ownerShift,booking.invoice_id]),/Authorized open branch shift required/);
 await identity(owner,'postgres');
 await db.exec('rollback');
 await identity('','postgres');
});
await test('employee cashier booking access requires both owner-granted capabilities and stays branch scoped',async()=>{
 const branch=await scalar('select default_branch_id()');
 const staff='00000000-0000-4000-8000-000000000443';
 const foreignBranch=await scalar("insert into public.business_branches(name_ar,name_en) values('فرع موظف آخر','Other staff branch') returning branch_id");
 await identity(owner,'postgres');
 const bookingOrder=await scalar('select order_id from public.business_orders where booking_id=$1',[customerBooking.booking_id]);
 await db.query('insert into auth.users values($1)',[staff]);
 await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[staff]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role,permissions) values($1,'QA Cashier Booking','employee',$2::jsonb)",[staff,JSON.stringify({cashier:true,booking_management:true})]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[staff,branch]);
 sessionFor.set(staff,'00000000-0000-4000-8000-000000000444');
 await identity(staff,'authenticated');
 const ownBranch=await scalar('select public.list_cashier_existing_bookings($1)',[branch]);
 assert.ok(ownBranch.items.some(x=>x.booking_id===customerBooking.booking_id));
 assert.equal(await scalar('select private.service_work_authorized($1,\'in_progress\')',[bookingOrder]),true);
 await assert.rejects(()=>db.query('select public.list_cashier_existing_bookings($1)',[foreignBranch]),/Scoped cashier branch access required/);
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions='{" + '"cashier":true,"booking_management":false' + "}'::jsonb where user_id=$1",[staff]);
 await identity(staff,'authenticated');
 await assert.rejects(()=>db.query('select public.list_cashier_existing_bookings($1)',[branch]),/Cashier booking-management permission required/);
 assert.equal(await scalar('select private.service_work_authorized($1,\'in_progress\')',[bookingOrder]),false);
 await identity(owner,'postgres');
 await db.query('delete from public.staff_branch_access where user_id=$1 and branch_id=$2',[staff,branch]);
});
await test('original customer booking freezes its branch recipe and consumes materials exactly once on authorized completion',async()=>{
 const branch=await scalar('select default_branch_id()');
 const returnBookingRequest='00000000-0000-4000-8000-000000000455';
 const material='00000000-0000-4000-8000-000000000445';
 const startRequest='00000000-0000-4000-8000-000000000446';
 const qualityRequest='00000000-0000-4000-8000-000000000447';
 const completeRequest='00000000-0000-4000-8000-000000000448';
 const worker='00000000-0000-4000-8000-000000000450';
 sessionFor.set(worker,'00000000-0000-4000-8000-000000000451');
 await db.exec('begin');
 await identity(owner,'postgres');
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,price,stock_quantity) values($1,$2,'product','Booking service material',10,10)",[material,branch]);
 await db.query("insert into auth.users values($1)",[worker]);
 await db.query("update auth.users set email_confirmed_at=clock_timestamp() where id=$1",[worker]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role) values($1,'Booking QA Technician','employee')",[worker]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[worker,branch]);
 await db.query("insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on) values($1,0,10,'EGP',current_date)",[worker]);
 await identity(alice,'authenticated');
 const returnBooking=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,current_date+2,'14:30'::time,150,null)",[returnBookingRequest,service,branch,vehicle]);
 await identity(owner,'postgres');
 await db.query("update public.bookings set status='confirmed' where id=$1",[returnBooking.booking_id]);
 await db.query('update public.bookings set assigned_staff_ids=array[$1]::uuid[] where id=$2',[worker,returnBooking.booking_id]);
 await db.query('update public.business_orders set assigned_staff_ids=array[$1]::uuid[] where order_id=$2',[worker,returnBooking.order_id]);
 await identity(owner,'authenticated');
 const recipe=await scalar('select public.save_service_material_recipe($1,$2,$3,$4::jsonb,$5,true)',[
   '00000000-0000-4000-8000-000000000449',branch,service,JSON.stringify([{item_id:material,quantity:2}]),'QA recipe for original booking service']);
 assert.equal(recipe.recipe_version,1);
 // Move only this synthetic fixture into today's service day and use a future
 // local time, so both booking-capacity and service-day gates remain real.
 await identity(owner,'postgres');
 await moveBookingToSyntheticServiceWindow(returnBooking.booking_id,service);
 const businessDay=await scalar('select private.fleet_current_business_day($1)::text',[branch]);
 await identity(owner,'authenticated');
 const before=await scalar('select public.get_owner_inventory_cost_context($1,$2::date,$2::date)',[branch,businessDay]);
 await identity(worker,'authenticated');
 await db.query('select public.prepare_service_work($1,$2,\'received\',\'in_progress\',$3)',[startRequest,returnBooking.order_id,'Start original customer booking service']);
 await db.query('select public.place_service_work($1)',[startRequest]);
 await db.query('select public.ack_service_work_command($1)',[startRequest]);
 await identity(owner,'postgres');
 const originalInvoice=await scalar('select invoice_id from public.business_invoices where order_id=$1',[returnBooking.order_id]);
 const originalTerms=await scalar('select tax_terms_snapshot from public.business_invoices where invoice_id=$1',[originalInvoice]);
 const frozenCommission=await scalar('select to_jsonb(c) from private.cashier_service_commissions c where c.order_id=$1 and c.staff_id=$2',[returnBooking.order_id,worker]);
 assert.ok(frozenCommission,'original app booking creates commission when its reviewed pre-tax basis is known');
 assert.equal(Number(frozenCommission.base_before_discount_exact),Number(originalTerms.quote.subtotal_before_discount_exact),'commission uses the tax-reviewed pre-discount base, not the changed payable total');
 assert.equal(Number(frozenCommission.amount),Number((Number(originalTerms.quote.subtotal_before_discount_exact)*0.1).toFixed(2)),'employee commission uses the frozen HR rate on the original pre-discount base');
 assert.equal(frozenCommission.service_policy_snapshot,null,'employment commission rule remains independently auditable when no service override exists');
 assert.equal(Number(await scalar('select count(*) from private.cashier_service_earnings where order_id=$1',[returnBooking.order_id])),0,'commission is not earned until service completion');
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[material])),10,'recipe is not consumed at service start');
 const snapshot=await scalar('select to_jsonb(s) from private.service_material_recipe_snapshots s where order_id=$1',[returnBooking.order_id]);
 assert.equal(snapshot.configured,true);
 assert.equal(snapshot.lines[0].item_id,material);
 await identity(worker,'authenticated');
 await db.query('select public.prepare_service_work($1,$2,\'in_progress\',\'quality_check\',$3)',[qualityRequest,returnBooking.order_id,'Begin quality check']);
 await db.query('select public.place_service_work($1)',[qualityRequest]);
 await db.query('select public.ack_service_work_command($1)',[qualityRequest]);
 await db.query('select public.prepare_service_work($1,$2,\'quality_check\',\'completed\',$3)',[completeRequest,returnBooking.order_id,'Complete original customer booking service']);
 await db.query('select public.place_service_work($1)',[completeRequest]);
 const retry=await scalar('select public.place_service_work($1)',[completeRequest]);
 assert.equal(retry.status,'succeeded','same work command returns its durable receipt');
 await db.query('select public.ack_service_work_command($1)',[completeRequest]);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[material])),8,'service material is deducted once from the branch stock');
 assert.equal(Number(await scalar("select count(*) from public.business_inventory_movements where invoice_id=$1 and item_id=$2 and event_type='service_use'",[returnBooking.invoice_id,material])),1);
 assert.equal(Number(await scalar('select material_quantity from private.service_material_cost_assessments where order_id=$1',[returnBooking.order_id])),2);
 assert.equal(Number(await scalar('select unknown_cost_quantity from private.service_material_cost_assessments where order_id=$1',[returnBooking.order_id])),2,'unlayered opening stock remains unknown rather than confirmed profit');
 assert.equal(Number(await scalar('select known_cost_egp from private.service_material_cost_assessments where order_id=$1',[returnBooking.order_id])),0);
 assert.equal(await scalar('select status from public.bookings where id=$1',[returnBooking.booking_id]),'completed');
 assert.equal(Number(await scalar('select count(*) from public.business_invoices where order_id=$1',[returnBooking.order_id])),1,'completion keeps the original invoice');
 assert.equal(Number(await scalar('select count(*) from private.cashier_service_earnings where order_id=$1 and staff_id=$2',[returnBooking.order_id,worker])),1,'completed original booking creates one commission earning');
 assert.equal(Number(await scalar('select count(*) from private.cashier_service_commissions where order_id=$1 and staff_id=$2',[returnBooking.order_id,worker])),1,'replayed service work cannot duplicate the frozen commission');
 assert.equal(Number(await scalar('select count(*) from public.bookings where id=$1',[returnBooking.booking_id])),1,'completion keeps the original booking');
 await identity(worker,'authenticated');
 const ownActivity=await scalar("select public.hr_completed_service_activity(now()-interval '1 day',now()+interval '1 day',null)");
 assert.equal(ownActivity[0].invoice_id,originalInvoice,'employee earnings activity resolves the original booking invoice');
 assert.equal(Number(ownActivity[0].commission),Number(frozenCommission.amount));
 await identity(owner,'postgres');
 const payrollLines=await scalar("select private.cashier_payroll_commission_lines($1,now()-interval '1 day',now()+interval '1 day')",[worker]);
 const payrollBookingLine=payrollLines.find(x=>x.invoice_id===originalInvoice);
 assert.ok(payrollBookingLine,'closed-payroll preparation can present the original booking commission line');
 assert.equal(payrollBookingLine.model,'original_booking_pre_discount');
 assert.equal(payrollBookingLine.branch_id,branch);
 assert.ok((await scalar("select pg_get_functiondef('private.hr_execute(text,jsonb)'::regprocedure)")).includes("o.created_by<>'customer_booking'"),'legacy invoice total is excluded to prevent duplicate booking commission');
 await identity(owner,'authenticated');
 const ownerCommissionContext=await scalar('select public.get_owner_commission_payout_context($1,$2::date,$2::date)',[branch,businessDay]);
 const ownerCommission=ownerCommissionContext.commissions.find(x=>x.staff_id===worker);
 assert.ok(ownerCommission,'owner payout report includes original booking commissions');
 assert.equal(Number(ownerCommission.commission_earned),Number(frozenCommission.amount));
 const returnShift='00000000-0000-4000-8000-000000000452';
 const installmentRequest='00000000-0000-4000-8000-000000000453';
 const refundRequest='00000000-0000-4000-8000-000000000454';
 await identity(owner,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,0)',[returnShift,branch]);
 const invoiceTotal=Number(await scalar('select total from public.business_invoices where invoice_id=$1',[originalInvoice]));
 const installmentAmount=Number((invoiceTotal/2).toFixed(2));
 const installment=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',$4,$4,null,null,false,null)",[installmentRequest,returnShift,originalInvoice,installmentAmount]);
 assert.equal(installment.booking_invoice_reused,true,'booking installment stays on the original invoice');
 const refundAmount=Number((installmentAmount/4).toFixed(2));
 const refundQuote=await scalar("select public.preview_cashier_installment_refund($1,'cash',$2)",[originalInvoice,refundAmount]);
 assert.equal(refundQuote.booking_invoice_reused,true,'original booking refund quote resolves the same invoice');
 const returned=await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'cash',$4,'Synthetic partial booking collection return',$5,false)",[refundRequest,returnShift,originalInvoice,refundAmount,refundQuote.quote_hash]);
 assert.equal(returned.booking_invoice_reused,true);
 assert.equal(returned.stock_reversed,false,'a financial return does not pretend consumed service materials were restored');
 assert.deepEqual(await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'cash',$4,'Synthetic partial booking collection return',$5,false)",[refundRequest,returnShift,originalInvoice,refundAmount,refundQuote.quote_hash]),returned,'refund retry returns the exact durable result');
 const returnShiftTotals=await scalar('select public.cashier_shift_totals($1)',[returnShift]);
 assert.equal(Number(returnShiftTotals.cash_payments_net),installmentAmount-refundAmount,'cash drawer net subtracts the installment return');
 await identity(owner,'postgres');
 const expectedReversal=Number((Number(frozenCommission.amount)*refundAmount/invoiceTotal).toFixed(2));
 assert.equal(Number(await scalar('select sum(amount) from private.customer_booking_commission_reversals where invoice_id=$1',[originalInvoice])),expectedReversal,'partial cash return appends a proportionate commission reversal');
 assert.equal(Number(await scalar('select count(*) from private.customer_booking_commission_reversals where payment_id=$1',[refundRequest])),1,'refund retries do not duplicate commission reversals');
 const netCommission=Number((Number(frozenCommission.amount)-expectedReversal).toFixed(2));
 await identity(owner,'authenticated');
 const netPayoutContext=await scalar('select public.get_owner_commission_payout_context($1,$2::date,$2::date)',[branch,businessDay]);
 const netOwnerCommission=netPayoutContext.commissions.find(x=>x.staff_id===worker);
 assert.equal(Number(netOwnerCommission.commission_gross),Number(frozenCommission.amount));
 assert.equal(Number(netOwnerCommission.commission_reversed),expectedReversal);
 assert.equal(Number(netOwnerCommission.commission_earned),netCommission);
 await identity(owner,'postgres');
 const netPayrollLines=await scalar("select private.cashier_payroll_commission_lines($1,now()-interval '1 day',now()+interval '1 day')",[worker]);
 assert.equal(Number(netPayrollLines.find(x=>x.invoice_id===originalInvoice).commission),netCommission,'employee commission view is net of the original booking return');
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[material])),8,'refund does not double-restock materials consumed by completed service');
 await identity(owner,'authenticated');
 const after=await scalar('select public.get_owner_inventory_cost_context($1,$2::date,$2::date)',[branch,businessDay]);
 assert.equal(Number(after.service_work_units_completed),Number(before.service_work_units_completed)+1,'owner coverage includes the completed app booking service');
 assert.equal(Number(after.service_material_unknown_cost_units),Number(before.service_material_unknown_cost_units)+2);
 await identity('','postgres');
 assert.equal(await scalar("select has_function_privilege('authenticated','private.consume_customer_booking_material(uuid,uuid)','execute')"),false,'authenticated cannot invoke the internal material consumer directly');
 assert.equal(await scalar("select has_function_privilege('anon','private.consume_customer_booking_material(uuid,uuid)','execute')"),false,'anon cannot invoke the internal material consumer');
 await db.query('delete from public.staff_branch_access where user_id=$1 and branch_id=$2',[worker,branch]);
 // Keep the synthetic service lifecycle isolated from all following fixtures.
 await db.exec('rollback');
 await identity(owner,'postgres');
});
await test('cannot book another customer vehicle',async()=>{
 await identity(bob,'authenticated');
 await assert.rejects(()=>db.query('select public.place_customer_service_booking($1,$2,default_branch_id(),$3,current_date+2,\'10:00\'::time,$4,null)',[bookingRequest,service,vehicle,150]),/Vehicle ownership required/);
 await identity(alice,'authenticated');
});
await test('coupon preview calculates server total',async()=>{
 const value=await scalar('select preview_customer_coupon($1,$2::jsonb)',['LOCAL10',JSON.stringify(cart)]);
 assert.equal(value.total_after_discount,180);
});
let placed;
await test('checkout atomically reserves stock and coupon',async()=>{
 [placed]=await rows('select * from place_customer_product_order($1::jsonb,$2,null,$3)',[JSON.stringify(cart),request,'LOCAL10']);
 assert.equal(Number(placed.total),180);
});
await test('checkout retry returns same order',async()=>{
 const [retry]=await rows('select * from place_customer_product_order($1::jsonb,$2,null,$3)',[JSON.stringify(cart),request,'LOCAL10']);
 assert.equal(retry.order_id,placed.order_id);
 assert.equal(Number(retry.total),180);
});
await test('another customer cannot read order or invoice',async()=>{
 await identity(bob,'authenticated');
 assert.equal(await scalar('select count(*) from business_orders'),0);
 assert.equal(await scalar('select count(*) from business_order_items'),0);
 assert.equal(await scalar('select count(*) from business_invoices'),0);
});
await test('customers cannot change work status',async()=> {
 assert.equal((await rows("update business_orders set status='delivered' where order_id=$1 returning order_id",[placed.order_id])).length,0);
});
await identity('', 'postgres');
await test('stock changed exactly once',async()=>assert.equal(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product]),8));
await test('cancellation restores stock once',async()=>{
 await db.query("update business_orders set status='cancelled' where order_id=$1",[placed.order_id]);
 await db.query("update business_orders set status='cancelled' where order_id=$1",[placed.order_id]);
 assert.equal(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product]),10);
});
const durableStoreRequest='00000000-0000-4000-8000-000000000032';
const durableStorePayload={
 checkout_kind:'customer_store',_rpc_name:'place_product_order_with_payment',
 p_items:[{item_id:product,quantity:1}],p_request_id:durableStoreRequest,
 p_customer_note:'Recover after app restart',p_coupon_code:null,p_preference:'card_terminal',
};
await identity(alice,'authenticated');
await test('customer store order draft survives restart and resolves once',async()=>{
 const prepared=await scalar('select prepare_checkout_retry($1,$2::jsonb)',[durableStoreRequest,JSON.stringify(durableStorePayload)]);
 assert.equal(prepared.state,'open');
 const saved=await scalar('select get_checkout_retry(null)');
 assert.deepEqual(saved.payload,durableStorePayload,'Server draft must restore exact RPC and payload');
 await assert.rejects(()=>db.query('select prepare_checkout_retry($1,$2::jsonb)',[durableStoreRequest,JSON.stringify({...durableStorePayload,p_customer_note:'Changed after restart'})]),/payload mismatch/);
 const placed=await scalar('select place_product_order_with_payment($1::jsonb,$2,$3,$4,$5)',[
   JSON.stringify(durableStorePayload.p_items),durableStoreRequest,
   durableStorePayload.p_customer_note,durableStorePayload.p_coupon_code,
   durableStorePayload.p_preference]);
 assert.equal(placed.payment_preference,'card_terminal');
 assert.equal(placed.payment_status,'awaiting_terminal_payment');
 const resolved=await scalar('select get_checkout_retry(null)');
 assert.equal(resolved.state,'succeeded');assert.equal(resolved.request_id,durableStoreRequest);
 assert.equal(Number(resolved.order.total),100);
 assert.equal(resolved.order.payment_preference,'card_terminal');
 assert.equal(resolved.order.payment_status,'awaiting_terminal_payment');
 assert.equal(resolved.order.sale_recorded,undefined,'a terminal choice is never a recorded payment');
 await assert.rejects(()=>db.query('select preference from private.customer_order_payment_preferences where request_id=$1',[durableStoreRequest]),/permission denied/);
 await identity(bob,'authenticated');
 await assert.rejects(()=>scalar('select get_checkout_retry($1)',[durableStoreRequest]),/Checkout access denied/);
 await identity(alice,'authenticated');
 const retry=await scalar('select place_product_order_with_payment($1::jsonb,$2,$3,$4,$5)',[
   JSON.stringify(durableStorePayload.p_items),durableStoreRequest,
   durableStorePayload.p_customer_note,durableStorePayload.p_coupon_code,
   durableStorePayload.p_preference]);
 assert.equal(retry.order_id,resolved.order.order_id,'Exact retry must return the saved order');
 assert.equal(await scalar("select acknowledge_checkout_retry($1)->>'acknowledged'",[durableStoreRequest]),'true');
 assert.equal((await scalar('select get_checkout_retry(null)')).state,'absent');
 assert.equal(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product]),9);
 await identity('','postgres');
 await db.query("update business_orders set status='cancelled' where customer_request_id=$1",[durableStoreRequest]);
 assert.equal(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product]),10);
});
await test('private documents not readable by customer',async()=>{
 await db.exec("insert into business_documents(category,title,original_filename,mime_type,storage_path) values('Tax / VAT','Local tax','local.pdf','application/pdf','local/local.pdf')");
 await identity(alice,'authenticated');
 assert.equal(await scalar('select count(*) from business_documents'),0);
});
await test('private documents readable by owner',async()=>{
 await identity(owner,'authenticated');
 assert.equal(await scalar('select count(*) from business_documents'),1);
});
await test('customer cannot invoke service loyalty',async()=>{
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select * from finalize_service_loyalty($1,$2,$3)',[alice,placed.order_id,'x']),/permission denied/);
});
await identity('','postgres');
await test('no legacy reward is seeded; visit earning and refund remain idempotent',async()=>{
 const startingPoints=Number(await scalar('select coalesce(sum(points),0) from business_loyalty_transactions where customer_id=$1',[alice]));
 let fourth;
 for(let i=1;i<=4;i++){
  const id=await scalar("insert into business_orders(order_number,customer_id,service_name,status) values($1,$2,'Wash','completed') returning order_id",['WASH-'+i,alice]);
  await db.query("insert into business_invoices(invoice_id,order_id,service_name,total) values($1,$2,'Wash',150)",['INV-'+i,id]);
  const [result]=await rows('select * from finalize_service_loyalty($1,$2,$3)',[alice,id,'INV-'+i]);
  assert.equal(result.reward_applied,false);
  assert.equal(Number(result.points_balance),startingPoints);
  const [retry]=await rows('select * from finalize_service_loyalty($1,$2,$3)',[alice,id,'INV-'+i]);
  assert.equal(retry.reward_applied,false);
  if(i===4) fourth=id;
 }
 assert.equal(Number(await scalar("select total from business_invoices where invoice_id='INV-4'")),150);
 assert.equal(Number(await scalar('select coalesce(sum(points),0) from business_loyalty_transactions where customer_id=$1',[alice])),startingPoints);
 await db.exec("update business_invoices set status='refunded' where invoice_id='INV-4'");
 await rows('select * from reverse_service_loyalty($1,$2,$3)',[alice,fourth,'INV-4']);
 await rows('select * from reverse_service_loyalty($1,$2,$3)',[alice,fourth,'INV-4']);
 assert.equal(Number(await scalar('select coalesce(sum(points),0) from business_loyalty_transactions where customer_id=$1',[alice])),startingPoints);
});
await test('cancelled orders cannot be reopened or stock reserved twice',async()=>{
 await assert.rejects(()=>db.query("update business_orders set status='received' where order_id=$1",[placed.order_id]),/Invalid order status transition/);
});
await test('retry with a different cart is rejected',async()=>{
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select * from place_customer_product_order($1::jsonb,$2,null,$3)',[JSON.stringify([{item_id:product,quantity:1}]),request,'LOCAL10']),/different cart/);
 await identity('','postgres');
});
await test('assigned employee cannot skip work stages or start before appointment day',async()=>{
 await identity(owner,'postgres');
 const branch=await scalar('select default_branch_id()');
 const nextServiceDay=await scalar('select private.fleet_current_business_day($1)+1',[branch]);
 await db.query(`insert into public.business_branch_hours(branch_id,weekday,is_open,opens_at,closes_at)
   select $1,d,true,'00:00','24:00' from generate_series(0,6) d
   on conflict(branch_id,weekday) do update set is_open=true,opens_at='00:00',closes_at='24:00'`,[branch]);
 // Keep this a real next-day appointment, but avoid a wall-clock-dependent
 // opening-hours failure masking the service-day guard under test.
 await db.query("update bookings set booking_date=$1::date,booking_time='12:00'::time",[nextServiceDay]);
 await db.exec("update bookings set assigned_workers='[\"Technician\"]'::jsonb, status='confirmed'");
 await identity(employee,'authenticated');
 assert.equal(await scalar('select count(*) from bookings'),1);
 await assert.rejects(()=>db.exec("update bookings set status='completed'"),/Invalid booking status transition/);
 await assert.rejects(()=>db.exec("update bookings set status='in_progress'"),/service day|appointment|management review/i);
 await identity('','postgres');
});
await test('ad consent required and frequency enforced',async()=>{
 await db.query("insert into business_product_ads(item_id,title,description,starts_at,frequency_days) values($1,'Local ad','Test description',now()-interval '1 day',7)",[product]);
 await identity(alice,'authenticated');
 assert.equal((await rows('select * from claim_customer_product_ad()')).length,0);
 await db.query('insert into customer_marketing_preferences(customer_id,marketing_in_app_enabled) values($1,true)',[alice]);
 assert.equal((await rows('select * from claim_customer_product_ad()')).length,1);
 assert.equal((await rows('select * from claim_customer_product_ad()')).length,0);
});
await identity('','postgres');
await test('expiry alert claim is not repeated while sending',async()=>{
 await db.exec('update business_documents set expires_at=current_date+7');
 const alerts=await rows('select * from claim_due_business_document_alerts()');
 assert.ok(alerts.length>0);
 assert.equal((await rows('select * from claim_due_business_document_alerts()')).length,0);
 for(const alert of alerts) await db.query('select finish_business_document_alert($1,true)',[alert.alert_id]);
 assert.equal((await rows('select * from claim_due_business_document_alerts()')).length,0);
});
await test('owner campaigns canonicalize branch-local schedule independent of device timezone',async()=>{
 const branch=await scalar('select default_branch_id()');
 const local='2030-04-05 12:30:00';
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_campaign_schedule_clock(uuid,timestamptz)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.get_owner_campaign_schedule_clock(uuid,timestamptz)','execute')"),true);
 assert.equal(await scalar("select provolatile='v' from pg_proc where oid='public.get_owner_campaign_schedule_clock(uuid,timestamptz)'::regprocedure"),true);
 const created=await db.query(`insert into public.marketing_campaigns(title,body,target_segment,scheduled_local,scheduled_at,next_scheduled_at,status,created_by)
   values('Local clock QA','Local-only schedule',jsonb_build_object('type','branch','branch_id',$1::text),$2::timestamp,'2040-01-01T00:00:00Z','2040-01-01T00:00:00Z','scheduled',$3)
   returning campaign_id,scheduled_at,next_scheduled_at,to_char(scheduled_local,'YYYY-MM-DD HH24:MI:SS') scheduled_local,time_zone`,[branch,local,owner]);
 const row=created.rows[0];
 assert.equal(row.time_zone,'Africa/Cairo');
 assert.equal(row.scheduled_local,local);
 assert.equal(await scalar("select to_char($1::timestamptz at time zone 'UTC','YYYY-MM-DD HH24:MI:SS')",[row.scheduled_at]),'2030-04-05 10:30:00');
 assert.equal(+new Date(row.next_scheduled_at),+new Date(row.scheduled_at));
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_campaign_schedule_clock($1,null)',[branch]),/Owner access required/);
 await identity(owner,'authenticated');
 const clock=await scalar('select public.get_owner_campaign_schedule_clock($1,$2)',[branch,row.scheduled_at]);
 assert.equal(clock.branch_id,branch);
 assert.equal(clock.time_zone,'Africa/Cairo');
 assert.equal(clock.local_scheduled,'2030-04-05 12:30:00');
});
await test('campaign server gate rejects immediate dispatch and enforces the minimum on edits',async()=>{
 const branch=await scalar('select default_branch_id()');
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query(`insert into public.marketing_campaigns(title,body,target_segment,scheduled_local,scheduled_at,next_scheduled_at,status,created_by)
   values('Immediate blocked','Local only',jsonb_build_object('type','branch','branch_id',$1::text),(statement_timestamp()+interval '1 minute') at time zone 'Africa/Cairo',statement_timestamp()+interval '1 minute',statement_timestamp()+interval '1 minute','scheduled',$2)`,[branch,owner]),/at least five minutes/);
 const [row]=await rows(`insert into public.marketing_campaigns(title,body,target_segment,scheduled_local,scheduled_at,next_scheduled_at,status,created_by)
   values('Future scheduled','Local only',jsonb_build_object('type','branch','branch_id',$1::text),(statement_timestamp()+interval '10 minutes') at time zone 'Africa/Cairo',statement_timestamp()+interval '10 minutes',statement_timestamp()+interval '10 minutes','scheduled',$2) returning campaign_id,scheduled_at`,[branch,owner]);
 await db.query("update public.marketing_campaigns set scheduled_local=(statement_timestamp()+interval '20 minutes') at time zone 'Africa/Cairo' where campaign_id=$1",[row.campaign_id]);
 const futureSchedule=await scalar('select scheduled_at from public.marketing_campaigns where campaign_id=$1',[row.campaign_id]);
 await assert.rejects(()=>db.query("update public.marketing_campaigns set scheduled_local=(statement_timestamp()+interval '1 minute') at time zone 'Africa/Cairo' where campaign_id=$1",[row.campaign_id]),/at least five minutes/);
 assert.equal(+new Date(await scalar('select scheduled_at from public.marketing_campaigns where campaign_id=$1',[row.campaign_id])),+new Date(futureSchedule));
 await db.query('delete from public.marketing_campaigns where campaign_id=$1',[row.campaign_id]);
 await identity('','postgres');
});
await test('campaign retry is owner-only, future-scheduled and limited to confirmed transient failures',async()=>{
 const token=await scalar("insert into public.push_device_tokens(user_id,audience,device_token,platform,locale) values($1,'customer','local-marketing-retry-token','web','en') returning token_id",[alice]);
 const campaign=await scalar(`insert into public.marketing_campaigns(title,body,scheduled_at,next_scheduled_at,status,recurrence,created_by)
   values('Local retry QA','No delivery',now()-interval '1 hour',now()-interval '1 hour','failed','once',$1) returning campaign_id`,[owner]);
 const run=await scalar(`insert into public.marketing_campaign_runs(campaign_id,scheduled_for,status,started_at,finished_at,recipient_count,accepted_count,failed_count,in_app_count)
   values($1,now()-interval '1 hour','failed',now()-interval '1 hour',now(),1,0,1,0) returning run_id`,[campaign]);
 const recipient=await scalar(`insert into public.marketing_campaign_recipients(run_id,campaign_id,customer_id,status,device_count,accepted_device_count,failed_device_count)
   values($1,$2,$3,'failed',1,0,1) returning recipient_id`,[run,campaign,alice]);
 await db.query("insert into public.marketing_campaign_delivery_attempts(recipient_id,token_id,status,error_message) values($1,$2,'failed','UNAVAILABLE')",[recipient,token]);
 assert.equal(await scalar("select has_function_privilege('anon','public.owner_retry_failed_marketing_campaign(uuid,timestamp without time zone)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.owner_retry_failed_marketing_campaign(uuid,timestamp without time zone)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','private.owner_retry_failed_marketing_campaign(uuid,timestamp without time zone)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_retry_failed_marketing_campaign(uuid,timestamp without time zone)','execute')"),true);
 assert.equal(await scalar("select prosecdef from pg_proc where oid='public.owner_retry_failed_marketing_campaign(uuid,timestamp without time zone)'::regprocedure"),false);
 assert.equal(await scalar("select prosecdef from pg_proc where oid='private.owner_retry_failed_marketing_campaign(uuid,timestamp without time zone)'::regprocedure"),true);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query("select public.owner_retry_failed_marketing_campaign($1,(statement_timestamp()+interval '10 minutes') at time zone 'Africa/Cairo')",[campaign]),/Owner access required/);
 await identity(owner,'authenticated');
 const result=await scalar("select public.owner_retry_failed_marketing_campaign($1,(statement_timestamp()+interval '10 minutes') at time zone 'Africa/Cairo')",[campaign]);
 assert.equal(result.status,'scheduled');
 assert.equal(result.source_run_id,run);
 assert.ok(new Date(result.scheduled_at).getTime()>Date.now()+5*60*1000-2000);
 const queuedSchedule=await scalar('select next_scheduled_at from public.marketing_campaigns where campaign_id=$1',[campaign]);
 assert.equal(new Date(queuedSchedule).getTime(),new Date(result.scheduled_at).getTime(),'retry must update the schedule consumed by the durable queue');
 await identity('','postgres');
 assert.equal(await scalar('select count(*) from private.marketing_campaign_retry_audit where campaign_id=$1 and source_run_id=$2',[campaign,run]),1);
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query("select public.owner_retry_failed_marketing_campaign($1,(statement_timestamp()+interval '10 minutes') at time zone 'Africa/Cairo')",[campaign]),/Only failed one-time campaigns can be retried/);
 await identity('','postgres');
 const unsafeCampaign=await scalar(`insert into public.marketing_campaigns(title,body,scheduled_at,next_scheduled_at,status,recurrence,created_by)
   values('Uncertain retry blocked','No delivery',now()-interval '1 hour',now()-interval '1 hour','failed','once',$1) returning campaign_id`,[owner]);
 const unsafeRun=await scalar(`insert into public.marketing_campaign_runs(campaign_id,scheduled_for,status,started_at,finished_at,recipient_count,accepted_count,failed_count,in_app_count)
   values($1,now()-interval '1 hour','failed',now()-interval '1 hour',now(),1,0,1,0) returning run_id`,[unsafeCampaign]);
 const unsafeRecipient=await scalar(`insert into public.marketing_campaign_recipients(run_id,campaign_id,customer_id,status,device_count,accepted_device_count,failed_device_count)
   values($1,$2,$3,'failed',1,0,1) returning recipient_id`,[unsafeRun,unsafeCampaign,bob]);
 await db.query("insert into public.marketing_campaign_delivery_attempts(recipient_id,token_id,status,error_message) values($1,$2,'failed','FCM_NETWORK_ERROR')",[unsafeRecipient,token]);
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query("select public.owner_retry_failed_marketing_campaign($1,(statement_timestamp()+interval '10 minutes') at time zone 'Africa/Cairo')",[unsafeCampaign]),/confirmed retryable provider rejection/);
 await identity('','postgres');
 await db.query('delete from private.marketing_campaign_retry_audit where campaign_id=any($1::uuid[])',[[campaign,unsafeCampaign]]);
 await db.query('delete from public.marketing_campaign_delivery_attempts where recipient_id=any($1::uuid[])',[[recipient,unsafeRecipient]]);
 await db.query('delete from public.marketing_campaign_recipients where campaign_id=any($1::uuid[])',[[campaign,unsafeCampaign]]);
 await db.query('delete from public.marketing_campaign_runs where campaign_id=any($1::uuid[])',[[campaign,unsafeCampaign]]);
 await db.query('delete from public.marketing_campaigns where campaign_id=any($1::uuid[])',[[campaign,unsafeCampaign]]);
 await db.query('delete from public.push_device_tokens where token_id=$1',[token]);
});
await test('campaign audience preview returns only owner-scoped aggregate consent counts',async()=>{
 assert.equal(await scalar("select has_function_privilege('anon','public.owner_marketing_audience_preview(jsonb)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.owner_marketing_audience_preview(jsonb)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_marketing_audience_preview(jsonb)','execute')"),true);
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.owner_marketing_audience_preview(jsonb)'::regprocedure"),true);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query("select public.owner_marketing_audience_preview('{\"type\":\"all\"}'::jsonb)"),/Owner access required/);
 await assert.rejects(()=>db.query("select private.owner_marketing_audience_preview('{\"type\":\"all\"}'::jsonb)"),/Owner access required/);
 await identity(owner,'authenticated');
 const all=await scalar("select public.owner_marketing_audience_preview('{\"type\":\"all\"}'::jsonb)");
 assert.equal(all.scope,'aggregate_only');assert.equal(all.delivery_confirmed,false);
 assert.ok(Number(all.consented_customer_count)>=1);
 assert.equal(all.consented_customer_count,all.segment_customer_count);
 assert.equal(JSON.stringify(all).includes(alice),false,'audience preview must not expose customer identities');
 const selected=await scalar("select public.owner_marketing_audience_preview(jsonb_build_object('type','selected','customer_ids',jsonb_build_array($1::text)))",[alice]);
 assert.equal(selected.segment_customer_count,1);
 const branch=await scalar('select default_branch_id()');
 for(const segment of [
  {type:'new_customers',days:30},
  {type:'inactive',days:45},
  {type:'loyalty_near_reward',points_before_reward:2},
  {type:'branch',branch_id:branch},
 ]){
  const preview=await scalar('select public.owner_marketing_audience_preview($1::jsonb)',[JSON.stringify(segment)]);
  assert.equal(preview.scope,'aggregate_only');
  assert.ok(Number.isInteger(Number(preview.segment_customer_count)));
  assert.ok(preview.segment_customer_count<=preview.consented_customer_count);
 }
 await assert.rejects(()=>db.query("select public.owner_marketing_audience_preview('{\"type\":\"unknown\"}'::jsonb)"),/Unsupported campaign segment/);
 await identity('','anon');
 await assert.rejects(()=>db.query("select public.owner_marketing_audience_preview('{\"type\":\"all\"}'::jsonb)"),/permission denied/);
 await identity('','postgres');
});
await test('owner campaign metrics are aggregate-only and keep revenue unavailable without a linked coupon',async()=>{
 await identity('','postgres');
 const campaign=await scalar(`insert into public.marketing_campaigns(title,body,scheduled_at,next_scheduled_at,status,created_by)
   values('Metrics QA only','No delivery',clock_timestamp(),clock_timestamp(),'sent',$1) returning campaign_id`,[owner]);
 const run=await scalar(`insert into public.marketing_campaign_runs(campaign_id,scheduled_for,status,started_at,finished_at,recipient_count,accepted_count,failed_count,in_app_count)
   values($1,clock_timestamp(),'sent',clock_timestamp(),clock_timestamp(),2,1,1,2) returning run_id`,[campaign]);
 const recipients=await rows(`insert into public.marketing_campaign_recipients(run_id,campaign_id,customer_id,status,opened_at)
   values($1,$2,$3,'opened',clock_timestamp()),($1,$2,$4,'failed',null) returning recipient_id,customer_id`,[run,campaign,alice,bob]);
 const tokens=[];
 for(const [user,device] of [[alice,'metrics-accepted'],[alice,'metrics-transient'],[bob,'metrics-unregistered'],[bob,'metrics-uncertain'],[bob,'metrics-other']])
   tokens.push(await scalar("insert into public.push_device_tokens(user_id,audience,device_token,platform,locale) values($1,'customer',$2,'web','en') returning token_id",[user,device]));
 await db.query(`insert into public.marketing_campaign_delivery_attempts(recipient_id,token_id,status,error_message,provider_message_id)
   values($1,$2,'accepted',null,'private-provider-id'),($1,$3,'failed','UNAVAILABLE',null),($4,$5,'failed','UNREGISTERED',null),($4,$6,'failed','FCM_NETWORK_ERROR',null),($4,$7,'failed','INVALID_ARGUMENT',null)`,
   [recipients[0].recipient_id,tokens[0],tokens[1],recipients[1].recipient_id,tokens[2],tokens[3],tokens[4]]);
 assert.equal(await scalar("select has_function_privilege('anon','public.owner_marketing_campaign_metrics(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.owner_marketing_campaign_metrics(uuid)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','private.owner_marketing_campaign_metrics(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_marketing_campaign_metrics(uuid)','execute')"),true);
 assert.equal(await scalar("select prosecdef from pg_proc where oid='public.owner_marketing_campaign_metrics(uuid)'::regprocedure"),false);
 assert.equal(await scalar("select prosecdef from pg_proc where oid='private.owner_marketing_campaign_metrics(uuid)'::regprocedure"),true);
 for(const table of ['marketing_campaign_runs','marketing_campaign_recipients','marketing_campaign_delivery_attempts','marketing_campaign_events']) {
   assert.equal(await scalar('select has_table_privilege(\'authenticated\',$1,\'select\')',[`public.${table}`]),false,`${table} should not expose direct client rows`);
 }
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select public.owner_marketing_campaign_metrics($1)',[campaign]),/Owner access required/);
 await identity(owner,'authenticated');
 const result=await scalar('select public.owner_marketing_campaign_metrics($1)',[campaign]);
 assert.equal(result.scope,'aggregate_only');
 assert.equal(result.coupon_attribution_available,false);
 assert.equal(result.sale_revenue_attribution_available,false);
 assert.equal(result.attributed_coupon_order_count,null);
 assert.equal(result.runs.length,1);
 assert.equal(result.runs[0].run_id,run);
 assert.equal(result.runs[0].recipient_count,2);
 assert.equal(result.runs[0].opened_count,1);
 assert.equal(result.runs[0].open_rate_percent,50.0);
 assert.equal(result.runs[0].delivery_attempt_count,5);
 assert.equal(result.runs[0].transient_failure_attempts,1);
 assert.equal(result.runs[0].uncertain_failure_attempts,1);
 assert.equal(result.runs[0].unregistered_device_failures,1);
 assert.equal(result.runs[0].other_failure_attempts,1);
 assert.equal(JSON.stringify(result).includes(alice),false,'metrics must not reveal customer IDs');
 assert.equal(JSON.stringify(result).includes(bob),false,'metrics must not reveal customer IDs');
 assert.equal(JSON.stringify(result).includes('recipient_id'),false,'metrics must not reveal recipient records');
 assert.equal(JSON.stringify(result).includes('provider_message_id'),false,'metrics must not reveal provider message IDs');
 assert.equal(JSON.stringify(result).includes('metrics-'),false,'metrics must not reveal device tokens');
 assert.equal(JSON.stringify(result).includes('UNAVAILABLE'),false,'metrics must return categories, not raw provider errors');
 await assert.rejects(()=>db.query('select public.owner_marketing_campaign_metrics(gen_random_uuid())'),/Campaign not found/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.owner_marketing_campaign_metrics($1)',[campaign]),/permission denied/);
 await identity('','postgres');
 await db.query('delete from public.marketing_campaign_runs where campaign_id=$1',[campaign]);
 await db.query('delete from public.marketing_campaigns where campaign_id=$1',[campaign]);
 await db.query('delete from public.push_device_tokens where token_id=any($1::uuid[])',[tokens]);
});
await test('campaign coupon attribution counts only same-branch recipients and applies once',async()=>{
 await identity('','postgres');
 const branch=await scalar('select default_branch_id()');
 const coupon=await scalar("select coupon_id from public.business_coupons where code='LOCAL10'");
 const campaign=await scalar(`insert into public.marketing_campaigns(title,body,target_segment,coupon_id,scheduled_at,next_scheduled_at,status,created_by)
   values('Coupon attribution QA','No delivery',jsonb_build_object('type','branch','branch_id',$1::text),$2,'2040-04-05T10:00:00Z','2040-04-05T10:00:00Z','sent',$3) returning campaign_id`,[branch,coupon,owner]);
 const run=await scalar(`insert into public.marketing_campaign_runs(campaign_id,scheduled_for,status,recipient_count,accepted_count,failed_count,in_app_count)
   values($1,'2040-04-05T10:00:00Z','sent',2,1,1,2) returning run_id`,[campaign]);
 const laterRun=await scalar(`insert into public.marketing_campaign_runs(campaign_id,scheduled_for,status,recipient_count,accepted_count,failed_count,in_app_count)
   values($1,'2040-04-05T10:05:00Z','sent',2,1,1,2) returning run_id`,[campaign]);
 await db.query(`insert into public.marketing_campaign_recipients(run_id,campaign_id,customer_id,status)
   values($1,$2,$3,'opened'),($1,$2,$4,'failed'),($5,$2,$3,'opened'),($5,$2,$4,'failed')`,[run,campaign,alice,bob,laterRun]);
 const attributedOrder='00000000-0000-4000-8000-000000000901';
 const failedRecipientOrder='00000000-0000-4000-8000-000000000902';
 await db.query(`insert into public.business_orders(order_id,order_number,customer_id,service_name,branch_id,created_by,coupon_id,coupon_code,coupon_discount)
   values($1,'QA-ATTR-1',$2,'QA coupon order',$3,$4,$5,'LOCAL10',10),($6,'QA-ATTR-2',$7,'QA failed recipient order',$3,$4,$5,'LOCAL10',10)`,[attributedOrder,alice,branch,owner,coupon,failedRecipientOrder,bob]);
 await db.query(`insert into public.business_coupon_redemptions(coupon_id,customer_id,order_id,request_id,subtotal,eligible_subtotal,discount_amount,created_at)
   values($1,$2,$3,'00000000-0000-4000-8000-000000000903',100,100,10,'2040-04-05T10:10:00Z'),
         ($1,$4,$5,'00000000-0000-4000-8000-000000000904',100,100,10,'2040-04-05T10:10:00Z')`,[coupon,alice,attributedOrder,bob,failedRecipientOrder]);
 await assert.rejects(()=>db.query(`insert into public.marketing_campaigns(title,body,target_segment,coupon_id,scheduled_at,next_scheduled_at,created_by)
   values('Wrong audience','No delivery','{"type":"all"}'::jsonb,$1,now(),now(),$2)`,[coupon,owner]),/single-branch campaign/);
 await assert.rejects(()=>db.query(`insert into public.marketing_campaigns(title,body,target_segment,coupon_id,scheduled_at,next_scheduled_at,created_by)
   values('Wrong branch','No delivery',jsonb_build_object('type','branch','branch_id','00000000-0000-4000-8000-000000000999'),$1,now(),now(),$2)`,[coupon,owner]),/belong to the targeted branch/);
 await identity(owner,'authenticated');
 const metrics=await scalar('select public.owner_marketing_campaign_metrics($1)',[campaign]);
 assert.equal(metrics.coupon_attribution_available,true);
 assert.equal(metrics.sale_revenue_attribution_available,false);
 assert.equal(metrics.attributed_coupon_order_count,1);
 assert.equal(Number(metrics.attributed_coupon_discount_amount),10);
 assert.equal(metrics.runs.length,2);
 assert.equal(metrics.runs[0].coupon_redemption_order_count,0);
 assert.equal(Number(metrics.runs[0].coupon_discount_amount),0);
 assert.equal(metrics.runs[1].run_id,laterRun);
 assert.equal(metrics.runs[1].coupon_redemption_order_count,1);
 assert.equal(Number(metrics.runs[1].coupon_discount_amount),10);
 assert.equal(JSON.stringify(metrics).includes(alice),false);
 await identity('','postgres');
 await db.query('delete from public.marketing_campaign_runs where campaign_id=$1',[campaign]);
 await db.query('delete from public.marketing_campaigns where campaign_id=$1',[campaign]);
 await db.query('delete from public.business_orders where order_id=any($1::uuid[])',[[attributedOrder,failedRecipientOrder]]);
});
await test('owner AI campaign outcomes include bounded linked-coupon use without causal claims',async()=>{
 await identity('','postgres');
 const branch=await scalar('select default_branch_id()');
 const coupon=await scalar("select coupon_id from public.business_coupons where code='LOCAL10'");
 const campaign=await scalar(`insert into public.marketing_campaigns(title,body,target_segment,coupon_id,scheduled_at,next_scheduled_at,status,created_by)
   values('Branch metrics QA','No send',jsonb_build_object('type','branch','branch_id',$1::text),$3,'2040-04-05T10:00:00Z','2040-04-05T10:00:00Z','sent',$2) returning campaign_id`,[branch,owner,coupon]);
 const globalCampaign=await scalar(`insert into public.marketing_campaigns(title,body,target_segment,scheduled_at,next_scheduled_at,status,created_by)
   values('Global metrics QA','No send','{"type":"all"}'::jsonb,'2040-04-05T10:00:00Z','2040-04-05T10:00:00Z','sent',$1) returning campaign_id`,[owner]);
 const run=await scalar(`insert into public.marketing_campaign_runs(campaign_id,scheduled_for,status,recipient_count,accepted_count,failed_count,in_app_count)
   values($1,'2040-04-05T10:00:00Z','sent',2,1,1,2) returning run_id`,[campaign]);
 await rows(`insert into public.marketing_campaign_recipients(run_id,campaign_id,customer_id,status,opened_at)
   values($1,$2,$3,'opened',clock_timestamp()),($1,$2,$4,'failed',null) returning recipient_id,customer_id`,[run,campaign,alice,bob]);
 await db.query(`insert into public.push_device_tokens(user_id,audience,device_token,platform,locale)
   values($1,'customer','qa-ai-device-1','ios','en'),($1,'customer','qa-ai-device-2','android','en'),($2,'customer','qa-ai-device-3','ios','en')`,[alice,bob]);
 const deviceRows=await rows(`select t.token_id,r.recipient_id
   from public.push_device_tokens t
   join public.marketing_campaign_recipients r on r.customer_id=t.user_id and r.run_id=$1
   where t.device_token in ('qa-ai-device-1','qa-ai-device-2','qa-ai-device-3') order by t.device_token`,[run]);
 await db.query(`insert into public.marketing_campaign_delivery_attempts(recipient_id,token_id,status,error_message)
   values($1,$2,'accepted',null),($1,$3,'failed','UNAVAILABLE'),($1,$4,'failed','FCM_NETWORK_ERROR'),($5,$6,'failed','UNREGISTERED')`,
   [deviceRows[0].recipient_id,deviceRows[0].token_id,deviceRows[1].token_id,deviceRows[2].token_id,deviceRows[2].recipient_id,deviceRows[2].token_id]);
 const order='00000000-0000-4000-8000-000000000905';
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,branch_id,created_by,coupon_id,coupon_code,coupon_discount) values($1,'QA-AI-ATTR',$2,'QA AI coupon order',$3,$4,$5,'LOCAL10',10)",[order,alice,branch,owner,coupon]);
 await db.query("insert into public.business_coupon_redemptions(coupon_id,customer_id,order_id,request_id,subtotal,eligible_subtotal,discount_amount,created_at) values($1,$2,$3,'00000000-0000-4000-8000-000000000906',100,100,10,'2040-04-05T10:10:00Z')",[coupon,alice,order]);
 await db.query(`insert into public.marketing_campaign_runs(campaign_id,scheduled_for,status,recipient_count,accepted_count,failed_count,in_app_count)
   values($1,'2040-04-05T10:00:00Z','sent',50,40,10,50)`,[globalCampaign]);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_campaign_performance_for_branch(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.get_owner_campaign_performance_for_branch(uuid,date,date)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_campaign_performance_for_branch(uuid,date,date)','execute')"),true);
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.get_owner_campaign_performance_for_branch(uuid,date,date)'::regprocedure"),true);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_campaign_performance_for_branch($1,$2,$2)',[branch,'2040-04-05']),/Active owner required/);
 await assert.rejects(()=>db.query('select private.owner_campaign_performance_for_branch($1,$2,$2)',[branch,'2040-04-05']),/Active owner required/);
 await identity(owner,'authenticated');
 const result=await scalar('select public.get_owner_campaign_performance_for_branch($1,$2,$2)',[branch,'2040-04-05']);
 assert.equal(result.branch_id,branch);
 assert.equal(result.scope,'selected_active_branch');
 assert.equal(result.campaign_scope,'explicit_branch_target_only');
 assert.equal(result.conversion_attribution_available,false);
 assert.equal(result.coupon_redemption_attribution_available,true);
 assert.equal(result.sale_revenue_attribution_available,false);
 const metrics=Object.fromEntries(result.metrics.map(m=>[m.code,m]));
 assert.equal(metrics.campaign_run_count.value,1);
 assert.equal(metrics.campaign_recipient_count.value,2);
 assert.equal(metrics.campaign_push_accepted_count.value,1);
 assert.equal(metrics.campaign_in_app_open_count.value,1);
 assert.equal(metrics.campaign_in_app_open_rate_percent.value,50.0);
 assert.equal(metrics.campaign_device_attempt_count.value,4);
 assert.equal(metrics.campaign_transient_failure_attempts.value,1);
 assert.equal(metrics.campaign_uncertain_failure_attempts.value,1);
 assert.equal(metrics.campaign_unregistered_device_failures.value,1);
 assert.equal(metrics.campaign_other_failure_attempts.value,0);
 assert.equal(metrics.campaign_coupon_redemption_orders.value,1);
 assert.equal(Number(metrics.campaign_coupon_discount_amount.value),10);
 assert.equal(metrics.campaign_coupon_discount_amount.basis,'recorded_coupon_discount_not_paid_revenue');
 assert.equal(JSON.stringify(result).includes(alice),false);
 assert.equal(JSON.stringify(result).includes('qa-ai-device-'),false);
 await assert.rejects(()=>db.query('select public.get_owner_campaign_performance_for_branch($1,$2,$3)',[branch,'2040-04-05','2042-04-06']),/Invalid campaign performance scope/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_campaign_performance_for_branch($1,$2,$2)',[branch,'2040-04-05']),/permission denied/);
 await identity('','postgres');
 await db.query('delete from public.marketing_campaign_runs where campaign_id=any($1::uuid[])',[[campaign,globalCampaign]]);
 await db.query('delete from public.marketing_campaigns where campaign_id=any($1::uuid[])',[[campaign,globalCampaign]]);
 await db.query('delete from public.business_orders where order_id=$1',[order]);
 await db.query("delete from public.push_device_tokens where device_token in ('qa-ai-device-1','qa-ai-device-2','qa-ai-device-3')");
});
await identity('','postgres');
await test('marketing claim runs only once and finishes without sending a push',async()=>{
 await db.exec("insert into marketing_campaigns(title,body,scheduled_at,next_scheduled_at,status) values('Local campaign','Local test only',now()+interval '10 minutes',now()+interval '10 minutes','scheduled')");
 const runs=await rows("select * from claim_due_marketing_campaigns(now()+interval '11 minutes')");
 assert.equal(runs.length,1);
 assert.equal((await rows("select * from claim_due_marketing_campaigns(now()+interval '11 minutes')")).length,0);
 await db.query("select finish_marketing_campaign_run($1,'sent',0,0,0,null)",[runs[0].run_id]);
 assert.equal(await scalar('select status from marketing_campaigns where campaign_id=$1',[runs[0].campaign_id]),'sent');
});
await test('duplicate document bytes cannot create a second record',async()=>{
 const digest='a'.repeat(64);
 await db.query("update business_documents set content_sha256=$1",[digest]);
 await assert.rejects(()=>db.query("insert into business_documents(category,title,original_filename,mime_type,storage_path,content_sha256) values('Other','Duplicate','duplicate.pdf','application/pdf','local/duplicate.pdf',$1)",[digest]),/unique constraint/);
});
await test('owner report rejects customer and employee identities',async()=>{
 for(const user of [alice,employee]) {
  await identity(user,'authenticated');
  await assert.rejects(()=>db.query("select get_owner_report(current_date,current_date)"),/owner access required/i);
 }
 await identity('','postgres');
});
await test('owner sales realtime hints expose no records and require an active owner on an existing branch',async()=>{
 const liveBranch=await scalar('select default_branch_id()');
 await identity(owner,'authenticated');
 assert.equal(await scalar('select private.active_staff_role()'),'owner','test owner must have a live authenticated staff session');
 assert.equal(await scalar("select private.can_receive_owner_sales_hint('owner-sales:'||$1::text)",[liveBranch]),true,`owner should receive only the existing branch hint ${liveBranch}`);
 assert.equal(await scalar("select private.can_receive_owner_sales_hint('owner-sales:all')"),true,'active owner can read the owner-wide invalidation topic');
 assert.equal(await scalar("select private.can_receive_owner_sales_hint('owner-sales:00000000-0000-4000-8000-000000000099')"),false);
 assert.equal(await scalar("select private.can_receive_owner_sales_hint('owner-sales:not-a-branch')"),false);
 await identity(employee,'authenticated');
 assert.equal(await scalar("select private.can_receive_owner_sales_hint('owner-sales:'||$1::text)",[liveBranch]),false);
 await identity(alice,'authenticated');
 assert.equal(await scalar("select private.can_receive_owner_sales_hint('owner-sales:'||$1::text)",[liveBranch]),false);
 await identity('','postgres');
 assert.equal(await scalar("select has_function_privilege('anon','private.can_receive_owner_sales_hint(text)','execute')"),false);
 assert.equal(await scalar("select count(*) from pg_trigger where tgname in('owner_sales_hint_invoice','owner_sales_hint_payment','owner_sales_hint_expense') and not tgisinternal"),3);
 for(const name of ['owner_sales_private_namespace_guard','owner_sales_no_anon_receive','owner_sales_no_client_publish'])
  assert.equal(await scalar('select exists(select 1 from pg_policy where polname=$1)',[name]),true,`${name} must preserve the private topic boundary`);
});
await test('owner report aggregates active invoices and expenses without double-counting refunds',async()=>{
 await db.exec("insert into business_expenses(category,amount) values('local-test',25)");
 const [expected]=await rows(`select
  coalesce(sum(total) filter(where status='active'),0) sales,
  coalesce(sum(total) filter(where status='refunded'),0) refunded,
  coalesce(sum(commission_total) filter(where status='active'),0) commissions
  from business_invoices
  where issued_at>=current_date::timestamp at time zone 'Africa/Cairo'
    and issued_at<(current_date+1)::timestamp at time zone 'Africa/Cairo'`);
 await identity(owner,'authenticated');
 const report=await scalar('select get_owner_report(current_date,current_date)');
 assert.equal(Number(report.sales),Number(expected.sales));
 assert.equal(Number(report.refunded_total),Number(expected.refunded));
 assert.equal(Number(report.expenses),25);
 assert.equal(Number(report.net_before_tax),Number(expected.sales)-Number(expected.commissions)-25);
 await identity('','postgres');
});
await test('owner sales report separates manual and loyalty discounts without double counting',async()=>{
 const branch='00000000-0000-4000-8000-000000000601';
 const draft='00000000-0000-4000-8000-000000000602';
 const invoice='LOYALTY-DISCOUNT-REPORT-LOCAL';
 const order='00000000-0000-4000-8000-000000000603';
 const issue='00000000-0000-4000-8000-000000000604';
 await identity(owner,'postgres');
 await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع تقرير ولاء','Loyalty reporting test',false)",[branch]);
 await db.exec('begin');
 await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}','{}')",[draft,owner,branch]);
 await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,$7::jsonb,'{\"kind\":\"app_customer\"}',txid_current())",[
   issue,owner,draft,invoice,order,branch,JSON.stringify({
     total:87,invoice_discount_exact:0,item_discount_exact:10,
     subtotal_before_discount_exact:100,
     loyalty_points:20,loyalty_gross_discount_exact:14,
     loyalty_payable_reduction:13,
     lines:[{line_id:'loyalty-line',base_before_discount_exact:100,original_tax_exact:10,
       loyalty_base_discount_exact:12,loyalty_gross_discount_exact:14}]
   })
 ]);
 await db.query("insert into public.business_orders(order_id,order_number,service_name,branch_id,created_by) values($1,$2,'QA loyalty report fixture',$3,$4)",[order,invoice,branch,owner]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by) values($1,$2,'QA loyalty report fixture',87,0,'product','cash_on_receipt',0,0,'[]',$3,$4)",[invoice,order,branch,owner]);
 await db.exec('commit');
 const day=await scalar("select (now() at time zone 'Africa/Cairo')::date::text");
 const nextDay=new Date(Date.parse(`${day}T00:00:00Z`)+86400000).toISOString().slice(0,19);
 await identity(owner,'authenticated');
 assert.equal(await scalar("select has_function_privilege('authenticated','public.get_admin_console(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_admin_console(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)','execute')"),false);
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.get_admin_console(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)'::regprocedure"),true);
 const result=await scalar("select public.get_admin_console($1::timestamp,$2::timestamp,$3,null,null,null,'')",[`${day}T00:00:00`,nextDay,branch]);
 const row=result.invoices.find(x=>x.invoice_id===invoice);
 assert.ok(row);assert.equal(Number(row.manual_discount),10);assert.equal(Number(row.loyalty_points_redeemed),20);
 assert.equal(Number(row.loyalty_gross_discount),14);assert.equal(Number(row.loyalty_payable_discount),13);
 assert.equal(Number(result.report.manual_discounts),10);assert.equal(Number(result.report.loyalty_points_redeemed),20);
 assert.equal(Number(result.report.loyalty_discount_gross),14);assert.equal(Number(result.report.loyalty_discount_payable),13);
 assert.equal(Number(result.report.discounts),23,'manual 10 plus payable loyalty 13, once each');
 assert.equal(Number(result.report.billed_before_discount),110,'pre-discount invoice basis is not incremented a second time');
 assert.equal(Number(result.report.net_billed),87,'invoice sale total remains a single invoice value');
 await identity('','postgres');
});
await test('itemized owner sales mix uses immutable line snapshots, returns and branch filters',async()=>{
 const mixBranch='00000000-0000-4000-8000-000000000631';
 const mixInvoice='ITEM-MIX-CASHIER-LOCAL',legacyInvoice='ITEM-MIX-LEGACY-LOCAL',fullRefundInvoice='ITEM-MIX-FULL-REFUND-LOCAL';
 const mixOrder='00000000-0000-4000-8000-000000000632';
 const legacyOrder='00000000-0000-4000-8000-000000000633';
 const draft='00000000-0000-4000-8000-000000000634';
 const issue='00000000-0000-4000-8000-000000000635';
 const shift='00000000-0000-4000-8000-000000000636';
 const refund='00000000-0000-4000-8000-000000000637';
 const fullRefundOrder='00000000-0000-4000-8000-000000000638';
 const fullRefundDraft='00000000-0000-4000-8000-000000000639';
 const fullRefundRequest='00000000-0000-4000-8000-000000000640';
 await identity(owner,'postgres');
 await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع مزيج البنود','Item mix test',false)",[mixBranch]);
 await db.exec('begin');
 await db.query("insert into public.business_cashier_shifts(shift_id,branch_id,cashier_id,opening_cash,status) values($1,$2,$3,0,'open')",[shift,mixBranch,owner]);
 await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}','{}')",[draft,owner,mixBranch]);
 const quote={
  total:90,invoice_discount_exact:5,item_discount_exact:5,
  lines:[{line_id:'item-line-a',item_id:product,item_type:'product',name:'QA Product A',name_en:'QA Product A',quantity:2,unit_price:50,base_before_discount_exact:100,item_discount_exact:5,invoice_discount_exact:5,line_total_exact:90,refundable_amount:90}]
 };
 await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,$7::jsonb,'{\"kind\":\"app_customer\"}',txid_current())",[issue,owner,draft,mixInvoice,mixOrder,mixBranch,JSON.stringify(quote)]);
 await db.query("insert into public.business_orders(order_id,order_number,service_name,order_type,branch_id,created_by) values($1,$2,'منتجات / Products','product',$3,$4)",[mixOrder,mixInvoice,mixBranch,owner]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by) values($1,$2,'منتجات / Products',90,5,'product','cash_on_receipt',0,0,'[]',$3,$4)",[mixInvoice,mixOrder,mixBranch,owner]);
 await db.query("insert into private.cashier_partial_refunds(request_id,refund_number,invoice_id,actor_id,shift_id,payload,amount,reason,result,creator_xid) values($1,nextval('private.cashier_refund_reference_seq'),$2,$3,$4,'{}',15,'Synthetic line return','{}',txid_current())",[refund,mixInvoice,owner,shift]);
 await db.query("insert into private.cashier_partial_refund_lines(request_id,invoice_id,line_id,quantity,restock,amount,tax_amount_exact,discount_exact,snapshot) values($1,$2,'item-line-a',1,false,15,0,1,'{}')",[refund,mixInvoice]);
 await db.query("insert into public.business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id,refund_part_id) values($1,$2,$3,'refund','cash',15,$4,$1)",[refund,shift,mixInvoice,owner]);
 await db.query("insert into public.business_orders(order_id,order_number,service_name,order_type,branch_id,created_by) values($1,$2,'Legacy bundled sale','product',$3,$4)",[legacyOrder,legacyInvoice,mixBranch,owner]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by) values($1,$2,'Legacy bundled sale',45,15,'product','cash_on_receipt',0,0,'[]',$3,$4)",[legacyInvoice,legacyOrder,mixBranch,owner]);
 await db.query("insert into public.business_order_items(order_id,item_id,item_name,quantity,unit_price,subtotal) values($1,$2,'Legacy Item A',2,30,60)",[legacyOrder,product]);
 const fullRefundQuote={total:45,lines:[{line_id:'full-refund-line-a',item_id:product,item_type:'product',name:'QA Product B',name_en:'QA Product B',quantity:1,unit_price:45,base_before_discount_exact:45,item_discount_exact:0,invoice_discount_exact:0,line_total_exact:45,refundable_amount:45}]};
 await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}','{}')",[fullRefundDraft,owner,mixBranch]);
 await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,$7::jsonb,'{\"kind\":\"app_customer\"}',txid_current())",[fullRefundRequest,owner,fullRefundDraft,fullRefundInvoice,fullRefundOrder,mixBranch,JSON.stringify(fullRefundQuote)]);
 await db.query("insert into public.business_orders(order_id,order_number,service_name,order_type,branch_id,created_by) values($1,$2,'QA Product B fully returned','product',$3,$4)",[fullRefundOrder,fullRefundInvoice,mixBranch,owner]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by) values($1,$2,'QA Product B fully returned',45,0,'product','cash_on_receipt',0,0,'[]',$3,$4)",[fullRefundInvoice,fullRefundOrder,mixBranch,owner]);
 await db.query("insert into private.cashier_full_refunds(request_id,actor_id,payload,invoice_id,payment_id,restock,reason,creator_xid) values($1,$2,'{}',$3,$1,false,'Synthetic full return',txid_current())",[fullRefundRequest,owner,fullRefundInvoice]);
 await db.query("insert into public.business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id) values($1,$2,$3,'refund','cash',45,$4)",[fullRefundRequest,shift,fullRefundInvoice,owner]);
 await db.query("update public.business_invoices set status='refunded' where invoice_id=$1",[fullRefundInvoice]);
 await db.exec('commit');
 const day=await scalar("select (now() at time zone 'Africa/Cairo')::date::text");
 const nextDay=new Date(Date.parse(`${day}T00:00:00Z`)+86400000).toISOString().slice(0,19);
 await identity(owner,'authenticated');
 const mix=await scalar("select public.get_admin_console_itemized_sales_mix($1::timestamp,$2::timestamp,$3,null,null,null,'')",[`${day}T00:00:00`,nextDay,mixBranch]);
 assert.equal(mix.kind,'itemized_sales_mix_v1');
 assert.equal(mix.itemized_invoice_count,2,'fully refunded snapshot invoices remain visible in item mix');
 assert.equal(Number(mix.itemized_net_invoice_value),75,'line snapshot net subtracts exact line refund once');
 assert.equal(mix.scoped_active_invoice_count,2);
 assert.equal(Number(mix.scoped_net_invoice_value),120,'invoice-level report remains a single net value');
 assert.equal(mix.unitemized_invoice_count,1);
 assert.equal(Number(mix.unitemized_net_invoice_value),45);
 const cashierLine=mix.items.find(x=>x.item_name==='QA Product A');
 assert.equal(Number(cashierLine.quantity_sold),2);
 assert.equal(Number(cashierLine.quantity_refunded),1);
 assert.equal(Number(cashierLine.quantity_net),1);
 assert.equal(Number(cashierLine.discounts),10);
 assert.equal(Number(cashierLine.refunds),15);
 assert.equal(Number(cashierLine.net_invoice_value),75);
 const legacyLine=mix.items.find(x=>x.item_name==='Legacy Item A');
 assert.equal(legacyLine.source_basis,'legacy_order_line_gross_only');
 assert.equal(Number(legacyLine.billed_before_discount),60);
 assert.equal(legacyLine.net_invoice_value,null,'legacy header discounts are never guessed onto item lines');
 const fullRefundLine=mix.items.find(x=>x.item_name==='QA Product B');
 assert.equal(fullRefundLine.source_basis,'cashier_full_refund_line_value_unallocated');
 assert.equal(Number(fullRefundLine.quantity_sold),1);
 assert.equal(Number(fullRefundLine.quantity_refunded),1,'full invoice refund returns all line units');
 assert.equal(fullRefundLine.refunds,null,'invoice-level full refund value is not guessed across lines');
 assert.equal(fullRefundLine.net_invoice_value,null);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query("select public.get_admin_console_itemized_sales_mix($1::timestamp,$2::timestamp,$3,null,null,null,'')",[`${day}T00:00:00`,nextDay,mixBranch]),/Financial report permission required/);
 await identity('','anon');
 assert.equal(await scalar("select has_function_privilege('anon','public.get_admin_console_itemized_sales_mix(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)','execute')"),false);
 await assert.rejects(()=>db.query("select public.get_admin_console_itemized_sales_mix($1::timestamp,$2::timestamp,$3,null,null,null,'')",[`${day}T00:00:00`,nextDay,mixBranch]),/permission denied/);
 await identity(owner,'postgres');
});
await test('same-name employees cannot inherit another account assignment',async()=>{
 const other='00000000-0000-4000-8000-000000000088';
 await db.query('insert into auth.users values($1)',[other]);
 await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[other]);
 await db.query("insert into staff_profiles(user_id,full_name,role) values($1,'Technician','employee')",[other]);
 sessionFor.set(other,'00000000-0000-4000-8000-000000000108');
 await identity(other,'authenticated');
 assert.equal(await scalar('select count(*) from bookings'),0);
 await identity('','postgres');
});
await test('employee cannot reassign tasks or promote own account',async()=>{
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query("update staff_profiles set role='owner' where user_id=$1",[employee]),/permission denied/);
 assert.equal(await scalar('select role from staff_profiles where user_id=$1',[employee]),'employee');
 // RLS rejects employee attempts to reassign a booking, including terminal rows.
 await assert.rejects(()=>db.query('update bookings set assigned_staff_ids=$1 returning id',[[employee]]),/row-level security|new row violates/i);
 await identity('','postgres');
});
const zone='00000000-0000-4000-8000-000000000090';
let delivery,pickup;
const deliveryCart=JSON.stringify([{item_id:product,quantity:1}]);
await test('delivery settings enforce owner role and international support phone',async()=>{
 await identity(alice,'authenticated');
 assert.equal((await rows('update business_contact_delivery_settings set delivery_enabled=true returning id')).length,0);
 await assert.rejects(()=>db.query("insert into business_delivery_zones(name,fee) values('Forbidden',1)"),/row-level security/);
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.exec("update business_contact_delivery_settings set whatsapp_enabled=true,whatsapp_phone='01234'"),/check constraint/);
 await db.exec("update business_contact_delivery_settings set delivery_enabled=false,minimum_subtotal=50");
 await db.query('insert into business_delivery_zones(zone_id,name,fee) values($1,\'Local test zone\',25)',[zone]);
});
await test('disabled delivery and unsupported areas are blocked on server',async()=>{
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query("select quote_product_fulfillment($1,'delivery',$2,null)",[deliveryCart,zone]),/disabled/);
 await identity(owner,'authenticated');await db.exec('update business_contact_delivery_settings set delivery_enabled=true');
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query("select quote_product_fulfillment($1,'delivery',null,null)",[deliveryCart]),/outside/);
});
await test('server calculates delivery fee and coupon separately',async()=>{
 await identity('','postgres');await db.exec('update business_catalog_items set stock_quantity=20');
 await identity(alice,'authenticated');
 const q=await scalar("select quote_product_fulfillment($1,'delivery',$2,'LOCAL10')",[deliveryCart,zone]);
 assert.equal(q.total,115);assert.equal(q.subtotal,100);assert.equal(q.discount,10);assert.equal(q.delivery_fee,25);
 await assert.rejects(()=>db.query("select place_product_fulfillment($1,gen_random_uuid(),'delivery',$2,'Local address building 1','+201000000001',null,'LOCAL10',1)",[deliveryCart,zone]),/Price changed/);
 delivery=await scalar("select place_product_fulfillment($1,gen_random_uuid(),'delivery',$2,'Local address building 1','+201000000001',null,'LOCAL10',115)",[deliveryCart,zone]);
 assert.equal(Number(delivery.total),115);
});
await test('fulfillment isolates address and notifications and prevents client writes',async()=>{
 await identity(bob,'authenticated');assert.equal(await scalar('select count(*) from business_order_fulfillments'),0);assert.equal(await scalar('select count(*) from customer_order_notifications'),0);
 await assert.rejects(()=>db.query("select update_product_fulfillment($1,'new','cancelled',null)",[delivery.order_id]),/access denied|Courier may only progress assigned delivery/);
 await identity('','postgres');
 const [recordedFulfillment]=await rows('select customer_id,fulfillment_method,delivery_fee,total from business_order_fulfillments where order_id=$1',[delivery.order_id]);
 const recordedFulfillmentOwner=recordedFulfillment.customer_id;
 assert.equal(recordedFulfillmentOwner,alice,'delivery request must remain linked to its authenticated customer');
 assert.equal(recordedFulfillment.fulfillment_method,'delivery');assert.equal(Number(recordedFulfillment.delivery_fee),25);assert.equal(Number(recordedFulfillment.total),115);
 assert.equal(await scalar("select has_table_privilege('authenticated','public.business_order_fulfillments','select')"),true);
 assert.equal(await scalar("select qual like '%customer_id%' from pg_policies where schemaname='public' and tablename='business_order_fulfillments' and policyname='Authorized fulfillment read'"),true,'customer row-read policy is still defined');
 await identity(alice,'authenticated');
 const ownedFulfillments=await rows('select order_id,fulfillment_method,delivery_fee,total from business_order_fulfillments where order_id=$1',[delivery.order_id]);
 assert.equal(ownedFulfillments.length,1,'the customer can read their own delivery charges');
 assert.equal(Number(ownedFulfillments[0].delivery_fee),25);assert.equal(Number(ownedFulfillments[0].total),115);
 await assert.rejects(()=>db.query("update business_order_fulfillments set delivery_fee=0 where order_id=$1",[delivery.order_id]),/permission denied/);
});
await test('courier assignment and transitions synchronize order and invoice once',async()=>{
 const stockAfterCheckout=Number(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product]));
 await identity(owner,'authenticated');
 await db.query("select update_product_fulfillment($1,'new','confirmed',$2)",[delivery.order_id,employee]);
 await assert.rejects(()=>db.query("select update_product_fulfillment($1,'confirmed','delivered',$2)",[delivery.order_id,employee]),/Invalid fulfillment transition/);
 await db.query("select update_product_fulfillment($1,'confirmed','preparing',$2)",[delivery.order_id,employee]);
 await identity(employee,'authenticated');
 await db.query("select update_product_fulfillment($1,'preparing','out_for_delivery',$2)",[delivery.order_id,employee]);
 await db.query("select update_product_fulfillment($1,'out_for_delivery','delivered',$2)",[delivery.order_id,employee]);
 await identity(owner,'authenticated');
 await db.query("select update_product_fulfillment($1,'delivered','delivered',$2)",[delivery.order_id,employee]);
 const fulfillmentInvoice='FULFILL-'+delivery.order_id;
 assert.equal(Number(await scalar('select total from business_invoices where order_id=$1',[delivery.order_id])),115);
 assert.equal(await scalar('select count(*) from business_invoices where order_id=$1',[delivery.order_id]),1);
 assert.equal(Number(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product])),stockAfterCheckout,'delivery confirmation must not decrement stock already reserved at checkout');
 assert.equal(await scalar("select count(*) from business_inventory_movements where invoice_id=$1 and event_type='customer_fulfillment_sale'",[fulfillmentInvoice]),1,'delivery retry must not duplicate the stock-sale movement');
 const fulfillmentQty=Number(await scalar('select sum(quantity) from business_order_items where order_id=$1',[delivery.order_id]));
 await identity('','postgres');
 const customerCostUnits=await rows('select coalesce(sum(quantity) filter(where unit_cost is null),0)::integer unknown_units,coalesce(sum(quantity) filter(where unit_cost is not null),0)::integer known_units from private.inventory_cogs_allocations where invoice_id=$1',[fulfillmentInvoice]);
 assert.equal(Number(customerCostUnits[0].unknown_units)+Number(customerCostUnits[0].known_units),fulfillmentQty,'delivered product quantities must enter the FIFO COGS ledger exactly once');
 await identity(owner,'authenticated');
 const day=await scalar("select to_char(clock_timestamp() at time zone 'Africa/Cairo','YYYY-MM-DD')");
 const customerCogs=await scalar('select get_owner_inventory_cost_context(default_branch_id(),$1::date,$1::date)',[day]);
 await identity('','postgres');
 const reportCostBasis=(await rows(`select
   coalesce(sum(a.quantity-coalesce(r.returned,0)) filter(where a.unit_cost is not null),0)::numeric known_units,
   coalesce(sum((a.quantity-coalesce(r.returned,0))*a.unit_cost) filter(where a.unit_cost is not null),0)::numeric known_cost,
   coalesce(sum(a.quantity-coalesce(r.returned,0)) filter(where a.unit_cost is null),0)::bigint unknown_units
 from private.inventory_cogs_allocations a join public.business_invoices i on i.invoice_id=a.invoice_id
 join public.business_branches b on b.branch_id=a.branch_id
 left join lateral(select sum(x.quantity)::integer returned from private.inventory_cogs_returns x where x.allocation_id=a.allocation_id) r on true
 where a.branch_id=default_branch_id() and i.status in('active','refunded','void')
   and i.issued_at>=($1::date::timestamp at time zone b.time_zone)
   and i.issued_at<(($1::date+1)::timestamp at time zone b.time_zone)`,[day]))[0];
 await identity(owner,'authenticated');
 assert.equal(Number(customerCogs.known_cost_units),Number(reportCostBasis.known_units),'owner cost coverage must include the delivered customer order FIFO units');
 assert.equal(Number(customerCogs.inventory_cogs_known),Number(reportCostBasis.known_cost),'owner cost report must use the exact recorded FIFO cost');
 assert.ok(Number(customerCogs.unknown_cost_units)>=Number(reportCostBasis.unknown_units),'owner cost report must preserve unknown cost and may additionally include unconfigured service use');
 const reportBefore=await scalar('select get_owner_sales_window($1::timestamp,$2::timestamp,default_branch_id())',[`${day} 00:00:00`,`${day} 23:59:59`]);
 const cashierShift=await scalar('select open_cashier_shift(gen_random_uuid(),default_branch_id(),0)');
 const refundManager='00000000-0000-4000-8000-000000000881';
 const refundManagerShift='00000000-0000-4000-8000-000000000882';
 const refundManagerSession='00000000-0000-4000-8000-000000000883';
 await identity('','postgres');
 await db.query('insert into auth.users values($1)',[refundManager]);
 await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[refundManager]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role,permissions) values($1,'QA Fulfillment Refund Manager','manager',$2::jsonb)",[refundManager,JSON.stringify({cashier:true})]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,default_branch_id())',[refundManager]);
 sessionFor.set(refundManager,refundManagerSession);
 await identity(refundManager,'authenticated');
 await db.query('select public.open_cashier_shift($1,default_branch_id(),0)',[refundManagerShift]);
 await assert.rejects(()=>db.query("select public.refund_product_fulfillment(gen_random_uuid(),$1,$2,true,'Manager role alone must not refund')",[refundManagerShift,delivery.order_id]),/Explicit refund permission required/i,'manager role alone cannot refund a delivered product order');
 await assert.rejects(()=>db.query("select public.record_shift_payment(gen_random_uuid(),$1,$2,'refund','cash')",[refundManagerShift,fulfillmentInvoice]),/Explicit refund permission required/i,'the low-level payment RPC also requires explicit refunds permission');
 await identity('','postgres');
 await db.query("update public.staff_profiles set permissions=permissions||'{\"refunds\":true}'::jsonb where user_id=$1",[refundManager]);
 await identity(refundManager,'authenticated');
 await assert.rejects(()=>db.query("select public.refund_product_fulfillment(gen_random_uuid(),$1,$2,true,'Refund requires the authorized cashier shift')",[cashierShift,delivery.order_id]),/Authorized open cashier shift required/i,'refunds permission alone cannot use another cashier shift');
 await identity('','postgres');
 await db.query("update public.staff_profiles set permissions=permissions||'{\"shift_close\":true}'::jsonb where user_id=$1",[refundManager]);
 await identity(refundManager,'authenticated');
 await assert.rejects(()=>db.query("select public.refund_product_fulfillment(gen_random_uuid(),$1,$2,true,'Refund not yet collected')",[cashierShift,delivery.order_id]),/full recorded collection/i,'shift_close explicitly permits cross-cashier access without bypassing collection requirements');
 await identity(owner,'authenticated');
 const paymentRequest='00000000-0000-4000-8000-000000000202';
 await db.query("select record_shift_payment($1,$2,$3,'sale','cash')",[paymentRequest,cashierShift,fulfillmentInvoice]);
 await db.query("select record_shift_payment($1,$2,$3,'sale','cash')",[paymentRequest,cashierShift,fulfillmentInvoice]);
 const reportAfter=await scalar('select get_owner_sales_window($1::timestamp,$2::timestamp,default_branch_id())',[`${day} 00:00:00`,`${day} 23:59:59`]);
 assert.equal(Number(reportAfter.cash_activity.collections)-Number(reportBefore.cash_activity.collections),115,'one delivered product order contributes one recorded collection to owner reporting');
 assert.equal(Number(reportAfter.net_billed),Number(reportBefore.net_billed),'payment retry must not add a second invoice or sale');
 assert.equal(await scalar("select count(*) from business_payment_events where invoice_id=$1 and event_type='sale'",[fulfillmentInvoice]),1);
 const stockBeforeRefund=await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product]);
 await identity(refundManager,'authenticated');
 await assert.rejects(()=>db.query("select record_shift_payment(gen_random_uuid(),$1,$2,'refund','cash')",[cashierShift,fulfillmentInvoice]),/Canonical product fulfillment refund proof required/i);
 const refundRequest='00000000-0000-4000-8000-000000000203';
 const refund=await scalar("select refund_product_fulfillment($1,$2,$3,true,'Customer returned sealed products for cash refund')",[refundRequest,cashierShift,delivery.order_id]);
 assert.equal(refund.amount,115);assert.equal(refund.restocked,true);assert.equal(Number(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product])),Number(stockBeforeRefund)+1);
 const refundRetry=await scalar("select refund_product_fulfillment($1,$2,$3,true,'Customer returned sealed products for cash refund')",[refundRequest,cashierShift,delivery.order_id]);assert.equal(refundRetry.reused,true);
 await identity('','postgres');
 await db.query("update public.staff_profiles set permissions=permissions-'refunds' where user_id=$1",[refundManager]);
 await identity(refundManager,'authenticated');
 await assert.rejects(()=>db.query("select public.refund_product_fulfillment($1,$2,$3,true,'Customer returned sealed products for cash refund')",[refundRequest,cashierShift,delivery.order_id]),/Explicit refund permission required/i,'revoking refunds permission also blocks an otherwise idempotent retry');
 await identity('','postgres');
 await db.query('update public.staff_profiles set is_active=false where user_id=$1',[refundManager]);
 await identity(owner,'authenticated');
 assert.equal(await scalar("select count(*) from business_payment_events where invoice_id=$1 and event_type='refund'",[fulfillmentInvoice]),1);
 assert.equal(await scalar("select count(*) from business_inventory_movements where invoice_id=$1 and event_type='pos_refund'",[fulfillmentInvoice]),1);
 await identity('','postgres');
 assert.equal(Number(await scalar("select sum(quantity) from private.inventory_cogs_returns where refund_movement_id=(select movement_id from business_inventory_movements where invoice_id=$1 and event_type='pos_refund')",[fulfillmentInvoice])),fulfillmentQty,'restocking a delivered order must reverse the matching FIFO allocation once');
 await identity(owner,'authenticated');
 const refundReport=await scalar('select get_owner_sales_window($1::timestamp,$2::timestamp,default_branch_id())',[`${day} 00:00:00`,`${day} 23:59:59`]);
 assert.equal(Number(refundReport.cash_activity.refunds)-Number(reportAfter.cash_activity.refunds),115,'the owner report records one matching product refund');
 await assert.rejects(()=>db.query("select refund_product_fulfillment(gen_random_uuid(),$1,$2,true,'Duplicate order return')",[cashierShift,delivery.order_id]),/not refundable|already refunded/i);
 await db.query('select close_cashier_shift($1,0,\'\')',[cashierShift]);
 await db.query('select approve_cashier_shift($1)',[cashierShift]);
 await assert.rejects(()=>db.query("select update_product_fulfillment($1,'delivered','cancelled',$2)",[delivery.order_id,employee]),/Invalid fulfillment transition/);
 await identity('','postgres');assert.equal(await scalar('select count(*) from customer_order_notifications where order_id=$1',[delivery.order_id]),5);
});
await test('pickup is free and cancellation restores stock once with stable retries',async()=>{
 await identity(alice,'authenticated');
 const id='00000000-0000-4000-8000-000000000091';
 pickup=await scalar("select place_product_fulfillment($1,$2,'pickup',null,null,null,'Local pickup',null,100)",[deliveryCart,id]);
 const retry=await scalar("select place_product_fulfillment($1,$2,'pickup',null,null,null,'Local pickup',null,100)",[deliveryCart,id]);assert.equal(retry.order_id,pickup.order_id);
 await assert.rejects(()=>db.query("select place_product_fulfillment($1,$2,'pickup',null,null,null,'Changed',null,100)",[deliveryCart,id]),/different delivery details/);
 await db.query("select update_product_fulfillment($1,'new','cancelled',null)",[pickup.order_id]);
 await identity(owner,'authenticated');await db.query("select update_product_fulfillment($1,'cancelled','cancelled',null)",[pickup.order_id]);
 await identity('','postgres');assert.equal(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product]),20);
});
await test('delivery minimum and inactive zones cannot be bypassed',async()=>{
 await identity(owner,'authenticated');await db.exec('update business_contact_delivery_settings set minimum_subtotal=500');
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select quote_product_fulfillment($1,'delivery',$2,null)",[deliveryCart,zone]),/minimum/);
 await identity(owner,'authenticated');await db.query('update business_delivery_zones set is_active=false where zone_id=$1',[zone]);
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select quote_product_fulfillment($1,'delivery',$2,null)",[deliveryCart,zone]),/outside/);
 await identity('','postgres');
});

let branch2,branchService,branchProduct;
const branchManager='00000000-0000-4000-8000-000000000092';
await test('owner creates a branch with independent hours and zero-stock price copies',async()=>{
 await identity('','postgres');await db.exec('set role service_role');
 await db.query('update business_catalog_items set staffing_units=3 where item_id=$1',[service]);
 await db.query('update business_catalog_items set supplier_lead_time_days=9,minimum_order_quantity=5 where item_id=$1',[product]);
 await identity(owner,'authenticated');[branch2]=await rows("insert into business_branches(name_ar,name_en,delivery_enabled) values('فرع تجريبي','Test branch',true) returning *");
 assert.equal(await scalar('select count(*) from business_branch_hours where branch_id=$1',[branch2.branch_id]),7);
 await db.query('select copy_branch_prices(default_branch_id(),$1)',[branch2.branch_id]);
 branchProduct=(await rows('select item_id,price,stock_quantity from business_catalog_items where branch_id=$1 and catalog_key=$2',[branch2.branch_id,await scalar('select catalog_key from business_catalog_items where item_id=$1',[product])]))[0];
 branchService=(await rows('select item_id,price,stock_quantity from business_catalog_items where branch_id=$1 and catalog_key=$2',[branch2.branch_id,await scalar('select catalog_key from business_catalog_items where item_id=$1',[service])]))[0];
 assert.equal(branchProduct.stock_quantity,0);
 await identity('','postgres');await db.exec('set role service_role');
 assert.equal(await scalar('select supplier_lead_time_days from business_catalog_items where item_id=$1',[branchProduct.item_id]),9);
 assert.equal(await scalar('select minimum_order_quantity from business_catalog_items where item_id=$1',[branchProduct.item_id]),5);
 assert.equal(await scalar('select staffing_units from business_catalog_items where item_id=$1',[branchService.item_id]),3);
 await db.query('update business_catalog_items set staffing_units=1 where item_id=$1',[branchService.item_id]);
 assert.equal(await scalar('select staffing_units from business_catalog_items where item_id=$1',[service]),3,'copied staffing values remain independent by branch');
 await identity(owner,'authenticated');
 await identity('','postgres');
 await db.query(`insert into private.business_service_vehicle_prices(branch_id,item_id,class_code,price,updated_by)
  values($1,$2,'sedan',150,$3)`,[branch2.branch_id,branchService.item_id,owner]);
 await identity(owner,'authenticated');
 await db.query('update business_catalog_items set price=225 where item_id=$1',[branchService.item_id]);
 assert.equal(Number(await scalar('select price from business_catalog_items where item_id=$1',[service])),150);
});
let branchDeliveryZone;
await test('product delivery zones and fees are isolated by branch and exclude wash services',async()=>{
 await identity(owner,'authenticated');
 branchDeliveryZone=await scalar("insert into business_delivery_zones(branch_id,name,fee) values($1,'Test branch delivery zone',19) returning zone_id",[branch2.branch_id]);
 await identity('','postgres');await db.query('update business_catalog_items set stock_quantity=5 where item_id=$1',[branchProduct.item_id]);
 await identity(alice,'authenticated');
 const branchCart=JSON.stringify([{item_id:branchProduct.item_id,quantity:1}]);
 const branchQuote=await scalar("select quote_product_fulfillment($1,'delivery',$2,null)",[branchCart,branchDeliveryZone]);
 assert.equal(branchQuote.delivery_fee,19);assert.equal(branchQuote.zone_name,'Test branch delivery zone');
 await assert.rejects(()=>db.query("select quote_product_fulfillment($1,'delivery',$2,null)",[branchCart,zone]),/outside available delivery areas/);
 await assert.rejects(()=>db.query("select quote_product_fulfillment($1,'delivery',$2,null)",[deliveryCart,branchDeliveryZone]),/outside available delivery areas/);
 const serviceCart=JSON.stringify([{item_id:service,quantity:1}]);
 await assert.rejects(()=>db.query("select quote_product_fulfillment($1,'delivery',$2,null)",[serviceCart,branchDeliveryZone]),/Product unavailable or insufficient stock/);
 await identity('','postgres');await db.query('update business_catalog_items set stock_quantity=0 where item_id=$1',[branchProduct.item_id]);
});
await test('owner service and offer management reads and saves only the selected branch',async()=>{
 const defaultBranch=await scalar('select default_branch_id()');
 const secondBranch='00000000-0000-4000-8000-0000000000cb';
 const request='00000000-0000-4000-8000-0000000000cc';
 await identity(owner,'postgres');
 await db.query(`insert into public.business_branches(branch_id,name_ar,name_en,is_default)
   values($1,'فرع عروض ثان','Second promotions branch',false)`,[secondBranch]);
 await identity(owner,'authenticated');
 const context=await scalar('select public.get_owner_promotions_for_branch($1)',[secondBranch]);
 assert.equal(context.branch_id,secondBranch);assert.deepEqual(context.services,[]);assert.deepEqual(context.offers,[]);
 const service={name:'Second branch wash',name_en:'Second branch wash',description:'',description_en:'',price:137.45,duration_minutes:45,resource_key:'wash',is_active:true,is_public:true};
 const offer={name:'Second branch bundle',name_en:'Second branch bundle',description:'',description_en:'',category:'package',compare_price:160,image_asset:'wash',is_active:false,is_public:false};
 const saved=await scalar('select public.save_service_promotion_for_branch($1,$2,$3::jsonb,$4::jsonb)',[request,secondBranch,JSON.stringify(service),JSON.stringify(offer)]);
 assert.equal(saved.branch_id,secondBranch);
 assert.deepEqual(await scalar('select public.save_service_promotion_for_branch($1,$2,$3::jsonb,$4::jsonb)',[request,secondBranch,JSON.stringify(service),JSON.stringify(offer)]),saved,'selected-branch promotion request is exactly-once');
 await assert.rejects(()=>db.query('select public.save_service_promotion_for_branch($1,$2,$3::jsonb,$4::jsonb)',[request,defaultBranch,JSON.stringify(service),JSON.stringify(offer)]),/Request payload mismatch/,'an idempotency key cannot be moved to another branch');
 const secondContext=await scalar('select public.get_owner_promotions_for_branch($1)',[secondBranch]);
 assert.equal(secondContext.services.length,1);assert.equal(secondContext.services[0].branch_id,secondBranch);
 assert.equal(secondContext.offers.length,1);assert.equal(secondContext.offers[0].branch_id,secondBranch);
 const defaultContext=await scalar('select public.get_owner_promotions_for_branch($1)',[defaultBranch]);
 assert.equal(defaultContext.services.some(row=>row.item_id===saved.service_id),false,'other branch service is never included in default-branch context');
 assert.equal(defaultContext.offers.some(row=>row.offer_id===saved.offer_id),false,'other branch offer is never included in default-branch context');
 const otherUpdate={...service,item_id:saved.service_id,updated_at:secondContext.services[0].updated_at};
 await assert.rejects(()=>db.query('select public.save_service_promotion_for_branch(gen_random_uuid(),$1,$2::jsonb,null)',[defaultBranch,JSON.stringify(otherUpdate)]),/Service does not belong to selected branch/);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_promotions_for_branch($1)',[secondBranch]),/Active owner required/);
 await assert.rejects(()=>db.query('select public.save_service_promotion_for_branch(gen_random_uuid(),$1,$2::jsonb,null)',[secondBranch,JSON.stringify(service)]),/Active owner required/);
 await assert.rejects(()=>db.query('select private.get_owner_promotions_for_branch($1)',[secondBranch]),/Active owner required/,'direct private execution still enforces the owner role');
 await assert.rejects(()=>db.query('select private.save_service_promotion_for_branch(gen_random_uuid(),$1,$2::jsonb,null)',[secondBranch,JSON.stringify(service)]),/Active owner required/,'direct private mutation still enforces the owner role');
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_promotions_for_branch($1)',[secondBranch]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_promotions_for_branch(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.save_service_promotion_for_branch(uuid,uuid,jsonb,jsonb)','execute')"),true,'invoker wrapper and direct private call both recheck owner authorization');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from public.business_promotion_requests where request_id=$1',[request])),1,'exact retries do not duplicate promotion requests');
});
await test('branch-targeted marketing campaigns cannot link another branch offer',async()=>{
 await identity('','postgres');
 const branch=await scalar('select default_branch_id()');
 const matchingOffer=await scalar(`insert into public.business_offers(branch_id,name,offer_type,reward_value,is_active,is_public)
   values($1,'Local marketing offer','percentage_discount',10,true,true) returning offer_id`,[branch]);
 const otherOffer=await scalar(`insert into public.business_offers(branch_id,name,offer_type,reward_value,is_active,is_public)
   values($1,'Other branch marketing offer','percentage_discount',10,true,true) returning offer_id`,[branch2.branch_id]);
 await identity(owner,'authenticated');
 const campaign=await scalar(`insert into public.marketing_campaigns(title,body,target_segment,offer_id,scheduled_at,next_scheduled_at,status,created_by)
   values('Matching branch offer','No delivery',jsonb_build_object('type','branch','branch_id',$1::text),$2,'2040-04-05T10:00:00Z','2040-04-05T10:00:00Z','draft',$3) returning campaign_id`,[branch,matchingOffer,owner]);
 await assert.rejects(()=>db.query(`insert into public.marketing_campaigns(title,body,target_segment,offer_id,scheduled_at,next_scheduled_at,created_by)
   values('Mismatched branch offer','No delivery',jsonb_build_object('type','branch','branch_id',$1::text),$2,'2040-04-05T10:00:00Z','2040-04-05T10:00:00Z',$3)`,[branch,otherOffer,owner]),/Campaign offer must belong to the targeted branch/);
 await assert.rejects(()=>db.query(`update public.marketing_campaigns set target_segment=jsonb_build_object('type','branch','branch_id',$1::text) where campaign_id=$2`,[branch2.branch_id,campaign]),/Campaign offer must belong to the targeted branch/);
 const globalCampaign=await scalar(`insert into public.marketing_campaigns(title,body,target_segment,offer_id,scheduled_at,next_scheduled_at,status,created_by)
   values('Existing global offer semantics','No delivery','{"type":"all"}'::jsonb,$1,'2040-04-05T10:00:00Z','2040-04-05T10:00:00Z','draft',$2) returning campaign_id`,[matchingOffer,owner]);
 await identity('','postgres');
 await db.query('delete from public.marketing_campaigns where campaign_id=any($1::uuid[])',[[campaign,globalCampaign]]);
 await db.query('delete from public.business_offers where offer_id=any($1::uuid[])',[[matchingOffer,otherOffer]]);
});
await test('branch manager price permission is explicit and branch-scoped',async()=>{
 await identity('','postgres');await db.query('insert into auth.users values($1)',[branchManager]);await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[branchManager]);sessionFor.set(branchManager,'00000000-0000-4000-8000-000000000109');await db.query("insert into staff_profiles(user_id,full_name,role) values($1,'Branch manager','manager')",[branchManager]);
 await identity(owner,'authenticated');await db.query('insert into staff_branch_access(user_id,branch_id) values($1,$2)',[branchManager,branch2.branch_id]);
 await identity(branchManager,'authenticated');assert.equal((await rows('update business_catalog_items set price=230 where item_id=$1 returning item_id',[branchService.item_id])).length,0);
 await identity(owner,'authenticated');assert.equal(await scalar('select private.has_live_invoice_session()'),true);assert.equal(await scalar('select private.active_staff_role()'),'owner');await db.query('update staff_branch_access set can_edit_prices=true where user_id=$1',[branchManager]);
 await identity(branchManager,'authenticated');await db.query('update business_catalog_items set price=230 where item_id=$1',[branchService.item_id]);
 await assert.rejects(()=>db.query("insert into business_catalog_items(branch_id,name,item_type,price,stock_quantity) values($1,'Unauthorized stock','product',1,999)",[branch2.branch_id]),/row-level security|owner session required/i);
 assert.equal((await rows('update business_catalog_items set price=1 where item_id=$1 returning item_id',[service])).length,0);
});
await test('branch stock transfer is atomic idempotent and does not copy stock with prices',async()=>{
 await identity(owner,'authenticated');const id='00000000-0000-4000-8000-000000000093';
 await identity('','postgres');
 await db.query("update private.inventory_cost_layers set remaining_quantity=0 where item_id=$1 and branch_id=default_branch_id() and remaining_quantity>0",[product]);
 await db.query("insert into private.inventory_cost_layers(branch_id,item_id,source_kind,quantity_basis,remaining_quantity,unit_cost) values(default_branch_id(),$1,'purchase_receipt',10,10,23.50)",[product]);
 await identity(owner,'authenticated');
 await db.query('select transfer_branch_stock($1,$2,$3,2,\'Local stock move\')',[id,product,branchProduct.item_id]);
 await db.query('select transfer_branch_stock($1,$2,$3,2,\'Local stock move\')',[id,product,branchProduct.item_id]);
 assert.equal(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[branchProduct.item_id]),2);
 await identity('','postgres');
 assert.equal(Number(await scalar("select unit_cost from private.inventory_cost_layers where branch_id=$1 and item_id=$2 and source_kind='transfer_in'",[branch2.branch_id,branchProduct.item_id])),23.5);
 assert.equal(Number(await scalar("select sum(quantity) from private.inventory_transfer_cost_lines where transfer_id=$1",[id])),2);
 assert.equal(Number(await scalar("select after_quantity from business_inventory_movements where request_id=$1 and event_type='stock_transfer_out'",[id])),Number(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product])));
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query('select * from private.inventory_transfer_cost_lines where transfer_id=$1',[id]),/permission denied/i);
 await assert.rejects(()=>db.query('select transfer_branch_stock($1,$2,$3,3,\'Local stock move\')',[id,product,branchProduct.item_id]),/already used/);
 await db.query('select copy_branch_prices(default_branch_id(),$1)',[branch2.branch_id]);assert.equal(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[branchProduct.item_id]),2);
});
await test('branch resource maintenance hides booking slots and blocks booking and work admission until audited cancellation',async()=>{
 await identity(owner,'authenticated');
 const block='00000000-0000-4000-8000-000000000094',cancel='00000000-0000-4000-8000-000000000095';
 await identity('','postgres');await db.query("update public.business_branches set time_zone='Africa/Cairo' where branch_id=$1",[branch2.branch_id]);
 await identity(owner,'authenticated');
 const day=await scalar("select to_char(current_date+15,'YYYY-MM-DD')");
 const start=`${day} 10:00:00`,end=`${day} 11:00:00`;
 await db.query("select public.create_service_resource_maintenance($1,$2,'wash',$3::timestamp,$4::timestamp,'Bay equipment maintenance')",[block,branch2.branch_id,start,end]);
 await db.query("select public.create_service_resource_maintenance($1,$2,'wash',$3::timestamp,$4::timestamp,'Bay equipment maintenance')",[block,branch2.branch_id,start,end]);
 await identity('','postgres');
 await assert.rejects(()=>db.query("select private.assert_service_resource_start($1,'wash',$2::timestamp at time zone 'Africa/Cairo',$3::timestamp at time zone 'Africa/Cairo',null,null)",[branch2.branch_id,start,end]),/unavailable for maintenance/i);
 await identity(owner,'authenticated');
 const slots=await rows('select * from public.available_booking_slots($1,$2,$3)',[branch2.branch_id,branchService.item_id,day]);
 assert.equal(slots.some(s=>s.slot_time>='10:00'&&s.slot_time<'11:00'),false);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query("select public.place_customer_service_booking(gen_random_uuid(),$1,$2,$3,$4,'10:00'::time,$5,null)",[branchService.item_id,branch2.branch_id,vehicle,day,150]),/unavailable for maintenance/i);
 await identity(owner,'authenticated');
 const context=await scalar('select public.get_service_resource_maintenance_context($1)',[branch2.branch_id]);assert.equal(context.blocks.length,1);assert.equal(context.blocks[0].reason,'Bay equipment maintenance');assert.equal(context.time_zone,'Africa/Cairo');assert.match(context.local_now,/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$/);
 await assert.rejects(()=>db.query('select * from private.service_resource_maintenance_blocks'),/permission denied/i);
 await db.query("select public.cancel_service_resource_maintenance($1,$2,'Equipment returned to service')",[cancel,block]);
 await db.query("select public.cancel_service_resource_maintenance($1,$2,'Equipment returned to service')",[cancel,block]);
 const restored=await rows('select * from public.available_booking_slots($1,$2,$3)',[branch2.branch_id,branchService.item_id,day]);
 assert.equal(restored.some(s=>s.slot_time==='10:00:00'),true);
 await identity(branchManager,'authenticated');
 await assert.rejects(()=>db.query("select public.create_service_resource_maintenance(gen_random_uuid(),$1,'wash',$2::timestamp,$3::timestamp,'Unauthorized maintenance')",[branch2.branch_id,start,end]),/Owner branch access required/i);
});
let branchBooking;
await test('branch booking snapshots its price and manager cannot read another branch',async()=>{
 await identity(alice,'authenticated');branchBooking=await scalar("select public.place_customer_service_booking(gen_random_uuid(),$1,$2,$3,current_date+10,'10:00'::time,$4,null)",[branchService.item_id,branch2.branch_id,vehicle,150]);
 assert.equal(Number(branchBooking.quoted_price),150); // price copy restored the source's current 150, not old invoices
 await identity(branchManager,'authenticated');assert.equal(await scalar('select count(*) from bookings where branch_id<>$1',[branch2.branch_id]),0);
 await identity(owner,'authenticated');await db.query('update business_catalog_items set price=300 where item_id=$1',[branchService.item_id]);
 await identity(alice,'authenticated');assert.equal(Number(await scalar('select quoted_price from bookings where id=$1',[branchBooking.booking_id])),150);
});
await test('database blocks closing hours holidays temporary closure and foreign branch service',async()=>{
 await identity('','postgres');await db.query("update private.business_service_vehicle_prices set price=300 where branch_id=$1 and item_id=$2 and class_code='sedan'",[branch2.branch_id,branchService.item_id]);
 await identity(alice,'authenticated');
 const insert=(time='08:00')=>db.query("select public.place_customer_service_booking(gen_random_uuid(),$1,$2,$3,current_date+11,$4::time,300,null)",[branchService.item_id,branch2.branch_id,vehicle,time]);
 await assert.rejects(()=>insert(),/outside opening/);
 await identity(owner,'authenticated');await db.query("insert into business_branch_exceptions(branch_id,exception_date,reason) values($1,current_date+11,'Local closure')",[branch2.branch_id]);
 await identity(alice,'authenticated');await assert.rejects(()=>insert('10:00'),/closed on this date/);
 await identity(owner,'authenticated');await db.query('delete from business_branch_exceptions where branch_id=$1',[branch2.branch_id]);await db.query('update business_branches set temporarily_closed=true where branch_id=$1',[branch2.branch_id]);
 await identity(alice,'authenticated');await assert.rejects(()=>insert('10:00'),/Branch is closed/);
 await identity(owner,'authenticated');await db.query('update business_branches set temporarily_closed=false where branch_id=$1',[branch2.branch_id]);
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select public.place_customer_service_booking(gen_random_uuid(),$1,default_branch_id(),$2,current_date+11,'10:00'::time,300,null)",[branchService.item_id,vehicle]),/Published branch service required/);
});
await test('capacity is enforced in database and cancellation releases its resource',async()=>{
 await identity(owner,'authenticated');await db.query("update business_branch_resources set capacity=1 where branch_id=$1 and resource_key='wash'",[branch2.branch_id]);
 await identity(alice,'authenticated');
 const insert=()=>db.query("select public.place_customer_service_booking(gen_random_uuid(),$1,$2,$3,current_date+12,'12:00'::time,300,null)",[branchService.item_id,branch2.branch_id,vehicle]);
 const first=(await insert()).rows[0].place_customer_service_booking;await assert.rejects(insert,/capacity reached/);
 await identity(owner,'authenticated');await db.query("update bookings set status='cancelled' where id=$1",[first.booking_id]);
 await identity(alice,'authenticated');await insert();
 await identity('','postgres');
});
await test('booking clock is branch-local, authenticated and read-only',async()=>{
 await identity(alice,'authenticated');
 const value=await scalar('select public.get_booking_branch_clock($1)',[branch2.branch_id]);
 assert.equal(value.branch_id,branch2.branch_id);
 assert.equal(value.time_zone,'Africa/Cairo');
 assert.match(value.local_today,/^\d{4}-\d{2}-\d{2}$/);
 assert.match(value.local_now,/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_booking_branch_clock($1)',[branch2.branch_id]),/permission denied/);
 await identity('','postgres');
});
await test('audit log is owner-readable and cannot be forged by authenticated users',async()=>{
 await identity(owner,'authenticated');assert.ok(await scalar('select count(*) from business_audit_log')>0);
 await assert.rejects(()=>db.exec("insert into business_audit_log(actor,action,entity) values('fake','fake','fake')"),/permission denied/);
 await identity(alice,'authenticated');assert.equal(await scalar('select count(*) from business_audit_log'),0);
 await identity('','postgres');
});

let review,complaint;
// A narrowly scoped local fixture supplies a pre-existing completed visit for
// review/inspection read tests; it is never used to prove earning or payment.
await identity('','postgres');
const completedBooking=await scalar("insert into bookings(customer_id,vehicle_id,catalog_item_id,branch_id,service_name,booking_date,booking_time,status,assigned_staff_ids,quoted_price) values($1,$2,$3,default_branch_id(),'Local completed fixture',current_date+30,'10:00','completed',array[$4::uuid],150) returning id",[alice,vehicle,service,employee]);
const warrantyBooking=await scalar("insert into bookings(customer_id,vehicle_id,catalog_item_id,branch_id,service_name,booking_date,booking_time,status,assigned_staff_ids,quoted_price) values($1,$2,$3,default_branch_id(),'Local warranty fixture',current_date+31,'10:00','completed',array[$4::uuid],150) returning id",[alice,vehicle,service,employee]);
const warrantyWork=await scalar("insert into business_orders(order_number,customer_id,service_name,booking_id,order_type,branch_id,created_by,status) values('LOCAL-WARRANTY-WORK',$1,'Local warranty fixture',$2,'service',default_branch_id(),$3,'completed') returning order_id",[alice,warrantyBooking,owner]);
await db.query("insert into business_invoices(invoice_id,order_id,service_name,total,branch_id) values('LOCAL-WARRANTY-INVOICE',$1,'Local warranty fixture',150,default_branch_id())",[warrantyWork]);
await test('reviews require own completed service and an assigned employee',async()=>{
 await identity(bob,'authenticated');await assert.rejects(()=>db.query('select save_service_review($1,$2,5,\'Fake\')',[completedBooking,employee]),/Only rate staff/);
 await identity(alice,'authenticated');await assert.rejects(()=>db.query('select save_service_review($1,$2,5,\'Too early\')',[branchBooking.id,employee]),/Only rate staff/);
 await assert.rejects(()=>db.query('select save_service_review($1,$2,5,\'Wrong employee\')',[completedBooking,owner]),/Only rate staff/);
 review=await scalar('select save_service_review($1,$2,4,\'Good service\')',[completedBooking,employee]);
 const retry=await scalar('select save_service_review($1,$2,5,\'Edited review\')',[completedBooking,employee]);assert.equal(review,retry);
 assert.equal(await scalar('select count(*) from employee_service_reviews'),1);
});
await test('public rating averages are real and moderation never changes stars',async()=>{
 await identity(owner,'authenticated');await db.query("select manage_employee_profile($1,'Local employee','Technician',default_branch_id(),true,null,false)",[employee]);
 let directory=await scalar('select employee_directory(null)');assert.equal(directory[0].average_stars,5);assert.equal(directory[0].review_count,1);assert.equal(directory[0].comments.length,0);assert.equal(directory[0].photo_path,null);
 await db.query("select moderate_service_review($1,true,'Reviewed for publication')",[review]);directory=await scalar('select employee_directory(null)');assert.equal(directory[0].comments.length,1);
 await db.query("select moderate_service_review($1,false,'Hidden after moderation')",[review]);directory=await scalar('select employee_directory(null)');assert.equal(directory[0].comments.length,0);assert.equal(directory[0].average_stars,5);
 assert.ok(!JSON.stringify(directory).includes('customer_id'));assert.ok(!JSON.stringify(directory).includes('phone'));
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select moderate_service_review($1,true,'Unauthorized')",[review]),/Owner/);
});
await test('complaints are idempotent and bound to the customer visit',async()=>{
 await identity(bob,'authenticated');await assert.rejects(()=>db.query("select create_customer_complaint(gen_random_uuid(),$1,null,'Not my visit complaint')",[completedBooking]),/not yours/);
 await identity(alice,'authenticated');const request='00000000-0000-4000-8000-000000000099';
 complaint=await scalar("select create_customer_complaint($1,$2,null,'Local test complaint details')",[request,completedBooking]);
 const retry=await scalar("select create_customer_complaint($1,$2,null,'Local test complaint details')",[request,completedBooking]);assert.equal(complaint.complaint_id,retry.complaint_id);
 await identity(bob,'authenticated');assert.equal(await scalar('select count(*) from customer_complaints'),0);assert.equal(await scalar('select count(*) from customer_complaint_events'),0);
 await identity(branchManager,'authenticated');await assert.rejects(()=>db.query("select update_customer_complaint($1,'new','under_review',null,'Cross branch note',false)",[complaint.complaint_id]),/denied/);
});
await test('complaint assignment directory returns minimal names only inside a visible authorized branch',async()=>{
 const careManager='00000000-0000-4000-8000-000000000093';
 await identity('','postgres');
 await db.query('insert into auth.users values($1)',[careManager]);
 await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[careManager]);
 sessionFor.set(careManager,'00000000-0000-4000-8000-000000000110');
 await db.query("insert into staff_profiles(user_id,full_name,role) values($1,'Customer care manager','manager')",[careManager]);
 await db.query('insert into staff_branch_access(user_id,branch_id) values($1,default_branch_id())',[careManager]);
 await identity(owner,'authenticated');
 const ownerDirectory=await scalar('select customer_care_assignment_staff(default_branch_id())');
 assert.ok(ownerDirectory.some(row=>row.user_id===employee));
 assert.ok(!ownerDirectory.some(row=>row.user_id===branchManager),'other branch employees must not be included');
 assert.deepEqual(Object.keys(ownerDirectory[0]).sort(),['full_name','user_id']);
 await identity(careManager,'authenticated');
 const managerDirectory=await scalar('select customer_care_assignment_staff(default_branch_id())');
 assert.ok(managerDirectory.some(row=>row.user_id===employee));
 assert.ok(!managerDirectory.some(row=>row.user_id===branchManager));
 assert.equal(await scalar('select count(*) from staff_profiles where is_active and user_id<>$1',[careManager]),0,'manager must not read other staff through the raw directory');
 await assert.rejects(()=>db.query('select customer_care_assignment_staff($1)',[branch2.branch_id]),/Branch access denied/);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select customer_care_assignment_staff(default_branch_id())'),/Owner or branch manager required|No customer care case/);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select customer_care_assignment_staff(default_branch_id())'),/Owner or branch manager required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.customer_care_assignment_staff(default_branch_id())'),/permission denied/);
 await identity('','postgres');
 assert.equal(await scalar("select has_function_privilege('anon','public.customer_care_assignment_staff(uuid)','execute')"),false);
 await db.query('delete from staff_branch_access where user_id=$1',[careManager]);
 await db.query('delete from staff_profiles where user_id=$1',[careManager]);
 await db.query('delete from auth.users where id=$1',[careManager]);
});
await test('fulfillment courier directory is limited to active staff in an existing permitted branch order',async()=>{
 await identity('','postgres');
 const orderId=await scalar("insert into business_orders(order_number,customer_id,service_name,order_type,branch_id,created_by) values('LOCAL-FULFILLMENT-DIRECTORY-'||gen_random_uuid()::text,$1,'Local delivery assignment fixture','product',$2,'integration_test') returning order_id",[alice,branch2.branch_id]);
 await db.query("insert into business_order_fulfillments(order_id,customer_id,fulfillment_method,delivery_fee,subtotal,discount,total,branch_id) values($1,$2,'pickup',0,50,0,50,$3)",[orderId,alice,branch2.branch_id]);
 await db.query("insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on) values($1,0,0,'EGP',current_date)",[branchManager]);
 await identity(owner,'authenticated');
 const ownerDirectory=await scalar('select fulfillment_assignment_staff($1)',[branch2.branch_id]);
 assert.ok(ownerDirectory.some(row=>row.user_id===branchManager));
 assert.ok(!ownerDirectory.some(row=>row.user_id===employee),'staff outside the order branch must not appear');
 assert.deepEqual(Object.keys(ownerDirectory[0]).sort(),['full_name','user_id']);
 await identity(branchManager,'authenticated');
 await assert.rejects(()=>db.query('select fulfillment_assignment_staff($1)',[branch2.branch_id]),/Booking management permission required/);
 assert.equal(await scalar('select count(*) from business_order_fulfillments where order_id=$1',[orderId]),0,'manager role alone must not expose the branch order queue');
 await assert.rejects(()=>db.query("select update_product_fulfillment($1,'new','new',$2)",[orderId,branchManager]),/Booking management permission required|Fulfillment access denied/);
 assert.equal(await scalar('select count(*) from staff_profiles where is_active and user_id<>$1',[branchManager]),0,'manager must not read other staff profiles');
 assert.equal(await scalar("select private.active_staff_role()='manager' and private.has_live_invoice_session() and auth.uid()=$1",[branchManager]),true,'manager assignment fixture must retain its active authenticated session');
 await identity(owner,'authenticated');
 await db.query("select update_product_fulfillment($1,'new','new',$2)",[orderId,branchManager]);
 await db.query("select update_product_fulfillment($1,'new','confirmed',$2)",[orderId,branchManager]);
 await identity(branchManager,'authenticated');
 assert.equal(await scalar('select count(*) from business_order_fulfillments where order_id=$1',[orderId]),1,'assigned manager can see only their courier order without branch management');
 await db.query("select update_product_fulfillment($1,'confirmed','preparing',$2)",[orderId,branchManager]);
 await assert.rejects(()=>db.query("select update_product_fulfillment($1,'preparing','cancelled',$2)",[orderId,branchManager]),/Courier may only progress assigned delivery/);
 await assert.rejects(()=>db.query("select update_product_fulfillment($1,'preparing','preparing',$2)",[orderId,employee]),/Booking management permission required/);
 const courierAssignmentBefore=await scalar('select assigned_staff_ids from business_orders where order_id=$1',[orderId]);
 const directAssignment=await db.query('update business_orders set assigned_staff_ids=$2 where order_id=$1 returning order_id',[orderId,[employee]]);
 assert.equal(directAssignment.rowCount,0,'manager without booking management cannot update order assignment through the table');
 assert.deepEqual(await scalar('select assigned_staff_ids from business_orders where order_id=$1',[orderId]),courierAssignmentBefore,'denied direct assignment leaves the original courier unchanged');
 await identity('','postgres');
 await db.query("update staff_profiles set permissions='{" + '"booking_management":true' + "}'::jsonb where user_id=$1",[branchManager]);
 await identity(owner,'authenticated');
 await db.query("select update_product_fulfillment($1,'preparing','preparing',null)",[orderId]);
 await identity(branchManager,'authenticated');
 const managerDirectory=await scalar('select fulfillment_assignment_staff($1)',[branch2.branch_id]);
 assert.ok(managerDirectory.some(row=>row.user_id===branchManager));
 assert.ok(!managerDirectory.some(row=>row.user_id===employee));
 assert.equal(await scalar('select private.can_manage_branch_fulfillment($1)',[branch2.branch_id]),true,'explicit booking-management permission unlocks only the assigned branch');
 await db.query("select update_product_fulfillment($1,'preparing','preparing',$2)",[orderId,branchManager]);
 assert.equal(await scalar('select courier_id from business_order_fulfillments where order_id=$1',[orderId]),branchManager,'explicitly authorized manager may assign an eligible same-branch courier');
 await assert.rejects(()=>db.query("select update_product_fulfillment($1,'preparing','preparing',$2)",[orderId,employee]),/Active courier account required/);
 await assert.rejects(()=>db.query('select fulfillment_assignment_staff(default_branch_id())'),/Branch access denied/);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select fulfillment_assignment_staff($1)',[branch2.branch_id]),/Owner or branch manager required|Booking management permission required/);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select fulfillment_assignment_staff($1)',[branch2.branch_id]),/Owner or branch manager required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.fulfillment_assignment_staff($1)',[branch2.branch_id]),/permission denied/);
 await identity('','postgres');
 assert.equal(await scalar("select has_function_privilege('anon','public.fulfillment_assignment_staff(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.fulfillment_assignment_staff(uuid)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.fulfillment_assignment_staff(uuid)','execute')"),true);
 assert.equal(await scalar("select not prosecdef and 'search_path=pg_catalog'=any(proconfig) from pg_proc where oid='public.fulfillment_assignment_staff(uuid)'::regprocedure"),true,'exposed wrapper must remain invoker-only with a fixed path');
 assert.equal(await scalar("select prosecdef and 'search_path=pg_catalog'=any(proconfig) from pg_proc where oid='private.fulfillment_assignment_staff(uuid)'::regprocedure"),true,'private directory reader must use a fixed path');
 assert.equal(await scalar("select has_function_privilege('anon','private.fulfillment_assignment_staff(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','private.can_manage_branch_fulfillment(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.can_manage_branch_fulfillment(uuid)','execute')"),true);
 await db.query('delete from customer_order_notifications where order_id=$1',[orderId]);
 await db.query('delete from business_order_fulfillments where order_id=$1',[orderId]);
 await db.query('delete from business_orders where order_id=$1',[orderId]);
});
await test('complaint status events keep internal notes private',async()=>{
 await identity(owner,'authenticated');await db.query("select update_customer_complaint($1,'new','under_review',$2,'Internal management note',true)",[complaint.complaint_id,employee]);
 await db.query("select update_customer_complaint($1,'under_review','in_progress',$2,'Working on the complaint',false)",[complaint.complaint_id,employee]);
 await identity(alice,'authenticated');assert.equal(await scalar('select count(*) from customer_complaint_events'),2);
 assert.equal(await scalar("select count(*) from customer_complaint_events where note='Internal management note'"),0);
 await assert.rejects(()=>db.query("update customer_complaints set status='closed' where complaint_id=$1",[complaint.complaint_id]),/permission denied/);
 await identity(owner,'authenticated');assert.equal(await scalar('select count(*) from customer_complaint_events'),3);
});
let warrantyRequest;
await test('warranty review request is tied to completed own service and an active receipt',async()=>{
 await identity(bob,'authenticated');await assert.rejects(()=>db.query("select create_customer_warranty_request(gen_random_uuid(),$1,'Not my visit')",[warrantyBooking]),/completed service|receipt/i);
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select create_customer_warranty_request(gen_random_uuid(),$1,'Short')",[warrantyBooking]),/details required/i);
 warrantyRequest=await scalar("select create_customer_warranty_request('00000000-0000-4000-8000-000000000201',$1,'Please review the finish on my completed wash')",[warrantyBooking]);
 assert.equal(warrantyRequest.coverage_decided,false);assert.equal(warrantyRequest.status,'submitted');
 const retry=await scalar("select create_customer_warranty_request('00000000-0000-4000-8000-000000000201',$1,'Please review the finish on my completed wash')",[warrantyBooking]);
 assert.equal(retry.warranty_request_id,warrantyRequest.warranty_request_id);assert.equal(await scalar('select count(*) from customer_warranty_requests'),1);
 const anotherKey=await scalar("select create_customer_warranty_request(gen_random_uuid(),$1,'Please review the finish on my completed wash')",[warrantyBooking]);
 assert.equal(anotherKey.warranty_request_id,warrantyRequest.warranty_request_id);
 await identity(owner,'postgres');await db.query("update business_invoices set status='void' where invoice_id='LOCAL-WARRANTY-INVOICE'");
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select create_customer_warranty_request(gen_random_uuid(),$1,'Please review an inactive receipt')",[warrantyBooking]),/active service receipt/i);
 await identity(owner,'postgres');await db.query("update business_invoices set status='active' where invoice_id='LOCAL-WARRANTY-INVOICE'");
});
await test('warranty decisions are branch-managed, version checked, private when internal, and audited',async()=>{
 await identity(branchManager,'authenticated');await assert.rejects(()=>db.query("select update_customer_warranty_request($1,'submitted','under_review','Unauthorized cross branch update')",[warrantyRequest.warranty_request_id]),/Owner or manager|Branch access denied/i);
 await identity(employee,'authenticated');await assert.rejects(()=>db.query("select update_customer_warranty_request($1,'submitted','under_review','Employee cannot decide this')",[warrantyRequest.warranty_request_id]),/Owner or manager/i);
 await identity(owner,'authenticated');await assert.rejects(()=>db.query("select update_customer_warranty_request($1,'submitted','resolved','Invalid direct transition')",[warrantyRequest.warranty_request_id]),/Invalid warranty review transition/i);
 await db.query("select update_customer_warranty_request($1,'submitted','under_review','Reviewing the completed service',true)",[warrantyRequest.warranty_request_id]);
 await assert.rejects(()=>db.query("select update_customer_warranty_request($1,'submitted','under_review','Stale state should fail')",[warrantyRequest.warranty_request_id]),/changed; refresh/i);
 await identity(alice,'authenticated');assert.equal(await scalar('select count(*) from customer_warranty_request_events where warranty_request_id=$1',[warrantyRequest.warranty_request_id]),1);
 await db.query("select update_customer_warranty_request($1,'under_review','awaiting_customer','Please share one more detail',false)",[warrantyRequest.warranty_request_id]);
 assert.equal(await scalar('select count(*) from customer_warranty_request_events where warranty_request_id=$1',[warrantyRequest.warranty_request_id]),2);
 await identity(owner,'authenticated');assert.ok(await scalar("select count(*) from business_audit_log where entity='customer_warranty_requests' and entity_id=$1",[warrantyRequest.warranty_request_id])>=2);
 await assert.rejects(()=>db.query("update customer_warranty_requests set status='approved' where warranty_request_id=$1",[warrantyRequest.warranty_request_id]),/permission denied/i);
 await identity('','postgres');
});
await test('storage access predicates and approved employee photo policy',async()=>{
 const path=alice+'/'+complaint.complaint_id+'/local.png';
 await identity(alice,'authenticated');
 assert.equal(await scalar('select private.can_read_complaint_object($1)',[path]),true);
 assert.ok(await scalar("select exists(select 1 from pg_policies where schemaname='storage' and tablename='objects' and policyname='Customer uploads own complaint attachments' and with_check like '%can_read_complaint_object%')"));
 // PGlite's Storage RLS implementation rejects the matching policy insert;
 // seed only these in-memory fixture rows as postgres and verify read gates.
 await identity('','postgres');await db.query("insert into storage.objects(bucket_id,name) values('complaint-files',$1)",[path]);
 await identity(bob,'authenticated');assert.equal(await scalar("select count(*) from storage.objects where bucket_id='complaint-files'"),0);
 await identity(owner,'authenticated');assert.equal(await scalar("select count(*) from storage.objects where bucket_id='complaint-files'"),1);
 const photo=employee+'/local.png';await identity('','postgres');await db.query("insert into storage.objects(bucket_id,name) values('staff-photos',$1)",[photo]);await identity(owner,'authenticated');
 await db.query("select manage_employee_profile($1,'Local employee','Technician',default_branch_id(),true,$2,true)",[employee,photo]);
 await identity(alice,'authenticated');assert.equal(await scalar("select count(*) from storage.objects where bucket_id='staff-photos'"),1);
 await identity('','postgres');
});

const shiftRequest='00000000-0000-4000-8000-000000000110';
await identity('','postgres');await db.exec("insert into business_invoices(invoice_id,service_name,total) values('SHIFT-CASH','Synthetic',100),('SHIFT-ELECTRONIC','Synthetic',50)");
await test('shift opening requires branch cashier permission and is idempotent',async()=>{
 await identity(alice,'authenticated');await assert.rejects(()=>db.query('select open_cashier_shift($1,default_branch_id(),100)',[shiftRequest]),/permission/);
 await identity(employee,'authenticated');await assert.rejects(()=>db.query('select open_cashier_shift($1,default_branch_id(),100)',[shiftRequest]),/permission/);
 await identity(owner,'authenticated');assert.equal(await scalar('select open_cashier_shift($1,default_branch_id(),100)',[shiftRequest]),shiftRequest);
 assert.equal(await scalar('select open_cashier_shift($1,default_branch_id(),100)',[shiftRequest]),shiftRequest);
});
await test('invoice payments are computed server-side and recorded once',async()=>{
 await identity(owner,'authenticated');const request='00000000-0000-4000-8000-000000000111';
 const first=await scalar("select record_shift_payment($1,$2,'SHIFT-CASH','sale','cash')",[request,shiftRequest]);
 const retry=await scalar("select record_shift_payment(gen_random_uuid(),$1,'SHIFT-CASH','sale','cash')",[shiftRequest]);assert.equal(first,retry);
 await assert.rejects(()=>db.query("select record_shift_payment(gen_random_uuid(),$1,'SHIFT-ELECTRONIC','sale','electronic')",[shiftRequest]),/verified gateway confirmation|manual recording is unavailable/i);
 assert.equal(await scalar('select count(*) from business_payment_events where shift_id=$1',[shiftRequest]),1);
 await identity('','postgres');await assert.rejects(()=>db.exec("update business_invoices set total=200 where invoice_id='SHIFT-CASH'"),/immutable/);
});
await test('cash tender RPC retries exactly once and rejects changed request or tender',async()=>{
 const shift='00000000-0000-4000-8000-000000000121';
 const draft='00000000-0000-4000-8000-000000000122';
 const order='00000000-0000-4000-8000-000000000123';
 const branch='00000000-0000-4000-8000-000000000127';
 const invoice='CASH-TENDER-RETRY';
 const issueRequest='00000000-0000-4000-8000-000000000124';
 const payment='00000000-0000-4000-8000-000000000125';
 await identity(owner,'postgres');
 await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع محلي','Local test branch',false)",[branch]);
 await identity(owner,'authenticated');
 await db.query('select public.open_cashier_shift($1,$2,20)',[shift,branch]);
 await identity(owner,'postgres');
 await db.exec(`begin;
   insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote)
   values('${draft}','${owner}','${branch}',1,'{}'::jsonb,'{}'::jsonb);
   insert into private.cashier_draft_subjects(draft_id,actor_id,branch_id,draft_version,version,subject_kind,subject_id,car_id,subject_snapshot)
   values('${draft}','${owner}','${branch}',1,1,'app_customer','${alice}','${vehicle}','{\"kind\":\"app_customer\"}'::jsonb);
   insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid)
   values('${issueRequest}','${owner}','{}'::jsonb,'${draft}','${invoice}','${order}','${branch}',
     '{\"total\":100,\"invoice_discount_exact\":0}'::jsonb,'{\"kind\":\"app_customer\"}'::jsonb,txid_current());
   insert into public.business_orders(order_id,order_number,customer_id,service_name,branch_id,created_by)
   values('${order}','${invoice}','${alice}','QA synthetic cash sale','${branch}','${owner}');
   insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by)
   values('${invoice}','${order}','QA synthetic cash sale',100,0,'product','cash_on_receipt',0,0,'[]'::jsonb,'${branch}','${owner}');
   commit;`);
 await identity(owner,'authenticated');
 const first=await scalar('select public.confirm_cashier_cash_payment_with_tender($1,$2,$3,120,null::numeric,null::text)',[payment,shift,invoice]);
 const retry=await scalar('select public.confirm_cashier_cash_payment_with_tender($1,$2,$3,120,null::numeric,null::text)',[payment,shift,invoice]);
 assert.equal(first.payment_id,payment);assert.deepEqual(retry,first);
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='cashier_payment_duplicate_attempt' and entity_id=$1",[invoice])),1,'exact full-cash retries are audited without a second collection');
 await assert.rejects(()=>db.query('select public.confirm_cashier_cash_payment_with_tender($1,$2,$3,121,null::numeric,null::text)',[payment,shift,invoice]),/different or incomplete tender evidence/);
 await assert.rejects(()=>db.query("select public.confirm_cashier_cash_payment_with_tender('00000000-0000-4000-8000-000000000126',$1,$2,120,null::numeric,null::text)",[shift,invoice]),/different or incomplete tender evidence/);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from public.business_payment_events where invoice_id=$1 and event_type=\'sale\'',[invoice])),1);
 assert.equal(Number(await scalar('select count(*) from private.cashier_cash_tender_details where invoice_id=$1',[invoice])),1);
 assert.equal(Number(await scalar('select total from public.business_invoices where invoice_id=$1',[invoice])),100);
 assert.equal(Number((await scalar('select private.cashier_shift_totals($1)',[shift])).expected_cash),120);
 const publicTotals=await scalar('select public.cashier_shift_totals($1)',[shift]);
 assert.equal(Number(publicTotals.expected_cash),120,'the public cashier/owner path stays functional');
 const tenderDetail=await scalar('select public.get_cashier_cash_tender($1)',[invoice]);
 assert.equal(tenderDetail.exists,true);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select public.cashier_shift_totals($1)',[shift]),/Shift access denied/,
  'a signed-in customer cannot use another actor\'s shift identifier');
 await assert.rejects(()=>db.query('select private.cashier_shift_totals($1)',[shift]),/Shift access denied/,
  'direct execution of the private calculator is guarded too');
 await assert.rejects(()=>db.query('select public.get_cashier_cash_tender($1)',[invoice]),/Current authorized cashier session required/);
 await assert.rejects(()=>db.query('select private.get_cashier_cash_tender($1)',[invoice]),/Current authorized cashier session required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.cashier_shift_totals($1)',[shift]),/permission denied/,
  'anonymous callers cannot inspect shift totals');
 await identity('','postgres');
});
await test('cash installments stay separate, are idempotent, and settle one invoice once',async()=>{
 const branch='00000000-0000-4000-8000-000000000131',shift='00000000-0000-4000-8000-000000000132';
 const draft='00000000-0000-4000-8000-000000000133',order='00000000-0000-4000-8000-000000000134';
 const invoice='INSTALLMENT-CASH-LOCAL',issueRequest='00000000-0000-4000-8000-000000000135';
 const partOne='00000000-0000-4000-8000-000000000136',partTwo='00000000-0000-4000-8000-000000000137';
 await identity(owner,'postgres');
 await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع دفعات','Installment test',false)",[branch]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[owner,branch]);
 await identity(owner,'authenticated');await db.query('select public.open_cashier_shift($1,$2,10)',[shift,branch]);
 await identity(owner,'postgres');
 await db.exec('begin');
 await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}','{}')",[draft,owner,branch]);
 await db.query("insert into private.cashier_draft_subjects(draft_id,actor_id,branch_id,draft_version,version,subject_kind,subject_id,car_id,subject_snapshot) values($1,$2,$3,1,1,'app_customer',$4,$5,'{\"kind\":\"app_customer\"}')",[draft,owner,branch,alice,vehicle]);
 await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,'{\"total\":100,\"invoice_discount_exact\":0}','{\"kind\":\"app_customer\"}',txid_current())",[issueRequest,owner,draft,invoice,order,branch]);
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,branch_id,created_by) values($1,$2,$3,'QA cash installment',$4,$5)",[order,invoice,alice,branch,owner]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by) values($1,$2,'QA cash installment',100,0,'product','cash_on_receipt',0,0,'[]',$3,$4)",[invoice,order,branch,owner]);
 await db.exec('commit');
 await identity(owner,'authenticated');
 const first=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',40,50,null,null,false,null)",[partOne,shift,invoice]);
 const retry=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',40,50,null,null,false,null)",[partOne,shift,invoice]);
 assert.deepEqual(retry,first);assert.equal(first.payment_status,'partially_paid');assert.equal(first.collected_amount,40);assert.equal(first.remaining_amount,60);assert.equal(first.change_given,10);assert.equal(first.sale_recorded,false);
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='cashier_payment_duplicate_attempt' and entity_id=$1",[invoice])),1,'exact installment retries are auditable without creating a second collection');
 await assert.rejects(()=>db.query("select public.record_cashier_installment($1,$2,$3,'cash',41,50,null,null,false,null)",[partOne,shift,invoice]),/already used with different details/);
 await assert.rejects(()=>db.query("select public.record_cashier_installment($1,$2,$3,'cash',61,61,null,null,false,null)",[partTwo,shift,invoice]),/exceeds the current balance/);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice])),0);
 const partialState=await scalar('select public.get_cashier_checkout_state($1,$2)',[branch,draft]);
 assert.equal(partialState.invoice.payment_status,'partially_paid');assert.equal(partialState.invoice.remaining_amount,60);assert.equal(partialState.invoice.payment_parts.length,1);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select public.get_cashier_checkout_state($1,$2)',[branch,draft]),/Current authorized cashier session required/);
 await assert.rejects(()=>db.query('select private.get_cashier_checkout_state($1,$2)',[branch,draft]),/Current authorized cashier session required/);
 await identity(owner,'authenticated');
 // Invoice-document resolution requires a live cashier PIN session. The local
 // integration fixture has none, so validate the authenticated checkout state.
 await identity('','postgres');
 await assert.rejects(()=>db.query("update public.business_orders set status='cancelled' where order_id=$1",[order]),/Collected installments must be refunded|Use canonical refund/);
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query('select * from private.cashier_invoice_payment_parts where invoice_id=$1',[invoice]),/permission denied/);
 await assert.rejects(()=>db.query("select public.preview_cashier_refund_lines($1,'[{\"line_id\":\"local-line\",\"quantity\":1,\"restock\":false}]'::jsonb)",[invoice]),/Confirmed cash payment required|Confirmed collection or actual zero visit coverage required/);
 const second=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',60,60,null,null,false,null)",[partTwo,shift,invoice]);
 assert.equal(second.payment_status,'paid');assert.equal(second.sale_recorded,true);assert.equal(second.remaining_amount,0);
 await identity('','postgres');
 assert.equal(Number(await scalar("select count(*) from private.cashier_invoice_payment_parts where invoice_id=$1",[invoice])),2);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice])),1);
 assert.equal(Number(await scalar('select amount from public.business_payment_events where invoice_id=$1 and event_type=\'sale\'',[invoice])),100);
 assert.equal(Number(await scalar('select total from public.business_invoices where invoice_id=$1',[invoice])),100);
 await identity(owner,'authenticated');
 const settledState=await scalar('select public.get_cashier_checkout_state($1,$2)',[branch,draft]);
 assert.equal(settledState.invoice.payment_status,'paid');assert.equal(settledState.invoice.payment_method,'cash');assert.equal(settledState.invoice.remaining_amount,0);
 await identity(owner,'authenticated');
 const totals=await scalar('select public.cashier_shift_totals($1)',[shift]);assert.equal(totals.cash_payments_net,100);assert.equal(totals.expected_cash,110);assert.equal(totals.cash_tendered_total,110);assert.equal(totals.change_given_total,10);
});
await test('outstanding installment returns are idempotent, capped, shift-linked and do not become sales',async()=>{
 const branch='00000000-0000-4000-8000-000000000151',shift='00000000-0000-4000-8000-000000000152';
 const draft='00000000-0000-4000-8000-000000000153',order='00000000-0000-4000-8000-000000000154';
 const invoice='INSTALLMENT-RETURN-LOCAL',issueRequest='00000000-0000-4000-8000-000000000155';
 const part='00000000-0000-4000-8000-000000000156',refund='00000000-0000-4000-8000-000000000157',settlement='00000000-0000-4000-8000-000000000158';
 await identity(owner,'postgres');await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع استرداد','Refund test branch',false)",[branch]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[owner,branch]);
 await identity(owner,'authenticated');await db.query('select public.open_cashier_shift($1,$2,20)',[shift,branch]);
 await identity(owner,'postgres');await db.exec('begin');
 await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}','{}')",[draft,owner,branch]);
 await db.query("insert into private.cashier_draft_subjects(draft_id,actor_id,branch_id,draft_version,version,subject_kind,subject_id,car_id,subject_snapshot) values($1,$2,$3,1,1,'app_customer',$4,$5,'{\"kind\":\"app_customer\"}')",[draft,owner,branch,alice,vehicle]);
 await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,'{\"total\":100,\"invoice_discount_exact\":0}','{\"kind\":\"app_customer\"}',txid_current())",[issueRequest,owner,draft,invoice,order,branch]);
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,branch_id,created_by) values($1,$2,$3,'QA installment refund',$4,$5)",[order,invoice,alice,branch,owner]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by) values($1,$2,'QA installment refund',100,0,'product','cash_on_receipt',0,0,'[]',$3,$4)",[invoice,order,branch,owner]);await db.exec('commit');
 await identity(owner,'authenticated');
 const collected=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',40,40,null,null,false,null)",[part,shift,invoice]);
 assert.equal(collected.remaining_amount,60);assert.equal(collected.sale_recorded,false);
 const quote=await scalar("select public.preview_cashier_installment_refund($1,'cash',15)",[invoice]);
 assert.equal(quote.quote_only,true);assert.equal(quote.remaining_balance_after,75);assert.equal(quote.financial_event_created,false);
 const returned=await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'cash',15,'Customer changed service', $4,false)",[refund,shift,invoice,quote.quote_hash]);
 assert.equal(returned.event_type,'collection_refund');assert.equal(returned.sales_refund,false);assert.equal(returned.remaining_balance,75);
 assert.deepEqual(await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'cash',15,'Customer changed service',$4,false)",[refund,shift,invoice,quote.quote_hash]),returned);
 await assert.rejects(()=>db.query("select public.preview_cashier_installment_refund($1,'cash',26)",[invoice]),/Refund exceeds unreturned collected amount/);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice])),0);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='collection_refund'",[invoice])),1);
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where entity_id=$1 and action='cashier_installment_refund' and reason='Customer changed service'",[invoice])),1);
 const ownerState=await scalar('select public.get_cashier_checkout_state($1,$2)',[branch,draft]);
 assert.equal(ownerState.invoice.payment_status,'partially_paid');assert.equal(ownerState.invoice.collected_amount,25);assert.equal(ownerState.invoice.remaining_amount,75);
 const shiftState=await scalar('select public.cashier_shift_totals($1)',[shift]);assert.equal(shiftState.installment_cash_collected,25);assert.equal(shiftState.cash_payments_net,25);assert.equal(shiftState.expected_cash,45);
 const cairoDay=await scalar("select (now() at time zone 'Africa/Cairo')::date::text");const nextDay=new Date(Date.parse(`${cairoDay}T00:00:00Z`)+86400000).toISOString().slice(0,19);
 const report=await scalar("select public.get_admin_console($1::timestamp,$2::timestamp,$3,null,null,null,'')",[`${cairoDay}T00:00:00`,nextDay,branch]);
 assert.equal(report.installment_collection_refunds.filter(x=>x.invoice_id===invoice).length,1);assert.equal(report.collection_refunds.cash,15);assert.equal(report.report.installment_cash_collected,25);assert.equal(report.report.installment_outstanding,75);
 const completed=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',75,75,null,null,false,null)",[settlement,shift,invoice]);
 assert.equal(completed.sale_recorded,true);assert.equal(completed.method_summary.cash,100);
 await identity('','postgres');assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice])),1);assert.equal(Number(await scalar("select amount from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice])),100);assert.equal(Number(await scalar('select total from public.business_invoices where invoice_id=$1',[invoice])),100);
});
await test('fully returned unsettled invoice is eligible for cancellation but direct void remains guarded',async()=>{
 const branch='00000000-0000-4000-8000-000000000171',shift='00000000-0000-4000-8000-000000000172';
 const draft='00000000-0000-4000-8000-000000000173',order='00000000-0000-4000-8000-000000000174';
 const invoice='INSTALLMENT-CANCEL-LOCAL',issueRequest='00000000-0000-4000-8000-000000000175';
 const part='00000000-0000-4000-8000-000000000176',refund='00000000-0000-4000-8000-000000000177';
 await identity(owner,'postgres');
 await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع إلغاء','Cancellation test',false)",[branch]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[owner,branch]);
 await identity(owner,'authenticated'); await db.query('select public.open_cashier_shift($1,$2,20)',[shift,branch]);
 await identity(owner,'postgres'); await db.exec('begin');
 await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}','{}')",[draft,owner,branch]);
 await db.query("insert into private.cashier_draft_subjects(draft_id,actor_id,branch_id,draft_version,version,subject_kind,subject_id,car_id,subject_snapshot) values($1,$2,$3,1,1,'app_customer',$4,$5,'{\"kind\":\"app_customer\"}')",[draft,owner,branch,alice,vehicle]);
 await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,'{\"total\":100,\"invoice_discount_exact\":0}','{\"kind\":\"app_customer\"}',txid_current())",[issueRequest,owner,draft,invoice,order,branch]);
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,branch_id,created_by) values($1,$2,$3,'QA installment cancellation',$4,$5)",[order,invoice,alice,branch,owner]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by) values($1,$2,'QA installment cancellation',100,0,'product','cash_on_receipt',0,0,'[]',$3,$4)",[invoice,order,branch,owner]);
 await db.exec('commit');
 await identity(owner,'authenticated');
 const collected=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',30,30,null,null,false,null)",[part,shift,invoice]);
 assert.equal(collected.remaining_amount,70);
 const quote=await scalar("select public.preview_cashier_installment_refund($1,'cash',30)",[invoice]);
 await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'cash',30,'QA service cancelled',$4,false)",[refund,shift,invoice,quote.quote_hash]);
 await identity(owner,'postgres');
 assert.equal(await scalar('select private.cashier_invoice_installments_fully_returned($1)',[invoice]),true);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice])),0);
 await identity(owner,'postgres');
 await assert.rejects(()=>db.query("update public.business_invoices set status='void' where invoice_id=$1",[invoice]),/Use canonical refund or cancellation/);
 const shiftTotals=await scalar('select public.cashier_shift_totals($1)',[shift]);
 assert.equal(shiftTotals.installment_cash_collected,0); assert.equal(shiftTotals.cash_payments_net,0);
 assert.equal(Number(await scalar('select total from public.business_invoices where invoice_id=$1',[invoice])),100);
});
await test('authorized service cancellation voids a fully returned installment invoice once',async()=>{
 const branch='00000000-0000-4000-8000-000000000190',serviceCopy='00000000-0000-4000-8000-000000000191';
 const cancellationVehicle='00000000-0000-4000-8000-000000000818';
 const shift='00000000-0000-4000-8000-000000000181';
 const draft='00000000-0000-4000-8000-000000000182';
 const parent='00000000-0000-4000-8000-000000000183',child='00000000-0000-4000-8000-000000000184';
 const booking='00000000-0000-4000-8000-000000000185',invoice='SERVICE-CANCEL-RETURN-LOCAL';
 const issue='00000000-0000-4000-8000-000000000186',part='00000000-0000-4000-8000-000000000187';
 const refund='00000000-0000-4000-8000-000000000188',cancel='00000000-0000-4000-8000-000000000189';
 const wallet='00000000-0000-4000-8000-000000000192',earningPolicy='00000000-0000-4000-8000-000000000193';
 const spendingPolicy='00000000-0000-4000-8000-000000000194',intent='00000000-0000-4000-8000-000000000195';
 const reservation='00000000-0000-4000-8000-000000000196';
 await identity(owner,'postgres');
 await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع إلغاء','Cancellation test',false)",[branch]);
 await db.query("insert into public.staff_branch_access(user_id,branch_id) values($1,$2)",[owner,branch]);
 await db.query("insert into public.vehicles(id,customer_id,brand,model,plate_number,vehicle_class_code) values($1,$2,'Synthetic','Cancellation test vehicle','QA-CANCEL-RETURN','sedan')",[cancellationVehicle,alice]);
 await db.query(`update public.business_branch_hours target set is_open=source.is_open,opens_at=source.opens_at,closes_at=source.closes_at from public.business_branch_hours source where target.branch_id=$1::uuid and source.branch_id=default_branch_id() and target.weekday=source.weekday`,[branch]);
 await db.query(`insert into public.business_catalog_items select (jsonb_populate_record(null::public.business_catalog_items,to_jsonb(c)||jsonb_build_object('item_id',$1::uuid,'branch_id',$2::uuid,'name',c.name||' QA cancellation'))).* from public.business_catalog_items c where item_id=$3::uuid`,[serviceCopy,branch,service]);
 await db.query(`insert into private.business_service_vehicle_prices select (jsonb_populate_record(null::private.business_service_vehicle_prices,to_jsonb(p)||jsonb_build_object('item_id',$1::uuid,'branch_id',$2::uuid))).* from private.business_service_vehicle_prices p where item_id=$3::uuid and branch_id=default_branch_id()`,[serviceCopy,branch,service]);
 await identity(owner,'authenticated'); await db.query('select public.open_cashier_shift($1,$2,20)',[shift,branch]);
 await identity(owner,'postgres'); await db.exec('begin');
 const quoteJson={arithmetic_version:'cashier_tax_v2',total:300,invoice_discount_exact:0,lines:[{line_id:'svc-line',item_type:'service',item_id:serviceCopy,quantity:1,unit_price:150,base_before_discount_exact:150,refundable_amount:150,tax_amount_exact:0,item_discount_exact:0,invoice_discount_exact:0},{line_id:'prod-line',item_type:'product',item_id:null,quantity:1,unit_price:150,base_before_discount_exact:150,refundable_amount:150,tax_amount_exact:0,item_discount_exact:0,invoice_discount_exact:0}]};
 await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}',$4::jsonb)",[draft,owner,branch,JSON.stringify(quoteJson)]);
 await db.query("insert into private.cashier_draft_subjects(draft_id,actor_id,branch_id,draft_version,version,subject_kind,subject_id,car_id,subject_snapshot) values($1,$2,$3,1,1,'app_customer',$4,$5,'{\"kind\":\"app_customer\"}')",[draft,owner,branch,alice,vehicle]);
 await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,$7::jsonb,'{\"kind\":\"app_customer\"}',txid_current())",[issue,owner,draft,invoice,parent,branch,JSON.stringify(quoteJson)]);
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,order_type,branch_id,created_by) values($1,$2,$3,'QA wash','mixed',$4,$5)",[parent,invoice,alice,branch,owner]);
 await db.query("insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status) values($1,$2,$3,$4,$5,'QA wash',current_date+2,'12:00','confirmed')",[booking,alice,branch,cancellationVehicle,serviceCopy]);
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,booking_id,order_type,branch_id,created_by) values($1,$2,$3,'QA wash',$4,'service',$5,$6)",[child,'WORK-CANCEL-LOCAL',alice,booking,branch,owner]);
 await db.query("insert into private.cashier_service_worklines(order_id,booking_id,invoice_id,line_id,unit_number,branch_id,item_id,base_before_discount_exact,allocated_payable,creator_xid) values($1,$2,$3,'svc-line',1,$4,$5,150,150,txid_current())",[child,booking,invoice,branch,serviceCopy]);
 await db.query("insert into public.business_order_items(order_id,item_id,item_name,quantity,unit_price,subtotal) values($1,$2,'QA wash',1,150,150)",[child,serviceCopy]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by,commission_model) values($1,$2,'QA wash with product',300,0,'mixed','cash_on_receipt',0,0,'[]',$3,$4,'cashier_frozen_lines')",[invoice,parent,branch,owner]);
 await db.query("insert into private.mixed_points_wallets(wallet_id,branch_id,subject_kind,subject_id) values($1,$2,'app_customer',$3)",[wallet,branch,alice]);
 await db.query("insert into private.mixed_points_policy_versions(version_id,branch_id,version,rules,reason,actor_id) values($1,$3,1,'{}','Synthetic QA cancellation wallet',$4),($2,$3,2,'{}','Synthetic QA cancellation wallet',$4)",[earningPolicy,spendingPolicy,branch,owner]);
 await db.query("insert into private.cashier_loyalty_draft_intents(request_id,actor_id,branch_id,draft_id,draft_version,binding_version,witness,fingerprint,created_at,expires_at) values($1,$2,$3,$4,1,1,'{}',repeat('a',64),clock_timestamp(),clock_timestamp()+interval '10 minutes')",[intent,owner,branch,draft]);
 await db.query("insert into private.mixed_points_reservations(request_id,actor_id,wallet_id,intent_id,earning_policy_id,spending_policy_id,points,quote,fingerprint,expires_at) values($1,$2,$3,$4,$5,$6,10,'{}',repeat('a',64),clock_timestamp()+interval '10 minutes')",[reservation,owner,wallet,intent,earningPolicy,spendingPolicy]);
 await db.query('insert into private.mixed_points_invoice_bindings(invoice_id,reservation_id) values($1,$2)',[invoice,reservation]);
 await db.exec('commit');
 await identity(owner,'authenticated');
 await scalar("select public.record_cashier_installment($1,$2,$3,'cash',150,150,null,null,false,null)",[part,shift,invoice]);
 const quote=await scalar("select public.preview_cashier_installment_refund($1,'cash',150)",[invoice]);
 await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'cash',150,'Service cancelled in QA',$4,false)",[refund,shift,invoice,quote.quote_hash]);
 const checkout=await scalar('select public.get_cashier_checkout_state($1,$2)',[branch,draft]);
 const cancellable=checkout.work.find(row=>row.order_id===child);
 assert.ok(cancellable);assert.equal(cancellable.can_cancel,true);assert.equal(cancellable.can_cancel_unpaid,false);
 assert.equal(checkout.invoice.payment_status,'unpaid');
 const result=await scalar("select public.cancel_cashier_service($1,$2,'received','QA cancellation after full collection return',false)",[cancel,child]);
 assert.equal(result.invoice_voided,true);assert.equal(result.collection_returns_reconciled,true);assert.equal(result.amount_due_after,0);
 assert.deepEqual(await scalar("select public.cancel_cashier_service($1,$2,'received','QA cancellation after full collection return',false)",[cancel,child]),result);
 await identity(owner,'postgres');
 assert.equal(await scalar('select status from public.business_invoices where invoice_id=$1',[invoice]),'void');
 assert.equal(await scalar('select status from public.business_orders where order_id=$1',[child]),'cancelled');
 assert.equal(await scalar('select status from public.bookings where id=$1',[booking]),'cancelled');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice])),0);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='collection_refund'",[invoice])),1);
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where entity_id=$1 and action='cashier_installment_invoice_void'",[invoice])),1);
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_reservation_releases where reservation_id=$1',[reservation])),1);
 assert.equal(await scalar('select private.mixed_points_hold_live($1)',[reservation]),false);
 await identity(owner,'authenticated');
 const cancelledCheckout=await scalar('select public.get_cashier_checkout_state($1,$2)',[branch,draft]);
 assert.equal(cancelledCheckout.invoice.payment_status,'cancelled');
 assert.equal(Number(cancelledCheckout.invoice.net_collected),0);
 assert.equal(Number(cancelledCheckout.invoice.remaining_amount),0);
 const shiftAfterCancel=await scalar('select public.cashier_shift_totals($1)',[shift]);
 assert.equal(shiftAfterCancel.cash_payments_net,0);assert.equal(shiftAfterCancel.installment_cash_collected,0);assert.equal(shiftAfterCancel.expected_cash,20);
 const day=await scalar("select (now() at time zone 'Africa/Cairo')::date::text");
 const nextDay=new Date(Date.parse(`${day}T00:00:00Z`)+86400000).toISOString().slice(0,19);
 const report=await scalar("select public.get_admin_console($1::timestamp,$2::timestamp,$3,null,null,null,'')",[`${day}T00:00:00`,nextDay,branch]);
 assert.equal(report.installment_collection_refunds.filter(row=>row.invoice_id===invoice).length,1);
 assert.equal(report.collection_refunds.cash,150);assert.equal(report.report.installment_cash_collected,0);assert.equal(report.report.installment_outstanding,0);
});
await test('card installment return is refused until QA simulation is explicitly enabled and remains a distinct return event',async()=>{
 const branch='00000000-0000-4000-8000-000000000161',shift='00000000-0000-4000-8000-000000000162';
 const draft='00000000-0000-4000-8000-000000000163',order='00000000-0000-4000-8000-000000000164';
 const invoice='INSTALLMENT-CARD-RETURN-LOCAL',issueRequest='00000000-0000-4000-8000-000000000165';
 const partCard='00000000-0000-4000-8000-000000000166',refund='00000000-0000-4000-8000-000000000167';
 await identity(owner,'postgres');await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع رد بطاقة','Card refund test branch',false)",[branch]);await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[owner,branch]);await db.query('update private.card_terminal_runtime set manual_enabled=true where singleton');
 await identity(owner,'authenticated');await db.query('select public.open_cashier_shift($1,$2,0)',[shift,branch]);
 await identity(owner,'postgres');await db.exec('begin');await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}','{}')",[draft,owner,branch]);await db.query("insert into private.cashier_draft_subjects(draft_id,actor_id,branch_id,draft_version,version,subject_kind,subject_id,car_id,subject_snapshot) values($1,$2,$3,1,1,'app_customer',$4,$5,'{\"kind\":\"app_customer\"}')",[draft,owner,branch,alice,vehicle]);await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,'{\"total\":100,\"invoice_discount_exact\":0}','{\"kind\":\"app_customer\"}',txid_current())",[issueRequest,owner,draft,invoice,order,branch]);await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,branch_id,created_by) values($1,$2,$3,'QA card installment refund',$4,$5)",[order,invoice,alice,branch,owner]);await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by) values($1,$2,'QA card installment refund',100,0,'product','cash_on_receipt',0,0,'[]',$3,$4)",[invoice,order,branch,owner]);await db.exec('commit');
 await identity(owner,'authenticated');await scalar("select public.record_cashier_installment($1,$2,$3,'card_terminal',50,0,'QA-TERM-1','REF-CARD-RET-1',true,'en')",[partCard,shift,invoice]);
 const quote=await scalar("select public.preview_cashier_installment_refund($1,'card_terminal',20)",[invoice]);
 await assert.rejects(()=>db.query("select public.confirm_cashier_installment_refund($1,$2,$3,'card_terminal',20,'QA card return',$4,false)",[refund,shift,invoice,quote.quote_hash]),/provider-confirmed refund|QA simulation is disabled/);
 await identity(owner,'postgres');await db.query('update private.cashier_installment_refund_policy set qa_card_simulation_enabled=true where singleton');await identity(owner,'authenticated');
 const receipt=await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'card_terminal',20,'QA simulated provider return',$4,true)",[refund,shift,invoice,quote.quote_hash]);
 assert.equal(receipt.qa_simulation,true);assert.equal(receipt.provider_status,'qa_simulated_success');assert.equal(receipt.remaining_balance,70);
 await identity(owner,'authenticated');
 const replay=await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'card_terminal',20,'QA simulated provider return',$4,true)",[refund,shift,invoice,quote.quote_hash]);assert.deepEqual(replay,receipt);
 await assert.rejects(()=>db.query("select public.confirm_cashier_installment_refund($1,$2,$3,'card_terminal',21,'QA simulated provider return',$4,true)",[refund,shift,invoice,quote.quote_hash]),/used with different details/);
 await identity('','postgres');assert.equal(await scalar("select event_type from public.business_payment_events where payment_id=$1",[refund]),'collection_refund');
 assert.equal(Number(await scalar("select amount from public.business_payment_events where payment_id=$1",[refund])),20);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice])),0);
});
await test('cash and verified terminal installments settle one mixed sale and split shift totals',async()=>{
 const branch='00000000-0000-4000-8000-000000000141',shift='00000000-0000-4000-8000-000000000142';
 const draft='00000000-0000-4000-8000-000000000143',order='00000000-0000-4000-8000-000000000144';
 const invoice='INSTALLMENT-MIXED-LOCAL',issueRequest='00000000-0000-4000-8000-000000000145';
 const partCash='00000000-0000-4000-8000-000000000146',partCard='00000000-0000-4000-8000-000000000147';
 await identity(owner,'postgres');await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'فرع مختلط','Mixed test branch',false)",[branch]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[owner,branch]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[employee,branch]);
 // Local-only synthetic tax review fixture. This is not a legal classification
 // or a Staging/production setting; it exercises the regular fail-closed gate.
 const localTaxProposal='00000000-0000-4000-8000-000000000204';
 await db.query("insert into private.owner_tax_registration_status(branch_id,version,registration_status,reason,actor_id) values($1,1,'registered','Synthetic local integration fixture only',$2) on conflict(branch_id) do update set version=excluded.version,registration_status=excluded.registration_status,reason=excluded.reason,actor_id=excluded.actor_id,updated_at=clock_timestamp()",[branch,owner]);
 await db.query("insert into private.owner_tax_defaults(branch_id,version,display_mode,default_rate,actor_id) values($1,1,'exclusive',5,$2)",[branch,owner]);
 await db.query("insert into private.owner_tax_proposals(proposal_id,branch_id,item_id,base_version,spec,actor_id) values($1,$2,$3,0,'{\"tax_mode\":\"exclusive\",\"rate_percent\":5,\"eta_subtype\":\"V009\",\"legal_basis\":\"Synthetic local-only integration fixture\",\"evidence_reference\":\"local-test-only\"}',$4)",[localTaxProposal,branch,service,owner]);
 await db.query("insert into private.owner_tax_reviews(review_id,proposal_id,decision,reason,actor_id,session_id) values('00000000-0000-4000-8000-000000000205',$1,'approve','Synthetic local integration fixture only',$2,$3)",[localTaxProposal,owner,sessionFor.get(owner)]);
 await db.query("insert into private.owner_tax_active(branch_id,item_id,version,proposal_id,actor_id) values($1,$2,1,$3,$4)",[branch,service,localTaxProposal,owner]);
 // Additional catalog lines used only by the local original-invoice loyalty
 // scenario below. Prices/classifications are explicit synthetic fixtures.
 const bookingService='00000000-0000-4000-8000-000000000296';
 const bookingAddonService='00000000-0000-4000-8000-000000000297';
 const bookingServiceTax='00000000-0000-4000-8000-000000000298';
 const bookingAddonTax='00000000-0000-4000-8000-000000000299';
 const bookingServiceReview='00000000-0000-4000-8000-000000000300';
 const bookingAddonReview='00000000-0000-4000-8000-000000000301';
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,is_active,is_public,resource_key,duration_minutes) values($1,$3,'service','QA booking service','QA booking service',150,true,true,'wash',10),($2,$3,'service','QA booking add-on','QA booking add-on',80,true,true,'polish',10)",[bookingService,bookingAddonService,branch]);
 await db.query("insert into private.business_service_vehicle_prices(branch_id,item_id,class_code,price,updated_by) values($1,$2,'sedan',150,$3),($1,$4,'sedan',80,$3)",[branch,bookingService,owner,bookingAddonService]);
 for(const [item,proposal,review] of [[bookingService,bookingServiceTax,bookingServiceReview],[bookingAddonService,bookingAddonTax,bookingAddonReview]]){
  await db.query("insert into private.owner_tax_proposals(proposal_id,branch_id,item_id,base_version,spec,actor_id) values($1,$2,$3,0,'{\"tax_mode\":\"exclusive\",\"rate_percent\":5,\"eta_subtype\":\"V009\",\"legal_basis\":\"Synthetic local-only points test fixture\",\"evidence_reference\":\"local-test-only\"}',$4)",[proposal,branch,item,owner]);
  await db.query("insert into private.owner_tax_reviews(review_id,proposal_id,decision,reason,actor_id,session_id) values($1,$2,'approve','Synthetic local-only points test fixture',$3,$4)",[review,proposal,owner,sessionFor.get(owner)]);
  await db.query('insert into private.owner_tax_active(branch_id,item_id,version,proposal_id,actor_id) values($1,$2,1,$3,$4)',[branch,item,proposal,owner]);
 }
 await db.query("update public.business_branch_hours set is_open=true,opens_at='00:00',closes_at='23:59' where branch_id=$1",[branch]);
 await db.query('update private.card_terminal_runtime set manual_enabled=true where singleton');
 await identity(owner,'authenticated');await db.query('select public.open_cashier_shift($1,$2,5)',[shift,branch]);
 await identity(owner,'postgres');
 await db.exec('begin');
 await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}','{}')",[draft,owner,branch]);
 await db.query("insert into private.cashier_draft_subjects(draft_id,actor_id,branch_id,draft_version,version,subject_kind,subject_id,car_id,subject_snapshot) values($1,$2,$3,1,1,'app_customer',$4,$5,'{\"kind\":\"app_customer\"}')",[draft,owner,branch,alice,vehicle]);
 await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,'{\"arithmetic_version\":\"cashier_tax_v2\",\"total\":100,\"invoice_discount_exact\":0,\"lines\":[{\"line_id\":\"cash-line\",\"item_type\":\"product\",\"item_id\":null,\"name\":\"Cash part\",\"name_en\":\"Cash part\",\"quantity\":1,\"refundable_amount\":30,\"tax_amount_exact\":0,\"item_discount_exact\":0,\"invoice_discount_exact\":0},{\"line_id\":\"card-line\",\"item_type\":\"product\",\"item_id\":null,\"name\":\"Card part\",\"name_en\":\"Card part\",\"quantity\":1,\"refundable_amount\":70,\"tax_amount_exact\":0,\"item_discount_exact\":0,\"invoice_discount_exact\":0}]}','{\"kind\":\"app_customer\"}',txid_current())",[issueRequest,owner,draft,invoice,order,branch]);
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,branch_id,created_by) values($1,$2,$3,'QA mixed installment',$4,$5)",[order,invoice,alice,branch,owner]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by) values($1,$2,'QA mixed installment',100,0,'product','cash_on_receipt',0,0,'[]',$3,$4)",[invoice,order,branch,owner]);
 await db.exec('commit');
 await identity(owner,'authenticated');
 const cash=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',30,35,null,null,false,null)",[partCash,shift,invoice]);
 assert.equal(cash.payment_status,'partially_paid');assert.equal(cash.remaining_amount,70);
 const card=await scalar("select public.record_cashier_installment($1,$2,$3,'card_terminal',70,0,'QA-TERM-1','REF-MIX-1001',true,'en')",[partCard,shift,invoice]);
 assert.equal(card.payment_status,'paid');assert.equal(card.sale_recorded,true);assert.deepEqual(card.method_summary,{cash:30,card:70});
 const cardRetry=await scalar("select public.record_cashier_installment($1,$2,$3,'card_terminal',70,0,'QA-TERM-1','REF-MIX-1001',true,'en')",[partCard,shift,invoice]);
 assert.deepEqual(cardRetry,card);
 await assert.rejects(()=>db.query("select public.record_cashier_installment(gen_random_uuid(),$1,$2,'card_terminal',70,0,'QA-TERM-1','REF-MIX-1001',true,'en')",[shift,invoice]),/already settled|duplicate key value/);
 await identity('','postgres');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice])),1);
 assert.equal(await scalar("select method from public.business_payment_events where invoice_id=$1 and event_type='sale'",[invoice]),'mixed');
 await identity(owner,'authenticated');
 const mixedState=await scalar('select public.get_cashier_checkout_state($1,$2)',[branch,draft]);
 assert.equal(mixedState.invoice.payment_status,'paid');assert.equal(mixedState.invoice.payment_method,'mixed');
 // Local synthetic fixture: a service unit completed on a confirmed mixed
 // settlement earns once, and its canonical cash refund offsets that lot once.
 const pointsPolicy='00000000-0000-4000-8000-000000000197',pointsWallet='00000000-0000-4000-8000-000000000198';
 const pointsBooking='00000000-0000-4000-8000-000000000199',workOrder='00000000-0000-4000-8000-000000000200';
 const workEvent='00000000-0000-4000-8000-000000000201',pointsIntent='00000000-0000-4000-8000-000000000202';
 const pointsReservation='00000000-0000-4000-8000-000000000203';
 await identity(owner,'postgres');
 const rules={unit:'reward_points_v1',point_value_egp:0.1,point_value_basis:'gross_payable',minimum_points:1,maximum_points:100,minimum_invoice_egp:0,maximum_discount_egp:10,maximum_discount_percent:10,allow_walk_in:true,allow_booking:true,allow_coupon:false,allow_offer:false,allow_manual_discount:false,eligible_item_ids:[service,bookingService,bookingAddonService],earning_rates:[{item_id:service,points_per_completed_unit:3},{item_id:bookingService,points_per_completed_unit:3},{item_id:bookingAddonService,points_per_completed_unit:3}],cancellation:'restore_points',refunded_contribution:'offset_future_points'};
 await db.query('insert into private.mixed_points_policy_versions(version_id,branch_id,version,rules,reason,actor_id) values($1,$2,1,$3::jsonb,\'Synthetic mixed-tender points fixture\',$4)',[pointsPolicy,branch,JSON.stringify(rules),owner]);
 await db.query('insert into private.mixed_points_policy_current(branch_id,version_id,version) values($1,$2,1)',[branch,pointsPolicy]);
 const runtimeRequest='00000000-0000-4000-8000-000000000206';
 await identity(owner,'authenticated');
 const verbalPolicy=await scalar("select public.save_owner_mixed_points_verbal_policy('00000000-0000-4000-8000-000000000302',$1,0,true,'Synthetic local-only customer consent policy')",[branch]);
 assert.deepEqual(verbalPolicy,{version:1,allowed:true});
 const runtimeReceipt=await scalar("select public.set_owner_mixed_points_runtime($1,$2,true,true,'Reviewed synthetic local-only points fixture')",[runtimeRequest,branch]);
 assert.equal(runtimeReceipt.applied,true);assert.equal(runtimeReceipt.branch_id,branch);
 const runtimeRetry=await scalar("select public.set_owner_mixed_points_runtime($1,$2,true,true,'Reviewed synthetic local-only points fixture')",[runtimeRequest,branch]);
 assert.deepEqual(runtimeRetry,runtimeReceipt,'runtime save retry returns the stored result');
 await assert.rejects(()=>db.query("select public.set_owner_mixed_points_runtime($1,$2,false,false,'Changed payload')",[runtimeRequest,branch]),/Immutable runtime request/);
 await identity(owner,'postgres');
 assert.equal(await scalar('select private.mixed_points_branch_earning_enabled($1)',[branch]),true);
 assert.equal(await scalar('select private.mixed_points_branch_earning_enabled($1)',['00000000-0000-4000-8000-000000000999']),false,'runtime activation must not leak across branches');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='owner_mixed_points_runtime_changed' and branch_id=$1",[branch])),1);
 await db.query("insert into private.mixed_points_invoice_terms(invoice_id,branch_id,policy_id,subject_kind,subject_id,earning_authorized_at_issue) values($1,$2,$3,'app_customer',$4,true)",[invoice,branch,pointsPolicy,alice]);
 await db.query("insert into private.mixed_points_wallets(wallet_id,branch_id,subject_kind,subject_id) values($1,$2,'app_customer',$3)",[pointsWallet,branch,alice]);
 // This fixture injects already-completed source facts; it does not claim to
 // exercise the guarded service-work workflow itself.
 await db.exec('set session_replication_role=replica');
 await db.query("insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status) values($1,$2,$3,$4,$5,'QA points wash',current_date,'12:00','completed')",[pointsBooking,alice,branch,vehicle,service]);
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,booking_id,status,order_type,branch_id,created_by) values($1,'QA-POINT-WORK',$2,'QA points wash',$3,'completed','service',$4,$5)",[workOrder,alice,pointsBooking,branch,owner]);
 await db.query("insert into private.cashier_service_worklines(order_id,booking_id,invoice_id,line_id,unit_number,branch_id,item_id,base_before_discount_exact,allocated_payable,creator_xid) values($1,$2,$3,'cash-line',1,$4,$5,30,30,txid_current())",[workOrder,pointsBooking,invoice,branch,service]);
 await db.query("insert into private.service_work_ledger(event_id,actor_id,target_kind,order_id,expected_status,next_status,reason,purpose,creator_xid) values($1,$2,'order',$3,'in_progress','completed','QA completed service','canonical_management_certification',txid_current())",[workEvent,owner,workOrder]);
 await db.query("insert into private.cashier_service_commissions(order_id,staff_id,staff_name,base_before_discount_exact,rate_percent,assigned_count,amount,employment_snapshot) values($1,$2,'QA employee',30,100,1,30,'{}')",[workOrder,employee]);
 await db.query('insert into private.cashier_service_earnings(order_id,staff_id,work_event) values($1,$2,$3)',[workOrder,employee,workEvent]);
 await db.exec('set session_replication_role=origin');
 await db.query('select private.reconcile_mixed_points_earning($1,$2)',[invoice,workOrder]);
 const earnedLotRows=await rows('select points from private.mixed_points_earned_lots where order_id=$1',[workOrder]);
 assert.equal(earnedLotRows.length,1,'completed service on mixed settlement should earn one lot');
 assert.equal(Number(earnedLotRows[0].points),3);
 await db.query('select private.reconcile_mixed_points_earning($1,$2)',[invoice,workOrder]);
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_earned_lots where order_id=$1',[workOrder])),1,'earning retry must not duplicate a lot');
 // Add-on line + points apply + cash settlement all bind back to one canonical
 // booking invoice. This is a local synthetic path, not a hosted sale.
 const bookingRequest='00000000-0000-4000-8000-000000000303';
 const addonQuoteRequest='00000000-0000-4000-8000-000000000304';
 const bookingVehicle='00000000-0000-4000-8000-000000000311';
 // The same car already has an 11:00 booking on this service day. Keep the
 // accepted add-on in a later, non-overlapping slot rather than bypassing the
 // real vehicle-overlap guard.
 const addonStart=await scalar("select (((clock_timestamp() at time zone b.time_zone)::date+3)::timestamp+time '12:00') at time zone b.time_zone from public.business_branches b where b.branch_id=$1",[branch]);
 await identity(owner,'postgres');
 await db.query("insert into public.vehicles(id,customer_id,brand,model,plate_number,vehicle_class_code) values($1,$2,'Synthetic','Mixed sale add-on vehicle','QA-MIXED-ADDON','sedan')",[bookingVehicle,alice]);
 await identity(alice,'authenticated');
 const booking=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,(clock_timestamp() at time zone b.time_zone)::date+2,'11:00'::time,150,null) from public.business_branches b where b.branch_id=$5",[bookingRequest,bookingService,branch,bookingVehicle,branch]);
 const bookingTaxTerms=await scalar('select public.get_booking_invoice_terms($1)',[booking.invoice_id]);
 assert.equal(bookingTaxTerms.state,'customer_acceptance_required');
 await scalar('select public.accept_customer_booking_tax_quote($1,$2,$3)',[
   '00000000-0000-4000-8000-000000000318',booking.invoice_id,bookingTaxTerms.terms_hash]);
 await identity(owner,'authenticated');
 const addonQuote=await scalar('select public.quote_customer_booking_service_addon($1,$2,$3,$4,$5::uuid[])',[addonQuoteRequest,booking.invoice_id,bookingAddonService,addonStart,[employee]]);
 assert.equal(addonQuote.quote_only,true);assert.equal(addonQuote.booking_created,false);
 assert.equal(addonQuote.quote.quote.lines.length,2,'the accepted add-on remains a separate service line on the original invoice');
 await identity(alice,'authenticated');
 const visibleAddonQuotes=await scalar('select public.list_customer_booking_service_addon_quotes($1)',[booking.invoice_id]);
 assert.equal(visibleAddonQuotes.invoice_id,booking.invoice_id);
 assert.equal(visibleAddonQuotes.service_addons.length,1);assert.equal(visibleAddonQuotes.service_addons[0].accepted,false);
 assert.equal(visibleAddonQuotes.service_addons[0].quote_hash,addonQuote.quote_hash);
 assert.equal(JSON.stringify(visibleAddonQuotes).includes(employee),false,'customer quote view omits internal worker IDs');
 await identity(bob,'authenticated');
 await assert.rejects(()=>db.query('select public.list_customer_booking_service_addon_quotes($1)',[booking.invoice_id]),/Own canonical booking invoice required/);
 await identity(alice,'authenticated');
 const addonAccepted=await scalar('select public.accept_customer_booking_service_addon($1,$2)',[addonQuoteRequest,addonQuote.quote_hash]);
 assert.equal(addonAccepted.invoice_id,booking.invoice_id);assert.equal(addonAccepted.invoice_reused,true);
 const acceptedAddonView=await scalar('select public.list_customer_booking_service_addon_quotes($1)',[booking.invoice_id]);
 assert.equal(acceptedAddonView.service_addons[0].booking_created,true);
 assert.equal(acceptedAddonView.service_addons[0].quote_hash,null,'accepted add-on quote cannot be replayed from the customer list');
 assert.equal(Number(await scalar('select count(*) from public.business_invoices where invoice_id=$1',[booking.invoice_id])),1);
 const pointsOptions=await scalar('select public.get_customer_booking_points_options($1)',[booking.invoice_id]);
 assert.equal(pointsOptions.enabled,true);assert.equal(pointsOptions.state,'ready');
 assert.ok(pointsOptions.buckets.some(x=>x.earning_policy_id===pointsPolicy&&Number(x.available_points)>=2));
 const bookingPointsReservation='00000000-0000-4000-8000-000000000305';
 const bookingPointsConsent='00000000-0000-4000-8000-000000000306';
 const bookingPointsApplication='00000000-0000-4000-8000-000000000307';
 const reserved=await scalar('select public.reserve_customer_booking_points($1,$2,$3,2)',[bookingPointsReservation,booking.invoice_id,pointsPolicy]);
 assert.equal(reserved.payment_confirmed,false);assert.equal(reserved.customer_acceptance_required,true);
 const consent=await scalar("select public.accept_customer_booking_points($1,$2,$3,'en',$4)",[bookingPointsConsent,bookingPointsReservation,reserved.fingerprint,reserved.notice_en]);
 assert.equal(consent.accepted,true);assert.equal(consent.payment_confirmed,false);
 const pointsApplied=await scalar('select public.apply_customer_booking_points($1,$2,$3)',[bookingPointsApplication,bookingPointsReservation,bookingPointsConsent]);
 assert.equal(pointsApplied.invoice_id,booking.invoice_id);assert.equal(pointsApplied.points_applied,true);assert.equal(pointsApplied.payment_confirmed,false);
 const pointsApplyRetry=await scalar('select public.apply_customer_booking_points($1,$2,$3)',[bookingPointsApplication,bookingPointsReservation,bookingPointsConsent]);
 assert.equal(pointsApplyRetry.invoice_id,booking.invoice_id);assert.equal(pointsApplyRetry.replayed,true);
 assert.equal(Number(pointsApplyRetry.total),Number(pointsApplied.total),'original-invoice points apply retry returns the stored amount');
 await identity(owner,'postgres');
 assert.equal(await scalar('select private.customer_booking_points_application_valid($1)',[booking.invoice_id]),true);
 assert.equal(await scalar('select private.customer_booking_installment_branch($1)',[booking.invoice_id]),branch);
 const invoiceTerms=await scalar('select current_terms_snapshot from public.business_invoices where invoice_id=$1',[booking.invoice_id]);
 assert.equal(invoiceTerms.state,'customer_accepted');assert.equal(invoiceTerms.loyalty.reservation_id,bookingPointsReservation);
 assert.equal(Number(invoiceTerms.quote.total),Number(pointsApplied.total));
 assert.equal(Number(await scalar('select count(*) from public.business_order_items where order_id=$1',[booking.order_id])),2);
 const pointDue=Number(pointsApplied.total);const firstPointPayment=Math.round(pointDue/2*100)/100;
 const pointPart1='00000000-0000-4000-8000-000000000308',pointPart2='00000000-0000-4000-8000-000000000309';
 await identity(owner,'authenticated');
 const collect1=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',$4,$4,null,null,false,null)",[pointPart1,shift,booking.invoice_id,firstPointPayment]);
 assert.equal(collect1.payment_status,'partially_paid');assert.equal(collect1.sale_recorded,false);
 assert.deepEqual(await scalar("select public.record_cashier_installment($1,$2,$3,'cash',$4,$4,null,null,false,null)",[pointPart1,shift,booking.invoice_id,firstPointPayment]),collect1,'original booking partial collection retry is idempotent');
 const collect2=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',$4,$4,null,null,false,null)",[pointPart2,shift,booking.invoice_id,Number((pointDue-firstPointPayment).toFixed(2))]);
 assert.equal(collect2.payment_status,'paid');assert.equal(collect2.sale_recorded,true);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[booking.invoice_id])),1,'multiple tenders remain one sale');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_spend_commits where reservation_id=$1',[bookingPointsReservation])),1,'points commit only on the exact full settlement');
 await identity(owner,'authenticated');
 await assert.rejects(()=>scalar('select public.preview_customer_booking_full_cash_refund($1)',[booking.invoice_id]),
   /Complete every service on the original invoice/,'full refund quote stays closed while any linked service remains unfinished');
 // A fully settled original booking may be refunded only through the owner's
 // canonical path, after the original and each accepted add-on service finish.
 await identity(owner,'postgres');
 const pointAddonOrder=await scalar('select service_order_id from private.customer_booking_service_addons where request_id=$1',[addonQuoteRequest]);
 const pointAddonBooking=await scalar('select service_booking_id from private.customer_booking_service_addons where request_id=$1',[addonQuoteRequest]);
 await db.query("update public.bookings set status='confirmed' where id in($1,$2)",[booking.booking_id,pointAddonBooking]);
 await db.query('update private.hr_employment set commission_percent=10 where staff_id=$1',[employee]);
 await db.query('update public.bookings set assigned_staff_ids=array[$1]::uuid[] where id in($2,$3)',[employee,booking.booking_id,pointAddonBooking]);
 await db.query('update public.business_orders set assigned_staff_ids=array[$1]::uuid[] where order_id in($2,$3)',[employee,booking.order_id,pointAddonOrder]);
 await moveBookingToSyntheticServiceWindow(booking.booking_id,bookingService);
 await db.query('update public.business_catalog_items set duration_minutes=10 where item_id=$1',[bookingAddonService]);
 await db.query("update public.bookings set booking_date=(clock_timestamp() at time zone 'Africa/Cairo')::date,booking_time=((clock_timestamp() at time zone 'Africa/Cairo')::time+interval '60 minutes')::time where id=$1",[pointAddonBooking]);
 await identity(employee,'authenticated');
 for(const [orderId,baseId] of [[booking.order_id,340],[pointAddonOrder,343]]){
  const request=(id)=>`00000000-0000-4000-8000-${String(id).padStart(12,'0')}`;
  const start=request(baseId),quality=request(baseId+1),complete=request(baseId+2);
  await db.query("select public.prepare_service_work($1,$2,'received','in_progress',$3)",[start,orderId,'Start synthetic point booking service']);
  await db.query('select public.place_service_work($1)',[start]);await db.query('select public.ack_service_work_command($1)',[start]);
  await db.query("select public.prepare_service_work($1,$2,'in_progress','quality_check',$3)",[quality,orderId,'Inspect synthetic point booking service']);
  await db.query('select public.place_service_work($1)',[quality]);await db.query('select public.ack_service_work_command($1)',[quality]);
  await db.query("select public.prepare_service_work($1,$2,'quality_check','completed',$3)",[complete,orderId,'Complete synthetic point booking service']);
  await db.query('select public.place_service_work($1)',[complete]);await db.query('select public.ack_service_work_command($1)',[complete]);
 }
 await assert.rejects(()=>scalar('select public.preview_customer_booking_full_cash_refund($1)',[booking.invoice_id]),
   /Owner review required/,'employee cannot preview an owner-only full booking refund');
 await identity(owner,'authenticated');
 const pointRefundPreview=await scalar('select public.preview_customer_booking_full_cash_refund($1)',[booking.invoice_id]);
 assert.equal(pointRefundPreview.quote_only,true);assert.equal(pointRefundPreview.refund_created,false);
 await assert.rejects(()=>db.query("select public.record_shift_payment('00000000-0000-4000-8000-000000000310',$1,$2,'refund','cash')",[shift,booking.invoice_id]),/Return collected booking installments|Canonical original booking full cash refund proof required/,
   'generic payment RPC cannot bypass service completion and owner refund proof');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='refund'",[booking.invoice_id])),0,'rejected generic refund leaves no ledger event');
 await identity(owner,'authenticated');
 await assert.rejects(()=>scalar("select public.record_cashier_installment(gen_random_uuid(),$1,$2,'cash',1,1,null,null,false,null)",[shift,booking.invoice_id]),/already settled|Active invoice/);
 const cashBeforeBookingRefund=await scalar('select public.cashier_shift_totals($1)',[shift]);
 const refunded=await scalar("select public.refund_customer_booking_full_cash($1,$2,$3,'Synthetic completed service return',$4)",[
   '00000000-0000-4000-8000-000000000310',shift,booking.invoice_id,pointRefundPreview.quote_hash]);
 assert.equal(refunded.refund_id,'00000000-0000-4000-8000-000000000310');
 assert.equal(refunded.amount,pointDue);assert.equal(refunded.services_remain_completed,true);
 assert.deepEqual(await scalar("select public.refund_customer_booking_full_cash($1,$2,$3,'Synthetic completed service return',$4)",[
   '00000000-0000-4000-8000-000000000310',shift,booking.invoice_id,pointRefundPreview.quote_hash]),{...refunded,replayed:true},'full original-invoice refund retry is idempotent');
 const cashAfterBookingRefund=await scalar('select public.cashier_shift_totals($1)',[shift]);
 assert.equal(Number(cashAfterBookingRefund.cash_payments_net),Number(cashBeforeBookingRefund.cash_payments_net)-pointDue,
   'a confirmed booking cash refund reduces drawer net by the returned amount exactly once');
 assert.equal(Number(cashAfterBookingRefund.expected_cash),Number(cashBeforeBookingRefund.expected_cash)-pointDue);
 await identity(owner,'postgres');
 assert.equal(await scalar('select status from public.business_invoices where invoice_id=$1',[booking.invoice_id]),'refunded');
 assert.equal(Number(await scalar('select sum(points) from private.mixed_points_lot_restorations where reservation_id=$1',[bookingPointsReservation])),2,'full original-invoice return restores the exact reserved points');
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_lot_restorations where reservation_id=$1',[bookingPointsReservation])),1,'refund replays do not duplicate point restorations');
 assert.equal(Number(await scalar('select count(*) from private.customer_booking_commission_reversals where invoice_id=$1',[booking.invoice_id])),2,'one full original-invoice refund reverses original and add-on commissions exactly once');
 assert.equal(await scalar('select private.customer_booking_points_application_valid($1)',[booking.invoice_id]),false,'a returned invoice is no longer collectible');
 await identity(alice,'authenticated');
 const restoredOptions=await scalar('select public.get_customer_booking_points_options($1)',[booking.invoice_id]);
 assert.ok(restoredOptions.buckets.some(x=>x.earning_policy_id===pointsPolicy&&Number(x.available_points)>=3),'restored points return to their original earning lot');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type in('sale','refund')",[booking.invoice_id])),2);
 assert.equal(Number(await scalar('select count(*) from private.cashier_invoice_payment_parts where invoice_id=$1',[booking.invoice_id])),2);
 // A second original booking exercises one cancelled add-on service returning
 // against the already-settled original cash invoice. The invoice and its
 // accepted tax snapshot stay intact; only that exact service line is returned.
 const returnBookingRequest='00000000-0000-4000-8000-000000000321';
 const returnVehicle='00000000-0000-4000-8000-000000000312';
 const returnTaxAcceptance='00000000-0000-4000-8000-000000000322';
 const returnAddonRequest='00000000-0000-4000-8000-000000000323';
 const returnPointsReservation='00000000-0000-4000-8000-000000000324';
 const returnPointsConsent='00000000-0000-4000-8000-000000000325';
 const returnPointsApplication='00000000-0000-4000-8000-000000000326';
 const returnCashPart='00000000-0000-4000-8000-000000000327';
 const serviceReturnRequest='00000000-0000-4000-8000-000000000328';
 const returnAddonStart=await scalar("select (((clock_timestamp() at time zone 'Africa/Cairo')::date+9)::timestamp+time '10:00') at time zone 'Africa/Cairo'");
 await identity(owner,'postgres');
 await db.query("insert into public.vehicles(id,customer_id,brand,model,plate_number,vehicle_class_code) values($1,$2,'Synthetic','Returned add-on vehicle','QA-RETURN-ADDON','sedan')",[returnVehicle,alice]);
 await identity(alice,'authenticated');
 const returnBooking=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,(clock_timestamp() at time zone 'Africa/Cairo')::date+8,'11:00'::time,150,null)",[returnBookingRequest,bookingService,branch,returnVehicle]);
 const returnTerms=await scalar('select public.get_booking_invoice_terms($1)',[returnBooking.invoice_id]);
 await scalar('select public.accept_customer_booking_tax_quote($1,$2,$3)',[returnTaxAcceptance,returnBooking.invoice_id,returnTerms.terms_hash]);
 await identity(owner,'authenticated');
 const returnAddonQuote=await scalar('select public.quote_customer_booking_service_addon($1,$2,$3,$4,$5::uuid[])',[returnAddonRequest,returnBooking.invoice_id,bookingAddonService,returnAddonStart,[employee]]);
 assert.equal(returnAddonQuote.quote_only,true);
 await identity(alice,'authenticated');
 const returnAddonAccepted=await scalar('select public.accept_customer_booking_service_addon($1,$2)',[returnAddonRequest,returnAddonQuote.quote_hash]);
 assert.equal(returnAddonAccepted.invoice_id,returnBooking.invoice_id);
 const returnOrder=returnAddonAccepted.order_id;
 const returnPointsOptions=await scalar('select public.get_customer_booking_points_options($1)',[returnBooking.invoice_id]);
 const returnEarningPolicy=returnPointsOptions.buckets.find(x=>x.earning_policy_id===pointsPolicy)?.earning_policy_id;
 assert.ok(returnEarningPolicy,'synthetic wallet has an eligible points lot for the new invoice');
 const returnReserved=await scalar('select public.reserve_customer_booking_points($1,$2,$3,3)',[returnPointsReservation,returnBooking.invoice_id,returnEarningPolicy]);
 const returnConsent=await scalar("select public.accept_customer_booking_points($1,$2,$3,'en',$4)",[returnPointsConsent,returnPointsReservation,returnReserved.fingerprint,returnReserved.notice_en]);
 const returnApplied=await scalar('select public.apply_customer_booking_points($1,$2,$3)',[returnPointsApplication,returnPointsReservation,returnPointsConsent]);
 await identity(owner,'authenticated');
 await identity(owner,'postgres');
 await identity(owner,'authenticated');
 const returnUnits=await scalar('select public.list_customer_booking_service_return_units($1)',[returnBooking.invoice_id]);
 assert.equal(returnUnits.card_refund_enabled,false);assert.equal(returnUnits.provider_invoked,false);
 assert.equal(returnUnits.service_units.length,2,'owner UI context lists base and add-on service units separately');
 assert.equal(returnUnits.service_units.some(x=>x.order_id===returnOrder&&x.returnable),true,'the accepted add-on has its own return action context');
 assert.equal(returnUnits.service_units.some(x=>x.order_id===returnBooking.order_id&&x.returnable),true,'the original service has its own return action context');
 await db.query("update public.bookings set status='confirmed',assigned_staff_ids=array[$1]::uuid[] where id=$2",[employee,returnBooking.booking_id]);
 await db.query('update public.business_orders set assigned_staff_ids=array[$1]::uuid[] where order_id=$2',[employee,returnBooking.order_id]);
 const bookingQueue=await scalar('select public.list_cashier_existing_bookings($1)',[branch]);
 assert.equal(bookingQueue.items.find(x=>x.invoice_id===returnBooking.invoice_id)?.can_return_service,true,`queue exposes service returns only through server-computed management permission: ${JSON.stringify(bookingQueue.items.find(x=>x.invoice_id===returnBooking.invoice_id))}`);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select public.list_customer_booking_service_return_units($1)',[returnBooking.invoice_id]),/Authorized multi-service booking return required/,'a customer cannot access management-only service return controls');
 await identity(owner,'postgres');
 const addonLineId=await scalar('select line_id from private.customer_booking_service_addons where request_id=$1',[returnAddonRequest]);
 const pointsOnReturnedLine=Number(await scalar('select points from private.mixed_points_spend_lines where reservation_id=$1 and line_id=$2',[returnPointsReservation,addonLineId]));
 assert.ok(pointsOnReturnedLine>0,'points were allocated to the exact add-on service being returned');
 await identity(owner,'authenticated');
 const returnCash=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',$4,$4,null,null,false,null)",[returnCashPart,shift,returnBooking.invoice_id,Number(returnApplied.total)]);
 assert.equal(returnCash.payment_status,'paid');
 const returnShiftBefore=await scalar('select public.cashier_shift_totals($1)',[shift]);
 const returnReportDay=await scalar("select (clock_timestamp() at time zone 'Africa/Cairo')::date::text");
 const returnReportBefore=await scalar('select public.get_owner_report($1::date,$1::date)',[returnReportDay]);
 const returnStatus=await scalar('select status from public.business_orders where order_id=$1',[returnOrder]);
 const returnPreview=await scalar('select public.preview_customer_booking_service_return($1,$2,$3,false)',[returnBooking.invoice_id,returnOrder,returnStatus]);
 assert.equal(returnPreview.cancelled,true);assert.equal(returnPreview.card_refund_enabled,false);assert.equal(returnPreview.provider_invoked,false);
 assert.equal(returnPreview.tax_credit_note_issued,false);
 await identity(owner,'postgres');
 const invoiceBeforeLineReturn=await scalar('select current_terms_snapshot from public.business_invoices where invoice_id=$1',[returnBooking.invoice_id]);
 await identity(owner,'authenticated');
 const lineRefund=await scalar('select public.confirm_customer_booking_service_return($1,$2,$3,$4,$5,$6,false,$7)',[
   serviceReturnRequest,shift,returnBooking.invoice_id,returnOrder,returnStatus,'Synthetic pre-service cancellation',returnPreview.quote_hash]);
 assert.equal(lineRefund.cancelled,true);assert.equal(lineRefund.payment_event_recorded,true);
 assert.match(lineRefund.return_number,/^SH-SRV-RET-/);
 assert.deepEqual(await scalar('select public.confirm_customer_booking_service_return($1,$2,$3,$4,$5,$6,false,$7)',[
   serviceReturnRequest,shift,returnBooking.invoice_id,returnOrder,returnStatus,'Synthetic pre-service cancellation',returnPreview.quote_hash]),{...lineRefund,replayed:true},'service-return retry returns its original immutable result');
 await identity(owner,'postgres');
 assert.equal(await scalar('select status from public.business_orders where order_id=$1',[returnOrder]),'cancelled');
 assert.equal(await scalar('select status from public.bookings where id=$1',[returnAddonAccepted.booking_id]),'cancelled');
 assert.equal(await scalar('select status from public.business_invoices where invoice_id=$1',[returnBooking.invoice_id]),'active','one returned service does not void the original multi-service invoice');
 assert.deepEqual(await scalar('select current_terms_snapshot from public.business_invoices where invoice_id=$1',[returnBooking.invoice_id]),invoiceBeforeLineReturn,'line return never rewrites frozen invoice tax/price terms');
 assert.equal(Number(await scalar('select private.cashier_invoice_refunded_amount($1)',[returnBooking.invoice_id])),Number(returnPreview.refund_amount));
 assert.equal(Number(await scalar('select private.cashier_invoice_refunded_tax($1)',[returnBooking.invoice_id])),Number(returnPreview.tax_amount_exact));
 assert.equal(Number(await scalar('select sum(points) from private.mixed_points_lot_restorations where reservation_id=$1',[returnPointsReservation])),pointsOnReturnedLine,'canceled service restores only its own spent points under the accepted policy');
 assert.equal(Number(await scalar('select count(*) from private.customer_booking_service_returns where invoice_id=$1',[returnBooking.invoice_id])),1);
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[returnBooking.invoice_id])),1,'partial line return keeps exactly one original sale');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='refund'",[returnBooking.invoice_id])),1,'line return writes exactly one cash refund event');
 assert.equal(Number(await scalar('select count(*) from private.customer_booking_commission_reversals where invoice_id=$1',[returnBooking.invoice_id])),0,'a service canceled before work earns and reverses no commission');
 const partialReturnShift=await scalar('select public.cashier_shift_totals($1)',[shift]);
 assert.equal(Number(Number(partialReturnShift.cash_payments_net).toFixed(2)),Number((Number(returnShiftBefore.cash_payments_net)-Number(returnPreview.refund_amount)).toFixed(2)),'a partial service return immediately reduces the original shift cash once');
 const partialReturnOwnerReport=await scalar('select public.get_owner_report($1::date,$1::date)',[returnReportDay]);
 assert.equal(Number(Number(partialReturnOwnerReport.cash_activity.refunds).toFixed(2)),Number((Number(returnReportBefore.cash_activity.refunds)+Number(returnPreview.refund_amount)).toFixed(2)),'owner cash reporting exposes the partial return before the invoice is fully returned');
 assert.equal(Number(partialReturnOwnerReport.cash_activity.collections),Number(returnReportBefore.cash_activity.collections),'a service return is a cash outflow and never a second sale');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[returnBooking.invoice_id])),1,'partial returns preserve one original sale event');
 // The remaining original service can finish normally; its exact partial
 // refund uses the post-points line allocation and reverses only its own earned
 // commission. This also checks that the points quote remains refund-safe.
 const completedReturnRequest='00000000-0000-4000-8000-000000000332';
 await identity(owner,'postgres');
 await db.query("update public.bookings set status='confirmed',assigned_staff_ids=array[$1]::uuid[] where id=$2",[employee,returnBooking.booking_id]);
 await db.query('update public.business_orders set assigned_staff_ids=array[$1]::uuid[] where order_id=$2',[employee,returnBooking.order_id]);
 await moveBookingToSyntheticServiceWindow(returnBooking.booking_id,bookingService);
 await identity(employee,'authenticated');
 for(const [workRequest,from,to,reason] of [
   ['00000000-0000-4000-8000-000000000329','received','in_progress','Start remaining synthetic booking service'],
   ['00000000-0000-4000-8000-000000000330','in_progress','quality_check','Inspect remaining synthetic booking service'],
   ['00000000-0000-4000-8000-000000000331','quality_check','completed','Complete remaining synthetic booking service'],
 ]){
  await db.query('select public.prepare_service_work($1,$2,$3,$4,$5)',[workRequest,returnBooking.order_id,from,to,reason]);
  await db.query('select public.place_service_work($1)',[workRequest]);
  await db.query('select public.ack_service_work_command($1)',[workRequest]);
 }
 await identity(owner,'authenticated');
 const completedStatus=await scalar('select status from public.business_orders where order_id=$1',[returnBooking.order_id]);
 assert.equal(completedStatus,'completed');
 const completedPreview=await scalar('select public.preview_customer_booking_service_return($1,$2,$3,false)',[returnBooking.invoice_id,returnBooking.order_id,completedStatus]);
 assert.equal(completedPreview.cancelled,false);
 const completedLineReturn=await scalar('select public.confirm_customer_booking_service_return($1,$2,$3,$4,$5,$6,false,$7)',[
   completedReturnRequest,shift,returnBooking.invoice_id,returnBooking.order_id,completedStatus,'Synthetic completed service return',completedPreview.quote_hash]);
 assert.equal(Number(completedLineReturn.refund_amount),Number(completedPreview.refund_amount));
 assert.deepEqual(await scalar('select public.confirm_customer_booking_service_return($1,$2,$3,$4,$5,$6,false,$7)',[
   completedReturnRequest,shift,returnBooking.invoice_id,returnBooking.order_id,completedStatus,'Synthetic completed service return',completedPreview.quote_hash]),
   {...completedLineReturn,replayed:true},'the final return remains idempotent after the invoice transitions to refunded');
 const serviceReturnHistory=await scalar('select public.list_customer_booking_service_returns($1)',[returnBooking.invoice_id]);
 const canceledAddonHistory=serviceReturnHistory.service_returns.find(x=>x.order_id===returnOrder);
 const completedBaseHistory=serviceReturnHistory.service_returns.find(x=>x.order_id===returnBooking.order_id);
 assert.equal(Number(canceledAddonHistory.points_spent),pointsOnReturnedLine,'return history shows points allocated to the canceled service');
 assert.equal(Number(canceledAddonHistory.points_restored),pointsOnReturnedLine,'return history shows the exact points restored by policy');
 assert.equal(Number(canceledAddonHistory.commission_reversed),0,'pre-work cancellation has no commission reversal');
 assert.equal(canceledAddonHistory.inventory_restored,false,'return history never implies material stock restoration');
 assert.equal(canceledAddonHistory.manager_approval_required,true,'owner/manager approval basis is retained in audit history');
 assert.deepEqual(canceledAddonHistory.required_permissions,['booking_management','refunds','cancel'],'the canceled service records the exact permission set required at action time');
 assert.equal(canceledAddonHistory.physical_clearance_confirmed,false,'history retains whether physical clearance was documented');
 assert.deepEqual(completedBaseHistory.required_permissions,['booking_management','refunds'],'completed returns do not claim the cancellation permission was required');
 assert.ok(Number(completedBaseHistory.commission_reversed)>0,'completed-service history exposes its exact commission reversal');
 assert.equal(canceledAddonHistory.refund_amount,Number(returnPreview.refund_amount));
 await identity(alice,'authenticated');
 const customerReturnHistory=await scalar('select public.list_customer_booking_service_returns($1)',[returnBooking.invoice_id]);
 const customerAddonHistory=customerReturnHistory.service_returns.find(x=>x.order_id===returnOrder);
 assert.equal(customerAddonHistory.customer_status,'cancelled','the booking customer sees the service outcome');
 assert.equal(Number(customerAddonHistory.refund_amount),Number(returnPreview.refund_amount),'the booking customer sees the exact refund amount');
 assert.equal(Number(customerAddonHistory.tax_amount_exact),Number(returnPreview.tax_amount_exact),'the booking customer sees the exact recorded tax amount');
 assert.equal(Number(customerAddonHistory.points_spent),pointsOnReturnedLine,'the booking customer sees points spent on their service');
 assert.equal(Number(customerAddonHistory.points_restored),pointsOnReturnedLine,'the booking customer sees points restored by policy');
 for(const field of ['reason','commission_reversed','inventory_restored','inventory_note','actor_id','actor_name','required_permissions','manager_approval_required','physical_clearance_confirmed'])
  assert.equal(customerAddonHistory[field],null,`customer return history redacts internal ${field}`);
 await identity(owner,'authenticated');
 const ownerReturnHistory=await scalar('select public.list_customer_booking_service_returns($1)',[returnBooking.invoice_id]);
 const ownerAddonHistory=ownerReturnHistory.service_returns.find(x=>x.order_id===returnOrder);
 assert.equal(ownerAddonHistory.reason,'Synthetic pre-service cancellation','the scoped owner retains the audit reason');
 assert.equal(Number(ownerAddonHistory.commission_reversed),0,'the scoped owner sees exact commission treatment');
 assert.equal(ownerAddonHistory.inventory_restored,false,'the scoped owner sees material-restoration status');
 assert.deepEqual(ownerAddonHistory.required_permissions,['booking_management','refunds','cancel'],'the owner can review the recorded permission basis');
 assert.ok(ownerAddonHistory.actor_id,'the scoped owner sees the actor identifier');
 assert.ok(ownerAddonHistory.actor_name,'the scoped owner sees the actor name when available');
 await identity(owner,'postgres');
 await db.query(`update public.staff_profiles set role='manager',permissions='{"cashier":true,"booking_management":true}'::jsonb where user_id=$1`,[employee]);
 await identity(employee,'authenticated');
 const limitedManagerHistory=await scalar('select public.list_customer_booking_service_returns($1)',[returnBooking.invoice_id]);
 const limitedManagerAddon=limitedManagerHistory.service_returns.find(x=>x.order_id===returnOrder);
 assert.equal(limitedManagerAddon.customer_status,'cancelled','booking manager can see customer-facing return outcome');
 for(const field of ['reason','commission_reversed','inventory_restored','inventory_note','actor_id','actor_name','required_permissions','manager_approval_required','physical_clearance_confirmed'])
  assert.equal(limitedManagerAddon[field],null,`manager without return authority cannot read internal ${field}`);
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions=permissions||'{\"refunds\":true,\"cancel\":true}'::jsonb where user_id=$1",[employee]);
 await identity(employee,'authenticated');
 const authorizedManagerHistory=await scalar('select public.list_customer_booking_service_returns($1)',[returnBooking.invoice_id]);
 const authorizedManagerAddon=authorizedManagerHistory.service_returns.find(x=>x.order_id===returnOrder);
 assert.equal(authorizedManagerAddon.reason,'Synthetic pre-service cancellation','authorized manager can review cancellation reason');
 assert.equal(authorizedManagerAddon.inventory_restored,false,'authorized manager can review inventory disposition');
 assert.deepEqual(authorizedManagerAddon.required_permissions,['booking_management','refunds','cancel'],'authorized manager sees required permissions');
 assert.equal(authorizedManagerAddon.manager_approval_required,true,'authorized manager sees the approval gate');
 assert.ok(authorizedManagerAddon.actor_name,'authorized manager can review the actor when available');
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set role='employee',permissions='{}'::jsonb where user_id=$1",[employee]);
 assert.equal(await scalar('select status from public.business_invoices where invoice_id=$1',[returnBooking.invoice_id]),'refunded','all service lines returned for the exact cash sale closes the original invoice as refunded');
 assert.equal(await scalar("select prosecdef from pg_proc where oid='public.list_customer_booking_service_returns(text)'::regprocedure"),false,'the exposed return-history wrapper runs as invoker');
 assert.equal(await scalar("select prosecdef from pg_proc where oid='private.customer_booking_service_returns_reader(text)'::regprocedure"),true,'the checked private return reader alone bypasses closed table RLS');
 assert.equal(await scalar("select has_function_privilege('anon','public.list_customer_booking_service_returns(text)','execute')"),false,'anonymous callers cannot list service returns');
 const baseCommission=Number(await scalar('select sum(amount) from private.cashier_service_commissions where order_id=$1',[returnBooking.order_id]));
 assert.ok(baseCommission>0,'completed original service retained its frozen commission');
 assert.equal(Number(await scalar('select sum(amount) from private.customer_booking_commission_reversals where invoice_id=$1 and order_id=$2',[returnBooking.invoice_id,returnBooking.order_id])),baseCommission,'completed line return reverses only that line commission');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='sale'",[returnBooking.invoice_id])),1,'both line returns retain one original sale');
 assert.equal(Number(await scalar("select count(*) from public.business_payment_events where invoice_id=$1 and event_type='refund'",[returnBooking.invoice_id])),2,'each independently returned service has one cash refund event');
 assert.equal(Number(await scalar('select private.cashier_invoice_refunded_amount($1)',[returnBooking.invoice_id])),Number(returnApplied.total),'the two exact service returns consume the cash sale once in total');
 const returnShiftAfter=await scalar('select public.cashier_shift_totals($1)',[shift]);
 const totalServiceReturns=Number(returnPreview.refund_amount)+Number(completedPreview.refund_amount);
 assert.equal(Number(Number(returnShiftAfter.cash_payments_net).toFixed(2)),Number((Number(returnShiftBefore.cash_payments_net)-totalServiceReturns).toFixed(2)),'the cashier shift reflects each service return as one cash outflow');
 assert.equal(Number(Number(returnShiftAfter.expected_cash).toFixed(2)),Number((Number(returnShiftBefore.expected_cash)-totalServiceReturns).toFixed(2)),'shift close expected cash nets service returns');
 const returnReportAfter=await scalar('select public.get_owner_report($1::date,$1::date)',[returnReportDay]);
 assert.equal(Number(returnReportAfter.sales),Number(returnReportBefore.sales)-Number(returnApplied.total),'owner sales exclude the now fully returned original invoice');
 assert.equal(Number(returnReportAfter.refunded_total),Number(returnReportBefore.refunded_total)+Number(returnApplied.total),'owner report includes the returned original invoice once');
 assert.equal(Number(returnReportAfter.invoice_count),Number(returnReportBefore.invoice_count)-1,'service returns never create duplicate sales invoices');
 assert.equal(Number(await scalar('select sum(points) from private.mixed_points_lot_restorations where reservation_id=$1',[returnPointsReservation])),3,'each returned service restores its own allocated points exactly once');
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query('select public.preview_customer_booking_service_return($1,$2,$3,false)',[returnBooking.invoice_id,returnOrder,'cancelled']),/already canceled or returned|Service changed|not returnable|Active original customer booking invoice required/,'a new request cannot return the same line twice after full settlement');
 // A cancelled, still-unsettled booking may release its point hold only after
 // every collected installment has been returned and no points were committed.
 const cancelBookingRequest='00000000-0000-4000-8000-000000000311';
 const cancelReservation='00000000-0000-4000-8000-000000000312';
 const cancelConsent='00000000-0000-4000-8000-000000000313';
 const cancelApply='00000000-0000-4000-8000-000000000314';
 const cancelPart='00000000-0000-4000-8000-000000000315';
 const cancelReturn='00000000-0000-4000-8000-000000000316';
 const cancelRequest='00000000-0000-4000-8000-000000000317';
 await identity(alice,'authenticated');
 const cancelBooking=await scalar("select public.place_customer_service_booking($1,$2,$3,$4,(clock_timestamp() at time zone 'Africa/Cairo')::date+5,'13:00'::time,150,null)",[cancelBookingRequest,bookingService,branch,vehicle]);
 const cancelTerms=await scalar('select public.get_booking_invoice_terms($1)',[cancelBooking.invoice_id]);
 assert.equal(cancelTerms.state,'customer_acceptance_required');
 await scalar('select public.accept_customer_booking_tax_quote($1,$2,$3)',[
   '00000000-0000-4000-8000-000000000319',cancelBooking.invoice_id,cancelTerms.terms_hash]);
 const cancelOptions=await scalar('select public.get_customer_booking_points_options($1)',[cancelBooking.invoice_id]);
 const cancelEarningPolicy=cancelOptions.buckets.find(x=>x.earning_policy_id===pointsPolicy).earning_policy_id;
 const cancelReserved=await scalar('select public.reserve_customer_booking_points($1,$2,$3,1)',[cancelReservation,cancelBooking.invoice_id,cancelEarningPolicy]);
 const cancelAccepted=await scalar("select public.accept_customer_booking_points($1,$2,$3,'en',$4)",[cancelConsent,cancelReservation,cancelReserved.fingerprint,cancelReserved.notice_en]);
 assert.equal(cancelAccepted.accepted,true);
 const cancelApplied=await scalar('select public.apply_customer_booking_points($1,$2,$3)',[cancelApply,cancelReservation,cancelConsent]);
 await identity(owner,'authenticated');
 const cancelCollected=await scalar("select public.record_cashier_installment($1,$2,$3,'cash',25,25,null,null,false,null)",[cancelPart,shift,cancelBooking.invoice_id]);
 assert.equal(cancelCollected.payment_status,'partially_paid');
 const returnQuote=await scalar("select public.preview_cashier_installment_refund($1,'cash',25)",[cancelBooking.invoice_id]);
 const returnedPart=await scalar("select public.confirm_cashier_installment_refund($1,$2,$3,'cash',25,'Synthetic cancellation return',$4,false)",[cancelReturn,shift,cancelBooking.invoice_id,returnQuote.quote_hash]);
 assert.equal(returnedPart.amount,25);assert.equal(returnedPart.booking_invoice_reused,true);
 await identity(alice,'authenticated');
 const cancelled=await scalar("select public.change_customer_booking($1,$2,'cancel',null,null)",[cancelRequest,cancelBooking.booking_id]);
 assert.equal(cancelled.status,'cancelled');assert.equal(cancelled.invoice_id,cancelBooking.invoice_id);
 assert.equal(await scalar('select status from public.business_invoices where invoice_id=$1',[cancelBooking.invoice_id]),'void');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_reservation_releases where reservation_id=$1',[cancelReservation])),1,'net-zero returned installments release the hold once on cancellation');
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_spend_commits where reservation_id=$1',[cancelReservation])),0,'unsettled cancelled booking does not commit points');
 assert.equal(await scalar('select private.mixed_points_hold_live($1)',[cancelReservation]),false);
 assert.ok(Number(cancelApplied.total)>0);
 // Owner-confirmed commission payouts remain distinct from sales and are
 // idempotent, partial, capped by verified earnings and branch scoped.
 await identity(owner,'postgres');
 const payoutDay=await scalar("select (clock_timestamp() at time zone time_zone)::date from public.business_branches where branch_id=$1",[branch]);
 await identity(owner,'authenticated');
 const initialPayoutContext=await scalar('select public.get_owner_commission_payout_context($1,$2,$2)',[branch,payoutDay]);
 const initialPayoutRow=initialPayoutContext.commissions.find(x=>x.staff_id===employee);
 assert.equal(Number(initialPayoutRow.commission_earned),30);assert.equal(Number(initialPayoutRow.commission_paid),0);assert.equal(initialPayoutRow.can_record_payout,true);
 const partialPayout='00000000-0000-4000-8000-000000000880';
 const partialResult=await scalar("select public.record_owner_commission_payout($1,$2,$3,$4,$4,10,'cash','QA-CASH-1','Local owner payout fixture')",[partialPayout,branch,employee,payoutDay]);
 assert.equal(partialResult.status,'recorded');assert.equal(partialResult.idempotent_replay,false);
 assert.deepEqual(await scalar("select public.record_owner_commission_payout($1,$2,$3,$4,$4,10,'cash','QA-CASH-1','Local owner payout fixture')",[partialPayout,branch,employee,payoutDay]),{...partialResult,idempotent_replay:true});
 await assert.rejects(()=>db.query("select public.record_owner_commission_payout($1,$2,$3,$4,$4,11,'cash','QA-CASH-1','Changed payload')",[partialPayout,branch,employee,payoutDay]),/already used with different details/);
 await assert.rejects(()=>db.query("select public.record_owner_commission_payout(gen_random_uuid(),$1,$2,$3,$3,21,'cash',null,'Overpayment attempt')",[branch,employee,payoutDay]),/exceeds verified remaining/);
 const finalPayout='00000000-0000-4000-8000-000000000881';
 const finalPayoutResult=await scalar("select public.record_owner_commission_payout($1,$2,$3,$4,$4,20,'bank_transfer','QA-BANK-1','Local final payout fixture')",[finalPayout,branch,employee,payoutDay]);
 await assert.rejects(()=>db.query("select public.record_owner_commission_payout(gen_random_uuid(),$1,$2,$3::date-1,$3,1,'cash',null,'Overlapping period')",[branch,employee,payoutDay]),/periods may not overlap/);
 const settledPayoutContext=await scalar('select public.get_owner_commission_payout_context($1,$2,$2)',[branch,payoutDay]);
 const settledPayoutRow=settledPayoutContext.commissions.find(x=>x.staff_id===employee);
 assert.equal(Number(settledPayoutRow.commission_paid),30);assert.equal(Number(settledPayoutRow.commission_remaining),0);
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select count(*) from private.owner_commission_payout_audit where action=\'recorded\' and payout_id in ($1,$2)',[partialResult.payout_id,finalPayoutResult.payout_id])),2);
 await identity(owner,'authenticated');
 await identity(branchManager,'authenticated');
 await assert.rejects(()=>db.query("select public.record_owner_commission_payout(gen_random_uuid(),$1,$2,$3,$3,1,'cash',null,'Manager payout attempt')",[branch,employee,payoutDay]),/Owner commission payout permission required/);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_commission_payout_context($1,$2,$2)',[branch,payoutDay]),/access or date range is invalid/);
 await identity(owner,'postgres');
 assert.equal(await scalar("select has_function_privilege('anon','public.record_owner_commission_payout(uuid,uuid,uuid,date,date,numeric,text,text,text)','execute')"),false);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.owner_commission_payouts','select')"),false);
 assert.equal(Number(await scalar('select count(*) from private.owner_commission_payout_audit')),2,'idempotent retries must not duplicate payout audits');
 await db.query("insert into private.cashier_loyalty_draft_intents(request_id,actor_id,branch_id,draft_id,draft_version,binding_version,witness,fingerprint,created_at,expires_at) values($1,$2,$3,$4,1,1,'{}',repeat('b',64),clock_timestamp(),clock_timestamp()+interval '10 minutes')",[pointsIntent,owner,branch,draft]);
 await db.query("insert into private.mixed_points_reservations(request_id,actor_id,wallet_id,intent_id,earning_policy_id,spending_policy_id,points,quote,fingerprint,expires_at) values($1,$2,$3,$4,$5,$5,2,'{}',repeat('c',64),clock_timestamp()+interval '10 minutes')",[pointsReservation,owner,pointsWallet,pointsIntent,pointsPolicy]);
 const earnedLotId=await scalar('select lot_id from private.mixed_points_earned_lots where order_id=$1',[workOrder]);
 await db.query('insert into private.mixed_points_reservation_lots(reservation_id,lot_id,points) values($1,$2,2)',[pointsReservation,earnedLotId]);
 await db.query("insert into private.mixed_points_invoice_bindings(invoice_id,reservation_id) values($1,$2)",[invoice,pointsReservation]);
 await db.query("insert into private.mixed_points_spend_lines(reservation_id,line_id,quantity,points) values($1,'cash-line',1,2)",[pointsReservation]);
 await db.query('insert into private.mixed_points_spend_commits(reservation_id,payment_id) values($1,$2)',[pointsReservation,partCard]);
 await identity(owner,'authenticated');
 const cashRefundLines=[{line_id:'cash-line',quantity:1,restock:false}];
 const cashPreview=await scalar('select public.preview_cashier_refund_lines($1,$2::jsonb)',[invoice,JSON.stringify(cashRefundLines)]);
 assert.equal(cashPreview.amount,30,'mixed-sale partial refund preview is accepted');
 const oversizedCashLines=[{line_id:'card-line',quantity:1,restock:false}];
 const oversizedCashPreview=await scalar('select public.preview_cashier_refund_lines($1,$2::jsonb)',[invoice,JSON.stringify(oversizedCashLines)]);
 await assert.rejects(()=>db.query('select public.confirm_cashier_refund($1,$2,$3,$4::jsonb,$5,$6)',[
   '00000000-0000-4000-8000-000000000148',shift,invoice,JSON.stringify(oversizedCashLines),'QA cash channel overrun',oversizedCashPreview.quote_hash
 ]),/Refund exceeds collected cash channel/);
 const cashRefund=await scalar('select public.confirm_cashier_refund($1,$2,$3,$4::jsonb,$5,$6)',[
   '00000000-0000-4000-8000-000000000149',shift,invoice,JSON.stringify(cashRefundLines),'QA mixed cash refund',cashPreview.quote_hash]);
 assert.equal(cashRefund.amount,30);
 const refundRetry=await scalar('select public.confirm_cashier_refund($1,$2,$3,$4::jsonb,$5,$6)',[
   '00000000-0000-4000-8000-000000000149',shift,invoice,JSON.stringify(cashRefundLines),'QA mixed cash refund',cashPreview.quote_hash]);
 assert.deepEqual(refundRetry,cashRefund,'refund retry must return the same movement');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='cashier_refund_duplicate_attempt' and entity_id=$1",[invoice])),1,'exact refund retries are auditable without a second refund');
 await identity(owner,'postgres');
 assert.equal(Number(await scalar('select points from private.mixed_points_refund_offsets where lot_id=(select lot_id from private.mixed_points_earned_lots where order_id=$1)',[workOrder])),3);
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_refund_offsets where lot_id=(select lot_id from private.mixed_points_earned_lots where order_id=$1)',[workOrder])),1,'refund retry must not duplicate a reversal');
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_returned_units where reservation_id=$1 and restored',[pointsReservation])),1,'used points are restored only for the returned service unit');
 assert.equal(Number(await scalar('select sum(points) from private.mixed_points_lot_restorations where reservation_id=$1',[pointsReservation])),2);
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_lot_restorations where reservation_id=$1',[pointsReservation])),1,'restoration retry must not duplicate a point lot movement');
 await db.query('insert into private.mixed_points_refund_offsets(lot_id,payment_id,points) select lot_id,$2,points from private.mixed_points_earned_lots where order_id=$1 on conflict(lot_id) do nothing',[workOrder,"00000000-0000-4000-8000-000000000149"]);
 assert.equal(Number(await scalar('select count(*) from private.mixed_points_refund_offsets where lot_id=(select lot_id from private.mixed_points_earned_lots where order_id=$1)',[workOrder])),1,'refund reversal key must reject a duplicate lot movement');
 await identity(owner,'authenticated');
 const cardRefundLines=[{line_id:'card-line',quantity:1,restock:false}];
 const cardPreview=await scalar('select public.preview_cashier_refund_lines($1,$2::jsonb)',[invoice,JSON.stringify(cardRefundLines)]);
 await assert.rejects(()=>db.query('select public.confirm_cashier_terminal_refund($1,$2,$3,$4::jsonb,$5,$6,$7,true,\'en\')',[
   '00000000-0000-4000-8000-000000000150',shift,invoice,JSON.stringify(cardRefundLines),'QA mixed card refund',cardPreview.quote_hash,'REF-RFD-150']),/provider confirms it; no refund was recorded/);
 const refundEvents=await rows("select method,amount from public.business_payment_events where invoice_id=$1 and event_type='refund' order by method",[invoice]);
 assert.deepEqual(refundEvents.map(x=>[x.method,Number(x.amount)]),[['cash',30]]);
 const refundState=await scalar('select public.get_cashier_checkout_state($1,$2)',[branch,draft]);
 assert.equal(refundState.invoice.payment_status,'partially_refunded');assert.equal(refundState.invoice.net_collected,70);
 const totals=await scalar('select public.cashier_shift_totals($1)',[shift]);
 assert.equal(Number(totals.cash_payments_net),0);assert.equal(Number(totals.card_terminal_payments_net),70);
 assert.equal(Number(totals.expected_cash),5);assert.equal(Number(totals.change_given_total),5);
 await assert.rejects(()=>db.query("select public.record_cashier_installment(gen_random_uuid(),$1,$2,'cash',1,1,null,null,false,null)",[shift,invoice]),/already settled|Active invoice/);
 const cairoDay=await scalar("select (now() at time zone 'Africa/Cairo')::date::text");
 const nextDay=new Date(Date.parse(`${cairoDay}T00:00:00Z`)+86400000).toISOString().slice(0,19);
 const report=await scalar("select public.get_admin_console($1::timestamp,$2::timestamp,$3,null,null,null,'')",[`${cairoDay}T00:00:00`,nextDay,branch]);
 assert.equal(report.installment_collections.filter(x=>x.invoice_id===invoice).length,2);
 assert.equal(report.payments.filter(x=>x.invoice_id===invoice&&x.event_type==='sale').length,1);
 assert.equal(report.report.installment_cash_collected,0);assert.equal(report.report.installment_card_collected,70);
 assert.equal(report.report.cash_activity.collections,70,'only the confirmed cash return nets from installment collections');
});
await test('shift refunds and expenses preserve expected cash and shared reports',async()=>{
 await identity(owner,'authenticated');await db.query("select record_shift_payment(gen_random_uuid(),$1,'SHIFT-CASH','refund','cash')",[shiftRequest]);
 // Synthetic local proof: tendered cash is stored separately while the sale
 // event remains the net amount retained by the till.
 const salePayment=await scalar("select payment_id from business_payment_events where invoice_id='SHIFT-CASH' and event_type='sale'");
 await identity(owner,'postgres');
 await db.query("insert into private.cashier_cash_tender_details(payment_id,invoice_id,shift_id,actor_id,tendered_amount,collected_amount,change_amount,creator_xid) values($1,'SHIFT-CASH',$2,$3,120,100,20,txid_current())",[salePayment,shiftRequest,owner]);
 await identity(owner,'authenticated');
 const request='00000000-0000-4000-8000-000000000112';await db.query("select record_shift_movement($1,$2,'expense',10,'Synthetic expense')",[request,shiftRequest]);await db.query("select record_shift_movement($1,$2,'expense',10,'Synthetic expense')",[request,shiftRequest]);
 await db.query("select record_shift_movement(gen_random_uuid(),$1,'deposit',5,'Synthetic deposit')",[shiftRequest]);
 const t=await scalar('select cashier_shift_totals($1)',[shiftRequest]);assert.equal(t.cash_payments_net,0);assert.equal(t.electronic_payments_net,0);assert.equal(t.expected_cash,95);
 assert.equal(t.cash_tendered_total,120);assert.equal(t.change_given_total,20);assert.equal(t.cash_collected_tender_total,100);assert.equal(t.cash_tender_records,1);assert.equal(t.cash_tender_missing_records,0);
 const cairoDay=await scalar("select (now() at time zone 'Africa/Cairo')::date::text");
 const nextDay=new Date(Date.parse(`${cairoDay}T00:00:00Z`)+86400000).toISOString().slice(0,19);
 const ownerReport=await scalar("select get_admin_console($1::timestamp,$2::timestamp,default_branch_id(),null,null,null,'')",[`${cairoDay}T00:00:00`,nextDay]);
 const paymentRow=ownerReport.payments.find(row=>row.payment_id===salePayment);
 const shiftRow=ownerReport.shifts.find(row=>row.shift_id===shiftRequest);
 assert.equal(paymentRow.cash_tendered,120);assert.equal(paymentRow.cash_collected,100);assert.equal(paymentRow.change_given,20);
 assert.equal(shiftRow.cash_tendered_total,120);assert.equal(shiftRow.change_given_total,20);assert.equal(shiftRow.cash_tender_missing_records,0);
 await identity('','postgres');assert.equal(await scalar("select count(*) from business_expenses where category='SHIFT-'||$1::text",[request]),1);
});
await test('shift closing requires difference explanation and seals further mutations',async()=>{
 await identity(owner,'authenticated');await assert.rejects(()=>db.query("select close_cashier_shift($1,90,'')",[shiftRequest]),/explanation/);
 const t=await scalar("select close_cashier_shift($1,90,'Synthetic cash difference')",[shiftRequest]);assert.equal(t.difference,-5);
 await assert.rejects(()=>db.query("select record_shift_movement(gen_random_uuid(),$1,'deposit',5,'Late cash deposit')",[shiftRequest]),/sealed/);
 await assert.rejects(()=>db.query('update business_cashier_shifts set actual_cash=95 where shift_id=$1',[shiftRequest]),/permission denied/);
});
await test('owner approves shifts and customers cannot read cash ledgers',async()=>{
 await identity(employee,'authenticated');await assert.rejects(()=>db.query('select approve_cashier_shift($1)',[shiftRequest]),/Owner approval/);
 await identity(owner,'authenticated');await db.query('select approve_cashier_shift($1)',[shiftRequest]);assert.equal(await scalar('select status from business_cashier_shifts where shift_id=$1',[shiftRequest]),'closed');
 await identity(alice,'authenticated');assert.equal(await scalar('select count(*) from business_cashier_shifts'),0);assert.equal(await scalar('select count(*) from business_payment_events'),0);
 await identity('','postgres');
});

let beforeInspection,afterInspection;
await test('only assigned staff can create versioned vehicle inspection drafts',async()=>{
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select begin_vehicle_inspection($1,'before')",[completedBooking]),/permission/);
 await identity(branchManager,'authenticated');await assert.rejects(()=>db.query("select begin_vehicle_inspection($1,'before')",[completedBooking]),/permission/);
 await identity(owner,'authenticated');beforeInspection=await scalar("select begin_vehicle_inspection($1,'before')",[completedBooking]);
 assert.equal(await scalar("select begin_vehicle_inspection($1,'before')",[completedBooking]),beforeInspection);
 await identity(alice,'authenticated');assert.equal(await scalar('select count(*) from vehicle_inspections'),0);
});
async function inspectionMedia(id){
 for(const kind of ['front','back','left','right','interior']){
  const path=id+'/'+kind+'/synthetic.png';await db.query("insert into storage.objects(bucket_id,name) values('vehicle-inspections',$1)",[path]);await db.query('select register_inspection_media($1,$2,$3,null)',[id,kind,path]);
 }
}
await test('inspection approval requires five views and signature or documented inability',async()=>{
 await identity(owner,'authenticated');let version=await scalar('select version from vehicle_inspections where inspection_id=$1',[beforeInspection]);
 await db.query("select save_vehicle_inspection($1,$2,'Local notes','Synthetic vehicle condition',1000,'[]',false,null)",[beforeInspection,version]);
 version=await scalar('select version from vehicle_inspections where inspection_id=$1',[beforeInspection]);await assert.rejects(()=>db.query('select approve_vehicle_inspection($1,$2)',[beforeInspection,version]),/images required/);
 await inspectionMedia(beforeInspection);version=await scalar('select version from vehicle_inspections where inspection_id=$1',[beforeInspection]);await assert.rejects(()=>db.query('select approve_vehicle_inspection($1,$2)',[beforeInspection,version]),/signature or documented/);
 await db.query("select save_vehicle_inspection($1,$2,'Local notes','Synthetic vehicle condition',1000,'[]',false,'Synthetic signature unavailable')",[beforeInspection,version]);
 version=await scalar('select version from vehicle_inspections where inspection_id=$1',[beforeInspection]);await db.query('select approve_vehicle_inspection($1,$2)',[beforeInspection,version]);
});
await test('customer sees only own approved inspection photos and notes',async()=>{
 await identity(bob,'authenticated');assert.equal(await scalar('select count(*) from vehicle_inspections'),0);assert.equal(await scalar("select count(*) from storage.objects where bucket_id='vehicle-inspections'"),0);
 await identity(alice,'authenticated');assert.equal(await scalar('select count(*) from vehicle_inspections'),1);assert.equal(await scalar("select count(*) from storage.objects where bucket_id='vehicle-inspections'"),5);
 assert.equal((await rows("delete from storage.objects where bucket_id='vehicle-inspections' returning id")).length,0);
 await identity('','postgres');await assert.rejects(()=>db.query("update vehicle_inspections set notes='Silent edit' where inspection_id=$1",[beforeInspection]),/immutable/);
});
await test('approved inspection amendment preserves original and requires owner reason',async()=>{
 await identity(employee,'authenticated');await assert.rejects(()=>db.query("select begin_vehicle_inspection($1,'before',$2,'Local amendment reason')",[completedBooking,beforeInspection]),/Owner/);
 await identity(owner,'authenticated');const revision=await scalar("select begin_vehicle_inspection($1,'before',$2,'Local amendment reason')",[completedBooking,beforeInspection]);
 assert.equal(await scalar('select revision from vehicle_inspections where inspection_id=$1',[revision]),2);assert.equal(await scalar('select count(*) from vehicle_inspection_media where inspection_id=$1',[revision]),5);
 assert.equal(await scalar('select notes from vehicle_inspections where inspection_id=$1',[beforeInspection]),'Local notes');
 afterInspection=await scalar("select begin_vehicle_inspection($1,'after')",[completedBooking]);await inspectionMedia(afterInspection);
 let version=await scalar('select version from vehicle_inspections where inspection_id=$1',[afterInspection]);
 await db.query("select save_vehicle_inspection($1,$2,'After notes','Synthetic finished condition',1001,'[]',false,'Synthetic signature unavailable')",[afterInspection,version]);version=await scalar('select version from vehicle_inspections where inspection_id=$1',[afterInspection]);await db.query('select approve_vehicle_inspection($1,$2)',[afterInspection,version]);
 await identity(alice,'authenticated');assert.equal(await scalar('select count(*) from vehicle_inspections'),2);
});
await test('branch can require approved before and after reports before service completion',async()=>{
 const branchDay=await scalar('select (clock_timestamp() at time zone time_zone)::date from public.business_branches where branch_id=$1',[branch2.branch_id]);
 await identity('','postgres');await db.query(`insert into public.business_branch_hours(branch_id,weekday,is_open,opens_at,closes_at)
   select $1,d,true,'00:00','24:00' from generate_series(0,6) d
   on conflict(branch_id,weekday) do update set is_open=true,opens_at='00:00',closes_at='24:00'`,[branch2.branch_id]);
 await identity(alice,'authenticated');const slot=await scalar("select slot_time from public.available_booking_slots($1,$2,$3::date) where slot_time>(clock_timestamp() at time zone (select time_zone from public.business_branches where branch_id=$1))::time order by slot_time limit 1",[branch2.branch_id,branchService.item_id,branchDay]);assert.ok(slot);
 await db.query("select public.change_customer_booking(gen_random_uuid(),$1,'reschedule',$2::date,$3)",[branchBooking.booking_id,branchDay,slot]);
 await identity(owner,'authenticated');await db.query('update business_branches set inspection_required=true where branch_id=$1',[branch2.branch_id]);
 await db.query("update bookings set status='confirmed' where id=$1",[branchBooking.booking_id]);await db.query("update bookings set status='in_progress' where id=$1",[branchBooking.booking_id]);
 await assert.rejects(()=>db.query("update bookings set status='completed' where id=$1",[branchBooking.booking_id]),/before and after inspections/);
 await identity('','postgres');
});

await test('anonymous homepage exposes published data only, without ledger or staff fields',async()=>{
 await identity('','postgres');await db.query("insert into business_catalog_items(item_type,name,price,is_public) values('product','Private catalog secret',99,false)");
 await identity('','anon');const home=await scalar('select get_public_home()');
 assert(home.branches.length>0);assert(!JSON.stringify(home).includes('Private catalog secret'));
 for(const c of home.catalog){assert(!('stock_quantity' in c));assert(!('commission_value' in c));}
 await assert.rejects(()=>db.query('select * from business_payment_events'),/permission denied/);
 await assert.rejects(()=>db.query('select * from customers'),/permission denied/);
 await identity('','postgres');
});
await test('inspected booking identity cannot be moved to a different customer',async()=>{
 await identity('','postgres');await assert.rejects(()=>db.query('update bookings set customer_id=$1 where id=$2',[bob,completedBooking]),/inspect|vehicle|customer/i);
});

await test('reward refund review acknowledgement is owner-only and requires an existing review',async()=>{
 const requestId='00000000-0000-4000-8000-000000000903';
 const missingReview='00000000-0000-4000-8000-000000000904';
 await identity(employee,'authenticated');
 await assert.rejects(
  ()=>db.query('select public.resolve_reward_refund_review($1,$2,$3)',[requestId,missingReview,'QA audit note']),
  /Active owner required/,
  'an employee cannot acknowledge a reward refund review',
 );
 await identity(branchManager,'authenticated');
 await assert.rejects(
  ()=>db.query('select public.resolve_reward_refund_review($1,$2,$3)',[requestId,missingReview,'QA audit note']),
  /Active owner required/,
  'manager role alone does not grant the owner-only review action',
 );
 await identity(owner,'authenticated');
 await assert.rejects(
  ()=>db.query('select public.resolve_reward_refund_review($1,$2,$3)',[requestId,missingReview,'QA audit note']),
  /Actual refund review required/,
  'the owner RPC cannot create a review or fabricate a reward record',
 );
 await identity(alice,'authenticated');
 await assert.rejects(
  ()=>db.query('select public.resolve_reward_refund_review($1,$2,$3)',[requestId,missingReview,'QA audit note']),
  /Active owner required/,
  'a customer cannot invoke the owner review action',
 );
 await identity('','postgres');
 assert.equal(await scalar("select has_function_privilege('anon','public.resolve_reward_refund_review(uuid,uuid,text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.resolve_reward_refund_review(uuid,uuid,text)','execute')"),true);
});


let invoiceToken,printJob,printPrinter;
await test('invoice QR identity is stable and resolving requires the customer or branch cashier',async()=>{
 await identity('','postgres');
 const order=(await rows("insert into business_orders(order_number,service_name,customer_id) values('QR-TEST','QR service',$1) returning order_id",[alice]))[0];
 await db.query("insert into business_invoices(invoice_id,order_id,service_name,total) values('QR-INV',$1,'QR service',123)",[order.order_id]);
 invoiceToken=await scalar("select document_token from business_invoices where invoice_id='QR-INV'");
 await identity(bob,'authenticated');await assert.rejects(()=>db.query('select resolve_invoice_document($1)',[invoiceToken]),/unavailable|authorized/);
 const bobInvoices=await scalar('select list_invoice_documents()');assert(!bobInvoices.some(row=>row.invoice_id==='QR-INV'),'the receipt list RPC must not disclose another customer\'s invoice');
 await identity('','anon');await assert.rejects(()=>db.query('select resolve_invoice_document($1)',[invoiceToken]),/permission denied/);
 await identity(alice,'authenticated');const doc=await scalar('select resolve_invoice_document($1)',[invoiceToken]);assert.equal(doc.invoice_id,'QR-INV');assert.equal(doc.payment_status,'unpaid');assert.equal(doc.snapshot.total,123);assert(!('customer_phone' in doc));
 const aliceInvoices=await scalar('select list_invoice_documents()');const listedInvoice=aliceInvoices.find(row=>row.invoice_id==='QR-INV');assert.equal(listedInvoice?.order_id,order.order_id,'an authorized customer can open the receipt associated with their order');assert.equal(listedInvoice?.payment_status,'unpaid','invoice register summary exposes the authorized payment state');
 await identity(owner,'authenticated');await db.query("select set_invoice_link('QR-INV',false)");
 await identity(alice,'authenticated');await assert.rejects(()=>db.query('select resolve_invoice_document($1)',[invoiceToken]),/unavailable/);
 await identity(owner,'authenticated');await db.query("select set_invoice_link('QR-INV',true)");assert.equal((await scalar('select resolve_invoice_document($1)',[invoiceToken])).document_token,invoiceToken);
});
await test('automatic print outbox is generated once after committed payment and never charges on retry',async()=>{
 await identity(owner,'authenticated');
 printPrinter=(await rows("insert into business_printers(branch_id,name,paper,transport,is_default,auto_print) values(default_branch_id(),'Mock printer','80','system',true,true) returning printer_id"))[0].printer_id;
 const shift=await scalar('select open_cashier_shift(gen_random_uuid(),default_branch_id(),0)');
 const payment=await scalar("select record_shift_payment(gen_random_uuid(),$1,'QR-INV','sale','cash')",[shift]);
 await db.query("select record_shift_payment($1,$2,'QR-INV','sale','cash')",[payment,shift]);
 const paidSummary=await scalar("select list_invoice_documents() as rows");const paidRow=paidSummary.find(row=>row.invoice_id==='QR-INV');assert.equal(paidRow?.payment_status,'paid','invoice register reflects a posted cash payment');
 const displayNumber=await scalar("select display_number from business_invoices where invoice_id='QR-INV'");const searchedSummary=await scalar('select search_invoice_documents($1) as rows',[displayNumber]);assert.equal(searchedSummary.find(row=>row.invoice_id==='QR-INV')?.payment_status,'paid','invoice search returns the same authorized payment state');
 const searchedInvoice=searchedSummary.find(row=>row.invoice_id==='QR-INV');assert.equal(typeof searchedInvoice?.issued_at_branch_local,'string','invoice search includes the server-derived branch-local issue time');assert.equal(typeof searchedInvoice?.branch_time_zone,'string','invoice search includes the server-derived IANA timezone');
 await identity('','postgres');const expectedBranchLocal=await scalar("select to_char(i.issued_at at time zone coalesce((select b.time_zone from public.business_branches b where b.branch_id=i.branch_id),'Africa/Cairo'),'YYYY-MM-DD\"T\"HH24:MI:SS') from public.business_invoices i where i.invoice_id='QR-INV'");assert.equal(searchedInvoice?.issued_at_branch_local,expectedBranchLocal,'invoice search timestamp matches its branch timezone');await identity(owner,'authenticated');
 const customerPhone=await scalar('select phone from public.customers where id=$1',[alice]);const phoneSearch=await scalar('select search_invoice_documents($1) as rows',[customerPhone]);assert.equal(phoneSearch.find(row=>row.invoice_id==='QR-INV')?.payment_status,'paid','invoice search by customer phone stays owner/branch authorized');
 assert.equal(await scalar("select count(*) from business_print_jobs where invoice_id='QR-INV'"),1);
 printJob=await scalar("select job_id from business_print_jobs where invoice_id='QR-INV'");
 const lease=await scalar('select claim_invoice_print($1)',[printJob]);assert.equal(lease.invoice.payment_status,'paid');assert.equal(lease.is_reprint,false);
 await assert.rejects(()=>db.query('select claim_invoice_print($1)',[printJob]),/leased/);
 await db.query("select finish_invoice_print($1,$2,'failed','printer_offline')",[printJob,lease.lease_token]);
 const retry=await scalar('select claim_invoice_print($1)',[printJob]);assert.equal(retry.is_reprint,true);assert.equal(retry.invoice.document_token,invoiceToken);
 await assert.rejects(()=>db.query("select finish_invoice_print($1,$2,'submitted',null)",[printJob,lease.lease_token]),/lease invalid/);
 await db.query("select finish_invoice_print($1,$2,'submitted',null)",[printJob,retry.lease_token]);
 assert.equal(await scalar("select count(*) from business_payment_events where invoice_id='QR-INV' and event_type='sale'"),1);
 assert.equal(await scalar('select count(*) from business_print_attempts where job_id=$1',[printJob]),2);
 const manual=await scalar("select request_invoice_print(gen_random_uuid(),'QR-INV',$1)",[printPrinter]);assert.equal(await scalar('select is_reprint from business_print_jobs where job_id=$1',[manual]),true);
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select request_invoice_print(gen_random_uuid(),'QR-INV',$1)",[printPrinter]),/Cashier/);
 await identity('','postgres');await assert.rejects(()=>db.query("update business_invoices set document_token=gen_random_uuid() where invoice_id='QR-INV'"),/immutable/);
});
await test('an issued QR retains its original origin after the owner changes the website setting',async()=>{
 await identity(owner,'authenticated');await db.query("update business_invoice_portal_settings set public_origin='https://first.example.test' where id");
 const first=await scalar('select resolve_invoice_document($1)',[invoiceToken]);assert.equal(first.portal_origin,'https://first.example.test');
 await db.query("update business_invoice_portal_settings set public_origin='https://second.example.test' where id");
 assert.equal((await scalar('select resolve_invoice_document($1)',[invoiceToken])).portal_origin,first.portal_origin);
});
await test('overall invoice review requires the actual customer and a completed linked booking',async()=>{
 await identity('','postgres');
 const order=(await rows("insert into business_orders(order_number,service_name,customer_id,booking_id) values('SERVICE-REVIEW','Review service',$1,$2) returning order_id",[alice,completedBooking]))[0];
 await db.query("insert into business_invoices(invoice_id,order_id,service_name,total) values('SERVICE-REVIEW',$1,'Review service',150)",[order.order_id]);
 const token=await scalar("select document_token from business_invoices where invoice_id='SERVICE-REVIEW'");
 await identity(bob,'authenticated');await assert.rejects(()=>db.query("select save_invoice_service_review($1,5,'Fake')",[token]),/unavailable|authorized/);
 await identity(alice,'authenticated');const review=await scalar("select save_invoice_service_review($1,4,'Verified service')",[token]);
 assert.equal(await scalar("select save_invoice_service_review($1,5,'Edited once')",[token]),review);assert.equal(await scalar('select count(*) from completed_service_reviews'),1);
 await identity(owner,'authenticated');await db.query("select moderate_invoice_service_review($1,false,'Hide abusive comment only')",[review]);assert.equal(await scalar('select stars from completed_service_reviews where review_id=$1',[review]),5);
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select save_invoice_service_review($1,5,'Not completed')",[invoiceToken]),/completed/);
});
await test('sales window separates invoice cohort from cash events and preserves unknown taxes',async()=>{
 await identity('','postgres');
 await db.query("insert into business_invoices(invoice_id,service_name,total,discount,issued_at) values('WINDOW-A','Window test',150,20,'2026-01-10 10:00+02'),('WINDOW-END','Boundary',999,0,'2026-01-10 11:00+02'),('WINDOW-R','Refunded',40,0,'2026-01-10 10:30+02')");
 await db.query("update business_invoices set status='refunded' where invoice_id='WINDOW-R'");
 await identity(owner,'authenticated');
 const r=await scalar("select get_owner_sales_window('2026-01-10 10:00','2026-01-10 11:00')");
 assert.equal(r.net_billed,150);assert.equal(r.discounts,20);assert.equal(r.billed_before_discount,170);
 assert.equal(r.invoice_count,1);assert.equal(r.refunded_invoice_value,40);assert.equal(r.tax_missing_count,1);
 assert.equal(r.taxes,null);assert.equal(r.actual_profit,null);assert.equal(r.gross_sales_ex_tax,null);
 assert.equal(r.uncollected_recorded,150);assert.equal(r.cash_activity.transaction_count,0);
 assert.equal(r.hourly.length,24);assert.equal(r.hourly[10].net_billed,150);
 const empty=await scalar("select get_owner_sales_window('2001-01-01','2001-01-02')");assert.equal(empty.net_billed,0);assert.equal(empty.taxes,0);
 await assert.rejects(()=>db.query("select get_owner_sales_window('2026-01-02','2026-01-01')"),/valid window/);
 await assert.rejects(()=>db.query("select get_owner_sales_window('2026-04-24 00:30','2026-04-24 03:00')"),/Cairo time/);
 await identity(alice,'authenticated');await assert.rejects(()=>db.query("select get_owner_sales_window('2026-01-10','2026-01-11')"),/owner/);
 await identity(employee,'authenticated');await assert.rejects(()=>db.query("select get_owner_sales_window('2026-01-10','2026-01-11')"),/owner/);
});
await test('sales window isolates branches and cash events outside the issued invoice cohort',async()=>{
 await identity('','postgres');
 await db.query("insert into business_invoices(invoice_id,service_name,total,branch_id,issued_at) values('WINDOW-BRANCH','Branch isolated',80,$1,'2026-01-10 10:10+02')",[branch2.branch_id]);
 const shift=await scalar("insert into business_cashier_shifts(shift_id,branch_id,cashier_id,opening_cash,status) values(gen_random_uuid(),default_branch_id(),$1,0,'closed') returning shift_id",[owner]);
 await db.query("insert into business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id,created_at) values(gen_random_uuid(),$1,'WINDOW-END','sale','cash',999,$2,'2026-01-10 10:15+02')",[shift,owner]);
 await identity(owner,'authenticated');
 const all=await scalar("select get_owner_sales_window('2026-01-10 10:00','2026-01-10 11:00')");
 const branch=await scalar("select get_owner_sales_window('2026-01-10 10:00','2026-01-10 11:00',$1)",[branch2.branch_id]);
 assert.equal(all.net_billed,230);assert.equal(all.cash_activity.collections,999);assert.equal(all.cash_activity.transaction_count,1);
 assert.equal(branch.net_billed,80);assert.equal(branch.cash_activity.collections,0);assert.equal(branch.invoice_count,1);
 await assert.rejects(()=>db.query("select get_owner_sales_window('2026-01-10','2026-01-11',gen_random_uuid())"),/Unknown branch/);
});
await test('hourly completed visits use verified service-end time rather than invoice issue time',async()=>{
 await identity(owner,'postgres');
 const booking=(await rows('select id,branch_id,resource_key,duration_minutes from bookings where id=$1',[completedBooking]))[0];
 const start='2026-01-10 12:05:00+02';const finish='2026-01-10 12:45:00+02';
 await db.exec('begin');
 const startEvent=await scalar("insert into private.service_resource_events(event_id,request_id,actor_id,source_kind,booking_id,action,payload,occurred_at,creator_xid) values(gen_random_uuid(),gen_random_uuid(),$1,'booking',$2,'start','{}', $3,txid_current()) returning event_id",[owner,completedBooking,start]);
 const span=await scalar("insert into private.service_resource_spans(span_id,source_kind,booking_id,branch_id,resource_key,duration_minutes,started_at,expected_end_at,start_event_id) values(gen_random_uuid(),'booking',$1,$2,$3,$4,$5::timestamptz,$5::timestamptz+make_interval(mins=>$4::integer),$6) returning span_id",[completedBooking,booking.branch_id,booking.resource_key,booking.duration_minutes,start,startEvent]);
 const endEvent=await scalar("insert into private.service_resource_events(event_id,request_id,actor_id,source_kind,booking_id,action,payload,occurred_at,creator_xid) values(gen_random_uuid(),gen_random_uuid(),$1,'booking',$2,'complete','{}',$3,txid_current()) returning event_id",[owner,completedBooking,finish]);
 await db.query('update private.service_resource_spans set ended_at=$2,end_event_id=$3 where span_id=$1',[span,finish,endEvent]);
 await db.exec('commit');
 await identity(owner,'authenticated');
 const response=await scalar("select get_admin_console('2026-01-10 12:00','2026-01-10 13:00')");
 assert.equal(response.report.hourly.length,24);
 assert.equal(response.report.hourly[12].completed_service_visits,1);
 assert.equal(response.report.hourly[11].completed_service_visits,0);
 assert.equal(response.report.hourly[12].net_billed,0,'no invoice is required to count a verified completed wash');
 await identity(employee,'authenticated');
 const assigned=await scalar("select get_admin_console('2026-01-10 12:00','2026-01-10 13:00')");
 assert.equal(assigned.financial,false);
 assert.equal(assigned.report,null,'non-financial employee cannot see the hourly financial report');
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query("select get_admin_console('2026-01-10 10:00','2026-01-10 11:00')"),/Active staff access required/);
});
await test('daily close waits for approved shifts, snapshots accounting, and only permits append-only corrections',async()=>{
 const day=await scalar("select current_date-2");
 await identity(owner,'postgres');
 const shift=await scalar("insert into business_cashier_shifts(shift_id,branch_id,cashier_id,opening_cash,status,opened_at,closed_at,expected_cash,actual_cash,difference,difference_reason,approved_by,approved_at) values(gen_random_uuid(),default_branch_id(),$1,50,'closed',$2::date::timestamp+'08:00',$2::date::timestamp+'17:00',100,98,-2,'Counted till was short',$1,clock_timestamp()) returning shift_id",[owner,day]);
 await db.query("insert into business_invoices(invoice_id,service_name,total,branch_id,issued_at) values('DAY-CLOSE-INV','Daily close fixture',100,default_branch_id(),$1::date::timestamp+'12:00')",[day]);
 await db.query("insert into business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id,created_at) values(gen_random_uuid(),$1,'DAY-CLOSE-INV','sale','cash',100,$2,$3::date::timestamp+'12:30')",[shift,owner,day]);
 await db.query("insert into business_expenses(branch_id,expense_date,category,amount,note,created_by) values(default_branch_id(),$1,'QA-DAY-CLOSE',10,'Local close fixture',$2::text)",[day,owner]);
 const request='00000000-0000-4000-8000-000000000901';
 await identity(owner,'authenticated');
 const pending=await scalar('select prepare_branch_daily_close($1,default_branch_id(),$2)',[request,day]);
 assert.equal(pending.status,'awaiting_approval');assert.equal(pending.snapshot.report.net_billed,100);
 assert.equal(pending.snapshot.payment_activity.cash_collected,100);assert.equal(pending.snapshot.expenses.total,10);
 assert.equal(pending.snapshot.report.actual_profit,null);assert.equal(pending.snapshot.shift_reconciliation.length,1);
 assert.equal(pending.snapshot.shift_reconciliation[0].difference,-2);
 assert.equal((await scalar('select prepare_branch_daily_close($1,default_branch_id(),$2)',[request,day])).close_id,pending.close_id);
 await assert.rejects(()=>db.query('select prepare_branch_daily_close(gen_random_uuid(),default_branch_id(),$1)',[day]),/already has a close record/);
 await identity(branchManager,'authenticated');
 await assert.rejects(()=>db.query('select approve_branch_daily_close(default_branch_id(),$1)',[day]),/Owner approval required/);
 await identity(owner,'authenticated');
 const approved=await scalar('select approve_branch_daily_close(default_branch_id(),$1)',[day]);
 assert.equal(approved.status,'approved');assert.equal(approved.approved_by,owner);
 const correction='00000000-0000-4000-8000-000000000902';
 const correctionId=await scalar("select record_branch_daily_close_correction($1,$2,'Documented bank receipt clarification',$3::jsonb)",[correction,pending.close_id,JSON.stringify({note:'QA-only clarification'})]);
 assert.equal(await scalar("select record_branch_daily_close_correction($1,$2,'Documented bank receipt clarification',$3::jsonb)",[correction,pending.close_id,JSON.stringify({note:'QA-only clarification'})]),correctionId);
 const reread=await scalar('select get_branch_daily_close(default_branch_id(),$1)',[day]);
 assert.equal(reread.snapshot.report.net_billed,100);assert.equal(reread.corrections.length,1);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select get_branch_daily_close(default_branch_id(),$1)',[day]),/Owner or authorized branch manager required/);
 await identity(owner,'postgres');
 await assert.rejects(()=>db.query("update private.branch_daily_closures set snapshot='{}'::jsonb where close_id=$1",[pending.close_id]),/immutable|approval|correction record/);
 await assert.rejects(()=>db.query('delete from private.branch_daily_closures where close_id=$1',[pending.close_id]),/retained/);
 await assert.rejects(()=>db.query('update private.branch_daily_close_corrections set reason=\'Changed\' where correction_id=$1',[correctionId]),/immutable/);
});
await test('daily close blocks an unapproved shift spanning its date',async()=>{
 const day=await scalar('select current_date-3');await identity(owner,'postgres');
 await db.query("insert into business_cashier_shifts(shift_id,branch_id,cashier_id,opening_cash,status,opened_at,closed_at) values(gen_random_uuid(),$1,$2,0,'awaiting_approval',$3::date::timestamp+'08:00',$3::date::timestamp+'17:00')",[branch2.branch_id,branchManager,day]);
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query('select prepare_branch_daily_close(gen_random_uuid(),$1,$2)',[branch2.branch_id,day]),/closed and owner-approved/);
});
await test('inventory COGS uses FIFO receipt costs and keeps unknown stock visible',async()=>{
 await identity('','postgres');
 const branch=await scalar('select default_branch_id()');
 const businessDay=await scalar('select private.fleet_current_business_day($1)::text',[branch]);
 const supplier='00000000-0000-4000-8000-000000000930';
 await db.query("insert into business_suppliers(supplier_id,branch_id,name,created_by) values($1,$2,'Local FIFO supplier',$3)",[supplier,branch,owner]);
 // Establish an explicitly counted opening balance; opening cost is unknown.
 await db.query("insert into business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id) values(gen_random_uuid(),$1,$2,'count',10,10,'Local opening count fixture',$3)",[branch,product,owner]);
 await db.query("insert into business_invoices(invoice_id,service_name,total,branch_id,issued_at) values('COST-UNKNOWN','Local cost coverage fixture',100,$1,clock_timestamp())",[branch]);
 await db.query("update business_catalog_items set stock_quantity=9 where item_id=$1",[product]);
 await db.query("insert into business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,invoice_id) values(gen_random_uuid(),$1,$2,'pos_sale',10,9,'Local uncosted sale fixture',$3,'COST-UNKNOWN')",[branch,product,owner]);
 const purchaseA='00000000-0000-4000-8000-000000000931';
 const purchaseB='00000000-0000-4000-8000-000000000932';
 await db.query("insert into business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id) values(gen_random_uuid(),$1,$2,'count',9,0,'Local reconciliation count fixture',$3)",[branch,product,owner]);
 await db.query('update business_catalog_items set stock_quantity=0 where item_id=$1',[product]);
 for (const [purchase,reference,qty,cost,before] of [[purchaseA,'LOCAL-COST-1',2,50,0],[purchaseB,'LOCAL-COST-2',3,70,2]]) {
  await db.query("insert into business_purchase_orders(purchase_id,branch_id,supplier_id,invoice_reference,status,total_cost,request_payload,created_by,received_at) values($1,$2,$3,$4,'received',$5,'{}'::jsonb,$6,clock_timestamp())",[purchase,branch,supplier,reference,qty*cost,owner]);
  await db.query("insert into business_purchase_lines(purchase_id,item_id,item_name,quantity,unit_cost) values($1,$2,'Local FIFO product',$3,$4)",[purchase,product,qty,cost]);
  await db.query("insert into business_inventory_receipts(receipt_id,purchase_id,branch_id,received_by) values(gen_random_uuid(),$1,$2,$3)",[purchase,branch,owner]);
  await db.query("update business_catalog_items set stock_quantity=$1 where item_id=$2",[before+qty,product]);
  await db.query("insert into business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,purchase_id,reason,actor_id) values(gen_random_uuid(),$1,$2,'purchase_receipt',$3,$4,$5,'Local purchase receipt fixture',$6)",[branch,product,before,before+qty,purchase,owner]);
 }
 await db.query("insert into business_invoices(invoice_id,service_name,total,branch_id,issued_at) values('COST-KNOWN','Local FIFO sale fixture',400,$1,clock_timestamp())",[branch]);
 await db.query('update business_catalog_items set stock_quantity=1 where item_id=$1',[product]);
 await db.query("insert into business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,invoice_id) values(gen_random_uuid(),$1,$2,'pos_sale',5,1,'Local FIFO sale fixture',$3,'COST-KNOWN')",[branch,product,owner]);
 await identity(owner,'authenticated');
 const window=await scalar('select public.get_owner_inventory_cost_context($1,$2::date,$2::date)',[branch,businessDay]);
 assert.equal(Number(window.inventory_cogs_known),240);
 assert.equal(Number(window.known_cost_units),4);
 assert.equal(Number(window.unknown_cost_units),1);
 assert.equal(window.cost_coverage_complete,false);
 assert.equal(Number(window.cost_coverage_percent),80);
 await identity('','postgres');
 await db.query('update business_catalog_items set stock_quantity=2 where item_id=$1',[product]);
 await db.query("insert into business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,invoice_id) values(gen_random_uuid(),$1,$2,'pos_refund',1,2,'Local one-unit returned-stock fixture',$3,'COST-KNOWN')",[branch,product,owner]);
 await identity(owner,'authenticated');
 const afterReturn=await scalar('select public.get_owner_inventory_cost_context($1,$2::date,$2::date)',[branch,businessDay]);
 assert.equal(Number(afterReturn.inventory_cogs_known),190,'one returned FIFO unit reverses its original 50 EGP cost');
 assert.equal(Number(afterReturn.known_cost_units),3);
 assert.equal(Number(afterReturn.unknown_cost_units),1);
 assert.equal(afterReturn.cost_coverage_complete,false);
 await identity('','postgres');
 assert.equal(await scalar("select has_table_privilege('authenticated','private.inventory_cogs_allocations','select')"),false);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_inventory_cost_context($1,$2::date,$2::date)',[branch,businessDay]),/Owner inventory cost report access/);
});
await test('service completion snapshots branch recipe, issues materials once and reports unknown cost truthfully',async()=>{
 await identity('','postgres');
 const branch=await scalar('select default_branch_id()');
 const businessDay=await scalar('select private.fleet_current_business_day($1)::text',[branch]);
 const supplier='00000000-0000-4000-8000-000000000940';
 const serviceOrder='00000000-0000-4000-8000-000000000941';
 const parentOrder='00000000-0000-4000-8000-000000000942';
 const booking='00000000-0000-4000-8000-000000000943';
 const invoice='SERVICE-MATERIAL-COST';
 const draft='00000000-0000-4000-8000-000000000944';
 const issue='00000000-0000-4000-8000-000000000945';
 const event='00000000-0000-4000-8000-000000000946';
 const requestId='00000000-0000-4000-8000-000000000947';
 const purchase='00000000-0000-4000-8000-000000000948';
 await db.query("insert into business_suppliers(supplier_id,branch_id,name,created_by) values($1,$2,'Recipe cost supplier',$3)",[supplier,branch,owner]);
 const priorQty=Number(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product]));
 await db.query("update business_catalog_items set stock_quantity=0 where item_id=$1",[product]);
 await db.query("insert into business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id) values(gen_random_uuid(),$1,$2,'count',$3,0,'Recipe test reset count',$4)",[branch,product,priorQty,owner]);
 await db.query("insert into business_purchase_orders(purchase_id,branch_id,supplier_id,invoice_reference,status,total_cost,request_payload,created_by,received_at) values($1,$2,$3,'LOCAL-SERVICE-MATERIAL-1','received',37.5,'{}',$4,clock_timestamp())",[purchase,branch,supplier,owner]);
 await db.query("insert into business_purchase_lines(purchase_id,item_id,item_name,quantity,unit_cost) values($1,$2,'Test product',5,7.5)",[purchase,product]);
 await db.query("insert into business_inventory_receipts(receipt_id,purchase_id,branch_id,received_by) values(gen_random_uuid(),$1,$2,$3)",[purchase,branch,owner]);
 await db.query("update business_catalog_items set stock_quantity=5 where item_id=$1",[product]);
 await db.query("insert into business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,purchase_id,reason,actor_id) values(gen_random_uuid(),$1,$2,'purchase_receipt',0,5,$3,'Local service-material FIFO lot',$4)",[branch,product,purchase,owner]);
 await identity(owner,'authenticated');
 const recipe=await scalar("select public.save_service_material_recipe($1,$2,$3,$4::jsonb,'Local QA service recipe',true)",[requestId,branch,service,JSON.stringify([{item_id:product,quantity:2}])]);
 assert.equal(recipe.recipe_version,1);assert.equal(recipe.replayed,false);
 const context=await scalar('select public.get_service_material_recipe_context($1)',[branch]);
 assert.equal(context.recipes.length,1);assert.equal(context.recipes[0].enabled,true);
 assert.equal(context.recipes[0].lines[0].quantity,2);
 await identity('','postgres');
 const quote={arithmetic_version:'cashier_tax_v2',total:150,invoice_discount_exact:0,lines:[{line_id:'service-material-line',item_type:'service',item_id:service,quantity:1,unit_price:150,base_before_discount_exact:150,refundable_amount:150,tax_amount_exact:0,item_discount_exact:0,invoice_discount_exact:0}]};
 await db.exec('set session_replication_role=replica');
 await db.query("insert into private.cashier_reviewed_drafts(draft_id,actor_id,branch_id,version,payload,quote) values($1,$2,$3,1,'{}',$4::jsonb)",[draft,owner,branch,JSON.stringify(quote)]);
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,order_type,branch_id,created_by,status) values($1,'LOCAL-MATERIAL-PARENT',$2,'Recipe service','service',$3,$4,'completed')",[parentOrder,alice,branch,owner]);
 await db.query("insert into public.business_invoices(invoice_id,order_id,service_name,total,discount,sale_type,payment_method,commission_total,commission_share,workers,branch_id,created_by,commission_model) values($1,$2,'Recipe service',150,0,'service','cash',0,0,'[]',$3,$4,'cashier_frozen_lines')",[invoice,parentOrder,branch,owner]);
 await db.query("insert into private.cashier_invoice_postings(request_id,actor_id,payload,draft_id,invoice_id,order_id,branch_id,quote,subject,creator_xid) values($1,$2,'{}',$3,$4,$5,$6,$7::jsonb,'{}',txid_current())",[issue,owner,draft,invoice,parentOrder,branch,JSON.stringify(quote)]);
 await db.query("insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status) values($1,$2,$3,$4,$5,'Recipe service',current_date,'12:00','completed')",[booking,alice,branch,vehicle,service]);
 await db.query("insert into public.business_orders(order_id,order_number,customer_id,service_name,booking_id,order_type,branch_id,created_by,status,assigned_staff_ids) values($1,'LOCAL-MATERIAL-WORK',$2,'Recipe service',$3,'service',$4,$5,'completed',array[$6::uuid])",[serviceOrder,alice,booking,branch,owner,employee]);
 await db.query("insert into private.cashier_service_worklines(order_id,booking_id,invoice_id,line_id,unit_number,branch_id,item_id,base_before_discount_exact,allocated_payable,creator_xid) values($1,$2,$3,'service-material-line',1,$4,$5,150,150,txid_current())",[serviceOrder,booking,invoice,branch,service]);
 await db.query("insert into private.cashier_service_commissions(order_id,staff_id,staff_name,base_before_discount_exact,rate_percent,assigned_count,amount,employment_snapshot) values($1,$2,'QA employee',150,0,1,0,'{}')",[serviceOrder,employee]);
 await db.query("insert into private.service_work_ledger(event_id,actor_id,target_kind,order_id,expected_status,next_status,reason,purpose,creator_xid) values($1,$2,'order',$3,'quality_check','completed','Local material-cost completion','canonical_management_certification',txid_current())",[event,owner,serviceOrder]);
 await db.query("insert into private.service_material_recipe_snapshots(order_id,invoice_id,branch_id,service_item_id,recipe_version,configured,lines) values($1,$2,$3,$4,1,true,$5::jsonb)",[serviceOrder,invoice,branch,service,JSON.stringify([{item_id:product,name:'Test product',quantity:2}])]);
 await db.exec('set session_replication_role=origin');
 await identity(owner,'postgres');
 await db.query("insert into private.cashier_service_earnings(order_id,staff_id,work_event) values($1,$2,$3)",[serviceOrder,employee,event]);
 assert.equal(Number(await scalar('select stock_quantity from business_catalog_items where item_id=$1',[product])),3,'recipe issue deducts exactly its configured branch stock');
 assert.equal(Number(await scalar("select count(*) from business_inventory_movements where invoice_id=$1 and event_type='service_use'",[invoice])),1);
 assert.equal(Number(await scalar("select known_cost_egp from private.service_material_cost_assessments where work_event=$1",[event])),15);
 await assert.rejects(()=>db.query("insert into private.cashier_service_earnings(order_id,staff_id,work_event) values($1,$2,$3)",[serviceOrder,employee,event]),/duplicate key/);
 assert.equal(Number(await scalar("select count(*) from public.business_inventory_movements where invoice_id=$1 and event_type='service_use'",[invoice])),1,'a repeated completion event cannot issue materials twice');
 await identity(owner,'authenticated');
 const window=await scalar('select public.get_owner_inventory_cost_context($1,$2::date,$2::date)',[branch,businessDay]);
 assert.equal(Number(window.service_material_cogs_known),15);
 assert.equal(Number(window.service_material_unknown_cost_units),0);
 assert.equal(Number(window.service_work_units_completed)>=1,true);
 assert.equal(window.cost_coverage_complete,false,'uncosted opening/count stock and unconfigured legacy service work stay visible');
 await identity(branchManager,'authenticated');
 await assert.rejects(()=>db.query('select public.get_service_material_recipe_context($1)',[branch]),/Owner inventory recipe access/);
 await assert.rejects(()=>db.query("select public.save_service_material_recipe(gen_random_uuid(),$1,$2,'[]'::jsonb,'Manager should be denied',true)",[branch,service]),/Owner inventory recipe access/);
 await identity('','postgres');
 assert.equal(await scalar("select has_table_privilege('authenticated','private.service_material_recipes','select')"),false);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.service_material_consumptions','select')"),false);
});
await test('employee completed-service history follows current branch access after revocation',async()=>{
 const branch=await scalar('select default_branch_id()');
 const serviceOrder='00000000-0000-4000-8000-000000000941';
 const visibleRange="clock_timestamp()-interval '1 day',clock_timestamp()+interval '1 day'";
 await identity(employee,'authenticated');
 const visible=await scalar(`select public.hr_completed_service_activity(${visibleRange},$1)`,[employee]);
 assert.ok(visible.some(row=>row.order_id===serviceOrder),'assigned branch activity remains visible');
 await identity(owner,'postgres');
 await db.query('delete from public.staff_branch_access where user_id=$1 and branch_id=$2',[employee,branch]);
 await identity(employee,'authenticated');
 const revoked=await scalar(`select public.hr_completed_service_activity(${visibleRange},$1)`,[employee]);
 assert.equal(revoked.some(row=>row.order_id===serviceOrder),false,'revoked branch activity is hidden immediately');
 await identity(owner,'postgres');
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[employee,branch]);
});
await test('operational commission report keeps owner scope through the invoker wrapper and helper',async()=>{
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid)'::regprocedure"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid)','execute')"),true);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query("select public.operational_commission_report(now()-interval '1 day',now()+interval '1 day',null,null)"),/Current owner session required/);
 await assert.rejects(()=>db.query("select private.operational_commission_report(now()-interval '1 day',now()+interval '1 day',null,null)"),/Current owner session required/);
 await identity(owner,'authenticated');
 const report=await scalar("select public.operational_commission_report(now()-interval '1 day',now()+interval '1 day',null,null)");
 assert.ok(Array.isArray(report));
 await identity('','anon');
 await assert.rejects(()=>db.query("select public.operational_commission_report(now()-interval '1 day',now()+interval '1 day',null,null)"),/permission denied/);
 await identity('','postgres');
});
await test('branch payroll uses actual attendance minutes, owner override is audited, and totals remain singular',async()=>{
 const branchA=await scalar('select default_branch_id()');
 await identity(owner,'postgres');
 const branchB=await scalar("insert into public.business_branches(name_ar,name_en) values('فرع توزيع','Allocation branch') returning branch_id");
 const staff='00000000-0000-4000-8000-000000000971';
 const payroll='00000000-0000-4000-8000-000000000972';
 const punchA='00000000-0000-4000-8000-000000000973';
 const punchB='00000000-0000-4000-8000-000000000974';
 await db.query("insert into auth.users values($1)",[staff]);
 await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[staff]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role) values($1,'Branch Allocation QA','employee')",[staff]);
 await db.query("insert into public.staff_branch_access(user_id,branch_id) values($1,$2),($1,$3)",[staff,branchA,branchB]);
 sessionFor.set(staff,'00000000-0000-4000-8000-000000000979');
 await db.query("insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on) values($1,100,0,'EGP','2020-02-01')",[staff]);
 await db.query(`insert into private.hr_attendance(id,staff_id,branch_id,clock_in,clock_out,request_id) values
   ($1,$2,$3,'2020-02-02 08:00+00','2020-02-02 10:00+00',$4),
   ($5,$2,$6,'2020-02-02 10:00+00','2020-02-02 13:00+00',$7)`,[punchA,staff,branchA,'00000000-0000-4000-8000-000000000975',punchB,branchB,'00000000-0000-4000-8000-000000000976']);
 const allocation=await scalar("select private.hr_payroll_branch_allocation($1,'2020-02-02','2020-02-02',100,-10,300)",[staff]);
 assert.equal(allocation.rows.length,2);assert.equal(Number(allocation.rows.find(x=>x.branch_id===branchA).base_amount),40);
 assert.equal(Number(allocation.rows.find(x=>x.branch_id===branchB).base_amount),60);
 assert.equal(Number(allocation.rows.find(x=>x.branch_id===branchA).adjustment_amount),-4);
 assert.equal(Number(allocation.rows.find(x=>x.branch_id===branchB).adjustment_amount),-6);
 assert.equal(Number(allocation.unallocated_base),0);assert.equal(Number(allocation.unallocated_minutes),0);
 await db.query("insert into private.hr_attendance(id,staff_id,branch_id,clock_in,clock_out,request_id) values('00000000-0000-4000-8000-000000000988',$1,null,'2020-02-02 13:00+00','2020-02-02 14:40+00','00000000-0000-4000-8000-000000000989')",[staff]);
 const partialAllocation=await scalar("select private.hr_payroll_branch_allocation($1,'2020-02-02','2020-02-02',100,-10,400)",[staff]);
 assert.equal(Number(partialAllocation.unallocated_minutes),100);assert.equal(Number(partialAllocation.unallocated_base),25);
 assert.equal(Number(partialAllocation.rows.find(x=>x.branch_id===branchA).base_amount),30);
 assert.equal(Number(partialAllocation.rows.find(x=>x.branch_id===branchB).base_amount),45);
 assert.equal(Number(partialAllocation.unallocated_adjustments),-2.5);
 await identity(staff,'authenticated');
 const staffRead=await scalar("select public.hr_action('read',$1::jsonb)",[JSON.stringify({staff_id:staff})]);
 assert.equal(staffRead.branches.length,2);
 const clocked=await scalar("select public.hr_action('clock_in',$1::jsonb)",[JSON.stringify({request_id:'00000000-0000-4000-8000-000000000980',branch_id:branchB})]);
 assert.equal(clocked.branch_id,branchB);
 const clockedOut=await scalar("select public.hr_action('clock_out',$1::jsonb)",[JSON.stringify({request_id:'00000000-0000-4000-8000-000000000981',id:clocked.id})]);
 assert.equal(clockedOut.branch_id,branchB);
 await identity('','postgres');
 const snapshot=JSON.stringify({base_earned:100,commission:20,adjustments:-10,adjustment_lines:[],net:110,
   commission_lines:[{branch_id:branchA,commission:7},{branch_id:branchB,commission:13}],branch_allocation:partialAllocation});
 await db.query("insert into private.hr_payroll(id,staff_id,from_date,to_date,scheduled_minutes,snapshot,request_id,approved_by) values($1,$2,'2020-02-02','2020-02-02',480,$3::jsonb,gen_random_uuid(),$4)",[payroll,staff,snapshot,owner]);
 await identity(owner,'authenticated');
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.get_owner_finance_profit_assessment(uuid,date,date)'::regprocedure"),true,
   'the exposed profit RPC must remain an invoker wrapper');
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_finance_profit_assessment_live(uuid,date,date)','execute')"),true,
   'authenticated callers reach only the live owner-checking boundary');
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_finance_branch_payroll_allocation(uuid,date,date)','execute')"),false,
   'authenticated callers cannot execute the private finance aggregator');
 const beforeA=await scalar("select public.get_owner_finance_profit_assessment($1,'2020-02-02','2020-02-02')",[branchA]);
 const beforeB=await scalar("select public.get_owner_finance_profit_assessment($1,'2020-02-02','2020-02-02')",[branchB]);
 assert.equal(Number(beforeA.payroll_base_earned),30);assert.equal(Number(beforeB.payroll_base_earned),45);
 assert.equal(Number(beforeA.unallocated_payroll_cost),27.5);assert.equal(beforeA.payroll_complete,false);
 assert.equal(beforeA.blockers.includes('payroll_branch_cost_unallocated'),true);
 const request='00000000-0000-4000-8000-000000000977';
 const ownerAllocation=[{branch_id:branchA,base_amount:55,adjustment_amount:-6},{branch_id:branchB,base_amount:45,adjustment_amount:-4}];
 const override=await scalar("select public.record_owner_payroll_branch_allocation($1,$2,$3::jsonb,$4)",[
   request,payroll,JSON.stringify(ownerAllocation),'Owner reconciled branch schedule records']);
 assert.equal(Number(override.unallocated_base),0);assert.equal(Number(override.unallocated_adjustments),0);
 const retry=await scalar("select public.record_owner_payroll_branch_allocation($1,$2,$3::jsonb,$4)",[
   request,payroll,JSON.stringify(ownerAllocation),'Owner reconciled branch schedule records']);
 assert.equal(retry.idempotent_replay,true);
 await assert.rejects(()=>db.query("select public.record_owner_payroll_branch_allocation($1,$2,$3::jsonb,$4)",[
   '00000000-0000-4000-8000-000000000978',payroll,JSON.stringify([{branch_id:branchA,base_amount:101,adjustment_amount:0}]),'Over allocation']),/cannot exceed approved base salary/);
 const afterA=await scalar("select public.get_owner_finance_profit_assessment($1,'2020-02-02','2020-02-02')",[branchA]);
 const afterB=await scalar("select public.get_owner_finance_profit_assessment($1,'2020-02-02','2020-02-02')",[branchB]);
 assert.equal(Number(afterA.payroll_base_earned),55);assert.equal(Number(afterB.payroll_base_earned),45);
 assert.equal(Number(afterA.payroll_adjustments_net),-6);assert.equal(Number(afterB.payroll_adjustments_net),-4);
 assert.equal(Number(afterA.payroll_commission_earned),7);assert.equal(Number(afterB.payroll_commission_earned),13);
 assert.equal(Number(afterA.unallocated_payroll_cost),0);assert.equal(afterA.payroll_complete,true,JSON.stringify(afterA));
 const dashboardA=await scalar("select public.get_owner_finance_dashboard($1,'2020-02-02','2020-02-02')",[branchA]);
 const dashboardB=await scalar("select public.get_owner_finance_dashboard($1,'2020-02-02','2020-02-02')",[branchB]);
 assert.equal(Number(dashboardA.payroll.base_earned),55,'branch finance summary uses allocated base only');
 assert.equal(Number(dashboardB.payroll.base_earned),45,'the other branch receives only its own allocated base');
 assert.equal(Number(dashboardA.payroll.commission_earned),7,'service commission follows its recorded service branch');
 assert.equal(Number(dashboardB.payroll.commission_earned),13,'commission does not repeat in the staff home branch');
 assert.equal(Number(dashboardA.payroll.net_adjustments),-6);
 assert.equal(Number(dashboardB.payroll.net_adjustments),-4);
 assert.equal(Number(dashboardA.payroll.branch_payroll_cost),56);
 assert.equal(Number(dashboardB.payroll.branch_payroll_cost),54);
 assert.equal(Number(dashboardA.payroll.unallocated_payroll_cost),0);
 assert.equal(Number(dashboardA.payroll.branch_payroll_cost)+Number(dashboardB.payroll.branch_payroll_cost),110,
   'branch allocated costs reconcile to one payroll net snapshot, without repeating the staff total');

 const branchBOnly='00000000-0000-4000-8000-000000000990';
 await identity(owner,'postgres');
 await db.query('insert into auth.users values($1)',[branchBOnly]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role) values($1,'Branch B only QA','employee')",[branchBOnly]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[branchBOnly,branchB]);
 await db.query("insert into private.hr_payroll(staff_id,from_date,to_date,scheduled_minutes,snapshot,request_id,approved_by) values($1,'2020-02-01','2020-02-02',480,'{\"base_earned\":25,\"commission\":0,\"adjustments\":0,\"net\":25}'::jsonb,gen_random_uuid(),$2)",[branchBOnly,owner]);
 await identity(owner,'authenticated');
 const isolatedDashboardA=await scalar("select public.get_owner_finance_dashboard($1,'2020-02-02','2020-02-02')",[branchA]);
 const overlappingDashboardB=await scalar("select public.get_owner_finance_dashboard($1,'2020-02-02','2020-02-02')",[branchB]);
 assert.equal(isolatedDashboardA.payroll.period_overlap,false,'a payroll period belonging only to another branch does not block this branch');
 assert.equal(overlappingDashboardB.payroll.period_overlap,true,'the selected branch still flags its own cross-boundary payroll period');

 const financeManager='00000000-0000-4000-8000-000000000991';
 await identity(owner,'postgres');
 await db.query('insert into auth.users values($1)',[financeManager]);
 await db.query('update auth.users set email_confirmed_at=clock_timestamp() where id=$1',[financeManager]);
 sessionFor.set(financeManager,'00000000-0000-4000-8000-000000000992');
 await db.query("insert into public.staff_profiles(user_id,full_name,role,permissions) values($1,'Branch finance QA','manager','{\"financial_reports\":true}'::jsonb)",[financeManager]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[financeManager,branchA]);
 await identity(financeManager,'authenticated');
 assert.equal((await scalar("select public.get_owner_finance_dashboard($1,'2020-02-02','2020-02-02')",[branchA])).branch_id,branchA,
   'explicit branch finance permission can read its authorized branch');
 await assert.rejects(()=>db.query("select public.get_owner_finance_profit_assessment($1,'2020-02-02','2020-02-02')",[branchA]),
   /Current owner session required/,'manager finance-report permission does not grant owner-only profit assessment');
 const allowedAdminReport=await scalar("select public.get_admin_console('2020-02-02 00:00','2020-02-03 00:00',$1,null,null,null,'')",[branchA]);
 assert.equal(allowedAdminReport.financial,true,'explicit financial_reports permission enables the authorized manager report');
 await assert.rejects(()=>db.query("select public.get_owner_finance_dashboard($1,'2020-02-02','2020-02-02')",[branchB]),
   /Finance report access or date range is invalid/,'a branch finance user cannot read another branch report');
 await assert.rejects(()=>db.query("select public.get_admin_console('2020-02-02 00:00','2020-02-03 00:00',$1,null,null,null,'')",[branchB]),
   /Branch access denied/,'the admin console also rejects another branch');
 await assert.rejects(()=>db.query("select public.get_owner_finance_profit_assessment($1,'2020-02-02','2020-02-02')",[branchB]),
   /Current owner session required/,'profit assessment remains owner-only');
 await identity(owner,'postgres');
 await db.query("update public.staff_profiles set permissions='{}'::jsonb where user_id=$1",[financeManager]);
 await identity(financeManager,'authenticated');
 const restrictedAdminReport=await scalar("select public.get_admin_console('2020-02-02 00:00','2020-02-03 00:00',$1,null,null,null,'')",[branchA]);
 assert.equal(restrictedAdminReport.role,'manager');
 assert.equal(restrictedAdminReport.financial,false,'manager role alone does not grant financial report access');
 assert.deepEqual(restrictedAdminReport.invoices,[]);
 assert.deepEqual(restrictedAdminReport.payments,[]);
 assert.deepEqual(restrictedAdminReport.shifts,[]);
 assert.equal(restrictedAdminReport.report,null);
 await identity(owner,'postgres');
 await db.query('delete from public.staff_branch_access where user_id=$1',[financeManager]);
 await db.query('delete from public.staff_profiles where user_id=$1',[financeManager]);
 await identity(staff,'authenticated');
 const privatePayrollRead=await scalar("select public.hr_action('read',$1::jsonb)",[JSON.stringify({staff_id:staff})]);
 const privatePayroll=privatePayrollRead.payroll.find(row=>row.id===payroll);
 assert.deepEqual(privatePayroll.branch_allocation_override,{allocations:ownerAllocation},'employee receives approved allocation without the owner reason or actor');
 await assert.rejects(()=>db.query("select public.record_owner_payroll_branch_allocation(gen_random_uuid(),$1,'[]'::jsonb,'Unauthorized attempt')",[payroll]));
 await assert.rejects(()=>db.query("select private.record_owner_payroll_branch_allocation(gen_random_uuid(),$1,'[]'::jsonb,'Unauthorized attempt')",[payroll]),/Owner, non-empty allocation and reason required/);
 await identity(branchManager,'authenticated');
 await assert.rejects(()=>db.query("select public.record_owner_payroll_branch_allocation(gen_random_uuid(),$1,$2::jsonb,'Manager role does not inherit owner override')",[
   payroll,JSON.stringify([{branch_id:branchA,base_amount:10,adjustment_amount:0}])]),/Owner, non-empty allocation and reason required/);
 await assert.rejects(()=>db.query("select private.record_owner_payroll_branch_allocation(gen_random_uuid(),$1,$2::jsonb,'Manager role does not inherit owner override')",[
   payroll,JSON.stringify([{branch_id:branchA,base_amount:10,adjustment_amount:0}])]),/Owner, non-empty allocation and reason required/);
 await identity('','postgres');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='owner_payroll_branch_allocation_saved' and entity_id=$1",[payroll])),1);
 assert.equal(await scalar("select has_function_privilege('anon','public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)','execute')"),true);
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)'::regprocedure"),true);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.hr_payroll_branch_allocation_overrides','select')"),false);

 const unassignedStaff='00000000-0000-4000-8000-000000000982';
 await db.query("insert into auth.users values($1)",[unassignedStaff]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role) values($1,'Unallocated payroll QA','employee')",[unassignedStaff]);
 await db.query('insert into public.staff_branch_access(user_id,branch_id) values($1,$2)',[unassignedStaff,branchA]);
 await db.query("insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on) values($1,50,0,'EGP','2020-02-02')",[unassignedStaff]);
 const signConflictAllocation=await scalar("select private.hr_payroll_branch_allocation($1,'2020-02-02','2020-02-02',50,-50,0)",[unassignedStaff]);
 await db.query("insert into private.hr_payroll(staff_id,from_date,to_date,scheduled_minutes,snapshot,request_id,approved_by) values($1,'2020-02-02','2020-02-02',480,$2::jsonb,gen_random_uuid(),$3)",[
   unassignedStaff,JSON.stringify({base_earned:50,commission:0,adjustments:-50,adjustment_lines:[],net:0,commission_lines:[],branch_allocation:signConflictAllocation}),owner]);
 await identity(owner,'authenticated');
 const signConflict=await scalar("select public.get_owner_finance_profit_assessment($1,'2020-02-02','2020-02-02')",[branchA]);
 assert.equal(signConflict.payroll_complete,false,'an unallocated deduction cannot cancel unallocated base salary');
 assert.equal(Number(signConflict.unallocated_payroll_cost)>=100,true);
});

await test('owner profit assessment reconciles revenue, FIFO COGS, payroll once, and incurred expenses',async()=>{
 const branch=await scalar('select default_branch_id()');
 const testStaff='00000000-0000-4000-8000-000000000983';
 const invoiceId='SERVICE-MATERIAL-COST';
 await identity(owner,'postgres');
 await db.query("insert into auth.users values($1)",[testStaff]);
 await db.query("insert into staff_profiles(user_id,full_name,role) values($1,'P&L QA worker','employee')",[testStaff]);
 await db.query("insert into staff_branch_access(user_id,branch_id) values($1,$2)",[testStaff,branch]);
 await db.query("insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on) values($1,100,0,'EGP','2020-01-01')",[testStaff]);
 const payrollSnapshot=JSON.stringify({base_earned:100,commission:25,adjustments:0,adjustment_lines:[],net:125,
   commission_lines:[{invoice_id:invoiceId,branch_id:branch,commission:25}],
   branch_allocation:{rows:[{branch_id:branch,actual_minutes:480,base_amount:100,adjustment_amount:0}],total_minutes:480,unallocated_minutes:0,unallocated_base:0,unallocated_adjustments:0}});
 await db.query("insert into private.hr_payroll(id,staff_id,from_date,to_date,scheduled_minutes,snapshot,request_id,approved_by) values('00000000-0000-4000-8000-000000000981',$1,'2020-01-02','2020-01-02',480,$3::jsonb,'00000000-0000-4000-8000-000000000982',$2)",[testStaff,owner,payrollSnapshot]);
 await db.query("insert into business_expenses(branch_id,expense_date,category,amount,note,created_by) values($1,'2020-01-02','water',50,'Local P&L fixture',$2::text)",[branch,owner]);
 // Re-date the completed service-cost fixture into this local period so one
 // owner P&L invocation proves tax, service COGS, payroll, expenses and crew
 // commission arithmetic together. This is an isolated PGlite fixture only.
 const serviceWork=await scalar('select order_id from private.cashier_service_worklines where invoice_id=$1',[invoiceId]);
 const serviceItem=await scalar('select item_id from private.cashier_service_worklines where invoice_id=$1',[invoiceId]);
 await db.exec('set session_replication_role=replica');
 await db.query("update business_invoices set issued_at='2020-01-02 12:00+02',document_snapshot='{"+"\"tax_amount\":0}'::jsonb where invoice_id=$1",[invoiceId]);
 await db.query("update private.cashier_invoice_postings set quote=jsonb_set(quote,'{tax_amount_exact}','0'::jsonb,true) where invoice_id=$1",[invoiceId]);
 const parentOrder=await scalar('select order_id from business_invoices where invoice_id=$1',[invoiceId]);
 await db.query("insert into business_order_items(order_id,item_id,item_name,quantity,unit_price,subtotal) values($1,$2,'P&L QA wash',1,150,150)",[parentOrder,serviceItem]);
 await db.exec('set session_replication_role=origin');
 const shift='00000000-0000-4000-8000-000000000984';
 const payment='00000000-0000-4000-8000-000000000985';
 const opsWorker='00000000-0000-4000-8000-000000000986';
 await db.query("insert into business_cashier_shifts(shift_id,branch_id,cashier_id,opening_cash,status,opened_at,closed_at) values($1,$2,$3,0,'closed','2020-01-02 08:00+02','2020-01-02 18:00+02')",[shift,branch,owner]);
 await db.query("insert into business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id,created_at) values($1,$2,$3,'sale','cash',150,$4,'2020-01-02 12:30+02')",[payment,shift,invoiceId,owner]);
 await db.query("insert into private.operational_workers(worker_id,branch_id,full_name,job_title,commission_percent,is_test_fixture,created_by) values($1,$2,'P&L crew member','Washer',10,true,$3)",[opsWorker,branch,owner]);
 await db.query("insert into private.operational_service_commissions(order_id,worker_id,invoice_id,branch_id,item_id,line_id,base_before_discount_ex_tax,commission_percent,assigned_count,amount,worker_name_snapshot,policy_snapshot) values($1,$2,$3,$4,$5,'service-material-line',150,10,1,15,'P&L crew member','{}'::jsonb)",[serviceWork,opsWorker,invoiceId,branch,serviceItem]);
 await db.query("insert into private.operational_commission_ledger(order_id,worker_id,event_type,payment_id,amount,created_at) values($1,$2,'earned',$3,15,'2020-01-02 12:30+02')",[serviceWork,opsWorker,payment]);
 await identity(owner,'authenticated');
 const assessment=await scalar("select public.get_owner_finance_profit_assessment($1,'2020-01-02','2020-01-02')",[branch]);
 assert.equal(assessment.confirmed,true,JSON.stringify(assessment));
 assert.equal(Number(assessment.revenue_ex_vat),150);
 assert.equal(Number(assessment.inventory_cogs),15,'service materials are included in cost of sales');
 assert.equal(Number(assessment.gross_profit),135,JSON.stringify(assessment));
 assert.equal(Number(assessment.payroll_base_earned),100);
 assert.equal(Number(assessment.payroll_commission_earned),25,'commission comes from the approved payroll snapshot once');
 assert.equal(Number(assessment.payroll_cost),125);
 assert.equal(Number(assessment.operating_expenses),50);
 assert.equal(Number(assessment.operational_worker_commission_cost),15);
 assert.equal(Number(assessment.labor_cost_total),140);
 assert.equal(Number(assessment.net_profit),-55);
 assert.equal(assessment.payroll_commission_basis.includes('Included once'),true);
 const overlapWorker=testStaff;
 await identity(owner,'postgres');
 await db.query("insert into private.operational_workers(worker_id,branch_id,full_name,job_title,commission_percent,is_test_fixture,created_by) values($1,$2,'Overlapping payroll worker','Washer',5,true,$3)",[overlapWorker,branch,owner]);
 await db.query("insert into private.operational_service_commissions(order_id,worker_id,invoice_id,branch_id,item_id,line_id,base_before_discount_ex_tax,commission_percent,assigned_count,amount,worker_name_snapshot,policy_snapshot) values($1,$2,$3,$4,$5,'overlap-line',150,5,1,7.5,'Overlapping payroll worker','{}'::jsonb)",[serviceWork,overlapWorker,invoiceId,branch,serviceItem]);
 await db.query("insert into private.operational_commission_ledger(order_id,worker_id,event_type,payment_id,amount,created_at) values($1,$2,'earned',$3,7.5,'2020-01-02 12:30+02')",[serviceWork,overlapWorker,payment]);
 await identity(owner,'authenticated');
 const overlap=await scalar("select public.get_owner_finance_profit_assessment($1,'2020-01-02','2020-01-02')",[branch]);
 assert.equal(overlap.confirmed,false);
 assert.equal(overlap.net_profit,null);
 assert.equal(overlap.blockers.includes('operational_commission_overlaps_hr_payroll'),true);
 const incomplete=await scalar("select public.get_owner_finance_profit_assessment($1,'2020-01-03','2020-01-03')",[branch]);
 assert.equal(incomplete.confirmed,false);
 assert.equal(incomplete.net_profit,null);
 assert.equal(incomplete.blockers.includes('approved_payroll_period_missing'),true);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query("select public.get_owner_finance_profit_assessment($1,'2020-01-02','2020-01-02')",[branch]),/Current owner session required/);
 await identity(alice,'authenticated');
 await assert.rejects(()=>db.query("select public.get_owner_finance_profit_assessment($1,'2020-01-02','2020-01-02')",[branch]),/Current owner session required/);
 await identity('','postgres');
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_finance_profit_assessment(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_finance_profit_assessment(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_finance_profit_assessment_live(uuid,date,date)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_finance_branch_payroll_allocation(uuid,date,date)','execute')"),false);
});
await test('owner inventory finance summary separates received asset value from draft orders',async()=>{
 const branch=await scalar('select default_branch_id()');
 const item=await scalar("select item_id from public.business_catalog_items where branch_id=$1 and item_type='product' and stock_quantity is not null and is_active order by name limit 1",[branch]);
 assert.ok(item,'local fixture must have an active counted product');
 const supplier='00000000-0000-4000-8000-000000000910';
 const received='00000000-0000-4000-8000-000000000911';
 const receipt='00000000-0000-4000-8000-000000000912';
 const draft='00000000-0000-4000-8000-000000000913';
 await identity(owner,'authenticated');
 const day=await scalar("select (now() at time zone time_zone)::date::text from public.business_branches where branch_id=$1",[branch]);
 const before=await scalar('select public.get_owner_inventory_purchase_summary($1,$2::date,$2::date)',[branch,day]);
 await db.query("select public.save_inventory_supplier($1,$2,'Profit QA supplier','', '')",[supplier,branch]);
 await db.query("select public.create_inventory_purchase($1,$2,$3,'P&L received inventory QA',$4::jsonb)",[received,branch,supplier,JSON.stringify([{item_id:item,quantity:3,unit_cost:4}])]);
 await db.query('select public.receive_inventory_purchase($1,$2)',[receipt,received]);
 await db.query("select public.create_inventory_purchase($1,$2,$3,'P&L draft inventory QA',$4::jsonb)",[draft,branch,supplier,JSON.stringify([{item_id:item,quantity:2,unit_cost:4}])]);
 const summary=await scalar('select public.get_owner_inventory_purchase_summary($1,$2::date,$2::date)',[branch,day]);
 assert.equal(Number(summary.received_order_count),Number(before.received_order_count)+1);
 assert.equal(Number(summary.received_inventory_value),Number(before.received_inventory_value)+12);
 assert.equal(Number(summary.received_units),Number(before.received_units)+3);
 assert.equal(Number(summary.draft_order_count),Number(before.draft_order_count)+1);
 assert.equal(Number(summary.draft_order_value),Number(before.draft_order_value)+8);
 const supplierRow=summary.by_supplier.find(row=>row.supplier_id===supplier);
 assert.equal(supplierRow.supplier_name,'Profit QA supplier');
 assert.equal(Number(supplierRow.received_inventory_value),12);
 assert.match(summary.basis,/not operating expense or proof of cash paid/);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_inventory_purchase_summary($1,$2::date,$2::date)',[branch,day]),/Owner inventory purchase report access/);
 await assert.rejects(()=>db.query('select private.owner_inventory_purchase_summary($1,$2::date,$2::date)',[branch,day]),/Owner inventory purchase report access/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_inventory_purchase_summary($1,$2::date,$2::date)',[branch,day]),/permission denied/);
 await identity('','postgres');
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_inventory_purchase_summary(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_inventory_purchase_summary(uuid,date,date)','execute')"),true);
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.get_owner_inventory_purchase_summary(uuid,date,date)'::regprocedure"),true);
});
await test('owner operational assistant analytics is branch-scoped, aggregate-only and denied to staff/anon',async()=>{
 const defaultBranch=await scalar('select default_branch_id()');
 const day=await scalar('select (now() at time zone time_zone)::date::text from public.business_branches where branch_id=$1',[defaultBranch]);
 const from=await scalar("select ($1::date-30)::text",[day]);
 await identity('','postgres');
 const branch=await scalar("insert into public.business_branches(name_ar,name_en,is_default) values('اختبار دورة العميل','Customer lifecycle test',false) returning branch_id");
 const service=await scalar("insert into public.business_catalog_items(branch_id,item_type,name,price) values($1,'service','Lifecycle fixture service',10) returning item_id",[branch]);
 await db.query(`create temporary table lifecycle_fixture as
   select gen_random_uuid() customer_id,n::integer,
     gen_random_uuid() vehicle_id,
     case when n<=25 then $1::date-30 when n<=50 then $1::date-120 else $1::date-240 end visit_date
   from generate_series(1,55) n`,[day]);
 await db.query('insert into auth.users(id) select customer_id from lifecycle_fixture');
 await db.query(`insert into public.customers(id,full_name,phone,email)
   select customer_id,'Lifecycle fixture '||n,'+20100000'||lpad(n::text,4,'0'),
     'lifecycle-fixture-'||n||'@example.test' from lifecycle_fixture`);
 await db.query(`insert into public.vehicles(id,customer_id,brand,model,plate_number,vehicle_class_code)
   select vehicle_id,customer_id,'Test','Lifecycle','LIFE-'||n,'sedan' from lifecycle_fixture`);
 await db.exec('begin; alter table public.bookings disable trigger user;');
 await db.query(`insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status)
   select gen_random_uuid(),customer_id,$1,vehicle_id,$2,'Lifecycle fixture',visit_date,'12:00','completed'
   from lifecycle_fixture`,[branch,service]);
 await db.exec('alter table public.bookings enable trigger user; commit;');
 await identity(owner,'authenticated');
 const result=await scalar('select public.get_owner_operational_assistant_analytics($1,$2::date,$3::date)',[branch,from,day]);
 assert.equal(result.branch_id,branch);assert.equal(result.scope,'selected_active_branch');assert.equal(result.from,from);assert.equal(result.to,day);
 assert.equal(result.metrics.length,19);
 const lifecycle=Object.fromEntries(result.metrics.map(row=>[row.code,row]));
 assert.equal(Number(lifecycle.customer_lifecycle_sample.value),55);
 assert.equal(lifecycle.customer_lifecycle_active_90d.value,null,'all lifecycle buckets must be withheld when any bucket is small to prevent subtraction');
 assert.equal(lifecycle.customer_lifecycle_at_risk_91_180d.value,null);
 assert.equal(lifecycle.customer_lifecycle_lapsed_over_180d.value,null);
 assert.equal(result.metrics.some(row=>JSON.stringify(row).includes('customer_id')||JSON.stringify(row).includes('actor_id')),false);
 await identity('','postgres');
 const eligibleBranch=await scalar("insert into public.business_branches(name_ar,name_en,is_default) values('اختبار عينة كافية','Lifecycle eligible test',false) returning branch_id");
 const eligibleService=await scalar("insert into public.business_catalog_items(branch_id,item_type,name,price) values($1,'service','Eligible lifecycle fixture service',10) returning item_id",[eligibleBranch]);
 await db.query(`create temporary table lifecycle_eligible_fixture as
   select gen_random_uuid() customer_id,n::integer,
     gen_random_uuid() vehicle_id,
     case when n<=20 then $1::date-30 when n<=40 then $1::date-120 else $1::date-240 end visit_date
   from generate_series(1,60) n`,[day]);
 await db.query('insert into auth.users(id) select customer_id from lifecycle_eligible_fixture');
 await db.query(`insert into public.customers(id,full_name,phone,email)
   select customer_id,'Lifecycle eligible fixture '||n,'+20110000'||lpad(n::text,4,'0'),
     'lifecycle-eligible-'||n||'@example.test' from lifecycle_eligible_fixture`);
 await db.query(`insert into public.vehicles(id,customer_id,brand,model,plate_number,vehicle_class_code)
   select vehicle_id,customer_id,'Test','Eligible lifecycle','ELIG-'||n,'sedan' from lifecycle_eligible_fixture`);
 await db.exec('begin; alter table public.bookings disable trigger user;');
 await db.query(`insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,status)
   select gen_random_uuid(),customer_id,$1,vehicle_id,$2,'Eligible lifecycle fixture',visit_date,'12:00','completed'
   from lifecycle_eligible_fixture`,[eligibleBranch,eligibleService]);
 await db.exec('alter table public.bookings enable trigger user; commit;');
 await identity(owner,'authenticated');
 const eligible=await scalar('select public.get_owner_operational_assistant_analytics($1,$2::date,$3::date)',[eligibleBranch,from,day]);
 const eligibleMetrics=Object.fromEntries(eligible.metrics.map(row=>[row.code,row]));
 assert.equal(eligibleMetrics.customer_lifecycle_sample.value,60);
 assert.equal(eligibleMetrics.customer_lifecycle_active_90d.value,20);
 assert.equal(eligibleMetrics.customer_lifecycle_at_risk_91_180d.value,20);
 assert.equal(eligibleMetrics.customer_lifecycle_lapsed_over_180d.value,20);
 const suppressed=await scalar("select public.get_owner_operational_assistant_analytics($1,'1899-12-02'::date,'1900-01-01'::date)",[branch]);
 const suppressedMetrics=Object.fromEntries(suppressed.metrics.map(row=>[row.code,row]));
 assert.equal(suppressedMetrics.customer_lifecycle_sample.value,null);
 assert.equal(suppressedMetrics.customer_lifecycle_lapsed_over_180d.value,null);
 assert.equal(suppressedMetrics.customer_lifecycle_sample.count,0);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_operational_assistant_analytics(uuid,date,date)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_customer_lifecycle_metrics(uuid,date)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','private.owner_customer_lifecycle_metrics(uuid,date)','execute')"),false);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_operational_assistant_analytics($1,$2::date,$3::date)',[branch,from,day]),/Owner analytics access/);
 await assert.rejects(()=>db.query('select private.owner_operational_assistant_analytics($1,$2::date,$3::date)',[branch,from,day]),/Owner analytics access/);
 await assert.rejects(()=>db.query('select private.owner_customer_lifecycle_metrics($1,$2::date)',[branch,day]),/Owner lifecycle analytics access/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_operational_assistant_analytics($1,$2::date,$3::date)',[branch,from,day]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_operational_assistant_analytics(uuid,date,date)','execute')"),false);
 await identity('','postgres');
});
await test('owner till variance review is aggregate-only and ignores differences at or below one EGP',async()=>{
 const branch=await scalar('select default_branch_id()');
 const day=await scalar('select (now() at time zone time_zone)::date::text from public.business_branches where branch_id=$1',[branch]);
 const from=await scalar("select ($1::date-30)::text",[day]);
 await identity('','postgres');
 await identity(owner,'authenticated');
 const baseline=await scalar('select public.get_owner_till_variance_review_analytics($1,$2::date,$3::date)',[branch,from,day]);
 await identity('','postgres');
 await db.query(`insert into public.business_cashier_shifts(shift_id,branch_id,cashier_id,opening_cash,status,opened_at,closed_at,difference)
   select gen_random_uuid(),$1,$2,0,'closed',now(),now(),v.amount from (values (12.50::numeric),(-25.00::numeric),(0.50::numeric)) v(amount)`,[branch,owner]);
 await identity(owner,'authenticated');
 const result=await scalar('select public.get_owner_till_variance_review_analytics($1,$2::date,$3::date)',[branch,from,day]);
 assert.equal(result.branch_id,branch);assert.equal(result.scope,'selected_active_branch');assert.equal(result.from,from);assert.equal(result.to,day);
 const shifts=result.metrics.find(row=>row.code==='till_variance_review_shifts');
 const amount=result.metrics.find(row=>row.code==='till_variance_review_amount_abs');
 const baselineShifts=baseline.metrics.find(row=>row.code==='till_variance_review_shifts');
 const baselineAmount=baseline.metrics.find(row=>row.code==='till_variance_review_amount_abs');
 assert.equal(shifts.value,baselineShifts.value+2);assert.equal(amount.value,baselineAmount.value+37.5);
 assert.equal(result.metrics.some(row=>JSON.stringify(row).includes('actor_id')||JSON.stringify(row).includes('cashier_id')),false);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_till_variance_review_analytics($1,$2::date,$3::date)',[branch,from,day]),/Owner cash variance review access/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_till_variance_review_analytics($1,$2::date,$3::date)',[branch,from,day]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_till_variance_review_analytics(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_till_variance_review_analytics(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select (not prosecdef) from pg_proc where oid='public.get_owner_till_variance_review_analytics(uuid,date,date)'::regprocedure"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_till_variance_review_analytics_live(uuid,date,date)','execute')"),true);
 await identity('','postgres');
});
await test('owner transaction financial review detects synthetic risk signals, records decisions once and stays branch scoped',async()=>{
 const branch=await scalar('select default_branch_id()');
 const day=await scalar('select (now() at time zone time_zone)::date::text from public.business_branches where branch_id=$1',[branch]);
 const from=day;
 const invoices=['00000000-0000-4000-8000-000000000a01','00000000-0000-4000-8000-000000000a02','00000000-0000-4000-8000-000000000a03','00000000-0000-4000-8000-000000000a04','00000000-0000-4000-8000-000000000a05'];
 await identity('','postgres');
 for(let n=0;n<invoices.length;n++) await db.query(
   "insert into public.business_invoices(invoice_id,service_name,total,discount,branch_id,created_by,issued_at) values($1,'Synthetic discount review',380,120,$2,$3,clock_timestamp()-($4::int*interval '1 minute'))",
   [`SYNTH-REVIEW-${n+1}`,branch,employee,n]);
 const shift='00000000-0000-4000-8000-000000000a06';
 await db.query("insert into public.business_cashier_shifts(shift_id,branch_id,cashier_id,opening_cash,status,opened_at,closed_at,expected_cash,actual_cash,difference,difference_reason) values($1,$2,$3,100,'closed',clock_timestamp()-interval '2 hours',clock_timestamp(),1000,750,-250,'Synthetic drawer variance')",[shift,branch,employee]);
 await db.query("insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data,reason) values($1,$2,'owner_catalog_item_saved','catalog_item','SYNTH-PRICE-ITEM',$3,'{\"price\":100}'::jsonb,'{\"price\":145}'::jsonb,'Synthetic review price change')",[employee,employee,branch]);
 await db.query("insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason) values($1,$2,'cashier_payment_duplicate_attempt','business_invoices','SYNTH-DUP-001',$3,'{\"amount\":60,\"method\":\"cash\"}'::jsonb,'Synthetic exact payment retry')",[employee,employee,branch]);
 await db.query("insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason) values($1,$2,'cashier_financial_permission_denied','business_invoices','SYNTH-DENIED-001',$3,'{\"amount\":250,\"authorization_result\":\"denied\"}'::jsonb,'Synthetic denied action audit')",[employee,employee,branch]);
 const otherBranch=await scalar("insert into public.business_branches(name_ar,name_en) values('فرع حدود','Threshold isolation branch') returning branch_id");
 const otherShift='00000000-0000-4000-8000-000000000a08';
 await db.query("insert into public.business_cashier_shifts(shift_id,branch_id,cashier_id,opening_cash,status,opened_at,closed_at,expected_cash,actual_cash,difference,difference_reason) values($1,$2,$3,100,'closed',clock_timestamp()-interval '2 hours',clock_timestamp(),1000,750,-250,'Synthetic isolated variance')",[otherShift,otherBranch,employee]);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_financial_review_cases($1,$2::date,$2::date,true)',[branch,day]),/Owner financial review access/);
 await assert.rejects(()=>db.query('select public.get_owner_financial_review_case_counts($1,$2::date,$3::date)',[branch,day,day]),/Owner financial review access/);
 await assert.rejects(()=>db.query('select public.get_owner_cash_variance_thresholds($1)',[branch]),/Owner cash variance threshold access denied/);
 await assert.rejects(()=>db.query("select public.save_owner_cash_variance_thresholds(gen_random_uuid(),$1,300,500,'Employee attempt')",[branch]),/Owner, branch and valid review thresholds/);
 await identity(branchManager,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_cash_variance_thresholds($1)',[branch]),/Owner cash variance threshold access denied/);
 await assert.rejects(()=>db.query("select public.save_owner_cash_variance_thresholds(gen_random_uuid(),$1,300,500,'Manager attempt')",[branch]),/Owner, branch and valid review thresholds/);
 await identity(owner,'authenticated');
 const defaults=await scalar('select public.get_owner_cash_variance_thresholds($1)',[branch]);
 assert.equal(defaults.review_threshold_egp,50);assert.equal(defaults.high_threshold_egp,200);assert.equal(defaults.configured,false);assert.equal(defaults.review_only,true);assert.equal(defaults.blocks_transactions,false);
 const thresholdRequest='00000000-0000-4000-8000-000000000a09';
 const raised=await scalar("select public.save_owner_cash_variance_thresholds($1,$2,300,500,'Branch variance policy')",[thresholdRequest,branch]);
 assert.equal(raised.version,1);assert.equal(raised.review_threshold_egp,300);assert.equal(raised.high_threshold_egp,500);assert.equal(raised.blocks_transactions,false);
 const raisedReplay=await scalar("select public.save_owner_cash_variance_thresholds($1,$2,300,500,'Branch variance policy')",[thresholdRequest,branch]);
 assert.equal(raisedReplay.idempotent_replay,true);
 await assert.rejects(()=>db.query("select public.save_owner_cash_variance_thresholds($1,$2,250,500,'Changed branch policy')",[thresholdRequest,branch]),/reused with different details/);
 await assert.rejects(()=>db.query("select public.save_owner_cash_variance_thresholds(gen_random_uuid(),$1,600,500,'Invalid high limit')",[branch]),/Owner, branch and valid review thresholds/);
 const isolatedDefaults=await scalar('select public.get_owner_cash_variance_thresholds($1)',[otherBranch]);
 assert.equal(isolatedDefaults.review_threshold_egp,50);assert.equal(isolatedDefaults.high_threshold_egp,200);assert.equal(isolatedDefaults.version,0,'branch threshold edits must not leak');
 let scanned=await scalar('select public.get_owner_financial_review_cases($1,$2::date,$3::date,true)',[branch,from,day]);
 assert.equal(scanned.scope,'selected_active_branch');assert.equal(scanned.review_only,true);assert.equal(scanned.not_proof_of_misconduct,true);
 assert.equal(scanned.cases.filter(c=>c.finding_code==='unusual_discount').length,5,'all five repeated discount transactions are individually reviewable');
 assert.equal(scanned.cases.some(c=>c.transaction_number==='SHIFT-'+shift && c.finding_code==='cash_variance_review'),false,'raising the threshold must remove only future scan eligibility');
 const isolatedScan=await scalar('select public.get_owner_financial_review_cases($1,$2::date,$3::date,true)',[otherBranch,from,day]);
 const isolatedCase=isolatedScan.cases.find(c=>c.transaction_number==='SHIFT-'+otherShift && c.finding_code==='cash_variance_review');
 assert.ok(isolatedCase,'unconfigured branch retains the 50 EGP default');
 assert.equal(isolatedCase.severity,'high');
 assert.equal(isolatedCase.evidence.review_threshold_egp,50);
 assert.equal(isolatedCase.evidence.high_threshold_egp,200);
 const lowered=await scalar("select public.save_owner_cash_variance_thresholds(gen_random_uuid(),$1,200,250,'Restore configured review limits')",[branch]);
 assert.equal(lowered.version,2);
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='owner_cash_variance_threshold_saved' and entity_id=$1",[branch])),2,'one audit event per distinct saved request, not per replay');
 const rescanned=await scalar('select public.get_owner_financial_review_cases($1,$2::date,$3::date,true)',[branch,from,day]);
 const configuredCase=rescanned.cases.find(c=>c.transaction_number==='SHIFT-'+shift && c.finding_code==='cash_variance_review');
 assert.ok(configuredCase,'restored threshold admits the known cash variance for review');
 assert.equal(configuredCase.severity,'high');
 assert.equal(configuredCase.evidence.review_threshold_egp,200);
 assert.equal(configuredCase.evidence.high_threshold_egp,250);
 assert.equal(configuredCase.evidence.threshold_version,2);
 scanned=rescanned;
 assert.equal(scanned.cases.some(c=>c.transaction_number==='ITEM-SYNTH-PRICE-ITEM' && c.finding_code==='catalog_price_change_review'),true);
 assert.equal(scanned.cases.some(c=>c.transaction_number==='SYNTH-DUP-001' && c.finding_code==='duplicate_attempt_review'),true);
 assert.equal(scanned.cases.some(c=>c.transaction_number==='SYNTH-DENIED-001' && c.finding_code==='permission_attempt_review'),true);
 assert.equal(scanned.open_high_count>=1,true);
 const assistantCounts=await scalar('select public.get_owner_financial_review_case_counts($1,$2::date,$3::date)',[branch,from,day]);
 assert.equal(assistantCounts.case_count,scanned.case_count);
 assert.equal(assistantCounts.open_count,scanned.open_count);
 assert.equal(Object.hasOwn(assistantCounts,'cases'),false,'assistant count RPC must not expose transaction rows');
 assert.equal(scanned.cases.every(c=>c.branch_id===branch && c.employee_id===employee && c.employee_name==='Technician'),true);
 assert.equal(scanned.cases.some(c=>JSON.stringify(c).includes('customer_id')||JSON.stringify(c).includes('phone')),false,'owner monitor does not expose customer identifiers');
 const target=scanned.cases.find(c=>c.finding_code==='unusual_discount');
 const request='00000000-0000-4000-8000-000000000a07';
 const decision=await scalar("select public.record_owner_financial_review_decision($1,$2,'monitor','Checked supporting record; continue observation')",[request,target.case_id]);
 assert.equal(decision.idempotent_replay,false);
 const replay=await scalar("select public.record_owner_financial_review_decision($1,$2,'monitor','Checked supporting record; continue observation')",[request,target.case_id]);
 assert.equal(replay.idempotent_replay,true);
 await assert.rejects(()=>db.query("select public.record_owner_financial_review_decision($1,$2,'action_needed','Changed request body')",[request,target.case_id]),/already used for a different decision/);
 const after=await scalar('select public.get_owner_financial_review_cases($1,$2::date,$3::date,true)',[branch,from,day]);
 const resolved=after.cases.find(c=>c.case_id===target.case_id);
 assert.equal(resolved.review_status,'monitor','re-scan must preserve the owner outcome');
 assert.equal(resolved.review_note,'Checked supporting record; continue observation');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='owner_financial_review_decision' and entity_id=$1",[target.case_id])),1);
 const isolated=await scalar('select public.get_owner_financial_review_cases($1,$2::date,$3::date,false)',[otherBranch,from,day]);
 assert.equal(isolated.cases.length,1,'financial review cases must stay branch scoped');
 assert.equal(isolated.cases[0].branch_id,otherBranch);
 const archivedCase=isolated.cases[0];
 await identity('','postgres');
 await db.query('update public.business_branches set is_active=false where branch_id=$1',[otherBranch]);
 await identity(owner,'authenticated');
 await assert.rejects(()=>db.query(
   "select public.record_owner_financial_review_decision('00000000-0000-4000-8000-000000000a0a',$1,'monitor','Review on inactive branch')",
   [archivedCase.case_id],
 ),/unavailable in an active branch/);
 await identity('','postgres');
 await db.query('update public.business_branches set is_active=true where branch_id=$1',[otherBranch]);
 await identity(owner,'authenticated');
 const activeBranchDecision=await scalar(
   "select public.record_owner_financial_review_decision('00000000-0000-4000-8000-000000000a0a',$1,'monitor','Reviewed while branch is active')",
   [archivedCase.case_id],
 );
 assert.equal(activeBranchDecision.idempotent_replay,false);
 assert.equal(Number(await scalar(
   "select count(*) from public.business_audit_log where action='owner_financial_review_decision' and entity_id=$1",
   [archivedCase.case_id],
 )),1,'inactive-branch denial must not write an audit decision');
 await identity('','postgres');
 await assert.rejects(()=>db.exec("update private.owner_financial_review_decisions set note='changed' where request_id='00000000-0000-4000-8000-000000000a07'"),/append-only/);
 await identity('','anon');
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_financial_review_cases(uuid,date,date,boolean)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_financial_review_case_counts(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_cash_variance_thresholds(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','public.get_owner_cash_variance_thresholds(uuid)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','public.save_owner_cash_variance_thresholds(uuid,uuid,numeric,numeric,text)','execute')"),false);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.owner_cash_variance_threshold_versions','select')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.get_owner_financial_review_cases(uuid,date,date,boolean)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.get_owner_financial_review_case_counts(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.owner_financial_review_cases','select')"),false);
 await identity('','postgres');
 await assert.rejects(()=>db.exec("update private.owner_cash_variance_threshold_versions set reason='tampered' where branch_id='"+branch+"'::uuid"),/Loyalty policy history is immutable/);
});
await test('owner inventory recommendations identify SKU quantities and fail closed for non-owners',async()=>{
 const branch=await scalar('select default_branch_id()');
 const day=await scalar('select (now() at time zone time_zone)::date::text from public.business_branches where branch_id=$1',[branch]);
 const item='00000000-0000-4000-8000-000000000980', incomingItem='00000000-0000-4000-8000-000000000981';
 await identity('','postgres');
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,stock_quantity,is_active) values($1,$2,'product','Local recommendation soap','Local recommendation soap',10,0,true)",[item,branch]);
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,stock_quantity,supplier_lead_time_days,minimum_order_quantity,is_active) values($1,$2,'product','Incoming recommendation wax','Incoming recommendation wax',10,1,6,4,true)",[incomingItem,branch]);
 for(const days of [2,7,12,17,22]) await db.query("insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,created_at) values(gen_random_uuid(),$1,$2,'pos_sale',10,9,'Local assistant replenishment fixture',$3,clock_timestamp()-($4::int*interval '1 day'))",[branch,item,owner,days]);
 for(const days of [2,7,12,17,22]) await db.query("insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,created_at) values(gen_random_uuid(),$1,$2,'pos_sale',10,9,'Local lead-time fixture',$3,clock_timestamp()-($4::int*interval '1 day'))",[branch,incomingItem,owner,days]);
 const supplier='00000000-0000-4000-8000-000000000982', purchase='00000000-0000-4000-8000-000000000983';
 const orderReq='00000000-0000-4000-8000-000000000984', receipt='00000000-0000-4000-8000-000000000985';
 await db.query("insert into public.business_suppliers(supplier_id,branch_id,name,created_by) values($1,$2,'Local incoming supplier',$3)",[supplier,branch,owner]);
 await identity(owner,'authenticated');
 await db.query("select public.create_inventory_purchase($1,$2,$3,'Local ordered stock',$4::jsonb)",[purchase,branch,supplier,JSON.stringify([{item_id:incomingItem,quantity:2,unit_cost:3}])]);
 await db.query("select public.mark_inventory_purchase_ordered($1,$2,current_date+7)",[orderReq,purchase]);
 assert.equal(await scalar('select status from public.business_purchase_orders where purchase_id=$1',[purchase]),'ordered');
 assert.equal(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[incomingItem]),1,'placing an order must not change on-hand stock');
 await identity(owner,'authenticated');
 const result=await scalar('select public.get_owner_inventory_replenishment_recommendations($1)',[branch]);
 assert.equal(result.branch_id,branch);assert.equal(result.scope,'selected_active_branch');
 assert.equal(result.usage_days,28);assert.equal(result.target_days,14);assert.equal(result.eligible_products,2);
 assert.deepEqual(result.recommendations,[
  {item_id:incomingItem,name_ar:'Incoming recommendation wax',name_en:'Incoming recommendation wax',current_stock:1,incoming_units:2,consumed_units_28d:5,supplier_lead_time_days:6,minimum_order_quantity:4,target_stock:4,units_to_review:4,movement_count:5,active_days:5},
  {item_id:item,name_ar:'Local recommendation soap',name_en:'Local recommendation soap',current_stock:0,incoming_units:0,consumed_units_28d:5,supplier_lead_time_days:0,minimum_order_quantity:1,target_stock:3,units_to_review:3,movement_count:5,active_days:5},
 ]);
 assert.equal(result.limitations.includes('only_supplier_confirmed_unreceived_quantities_are_counted_as_incoming'),true);
 const reportBeforePartial=await scalar('select public.get_owner_inventory_purchase_summary($1,$2::date,$2::date)',[branch,day]);
 const partialLines=[{item_id:incomingItem,quantity:1}];
 await assert.rejects(()=>db.query('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[receipt,purchase,JSON.stringify([{item_id:incomingItem,quantity:3}])]),/exceeds the remaining purchase quantity/);
 assert.equal(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[incomingItem]),1,'oversized receipt is rejected without changing stock');
 const partialReceipt=await scalar('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[receipt,purchase,JSON.stringify(partialLines)]);
 assert.equal(partialReceipt,receipt);
 assert.equal(await scalar('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[receipt,purchase,JSON.stringify(partialLines)]),receipt,'same receipt retry is idempotent');
 await assert.rejects(()=>db.query('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[receipt,purchase,JSON.stringify([{item_id:incomingItem,quantity:2}])]),/different purchase or quantities/);
 assert.equal(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[incomingItem]),2,'partial receipt adds only the physically received quantity');
 assert.equal(await scalar('select status from public.business_purchase_orders where purchase_id=$1',[purchase]),'partially_received');
 assert.equal(Number(await scalar('select sum(quantity) from public.business_inventory_receipt_lines where purchase_id=$1',[purchase])),1);
 const inventoryContextAfterPartial=await scalar('select public.get_inventory_context($1)',[branch]);
 const partialReceiptHistory=inventoryContextAfterPartial.purchases.find(row=>row.purchase_id===purchase).receipt_history;
 assert.equal(partialReceiptHistory.length,1,'purchase context exposes its immutable receipt history');
 assert.equal(partialReceiptHistory[0].receipt_id,receipt);
 assert.equal(partialReceiptHistory[0].received_by_name,await scalar('select full_name from public.staff_profiles where user_id=$1',[owner]));
 assert.deepEqual(partialReceiptHistory[0].items,[{item_id:incomingItem,name:'Incoming recommendation wax',quantity:1,unit_cost:3}]);
 const replenishmentAfterPartial=await scalar('select public.get_owner_inventory_replenishment_recommendations($1)',[branch]);
 assert.equal(replenishmentAfterPartial.recommendations.find(x=>x.item_id===incomingItem).incoming_units,1,'only unreceived ordered quantity remains incoming');
 await identity('','postgres');
 assert.equal(Number(await scalar('select count(*) from private.inventory_cost_layers where source_kind=\'purchase_receipt\' and source_movement_id in(select movement_id from public.business_inventory_movements where request_id=$1)',[receipt])),1,'partial receipt creates FIFO cost only for received units');
 await identity(owner,'authenticated');
 const partialPurchaseReport=await scalar('select public.get_owner_inventory_purchase_summary($1,$2::date,$2::date)',[branch,day]);
 assert.equal(partialPurchaseReport.received_units,reportBeforePartial.received_units+1,'purchase report counts only the delivered unit');
 assert.equal(Number(partialPurchaseReport.received_inventory_value),Number(reportBeforePartial.received_inventory_value)+3,'purchase report values only the delivered unit');
 const secondReceipt='00000000-0000-4000-8000-000000000986';
 await db.query('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[secondReceipt,purchase,JSON.stringify([{item_id:incomingItem,quantity:1}])]);
 await db.query('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[secondReceipt,purchase,JSON.stringify([{item_id:incomingItem,quantity:1}])]);
 const inventoryContextAfterFinal=await scalar('select public.get_inventory_context($1)',[branch]);
 const allReceiptHistory=inventoryContextAfterFinal.purchases.find(row=>row.purchase_id===purchase).receipt_history;
 assert.deepEqual(allReceiptHistory.map(row=>row.receipt_id).sort(),[receipt,secondReceipt].sort(),'separate receipts remain independently visible');
 assert.ok(Date.parse(allReceiptHistory[0].received_at)<=Date.parse(allReceiptHistory[1].received_at),'receipt history is chronological');
 assert.equal(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[incomingItem]),3,'second receipt applies once');
 assert.equal(await scalar('select status from public.business_purchase_orders where purchase_id=$1',[purchase]),'received');
 const replenishmentAfterFinal=await scalar('select public.get_owner_inventory_replenishment_recommendations($1)',[branch]);
 assert.equal(replenishmentAfterFinal.recommendations.find(x=>x.item_id===incomingItem).incoming_units,0,'fully received quantity no longer appears as incoming');
 const cancellable='00000000-0000-4000-8000-000000000987', orderRequest2='00000000-0000-4000-8000-000000000988';
 const receipt3='00000000-0000-4000-8000-000000000989', cancelRequest='00000000-0000-4000-8000-00000000098a';
 await db.query("select public.create_inventory_purchase($1,$2,$3,'Local partially cancelled order',$4::jsonb)",[cancellable,branch,supplier,JSON.stringify([{item_id:incomingItem,quantity:4,unit_cost:2.5}])]);
 await assert.rejects(()=>db.query('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[receipt,cancellable,JSON.stringify(partialLines)]),/different purchase or quantities/);
 await db.query('select public.mark_inventory_purchase_ordered($1,$2,current_date+7)',[orderRequest2,cancellable]);
 await db.query('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[receipt3,cancellable,JSON.stringify([{item_id:incomingItem,quantity:1}])]);
 await db.query("select public.cancel_inventory_purchase($1,$2,'Supplier short-shipped remaining units')",[cancelRequest,cancellable]);
 assert.equal(await scalar('select status from public.business_purchase_orders where purchase_id=$1',[cancellable]),'cancelled');
 assert.equal(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[incomingItem]),4,'cancelling an order after partial receipt does not remove received stock');
 const replenishmentAfterCancel=await scalar('select public.get_owner_inventory_replenishment_recommendations($1)',[branch]);
 assert.equal(replenishmentAfterCancel.recommendations.some(x=>x.item_id===incomingItem),false,'cancelled remainder is not treated as incoming stock and stock at target needs no recommendation');
 await identity('','postgres');
 await assert.rejects(()=>db.query("update public.business_inventory_receipt_lines set quantity=2 where receipt_id=$1",[receipt]),/immutable/);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_inventory_replenishment_recommendations($1)',[branch]),/Owner inventory recommendation access/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_inventory_replenishment_recommendations($1)',[branch]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_inventory_replenishment_recommendations(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_inventory_replenishment_recommendations_live(uuid)','execute')"),true);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_inventory_replenishment_recommendations(uuid)','execute')"),false);
 assert.equal(await scalar("select (not prosecdef) from pg_proc where oid='public.get_owner_inventory_replenishment_recommendations(uuid)'::regprocedure"),true);
 await identity('','postgres');
});
await test('supplier settlement ledger is owner-finance scoped, capped by physical receipts, immutable and idempotent',async()=>{
 const branch=await scalar('select default_branch_id()');
 const item='00000000-0000-4000-8000-000000003101';
 const supplier='00000000-0000-4000-8000-000000003102';
 const purchase='00000000-0000-4000-8000-000000003103';
 const orderRequest='00000000-0000-4000-8000-000000003105';
 const receiptRequest='00000000-0000-4000-8000-000000003106';
 await identity('','postgres');
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,stock_quantity,is_active) values($1,$2,'product','Settlement test stock','Settlement test stock',10,0,true)",[item,branch]);
 await db.query("insert into public.business_suppliers(supplier_id,branch_id,name,created_by) values($1,$2,'Settlement test supplier',$3)",[supplier,branch,owner]);
 await identity(owner,'authenticated');
 await db.query("select public.create_inventory_purchase($1,$2,$3,'Settlement invoice',$4::jsonb)",[purchase,branch,supplier,JSON.stringify([{item_id:item,quantity:4,unit_cost:10}])]);
 await db.query('select public.mark_inventory_purchase_ordered($1,$2,current_date)',[orderRequest,purchase]);
 await db.query('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[receiptRequest,purchase,JSON.stringify([{item_id:item,quantity:4}])]);
 let context=await scalar('select public.get_inventory_supplier_settlement_context($1)',[branch]);
 assert.equal(context.branch_id,branch);assert.equal(context.payment_execution_enabled,false);assert.equal(context.can_record_settlement,true);
 let row=context.purchases.find(x=>x.purchase_id===purchase);
 assert.equal(Number(row.received_value),40);assert.equal(Number(row.settled_value),0);assert.equal(Number(row.outstanding_received_value),40);
 const settlement='00000000-0000-4000-8000-000000003107';
 const missingReference='00000000-0000-4000-8000-00000000310a';
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_settlement($1,$2,1,'bank_transfer','','Missing bank reference')",[missingReference,purchase]),/Valid externally confirmed supplier settlement details required/);
 const first=await scalar("select public.record_inventory_supplier_settlement($1,$2,15,'bank_transfer','SYNTH-BANK-001','Synthetic external settlement')",[settlement,purchase]);
 assert.equal(first.status,'recorded');assert.equal(first.idempotent_replay,false);assert.equal(Number(first.amount),15);
 const replay=await scalar("select public.record_inventory_supplier_settlement($1,$2,15,'bank_transfer','SYNTH-BANK-001','Synthetic external settlement')",[settlement,purchase]);
 assert.equal(replay.idempotent_replay,true);assert.equal(replay.settlement_id,settlement);
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_settlement($1,$2,16,'bank_transfer','SYNTH-BANK-001','Changed retry')",[settlement,purchase]),/already used with different details/);
 const duplicateReference='00000000-0000-4000-8000-000000003108';
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_settlement($1,$2,1,'bank_transfer','SYNTH-BANK-001','Duplicate external transfer')",[duplicateReference,purchase]),/duplicate key/);
 const duplicateCrossMethod='00000000-0000-4000-8000-00000000310b';
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_settlement($1,$2,1,'cheque','SYNTH-BANK-001','Reference cannot be reused as a cheque')",[duplicateCrossMethod,purchase]),/duplicate key/);
 const overpay='00000000-0000-4000-8000-000000003109';
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_settlement($1,$2,25.01,'cash','','Over received balance')",[overpay,purchase]),/exceeds received cost after supplier credit notes/);
 await db.query("select public.record_inventory_supplier_settlement($1,$2,25,'cash','','Synthetic final cash settlement')",[overpay,purchase]);
 context=await scalar('select public.get_inventory_supplier_settlement_context($1)',[branch]);
 row=context.purchases.find(x=>x.purchase_id===purchase);
 assert.equal(Number(row.settled_value),40);assert.equal(Number(row.outstanding_received_value),0);assert.equal(row.settlements.length,2);
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='supplier_settlement_recorded' and entity_id=$1",[purchase])),2,'exact retries do not duplicate the audit log');
 await identity('','postgres');
 const isolatedBranch=await scalar("insert into public.business_branches(name_ar,name_en) values('فرع تسوية معزول','Isolated settlement branch') returning branch_id");
 await identity(owner,'authenticated');
 const isolated=await scalar('select public.get_inventory_supplier_settlement_context($1)',[isolatedBranch]);
 assert.equal(isolated.purchases.some(x=>x.purchase_id===purchase),false,'selected-branch reconciliation cannot leak another branch invoice');
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_inventory_supplier_settlement_context($1)',[branch]),/Supplier payment reconciliation access required/);
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_settlement(gen_random_uuid(),$1,1,'cash','','Unauthorized')",[purchase]),/write access required/);
 await identity('','anon');
 assert.equal(await scalar("select has_function_privilege('anon','public.get_inventory_supplier_settlement_context(uuid)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('anon','public.record_inventory_supplier_settlement(uuid,uuid,numeric,text,text,text)','execute')"),false);
 assert.equal(await scalar("select has_table_privilege('authenticated','private.inventory_supplier_settlements','select')"),false);
 assert.equal(await scalar("select has_table_privilege('service_role','private.inventory_supplier_settlements','select')"),false);
 await identity('','postgres');
 await assert.rejects(()=>db.exec("update private.inventory_supplier_settlements set reason='tampered' where request_id='00000000-0000-4000-8000-000000003107'"),/immutable/);
 await assert.rejects(()=>db.exec("delete from private.inventory_supplier_settlements where request_id='00000000-0000-4000-8000-000000003107'"),/immutable/);
});
await test('supplier return credit notes reverse exact unconsumed FIFO lots once and reconcile pre-tax balances',async()=>{
 await identity('','postgres');
 const branch=await scalar("insert into public.business_branches(name_ar,name_en) values('فرع مردود تجريبي','Supplier return isolated branch') returning branch_id");
 const item='00000000-0000-4000-8000-000000003201';
 const supplier='00000000-0000-4000-8000-000000003202';
 const purchase='00000000-0000-4000-8000-000000003203';
 const orderRequest='00000000-0000-4000-8000-000000003204';
 const receipt='00000000-0000-4000-8000-000000003205';
 const returnA='00000000-0000-4000-8000-000000003206';
 const returnB='00000000-0000-4000-8000-000000003207';
 const settlement='00000000-0000-4000-8000-000000003208';
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,stock_quantity,is_active) values($1,$2,'product','Supplier return test stock','Supplier return test stock',25,0,true)",[item,branch]);
 await db.query("insert into public.business_suppliers(supplier_id,branch_id,name,created_by) values($1,$2,'Supplier return test supplier',$3)",[supplier,branch,owner]);
 await identity(owner,'postgres');const businessDay=await scalar('select private.fleet_current_business_day($1)::text',[branch]);await identity(owner,'authenticated');
 const purchaseReportBefore=await scalar('select public.get_owner_inventory_purchase_summary($1,$2::date,$2::date)',[branch,businessDay]);
 await db.query("select public.create_inventory_purchase($1,$2,$3,'Supplier return test invoice',$4::jsonb)",[purchase,branch,supplier,JSON.stringify([{item_id:item,quantity:4,unit_cost:10}])]);
 await db.query('select public.mark_inventory_purchase_ordered($1,$2,$3::date)',[orderRequest,purchase,businessDay]);
 await db.query('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[receipt,purchase,JSON.stringify([{item_id:item,quantity:4}])]);
 let context=await scalar('select public.get_inventory_supplier_return_context($1)',[branch]);
 assert.equal(context.can_record_return,true);assert.equal(context.tax_inferred,false);assert.equal(context.cash_payment_executed,false);
 let row=context.purchases.find(x=>x.purchase_id===purchase);
 assert.equal(row.returnable_lines.length,1);assert.equal(Number(row.returnable_lines[0].returnable_quantity),4);
 assert.equal(row.returnable_lines[0].receipt_id,receipt);assert.equal(row.returnable_lines[0].item_id,item);
 const oversized=JSON.stringify([{receipt_id:receipt,item_id:item,quantity:5}]);
 await assert.rejects(()=>db.query('select public.record_inventory_supplier_return($1,$2,$3,$4,$5::jsonb)',[
   '00000000-0000-4000-8000-000000003209',purchase,'CN-QA-OVERSIZED','Synthetic over-return check',oversized]),/remaining quantity|current counted stock/);
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[item])),4,'invalid supplier return leaves inventory unchanged');
 const linesA=JSON.stringify([{receipt_id:receipt,item_id:item,quantity:2}]);
 const first=await scalar("select public.record_inventory_supplier_return($1,$2,'CN-QA-RETURN-1','Synthetic damaged goods returned',$3::jsonb)",[returnA,purchase,linesA]);
 assert.equal(first.status,'recorded');assert.equal(first.idempotent_replay,false);assert.equal(Number(first.credit_note_amount_before_tax),20);
 assert.equal(first.tax_inferred,false);assert.equal(first.cash_moved,false);
 const retry=await scalar("select public.record_inventory_supplier_return($1,$2,'CN-QA-RETURN-1','Synthetic damaged goods returned',$3::jsonb)",[returnA,purchase,linesA]);
 assert.equal(retry.idempotent_replay,true);assert.equal(retry.return_id,returnA);
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_return($1,$2,'CN-QA-RETURN-1','Changed reason',$3::jsonb)",[returnA,purchase,linesA]),/reused with different details/);
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_return($1,$2,'cn-qa-return-1','New id duplicates supplier credit note',$3::jsonb)",[
   '00000000-0000-4000-8000-00000000320a',purchase,linesA]),/already recorded|duplicate key/);
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[item])),2,'first return reduces same-branch stock once');
 context=await scalar('select public.get_inventory_supplier_settlement_context($1)',[branch]);row=context.purchases.find(x=>x.purchase_id===purchase);
 assert.equal(Number(row.received_value),40);assert.equal(Number(row.credit_note_value_before_tax),20);assert.equal(Number(row.outstanding_received_value),20);
 await identity('','postgres');
 assert.equal(Number(await scalar('select remaining_quantity from private.inventory_cost_layers where source_movement_id=(select movement_id from public.business_inventory_movements where request_id=$1 and item_id=$2)',[receipt,item])),2,'original FIFO lot is reduced by the returned quantity');
 await identity(owner,'authenticated');
 await db.query("select public.record_inventory_supplier_settlement($1,$2,10,'cash','','Synthetic confirmed partial supplier settlement')",[settlement,purchase]);
 const linesB=JSON.stringify([{receipt_id:receipt,item_id:item,quantity:2}]);
 const second=await scalar("select public.record_inventory_supplier_return($1,$2,'CN-QA-RETURN-2','Synthetic remaining goods returned',$3::jsonb)",[returnB,purchase,linesB]);
 assert.equal(Number(second.credit_note_amount_before_tax),20);
 assert.equal(Number(await scalar('select stock_quantity from public.business_catalog_items where item_id=$1',[item])),0,'second return consumes only remaining receipt-lot and stock balance');
 context=await scalar('select public.get_inventory_supplier_settlement_context($1)',[branch]);row=context.purchases.find(x=>x.purchase_id===purchase);
 assert.equal(Number(row.received_value),40);assert.equal(Number(row.credit_note_value_before_tax),40);assert.equal(Number(row.settled_value),10);
 assert.equal(Number(row.outstanding_received_value),0);assert.equal(Number(row.supplier_credit_value_before_tax),10,'settlement exceeding the later credit note is disclosed as supplier credit');
 assert.equal(row.settlements.length,1);
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_settlement($1,$2,0.01,'cash','','No net pre-tax balance remains')",['00000000-0000-4000-8000-00000000320b',purchase]),/exceeds received cost after supplier credit notes/);
 const returnMovementCount=await scalar("select count(*) from public.business_inventory_movements where purchase_id=$1 and event_type='supplier_return'",[purchase]);
 assert.equal(Number(returnMovementCount),2,'each distinct physical return creates exactly one stock movement');
 assert.equal(Number(await scalar("select count(*) from public.business_audit_log where action='supplier_inventory_return' and entity_id=$1",[purchase])),2,'exact retries do not duplicate return audit events');
 await identity('','postgres');
 assert.equal(Number(await scalar("select count(*) from private.inventory_supplier_return_lines where return_id in($1,$2)",[returnA,returnB])),2);
 await identity(owner,'authenticated');
 context=await scalar('select public.get_inventory_supplier_return_context($1)',[branch]);row=context.purchases.find(x=>x.purchase_id===purchase);
 assert.equal(row.returnable_lines.length,0,'fully returned receipt lots are no longer eligible');assert.equal(row.returns.length,2);
 await identity(owner,'authenticated');
 const purchaseReportAfter=await scalar('select public.get_owner_inventory_purchase_summary($1,$2::date,$2::date)',[branch,businessDay]);
 assert.equal(Number(purchaseReportAfter.supplier_credit_note_value_before_tax)-Number(purchaseReportBefore.supplier_credit_note_value_before_tax),40);
 assert.equal(Number(purchaseReportAfter.net_received_inventory_value_before_tax)-Number(purchaseReportBefore.net_received_inventory_value_before_tax),0,
   'fully returned pre-tax purchase value nets to zero inventory movement without being shown as income');
 const supplierReport=purchaseReportAfter.by_supplier.find(x=>x.supplier_id===supplier);
 assert.equal(Number(supplierReport.received_inventory_value),40);assert.equal(Number(supplierReport.supplier_credit_note_value_before_tax),40);
 assert.equal(Number(supplierReport.net_received_inventory_value_before_tax),0);
 const forecast=await scalar('select public.get_owner_comprehensive_cash_flow_forecast($1,$2::date)',[branch,businessDay]);
 assert.equal(Number(forecast.supplier_settlement_reconciliation.recorded_supplier_credit_note_base_last_84_days),40);
 assert.equal(forecast.supplier_settlement_reconciliation.supplier_credit_note_is_cash,false);
 assert.equal(forecast.supplier_settlement_reconciliation.supplier_credit_note_tax_inferred,false);
 await identity('','postgres');
 const isolatedBranch=await scalar("insert into public.business_branches(name_ar,name_en) values('فرع مردود معزول','Isolated return branch') returning branch_id");
 await identity(owner,'authenticated');
 const isolated=await scalar('select public.get_inventory_supplier_return_context($1)',[isolatedBranch]);
 assert.equal(isolated.purchases.some(x=>x.purchase_id===purchase),false,'return history is branch-scoped');
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_inventory_supplier_return_context($1)',[branch]),/Supplier return finance access required/);
 await assert.rejects(()=>db.query("select public.record_inventory_supplier_return(gen_random_uuid(),$1,'CN-QA-UNAUTHORIZED','Unauthorized return',$2::jsonb)",[purchase,linesB]),/write access required/);
 await identity('','anon');
 for(const fn of ['public.get_inventory_supplier_return_context(uuid)','public.record_inventory_supplier_return(uuid,uuid,text,text,jsonb)'])
   assert.equal(await scalar('select has_function_privilege(\'anon\',$1,\'execute\')',[fn]),false,`${fn} denies anon`);
 for(const table of ['private.inventory_supplier_returns','private.inventory_supplier_return_lines'])
   for(const role of ['anon','authenticated','service_role'])
     assert.equal(await scalar('select has_table_privilege($1,$2,\'select\')',[role,table]),false,`${role} cannot read ${table}`);
 await identity('','postgres');
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.get_inventory_supplier_return_context(uuid)'::regprocedure"),true);
 assert.equal(await scalar("select not prosecdef from pg_proc where oid='public.record_inventory_supplier_return(uuid,uuid,text,text,jsonb)'::regprocedure"),true);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.record_inventory_supplier_return(uuid,uuid,text,text,jsonb)','execute')"),true);
 await assert.rejects(()=>db.exec("update private.inventory_supplier_returns set reason='tampered' where return_id=$$00000000-0000-4000-8000-000000003206$$::uuid"),/immutable/);
 await assert.rejects(()=>db.exec("delete from private.inventory_supplier_return_lines where return_id=$$00000000-0000-4000-8000-000000003206$$::uuid"),/immutable/);
});
await test('owner staffing review calculates concurrent service demand and assigned coverage without exposing staff identities',async()=>{
 const branch=await scalar('select default_branch_id()');
 const serviceA='00000000-0000-4000-8000-000000000990',serviceB='00000000-0000-4000-8000-000000000991';
 const vehicleB='00000000-0000-4000-8000-000000000992',vehicleC='00000000-0000-4000-8000-000000000993',vehicleA='00000000-0000-4000-8000-000000000998';
 const staffC='00000000-0000-4000-8000-000000000994',staffD='00000000-0000-4000-8000-000000000999';
 await identity('','postgres');
 await db.query("insert into auth.users(id) values($1),($2)",[staffC,staffD]);
 await db.query("insert into public.staff_profiles(user_id,full_name,role,is_active) values($1,'Local coverage staff C','employee',true),($2,'Local coverage staff D','employee',true)",[staffC,staffD]);
 await db.query("insert into public.staff_branch_access(user_id,branch_id) values($1,$3),($2,$3)",[staffC,staffD,branch]);
 const branch2='00000000-0000-4000-8000-0000000009a1';
 await db.query("insert into public.business_branches(branch_id,name_ar,name_en,is_default) values($1,'QA second branch','QA second branch',false)",[branch2]);
 await db.query("insert into public.staff_branch_access(user_id,branch_id) values($1,$2)",[staffC,branch2]);
 await db.query("insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on) values($1,0,0,'EGP',current_date),($2,0,0,'EGP',current_date)",[staffC,staffD]);
 await db.query("insert into public.vehicles(id,customer_id,brand,model,plate_number,vehicle_class_code) values($1::uuid,$2::uuid,'Test','Car','LOCAL-STAFF-2','sedan'),($3::uuid,$2::uuid,'Test','Car','LOCAL-STAFF-3','sedan'),($4::uuid,$2::uuid,'Test','Car','LOCAL-STAFF-1','sedan')",[vehicleB,alice,vehicleC,vehicleA]);
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,name_en,price,duration_minutes,staffing_units,resource_key,is_active,is_public) values($1::uuid,$2::uuid,'service','Staffing wash','Staffing wash',100,90,2,'wash',true,true),($3::uuid,$2::uuid,'service','Staffing detail','Staffing detail',150,60,3,'polish',true,true)",[serviceA,branch,serviceB]);
 await db.query("insert into private.business_service_vehicle_prices(branch_id,item_id,class_code,price,updated_by) values($1,$2,'sedan',100,$4),($1,$3,'sedan',150,$4)",[branch,serviceA,serviceB,owner]);
 await db.query(`insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,booking_date,booking_time,duration_minutes,status,assigned_staff_ids) values
 ('00000000-0000-4000-8000-000000000995',$1,$2,$3,$4,'Staffing wash',current_date+30,'10:00',90,'confirmed',array[$5::uuid]),
 ('00000000-0000-4000-8000-000000000996',$1,$2,$6,$7,'Staffing detail',current_date+30,'10:30',60,'confirmed',array[$8::uuid,$9::uuid,$11::uuid]),
 ('00000000-0000-4000-8000-000000000997',$1,$2,$10,$4,'Staffing wash',current_date+30,'14:00',90,'confirmed',array[$5::uuid,$9::uuid,$11::uuid])`,
 [alice,branch,vehicleA,serviceA,employee,vehicleB,serviceB,employee,staffC,vehicleC,staffD]);
 const day=await scalar('select (current_date+30)::text');
 await db.query(`insert into private.hr_leave(staff_id,from_date,to_date,reason,status,decided_by,request_id)
  values($1,$2::date,$2::date,'Approved QA leave','approved',$3,'00000000-0000-4000-8000-000000000984')`,[staffD,day,owner]);
 await identity(owner,'authenticated');
 const planned=await scalar(`select public.schedule_owner_staff_shift($1,$2,$3,($4::date+time '09:00'),($4::date+time '18:00'),'QA roster coverage')`,[
  '00000000-0000-4000-8000-000000000981',branch,staffC,day]);
 assert.equal(planned.staff_id,staffC);
 const plannedRetry=await scalar(`select public.schedule_owner_staff_shift($1,$2,$3,($4::date+time '09:00'),($4::date+time '18:00'),'QA roster coverage')`,[
  '00000000-0000-4000-8000-000000000981',branch,staffC,day]);
 assert.equal(plannedRetry.shift_id,planned.shift_id);
 await assert.rejects(()=>db.query(`select public.schedule_owner_staff_shift($1,$2,$3,($4::date+time '10:00'),($4::date+time '11:00'),'Other branch conflict')`,[
  '00000000-0000-4000-8000-000000000986',branch2,staffC,day]),/Staff shifts cannot overlap/);
 await assert.rejects(()=>db.query(`select public.schedule_owner_staff_shift($1,$2,$3,($4::date+time '10:00'),($4::date+time '11:00'),'Overlapping request')`,[
  '00000000-0000-4000-8000-000000000983',branch,staffC,day]),/Staff shifts cannot overlap/);
 await assert.rejects(()=>db.query(`select public.schedule_owner_staff_shift($1,$2,$3,($4::date+time '10:00'),($4::date+time '11:00'),'Approved leave request')`,[
  '00000000-0000-4000-8000-000000000985',branch,staffD,day]),/Approved leave overlaps/);
 const roster=await scalar('select public.get_owner_hr_shift_context($1,$2::date,$3::date)',[branch,day,day]);
 assert.equal(roster.branch_id,branch);assert.equal(roster.staff.length>=2,true);assert.equal(roster.shifts.length,1);
 assert.equal(roster.shifts[0].status,'scheduled');
 const result=await scalar('select public.get_owner_staffing_demand_recommendations($1,$2::date,$2::date)',[branch,day]);
 assert.equal(result.branch_id,branch);assert.equal(result.scope,'selected_active_branch');
 assert.equal(result.booking_count,3);assert.equal(result.peak_required_workers,5);assert.equal(result.peak_assigned_workers,3);
 assert.equal(result.peak_available_workers,1);assert.equal(result.peak_scheduled_workers,1);
 assert.equal(result.shortage_windows,3);assert.equal(result.surplus_windows,0);
 assert.equal(result.review_windows.length,3);
 assert.equal(result.review_windows[1].coverage_basis,'scheduled_roster');
 assert.equal(result.review_windows[1].required_workers,5);assert.equal(result.review_windows[1].available_workers,1);
 assert.equal(result.review_windows[1].gap,4);
 assert.equal(JSON.stringify(result).includes(employee),false,'staff identifiers must not leave owner analysis');
 const cancelled=await scalar(`select public.cancel_owner_staff_shift($1,$2,'QA cancellation')`,['00000000-0000-4000-8000-000000000982',planned.shift_id]);
 assert.equal(cancelled.status,'cancelled');
 const retry=await scalar(`select public.cancel_owner_staff_shift($1,$2,'QA cancellation')`,['00000000-0000-4000-8000-000000000982',planned.shift_id]);
 assert.equal(retry.cancel_request,'00000000-0000-4000-8000-000000000982');
 assert.equal(await scalar(`select count(*) from public.business_audit_log where action in('schedule_staff_shift','cancel_staff_shift') and entity_id=$1`,[planned.shift_id]),2);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_staffing_demand_recommendations($1,$2::date,$2::date)',[branch,day]),/Owner staffing recommendation access/);
 await assert.rejects(()=>db.query(`select public.get_owner_hr_shift_context($1,$2::date,$3::date)`,[branch,day,day]),/Owner branch shift access/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_staffing_demand_recommendations($1,$2::date,$2::date)',[branch,day]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_staffing_demand_recommendations(uuid,date,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_staffing_demand_recommendations(uuid,date,date)','execute')"),false);
 await identity('','postgres');
});
await test('recurring expenses preserve due-date offsets, audit future occurrences, and stop once',async()=>{
 const branch=await scalar('select default_branch_id()');
 const start=await scalar('select current_date+1');
 const due=await scalar('select current_date+4');
 const until=await scalar('select current_date+23');
 const saveRequest='00000000-0000-4000-8000-000000001611';
 const paidRequest='00000000-0000-4000-8000-000000001613';
 const stopRequest='00000000-0000-4000-8000-000000001612';
 await identity(owner,'authenticated');
 const created=await scalar(`select public.save_owner_expense($1,jsonb_build_object(
  'branch_id',$2::uuid,'category','rent','amount',750,'expense_date',$3::date,
  'due_date',$4::date,'note','Synthetic recurring rent','recurrence_rule','weekly',
  'recurrence_until',$5::date))`,[saveRequest,branch,start,due,until]);
 const group=created.recurrence_group;
 assert.ok(group,'recurring expense must have a series id');
 await identity('','postgres');
 const occurrenceRows=await rows(`select expense_date,due_date-expense_date as due_offset,status from private.owner_expense_records
  where recurrence_group=$1 order by expense_date`,[group]);
 assert.equal(occurrenceRows.length,4);
 assert.ok(occurrenceRows.every(row=>Number(row.due_offset)===3),
  'every occurrence keeps the due-date offset from its expense date');
 assert.equal(await scalar(`select count(*) from private.owner_expense_audit
  where action='recurrence_materialized' and after_data->>'recurrence_group'=$1`,[group]),3,
  'each generated occurrence is audited');
 const paidDate=await scalar('select $1::date+14',[start]);
 const paidId=await scalar(`select expense_id from private.owner_expense_records
  where recurrence_group=$1 and expense_date=$2::date`,[group,paidDate]);
 await identity(owner,'authenticated');
 await db.query(`select public.set_owner_expense_status($1,$2,'paid','cash')`,[paidRequest,paidId]);
 const commitmentsBeforeStop=await scalar('select public.get_owner_cash_commitment_review($1,current_date)',[branch]);
 const stopFrom=await scalar('select $1::date+7',[start]);
 const result=await scalar(`select public.stop_owner_expense_recurrence($1,$2,$3::date,'Synthetic QA schedule ended')`,
  [stopRequest,group,stopFrom]);
 assert.equal(result.voided_count,2,'only unpaid future occurrences are stopped');
 assert.equal(result.state,'future_occurrences_stopped');
 const commitmentsAfterStop=await scalar('select public.get_owner_cash_commitment_review($1,current_date)',[branch]);
 assert.equal(Number(commitmentsBeforeStop.due_30d_amount)-Number(commitmentsAfterStop.due_30d_amount),1500,
  'stopped unpaid installments leave the owner cash-commitment report; paid history is not reversed');
 const replay=await scalar(`select public.stop_owner_expense_recurrence($1,$2,$3::date,'Synthetic QA schedule ended')`,
  [stopRequest,group,stopFrom]);
 assert.deepEqual(replay,result,'identical stop retries return the original result');
 await assert.rejects(()=>db.query(`select public.stop_owner_expense_recurrence($1,$2,$3::date,'Changed schedule reason')`,
  [stopRequest,group,stopFrom]),/request identity mismatch/);
 await identity('','postgres');
 const finalRows=await rows(`select expense_date,status from private.owner_expense_records
  where recurrence_group=$1 order by expense_date`,[group]);
 assert.deepEqual(finalRows.map(row=>row.status),['unpaid','void','paid','void']);
 await identity(owner,'authenticated');
 const assessment=await scalar(
  'select public.get_owner_finance_profit_assessment($1,$2::date,$3::date)',
  [branch,start,until]);
 assert.equal(Number(assessment.recurring_expense_occurrences_missing),0,
  'intentionally voided future occurrences are present and must not be reported missing');
 assert.equal(assessment.blockers.includes('recurring_expense_occurrence_missing'),false,
  'stopping a recurrence must not leave a false recurring-occurrence blocker');
 await identity('','postgres');
 assert.equal(await scalar(`select count(*) from private.owner_expense_audit
  where action='recurrence_stopped' and after_data->>'stop_reason'='Synthetic QA schedule ended' and after_data->>'recurrence_group'=$1`,[group]),2);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query(`select public.stop_owner_expense_recurrence(gen_random_uuid(),$1,$2::date,'Unauthorized stop')`,
  [group,stopFrom]),/Expense management access required/);
 await identity('','anon');
 await assert.rejects(()=>db.query(`select public.stop_owner_expense_recurrence(gen_random_uuid(),$1,$2::date,'Anonymous stop')`,
  [group,stopFrom]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.stop_owner_expense_recurrence(uuid,uuid,date,text)','execute')"),false);
 await identity('','postgres');
 await db.query(`delete from private.owner_expense_audit where expense_id in
   (select expense_id from private.owner_expense_records where recurrence_group=$1)`,[group]);
 await db.query(`delete from private.owner_expense_records where recurrence_group=$1`,[group]);
 await db.query(`delete from private.owner_expense_requests where request_id=any($1::uuid[])`,
  [[saveRequest,paidRequest,stopRequest]]);
});
await test('owner cash commitment review separates overdue, dated and unknown expenses and is branch gated',async()=>{
 const branch=await scalar('select default_branch_id()');
 await identity('','postgres');
 await db.query(`insert into private.owner_expense_records(request_id,branch_id,category,amount,expense_date,due_date,status,created_by,updated_by,payment_method,paid_at)
   values(gen_random_uuid(),$1,'rent',100,current_date-10,current_date-2,'unpaid',$2,$2,null,null),
         (gen_random_uuid(),$1,'electricity',250,current_date,current_date+10,'unpaid',$2,$2,null,null),
         (gen_random_uuid(),$1,'water',400,current_date,current_date+60,'unpaid',$2,$2,null,null),
         (gen_random_uuid(),$1,'maintenance',75,current_date,null,'unpaid',$2,$2,null,null),
         (gen_random_uuid(),$1,'internet_telecom',999,current_date,current_date+1,'void',$2,$2,null,null),
         (gen_random_uuid(),$1,'marketing',50,current_date,current_date+1,'paid',$2,$2,'cash',clock_timestamp())`,[branch,owner]);
 await identity(owner,'authenticated');
 const result=await scalar('select public.get_owner_cash_commitment_review($1,null)',[branch]);
 assert.equal(result.branch_id,branch);assert.equal(result.scope,'selected_active_branch');
 assert.equal(result.currency,'EGP');assert.equal(result.horizon_days,30);
 assert.equal(result.overdue_amount,100);assert.equal(result.overdue_count,1);
 assert.equal(result.due_30d_amount,250);assert.equal(result.due_30d_count,1);
 assert.equal(result.due_later_amount,400);assert.equal(result.due_later_count,1);
 assert.equal(result.unknown_due_amount,75);assert.equal(result.unknown_due_count,1);
 assert.equal(JSON.stringify(result).includes('rent'),false,'commitment RPC exposes aggregates only');
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_cash_commitment_review($1,null)',[branch]),/Owner finance access required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_cash_commitment_review($1,null)',[branch]),/permission denied/);
 assert.equal(await scalar("select has_function_privilege('anon','public.get_owner_cash_commitment_review(uuid,date)','execute')"),false);
 assert.equal(await scalar("select has_function_privilege('authenticated','private.owner_cash_commitment_review(uuid,date)','execute')"),true);
 assert.equal(await scalar("select (not prosecdef) from pg_proc where oid='public.get_owner_cash_commitment_review(uuid,date)'::regprocedure"),true);
 await identity('','postgres');
});
await test('owner cash commitments show only branch-allocated approved payroll net of recorded payouts without guessing due dates',async()=>{
 const branch=await scalar('select default_branch_id()');
 const payroll='00000000-0000-4000-8000-000000000993';
 const request='00000000-0000-4000-8000-000000000994';
 const noAllocation='00000000-0000-4000-8000-000000000995';
 const futurePayroll='00000000-0000-4000-8000-000000000996';
 await identity(owner,'authenticated');
 const before=await scalar('select public.get_owner_cash_commitment_review($1,current_date)',[branch]);
 await identity('','postgres');
 await db.query(`insert into private.hr_payroll(id,staff_id,from_date,to_date,scheduled_minutes,snapshot,request_id,approved_by)
   values($1,$2,current_date-10,current_date-1,480,$3::jsonb,gen_random_uuid(),$4),
         ($5,$2,current_date-10,current_date-1,480,'{"base_earned":999,"commission":0,"adjustments":0,"net":999}'::jsonb,gen_random_uuid(),$4),
         ($6,$2,current_date,current_date+10,480,$3::jsonb,gen_random_uuid(),$4)`,[
   payroll,employee,JSON.stringify({base_earned:500,commission:100,adjustments:-20,net:580,
     branch_allocation:{rows:[{branch_id:branch,base_amount:500,adjustment_amount:-20}]},
     commission_lines:[{branch_id:branch,commission:100}]}),owner,noAllocation,futurePayroll,
 ]);
 await db.query(`insert into private.owner_payroll_payouts(
   request_id,payroll_id,branch_id,staff_id,amount,method,reason,request_payload,recorded_by)
   values($1,$2,$3,$4,150,'cash','Payout fixture','{}'::jsonb,$5)`,[request,payroll,branch,employee,owner]);
 await identity(owner,'authenticated');
 const result=await scalar('select public.get_owner_cash_commitment_review($1,current_date)',[branch]);
 assert.equal(Number(result.payroll_unknown_due_amount)-Number(before.payroll_unknown_due_amount),430,
   'branch base plus branch commission and adjustment less branch-recorded payout');
 assert.equal(result.payroll_unknown_due_count-before.payroll_unknown_due_count,1,
   'only an unpaid, matured payroll snapshot with branch attribution is counted');
 assert.equal(result.due_30d_amount,250,'payroll is separate from dated expense commitments');
 assert.equal(JSON.stringify(result).includes('Employee'),false,'the owner assistant receives aggregates only');
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_cash_commitment_review($1,current_date)',[branch]),/Owner finance access required/);
 await identity('','anon');
 await assert.rejects(()=>db.query('select public.get_owner_cash_commitment_review($1,current_date)',[branch]),/permission denied/);
 await identity('','postgres');
});
await test('owner cash-flow forecast uses synthetic complete weeks, exact dated commitments, owner-attested balances and fails closed for sparse history',async()=>{
 await identity('','postgres');
 const branch=await scalar("insert into public.business_branches(name_ar,name_en) values('فرع توقع نقدي معزول','Isolated forecast branch') returning branch_id");
 const requestId='00000000-0000-4000-8000-000000001501';
 await identity('','postgres');
 const branchInfo=await scalar('select to_jsonb(b) from public.business_branches b where branch_id=$1',[branch]);
 const zone=branchInfo.time_zone;
 const asOf=await scalar('select (clock_timestamp() at time zone $1)::date',[zone]);
 const snapshotTime=await scalar('select clock_timestamp()');
 const shift='00000000-0000-4000-8000-000000001502';
 await db.query(`insert into public.business_cashier_shifts(shift_id,branch_id,cashier_id,opening_cash,status,opened_at,closed_at)
   values($1,$2,$3,0,'closed',clock_timestamp()-interval '90 days',clock_timestamp()-interval '89 days')`,[shift,branch,owner]);
 const supplierItem='00000000-0000-4000-8000-000000001503';
 const supplier='00000000-0000-4000-8000-000000001504';
 const supplierPurchase='00000000-0000-4000-8000-000000001505';
 const supplierOrder='00000000-0000-4000-8000-000000001506';
 const supplierReceipt='00000000-0000-4000-8000-000000001507';
 const supplierSettlement='00000000-0000-4000-8000-000000001508';
 await db.query("insert into public.business_catalog_items(item_id,branch_id,item_type,name,price,stock_quantity,is_active) values($1,$2,'product','Isolated forecast stock',20,0,true)",[supplierItem,branch]);
 await db.query("insert into public.business_suppliers(supplier_id,branch_id,name,created_by) values($1,$2,'Isolated forecast supplier',$3)",[supplier,branch,owner]);
 await identity(owner,'authenticated');
 await db.query("select public.create_inventory_purchase($1,$2,$3,'Isolated forecast receipt',$4::jsonb)",[supplierPurchase,branch,supplier,JSON.stringify([{item_id:supplierItem,quantity:2,unit_cost:20}])]);
 await db.query('select public.mark_inventory_purchase_ordered($1,$2,$3::date)',[supplierOrder,supplierPurchase,asOf]);
 await db.query('select public.receive_inventory_purchase($1,$2,$3::jsonb)',[supplierReceipt,supplierPurchase,JSON.stringify([{item_id:supplierItem,quantity:2}])]);
 await db.query("select public.record_inventory_supplier_settlement($1,$2,40,'cash','','Isolated forecast supplier settlement')",[supplierSettlement,supplierPurchase]);
 await identity('','postgres');
 await db.query(`with cfg as (
   select $1::uuid branch_id,$2::text zone,(date_trunc('week',$3::date::timestamp)::date-84) monday
 ), items as (
   select g.week_no,d.sale_no,gen_random_uuid() invoice_uuid,gen_random_uuid() payment_uuid,
     ((c.monday+g.week_no*7+d.sale_no)::timestamp+interval '12 hours') at time zone c.zone happened
   from cfg c cross join generate_series(0,11) g(week_no) cross join generate_series(1,4) d(sale_no)
 )
 insert into public.business_invoices(invoice_id,service_name,total,discount,sale_type,payment_method,
   commission_total,commission_share,workers,branch_id,created_by,issued_at)
 select 'FLOW-QA-'||invoice_uuid::text,'synthetic forecast fixture',100,0,'product','cash_on_receipt',0,0,'[]',
   $1,$4::text,happened from items`,[branch,zone,asOf,owner]);
 await db.query(`with invoices as (
   select invoice_id,issued_at,row_number() over(order by issued_at,invoice_id) n
   from public.business_invoices where branch_id=$1 and service_name='synthetic forecast fixture'
 ) insert into public.business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id,created_at)
 select gen_random_uuid(),$2,invoice_id,'sale','cash',100,$3,issued_at from invoices`,[branch,shift,owner]);
 await db.query(`with cfg as (
   select $1::uuid branch_id,$2::text zone,(date_trunc('week',$3::date::timestamp)::date-84) monday
 ), expenses as (
   select week_no,((c.monday+week_no*7+2)::timestamp+interval '13 hours') at time zone c.zone paid
   from cfg c cross join generate_series(0,7) g(week_no)
 ) insert into private.owner_expense_records(request_id,branch_id,category,amount,expense_date,status,payment_method,paid_at,created_by,updated_by)
 select gen_random_uuid(),$1,'maintenance',20,(paid at time zone $2)::date,'paid','cash',paid,$4,$4 from expenses`,[branch,zone,asOf,owner]);
 await db.query(`insert into private.owner_expense_records(request_id,branch_id,category,amount,expense_date,due_date,status,created_by,updated_by,payment_method,paid_at)
   values(gen_random_uuid(),$1,'rent',300,$2::date,($2::date+14),'unpaid',$3,$3,null,null)`,[branch,asOf,owner]);
 await identity(owner,'authenticated');
 const saved=await scalar(`select public.record_owner_cashflow_balance_snapshot($1,$2,$3,500,700,'verified QA test balances')`,[requestId,branch,snapshotTime]);
 assert.equal(saved.branch_id,branch);assert.equal(saved.idempotent_replay,false);
 const replay=await scalar(`select public.record_owner_cashflow_balance_snapshot($1,$2,$3,500,700,'verified QA test balances')`,[requestId,branch,snapshotTime]);
 assert.equal(replay.idempotent_replay,true,'same immutable request is safely idempotent');
 await assert.rejects(()=>db.query(`select public.record_owner_cashflow_balance_snapshot($1,$2,$3,501,700,'verified QA test balances')`,[requestId,branch,snapshotTime]),/request id was reused/);
 const forecast=await scalar('select public.get_owner_comprehensive_cash_flow_forecast($1,$2::date)',[branch,asOf]);
 assert.equal(forecast.branch_id,branch);assert.equal(forecast.currency,'EGP');
 assert.equal(Number(forecast.supplier_settlement_reconciliation.recorded_external_outflow_last_84_days),40,
   'only already-confirmed synthetic supplier settlements are reported as historical outflow');
 assert.ok(Number(forecast.supplier_settlement_reconciliation.received_supplier_balance_payment_timing_unknown)>=0,
   'received unpaid supplier balance is explicit rather than inferred from an order date');
 assert.equal(forecast.supplier_settlement_reconciliation.cashflow_projection_includes_supplier_settlements,false,
   'settlement/payment dates are not guessed into projected liquidity');
 assert.equal(forecast.limitations.includes('received_supplier_balances_without_recorded_payment_dates_are_disclosed_but_not_projected_as_known_timed_outflows'),true);
 assert.deepEqual(forecast.horizons.map(h=>h.days),[7,30,90]);
 assert.equal(forecast.opening_balance.owner_attested,true);
 assert.equal(Number(forecast.opening_balance.total),1200);
 assert.equal(forecast.history.active_collection_weeks,12);
 assert.equal(forecast.history.payment_event_count,48);
 assert.equal(forecast.history.collections_ready,true);
 assert.equal(forecast.history.revenue_ready,true);
 assert.equal(forecast.history.variable_expenses_ready,true);
 assert.equal(Number(forecast.horizons[0].expected_invoiced_revenue),400);
 assert.equal(Number(forecast.horizons[0].expected_cash_collections),400);
 assert.equal(Number(forecast.horizons[0].expected_noncash_collections_timing_unknown),0);
 assert.equal(Number(forecast.horizons[1].fixed_expense_due_known),300);
 assert.equal(forecast.horizons.every(h=>h.complete===false),true,'partial evidence must never be labeled complete');
 assert.equal(forecast.horizons.every(h=>h.projected_known_liquidity!==null),true);
 await identity(employee,'authenticated');
 await assert.rejects(()=>db.query('select public.get_owner_comprehensive_cash_flow_forecast($1,current_date)',[branch]),/Owner cash-flow forecast access required/);
 await assert.rejects(()=>db.query(`select public.record_owner_cashflow_balance_snapshot(gen_random_uuid(),$1,clock_timestamp(),1,1,'employee attempt')`,[branch]),/Owner cash-flow snapshot details and access are required/);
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
