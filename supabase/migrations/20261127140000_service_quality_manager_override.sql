begin;

-- Service checklist safety classification is frozen at the same time as the
-- service checklist. NULL means a legacy checklist whose every step is
-- mandatory and safety critical.
alter table private.service_quality_service_templates
  add column safety_critical_ids text[];
alter table private.service_quality_bindings
  add column safety_critical_ids text[];

create table private.service_quality_overrides(
  request_id uuid primary key,
  check_request_id uuid not null unique references private.service_quality_checks(request_id),
  order_id uuid not null references public.business_orders(order_id),
  branch_id uuid not null references public.business_branches(branch_id),
  service_item_id uuid not null references public.business_catalog_items(item_id),
  service_policy_request uuid not null references private.service_quality_service_templates(request_id),
  actor_id uuid not null references auth.users(id),
  actor_role text not null check(actor_role in('owner','manager')),
  actor_name_snapshot text not null check(length(trim(actor_name_snapshot)) between 1 and 120),
  step_ids text[] not null check(cardinality(step_ids) between 1 and 30),
  reason text not null check(length(trim(reason)) between 5 and 500),
  payload jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.service_quality_overrides enable row level security;
revoke all on private.service_quality_overrides from public,anon,authenticated,service_role;
create trigger service_quality_override_immutable
before update or delete on private.service_quality_overrides
for each row execute function private.quality_immutable();

create or replace function private.can_override_service_quality(p_branch uuid)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select auth.uid() is not null
    and private.has_live_invoice_session()
    and coalesce(private.can_access_branch(p_branch),false)
    and exists(
      select 1 from public.staff_profiles s
       where s.user_id=auth.uid() and s.is_active
         and (s.role='owner' or (s.role='manager'
           and s.permissions->>'service_quality_override'='true'))
    )
$$;

-- Add one explicit manager permission. Role names alone never grant override.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.staff_admin_apply(uuid,text,jsonb)'::regprocedure);
  old_fragment:=$old$x.key not in ('booking_management','cashier','cancel','financial_reports','inventory','invoice_discount','loyalty_redemption_approval','manage_expenses','manager_discount_approval','refunds','vip_reception') or jsonb_typeof(x.value)<>'boolean'$old$;
  new_fragment:=$new$x.key not in ('booking_management','cashier','cancel','financial_reports','inventory','invoice_discount','loyalty_redemption_approval','manage_expenses','manager_discount_approval','refunds','service_quality_override','vip_reception') or jsonb_typeof(x.value)<>'boolean'$new$;
  if position(old_fragment in d)=0 then
    raise exception 'Staff permission allowlist changed; review before adding quality override';
  end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

create or replace function private.save_quality_service_template(
  p_request uuid,p_branch uuid,p_service uuid,p_expected_version integer,
  p_enabled boolean,p_items jsonb,p_reason text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; prior private.service_quality_service_templates; latest integer;
  entry jsonb; ids text[]:='{}'::text[]; critical_ids text[]:='{}'::text[];
  normalized_items jsonb:='[]'::jsonb; body jsonb; c public.business_catalog_items;
begin
  actor:=private.quality_actor(p_branch,true);
  if p_request is null or p_service is null or p_expected_version is null or p_expected_version<0
    or p_enabled is null or length(trim(coalesce(p_reason,''))) not between 5 and 500
    or jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)>30
    or (p_enabled and jsonb_array_length(p_items)=0) then
    raise exception 'Service checklist, expected version and reason required' using errcode='22023';
  end if;
  select * into c from public.business_catalog_items
   where item_id=p_service and branch_id=p_branch and item_type='service' and is_active for share;
  if not found then raise exception 'Active service in the selected branch required' using errcode='42501'; end if;
  for entry in select value from jsonb_array_elements(p_items) loop
    if jsonb_typeof(entry) is distinct from 'object'
      or (select count(*) from jsonb_object_keys(entry)) not in (3,4)
      or not(entry ?& array['id','ar','en'])
      or exists(select 1 from jsonb_object_keys(entry) k where k not in ('id','ar','en','safety_critical'))
      or jsonb_typeof(entry->'id') is distinct from 'string'
      or jsonb_typeof(entry->'ar') is distinct from 'string'
      or jsonb_typeof(entry->'en') is distinct from 'string'
      or (entry ? 'safety_critical' and jsonb_typeof(entry->'safety_critical') is distinct from 'boolean')
      or (entry->>'id') !~ '^[a-z][a-z0-9_]{0,39}$'
      or length(trim(entry->>'ar')) not between 1 and 200
      or length(trim(entry->>'en')) not between 1 and 200
      or entry->>'id'=any(ids) then
      raise exception 'Unique bilingual service steps with a valid safety classification required' using errcode='22023';
    end if;
    ids:=array_append(ids,entry->>'id');
    if coalesce((entry->>'safety_critical')::boolean,true) then
      critical_ids:=array_append(critical_ids,entry->>'id');
    end if;
    normalized_items:=normalized_items||jsonb_build_array(jsonb_build_object(
      'id',entry->>'id','ar',trim(entry->>'ar'),'en',trim(entry->>'en'),
      'safety_critical',coalesce((entry->>'safety_critical')::boolean,true)));
  end loop;
  body:=jsonb_build_object('branch',p_branch,'service',p_service,
    'expected_version',p_expected_version,'enabled',p_enabled,'items',normalized_items,
    'reason',trim(p_reason));
  perform pg_advisory_xact_lock(hashtextextended('quality-service-command:'||p_request::text,0));
  select * into prior from private.service_quality_service_templates where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.payload<>body then
      raise exception 'Service checklist command conflicts' using errcode='22023';
    end if;
    return jsonb_build_object('request_id',prior.request_id,'version',prior.version,'replayed',true);
  end if;
  perform pg_advisory_xact_lock(hashtextextended('quality-service-policy:'||p_branch::text||':'||p_service::text,0));
  select coalesce(max(version),0) into latest from private.service_quality_service_templates
   where branch_id=p_branch and service_item_id=p_service;
  if latest<>p_expected_version then raise exception 'Service checklist version changed' using errcode='40001'; end if;
  insert into private.service_quality_service_templates(request_id,branch_id,service_item_id,
    version,actor_id,payload,enabled,items,reason,safety_critical_ids)
  values(p_request,p_branch,p_service,latest+1,actor,body,p_enabled,normalized_items,trim(p_reason),critical_ids);
  return jsonb_build_object('request_id',p_request,'version',latest+1,'replayed',false);
end$$;

create or replace function private.quality_start_snapshot()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare branch_policy private.service_quality_policies; service_template private.service_quality_service_templates;
  service_id uuid; required_now boolean; steps jsonb; branch_policy_id uuid; service_policy_id uuid;
  safety_ids text[];
begin
  if new.order_type='service' and old.status is distinct from new.status and new.status='in_progress'
     and not exists(select 1 from private.service_quality_bindings where order_id=new.order_id) then
    service_id:=private.quality_service_id(new);
    perform pg_advisory_xact_lock(hashtextextended('quality-policy:'||new.branch_id::text,0));
    if service_id is not null then
      perform pg_advisory_xact_lock(hashtextextended('quality-service-policy:'||new.branch_id::text||':'||service_id::text,0));
      select * into service_template from private.service_quality_service_templates
       where branch_id=new.branch_id and service_item_id=service_id order by version desc limit 1;
    end if;
    if service_template.request_id is not null then
      required_now:=service_template.enabled;
      steps:=case when service_template.enabled then service_template.items else '[]'::jsonb end;
      service_policy_id:=service_template.request_id;
      safety_ids:=service_template.safety_critical_ids;
    else
      select * into branch_policy from private.service_quality_policies
       where branch_id=new.branch_id order by version desc limit 1;
      required_now:=coalesce(branch_policy.enabled,false);
      steps:=case when coalesce(branch_policy.enabled,false) then branch_policy.items else '[]'::jsonb end;
      branch_policy_id:=branch_policy.request_id;
      -- Branch-wide legacy items are mandatory and cannot be waived.
      safety_ids:=null;
    end if;
    insert into private.service_quality_bindings(order_id,branch_id,policy_request,required,items,
      service_item_id,service_policy_request,step_tracking_required,safety_critical_ids)
    values(new.order_id,new.branch_id,branch_policy_id,required_now,coalesce(steps,'[]'::jsonb),
      service_id,service_policy_id,required_now,safety_ids);
  end if;
  return new;
end$$;

create or replace function private.quality_work_order(p_order uuid)
returns public.business_orders language plpgsql volatile security definer set search_path=pg_catalog as $$
declare o public.business_orders;
begin
  select * into o from public.business_orders where order_id=p_order and order_type='service';
  if not found then raise exception 'Service quality context unavailable' using errcode='42501'; end if;
  perform private.quality_actor(o.branch_id);
  if not coalesce(private.service_work_authorized(o.order_id,'completed'),false)
     and not private.can_override_service_quality(o.branch_id) then
    raise exception 'Assigned service quality or explicit management override permission required' using errcode='42501';
  end if;
  return o;
end$$;

create function private.override_service_quality_steps(
  p_request uuid,p_order uuid,p_check uuid,p_step_ids text[],p_reason text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare o public.business_orders; b private.service_quality_bindings; c private.service_quality_checks;
  prior private.service_quality_overrides; actor uuid; actor_role text; actor_name text;
  normalized_ids text[]; body jsonb; recorded_at timestamptz;
begin
  if p_request is null or p_check is null or p_step_ids is null
    or cardinality(p_step_ids) not between 1 and 30 or array_position(p_step_ids,null) is not null
    or length(trim(coalesce(p_reason,''))) not between 5 and 500 then
    raise exception 'Stable override request, failed steps and reason required' using errcode='22023';
  end if;
  normalized_ids:=array(select distinct x from unnest(p_step_ids) x order by x);
  if cardinality(normalized_ids)<>cardinality(p_step_ids) then
    raise exception 'Duplicate override step is not allowed' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('quality-override-command:'||p_request::text,0));
  o:=private.quality_work_order(p_order);
  select * into o from public.business_orders where order_id=p_order for update;
  perform private.quality_work_order(p_order);
  if not private.can_override_service_quality(o.branch_id) then
    raise exception 'Owner or manager with the explicit quality override permission required' using errcode='42501';
  end if;
  select * into b from private.service_quality_bindings where order_id=p_order for share;
  if not found or not b.required or not b.step_tracking_required or b.service_policy_request is null
     or o.status<>'quality_check' then
    raise exception 'Only an active service-specific quality checklist can receive a management override' using errcode='55000';
  end if;
  select * into c from private.service_quality_checks where request_id=p_check and order_id=p_order for share;
  if not found or c.crew_snapshot<>private.quality_crew(o) or c.passed then
    raise exception 'Current-crew failed quality inspection required' using errcode='55000';
  end if;
  body:=jsonb_build_object('order',p_order,'branch',b.branch_id,'service',b.service_item_id,
    'template',b.service_policy_request,'check',p_check,'step_ids',to_jsonb(normalized_ids),
    'reason',trim(p_reason));
  select * into prior from private.service_quality_overrides where request_id=p_request;
  if found then
    if prior.actor_id<>auth.uid() or prior.payload<>body then
      raise exception 'Quality override command conflicts' using errcode='22023';
    end if;
    return jsonb_build_object('request_id',prior.request_id,'check_request_id',prior.check_request_id,
      'step_ids',to_jsonb(prior.step_ids),'passed',false,'replayed',true,'created_at',prior.created_at);
  end if;
  perform pg_advisory_xact_lock(hashtextextended('quality-override-check:'||p_check::text,0));
  if exists(select 1 from private.service_quality_overrides where check_request_id=p_check) then
    raise exception 'This failed inspection already has an immutable override record' using errcode='23505';
  end if;
  if exists(
    select 1 from unnest(normalized_ids) sid
    where not exists(select 1 from jsonb_array_elements(b.items) i where i->>'id'=sid)
       or b.safety_critical_ids is null or sid=any(b.safety_critical_ids)
       or not exists(select 1 from jsonb_array_elements(c.step_events) e
         where e->>'item_id'=sid and e->>'passed'='false')
  ) then
    raise exception 'Only explicitly non-safety steps that failed this inspection may be overridden' using errcode='42501';
  end if;
  actor:=auth.uid();
  select s.role,s.full_name into actor_role,actor_name from public.staff_profiles s
   where s.user_id=actor and s.is_active
     and (s.role='owner' or (s.role='manager' and s.permissions->>'service_quality_override'='true'));
  if not found or actor_role not in('owner','manager') then
    raise exception 'Owner or explicitly authorized active manager required' using errcode='42501';
  end if;
  insert into private.service_quality_overrides(request_id,check_request_id,order_id,branch_id,
    service_item_id,service_policy_request,actor_id,actor_role,actor_name_snapshot,step_ids,reason,payload)
  values(p_request,p_check,p_order,b.branch_id,b.service_item_id,b.service_policy_request,
    actor,actor_role,actor_name,normalized_ids,trim(p_reason),body)
  returning created_at into recorded_at;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason,created_at)
  values(actor::text,actor,'service_quality_step_override','service_quality_checks',p_check::text,b.branch_id,
    jsonb_build_object('order_id',p_order,'service_item_id',b.service_item_id,
      'service_policy_request',b.service_policy_request,'check_request_id',p_check,
      'step_ids',to_jsonb(normalized_ids),'actor_role',actor_role,
      'actor_name',actor_name,'passed_remains_false',true,'created_at',recorded_at),trim(p_reason),recorded_at);
  return jsonb_build_object('request_id',p_request,'check_request_id',p_check,
    'step_ids',to_jsonb(normalized_ids),'passed',false,'replayed',false,'created_at',recorded_at);
