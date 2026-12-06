begin;

-- Consolidated periodic documents retain source invoice and ledger lineage.
do $$declare d text; old_marker text; new_marker text;begin
 d:=pg_get_functiondef('private.create_fleet_billing_statement(uuid,uuid,date,date,text)'::regprocedure);
 d:=replace(d,'if a.payment_method<>''credit'' then raise exception ''Only approved credit contracts have receivable statements'' using errcode=''55000''; end if;',
  'if a.payment_method not in(''credit'',''bank_transfer'') then raise exception ''Only approved credit or bank-transfer contracts have grouped billing statements'' using errcode=''55000''; end if;');
 old_marker:=$m$from private.fleet_receivable_events where activation_id=p_activation group by invoice_id,party_id,activation_id,branch_id
 )$m$;
 new_marker:=$m$from private.fleet_receivable_events where activation_id=p_activation group by invoice_id,party_id,activation_id,branch_id
  union all
  select i.invoice_id,i.fleet_party_id,i.fleet_contract_activation_id,i.branch_id,i.issued_at,null::date,
   case when exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id and e.event_type='sale')
      then 0 else private.cashier_invoice_payable(i.invoice_id) end,
   private.cashier_invoice_payable(i.invoice_id),
   coalesce((select sum(case when e.event_type='sale' then e.amount else -e.amount end) from public.business_payment_events e where e.invoice_id=i.invoice_id),0)
  from public.business_invoices i where i.fleet_contract_activation_id=p_activation and i.fleet_terms_snapshot->>'payment_method'='bank_transfer'
 )$m$;
 if position(old_marker in d)=0 then raise exception 'Grouped statement source query changed; refusing to lose bank-transfer lineage'; end if;
 d:=replace(d,old_marker,new_marker);
 old_marker:=$m$'issued_at',x.issued_at,'due_on',x.due_on,'billed_amount',x.charged,'settled_as_of_statement',x.settled,$m$;
 new_marker:=$m$'issued_at',x.issued_at,'due_on',x.due_on,'billed_amount',x.charged,'settled_as_of_statement',x.settled,
   'source_transactions',(select coalesce(jsonb_agg(jsonb_build_object('event_id',ev.event_id,'request_id',ev.request_id,
      'event_type',ev.event_type,'amount',ev.amount,'due_on',ev.due_on,'created_at',ev.created_at,
      'method',ev.payload->>'method') order by ev.created_at,ev.event_id),'[]'::jsonb)
      from private.fleet_receivable_events ev where ev.invoice_id=x.invoice_id and ev.created_at<=clock_timestamp()),
   'source_payment_events',(select coalesce(jsonb_agg(jsonb_build_object('payment_id',e.payment_id,'event_type',e.event_type,
       'method',e.method,'amount',e.amount,'created_at',e.created_at) order by e.created_at,e.payment_id),'[]'::jsonb)
      from public.business_payment_events e where e.invoice_id=x.invoice_id and e.created_at<=clock_timestamp()),$m$;
 if position(old_marker in d)=0 then raise exception 'Statement snapshot changed; refusing to lose receivable lineage'; end if;
 execute replace(d,old_marker,new_marker);
 d:=pg_get_functiondef('private.fleet_receivable_ai_summary(uuid,date,date)'::regprocedure);
 old_marker:=$m$'open_contract_receivables_egp',open_value,'overdue_contract_receivables_egp',overdue_value,$m$;
 new_marker:=$m$'open_contract_receivables_egp',open_value+(select coalesce(sum(private.cashier_invoice_payable(i.invoice_id)),0)
    from public.business_invoices i where i.branch_id=p_branch and i.status='active'
      and i.fleet_terms_snapshot->>'payment_method'='bank_transfer' and i.issued_at>=lo and i.issued_at<hi
      and not exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id and e.event_type='sale')),
  'unpaid_transfer_invoice_count',(select count(*) from public.business_invoices i where i.branch_id=p_branch and i.status='active'
      and i.fleet_terms_snapshot->>'payment_method'='bank_transfer' and i.issued_at>=lo and i.issued_at<hi
      and not exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id and e.event_type='sale')),
  'unpaid_transfer_invoice_amount_egp',(select coalesce(sum(private.cashier_invoice_payable(i.invoice_id)),0)
      from public.business_invoices i where i.branch_id=p_branch and i.status='active'
      and i.fleet_terms_snapshot->>'payment_method'='bank_transfer' and i.issued_at>=lo and i.issued_at<hi
      and not exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id and e.event_type='sale')),
  'overdue_contract_receivables_egp',overdue_value,$m$;
 if position(old_marker in d)=0 then raise exception 'Fleet AI result contract changed; refusing to omit unpaid transfers'; end if;
 execute replace(d,old_marker,new_marker);
