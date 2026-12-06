begin;

-- Contract credit is a separate, append-only receivables ledger.  Cashier
-- instalments cannot settle a credit invoice unless a dedicated settlement
-- command creates an exact same-transaction authorization proof.
create table private.fleet_receivable_events(
 event_id uuid primary key default gen_random_uuid(),
 request_id uuid not null unique,
 invoice_id text not null references public.business_invoices(invoice_id),
 party_id uuid not null references private.fleet_parties(party_id),
 activation_id uuid not null references private.fleet_contract_activations(activation_id),
 branch_id uuid not null references public.business_branches(branch_id),
 actor_id uuid not null references auth.users(id),
 event_type text not null check(event_type in('credit_charge','settlement','credit_note')),
 amount numeric(14,2) not null check(amount>0 and round(amount,2)=amount),
 due_on date,
 payload jsonb not null check(jsonb_typeof(payload)='object'),
 result jsonb not null check(jsonb_typeof(result)='object'),
 creator_xid bigint not null,
 created_at timestamptz not null default clock_timestamp(),
 check((event_type='credit_charge' and due_on is not null) or (event_type<>'credit_charge' and due_on is null))
);
create index fleet_receivable_account_date on private.fleet_receivable_events(party_id,branch_id,activation_id,created_at desc);
create index fleet_receivable_invoice_date on private.fleet_receivable_events(invoice_id,created_at);
create table private.fleet_receivable_settlement_authorizations(
 request_id uuid primary key,
 invoice_id text not null references public.business_invoices(invoice_id),
 branch_id uuid not null references public.business_branches(branch_id),
 actor_id uuid not null references auth.users(id),
 method text not null check(method in('cash','card_terminal')),
 amount numeric(14,2) not null check(amount>0 and round(amount,2)=amount),
 payload jsonb not null check(jsonb_typeof(payload)='object'),
 state text not null check(state in('pending','consumed')),
 result jsonb,
 creator_xid bigint not null,
 created_at timestamptz not null default clock_timestamp(),
 check((state='pending' and result is null) or (state='consumed' and jsonb_typeof(result)='object'))
);
create table private.fleet_billing_statement_commands(
 request_id uuid primary key,
 actor_id uuid not null references auth.users(id),
 activation_id uuid not null references private.fleet_contract_activations(activation_id),
 branch_id uuid not null references public.business_branches(branch_id),
 period_from date not null,
 period_to date not null,
 payload jsonb not null,
 result jsonb not null,
 creator_xid bigint not null,
 created_at timestamptz not null default clock_timestamp(),
 check(period_to>=period_from and period_to-period_from<=366)
);
create table private.fleet_billing_statement_items(
 statement_id uuid not null,
 invoice_id text not null references public.business_invoices(invoice_id),
 snapshot jsonb not null check(jsonb_typeof(snapshot)='object'),
 primary key(statement_id,invoice_id),
 foreign key(statement_id) references private.fleet_billing_statement_commands(request_id)
);
do $$declare t text;begin
 foreach t in array array['fleet_receivable_events','fleet_billing_statement_commands','fleet_billing_statement_items'] loop
  execute format('alter table private.%I enable row level security',t);
  execute format('revoke all on private.%I from public,anon,authenticated,service_role',t);
  execute format('create trigger immutable_fleet_ledger before update or delete on private.%I for each row execute function private.immutable_loyalty_policy()',t);
 end loop;
end$$;
alter table private.fleet_receivable_settlement_authorizations enable row level security;
revoke all on private.fleet_receivable_settlement_authorizations from public,anon,authenticated,service_role;
create function private.guard_fleet_settlement_authorization_update()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$begin
 if tg_op<>'UPDATE' or old.state<>'pending' or new.state<>'consumed' or old.request_id<>new.request_id
   or old.invoice_id<>new.invoice_id or old.branch_id<>new.branch_id or old.actor_id<>new.actor_id
   or old.method<>new.method or old.amount<>new.amount or old.payload<>new.payload
   or old.creator_xid<>txid_current() or new.creator_xid<>old.creator_xid
   or new.result is null then raise exception 'Fleet settlement authorization is immutable' using errcode='55000'; end if;
 return new;
end $$;
revoke all on function private.guard_fleet_settlement_authorization_update() from public,anon,authenticated,service_role;
create trigger guard_fleet_settlement_authorization_update before update or delete
 on private.fleet_receivable_settlement_authorizations for each row execute function private.guard_fleet_settlement_authorization_update();