end$$;

create or replace function private.quality_completion_guard()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare binding private.service_quality_bindings;
begin
  if old.status is distinct from new.status and new.status in('completed','delivered') then
    select * into binding from private.service_quality_bindings where order_id=new.order_id;
    if found and binding.required and not exists(
      select 1 from private.service_quality_checks c
       where c.order_id=new.order_id and c.crew_snapshot=private.quality_crew(new)
         and (not binding.step_tracking_required and c.passed
           or binding.step_tracking_required
             and jsonb_array_length(c.step_events)=jsonb_array_length(binding.items)
             and not exists(select 1 from jsonb_array_elements(binding.items) i
               where not exists(select 1 from jsonb_array_elements(c.step_events) e
                 where e->>'item_id'=i->>'id'
                   and e ?& array['item_id','worker_id','recorded_by','recorded_at','passed']
                   and e->>'passed' in('true','false')
                   and (e->>'worker_id')::uuid=any(private.quality_crew_ids(new))
                   and exists(select 1 from public.staff_profiles w where w.user_id=(e->>'worker_id')::uuid and w.is_active
                     and (w.role='owner' or exists(select 1 from public.staff_branch_access a where a.user_id=w.user_id and a.branch_id=binding.branch_id)))
                   and (e->>'passed'='true' or (
                     e->>'passed'='false' and binding.safety_critical_ids is not null
                     and not(i->>'id'=any(binding.safety_critical_ids))
                     and exists(select 1 from private.service_quality_overrides ov
                       where ov.check_request_id=c.request_id and ov.order_id=new.order_id
                         and ov.branch_id=binding.branch_id and ov.service_item_id=binding.service_item_id
                         and ov.service_policy_request=binding.service_policy_request
                         and i->>'id'=any(ov.step_ids) and ov.actor_role in('owner','manager'))
                   ))
               )))
    ) then raise exception 'Required safety steps must pass; only explicitly non-safety failed steps may carry an audited management override' using errcode='55000'; end if;
  end if;
  return new;
