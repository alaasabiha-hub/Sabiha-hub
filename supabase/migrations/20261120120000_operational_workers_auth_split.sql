begin;

-- Employees who perform services do not need Supabase Auth accounts. Their
-- stable worker_id is independent from a nullable later Auth link.
create table private.operational_workers (
  worker_id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.business_branches(branch_id),
  full_name text not null check(length(btrim(full_name)) between 2 and 120),
  job_title text not null check(length(btrim(job_title)) between 1 and 120),
  phone text,
  salary numeric(12,2) not null default 0 check(salary>=0),
  commission_percent numeric(6,3) not null default 0 check(commission_percent between 0 and 100),
  currency text not null default 'EGP' check(currency='EGP'),
  linked_auth_user_id uuid unique references auth.users(id) on delete set null,
  is_active boolean not null default true,
  is_test_fixture boolean not null default false,
  created_by uuid not null references public.staff_profiles(user_id),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);
alter table private.operational_workers enable row level security;
revoke all on private.operational_workers from public,anon,authenticated,service_role;

create table private.operational_worker_admin_audit (
  request_id uuid primary key,
  actor_id uuid not null references public.staff_profiles(user_id),
  action text not null,
  request_payload jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.operational_worker_admin_audit enable row level security;
revoke all on private.operational_worker_admin_audit from public,anon,authenticated,service_role;

create table private.operational_service_commission_rules (
  rule_id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.business_branches(branch_id),
  item_id uuid not null references public.business_catalog_items(item_id),
  version integer not null check(version>0),
  mode text not null check(mode in('percentage','fixed')),
  value numeric(12,3) not null check(value>=0),
  reason text not null check(length(btrim(reason)) between 3 and 500),
  actor_id uuid not null references public.staff_profiles(user_id),
  created_at timestamptz not null default clock_timestamp(),
  unique(branch_id,item_id,version)
);
alter table private.operational_service_commission_rules enable row level security;
revoke all on private.operational_service_commission_rules from public,anon,authenticated,service_role;

create table private.operational_service_commissions (
  order_id uuid not null references public.business_orders(order_id),
  worker_id uuid not null references private.operational_workers(worker_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  branch_id uuid not null references public.business_branches(branch_id),
  item_id uuid not null references public.business_catalog_items(item_id),
  line_id text not null,
  base_before_discount_ex_tax numeric(14,2) not null check(base_before_discount_ex_tax>=0),
  commission_percent numeric(8,4) not null check(commission_percent between 0 and 100),
  assigned_count integer not null check(assigned_count>0),
  amount numeric(14,2) not null check(amount>=0),
  worker_name_snapshot text not null,
  policy_snapshot jsonb not null,
  started_at timestamptz not null default clock_timestamp(),
  primary key(order_id,worker_id)
);
alter table private.operational_service_commissions enable row level security;
revoke all on private.operational_service_commissions from public,anon,authenticated,service_role;

create table private.operational_commission_ledger (
  ledger_id uuid primary key default gen_random_uuid(),
  order_id uuid not null,
  worker_id uuid not null,
  event_type text not null check(event_type in('earned','reversal')),
  payment_id uuid not null references public.business_payment_events(payment_id),
  amount numeric(14,2) not null check(amount>0),
  created_at timestamptz not null default clock_timestamp(),
  unique(order_id,worker_id,event_type,payment_id),
  foreign key(order_id,worker_id) references private.operational_service_commissions(order_id,worker_id)
);
alter table private.operational_commission_ledger enable row level security;
revoke all on private.operational_commission_ledger from public,anon,authenticated,service_role;
create index operational_commissions_worker_period on private.operational_commission_ledger(worker_id,created_at desc);

create function private.operational_worker_is_eligible(p_worker uuid,p_branch uuid)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select exists(
    select 1 from private.operational_workers w
    where w.worker_id=p_worker and w.branch_id=p_branch and w.is_active
  ) or exists(
    select 1 from public.staff_profiles s join private.hr_employment e on e.staff_id=s.user_id
    where s.user_id=p_worker and s.is_active and e.currency='EGP'
      and e.starts_on<=current_date and(e.ends_on is null or e.ends_on>=current_date)
      and(s.role='owner' or exists(select 1 from public.staff_branch_access a where a.user_id=s.user_id and a.branch_id=p_branch))
  )
$$;
revoke all on function private.operational_worker_is_eligible(uuid,uuid) from public,anon,authenticated,service_role;

create function private.cashier_worker_commission_rate(p_worker uuid,p_branch uuid)
returns numeric language sql stable security definer set search_path=pg_catalog as $$
  select coalesce(
    (select w.commission_percent from private.operational_workers w where w.worker_id=p_worker and w.branch_id=p_branch and w.is_active),
    (select e.commission_percent from private.hr_employment e join public.staff_profiles s on s.user_id=e.staff_id
      where e.staff_id=p_worker and s.is_active and e.currency='EGP' and e.starts_on<=current_date
        and(e.ends_on is null or e.ends_on>=current_date)
        and(s.role='owner' or exists(select 1 from public.staff_branch_access a where a.user_id=p_worker and a.branch_id=p_branch)))
  )
$$;
revoke all on function private.cashier_worker_commission_rate(uuid,uuid) from public,anon,authenticated,service_role;

-- The service-role-only RPC is called by staff-admin after that Edge Function
-- verifies the caller's live JWT and owner role. No table is directly exposed.
create function private.operational_staff_admin_apply(p_actor uuid,p_action text,p_data jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare v_request_id uuid; prior private.operational_worker_admin_audit; w private.operational_workers;
        branch uuid; name text; title text; salary_value numeric; rate numeric; result jsonb;
        target_user uuid; item uuid; next_version integer; mode_value text; amount numeric; reason_value text;
begin
  if not exists(select 1 from public.staff_profiles s where s.user_id=p_actor and s.is_active and s.role='owner') then
    raise exception 'Active owner authorization required' using errcode='42501';
  end if;
  if p_data is null or jsonb_typeof(p_data)<>'object' then raise exception 'Invalid worker request' using errcode='22023';end if;
  if p_action='list' then
    return jsonb_build_object(
      'workers',(select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'branch_id',w.branch_id,
        'full_name',w.full_name,'job_title',w.job_title,'phone',w.phone,'salary',w.salary,
        'commission_percent',w.commission_percent,'currency',w.currency,'linked_auth_user_id',w.linked_auth_user_id,
        'is_active',w.is_active,'is_test_fixture',w.is_test_fixture,'created_at',w.created_at)
        order by w.full_name,w.worker_id),'[]'::jsonb) from private.operational_workers w),
      'branches',(select coalesce(jsonb_agg(jsonb_build_object('branch_id',b.branch_id,'name_ar',b.name_ar,'name_en',b.name_en)
        order by b.is_default desc,b.name_en),'[]'::jsonb) from public.business_branches b where b.is_active));
  end if;
  v_request_id:=nullif(p_data->>'request_id','')::uuid;
  if v_request_id is null then raise exception 'Idempotency request id required' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('operational-worker:'||v_request_id,0));
  select * into prior from private.operational_worker_admin_audit where operational_worker_admin_audit.request_id=v_request_id;
  if found then
    if prior.actor_id<>p_actor or prior.action<>p_action or prior.request_payload<>p_data then raise exception 'Immutable worker request' using errcode='22023';end if;
    return prior.result;
  end if;
  if p_action in('create','update') then
    name:=btrim(coalesce(p_data->>'full_name','')); title:=btrim(coalesce(p_data->>'job_title',''));
    branch:=nullif(p_data->>'branch_id','')::uuid;
    salary_value:=coalesce((p_data->>'salary')::numeric,0);
    rate:=coalesce((p_data->>'commission_percent')::numeric,0);
    if length(name)<2 or length(name)>120 or length(title)<1 or length(title)>120 then raise exception 'Name and job title are required' using errcode='22023';end if;
    if salary_value<0 or salary_value::text in('NaN','Infinity','-Infinity') or rate<0 or rate>100 then raise exception 'Invalid salary or commission' using errcode='22023';end if;
    if not exists(select 1 from public.business_branches b where b.branch_id=branch and b.is_active) then raise exception 'Active branch required' using errcode='22023';end if;
    if p_action='create' then
      insert into private.operational_workers(branch_id,full_name,job_title,phone,salary,commission_percent,created_by,is_test_fixture)
      values(branch,name,title,nullif(btrim(p_data->>'phone'),''),salary_value,rate,p_actor,coalesce((p_data->>'is_test_fixture')::boolean,false)) returning * into w;
      result:=jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name,'is_active',w.is_active,'is_test_fixture',w.is_test_fixture);
    else
      select * into w from private.operational_workers where worker_id=(p_data->>'worker_id')::uuid for update;
      if not found then raise exception 'Operational worker not found' using errcode='P0002';end if;
      update private.operational_workers set branch_id=branch,full_name=name,job_title=title,
        phone=nullif(btrim(p_data->>'phone'),''),salary=salary_value,commission_percent=rate,updated_at=clock_timestamp()
        where worker_id=w.worker_id returning * into w;
      result:=jsonb_build_object('worker_id',w.worker_id,'full_name',w.full_name,'is_active',w.is_active);
    end if;
  elsif p_action in('archive','reactivate','link_auth') then
    select * into w from private.operational_workers where worker_id=(p_data->>'worker_id')::uuid for update;
    if not found then raise exception 'Operational worker not found' using errcode='P0002';end if;
    branch:=w.branch_id;
    if p_action='archive' then update private.operational_workers set is_active=false,updated_at=clock_timestamp() where worker_id=w.worker_id;
    elsif p_action='reactivate' then update private.operational_workers set is_active=true,updated_at=clock_timestamp() where worker_id=w.worker_id;
    else
      target_user:=nullif(p_data->>'linked_auth_user_id','')::uuid;
      if target_user is null or not exists(select 1 from public.staff_profiles s where s.user_id=target_user and s.is_active and(s.role='owner' or exists(select 1 from public.staff_branch_access a where a.user_id=target_user and a.branch_id=w.branch_id))) then
        raise exception 'An existing active employee account with branch access is required' using errcode='42501';
      end if;
      update private.operational_workers set linked_auth_user_id=target_user,updated_at=clock_timestamp() where worker_id=w.worker_id;
    end if;
    result:=jsonb_build_object('worker_id',w.worker_id,'action',p_action);
  elsif p_action='set_service_rule' then
    branch:=nullif(p_data->>'branch_id','')::uuid; item:=nullif(p_data->>'item_id','')::uuid;
    mode_value:=p_data->>'mode';amount:=(p_data->>'value')::numeric;reason_value:=btrim(coalesce(p_data->>'reason',''));
    if mode_value not in('percentage','fixed') or amount<0 or(mode_value='percentage' and amount>100) or length(reason_value)<3 then raise exception 'Valid service commission rule required' using errcode='22023';end if;
    if not exists(select 1 from public.business_catalog_items c where c.item_id=item and c.branch_id=branch and c.item_type='service') then raise exception 'Service in active branch required' using errcode='22023';end if;
    select coalesce(max(version),0)+1 into next_version from private.operational_service_commission_rules where branch_id=branch and item_id=item;
    insert into private.operational_service_commission_rules(branch_id,item_id,version,mode,value,reason,actor_id)values(branch,item,next_version,mode_value,amount,reason_value,p_actor) returning rule_id into target_user;
    result:=jsonb_build_object('rule_id',target_user,'version',next_version,'future_only',true,'basis','before_discount_ex_tax');
  else raise exception 'Unsupported operational worker action' using errcode='22023';end if;

  insert into private.operational_worker_admin_audit(request_id,actor_id,action,request_payload,result)
    values(v_request_id,p_actor,p_action,p_data,result);
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
    values(p_actor::text,p_actor,'operational_worker_'||p_action,'operational_worker',coalesce(result->>'worker_id',v_request_id::text),branch,
      jsonb_build_object('request_id',v_request_id,'result',result));
  return result;
