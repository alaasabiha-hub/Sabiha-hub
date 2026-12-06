begin;

create table private.cashier_fleet_draft_bindings(
 draft_id uuid primary key references private.cashier_reviewed_drafts(draft_id),
 actor_id uuid not null references auth.users(id),
 branch_id uuid not null references public.business_branches(branch_id),
 party_id uuid not null references private.fleet_parties(party_id),
 vehicle_id uuid not null references private.fleet_vehicles(vehicle_id),
 activation_id uuid not null references private.fleet_contract_activations(activation_id),
 draft_version integer not null check(draft_version>0),
 version integer not null check(version>0),
 snapshot jsonb not null check(jsonb_typeof(snapshot)='object'),
 request_id uuid not null unique,
 updated_at timestamptz not null default clock_timestamp()
);
create table private.cashier_fleet_binding_commands(
 request_id uuid primary key,
 actor_id uuid not null references auth.users(id),
 payload jsonb not null,
 result jsonb not null,
 creator_xid bigint not null,
 created_at timestamptz not null default clock_timestamp()
);
create table private.cashier_fleet_binding_events(
 event_id uuid primary key default gen_random_uuid(),
 request_id uuid not null unique references private.cashier_fleet_binding_commands(request_id),
 draft_id uuid not null references private.cashier_reviewed_drafts(draft_id),
 actor_id uuid not null references auth.users(id),
 branch_id uuid not null references public.business_branches(branch_id),
 party_id uuid not null references private.fleet_parties(party_id),
 vehicle_id uuid not null references private.fleet_vehicles(vehicle_id),
 activation_id uuid not null references private.fleet_contract_activations(activation_id),
 draft_version integer not null,
 binding_version integer not null,
 snapshot jsonb not null,
 creator_xid bigint not null,
 created_at timestamptz not null default clock_timestamp(),
 unique(draft_id,binding_version)
);
do $$ declare t text; begin
 foreach t in array array['cashier_fleet_draft_bindings','cashier_fleet_binding_commands','cashier_fleet_binding_events'] loop
  execute format('alter table private.%I enable row level security',t);
  execute format('revoke all on private.%I from public,anon,authenticated,service_role',t);
 end loop;
end $$;

create function private.guard_cashier_fleet_binding_event()
returns trigger language plpgsql set search_path=pg_catalog as $$
begin raise exception 'Fleet cashier binding history is append-only' using errcode='55000'; end $$;
create trigger immutable_cashier_fleet_binding_event
 before update or delete on private.cashier_fleet_binding_events
 for each row execute function private.guard_cashier_fleet_binding_event();
revoke all on function private.guard_cashier_fleet_binding_event() from public,anon,authenticated,service_role;

