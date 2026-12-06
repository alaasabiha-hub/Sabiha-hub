begin;

-- QA-only customer, loyalty, stock baseline and reversal ledgers. These do not
-- write public customer, sales, payment, stock, or payroll tables.
create table private.qa_pos_simulation_customers (
  customer_id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.business_branches(branch_id),
  actor_id uuid not null references auth.users(id),
  full_name text not null check (length(trim(full_name)) between 2 and 100),
  test_lookup text not null check (test_lookup ~ '^QA-TEST-[A-Z0-9-]{3,24}$'),
  simulation_consent boolean not null default true,
  identity_verified boolean not null default false,
  created_at timestamptz not null default clock_timestamp(),
  unique(branch_id,test_lookup)
);
alter table private.qa_pos_simulation_customers enable row level security;
revoke all on private.qa_pos_simulation_customers from public,anon,authenticated,service_role;

create table private.qa_pos_simulation_customer_commands (
  request_id uuid primary key,
  actor_id uuid not null references auth.users(id),
  payload jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.qa_pos_simulation_customer_commands enable row level security;
revoke all on private.qa_pos_simulation_customer_commands from public,anon,authenticated,service_role;

create table private.qa_pos_simulation_customer_links (
  simulation_id uuid primary key,
  branch_id uuid not null references public.business_branches(branch_id),
  actor_id uuid not null references auth.users(id),
  customer_id uuid not null references private.qa_pos_simulation_customers(customer_id),
  created_at timestamptz not null default clock_timestamp()
);
alter table private.qa_pos_simulation_customer_links enable row level security;
revoke all on private.qa_pos_simulation_customer_links from public,anon,authenticated,service_role;

create table private.qa_pos_simulation_inventory_baselines (
  branch_id uuid not null references public.business_branches(branch_id),
  item_id uuid not null references public.business_catalog_items(item_id),
  initial_quantity integer not null check (initial_quantity>=0),
  fixture_label text not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(branch_id,item_id)
);
alter table private.qa_pos_simulation_inventory_baselines enable row level security;
revoke all on private.qa_pos_simulation_inventory_baselines from public,anon,authenticated,service_role;
insert into private.qa_pos_simulation_inventory_baselines(branch_id,item_id,initial_quantity,fixture_label)
select b.branch_id,i.item_id,10,'QA test fixture opening balance; not branch stock'
from public.business_branches b
join public.business_catalog_items i on i.item_id='1ff94497-fcd6-4364-a26f-cbe182e50ebe'
where b.branch_id='cdfebc95-f914-46a7-af66-25feb5e472ee'
on conflict(branch_id,item_id) do nothing;

create table private.qa_pos_simulation_inventory_reversals (
  simulation_id uuid not null references private.qa_pos_simulation_sales(simulation_id),
  original_line_id text not null,
  item_id uuid not null references public.business_catalog_items(item_id),
  quantity_delta integer not null check(quantity_delta>0),
  request_id uuid not null unique,
  created_at timestamptz not null default clock_timestamp(),
  primary key(simulation_id,original_line_id)
);
alter table private.qa_pos_simulation_inventory_reversals enable row level security;
revoke all on private.qa_pos_simulation_inventory_reversals from public,anon,authenticated,service_role;

create table private.qa_pos_simulation_commission_reversals (
  simulation_id uuid not null references private.qa_pos_simulation_sales(simulation_id),
  line_id text not null,
  worker_id uuid not null references private.operational_workers(worker_id),
  amount numeric(14,2) not null check(amount>=0),
  request_id uuid not null unique,
  created_at timestamptz not null default clock_timestamp(),
  primary key(simulation_id,line_id,worker_id)
);
alter table private.qa_pos_simulation_commission_reversals enable row level security;
revoke all on private.qa_pos_simulation_commission_reversals from public,anon,authenticated,service_role;

create table private.qa_pos_simulation_loyalty_events (
  event_id uuid primary key default gen_random_uuid(),
  simulation_id uuid not null references private.qa_pos_simulation_sales(simulation_id),
  customer_id uuid not null references private.qa_pos_simulation_customers(customer_id),
  event_type text not null check(event_type in ('earn','void_reversal')),
  points_delta integer not null check(points_delta<>0),
  rule_snapshot jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  unique(simulation_id,event_type)
);
alter table private.qa_pos_simulation_loyalty_events enable row level security;
revoke all on private.qa_pos_simulation_loyalty_events from public,anon,authenticated,service_role;

create table private.qa_pos_simulation_void_commands (
  request_id uuid primary key,
  simulation_id uuid not null references private.qa_pos_simulation_sales(simulation_id),
  actor_id uuid not null references auth.users(id),
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.qa_pos_simulation_void_commands enable row level security;
revoke all on private.qa_pos_simulation_void_commands from public,anon,authenticated,service_role;

create function private.qa_pos_simulation_state_effects()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare link private.qa_pos_simulation_customer_links; customer private.qa_pos_simulation_customers;
        earned integer; movement private.qa_pos_simulation_inventory; commission private.qa_pos_simulation_commissions;
begin
  if old.state='open' and new.state='paid_simulated' then
    select * into link from private.qa_pos_simulation_customer_links
      where simulation_id=new.simulation_id and branch_id=new.branch_id and actor_id=new.actor_id;
    if found then
      select * into customer from private.qa_pos_simulation_customers
        where customer_id=link.customer_id and branch_id=new.branch_id and actor_id=new.actor_id;
      if found and customer.simulation_consent then
        -- Deliberately synthetic rule for QA validation only; no production policy is changed.
        earned:=floor(new.total/10)::integer;
        if earned>0 then
          insert into private.qa_pos_simulation_loyalty_events(simulation_id,customer_id,event_type,points_delta,rule_snapshot)
          values(new.simulation_id,customer.customer_id,'earn',earned,
                 jsonb_build_object('rule','QA-only: one point per 10 EGP paid','rate',10,'verified',customer.identity_verified))
          on conflict(simulation_id,event_type) do nothing;
        end if;
      end if;
    end if;
  elsif old.state='paid_simulated' and new.state='void' then
    for movement in select * from private.qa_pos_simulation_inventory
      where simulation_id=new.simulation_id and quantity_delta<0 loop
      insert into private.qa_pos_simulation_inventory_reversals(simulation_id,original_line_id,item_id,quantity_delta,request_id)
      values(new.simulation_id,movement.line_id,movement.item_id,-movement.quantity_delta,
             gen_random_uuid()) on conflict(simulation_id,original_line_id) do nothing;
    end loop;
    for commission in select * from private.qa_pos_simulation_commissions where simulation_id=new.simulation_id loop
      insert into private.qa_pos_simulation_commission_reversals(simulation_id,line_id,worker_id,amount,request_id)
      values(commission.simulation_id,commission.line_id,commission.worker_id,commission.amount,gen_random_uuid())
      on conflict(simulation_id,line_id,worker_id) do nothing;
    end loop;
    insert into private.qa_pos_simulation_loyalty_events(simulation_id,customer_id,event_type,points_delta,rule_snapshot)
    select e.simulation_id,e.customer_id,'void_reversal',-e.points_delta,
           jsonb_build_object('rule','QA-only void reversal','reverses_event',e.event_id)
      from private.qa_pos_simulation_loyalty_events e
      where e.simulation_id=new.simulation_id and e.event_type='earn'
    on conflict(simulation_id,event_type) do nothing;
  end if;
  return new;
end$$;
create trigger qa_pos_simulation_state_effects
after update of state on private.qa_pos_simulation_sales
for each row when(old.state is distinct from new.state)
execute function private.qa_pos_simulation_state_effects();
revoke all on function private.qa_pos_simulation_state_effects() from public,anon,authenticated,service_role;

create function private.create_qa_pos_simulation_customer(
  p_request uuid,p_branch uuid,p_full_name text,p_test_lookup text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; prior private.qa_pos_simulation_customer_commands; customer private.qa_pos_simulation_customers;
        payload jsonb; result jsonb;
begin
  if p_branch<>'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then raise exception 'QA simulation branch only' using errcode='42501';end if;
  actor:=private.require_owner_tax_branch(p_branch);
  if (select registration_status from private.owner_tax_registration_status where branch_id=p_branch) is distinct from 'not_registered'
    then raise exception 'QA owner declaration must remain not registered' using errcode='55000';end if;
  if p_request is null or length(trim(p_full_name)) not between 2 and 100 or p_test_lookup !~ '^QA-TEST-[A-Z0-9-]{3,24}$'
    then raise exception 'Use a name and non-routable QA-TEST identifier' using errcode='22023';end if;
  payload:=jsonb_build_object('branch',p_branch,'name',trim(p_full_name),'lookup',p_test_lookup);
  perform pg_advisory_xact_lock(hashtextextended('qa-pos-customer:'||p_request,0));
  select * into prior from private.qa_pos_simulation_customer_commands where request_id=p_request;
  if found then if prior.actor_id<>actor or prior.payload<>payload then raise exception 'Immutable customer test request' using errcode='22023';end if;return prior.result;end if;
  insert into private.qa_pos_simulation_customers(branch_id,actor_id,full_name,test_lookup)
  values(p_branch,actor,trim(p_full_name),p_test_lookup)
  on conflict(branch_id,test_lookup) do update set full_name=excluded.full_name
  where private.qa_pos_simulation_customers.actor_id=excluded.actor_id
  returning * into customer;
  if not found then raise exception 'QA customer belongs to another test owner' using errcode='42501';end if;
  result:=jsonb_build_object('customer_id',customer.customer_id,'full_name',customer.full_name,'test_lookup',customer.test_lookup,
    'identity_verified',false,'redeem_allowed',false,'test_only',true,'consent_label','simulated QA fixture only');
  insert into private.qa_pos_simulation_customer_commands(request_id,actor_id,payload,result) values(p_request,actor,payload,result);
  return result;
end$$;

create function private.get_qa_pos_simulation_customers(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid; result jsonb;
begin
  if p_branch<>'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then raise exception 'QA simulation branch only' using errcode='42501';end if;
  actor:=private.require_owner_tax_branch(p_branch);
  select coalesce(jsonb_agg(jsonb_build_object('customer_id',c.customer_id,'full_name',c.full_name,
    'test_lookup',c.test_lookup,'identity_verified',c.identity_verified,'redeem_allowed',c.identity_verified)
    order by c.created_at desc),'[]'::jsonb) into result
  from private.qa_pos_simulation_customers c where c.branch_id=p_branch and c.actor_id=actor;
  return jsonb_build_object('test_only',true,'customers',result);
end$$;

create function private.link_qa_pos_simulation_customer(p_request uuid,p_branch uuid,p_simulation uuid,p_customer uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; sale private.qa_pos_simulation_sales; customer private.qa_pos_simulation_customers;
begin
  if p_branch<>'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then raise exception 'QA simulation branch only' using errcode='42501';end if;
  actor:=private.require_owner_tax_branch(p_branch);
  if p_request is null or p_simulation is null then raise exception 'Request and simulation are required' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('qa-pos-simulation-row:'||p_simulation,0));
  select * into sale from private.qa_pos_simulation_sales where simulation_id=p_simulation for update;
  if found and (sale.actor_id<>actor or sale.branch_id<>p_branch or sale.state<>'open') then raise exception 'Only an open simulation can change customer' using errcode='42501';end if;
  select * into customer from private.qa_pos_simulation_customers where customer_id=p_customer and branch_id=p_branch and actor_id=actor;
  if not found then raise exception 'QA test customer unavailable' using errcode='42501';end if;
  insert into private.qa_pos_simulation_customer_links(simulation_id,branch_id,actor_id,customer_id)
  values(p_simulation,p_branch,actor,p_customer)
  on conflict(simulation_id) do update set customer_id=excluded.customer_id,created_at=clock_timestamp();
  return jsonb_build_object('linked',true,'simulation_id',p_simulation,'customer_id',customer.customer_id,
    'full_name',customer.full_name,'test_lookup',customer.test_lookup,'identity_verified',customer.identity_verified,
    'redeem_allowed',false,'test_only',true);
end$$;

create function private.void_qa_pos_simulation(p_request uuid,p_branch uuid,p_simulation uuid,p_expected_version integer)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; old private.qa_pos_simulation_sales; prior private.qa_pos_simulation_void_commands; result jsonb;
begin
  if p_branch<>'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then raise exception 'QA simulation branch only' using errcode='42501';end if;
  actor:=private.require_owner_tax_branch(p_branch);
  if p_request is null or p_simulation is null or p_expected_version is null then raise exception 'Valid void request required' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('qa-pos-void:'||p_request,0));
  select * into prior from private.qa_pos_simulation_void_commands where request_id=p_request;
  if found then if prior.actor_id<>actor or prior.simulation_id<>p_simulation then raise exception 'Immutable void request' using errcode='22023';end if;return prior.result;end if;
  perform pg_advisory_xact_lock(hashtextextended('qa-pos-simulation-row:'||p_simulation,0));
  select * into old from private.qa_pos_simulation_sales where simulation_id=p_simulation for update;
  if not found or old.actor_id<>actor or old.branch_id<>p_branch then raise exception 'Simulation unavailable' using errcode='42501';end if;
  if old.version<>p_expected_version then raise exception 'Simulation version conflict' using errcode='40001';end if;
  if old.state<>'paid_simulated' then raise exception 'Only a paid QA simulation can be reversed' using errcode='55000';end if;
  result:=old.snapshot||jsonb_build_object('state','void','version',old.version+1,'voided_at',clock_timestamp(),
    'stock_reversed',true,'commission_estimates_reversed',true,'loyalty_points_reversed',true,'qa_simulation',true);
  update private.qa_pos_simulation_sales set state='void',version=old.version+1,snapshot=result,updated_at=clock_timestamp()
    where simulation_id=p_simulation;
  insert into private.qa_pos_simulation_void_commands(request_id,simulation_id,actor_id,result) values(p_request,p_simulation,actor,result);
  return result;
end$$;

create function private.attempt_qa_pos_simulation_redemption(p_branch uuid,p_customer uuid,p_points integer)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; customer private.qa_pos_simulation_customers;
begin
  if p_branch<>'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then raise exception 'QA simulation branch only' using errcode='42501';end if;
  actor:=private.require_owner_tax_branch(p_branch);
  if p_points is null or p_points<=0 then raise exception 'Positive QA points required' using errcode='22023';end if;
  select * into customer from private.qa_pos_simulation_customers where customer_id=p_customer and branch_id=p_branch and actor_id=actor;
  if not found then raise exception 'QA test customer unavailable' using errcode='42501';end if;
  if not customer.identity_verified then raise exception 'QA_REDEMPTION_BLOCKED_UNVERIFIED_IDENTITY' using errcode='42501';end if;
  raise exception 'QA_REDEMPTION_DISABLED_IN_SIMULATION' using errcode='55000';
end$$;

create or replace function private.get_qa_pos_simulation_report(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid; rows jsonb; chart jsonb; commission jsonb; stock jsonb; loyalty jsonb; reversals jsonb;
begin
  if p_branch<>'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then raise exception 'QA simulation branch only' using errcode='42501';end if;
  actor:=private.require_owner_tax_branch(p_branch);
  select coalesce(jsonb_agg(jsonb_build_object('simulation_id',s.simulation_id,'reference',s.simulation_reference,
    'state',s.state,'version',s.version,'subtotal',s.subtotal,'discount',s.discount,'total',s.total,'snapshot',s.snapshot,
    'test_customer',case when c.customer_id is null then null else jsonb_build_object('customer_id',c.customer_id,
      'full_name',c.full_name,'test_lookup',c.test_lookup,'identity_verified',c.identity_verified,'redeem_allowed',false) end,
    'created_at',s.created_at,'updated_at',s.updated_at) order by s.created_at desc),'[]'::jsonb)
    into rows from private.qa_pos_simulation_sales s
    left join private.qa_pos_simulation_customer_links l on l.simulation_id=s.simulation_id
    left join private.qa_pos_simulation_customers c on c.customer_id=l.customer_id
    where s.branch_id=p_branch and s.actor_id=actor;
  select coalesce(jsonb_agg(jsonb_build_object('day',d.sale_day,'sales',d.amount) order by d.sale_day),'[]'::jsonb)
    into chart from (select (s.simulated_paid_at at time zone 'Africa/Cairo')::date sale_day,sum(s.total) amount
      from private.qa_pos_simulation_sales s where s.branch_id=p_branch and s.actor_id=actor and s.state='paid_simulated' group by 1)d;
  select coalesce(jsonb_agg(jsonb_build_object('worker_id',x.worker_id,'worker_name',x.worker_name_snapshot,
      'amount',x.amount,'service_count',x.service_count) order by x.worker_name_snapshot),'[]'::jsonb)
    into commission from (select c.worker_id,c.worker_name_snapshot,sum(c.amount) amount,
      count(distinct c.simulation_id||':'||c.line_id) service_count
      from private.qa_pos_simulation_commissions c join private.qa_pos_simulation_sales s using(simulation_id)
      where s.branch_id=p_branch and s.actor_id=actor and s.state='paid_simulated'
      group by c.worker_id,c.worker_name_snapshot)x;
  select coalesce(jsonb_agg(jsonb_build_object('item_id',b.item_id,'opening_units',b.initial_quantity,
      'sold_units',coalesce(q.sold,0),'returned_units',coalesce(q.returned,0),
      'current_simulated_units',b.initial_quantity-coalesce(q.sold,0)+coalesce(z.returned,0),
      'fixture_label',b.fixture_label) order by b.item_id),'[]'::jsonb)
    into stock from private.qa_pos_simulation_inventory_baselines b
    left join lateral(select -sum(i.quantity_delta) sold from private.qa_pos_simulation_inventory i
      join private.qa_pos_simulation_sales s using(simulation_id) where i.item_id=b.item_id and s.branch_id=p_branch
      and s.actor_id=actor and s.state='paid_simulated') q on true
    left join lateral(select sum(r.quantity_delta) returned from private.qa_pos_simulation_inventory_reversals r
      join private.qa_pos_simulation_sales s using(simulation_id) where r.item_id=b.item_id and s.branch_id=p_branch
      and s.actor_id=actor) z on true;
  select coalesce(jsonb_agg(jsonb_build_object('customer_id',x.customer_id,'full_name',x.full_name,
      'test_lookup',x.test_lookup,'identity_verified',x.identity_verified,'points_balance',x.points_balance,
      'redeem_allowed',x.identity_verified) order by x.full_name),'[]'::jsonb)
    into loyalty from (select c.customer_id,c.full_name,c.test_lookup,c.identity_verified,
      coalesce(sum(e.points_delta),0)::integer points_balance from private.qa_pos_simulation_customers c
      left join private.qa_pos_simulation_loyalty_events e using(customer_id)
      where c.branch_id=p_branch and c.actor_id=actor group by c.customer_id,c.full_name,c.test_lookup,c.identity_verified)x;
  select coalesce(jsonb_agg(jsonb_build_object('reference',s.simulation_reference,'state',s.state,
      'inventory_reversals',coalesce((select sum(r.quantity_delta) from private.qa_pos_simulation_inventory_reversals r where r.simulation_id=s.simulation_id),0),
      'commission_reversals',coalesce((select sum(c.amount) from private.qa_pos_simulation_commission_reversals c where c.simulation_id=s.simulation_id),0),
      'points_reversed',coalesce((select -sum(e.points_delta) from private.qa_pos_simulation_loyalty_events e where e.simulation_id=s.simulation_id and e.event_type='void_reversal'),0))
      order by s.updated_at desc),'[]'::jsonb) into reversals from private.qa_pos_simulation_sales s
    where s.branch_id=p_branch and s.actor_id=actor and s.state='void';
  return jsonb_build_object('qa_simulation_only',true,'real_sales_unchanged',true,'real_inventory_unchanged',true,
    'real_payments_unchanged',true,'sales',(select coalesce(sum(total),0) from private.qa_pos_simulation_sales where branch_id=p_branch and actor_id=actor and state='paid_simulated'),
    'discounts',(select coalesce(sum(discount),0) from private.qa_pos_simulation_sales where branch_id=p_branch and actor_id=actor and state='paid_simulated'),
    'count',(select count(*) from private.qa_pos_simulation_sales where branch_id=p_branch and actor_id=actor and state='paid_simulated'),
    'rows',rows,'chart',chart,'commissions',commission,'inventory',stock,'loyalty',loyalty,'reversals',reversals,
    'loyalty_test_rule','QA only: one point per 10 EGP paid; redemption blocked unless identity is verified');
end$$;

create or replace function public.get_qa_pos_simulation_report(p_branch uuid) returns jsonb
language sql stable security invoker set search_path=pg_catalog as $$select private.get_qa_pos_simulation_report(p_branch)$$;
create function public.create_qa_pos_simulation_customer(p_request uuid,p_branch uuid,p_full_name text,p_test_lookup text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.create_qa_pos_simulation_customer(p_request,p_branch,p_full_name,p_test_lookup)$$;
create function public.get_qa_pos_simulation_customers(p_branch uuid)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$select private.get_qa_pos_simulation_customers(p_branch)$$;
create function public.link_qa_pos_simulation_customer(p_request uuid,p_branch uuid,p_simulation uuid,p_customer uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.link_qa_pos_simulation_customer(p_request,p_branch,p_simulation,p_customer)$$;
create function public.void_qa_pos_simulation(p_request uuid,p_branch uuid,p_simulation uuid,p_expected_version integer)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.void_qa_pos_simulation(p_request,p_branch,p_simulation,p_expected_version)$$;
create function public.attempt_qa_pos_simulation_redemption(p_branch uuid,p_customer uuid,p_points integer)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.attempt_qa_pos_simulation_redemption(p_branch,p_customer,p_points)$$;

revoke all on function private.create_qa_pos_simulation_customer(uuid,uuid,text,text),private.get_qa_pos_simulation_customers(uuid),
  private.link_qa_pos_simulation_customer(uuid,uuid,uuid,uuid),private.void_qa_pos_simulation(uuid,uuid,uuid,integer),
  private.attempt_qa_pos_simulation_redemption(uuid,uuid,integer),private.get_qa_pos_simulation_report(uuid),
  public.create_qa_pos_simulation_customer(uuid,uuid,text,text),public.get_qa_pos_simulation_customers(uuid),
  public.link_qa_pos_simulation_customer(uuid,uuid,uuid,uuid),public.void_qa_pos_simulation(uuid,uuid,uuid,integer),
  public.attempt_qa_pos_simulation_redemption(uuid,uuid,integer),public.get_qa_pos_simulation_report(uuid)
  from public,anon,authenticated,service_role;
grant execute on function private.create_qa_pos_simulation_customer(uuid,uuid,text,text),private.get_qa_pos_simulation_customers(uuid),
  private.link_qa_pos_simulation_customer(uuid,uuid,uuid,uuid),private.void_qa_pos_simulation(uuid,uuid,uuid,integer),
  private.attempt_qa_pos_simulation_redemption(uuid,uuid,integer),private.get_qa_pos_simulation_report(uuid),
  public.create_qa_pos_simulation_customer(uuid,uuid,text,text),public.get_qa_pos_simulation_customers(uuid),
  public.link_qa_pos_simulation_customer(uuid,uuid,uuid,uuid),public.void_qa_pos_simulation(uuid,uuid,uuid,integer),
  public.attempt_qa_pos_simulation_redemption(uuid,uuid,integer),public.get_qa_pos_simulation_report(uuid) to authenticated;
notify pgrst,'reload schema';
commit;