create function private.fleet_receivable_balance(p_invoice text,p_as_of timestamptz default null)
returns numeric language sql stable security definer set search_path=pg_catalog as $$
 select coalesce(sum(case when event_type='credit_charge' then amount else -amount end),0)
 from private.fleet_receivable_events where invoice_id=p_invoice and (p_as_of is null or created_at<=p_as_of)
$$;
revoke all on function private.fleet_receivable_balance(text,timestamptz) from public,anon,authenticated,service_role;

create function private.create_fleet_receivable_for_credit_invoice()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; terms jsonb; amount_value numeric; limit_value numeric; due_days_value integer;
 used_value numeric; service_day date; result_value jsonb; req uuid;
begin
 if new.fleet_party_id is null then return new; end if;
 select * into p from private.cashier_invoice_postings where invoice_id=new.invoice_id;
 if not found or p.creator_xid<>txid_current() or p.actor_id is distinct from auth.uid()
   or p.branch_id<>new.branch_id then raise exception 'Current authorized company invoice proof required' using errcode='42501'; end if;
 terms:=p.quote->'fleet_contract_snapshot';
 if terms is null or (terms->>'party_id')::uuid is distinct from new.fleet_party_id
   or (terms->>'activation_id')::uuid is distinct from new.fleet_contract_activation_id then
   raise exception 'Company terms snapshot does not match the invoice' using errcode='55000'; end if;
 if terms->>'payment_method'<>'credit' then
   if new.payment_method='credit' then raise exception 'Credit billing does not match approved contract terms' using errcode='55000'; end if;
   return new;
 end if;
 if new.payment_method<>'credit' then raise exception 'Credit contract invoice must retain its approved terms' using errcode='55000'; end if;
 due_days_value:=nullif(terms->>'due_days','')::integer;
 limit_value:=nullif(terms->>'credit_limit_egp','')::numeric;
 if due_days_value not between 1 and 365 or limit_value is null or limit_value<=0 then
   raise exception 'Approved company credit terms are incomplete' using errcode='55000'; end if;
 req:=p.request_id;
 service_day:=private.fleet_current_business_day(new.branch_id);
 amount_value:=private.cashier_invoice_payable(new.invoice_id);
 if amount_value<=0 then raise exception 'Positive company invoice amount required' using errcode='55000'; end if;
 perform pg_advisory_xact_lock(hashtextextended('fleet-credit-limit:'||new.fleet_contract_activation_id,0));
 select coalesce(sum(case when e.event_type='credit_charge' then e.amount else -e.amount end),0)
 into used_value from private.fleet_receivable_events e
 where e.activation_id=new.fleet_contract_activation_id and e.branch_id=new.branch_id;
 if used_value+amount_value>limit_value then
   raise exception 'Company credit limit would be exceeded' using errcode='23514'; end if;
 result_value:=jsonb_build_object('invoice_id',new.invoice_id,'party_id',new.fleet_party_id,
   'activation_id',new.fleet_contract_activation_id,'branch_id',new.branch_id,
   'charged',amount_value,'balance',used_value+amount_value,'credit_limit',limit_value,
   'due_on',service_day+due_days_value,'currency','EGP');
 insert into private.fleet_receivable_events(request_id,invoice_id,party_id,activation_id,branch_id,actor_id,event_type,
   amount,due_on,payload,result,creator_xid)
 values(req,new.invoice_id,new.fleet_party_id,new.fleet_contract_activation_id,new.branch_id,auth.uid(),'credit_charge',
   amount_value,service_day+due_days_value,jsonb_build_object('terms',terms-'credit_limit_egp','invoice_total',new.total),result_value,txid_current());
 return new;
end $$;
revoke all on function private.create_fleet_receivable_for_credit_invoice() from public,anon,authenticated,service_role;
create trigger create_fleet_receivable_after_invoice
after insert on public.business_invoices for each row execute function private.create_fleet_receivable_for_credit_invoice();

create function private.guard_credit_invoice_installment()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare i public.business_invoices; authorization private.fleet_receivable_settlement_authorizations;
begin
 select * into i from public.business_invoices where invoice_id=new.invoice_id;
 if coalesce(i.fleet_terms_snapshot->>'payment_method','')<>'credit' then return new; end if;
 select * into authorization from private.fleet_receivable_settlement_authorizations
 where request_id=new.request_id and invoice_id=new.invoice_id and branch_id=new.branch_id
   and actor_id=new.actor_id and method=new.method and amount=new.amount and state='pending'
   and creator_xid=txid_current() for update;
 if not found then raise exception 'Credit-term invoices require the audited receivable settlement path' using errcode='42501'; end if;
 return new;
