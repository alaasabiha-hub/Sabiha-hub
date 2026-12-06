begin;
do $$
declare v_owner uuid;v_manager uuid;v_worker uuid;v_customer uuid;
 v_owner_session uuid:=gen_random_uuid();v_manager_session uuid:=gen_random_uuid();v_worker_session uuid:=gen_random_uuid();
 b1 uuid:=gen_random_uuid();b2 uuid:=gen_random_uuid();o1 uuid:=gen_random_uuid();o2 uuid:=gen_random_uuid();o3 uuid:=gen_random_uuid();v jsonb;denied boolean; affected integer;
begin
 select user_id into strict v_owner from public.staff_profiles where role='owner'and is_active limit 1;
 select s.user_id into strict v_worker
  from public.staff_profiles s join private.hr_employment e on e.staff_id=s.user_id
  where s.role='employee'and s.is_active and e.currency='EGP'
    and e.starts_on<=current_date and(e.ends_on is null or e.ends_on>=current_date)
  limit 1;
 -- Some QA seeds have no manager account. Reuse a second existing employee
 -- only inside this transaction and temporarily switch their role; rollback
 -- guarantees that no account or permission is changed persistently.
 select user_id into strict v_manager from public.staff_profiles
  where role='employee'and is_active and user_id<>v_worker limit 1;
 insert into auth.sessions(id,user_id) values
  (v_owner_session,v_owner),(v_manager_session,v_manager),(v_worker_session,v_worker);
 update public.staff_profiles set role='manager',
   permissions=coalesce(permissions,'{}'::jsonb)-'booking_management'
     || jsonb_build_object('cancel',false)
  where user_id=v_manager;
 v_customer:=gen_random_uuid(); -- no Auth/profile row: representative non-staff subject
 insert into public.business_branches(branch_id,name_ar,name_en)values(b1,'اختبار قارئ العمليات','Reader QA'),(b2,'اختبار فرع آخر','Other reader QA');
 insert into public.staff_branch_access(user_id,branch_id)values(v_manager,b1),(v_worker,b1);
 perform set_config('request.jwt.claim.sub',v_owner::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',v_owner,'session_id',v_owner_session,'role','authenticated')::text,true);
 insert into public.business_orders(order_id,order_number,branch_id,service_name,order_type,status,assigned_staff_ids,customer_name,customer_phone)
 values(o1,'QA-'||o1,b1,'Own reader service','service','received',array[v_worker],'Private QA','QA-NOT-EXPOSED'),
 (o2,'QA-'||o2,b2,'Foreign reader service','service','received','{}','Private QA','QA-NOT-EXPOSED'),
 (o3,'QA-'||o3,b1,'Unassigned reader service','service','received','{}','Private QA','QA-NOT-EXPOSED');
 execute 'set local role authenticated';perform set_config('request.jwt.claim.sub',v_manager::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',v_manager,'session_id',v_manager_session,'role','authenticated')::text,true);
 v:=public.get_staff_operations();
 assert v->>'scope'='current_staff_assignments_only';
 assert v->'staff_directory'='[]'::jsonb;
 assert not exists(select 1 from jsonb_array_elements(v->'orders')r where r->>'order_id'in(o1::text,o3::text));
 assert not exists(select 1 from jsonb_array_elements(v->'orders')r where r->>'order_id'=o2::text);
 perform set_config('request.jwt.claim.sub',v_worker::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',v_worker,'session_id',v_worker_session,'role','authenticated')::text,true);v:=public.get_staff_operations();
 assert v->>'role'='employee'and v->'staff_directory'='[]'::jsonb;
 assert exists(select 1 from jsonb_array_elements(v->'orders')r where r->>'order_id'=o1::text);
 assert not exists(select 1 from jsonb_array_elements(v->'orders')r where r->>'order_id'in(o2::text,o3::text));
 assert not exists(select 1 from jsonb_array_elements(v->'orders')r where r?'customer_phone'or r?'customer_name'or r?'email'or r?'salary');
 assert not exists(select 1 from jsonb_array_elements(v->'bookings')r where r->'customers'<> 'null'::jsonb);
 perform set_config('request.jwt.claim.sub',v_owner::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',v_owner,'session_id',v_owner_session,'role','authenticated')::text,true);v:=public.get_staff_operations();
 assert exists(select 1 from jsonb_array_elements(v->'orders')r where r->>'order_id'=o2::text);
 execute 'reset role';
 update public.staff_profiles set permissions=coalesce(permissions,'{}'::jsonb)||'{"booking_management":true}'::jsonb where user_id=v_manager;
 execute 'set local role authenticated';
 perform set_config('request.jwt.claim.sub',v_manager::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',v_manager,'session_id',v_manager_session,'role','authenticated')::text,true);v:=public.get_staff_operations();
 assert v->>'scope'='explicit_branch_management';
 assert v->'permissions'->>'booking_management'='true';
 assert v->'permissions'->>'cancel'='false';
 assert exists(select 1 from jsonb_array_elements(v->'orders')r where r->>'order_id'in(o1::text,o3::text));
 assert not exists(select 1 from jsonb_array_elements(v->'orders')r where r->>'order_id'=o2::text);
 assert jsonb_array_length(v->'staff_directory')>0;
 assert exists(select 1 from pg_policies where schemaname='public' and tablename='bookings'
   and policyname='Staff branch scope bookings' and permissive='RESTRICTIVE');
 assert exists(select 1 from pg_policies where schemaname='public' and tablename='business_orders'
   and policyname='Staff branch scope business orders' and permissive='RESTRICTIVE');
 assert has_function_privilege('authenticated','private.require_manager_cancel_permission()','EXECUTE') is false;
 -- A manager may update only the branch expressly granted to them. A no-op
 -- update in the other branch must affect zero rows despite permissive role
 -- policies; the restrictive fence is the boundary.
 update public.business_orders set status=status where order_id=o2;
 get diagnostics affected=row_count;
 assert affected=0;
 -- Cancellation remains an independent capability even for a manager who can
 -- manage branch bookings and tasks. This is a QA fixture and rolls back.
 denied:=false;
 begin
   update public.business_orders set status='cancelled' where order_id=o3;
 exception when insufficient_privilege then denied:=true;
 end;
 assert denied;
 perform set_config('request.jwt.claim.sub',v_customer::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',v_customer,'session_id',gen_random_uuid(),'role','authenticated')::text,true);denied:=false;
 begin perform public.get_staff_operations();exception when insufficient_privilege then denied:=true;end;assert denied;
 perform set_config('request.jwt.claim.sub','',true);perform set_config('request.jwt.claims','{}',true);denied:=false;
 begin perform public.get_staff_operations();exception when insufficient_privilege then denied:=true;end;assert denied;
 execute 'reset role';
 assert not has_table_privilege('authenticated','public.business_orders','SELECT');
 assert not has_table_privilege('authenticated','public.business_orders','UPDATE');
 assert not has_function_privilege('anon','public.get_staff_operations()','EXECUTE');
 raise notice 'PASS scoped operations reader: manager branch, employee assignment/branch, owner, no private order contacts, customer/anon denial, table ACL unchanged';
end$$;
rollback;