end$$;

create function private.valid_fleet_overdue_schedule(p_days integer[])
returns boolean language sql immutable set search_path=pg_catalog as $$
 select coalesce(cardinality(p_days) between 1 and 6,false)
  and not exists(select 1 from unnest(p_days) x where x<1 or x>365)
  and cardinality(p_days)=(select count(distinct x) from unnest(p_days) x)
$$;
revoke all on function private.valid_fleet_overdue_schedule(integer[]) from public,anon,authenticated,service_role;

create table private.fleet_receivable_alert_policies(
 branch_id uuid primary key references public.business_branches(branch_id),
 enabled boolean not null default true,
 due_soon_days integer not null default 3 check(due_soon_days between 0 and 30),
 overdue_days integer[] not null default array[1,7,30]::integer[] check(private.valid_fleet_overdue_schedule(overdue_days)),
 credit_utilization_percent integer not null default 90 check(credit_utilization_percent between 50 and 100),
 updated_by uuid not null references auth.users(id),
 updated_at timestamptz not null default clock_timestamp()
);
alter table private.fleet_receivable_alert_policies enable row level security;
revoke all on private.fleet_receivable_alert_policies from public,anon,authenticated,service_role;
create table private.fleet_receivable_alert_outbox(
 alert_id uuid primary key default gen_random_uuid(),
 branch_id uuid not null references public.business_branches(branch_id),
 alert_key text not null unique,
 category text not null check(category in('due_soon','overdue','credit_limit','transfer_review_pending')),
 invoice_id text references public.business_invoices(invoice_id),
 activation_id uuid references private.fleet_contract_activations(activation_id),
 details jsonb not null check(jsonb_typeof(details)='object'),
 recipient_scope text not null default 'owner_finance' check(recipient_scope='owner_finance'),
 prepared_channels text[] not null default array['in_app','email','sms']::text[],
 delivery_state text not null default 'prepared' check(delivery_state='prepared'),
 external_dispatch_enabled boolean not null default false check(external_dispatch_enabled=false),
 prepared_at timestamptz not null default clock_timestamp()
);
create index fleet_receivable_alert_branch_prepared on private.fleet_receivable_alert_outbox(branch_id,prepared_at desc);
alter table private.fleet_receivable_alert_outbox enable row level security;
revoke all on private.fleet_receivable_alert_outbox from public,anon,authenticated,service_role;

create function private.get_fleet_receivable_alerts(p_branch uuid default null,p_limit integer default 100)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare policies jsonb; alerts jsonb;
begin
 if p_limit is null or p_limit not between 1 and 250 then raise exception 'Bounded fleet alert list required' using errcode='22023'; end if;
 if p_branch is not null and not coalesce(private.can_manage_finance_branch(p_branch,false),false) then raise exception 'Branch finance access required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('branch_id',b.branch_id,'name_en',b.name_en,'name_ar',b.name_ar,
   'enabled',coalesce(p.enabled,true),'due_soon_days',coalesce(p.due_soon_days,3),'overdue_days',coalesce(to_jsonb(p.overdue_days),'[1,7,30]'::jsonb),
   'credit_utilization_percent',coalesce(p.credit_utilization_percent,90),'can_manage',private.can_manage_finance_branch(b.branch_id,true)) order by b.name_en),'[]'::jsonb)
 into policies from public.business_branches b left join private.fleet_receivable_alert_policies p using(branch_id)
 where b.is_active and private.can_manage_finance_branch(b.branch_id,false) and (p_branch is null or b.branch_id=p_branch);
 select coalesce(jsonb_agg(jsonb_build_object('alert_id',a.alert_id,'branch_id',a.branch_id,'alert_key',a.alert_key,
  'category',a.category,'invoice_id',a.invoice_id,'activation_id',a.activation_id,'details',a.details,
  'recipient_scope',a.recipient_scope,'prepared_channels',a.prepared_channels,'delivery_state',a.delivery_state,
  'external_dispatch_enabled',false,'prepared_at',a.prepared_at) order by a.prepared_at desc),'[]'::jsonb)
 into alerts from(select * from private.fleet_receivable_alert_outbox a where private.can_manage_finance_branch(a.branch_id,false)
   and (p_branch is null or a.branch_id=p_branch) order by a.prepared_at desc limit p_limit)a;
 return jsonb_build_object('policies',policies,'alerts',alerts,'read_only',true,'external_notifications_sent',false);