end
$$;
revoke all on function private.operational_staff_admin_apply(uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function private.operational_staff_admin_apply(uuid,text,jsonb) to service_role;

create function private.operational_commission_snapshot(p_order uuid,p_worker uuid)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare w private.cashier_service_worklines; op private.operational_workers; crew uuid[]; rate numeric; total numeric; policy private.operational_service_commission_rules; amount_value numeric;
begin
  select * into strict w from private.cashier_service_worklines where order_id=p_order;
  select * into strict op from private.operational_workers where worker_id=p_worker and branch_id=w.branch_id and is_active for share;
  select assigned_staff_ids into strict crew from public.business_orders where order_id=p_order;
  if cardinality(crew)=0 or not(p_worker=any(crew)) then raise exception 'Worker assignment is not confirmed' using errcode='55000';end if;
  select * into policy from private.operational_service_commission_rules where branch_id=w.branch_id and item_id=w.item_id order by version desc limit 1;
  if found then
    total:=case when policy.mode='percentage' then round(w.base_before_discount_exact*policy.value/100,2) else round(policy.value,2) end;
    if total>w.base_before_discount_exact then raise exception 'Commission exceeds pre-discount service base' using errcode='22023';end if;
    amount_value:=round(total/cardinality(crew),2);
    rate:=case when w.base_before_discount_exact=0 then 0 else round(amount_value*cardinality(crew)*100/w.base_before_discount_exact,4) end;
  else
    rate:=op.commission_percent;
    amount_value:=round(w.base_before_discount_exact*rate/100/cardinality(crew),2);
  end if;
  insert into private.operational_service_commissions(order_id,worker_id,invoice_id,branch_id,item_id,line_id,
    base_before_discount_ex_tax,commission_percent,assigned_count,amount,worker_name_snapshot,policy_snapshot)
  values(p_order,p_worker,w.invoice_id,w.branch_id,w.item_id,w.line_id,w.base_before_discount_exact,rate,cardinality(crew),amount_value,op.full_name,
    jsonb_build_object('basis','before_discount_ex_tax','service_rule_version',policy.version,'mode',coalesce(policy.mode,'employee_rate'),'value',coalesce(policy.value,op.commission_percent),'amount',amount_value))
  on conflict(order_id,worker_id) do nothing;
end
$$;
revoke all on function private.operational_commission_snapshot(uuid,uuid) from public,anon,authenticated,service_role;

create function private.operational_commission_reconcile(p_invoice text)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare snap record; sale public.business_payment_events; collected numeric; refunded numeric; target numeric; reversed numeric; delta numeric; source uuid;
begin
  select * into sale from public.business_payment_events where invoice_id=p_invoice and event_type='sale' order by created_at limit 1;
  if not found or sale.amount<=0 then return;end if;
  for snap in select c.* from private.operational_service_commissions c where c.invoice_id=p_invoice loop
    if exists(select 1 from public.business_orders o where o.order_id=snap.order_id and o.status in('completed','delivered')) then
      insert into private.operational_commission_ledger(order_id,worker_id,event_type,payment_id,amount)
        values(snap.order_id,snap.worker_id,'earned',sale.payment_id,snap.amount) on conflict do nothing;
      select coalesce(sum(e.amount),0) into refunded from public.business_payment_events e where e.invoice_id=p_invoice and e.event_type='refund';
      target:=least(snap.amount,round(snap.amount*least(1,refunded/sale.amount),2));
      select coalesce(sum(l.amount),0) into reversed from private.operational_commission_ledger l where l.order_id=snap.order_id and l.worker_id=snap.worker_id and l.event_type='reversal';
      delta:=target-reversed;
      if delta>0 then
        select e.payment_id into source from public.business_payment_events e where e.invoice_id=p_invoice and e.event_type='refund' order by e.created_at desc limit 1;
        if source is not null then
          insert into private.operational_commission_ledger(order_id,worker_id,event_type,payment_id,amount)
            values(snap.order_id,snap.worker_id,'reversal',source,delta) on conflict do nothing;
        end if;
      end if;
    end if;
  end loop;
end
$$;
revoke all on function private.operational_commission_reconcile(text) from public,anon,authenticated,service_role;

create function private.operational_commission_on_order_change()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare worker uuid;
begin
  if new.status='in_progress' and old.status is distinct from new.status then
    for worker in select unnest(new.assigned_staff_ids) order by 1 loop
      if exists(select 1 from private.operational_workers w where w.worker_id=worker and w.branch_id=new.branch_id and w.is_active) then
        perform private.operational_commission_snapshot(new.order_id,worker);
      end if;
    end loop;
  elsif new.status in('completed','delivered') and old.status is distinct from new.status then
    perform private.operational_commission_reconcile((select invoice_id from private.cashier_service_worklines where order_id=new.order_id));
  end if;
  return new;
end
$$;
create trigger operational_commission_order_status after update of status on public.business_orders
  for each row execute function private.operational_commission_on_order_change();
revoke all on function private.operational_commission_on_order_change() from public,anon,authenticated,service_role;

create function private.operational_commission_on_payment()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if new.event_type in('sale','refund') then perform private.operational_commission_reconcile(new.invoice_id);end if;
  return new;
end
$$;
create trigger operational_commission_payment after insert on public.business_payment_events
  for each row execute function private.operational_commission_on_payment();
revoke all on function private.operational_commission_on_payment() from public,anon,authenticated,service_role;

create function private.operational_commission_report(p_from timestamptz,p_to timestamptz,p_branch uuid default null,p_worker uuid default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  if private.active_staff_role() is distinct from 'owner' then raise exception 'Current owner session required' using errcode='42501';end if;
  if p_from is null or p_to is null or p_to<=p_from or p_to-p_from>interval '366 days' then raise exception 'Valid report period required' using errcode='22023';end if;
  select coalesce(jsonb_agg(jsonb_build_object('worker_id',w.worker_id,'worker_name',c.worker_name_snapshot,'order_id',c.order_id,
    'invoice_id',c.invoice_id,'branch_id',c.branch_id,'service_item_id',c.item_id,'base_before_discount',c.base_before_discount_ex_tax,
    'commission_rate',c.commission_percent,'assigned_count',c.assigned_count,'commission',c.amount,
    'earned_amount',coalesce((select sum(case when l.event_type='earned' then l.amount else -l.amount end) from private.operational_commission_ledger l where l.order_id=c.order_id and l.worker_id=c.worker_id and l.created_at>=p_from and l.created_at<p_to),0),
    'snapshot_at',c.started_at,'is_test_fixture',w.is_test_fixture) order by c.started_at desc),'[]'::jsonb)
  into result from private.operational_service_commissions c join private.operational_workers w using(worker_id)
  where c.started_at>=p_from and c.started_at<p_to and(p_branch is null or c.branch_id=p_branch) and(p_worker is null or c.worker_id=p_worker);
  return result;
end
$$;
revoke all on function private.operational_commission_report(timestamptz,timestamptz,uuid,uuid) from public,anon,authenticated,service_role;
create function public.operational_commission_report(p_from timestamptz,p_to timestamptz,p_branch uuid default null,p_worker uuid default null)
returns jsonb language sql security definer set search_path=pg_catalog as $$select private.operational_commission_report(p_from,p_to,p_branch,p_worker)$$;
revoke all on function public.operational_commission_report(timestamptz,timestamptz,uuid,uuid) from public,anon,service_role;
grant execute on function public.operational_commission_report(timestamptz,timestamptz,uuid,uuid) to authenticated;

-- Add operational workers to the existing cashier list and draft checks without
-- changing the Auth-backed employee path.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.get_cashier_cart_context(uuid,text,uuid)'::regprocedure);
  old_fragment:=$old$select coalesce(jsonb_agg(jsonb_build_object('staff_id',s.user_id,'name',s.full_name)order by s.full_name,s.user_id),'[]')into staff from public.staff_profiles s join private.hr_employment e on e.staff_id=s.user_id where s.is_active and e.currency='EGP'and e.starts_on<=current_date and(e.ends_on is null or e.ends_on>=current_date)and(s.role='owner'or exists(select 1 from public.staff_branch_access a where a.user_id=s.user_id and a.branch_id=p_branch));$old$;
  new_fragment:=$new$select coalesce(jsonb_agg(jsonb_build_object('staff_id',eligible.staff_id,'name',eligible.name)order by eligible.name,eligible.staff_id),'[]')into staff from (
   select s.user_id staff_id,s.full_name name from public.staff_profiles s join private.hr_employment e on e.staff_id=s.user_id where s.is_active and e.currency='EGP'and e.starts_on<=current_date and(e.ends_on is null or e.ends_on>=current_date)and(s.role='owner'or exists(select 1 from public.staff_branch_access a where a.user_id=s.user_id and a.branch_id=p_branch))
   union all select w.worker_id,w.full_name from private.operational_workers w where w.branch_id=p_branch and w.is_active
  ) eligible;$new$;
  if position(old_fragment in d)=0 then raise exception 'Cashier context staff source changed; review worker migration';end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.quote_cashier_cart(uuid,jsonb,text,numeric)'::regprocedure);
  old_fragment:=$old$select e.commission_percent into rate from private.hr_employment e join public.staff_profiles s on s.user_id=e.staff_id where e.staff_id=sid and s.is_active and e.currency='EGP'and e.starts_on<=current_date and(e.ends_on is null or e.ends_on>=current_date)and(s.role='owner'or exists(select 1 from public.staff_branch_access a where a.user_id=sid and a.branch_id=p_branch));
 if not found then raise exception 'Actual active worker and EGP commission rule required'using errcode='22023';end if;$old$;
  new_fragment:=$new$rate:=private.cashier_worker_commission_rate(sid,p_branch);
 if rate is null then raise exception 'Actual active worker and EGP commission rule required'using errcode='22023';end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Cashier quote worker source changed; review worker migration';end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('private.save_cashier_preliminary_draft(uuid,uuid,integer,uuid,jsonb,text,numeric,text)'::regprocedure);
  old_fragment:=$old$if not exists(
        select 1 from private.hr_employment e
        join public.staff_profiles s on s.user_id=e.staff_id
        where e.staff_id=worker_id and s.is_active and e.currency='EGP'
          and e.starts_on<=current_date and(e.ends_on is null or e.ends_on>=current_date)
          and (s.role='owner' or exists(select 1 from public.staff_branch_access a
             where a.user_id=worker_id and a.branch_id=p_branch))
      ) then raise exception 'Actual active worker and EGP commission rule required' using errcode='22023';end if;$old$;
  new_fragment:=$new$if not private.operational_worker_is_eligible(worker_id,p_branch) then
        raise exception 'Actual active worker and EGP commission rule required' using errcode='22023';
      end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Preliminary draft worker guard changed; review worker migration';end if;
  execute replace(d,old_fragment,new_fragment);

  d:=pg_get_functiondef('public.guard_staff_assignment()'::regprocedure);
  old_fragment:=$old$if exists (select 1 from unnest(new.assigned_staff_ids) id where not exists (
    select 1 from public.staff_profiles sp where sp.user_id=id and sp.is_active)) then
    raise exception 'Assignments require active staff accounts';
 end if;$old$;
  new_fragment:=$new$if exists (select 1 from unnest(new.assigned_staff_ids) id where not (
    exists(select 1 from public.staff_profiles sp join private.hr_employment e on e.staff_id=sp.user_id
      where sp.user_id=id and sp.is_active and e.currency='EGP' and e.starts_on<=current_date
        and(e.ends_on is null or e.ends_on>=current_date)
        and(sp.role='owner' or exists(select 1 from public.staff_branch_access a where a.user_id=id and a.branch_id=new.branch_id)))
    or exists(select 1 from private.operational_workers ow where ow.worker_id=id and ow.branch_id=new.branch_id and ow.is_active)
  )) then
    raise exception 'Assignments require active staff in this branch';
 end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Assignment guard changed; review worker migration';end if;
  execute replace(d,old_fragment,new_fragment);

  -- Existing Auth-backed commission rows keep using their existing ledger.
  -- For a no-login worker, freeze the commission at service start and only
  -- earn it after service completion plus a confirmed sale payment.
  d:=pg_get_functiondef('private.cashier_service_progress()'::regprocedure);
  old_fragment:=$old$for worker in select unnest(new.assigned_staff_ids)order by 1 loop
 perform pg_advisory_xact_lock(hashtextextended('hr:'||worker,0));
 select *into e from private.hr_employment where staff_id=worker and currency='EGP'and starts_on<=current_date and(ends_on is null or ends_on>=current_date)for share;$old$;
  new_fragment:=$new$for worker in select unnest(new.assigned_staff_ids)order by 1 loop
 if exists(select 1 from private.operational_workers ow where ow.worker_id=worker and ow.branch_id=w.branch_id and ow.is_active) then
   perform private.operational_commission_snapshot(new.order_id,worker);
   continue;
 end if;
 perform pg_advisory_xact_lock(hashtextextended('hr:'||worker,0));
 select *into e from private.hr_employment where staff_id=worker and currency='EGP'and starts_on<=current_date and(ends_on is null or ends_on>=current_date)for share;$new$;
  if position(old_fragment in d)=0 then raise exception 'Service progress worker loop changed; review worker migration';end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$if(select count(*)from private.cashier_service_commissions where order_id=new.order_id)<>cardinality(new.assigned_staff_ids)or exists(select 1 from private.cashier_service_commissions where order_id=new.order_id and not(staff_id=any(new.assigned_staff_ids)))then raise exception 'Exact performed frozen crew required'using errcode='55000';end if;$old$;
  new_fragment:=$new$if (select count(*)from private.cashier_service_commissions where order_id=new.order_id)
     +(select count(*)from private.operational_service_commissions where order_id=new.order_id)<>cardinality(new.assigned_staff_ids)
     or exists(select 1 from private.cashier_service_commissions where order_id=new.order_id and not(staff_id=any(new.assigned_staff_ids)))
     or exists(select 1 from private.operational_service_commissions where order_id=new.order_id and not(worker_id=any(new.assigned_staff_ids)))
    then raise exception 'Exact performed frozen crew required'using errcode='55000';end if;$new$;
  if position(old_fragment in d)=0 then raise exception 'Service progress completion guard changed; review worker migration';end if;
  d:=replace(d,old_fragment,new_fragment);
  old_fragment:=$old$for worker in select staff_id from private.cashier_service_commissions where order_id=new.order_id order by staff_id loop
 perform pg_advisory_xact_lock(hashtextextended('hr:'||worker,0));
 insert into private.cashier_service_earnings(order_id,staff_id,work_event)values(new.order_id,worker,event);
 end loop;$old$;
  new_fragment:=$new$for worker in select staff_id from private.cashier_service_commissions where order_id=new.order_id order by staff_id loop
 perform pg_advisory_xact_lock(hashtextextended('hr:'||worker,0));
 insert into private.cashier_service_earnings(order_id,staff_id,work_event)values(new.order_id,worker,event);
 end loop;
 for worker in select worker_id from private.operational_service_commissions where order_id=new.order_id order by worker_id loop
   perform private.operational_commission_reconcile((select invoice_id from private.cashier_service_worklines where order_id=new.order_id));
 end loop;$new$;
  if position(old_fragment in d)=0 then raise exception 'Service progress earnings loop changed; review worker migration';end if;
  execute replace(d,old_fragment,new_fragment);
end
$$;

notify pgrst,'reload schema';
commit;