end $$;
revoke all on function private.guard_credit_invoice_installment() from public,anon,authenticated,service_role;
create trigger guard_fleet_credit_invoice_installment
before insert on private.cashier_invoice_payment_parts for each row execute function private.guard_credit_invoice_installment();

create function private.record_fleet_receivable_settlement(
 p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,p_cash_tendered numeric,
 p_terminal text,p_reference text,p_verified boolean,p_language text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare i public.business_invoices; actor uuid; auth_row private.fleet_receivable_settlement_authorizations;
 prior private.fleet_receivable_events; current_balance numeric; existing_payload jsonb; tender_result jsonb; result_value jsonb;
begin
 if p_request is null or p_shift is null or p_invoice is null or p_method not in('cash','card_terminal')
   or p_amount is null or p_amount<=0 or p_amount::text in('NaN','Infinity','-Infinity') or round(p_amount,2)<>p_amount then
   raise exception 'Valid company receivable settlement required' using errcode='22023'; end if;
 select * into i from public.business_invoices where invoice_id=p_invoice for update;
 if not found or i.fleet_party_id is null or i.fleet_terms_snapshot->>'payment_method'<>'credit'
   or i.status<>'active' then raise exception 'Active company credit invoice required' using errcode='42501'; end if;
 actor:=private.cashier_cart_actor(i.branch_id);
 existing_payload:=jsonb_build_object('shift',p_shift,'invoice',p_invoice,'method',p_method,'amount',p_amount,
   'cash_tendered',coalesce(p_cash_tendered,0),'terminal',p_terminal,'reference',p_reference,
   'verified',coalesce(p_verified,false),'language',p_language);
 perform pg_advisory_xact_lock(hashtextextended('cashier-installment-invoice:'||p_invoice,0));
 select * into prior from private.fleet_receivable_events where request_id=p_request;
 if found then
   if prior.actor_id<>actor or prior.invoice_id<>p_invoice or prior.event_type<>'settlement' or prior.payload<>existing_payload then
     raise exception 'Receivable request was already used with different details' using errcode='22023'; end if;
   return prior.result||jsonb_build_object('idempotent_replay',true);
 end if;
 current_balance:=private.fleet_receivable_balance(p_invoice);
 if current_balance<=0 or p_amount>current_balance then raise exception 'Settlement exceeds current company balance' using errcode='22023'; end if;
 insert into private.fleet_receivable_settlement_authorizations(request_id,invoice_id,branch_id,actor_id,method,amount,payload,state,creator_xid)
 values(p_request,p_invoice,i.branch_id,actor,p_method,p_amount,existing_payload,'pending',txid_current());
 tender_result:=private.record_cashier_installment(p_request,p_shift,p_invoice,p_method,p_amount,p_cash_tendered,p_terminal,p_reference,p_verified,p_language);
 result_value:=jsonb_build_object('kind','fleet_receivable_settlement_v1','request_id',p_request,'invoice_id',p_invoice,
  'party_id',i.fleet_party_id,'branch_id',i.branch_id,'amount',p_amount,'previous_balance',current_balance,
  'remaining_balance',current_balance-p_amount,'payment',tender_result,'payment_gateway_invoked',false);
 insert into private.fleet_receivable_events(request_id,invoice_id,party_id,activation_id,branch_id,actor_id,event_type,
  amount,payload,result,creator_xid)
 values(p_request,p_invoice,i.fleet_party_id,i.fleet_contract_activation_id,i.branch_id,actor,'settlement',p_amount,
  existing_payload,result_value,txid_current());
 update private.fleet_receivable_settlement_authorizations set state='consumed',result=result_value
 where request_id=p_request and creator_xid=txid_current() and state='pending';
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
 values(actor::text,actor,'fleet_receivable_settled','fleet_receivable_events',p_request::text,i.branch_id,
   jsonb_build_object('invoice_id',p_invoice,'amount',p_amount,'remaining',current_balance-p_amount,'method',p_method));
 return result_value||jsonb_build_object('idempotent_replay',false);
end $$;
revoke all on function private.record_fleet_receivable_settlement(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text) from public,anon,authenticated,service_role;
create function public.record_fleet_receivable_settlement(
 p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,p_cash_tendered numeric default 0,
 p_terminal text default null,p_reference text default null,p_verified boolean default false,p_language text default null
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.record_fleet_receivable_settlement($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
$$;
revoke all on function public.record_fleet_receivable_settlement(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text) from public,anon;
grant execute on function private.record_fleet_receivable_settlement(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text) to authenticated;
grant execute on function public.record_fleet_receivable_settlement(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text) to authenticated;

create function private.list_fleet_receivables(p_branch uuid default null,p_party uuid default null,p_status text default null,p_limit integer default 100)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare items jsonb; today_value date;begin
 perform private.fleet_contract_owner();
 if p_limit is null or p_limit not between 1 and 250 or (p_status is not null and p_status not in('open','partially_settled','settled','overdue')) then
   raise exception 'Bounded receivables filter required' using errcode='22023'; end if;
 if p_branch is not null and not exists(select 1 from public.business_branches where branch_id=p_branch) then
   raise exception 'Branch unavailable' using errcode='42501'; end if;
 today_value:=case when p_branch is null then current_date else private.fleet_current_business_day(p_branch) end;
 with charges as (
   select e.invoice_id,e.party_id,e.activation_id,e.branch_id,min(e.created_at) issued_at,
    min(e.due_on) due_on,sum(case when e.event_type='credit_charge' then e.amount else -e.amount end) balance,
    sum(case when e.event_type='settlement' then e.amount else 0 end) settled,
    sum(case when e.event_type='credit_charge' then e.amount else 0 end) charged
   from private.fleet_receivable_events e where p_branch is null or e.branch_id=p_branch group by e.invoice_id,e.party_id,e.activation_id,e.branch_id
 )
 select coalesce(jsonb_agg(row_value order by (row_value->>'issued_at')::timestamptz desc,row_value->>'invoice_id'),'[]'::jsonb)
 into items from (
  select jsonb_build_object('invoice_id',i.invoice_id,'invoice_number',coalesce(i.display_number,i.invoice_id),
   'party_id',c.party_id,'company_name',coalesce(p.terms->>'trading_name',p.terms->>'legal_name'),
   'activation_id',c.activation_id,'branch_id',c.branch_id,'branch_name',b.name_en,
   'vehicle_id',i.fleet_vehicle_id,'vehicle_plate',i.fleet_terms_snapshot#>>'{vehicle,plate_number}',
   'billing_cycle',a.billing_cycle,'billing_interval_days',a.billing_interval_days,'due_days',a.due_days,
   'issued_at',c.issued_at,'due_on',c.due_on,'billed_amount',c.charged,'settled_amount',c.settled,
   'balance',c.balance,'status',case when c.balance<=0 then 'settled' when c.due_on<today_value then 'overdue' when c.settled>0 then 'partially_settled' else 'open' end,
   'credit_limit_egp',a.credit_limit_egp,
   'credit_used_egp',(select coalesce(sum(case when e.event_type='credit_charge' then e.amount else -e.amount end),0) from private.fleet_receivable_events e where e.activation_id=c.activation_id),
   'credit_available_egp',greatest(a.credit_limit_egp-(select coalesce(sum(case when e.event_type='credit_charge' then e.amount else -e.amount end),0) from private.fleet_receivable_events e where e.activation_id=c.activation_id),0),
   'currency','EGP') row_value,
   case when c.balance<=0 then 'settled' when c.due_on<today_value then 'overdue' when c.settled>0 then 'partially_settled' else 'open' end state
  from charges c join public.business_invoices i on i.invoice_id=c.invoice_id
   join private.fleet_parties p on p.party_id=c.party_id
   join private.fleet_contract_activations a on a.activation_id=c.activation_id
   join public.business_branches b on b.branch_id=c.branch_id
  where (p_party is null or c.party_id=p_party) and (c.balance>0 or c.settled>0)
  order by c.issued_at desc,c.invoice_id limit p_limit
 ) x where p_status is null or state=p_status;
 return jsonb_build_object('items',items,'count',jsonb_array_length(items),'read_only',true,
   'branch_filter',p_branch,'party_filter',p_party,'generated_at',clock_timestamp());
end $$;
revoke all on function private.list_fleet_receivables(uuid,uuid,text,integer) from public,anon,authenticated,service_role;
create function public.list_fleet_receivables(p_branch uuid default null,p_party uuid default null,p_status text default null,p_limit integer default 100)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.list_fleet_receivables($1,$2,$3,$4)
$$;
revoke all on function public.list_fleet_receivables(uuid,uuid,text,integer) from public,anon;
grant execute on function private.list_fleet_receivables(uuid,uuid,text,integer) to authenticated;
grant execute on function public.list_fleet_receivables(uuid,uuid,text,integer) to authenticated;

create function private.create_fleet_billing_statement(p_request uuid,p_activation uuid,p_from date,p_to date,p_reason text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; a private.fleet_contract_activations; prior private.fleet_billing_statement_commands;
 payload jsonb; snapshot_items jsonb; total_value numeric; count_value integer; period_days integer; batch_result jsonb; item jsonb;
begin
 actor:=private.fleet_contract_owner();
 if p_request is null or p_activation is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366
   or length(trim(coalesce(p_reason,''))) not between 10 and 500 then raise exception 'Valid bounded statement period and reason required' using errcode='22023'; end if;
 select * into a from private.fleet_contract_activations where activation_id=p_activation for share;
 if not found then raise exception 'Active company contract required' using errcode='42501'; end if;
 if a.payment_method<>'credit' then raise exception 'Only approved credit contracts have receivable statements' using errcode='55000'; end if;
 period_days:=case a.billing_cycle when 'weekly' then 7 when 'monthly' then null when 'custom_days' then a.billing_interval_days else null end;
 if a.billing_cycle='per_visit' then raise exception 'Per-visit terms do not support grouped statements' using errcode='55000'; end if;
 if a.billing_cycle='weekly' and (p_to-p_from<>6 or extract(isodow from p_from)<>1) then raise exception 'Weekly statement must be Monday through Sunday' using errcode='22023'; end if;
 if a.billing_cycle='monthly' and (date_trunc('month',p_from)::date<>p_from or (p_to+1)<>((date_trunc('month',p_from)+interval '1 month')::date)) then raise exception 'Monthly statement must cover one full calendar month' using errcode='22023'; end if;
 if a.billing_cycle='custom_days' and p_to-p_from+1<>period_days then raise exception 'Statement period must match the approved contract interval' using errcode='22023'; end if;
 payload:=jsonb_build_object('activation',p_activation,'from',p_from,'to',p_to,'reason',trim(p_reason));
 perform pg_advisory_xact_lock(hashtextextended('fleet-statement:'||p_request,0));
 select * into prior from private.fleet_billing_statement_commands where request_id=p_request;
 if found then if prior.actor_id<>actor or prior.payload<>payload then raise exception 'Statement request was already used with different details' using errcode='22023'; end if; return prior.result||jsonb_build_object('idempotent_replay',true); end if;
 with balances as (
  select invoice_id,party_id,activation_id,branch_id,min(created_at) issued_at,min(due_on) due_on,
   sum(case when event_type='credit_charge' then amount else -amount end) balance,
   sum(case when event_type='credit_charge' then amount else 0 end) charged,
   sum(case when event_type='settlement' then amount else 0 end) settled
  from private.fleet_receivable_events where activation_id=p_activation group by invoice_id,party_id,activation_id,branch_id
 )
 select coalesce(jsonb_agg(jsonb_build_object('invoice_id',i.invoice_id,'invoice_number',coalesce(i.display_number,i.invoice_id),
   'issued_at',x.issued_at,'due_on',x.due_on,'billed_amount',x.charged,'settled_as_of_statement',x.settled,
   'balance_as_of_statement',x.balance,'currency','EGP') order by x.issued_at,i.invoice_id),'[]'::jsonb),
   coalesce(sum(x.balance),0),count(*)::integer into snapshot_items,total_value,count_value
 from balances x join public.business_invoices i using(invoice_id)
 where x.charged>0 and (x.issued_at at time zone (select time_zone from public.business_branches where branch_id=a.branch_id))::date between p_from and p_to;
 if count_value=0 then raise exception 'No company credit invoices in this billing period' using errcode='55000'; end if;
 batch_result:=jsonb_build_object('kind','fleet_account_statement_v1','request_id',p_request,'party_id',a.party_id,
  'activation_id',a.activation_id,'branch_id',a.branch_id,'period_from',p_from,'period_to',p_to,
  'invoice_count',count_value,'total_outstanding',total_value,'currency','EGP','items',snapshot_items,
  'is_tax_invoice',false,'tax_invoice_created',false,'source_invoices_remain_authoritative',true,'reason',trim(p_reason));
 insert into private.fleet_billing_statement_commands(request_id,actor_id,activation_id,branch_id,period_from,period_to,payload,result,creator_xid)
 values(p_request,actor,a.activation_id,a.branch_id,p_from,p_to,payload,batch_result,txid_current());
 for item in select value from jsonb_array_elements(snapshot_items) loop
  insert into private.fleet_billing_statement_items(statement_id,invoice_id,snapshot)
  values(p_request,item->>'invoice_id',item);
 end loop;
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
 values(actor::text,actor,'fleet_billing_statement_created','fleet_billing_statement_commands',p_request::text,a.branch_id,batch_result||jsonb_build_object('reason',trim(p_reason)));
 return batch_result||jsonb_build_object('idempotent_replay',false);
end $$;
revoke all on function private.create_fleet_billing_statement(uuid,uuid,date,date,text) from public,anon,authenticated,service_role;
create function public.create_fleet_billing_statement(p_request uuid,p_activation uuid,p_from date,p_to date,p_reason text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.create_fleet_billing_statement($1,$2,$3,$4,$5)
$$;
revoke all on function public.create_fleet_billing_statement(uuid,uuid,date,date,text) from public,anon;
grant execute on function private.create_fleet_billing_statement(uuid,uuid,date,date,text) to authenticated;
grant execute on function public.create_fleet_billing_statement(uuid,uuid,date,date,text) to authenticated;

create function private.get_fleet_billing_statement(p_request uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare cmd private.fleet_billing_statement_commands; items jsonb;begin
 perform private.fleet_contract_owner();
 select * into cmd from private.fleet_billing_statement_commands where request_id=p_request;
 if not found then raise exception 'Company statement unavailable' using errcode='42501'; end if;
 select coalesce(jsonb_agg(snapshot order by snapshot->>'issued_at',invoice_id),'[]'::jsonb) into items
 from private.fleet_billing_statement_items where statement_id=p_request;
 return cmd.result||jsonb_build_object('items',items,'read_only',true,'created_at',cmd.created_at);
end $$;
revoke all on function private.get_fleet_billing_statement(uuid) from public,anon,authenticated,service_role;
create function public.get_fleet_billing_statement(p_request uuid)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
 select private.get_fleet_billing_statement($1)
$$;
revoke all on function public.get_fleet_billing_statement(uuid) from public,anon;
grant execute on function private.get_fleet_billing_statement(uuid) to authenticated;
grant execute on function public.get_fleet_billing_statement(uuid) to authenticated;

create function private.get_fleet_receivable_context()
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare branches jsonb; accounts jsonb;begin
 perform private.fleet_contract_owner();
 select coalesce(jsonb_agg(jsonb_build_object('branch_id',b.branch_id,'name_ar',b.name_ar,'name_en',b.name_en,
   'time_zone',b.time_zone) order by b.name_en,b.branch_id),'[]'::jsonb) into branches
 from public.business_branches b where b.is_active;
 select coalesce(jsonb_agg(jsonb_build_object('activation_id',a.activation_id,'party_id',a.party_id,'branch_id',a.branch_id,
   'company_name',coalesce(p.terms->>'trading_name',p.terms->>'legal_name'),'contract_name',c.terms->>'name_en',
   'status',private.fleet_contract_status_on(a.activation_id,private.fleet_current_business_day(a.branch_id)),
   'billing_cycle',a.billing_cycle,'billing_interval_days',a.billing_interval_days,'payment_method',a.payment_method,
   'due_days',a.due_days,'credit_limit_egp',a.credit_limit_egp,'currency','EGP') order by p.terms->>'legal_name',b.name_en),'[]'::jsonb)
 into accounts from private.fleet_contract_activations a join private.fleet_contracts c on c.contract_id=a.contract_id
 join private.fleet_parties p on p.party_id=a.party_id join public.business_branches b on b.branch_id=a.branch_id
 where a.payment_method='credit' and private.fleet_contract_status_on(a.activation_id,private.fleet_current_business_day(a.branch_id))='active';
 return jsonb_build_object('module','fleet_receivables_v1','branches',branches,'credit_accounts',accounts,
  'read_only_context',true,'settlement_enabled',true,'statements_enabled',true,
  'tax_invoice_generation',false,'eta_submission_enabled',false,'currency','EGP');
end $$;
revoke all on function private.get_fleet_receivable_context() from public,anon,authenticated,service_role;
create function public.get_fleet_receivable_context()
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.get_fleet_receivable_context()
$$;
revoke all on function public.get_fleet_receivable_context() from public,anon;
grant execute on function private.get_fleet_receivable_context() to authenticated;
grant execute on function public.get_fleet_receivable_context() to authenticated;

notify pgrst,'reload schema';
commit;