end $$;
revoke all on function private.get_fleet_receivable_alerts(uuid,integer) from public,anon,authenticated,service_role;
create function public.get_fleet_receivable_alerts(p_branch uuid default null,p_limit integer default 100)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$select private.get_fleet_receivable_alerts($1,$2)$$;
revoke all on function public.get_fleet_receivable_alerts(uuid,integer) from public,anon;
grant execute on function private.get_fleet_receivable_alerts(uuid,integer),public.get_fleet_receivable_alerts(uuid,integer) to authenticated;

create function private.update_fleet_receivable_alert_policy(p_branch uuid,p_enabled boolean,p_due_soon_days integer,p_overdue_days integer[],p_credit_percent integer)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); result_value jsonb;
begin
 if actor is null or p_branch is null or p_enabled is null or p_due_soon_days not between 0 and 30
  or not private.valid_fleet_overdue_schedule(p_overdue_days) or p_credit_percent not between 50 and 100
  or not coalesce(private.can_manage_finance_branch(p_branch,true),false) then
  raise exception 'Authorized branch alert policy and bounded thresholds required' using errcode='42501'; end if;
 insert into private.fleet_receivable_alert_policies(branch_id,enabled,due_soon_days,overdue_days,credit_utilization_percent,updated_by,updated_at)
 values(p_branch,p_enabled,p_due_soon_days,p_overdue_days,p_credit_percent,actor,clock_timestamp())
 on conflict(branch_id) do update set enabled=excluded.enabled,due_soon_days=excluded.due_soon_days,
  overdue_days=excluded.overdue_days,credit_utilization_percent=excluded.credit_utilization_percent,
  updated_by=excluded.updated_by,updated_at=excluded.updated_at;
 result_value:=jsonb_build_object('branch_id',p_branch,'enabled',p_enabled,'due_soon_days',p_due_soon_days,
  'overdue_days',p_overdue_days,'credit_utilization_percent',p_credit_percent,'external_dispatch_enabled',false);
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
 values(actor::text,actor,'fleet_receivable_alert_policy_updated','fleet_receivable_alert_policies',p_branch::text,p_branch,result_value);
 return result_value;
end $$;
revoke all on function private.update_fleet_receivable_alert_policy(uuid,boolean,integer,integer[],integer) from public,anon,authenticated,service_role;
create function public.update_fleet_receivable_alert_policy(p_branch uuid,p_enabled boolean,p_due_soon_days integer,p_overdue_days integer[],p_credit_percent integer)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.update_fleet_receivable_alert_policy($1,$2,$3,$4,$5)$$;
revoke all on function public.update_fleet_receivable_alert_policy(uuid,boolean,integer,integer[],integer) from public,anon;
grant execute on function private.update_fleet_receivable_alert_policy(uuid,boolean,integer,integer[],integer),public.update_fleet_receivable_alert_policy(uuid,boolean,integer,integer[],integer) to authenticated;