end$$;

create or replace function private.get_service_quality(p_order uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare o public.business_orders; b private.service_quality_bindings; checks jsonb; crew jsonb;
  can_override boolean;
begin
  o:=private.quality_work_order(p_order);
  select * into b from private.service_quality_bindings where order_id=o.order_id;
  can_override:=coalesce(private.can_override_service_quality(b.branch_id),false);
  select coalesce(jsonb_agg(jsonb_build_object('id',s.user_id,'name',s.full_name) order by s.full_name,s.user_id),'[]'::jsonb)
    into crew from public.staff_profiles s
   where s.is_active and s.user_id=any(private.quality_crew_ids(o))
     and (s.role='owner' or exists(select 1 from public.staff_branch_access a
       where a.user_id=s.user_id and a.branch_id=b.branch_id));
  select coalesce(jsonb_agg(v order by inspection_number desc),'[]'::jsonb) into checks
    from (
      select jsonb_build_object('request_id',c.request_id,'passed',c.passed,
        'answers',c.payload->'answers','note',c.payload->'note','step_events',c.step_events,
        'actor_id',c.actor_id,'created_at',c.created_at,
        'current_crew',c.crew_snapshot=private.quality_crew(o),
        'override',case when ov.request_id is null then null else jsonb_build_object(
          'actor_id',ov.actor_id,'actor_name',ov.actor_name_snapshot,'actor_role',ov.actor_role,
          'branch_id',ov.branch_id,'service_item_id',ov.service_item_id,'reason',ov.reason,
          'step_ids',to_jsonb(ov.step_ids),'created_at',ov.created_at) end,
        'overrideable_step_ids',case when can_override and o.status='quality_check'
          and c.crew_snapshot=private.quality_crew(o) and b.safety_critical_ids is not null
          then to_jsonb(array(select e->>'item_id' from jsonb_array_elements(c.step_events) e
            where e->>'passed'='false' and not(e->>'item_id'=any(b.safety_critical_ids))
              and not exists(select 1 from private.service_quality_overrides x where x.check_request_id=c.request_id)
            order by e->>'item_id')) else '[]'::jsonb end) v,c.inspection_number
      from private.service_quality_checks c
      left join private.service_quality_overrides ov on ov.check_request_id=c.request_id
      where c.order_id=o.order_id order by c.inspection_number desc limit 25
    ) s;
  return jsonb_build_object('order_id',o.order_id,'status',o.status,
    'start_snapshot_exists',b.order_id is not null,'required',coalesce(b.required,false),
    'items',coalesce(b.items,'[]'::jsonb),'policy_request',b.policy_request,
    'service_item_id',b.service_item_id,'service_policy_request',b.service_policy_request,
    'step_tracking_required',coalesce(b.step_tracking_required,false),'safety_critical_ids',to_jsonb(b.safety_critical_ids),
    'can_override',can_override,'crew',crew,
    'can_submit',coalesce(b.required,false) and o.status='quality_check','checks',checks);
end$$;

create function public.override_service_quality_steps(
  p_request uuid,p_order uuid,p_check uuid,p_step_ids text[],p_reason text
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.override_service_quality_steps(p_request,p_order,p_check,p_step_ids,p_reason)
$$;

revoke all on function private.can_override_service_quality(uuid),
  private.override_service_quality_steps(uuid,uuid,uuid,text[],text),
  public.override_service_quality_steps(uuid,uuid,uuid,text[],text)
from public,anon,authenticated,service_role;
grant execute on function private.can_override_service_quality(uuid),
  private.override_service_quality_steps(uuid,uuid,uuid,text[],text),
  public.override_service_quality_steps(uuid,uuid,uuid,text[],text) to authenticated;

notify pgrst,'reload schema';
commit;
