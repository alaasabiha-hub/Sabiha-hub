begin;

alter table private.mixed_points_branch_runtime
  add column if not exists changed_by uuid references auth.users(id),
  add column if not exists change_reason text;

create table private.mixed_points_runtime_commands(
  request_id uuid primary key,
  actor_id uuid not null references auth.users(id),
  payload jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.mixed_points_branch_runtime
  add column if not exists last_request_id uuid references private.mixed_points_runtime_commands(request_id) deferrable initially deferred;
alter table private.mixed_points_runtime_commands enable row level security;
revoke all on private.mixed_points_runtime_commands from public,anon,authenticated,service_role;
create trigger immutable_mixed_points_runtime_command
  before update or delete on private.mixed_points_runtime_commands
  for each row execute function private.immutable_loyalty_policy();

create function private.mixed_points_runtime_blockers(
  p_branch uuid,p_earning boolean,p_redemption boolean
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare rules jsonb; blockers jsonb:='[]'::jsonb; policy_id uuid;
begin
  if not p_earning and p_redemption then
    blockers:=blockers||jsonb_build_array('redemption_requires_earning');
  end if;
  if not p_earning and not p_redemption then return blockers; end if;

  select v.version_id,v.rules into policy_id,rules
  from private.mixed_points_policy_current c
  join private.mixed_points_policy_versions v on v.version_id=c.version_id
  where c.branch_id=p_branch;
  if policy_id is null then
    blockers:=blockers||jsonb_build_array('points_policy_missing');
    return blockers;
  end if;
  if (rules->>'earning_mode'='percentage_of_paid_service' and coalesce((rules->>'earning_percentage')::numeric,0)<=0)
     or (coalesce(rules->>'earning_mode','per_completed_unit')='per_completed_unit'
         and not exists(select 1 from jsonb_array_elements(coalesce(rules->'earning_rates','[]'::jsonb)) r
                        where coalesce((r->>'points_per_completed_unit')::numeric,0)>0)) then
    blockers:=blockers||jsonb_build_array('points_earning_rate_zero');
  end if;
  if not exists(select 1 from private.owner_tax_registration_status s
      where s.branch_id=p_branch and s.version>0 and s.registration_status in('registered','not_registered')) then
    blockers:=blockers||jsonb_build_array('tax_registration_unreviewed');
  end if;
  if not exists(select 1 from private.owner_tax_defaults d where d.branch_id=p_branch and d.version>0) then
    blockers:=blockers||jsonb_build_array('tax_defaults_unreviewed');
  end if;
  if exists(
    select 1 from jsonb_array_elements_text(coalesce(rules->'eligible_item_ids','[]'::jsonb)) e(item_id)
    where not exists(
      select 1 from private.owner_tax_active a
      join private.owner_tax_proposals p on p.proposal_id=a.proposal_id and p.branch_id=a.branch_id and p.item_id=a.item_id
      join private.owner_tax_reviews r on r.proposal_id=p.proposal_id and r.decision='approve'
      where a.branch_id=p_branch and a.item_id=e.item_id::uuid
    )
  ) then blockers:=blockers||jsonb_build_array('eligible_tax_classifications_pending'); end if;
  if p_redemption and not exists(
    select 1 from private.mixed_points_verbal_policy_current c
    join private.mixed_points_verbal_policy_versions v on v.request_id=c.version_id
    where c.branch_id=p_branch and v.allowed
  ) then blockers:=blockers||jsonb_build_array('customer_consent_policy_not_enabled'); end if;
  return blockers;
end $$;

create function private.set_owner_mixed_points_runtime(
  p_request uuid,p_branch uuid,p_earning_enabled boolean,p_redemption_enabled boolean,p_reason text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog set lock_timeout='20s' as $$
declare actor uuid; old_state private.mixed_points_branch_runtime; prior private.mixed_points_runtime_commands;
  payload jsonb; blockers jsonb; result jsonb;
begin
  actor:=private.require_owner_tax_branch(p_branch);
  if p_request is null or p_earning_enabled is null or p_redemption_enabled is null
     or length(trim(coalesce(p_reason,''))) not between 5 and 500 then
    raise exception 'Exact branch loyalty settings and reason required' using errcode='22023';
  end if;
  payload:=jsonb_build_object('branch',p_branch,'earning_enabled',p_earning_enabled,
    'redemption_enabled',p_redemption_enabled,'reason',trim(p_reason));
  perform pg_advisory_xact_lock(hashtextextended('mixed-points-runtime-command:'||p_request,0));
  select * into prior from private.mixed_points_runtime_commands where request_id=p_request;
  if found then
    if prior.actor_id<>actor then raise exception 'Runtime request unavailable' using errcode='42501'; end if;
    if prior.payload<>payload then raise exception 'Immutable runtime request' using errcode='22023'; end if;
    return prior.result;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('mixed-points-runtime-branch:'||p_branch,0));
  insert into private.mixed_points_branch_runtime(branch_id) values(p_branch) on conflict(branch_id) do nothing;
  select * into strict old_state from private.mixed_points_branch_runtime where branch_id=p_branch for update;
  blockers:=private.mixed_points_runtime_blockers(p_branch,p_earning_enabled,p_redemption_enabled);
  if not p_redemption_enabled and old_state.redemption_enabled and exists(
    select 1 from private.mixed_points_reservations r
    join private.mixed_points_wallets w on w.wallet_id=r.wallet_id
    where w.branch_id=p_branch and private.mixed_points_hold_live(r.request_id)
  ) then blockers:=blockers||jsonb_build_array('release_live_redemption_holds_first'); end if;
  -- Recheck the live owner session and branch after waiting for the lock.
  perform private.require_owner_tax_branch(p_branch);
  if jsonb_array_length(blockers)=0 then
    update private.mixed_points_branch_runtime
      set earning_enabled=p_earning_enabled,redemption_enabled=p_redemption_enabled,
          changed_by=actor,change_reason=trim(p_reason),last_request_id=p_request,updated_at=clock_timestamp()
      where branch_id=p_branch;
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data)
      values(actor::text,actor,'owner_mixed_points_runtime_changed','mixed_points_runtime',p_branch::text,p_branch,
        jsonb_build_object('earning_enabled',old_state.earning_enabled,'redemption_enabled',old_state.redemption_enabled),
        jsonb_build_object('earning_enabled',p_earning_enabled,'redemption_enabled',p_redemption_enabled,'reason',trim(p_reason)));
    result:=jsonb_build_object('applied',true,'branch_id',p_branch,'earning_enabled',p_earning_enabled,
      'redemption_enabled',p_redemption_enabled,'blockers','[]'::jsonb);
  else
    result:=jsonb_build_object('applied',false,'branch_id',p_branch,'earning_enabled',old_state.earning_enabled,
      'redemption_enabled',old_state.redemption_enabled,'blockers',blockers);
  end if;
  insert into private.mixed_points_runtime_commands(request_id,actor_id,payload,result)
    values(p_request,actor,payload,result);
  return result;
end $$;

create function public.set_owner_mixed_points_runtime(
  p_request uuid,p_branch uuid,p_earning_enabled boolean,p_redemption_enabled boolean,p_reason text
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.set_owner_mixed_points_runtime(p_request,p_branch,p_earning_enabled,p_redemption_enabled,p_reason)
$$;
revoke all on function private.set_owner_mixed_points_runtime(uuid,uuid,boolean,boolean,text),
  public.set_owner_mixed_points_runtime(uuid,uuid,boolean,boolean,text),
  private.mixed_points_runtime_blockers(uuid,boolean,boolean) from public,anon,authenticated,service_role;
grant execute on function private.set_owner_mixed_points_runtime(uuid,uuid,boolean,boolean,text),
  public.set_owner_mixed_points_runtime(uuid,uuid,boolean,boolean,text) to authenticated;

-- Preserve the independently controlled runtime state when only future terms
-- are edited. The historic owner audit entry must report the actual state.
do $$
declare source text; changed text;
begin
  source:=pg_get_functiondef('private.save_owner_mixed_points_policy(uuid,uuid,integer,jsonb,text)'::regprocedure);
  changed:=replace(source,$old$'earning_enabled',false,'redemption_enabled',false$old$,
    $new$'earning_enabled',private.mixed_points_branch_earning_enabled(p_branch),'redemption_enabled',private.mixed_points_branch_redemption_enabled(p_branch)$new$);
  if changed=source then raise exception 'Owner policy save runtime audit projection not found'; end if;
  execute changed;
end $$;

-- Existing customer point views subscribe to private per-customer broadcasts.
-- Send a fresh read hint to each linked wallet whenever branch runtime changes.
alter table private.mixed_points_hint_intents
  drop constraint mixed_points_hint_intents_event_kind_check;
alter table private.mixed_points_hint_intents
  add constraint mixed_points_hint_intents_event_kind_check
  check(event_kind in('earned','reserved','released','collected','restored','offset','refund_review','review_decided','link_changed','contact_changed','runtime_changed'));
create function private.mixed_points_branch_runtime_hint() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare w record;
begin
  if new.earning_enabled is not distinct from old.earning_enabled
     and new.redemption_enabled is not distinct from old.redemption_enabled then return new; end if;
  for w in select wallet_id from private.mixed_points_wallets where branch_id=new.branch_id loop
    perform private.queue_mixed_points_hint(w.wallet_id,'runtime_changed',new.last_request_id);
  end loop;
  return new;
end $$;
revoke all on function private.mixed_points_branch_runtime_hint() from public,anon,authenticated,service_role;
create trigger mixed_points_branch_runtime_customer_hint
  after update of earning_enabled,redemption_enabled on private.mixed_points_branch_runtime
  for each row execute function private.mixed_points_branch_runtime_hint();

-- Add an optional, explicit percentage-of-paid-service earning mode while
-- preserving old frozen policies as per-unit policies.
do $$
declare source text; changed text; old_fields text; new_fields text; old_rates text; new_rates text;
  old_numeric text; new_numeric text; old_validation text; new_validation text;
begin
  source:=pg_get_functiondef('private.validate_mixed_points_rules(uuid,jsonb)'::regprocedure);
  old_fields:=$old$fields text[]:=array['unit','point_value_basis','point_value_egp','minimum_points','maximum_points','minimum_invoice_egp','maximum_discount_egp','maximum_discount_percent','allow_walk_in','allow_booking','allow_coupon','allow_offer','allow_manual_discount','eligible_item_ids','earning_rates','cancellation','refunded_contribution'];$old$;
  new_fields:=$new$fields text[]:=array['unit','point_value_basis','point_value_egp','minimum_points','maximum_points','minimum_invoice_egp','maximum_discount_egp','maximum_discount_percent','allow_walk_in','allow_booking','allow_coupon','allow_offer','allow_manual_discount','eligible_item_ids','earning_rates','earning_mode','earning_percentage','maximum_earned_points_per_unit','cancellation','refunded_contribution'];$new$;
  changed:=replace(source,old_fields,new_fields);
  old_numeric:=$old$foreach k in array array['point_value_egp','minimum_points','maximum_points','minimum_invoice_egp','maximum_discount_egp','maximum_discount_percent']loop$old$;
  new_numeric:=$new$foreach k in array array['point_value_egp','minimum_points','maximum_points','minimum_invoice_egp','maximum_discount_egp','maximum_discount_percent','earning_percentage','maximum_earned_points_per_unit']loop$new$;
  changed:=replace(changed,old_numeric,new_numeric);
  old_validation:=$old$or(p_rules->>'maximum_discount_percent')::numeric>100 or round((p_rules->>'maximum_discount_percent')::numeric,4)<>(p_rules->>'maximum_discount_percent')::numeric then raise exception 'Explicit valid point value, integer range and discount ceiling required'using errcode='22023';end if;$old$;
  new_validation:=$new$or(p_rules->>'maximum_discount_percent')::numeric>100 or round((p_rules->>'maximum_discount_percent')::numeric,4)<>(p_rules->>'maximum_discount_percent')::numeric
 or coalesce(p_rules->>'earning_mode','') not in('per_completed_unit','percentage_of_paid_service')
 or (p_rules->>'earning_percentage')::numeric>100 or round((p_rules->>'earning_percentage')::numeric,4)<>(p_rules->>'earning_percentage')::numeric
 or (p_rules->>'maximum_earned_points_per_unit')!~'^[1-9][0-9]{0,6}$' or (p_rules->>'maximum_earned_points_per_unit')::numeric>1000000
 then raise exception 'Explicit valid point value, earning mode, rate and limits required'using errcode='22023';end if;$new$;
  changed:=replace(changed,old_validation,new_validation);
  old_rates:=$old$if jsonb_typeof(p_rules->'eligible_item_ids')<>'array'or jsonb_array_length(p_rules->'eligible_item_ids')not between 1 and 1000
 or jsonb_typeof(p_rules->'earning_rates')<>'array'or jsonb_array_length(p_rules->'earning_rates')not between 1 and 1000 then raise exception 'Actual eligible items and service earning rates required'using errcode='22023';end if;$old$;
  new_rates:=$new$if jsonb_typeof(p_rules->'eligible_item_ids')<>'array'or jsonb_array_length(p_rules->'eligible_item_ids')not between 1 and 1000
 or jsonb_typeof(p_rules->'earning_rates')<>'array'
 or (p_rules->>'earning_mode'='per_completed_unit' and jsonb_array_length(p_rules->'earning_rates')not between 1 and 1000)
 or (p_rules->>'earning_mode'='percentage_of_paid_service' and jsonb_array_length(p_rules->'earning_rates')<>0)
 then raise exception 'Actual eligible items and mode-matched earning rates required'using errcode='22023';end if;$new$;
  changed:=replace(changed,old_rates,new_rates);
  if changed=source or changed not like '%maximum_earned_points_per_unit%' or changed not like '%percentage_of_paid_service%' then
    raise exception 'Points policy validator transformation did not match the reviewed base';
  end if;
  execute changed;

  source:=pg_get_functiondef('private.reconcile_mixed_points_earning(text,uuid)'::regprocedure);
  old_validation:=$old$select(value->>'points_per_completed_unit')::bigint into points from jsonb_array_elements(policy.rules->'earning_rates')where value->>'item_id'=work.item_id::text;$old$;
  new_validation:=$new$if policy.rules->>'earning_mode'='percentage_of_paid_service' then
   points:=least((policy.rules->>'maximum_earned_points_per_unit')::bigint,
     floor(work.allocated_payable*(policy.rules->>'earning_percentage')::numeric/100/(policy.rules->>'point_value_egp')::numeric)::bigint);
  else
   select(value->>'points_per_completed_unit')::bigint into points from jsonb_array_elements(policy.rules->'earning_rates')where value->>'item_id'=work.item_id::text;
   points:=least(points,(policy.rules->>'maximum_earned_points_per_unit')::bigint);
  end if;$new$;
  changed:=replace(source,old_validation,new_validation);
  if changed=source then raise exception 'Points percentage earning calculation insertion point not found'; end if;
  execute changed;

  source:=pg_get_functiondef('private.get_owner_mixed_points_policy(uuid)'::regprocedure);
  old_validation:=$old$'earning_enabled',false,'redemption_enabled',false,'legacy_balance_conversion_supported',false,'service_completion_and_verified_payment_required',true$old$;
  new_validation:=$new$'earning_enabled',private.mixed_points_branch_earning_enabled(p_branch),'redemption_enabled',private.mixed_points_branch_redemption_enabled(p_branch),'legacy_balance_conversion_supported',false,'service_completion_and_verified_payment_required',true,'activation_supported',true,'activation_blockers',private.mixed_points_runtime_blockers(p_branch,true,false),'redemption_activation_blockers',private.mixed_points_runtime_blockers(p_branch,true,true)$new$;
  changed:=replace(source,old_validation,new_validation);
  if changed=source then raise exception 'Owner points policy runtime projection not found'; end if;
  execute changed;

  source:=pg_get_functiondef('private.get_my_mixed_points_earnings()'::regprocedure);
  old_validation:=$old$'point_value_egp',p.rules->'point_value_egp','point_value_basis',p.rules->'point_value_basis')order by a.branch_id,a.wallet_id,p.version),'[]'::jsonb)into buckets$old$;
  new_validation:=$new$'point_value_egp',p.rules->'point_value_egp','point_value_basis',p.rules->'point_value_basis','redemption_enabled',private.mixed_points_branch_redemption_enabled(a.branch_id) and jsonb_array_length(private.mixed_points_runtime_blockers(a.branch_id,true,true))=0 and exists(select 1 from private.mixed_points_verbal_policy_current c join private.mixed_points_verbal_policy_versions v on v.request_id=c.version_id where c.branch_id=a.branch_id and v.allowed))order by a.branch_id,a.wallet_id,p.version),'[]'::jsonb)into buckets$new$;
  changed:=replace(source,old_validation,new_validation);
  if changed=source then raise exception 'Customer points bucket projection not found'; end if;
  old_validation:=$old$'redemption_available',false,'legacy_converted',false$old$;
  new_validation:=$new$'redemption_available',exists(select 1 from jsonb_array_elements(buckets) b where b->>'redemption_enabled'='true'),'legacy_converted',false$new$;
  changed:=replace(changed,old_validation,new_validation);
  if changed=source then raise exception 'Customer points redemption projection not found'; end if;
  execute changed;

  source:=pg_get_functiondef('private.capture_mixed_points_invoice_terms()'::regprocedure);
  changed:=replace(source,'enabled:=private.mixed_points_branch_earning_enabled(new.branch_id);',
    'enabled:=private.mixed_points_branch_earning_enabled(new.branch_id) and jsonb_array_length(private.mixed_points_runtime_blockers(new.branch_id,true,false))=0;');
  if changed=source then raise exception 'Points capture must recheck current tax readiness'; end if;
  execute changed;

  source:=pg_get_functiondef('private.reconcile_mixed_points_earning(text,uuid)'::regprocedure);
  changed:=replace(source,'enabled:=private.mixed_points_branch_earning_enabled(terms.branch_id);',
    'enabled:=private.mixed_points_branch_earning_enabled(terms.branch_id) and jsonb_array_length(private.mixed_points_runtime_blockers(terms.branch_id,true,false))=0;');
  if changed=source then raise exception 'Points reconcile must recheck current tax readiness'; end if;
  execute changed;

  source:=pg_get_functiondef('private.get_cashier_mixed_points_context(uuid,uuid)'::regprocedure);
  changed:=replace(source,'not private.mixed_points_branch_redemption_enabled(p_branch)',
    'not private.mixed_points_branch_redemption_enabled(p_branch) or jsonb_array_length(private.mixed_points_runtime_blockers(p_branch,true,true))>0 ');
  if changed=source then raise exception 'Cashier points context must recheck current tax readiness'; end if;
  execute changed;

  source:=pg_get_functiondef('private.require_cashier_points_enabled(uuid)'::regprocedure);
  changed:=replace(source,'if not private.mixed_points_branch_redemption_enabled(p_branch) then',
    'if not private.mixed_points_branch_redemption_enabled(p_branch) or jsonb_array_length(private.mixed_points_runtime_blockers(p_branch,true,true))>0 then');
  if changed=source then raise exception 'Cashier point actions must recheck current tax readiness'; end if;
  execute changed;
end $$;

notify pgrst,'reload schema';
commit;