create function private.prepare_fleet_receivable_alerts(p_branch uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare policy private.fleet_receivable_alert_policies; today date; inserted_count integer:=0; rows_added integer; total_pending integer;
begin
 if p_branch is null or not coalesce(private.can_manage_finance_branch(p_branch,true),false) then raise exception 'Branch finance write permission required' using errcode='42501'; end if;
 select * into policy from private.fleet_receivable_alert_policies where branch_id=p_branch;
 if not found then policy.branch_id:=p_branch;policy.enabled:=true;policy.due_soon_days:=3;policy.overdue_days:=array[1,7,30];policy.credit_utilization_percent:=90; end if;
 today:=private.fleet_current_business_day(p_branch);
 if policy.enabled then
  with balances as (
   select e.invoice_id,e.party_id,e.activation_id,e.branch_id,min(e.due_on) due_on,
    sum(case when e.event_type='credit_charge' then e.amount else -e.amount end) balance,
    sum(case when e.event_type='credit_charge' then e.amount else 0 end) billed
   from private.fleet_receivable_events e where e.branch_id=p_branch group by e.invoice_id,e.party_id,e.activation_id,e.branch_id
  ), candidates as (
   select 'due_soon'::text category,b.invoice_id,b.activation_id,
    'due:'||b.invoice_id||':'||b.due_on||':'||policy.due_soon_days alert_key,
    jsonb_build_object('invoice_id',b.invoice_id,'party_id',b.party_id,'amount_due',b.balance,'due_on',b.due_on,'days_until_due',b.due_on-today,'currency','EGP') details
   from balances b where b.balance>0 and policy.due_soon_days>0 and b.due_on>=today and b.due_on<=today+policy.due_soon_days
   union all
   select 'overdue',b.invoice_id,b.activation_id,
    'overdue:'||b.invoice_id||':'||(today-b.due_on),
    jsonb_build_object('invoice_id',b.invoice_id,'party_id',b.party_id,'amount_overdue',b.balance,'due_on',b.due_on,'days_overdue',today-b.due_on,'currency','EGP')
   from balances b where b.balance>0 and today>b.due_on and (today-b.due_on)=any(policy.overdue_days)
   union all
   select 'transfer_review_pending',f.invoice_id,i.fleet_contract_activation_id,
    'transfer-review:'||f.request_id,
    jsonb_build_object('invoice_id',f.invoice_id,'request_id',f.request_id,'amount',f.amount,'state','pending','paid',false)
   from private.fleet_bank_transfer_proofs f join public.business_invoices i using(invoice_id)
    where f.branch_id=p_branch and f.state='pending'
   union all
   select 'credit_limit',null::text,a.activation_id,
    'credit-limit:'||a.activation_id||':'||today||':'||policy.credit_utilization_percent,
    jsonb_build_object('activation_id',a.activation_id,'party_id',a.party_id,'limit_egp',a.credit_limit_egp,
      'used_egp',u.used_amount,'utilization_percent',round(100*u.used_amount/nullif(a.credit_limit_egp,0),2),'currency','EGP')
   from private.fleet_contract_activations a cross join lateral(
     select coalesce(sum(case when e.event_type='credit_charge' then e.amount else -e.amount end),0) used_amount
     from private.fleet_receivable_events e where e.activation_id=a.activation_id and e.branch_id=p_branch)u
   where a.branch_id=p_branch and a.payment_method='credit' and a.effective_from<=today and (a.effective_to is null or a.effective_to>=today)
    and a.credit_limit_egp>0 and 100*u.used_amount/a.credit_limit_egp>=policy.credit_utilization_percent
  ), inserted as (
   insert into private.fleet_receivable_alert_outbox(branch_id,alert_key,category,invoice_id,activation_id,details)
   select p_branch,alert_key,category,invoice_id,activation_id,details from candidates
   on conflict(alert_key) do nothing returning 1
  ) select count(*) into inserted_count from inserted;
 end if;
 select count(*) into total_pending from private.fleet_receivable_alert_outbox where branch_id=p_branch and delivery_state='prepared';
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
 values(auth.uid()::text,auth.uid(),'fleet_receivable_alerts_prepared','fleet_receivable_alert_outbox',p_branch::text,p_branch,
  jsonb_build_object('new_alerts',inserted_count,'prepared_total',total_pending,'external_dispatch_enabled',false));
 return jsonb_build_object('branch_id',p_branch,'new_alerts',inserted_count,'prepared_total',total_pending,
  'external_notifications_sent',false,'external_dispatch_enabled',false,'as_of_business_day',today);
end $$;
revoke all on function private.prepare_fleet_receivable_alerts(uuid) from public,anon,authenticated,service_role;
create function public.prepare_fleet_receivable_alerts(p_branch uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.prepare_fleet_receivable_alerts($1)$$;
revoke all on function public.prepare_fleet_receivable_alerts(uuid) from public,anon;
grant execute on function private.prepare_fleet_receivable_alerts(uuid),public.prepare_fleet_receivable_alerts(uuid) to authenticated;

notify pgrst,'reload schema';
commit;
