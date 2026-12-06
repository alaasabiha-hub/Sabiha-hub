begin;

-- Active commercial terms are immutable snapshots separate from editable
-- drafts. No legal tax state, ETA behavior, or price is inferred.
create table private.fleet_contract_activations(
 activation_id uuid primary key default gen_random_uuid(),
 contract_id uuid not null references private.fleet_contracts(contract_id),
 party_id uuid not null references private.fleet_parties(party_id),
 branch_id uuid not null references public.business_branches(branch_id),
 source_version integer not null check(source_version>0),
 effective_from date not null,
 effective_to date,
 billing_cycle text not null check(billing_cycle in('per_visit','weekly','monthly','custom_days')),
 billing_interval_days integer,
 payment_method text not null check(payment_method in('cash','electronic','bank_transfer','credit')),
 due_days integer not null check(due_days between 0 and 365),
 credit_limit_egp numeric(14,2) not null check(credit_limit_egp>=0),
 service_terms jsonb not null check(jsonb_typeof(service_terms)='array'),
 tax_configuration text not null check(tax_configuration='use_branch_policy_at_invoice_time'),
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default clock_timestamp(),
 unique(contract_id,source_version),
 check(effective_to is null or effective_to>=effective_from),
 check((billing_cycle='custom_days' and billing_interval_days between 1 and 365) or
       (billing_cycle<>'custom_days' and billing_interval_days is null)),
 check((payment_method='credit' and due_days between 1 and 365 and credit_limit_egp>0) or
       (payment_method<>'credit' and due_days=0 and credit_limit_egp=0))
);

create table private.fleet_contract_service_rates(
 activation_id uuid not null references private.fleet_contract_activations(activation_id),
 party_id uuid not null references private.fleet_parties(party_id),
 branch_id uuid not null references public.business_branches(branch_id),
 service_id uuid not null references public.business_catalog_items(item_id),
 effective_from date not null,
 effective_to date,
 price_egp numeric(12,2) not null check(price_egp>=0),
 discount_mode text not null check(discount_mode in('none','percent','fixed_per_service')),
 discount_value numeric(12,2) not null check(discount_value>=0),
 payable_egp numeric(12,2) not null check(payable_egp>=0),
 primary key(activation_id,service_id),
 check(effective_to is null or effective_to>=effective_from),
 check((discount_mode='none' and discount_value=0 and payable_egp=price_egp) or
       (discount_mode='percent' and discount_value>0 and discount_value<=100 and payable_egp=round(price_egp*(1-discount_value/100),2)) or
       (discount_mode='fixed_per_service' and discount_value>0 and discount_value<=price_egp and payable_egp=price_egp-discount_value))
);
create index fleet_contract_rates_scope_date on private.fleet_contract_service_rates(party_id,branch_id,service_id,effective_from,effective_to);

create table private.fleet_contract_lifecycle_commands(
 request_id uuid primary key,
 actor_id uuid not null references auth.users(id),
 activation_id uuid references private.fleet_contract_activations(activation_id),
 action text not null check(action in('activate','suspend','resume','end')),
 effective_on date not null,
 reason text not null check(length(trim(reason)) between 10 and 500),
 payload jsonb not null,
 result jsonb not null,
 creator_xid bigint not null,
 created_at timestamptz not null default clock_timestamp()
);
create table private.fleet_contract_lifecycle_events(
 request_id uuid primary key references private.fleet_contract_lifecycle_commands(request_id),
 activation_id uuid not null references private.fleet_contract_activations(activation_id),
 party_id uuid not null references private.fleet_parties(party_id),
 branch_id uuid not null references public.business_branches(branch_id),
 source_version integer not null,
 action text not null check(action in('activate','suspend','resume','end')),
 effective_on date not null,
 actor_id uuid not null references auth.users(id),
 reason text not null,
 creator_xid bigint not null,
 created_at timestamptz not null default clock_timestamp()
);

do $$declare t text;begin
 foreach t in array array['fleet_contract_activations','fleet_contract_service_rates','fleet_contract_lifecycle_commands','fleet_contract_lifecycle_events'] loop
  execute format('alter table private.%I enable row level security',t);
  execute format('revoke all on private.%I from public,anon,authenticated,service_role',t);
 end loop;