create function private.bind_cashier_fleet_draft(
 p_request uuid,p_branch uuid,p_draft uuid,p_expected_draft_version integer,
 p_expected_binding_version integer,p_party uuid,p_vehicle uuid,p_activation uuid
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; d private.cashier_reviewed_drafts; current_binding private.cashier_fleet_draft_bindings;
 prior private.cashier_fleet_binding_commands; payload jsonb; snapshot jsonb; result jsonb;
 today date; company private.fleet_parties; vehicle private.fleet_vehicles; activation private.fleet_contract_activations;
 service_count integer; rated_count integer; next_version integer;
begin
 actor:=private.cashier_cart_actor(p_branch);
 if p_request is null or p_draft is null or p_expected_draft_version is null or p_expected_binding_version is null
   or p_party is null or p_vehicle is null or p_activation is null then
  raise exception 'Explicit fleet draft binding and expected versions required' using errcode='22023';
 end if;
 payload:=jsonb_build_object('branch',p_branch,'draft',p_draft,'draft_version',p_expected_draft_version,
   'binding_version',p_expected_binding_version,'party',p_party,'vehicle',p_vehicle,'activation',p_activation);
 perform pg_advisory_xact_lock(hashtextextended('cashier-fleet-bind:'||p_request::text,0));
 select * into prior from private.cashier_fleet_binding_commands where request_id=p_request;
 if found then
  if prior.actor_id<>actor then raise exception 'Fleet binding request unavailable' using errcode='42501'; end if;
  if prior.payload<>payload then raise exception 'Fleet binding request reused with different details' using errcode='22023'; end if;
  return prior.result||jsonb_build_object('idempotent_replay',true);
 end if;
 select * into d from private.cashier_reviewed_drafts where draft_id=p_draft for update;
 if not found or d.actor_id<>actor or d.branch_id<>p_branch then raise exception 'Cashier draft unavailable' using errcode='42501'; end if;
 if d.version<>p_expected_draft_version then raise exception 'Cashier draft changed; refresh before fleet selection' using errcode='40001'; end if;
 select * into current_binding from private.cashier_fleet_draft_bindings where draft_id=p_draft for update;
 if not found then
  if p_expected_binding_version<>0 then raise exception 'Fleet binding version changed' using errcode='40001'; end if;
  next_version:=1;
 else
  if current_binding.actor_id<>actor or current_binding.branch_id<>p_branch then raise exception 'Fleet binding unavailable' using errcode='42501'; end if;
  if current_binding.draft_version<>d.version or current_binding.version<>p_expected_binding_version then
   raise exception 'Fleet binding or draft version changed; refresh before retrying' using errcode='40001';
  end if;
  next_version:=current_binding.version+1;
 end if;
 today:=private.fleet_current_business_day(p_branch);
 select * into company from private.fleet_parties where party_id=p_party and not archived for share;
 if not found then raise exception 'Active company unavailable' using errcode='42501'; end if;
 select * into vehicle from private.fleet_vehicles where vehicle_id=p_vehicle and party_id=p_party and not archived for share;
 if not found then raise exception 'Fleet vehicle does not belong to selected company' using errcode='42501'; end if;
 select * into activation from private.fleet_contract_activations where activation_id=p_activation
   and party_id=p_party and branch_id=p_branch for share;
 if not found or private.fleet_contract_status_on(p_activation,today)<>'active' then
  raise exception 'Active branch contract required' using errcode='55000';
 end if;
 if jsonb_typeof(d.payload->'items')<>'array' then raise exception 'Saved service cart required' using errcode='22023'; end if;
 select count(*) into service_count from jsonb_array_elements(d.payload->'items') x
  join public.business_catalog_items i on i.item_id=(x.value->>'item_id')::uuid
  where i.item_type='service';
 if service_count<1 then raise exception 'At least one contracted service is required' using errcode='22023'; end if;
 select count(*) into rated_count from jsonb_array_elements(d.payload->'items') x
  join public.business_catalog_items i on i.item_id=(x.value->>'item_id')::uuid
  join private.fleet_contract_service_rates r on r.activation_id=p_activation and r.service_id=i.item_id
   and r.party_id=p_party and r.branch_id=p_branch and r.effective_from<=today
   and (r.effective_to is null or r.effective_to>=today)
  where i.item_type='service' and i.branch_id=p_branch and i.is_active;
 if rated_count<>service_count then raise exception 'Every contracted service needs a current rate at this branch' using errcode='55000'; end if;
 select jsonb_build_object('party_id',company.party_id,
   'company_name',coalesce(nullif(company.terms->>'trading_name',''),company.terms->>'legal_name'),
   'party_version',company.version,'vehicle_id',vehicle.vehicle_id,'vehicle_version',vehicle.version,
   'vehicle',jsonb_build_object('plate_number',vehicle.terms->>'plate_number','make',vehicle.terms->>'make',
      'model',vehicle.terms->>'model','year',vehicle.terms->'year','fleet_reference',vehicle.terms->>'fleet_reference'),
   'activation_id',activation.activation_id,'contract_id',activation.contract_id,
   'contract_version',activation.source_version,'branch_id',p_branch,'business_day',today,
   'effective_from',activation.effective_from,'effective_to',activation.effective_to,
   'billing_cycle',activation.billing_cycle,'billing_interval_days',activation.billing_interval_days,
   'payment_method',activation.payment_method,'due_days',activation.due_days,
   'credit_limit_egp',activation.credit_limit_egp,
   'tax_configuration',activation.tax_configuration,
   'service_rates',coalesce((select jsonb_agg(jsonb_build_object('service_id',r.service_id,
      'catalogue_price_egp',r.price_egp,'discount_mode',r.discount_mode,'discount_value',r.discount_value,
      'contract_price_egp',r.payable_egp,'currency','EGP') order by r.service_id)
      from private.fleet_contract_service_rates r where r.activation_id=p_activation
       and r.effective_from<=today and (r.effective_to is null or r.effective_to>=today)
       and r.service_id in(select (x.value->>'item_id')::uuid from jsonb_array_elements(d.payload->'items') x)), '[]'::jsonb),
   'invoice_issue_ready',false,'credit_posting_ready',false) into snapshot;
 result:=jsonb_build_object('request_id',p_request,'draft_id',p_draft,'draft_version',d.version,
  'binding_version',next_version,'snapshot',snapshot,'bound',true,
  'invoice_issue_ready',false,'credit_posting_ready',false);
 insert into private.cashier_fleet_binding_commands(request_id,actor_id,payload,result,creator_xid)
  values(p_request,actor,payload,result,txid_current());
 insert into private.cashier_fleet_binding_events(request_id,draft_id,actor_id,branch_id,party_id,vehicle_id,
  activation_id,draft_version,binding_version,snapshot,creator_xid)
  values(p_request,p_draft,actor,p_branch,p_party,p_vehicle,p_activation,d.version,next_version,snapshot,txid_current());
 insert into private.cashier_fleet_draft_bindings(draft_id,actor_id,branch_id,party_id,vehicle_id,activation_id,
  draft_version,version,snapshot,request_id)
  values(p_draft,actor,p_branch,p_party,p_vehicle,p_activation,d.version,next_version,snapshot,p_request)
  on conflict(draft_id) do update set party_id=excluded.party_id,vehicle_id=excluded.vehicle_id,
   activation_id=excluded.activation_id,draft_version=excluded.draft_version,version=excluded.version,
   snapshot=excluded.snapshot,request_id=excluded.request_id,updated_at=clock_timestamp();
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
  values(actor::text,actor,'cashier_fleet_draft_bound','cashier_fleet_draft',p_draft::text,p_branch,
   jsonb_build_object('party_id',p_party,'vehicle_id',p_vehicle,'activation_id',p_activation,
     'draft_version',d.version,'binding_version',next_version));
 return result||jsonb_build_object('idempotent_replay',false);
end $$;

create function private.get_cashier_fleet_draft_binding(p_branch uuid,p_draft uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; d private.cashier_reviewed_drafts; b private.cashier_fleet_draft_bindings;
begin
 actor:=private.cashier_cart_actor(p_branch);
 select * into d from private.cashier_reviewed_drafts where draft_id=p_draft;
 if not found or d.actor_id<>actor or d.branch_id<>p_branch then raise exception 'Cashier draft unavailable' using errcode='42501'; end if;
 select * into b from private.cashier_fleet_draft_bindings where draft_id=p_draft;
 if not found then return jsonb_build_object('state','unbound','binding_version',0,'invoice_issue_ready',false); end if;
 if b.actor_id<>actor or b.branch_id<>p_branch then raise exception 'Fleet binding unavailable' using errcode='42501'; end if;
 return jsonb_build_object('state',case when b.draft_version=d.version
     and exists(select 1 from private.fleet_contract_activations a
       join private.fleet_parties p on p.party_id=a.party_id
       join private.fleet_vehicles v on v.vehicle_id=b.vehicle_id and v.party_id=a.party_id
       where a.activation_id=b.activation_id and a.party_id=b.party_id and a.branch_id=p_branch
         and a.source_version=(b.snapshot->>'contract_version')::integer
         and p.version=(b.snapshot->>'party_version')::integer and not p.archived
         and v.version=(b.snapshot->>'vehicle_version')::integer and not v.archived
         and private.fleet_contract_status_on(a.activation_id,private.fleet_current_business_day(p_branch))='active')
     then 'bound' else 'stale' end,
   'draft_version',d.version,'bound_draft_version',b.draft_version,'binding_version',b.version,
   'snapshot',b.snapshot,'invoice_issue_ready',false,'credit_posting_ready',false);
end $$;
create function public.bind_cashier_fleet_draft(p_request uuid,p_branch uuid,p_draft uuid,p_expected_draft_version integer,
 p_expected_binding_version integer,p_party uuid,p_vehicle uuid,p_activation uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.bind_cashier_fleet_draft($1,$2,$3,$4,$5,$6,$7,$8)
$$;
create function public.get_cashier_fleet_draft_binding(p_branch uuid,p_draft uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.get_cashier_fleet_draft_binding($1,$2)
$$;
revoke all on function private.bind_cashier_fleet_draft(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid),
 public.bind_cashier_fleet_draft(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid),
 private.get_cashier_fleet_draft_binding(uuid,uuid),public.get_cashier_fleet_draft_binding(uuid,uuid),
 private.guard_cashier_fleet_binding_event() from public,anon,authenticated,service_role;
grant execute on function private.bind_cashier_fleet_draft(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid),
 private.get_cashier_fleet_draft_binding(uuid,uuid),public.bind_cashier_fleet_draft(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid),
 public.get_cashier_fleet_draft_binding(uuid,uuid) to authenticated;

notify pgrst,'reload schema';
commit;