end$$;

create function private.fleet_contract_status_on(p_activation uuid,p_day date)
returns text language sql stable security definer set search_path=pg_catalog as $$
 select case
  when p_day<a.effective_from then 'not_yet_effective'
  when a.effective_to is not null and p_day>a.effective_to then 'expired'
  else (select case e.action when 'activate' then 'active' when 'resume' then 'active' when 'suspend' then 'suspended' when 'end' then 'ended' end
        from private.fleet_contract_lifecycle_events e where e.activation_id=a.activation_id and e.effective_on<=p_day
        order by e.effective_on desc,e.created_at desc,e.request_id desc limit 1)
 end
 from private.fleet_contract_activations a where a.activation_id=p_activation
$$;

create or replace function private.fleet_contract_draft_context(p_party uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare company private.fleet_parties;branch public.business_branches;services jsonb;branches jsonb;default_count integer;begin
 perform private.fleet_contract_owner();
 select * into company from private.fleet_parties where party_id=p_party for share;
 if not found then raise exception 'Company unavailable' using errcode='42501';end if;
 select count(*) into default_count from public.business_branches where is_default and is_active;
 if default_count=1 then select * into branch from public.business_branches where is_default and is_active for share;end if;
 if branch.branch_id is not null then
  select coalesce(jsonb_agg(jsonb_build_object('service_id',i.item_id,'name_ar',i.name,'name_en',i.name_en,'catalogue_price_egp',i.price) order by i.name,i.item_id),'[]'::jsonb)
  into services from public.business_catalog_items i where i.branch_id=branch.branch_id and i.item_type='service' and i.is_active;
 else services:='[]'::jsonb;end if;
 select coalesce(jsonb_agg(jsonb_build_object('branch_id',b.branch_id,'name_ar',b.name_ar,'name_en',b.name_en,
  'services',coalesce((select jsonb_agg(jsonb_build_object('service_id',i.item_id,'name_ar',i.name,'name_en',i.name_en,'catalogue_price_egp',i.price) order by i.name,i.item_id)
     from public.business_catalog_items i where i.branch_id=b.branch_id and i.item_type='service' and i.is_active),'[]'::jsonb)) order by b.name_en,b.branch_id),'[]'::jsonb)
 into branches from public.business_branches b where b.is_active and not b.temporarily_closed;
 return jsonb_build_object('module','fleet_contract_drafts_v1','party_id',company.party_id,
  'company_name',coalesce(company.terms->>'trading_name',company.terms->>'legal_name'),'company_active',not company.archived,
  'can_manage_drafts',not company.archived and jsonb_array_length(branches)>0,
  'draft_only',true,'branch',case when branch.branch_id is null then null else jsonb_build_object('branch_id',branch.branch_id,'name_ar',branch.name_ar,'name_en',branch.name_en) end,
  'branches',branches,'services',services,'currency','EGP','contract_activation_available',true,
  'commercial_terms_available',true,'cashier_price_integration',false,'receivables_enabled',false,
  'pricing_active',false,'billing_enabled',false,'eta_submission_enabled',false);
end$$;

create function private.fleet_current_business_day(p_branch uuid)
returns date language sql stable security definer set search_path=pg_catalog as $$
 select (clock_timestamp() at time zone b.time_zone)::date from public.business_branches b where b.branch_id=p_branch
$$;

create function private.fleet_activation_snapshot(p_activation uuid,p_as_of date default null)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare a private.fleet_contract_activations;day_value date;state_value text;begin
 select * into a from private.fleet_contract_activations where activation_id=p_activation;
 if not found then raise exception 'Contract activation unavailable' using errcode='42501';end if;
 day_value:=coalesce(p_as_of,private.fleet_current_business_day(a.branch_id));
 state_value:=private.fleet_contract_status_on(a.activation_id,day_value);
 return jsonb_build_object('activation_id',a.activation_id,'contract_id',a.contract_id,'party_id',a.party_id,'branch_id',a.branch_id,
  'source_version',a.source_version,'effective_from',a.effective_from,'effective_to',a.effective_to,'status',coalesce(state_value,'not_yet_effective'),
  'billing_cycle',a.billing_cycle,'billing_interval_days',a.billing_interval_days,'payment_method',a.payment_method,'due_days',a.due_days,
  'credit_limit_egp',a.credit_limit_egp,'service_terms',a.service_terms,'tax_configuration',a.tax_configuration,'as_of',day_value,
  'terms_frozen',true,'invoices_immutable',true);
end$$;

-- Check every state boundary inside an overlap, not only the first day. This
-- prevents a suspended contract which resumes later from being overlooked.
create function private.fleet_service_rate_overlaps(
 p_party uuid,p_branch uuid,p_service uuid,p_from date,p_to date,p_except_activation uuid default null
) returns boolean language sql stable security definer set search_path=pg_catalog as $$
 select exists(
  select 1
  from private.fleet_contract_service_rates r
  join private.fleet_contract_activations a using(activation_id)
  cross join lateral (
   select greatest(p_from,r.effective_from,a.effective_from) as candidate_day
   union
   select e.effective_on
   from private.fleet_contract_lifecycle_events e
   where e.activation_id=a.activation_id
     and e.effective_on>=greatest(p_from,r.effective_from,a.effective_from)
     and e.effective_on<=least(coalesce(p_to,'infinity'::date),coalesce(r.effective_to,'infinity'::date),coalesce(a.effective_to,'infinity'::date))
  ) days
  where r.party_id=p_party and r.branch_id=p_branch and r.service_id=p_service
    and (p_except_activation is null or r.activation_id<>p_except_activation)
    and (r.effective_to is null or p_from<=r.effective_to)
    and (p_to is null or r.effective_from<=p_to)
    and (a.effective_to is null or p_from<=a.effective_to)
    and (p_to is null or a.effective_from<=p_to)
    and days.candidate_day<=least(coalesce(p_to,'infinity'::date),coalesce(r.effective_to,'infinity'::date),coalesce(a.effective_to,'infinity'::date))
    and private.fleet_contract_status_on(a.activation_id,days.candidate_day)='active'
 );
$$;

create function private.activate_fleet_contract(p_request uuid,p_contract uuid,p_expected_version integer,p_terms jsonb,p_reason text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog set lock_timeout='20s' as $$
declare actor uuid:=private.fleet_contract_owner();c private.fleet_contracts;party private.fleet_parties;terms jsonb;service_snapshots jsonb:='[]'::jsonb;entry jsonb;draft_service jsonb;service_id uuid;
start_day date;end_day date;credit_limit numeric;discount_mode text;discount_value numeric;price numeric;payable numeric;activation uuid;result jsonb;zone text;rate_row record;active_day date;prior_activation uuid;prior private.fleet_contract_lifecycle_commands;request_payload jsonb;
begin
 if p_request is null or p_contract is null or p_expected_version is null or p_expected_version<1 or p_terms is null or jsonb_typeof(p_terms)<>'object'
    or p_terms-array['effective_from','effective_to','billing_cycle','billing_interval_days','payment_method','due_days','credit_limit_egp','discounts']<>'{}'::jsonb
    or not(p_terms?&array['effective_from','effective_to','billing_cycle','billing_interval_days','payment_method','due_days','credit_limit_egp','discounts'])
    or length(trim(coalesce(p_reason,''))) not between 10 and 500 then raise exception 'Complete explicit activation terms and reason required' using errcode='22023';end if;
 request_payload:=jsonb_build_object('contract_id',p_contract,'version',p_expected_version,'terms',p_terms,'reason',trim(p_reason));
 perform pg_advisory_xact_lock(hashtextextended('fleet-contract-activation:'||p_contract::text,0));
 select * into prior from private.fleet_contract_lifecycle_commands where request_id=p_request;
 if found then if prior.actor_id<>actor or prior.action<>'activate' or prior.payload<>request_payload then raise exception 'Activation request reused with different details' using errcode='22023';end if;return prior.result||jsonb_build_object('idempotent_replay',true);end if;
 select * into c from private.fleet_contracts where contract_id=p_contract for update;
 if not found or c.version<>p_expected_version or c.state<>'draft' then raise exception 'Current unarchived contract draft required' using errcode='40001';end if;
 if exists(select 1 from private.fleet_contract_activations where contract_id=c.contract_id) then
  raise exception 'Contract draft version already activated; create a new version' using errcode='55000';
 end if;
 select * into party from private.fleet_parties where party_id=c.party_id for share;
 if not found or party.archived then raise exception 'Active company profile required' using errcode='55000';end if;
 select time_zone into zone from public.business_branches where branch_id=c.branch_id and is_active;
 if not found then raise exception 'Active branch required' using errcode='55000';end if;
 if coalesce(p_terms->>'effective_from','') !~ '^\d{4}-\d{2}-\d{2}$' or (p_terms->'effective_to'<>'null'::jsonb and coalesce(p_terms->>'effective_to','') !~ '^\d{4}-\d{2}-\d{2}$') then raise exception 'ISO effective dates required' using errcode='22023';end if;
 begin start_day:=(p_terms->>'effective_from')::date;end_day:=(p_terms->>'effective_to')::date;
 exception when datetime_field_overflow or invalid_datetime_format then raise exception 'Valid contract effective dates required' using errcode='22023';end;
 if end_day is not null and end_day<start_day then raise exception 'Effective date range reversed' using errcode='22023';end if;
 active_day:=(clock_timestamp() at time zone zone)::date;
 if start_day<active_day then raise exception 'Contract activation cannot be backdated' using errcode='22023';end if;
 if c.terms->>'starts_on' is not null and start_day<(c.terms->>'starts_on')::date then raise exception 'Activation begins before draft scope' using errcode='22023';end if;
 if c.terms->>'ends_on' is not null and (end_day is null or end_day>(c.terms->>'ends_on')::date) then raise exception 'Activation ends outside draft scope' using errcode='22023';end if;
 if p_terms->>'billing_cycle' not in('per_visit','weekly','monthly','custom_days') then raise exception 'Explicit billing cycle required' using errcode='22023';end if;
 if p_terms->>'billing_cycle'='custom_days' then
  if jsonb_typeof(p_terms->'billing_interval_days')<>'number' or (p_terms->>'billing_interval_days')!~'^[1-9][0-9]{0,2}$' or (p_terms->>'billing_interval_days')::integer>365 then raise exception 'Explicit custom billing interval from 1 to 365 days required' using errcode='22023';end if;
 elsif p_terms->'billing_interval_days'<>'null'::jsonb then raise exception 'Custom interval only belongs to custom cycle' using errcode='22023';end if;
 if p_terms->>'payment_method' not in('cash','electronic','bank_transfer','credit') or p_terms->>'payment_method' is null then raise exception 'Explicit payment method required' using errcode='22023';end if;
 if jsonb_typeof(p_terms->'due_days')<>'number' or (p_terms->>'due_days')!~'^(0|[1-9][0-9]{0,2})$' then raise exception 'Explicit due days required' using errcode='22023';end if;
 if jsonb_typeof(p_terms->'credit_limit_egp')<>'number' or (p_terms->>'credit_limit_egp')!~'^([0-9]{1,12})(\.[0-9]{1,2})?$' then raise exception 'Explicit credit limit required' using errcode='22023';end if;
 credit_limit:=(p_terms->>'credit_limit_egp')::numeric;
 if p_terms->>'payment_method'='credit' then if (p_terms->>'due_days')::integer not between 1 and 365 or credit_limit<=0 then raise exception 'Credit requires explicit positive limit and 1–365 due days' using errcode='22023';end if;
 elsif (p_terms->>'due_days')::integer<>0 or credit_limit<>0 then raise exception 'Non-credit terms require explicit zero credit limit and zero due days' using errcode='22023';end if;
 if jsonb_typeof(p_terms->'discounts')<>'array' or jsonb_array_length(p_terms->'discounts')<>(select jsonb_array_length(c.terms->'services')) then raise exception 'One explicit discount rule per contracted service required' using errcode='22023';end if;
 for entry in select value from jsonb_array_elements(p_terms->'discounts') loop
  if jsonb_typeof(entry)<>'object' or entry-array['service_id','mode','value']<>'{}' or not(entry?&array['service_id','mode','value']) then raise exception 'Exact per-service discount rule required' using errcode='22023';end if;
  begin service_id:=(entry->>'service_id')::uuid;exception when invalid_text_representation then raise exception 'Service id required' using errcode='22023';end;
  select value into draft_service from jsonb_array_elements(c.terms->'services') where value->>'service_id'=service_id::text;
  if draft_service is null then raise exception 'Discount service not in contract draft' using errcode='22023';end if;
  if exists(select 1 from jsonb_array_elements(p_terms->'discounts') x where x.value->>'service_id'=service_id::text having count(*)>1) then raise exception 'Duplicate per-service discount' using errcode='22023';end if;
  if jsonb_typeof(entry->'value')<>'number' or (entry->>'value')!~'^([0-9]{1,12})(\.[0-9]{1,2})?$' then raise exception 'Explicit discount value required' using errcode='22023';end if;
  price:=(draft_service->>'price_egp')::numeric;discount_mode:=entry->>'mode';discount_value:=(entry->>'value')::numeric;
  if discount_mode='none' and discount_value=0 then payable:=price;
  elsif discount_mode='percent' and discount_value>0 and discount_value<=100 then payable:=round(price*(1-discount_value/100),2);
  elsif discount_mode='fixed_per_service' and discount_value>0 and discount_value<=price then payable:=price-discount_value;
  else raise exception 'Discount must be explicitly none, a valid percent, or a bounded fixed service amount' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('fleet-rate:'||c.party_id||':'||c.branch_id||':'||service_id,0));
  if private.fleet_service_rate_overlaps(c.party_id,c.branch_id,service_id,start_day,end_day) then
    raise exception 'Another active company price overlaps; end or suspend it first' using errcode='23P01';
  end if;
 end loop;
 if exists(select 1 from jsonb_array_elements(c.terms->'services') s where not exists(select 1 from jsonb_array_elements(p_terms->'discounts') d where d.value->>'service_id'=s.value->>'service_id')) then raise exception 'Each contracted service requires a discount decision' using errcode='22023';end if;
 terms:=jsonb_build_object('effective_from',start_day,'effective_to',end_day,'billing_cycle',p_terms->>'billing_cycle',
  'billing_interval_days',case when p_terms->>'billing_cycle'='custom_days' then (p_terms->>'billing_interval_days')::integer end,
  'payment_method',p_terms->>'payment_method','due_days',(p_terms->>'due_days')::integer,'credit_limit_egp',credit_limit,
  'discounts',p_terms->'discounts','service_prices',c.terms->'services','currency','EGP',
  'tax_configuration','use_branch_policy_at_invoice_time','pricing_active',true);
 for entry in select value from jsonb_array_elements(p_terms->'discounts') loop
  service_id:=(entry->>'service_id')::uuid;
  select value into draft_service from jsonb_array_elements(c.terms->'services') where value->>'service_id'=service_id::text;
  price:=(draft_service->>'price_egp')::numeric;discount_mode:=entry->>'mode';discount_value:=(entry->>'value')::numeric;
  if discount_mode='none' then payable:=price;elsif discount_mode='percent' then payable:=round(price*(1-discount_value/100),2);else payable:=price-discount_value;end if;
  service_snapshots:=service_snapshots||jsonb_build_array(jsonb_build_object('service_id',service_id,'name_ar',draft_service->'name_ar','name_en',draft_service->'name_en','price_egp',price,'discount_mode',discount_mode,'discount_value',discount_value,'payable_egp',payable));
 end loop;
 insert into private.fleet_contract_activations(contract_id,party_id,branch_id,source_version,effective_from,effective_to,billing_cycle,billing_interval_days,payment_method,due_days,credit_limit_egp,service_terms,tax_configuration,created_by)
  values(c.contract_id,c.party_id,c.branch_id,c.version,start_day,end_day,p_terms->>'billing_cycle',case when p_terms->>'billing_cycle'='custom_days' then (p_terms->>'billing_interval_days')::integer end,p_terms->>'payment_method',(p_terms->>'due_days')::integer,credit_limit,service_snapshots,'use_branch_policy_at_invoice_time',actor) returning activation_id into activation;
 for entry in select value from jsonb_array_elements(p_terms->'discounts') loop
  service_id:=(entry->>'service_id')::uuid;select value into draft_service from jsonb_array_elements(c.terms->'services') where value->>'service_id'=service_id::text;
  price:=(draft_service->>'price_egp')::numeric;discount_mode:=entry->>'mode';discount_value:=(entry->>'value')::numeric;
  if discount_mode='none' then payable:=price;elsif discount_mode='percent' then payable:=round(price*(1-discount_value/100),2);else payable:=price-discount_value;end if;
  insert into private.fleet_contract_service_rates values(activation,c.party_id,c.branch_id,service_id,start_day,end_day,price,discount_mode,discount_value,payable);
 end loop;
 result:=jsonb_build_object('activation_id',activation,'contract_id',p_contract,'party_id',c.party_id,'branch_id',c.branch_id,'status',case when start_day<=active_day then'active'else'scheduled'end,'terms',terms,'idempotent_replay',false);
 insert into private.fleet_contract_lifecycle_commands(request_id,actor_id,activation_id,action,effective_on,reason,payload,result,creator_xid)
  values(p_request,actor,activation,'activate',start_day,trim(p_reason),request_payload,result,txid_current());
 insert into private.fleet_contract_lifecycle_events(request_id,activation_id,party_id,branch_id,source_version,action,effective_on,actor_id,reason,creator_xid)
  values(p_request,activation,c.party_id,c.branch_id,c.version,'activate',start_day,actor,trim(p_reason),txid_current());
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
  values(actor::text,actor,'fleet_contract_activated','fleet_contracts',c.contract_id::text,c.branch_id,trim(p_reason),jsonb_build_object('activation_id',activation,'version',c.version,'effective_from',start_day,'effective_to',end_day,'payment_method',p_terms->>'payment_method','credit_limit_egp',credit_limit,'billing_cycle',p_terms->>'billing_cycle','tax_configuration','use_branch_policy_at_invoice_time'));
 return private.fleet_activation_snapshot(activation)||jsonb_build_object('idempotent_replay',false);
end$$;

create function private.get_fleet_contract_activation(p_contract uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=private.fleet_contract_owner();a private.fleet_contract_activations;begin
 if p_contract is null then raise exception 'Contract required' using errcode='22023';end if;
 select * into a from private.fleet_contract_activations where contract_id=p_contract order by source_version desc limit 1;
 if not found then return jsonb_build_object('contract_id',p_contract,'status','not_activated','activation_available',true,'billing_enabled',false);end if;
 return private.fleet_activation_snapshot(a.activation_id)||jsonb_build_object('activation_available',false,'billing_enabled',false);
end$$;

create function private.change_fleet_contract_status(p_request uuid,p_activation uuid,p_action text,p_effective_on date,p_reason text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=private.fleet_contract_owner();a private.fleet_contract_activations;prior private.fleet_contract_lifecycle_commands;old_state text;current_day date;result jsonb;payload jsonb;zone text;service_row record;overlap_at date;segment_end date;next_state_change date;
begin
 if p_request is null or p_activation is null or p_action not in('suspend','resume','end') or p_effective_on is null or length(trim(coalesce(p_reason,''))) not between 10 and 500 then raise exception 'Explicit lifecycle action/date/reason required' using errcode='22023';end if;
 select * into a from private.fleet_contract_activations where activation_id=p_activation for update;if not found then raise exception 'Contract activation unavailable' using errcode='42501';end if;
 select time_zone into zone from public.business_branches where branch_id=a.branch_id;current_day:=(clock_timestamp() at time zone zone)::date;
 if p_effective_on<current_day or (a.effective_to is not null and p_effective_on>a.effective_to) then raise exception 'Lifecycle date is outside the active contract period' using errcode='22023';end if;
 payload:=jsonb_build_object('activation',p_activation,'action',p_action,'effective_on',p_effective_on,'reason',trim(p_reason));
 perform pg_advisory_xact_lock(hashtextextended('fleet-lifecycle:'||p_activation,0));
 select * into prior from private.fleet_contract_lifecycle_commands where request_id=p_request;
 if found then if prior.actor_id<>actor or prior.payload<>payload then raise exception 'Lifecycle request reused with different details' using errcode='22023';end if;return prior.result||jsonb_build_object('idempotent_replay',true);end if;
 old_state:=private.fleet_contract_status_on(p_activation,p_effective_on);
 if (p_action='suspend' and old_state<>'active') or (p_action='resume' and old_state<>'suspended') or (p_action='end' and old_state not in('active','suspended')) then raise exception 'Invalid contract lifecycle transition' using errcode='55000';end if;
 if p_action='resume' then
  select min(e.effective_on) into next_state_change
  from private.fleet_contract_lifecycle_events e
  where e.activation_id=p_activation and e.effective_on>p_effective_on and e.action in('suspend','end');
  segment_end:=a.effective_to;
  if next_state_change is not null then segment_end:=least(coalesce(segment_end,next_state_change-1),next_state_change-1);end if;
  for service_row in select * from private.fleet_contract_service_rates where activation_id=p_activation loop
   overlap_at:=greatest(p_effective_on,service_row.effective_from);
   if segment_end is null or overlap_at<=segment_end then
    if private.fleet_service_rate_overlaps(a.party_id,a.branch_id,service_row.service_id,overlap_at,segment_end,p_activation) then
     raise exception 'Resume would overlap another active company service price' using errcode='23P01';
    end if;
   end if;
  end loop;
 end if;
 result:=jsonb_build_object('activation_id',p_activation,'contract_id',a.contract_id,'status',case p_action when'end'then'ended'when'suspend'then'suspended'else'active'end,'effective_on',p_effective_on,'idempotent_replay',false);
 insert into private.fleet_contract_lifecycle_commands(request_id,actor_id,activation_id,action,effective_on,reason,payload,result,creator_xid)
 values(p_request,actor,p_activation,p_action,p_effective_on,trim(p_reason),payload,result,txid_current());
 insert into private.fleet_contract_lifecycle_events(request_id,activation_id,party_id,branch_id,source_version,action,effective_on,actor_id,reason,creator_xid)
 values(p_request,p_activation,a.party_id,a.branch_id,a.source_version,p_action,p_effective_on,actor,trim(p_reason),txid_current());
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
 values(actor::text,actor,'fleet_contract_'||p_action,'fleet_contracts',a.contract_id::text,a.branch_id,trim(p_reason),result);
 return private.fleet_activation_snapshot(p_activation,p_effective_on)||jsonb_build_object('idempotent_replay',false);
end$$;

create function private.get_fleet_contract_service_price(p_party uuid,p_branch uuid,p_service uuid,p_service_date date)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare row_value record;begin
 if p_party is null or p_branch is null or p_service is null or p_service_date is null or not isfinite(p_service_date) then raise exception 'Company, branch, service and service date required' using errcode='22023';end if;
 -- Keep negotiated pricing owner-only until the cashier has a company selection
 -- and a server-verified fleet vehicle/terms binding in its sale snapshot.
 perform private.fleet_require_owner('view');
 if not exists(select 1 from private.fleet_parties p where p.party_id=p_party and not p.archived)
    or not exists(select 1 from public.business_branches b where b.branch_id=p_branch and b.is_active and not b.temporarily_closed) then
   return jsonb_build_object('available',false,'reason','inactive_company_or_branch','price_egp',null);
 end if;
 select r.*,a.contract_id,a.source_version,a.billing_cycle,a.payment_method,a.due_days,a.credit_limit_egp,a.tax_configuration
 into row_value from private.fleet_contract_service_rates r join private.fleet_contract_activations a using(activation_id)
 where r.party_id=p_party and r.branch_id=p_branch and r.service_id=p_service and r.effective_from<=p_service_date and (r.effective_to is null or p_service_date<=r.effective_to)
 and private.fleet_contract_status_on(a.activation_id,p_service_date)='active';
 if not found then return jsonb_build_object('available',false,'reason','no_active_company_rate','price_egp',null);end if;
 return jsonb_build_object('available',true,'party_id',p_party,'branch_id',p_branch,'service_id',p_service,'contract_id',row_value.contract_id,
 'contract_version',row_value.source_version,'effective_on',p_service_date,'price_egp',row_value.price_egp,'discount_mode',row_value.discount_mode,
 'discount_value',row_value.discount_value,'payable_egp',row_value.payable_egp,'billing_cycle',row_value.billing_cycle,
 'payment_method',row_value.payment_method,'due_days',row_value.due_days,'credit_limit_egp',row_value.credit_limit_egp,
 'tax_configuration',row_value.tax_configuration,'invoice_snapshot_required',true);
end$$;

create function public.activate_fleet_contract(p_request uuid,p_contract uuid,p_expected_version integer,p_terms jsonb,p_reason text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.activate_fleet_contract(p_request,p_contract,p_expected_version,p_terms,p_reason)$$;
create function public.get_fleet_contract_activation(p_contract uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.get_fleet_contract_activation(p_contract)$$;

create or replace function private.list_fleet_contracts(p_party uuid,p_before_created_at timestamptz,p_before_id uuid,p_limit integer)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare items jsonb;begin
 perform private.fleet_contract_owner();
 if p_party is null or p_limit is null or p_limit not between 1 and 50 or(p_before_created_at is null)<>(p_before_id is null)then raise exception 'Actual party and bounded paired cursor required'using errcode='22023';end if;
 if not exists(select 1 from private.fleet_parties where party_id=p_party)then raise exception 'Company unavailable'using errcode='42501';end if;
 select coalesce(jsonb_agg(snapshot order by created_at desc,contract_id desc),'[]'::jsonb) into items
 from(select c.created_at,c.contract_id,private.fleet_contract_snapshot(c)||jsonb_build_object('activation',
   case when a.activation_id is null then null else private.fleet_activation_snapshot(a.activation_id) end) as snapshot
  from private.fleet_contracts c left join lateral (select x.activation_id from private.fleet_contract_activations x where x.contract_id=c.contract_id order by x.source_version desc limit 1)a on true
  where c.party_id=p_party and(p_before_created_at is null or(c.created_at,c.contract_id)<(p_before_created_at,p_before_id))
  order by c.created_at desc,c.contract_id desc limit p_limit)rows;
 return jsonb_build_object('items',items,'draft_only',true,'pricing_active',false,'billing_enabled',false,'eta_submission_enabled',false,'cashier_pricing_connected',false);
end$$;

create function public.change_fleet_contract_status(p_request uuid,p_activation uuid,p_action text,p_effective_on date,p_reason text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.change_fleet_contract_status(p_request,p_activation,p_action,p_effective_on,p_reason)$$;
create function public.get_fleet_contract_service_price(p_party uuid,p_branch uuid,p_service uuid,p_service_date date)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$select private.get_fleet_contract_service_price(p_party,p_branch,p_service,p_service_date)$$;

revoke all on function private.fleet_contract_status_on(uuid,date),private.fleet_current_business_day(uuid),private.fleet_activation_snapshot(uuid,date),private.fleet_service_rate_overlaps(uuid,uuid,uuid,date,date,uuid),private.activate_fleet_contract(uuid,uuid,integer,jsonb,text),private.get_fleet_contract_activation(uuid),private.change_fleet_contract_status(uuid,uuid,text,date,text),private.get_fleet_contract_service_price(uuid,uuid,uuid,date),public.activate_fleet_contract(uuid,uuid,integer,jsonb,text),public.get_fleet_contract_activation(uuid),public.change_fleet_contract_status(uuid,uuid,text,date,text),public.get_fleet_contract_service_price(uuid,uuid,uuid,date) from public,anon,authenticated,service_role;
grant execute on function private.activate_fleet_contract(uuid,uuid,integer,jsonb,text),private.get_fleet_contract_activation(uuid),private.change_fleet_contract_status(uuid,uuid,text,date,text),private.get_fleet_contract_service_price(uuid,uuid,uuid,date),public.activate_fleet_contract(uuid,uuid,integer,jsonb,text),public.get_fleet_contract_activation(uuid),public.change_fleet_contract_status(uuid,uuid,text,date,text),public.get_fleet_contract_service_price(uuid,uuid,uuid,date) to authenticated;

create function private.guard_active_fleet_contract_draft() returns trigger language plpgsql security definer set search_path=pg_catalog as $$begin
 if exists(select 1 from private.fleet_contract_activations where contract_id=old.contract_id) then raise exception 'Activated contract terms are immutable; create a new contract draft' using errcode='55000';end if;
 return new;
end$$;
revoke all on function private.guard_active_fleet_contract_draft() from public,anon,authenticated,service_role;
create trigger guard_active_fleet_contract_draft before update or delete on private.fleet_contracts for each row execute function private.guard_active_fleet_contract_draft();

notify pgrst,'reload schema';
commit;
