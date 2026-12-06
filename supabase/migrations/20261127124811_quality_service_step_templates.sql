begin;

-- Add service-specific checklist versions alongside the branch-wide policy.
-- Existing policy rows and start snapshots stay unchanged; the new version is
-- selected only when a service starts after this migration.
create table private.service_quality_service_templates(
  request_id uuid primary key,
  branch_id uuid not null references public.business_branches(branch_id),
  service_item_id uuid not null references public.business_catalog_items(item_id),
  version integer not null check(version>0),
  actor_id uuid not null references auth.users(id),
  payload jsonb not null,
  enabled boolean not null,
  items jsonb not null,
  reason text not null,
  created_at timestamptz not null default clock_timestamp(),
  unique(branch_id,service_item_id,version)
);
alter table private.service_quality_service_templates enable row level security;
revoke all on private.service_quality_service_templates from public,anon,authenticated,service_role;
create trigger service_quality_service_template_immutable
before update or delete on private.service_quality_service_templates
for each row execute function private.quality_immutable();

alter table private.service_quality_bindings
  add column service_item_id uuid references public.business_catalog_items(item_id),
  add column service_policy_request uuid references private.service_quality_service_templates(request_id),
  add column step_tracking_required boolean not null default false;
alter table private.service_quality_bindings drop constraint service_quality_bindings_check;
alter table private.service_quality_bindings add constraint service_quality_binding_policy_required
  check(not required or policy_request is not null or service_policy_request is not null);
alter table private.service_quality_checks
  add column step_events jsonb not null default '[]'::jsonb
  check(jsonb_typeof(step_events)='array');

create function private.quality_service_id(o public.business_orders)
returns uuid language sql stable security definer set search_path=pg_catalog as $$
  select coalesce(
    (select w.item_id from private.cashier_service_worklines w where w.order_id=o.order_id),
    (select s.service_id from private.offline_walk_in_subjects s where s.order_id=o.order_id),
    (select b.catalog_item_id from public.bookings b where b.id=o.booking_id)
  )
$$;

create function private.get_quality_service_options(p_branch uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  perform private.quality_actor(p_branch,true);
  select coalesce(jsonb_agg(jsonb_build_object(
    'service_item_id',c.item_id,'name',c.name,'name_en',c.name_en,
    'version',coalesce(t.version,0),'enabled',coalesce(t.enabled,false)
  ) order by c.name,c.item_id),'[]'::jsonb)
  into result
  from public.business_catalog_items c
  left join lateral (
    select version,enabled from private.service_quality_service_templates
    where branch_id=p_branch and service_item_id=c.item_id
    order by version desc limit 1
  ) t on true
  where c.branch_id=p_branch and c.item_type='service' and c.is_active;
  return jsonb_build_object('branch_id',p_branch,'services',result);
end$$;

create function private.get_quality_service_template(p_branch uuid,p_service uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare t private.service_quality_service_templates; c public.business_catalog_items;
begin
  perform private.quality_actor(p_branch,true);
  select * into c from public.business_catalog_items
   where item_id=p_service and branch_id=p_branch and item_type='service' and is_active;
  if not found then raise exception 'Service template unavailable' using errcode='42501'; end if;
  select * into t from private.service_quality_service_templates
   where branch_id=p_branch and service_item_id=p_service order by version desc limit 1;
  return jsonb_build_object('branch_id',p_branch,'service_item_id',p_service,
    'service_name',c.name,'service_name_en',c.name_en,
    'version',coalesce(t.version,0),'enabled',coalesce(t.enabled,false),
    'items',coalesce(t.items,'[]'::jsonb),'reason',t.reason,
    'created_at',t.created_at,'future_starts_only',true);
end$$;

create function private.save_quality_service_template(
  p_request uuid,p_branch uuid,p_service uuid,p_expected_version integer,
  p_enabled boolean,p_items jsonb,p_reason text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; prior private.service_quality_service_templates; latest integer;
  entry jsonb; ids text[]:='{}'::text[]; body jsonb; c public.business_catalog_items;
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
      or (select count(*) from jsonb_object_keys(entry))<>3
      or not(entry ?& array['id','ar','en'])
      or jsonb_typeof(entry->'id') is distinct from 'string'
      or jsonb_typeof(entry->'ar') is distinct from 'string'
      or jsonb_typeof(entry->'en') is distinct from 'string'
      or (entry->>'id') !~ '^[a-z][a-z0-9_]{0,39}$'
      or length(trim(entry->>'ar')) not between 1 and 200
      or length(trim(entry->>'en')) not between 1 and 200
      or entry->>'id'=any(ids) then
      raise exception 'Unique bilingual service steps required' using errcode='22023';
    end if;
    ids:=array_append(ids,entry->>'id');
  end loop;
  body:=jsonb_build_object('branch',p_branch,'service',p_service,
    'expected_version',p_expected_version,'enabled',p_enabled,'items',p_items,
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
    version,actor_id,payload,enabled,items,reason)
  values(p_request,p_branch,p_service,latest+1,actor,body,p_enabled,p_items,trim(p_reason));
  return jsonb_build_object('request_id',p_request,'version',latest+1,'replayed',false);
end$$;

create function private.quality_crew_ids(o public.business_orders)
returns uuid[] language sql stable security definer set search_path=pg_catalog as $$
  select coalesce(array_agg(distinct crew.staff_id order by crew.staff_id),'{}'::uuid[])
  from (
    select unnest(coalesce(o.assigned_staff_ids,'{}'::uuid[])) staff_id
    union select unnest(coalesce((select b.assigned_staff_ids from public.bookings b where b.id=o.booking_id),'{}'::uuid[]))
    union select unnest(coalesce((select s.staff_ids from private.offline_walk_in_subjects s where s.order_id=o.order_id),'{}'::uuid[]))
    union select c.staff_id from private.cashier_service_commissions c where c.order_id=o.order_id
  ) crew
$$;

create or replace function private.quality_start_snapshot()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare branch_policy private.service_quality_policies; service_template private.service_quality_service_templates;
  service_id uuid; required_now boolean; steps jsonb; branch_policy_id uuid; service_policy_id uuid;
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
    else
      select * into branch_policy from private.service_quality_policies
       where branch_id=new.branch_id order by version desc limit 1;
      required_now:=coalesce(branch_policy.enabled,false);
      steps:=case when coalesce(branch_policy.enabled,false) then branch_policy.items else '[]'::jsonb end;
      branch_policy_id:=branch_policy.request_id;
    end if;
    insert into private.service_quality_bindings(order_id,branch_id,policy_request,required,items,
      service_item_id,service_policy_request,step_tracking_required)
    values(new.order_id,new.branch_id,branch_policy_id,required_now,coalesce(steps,'[]'::jsonb),
      service_id,service_policy_id,required_now);
  end if;
  return new;
end$$;

create or replace function private.quality_completion_guard()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare binding private.service_quality_bindings;
begin
  if old.status is distinct from new.status and new.status in('completed','delivered') then
    select * into binding from private.service_quality_bindings where order_id=new.order_id;
    if found and binding.required and not exists(
      select 1 from private.service_quality_checks c
       where c.order_id=new.order_id and c.passed
         and c.crew_snapshot=private.quality_crew(new)
         and (not binding.step_tracking_required or (
           jsonb_array_length(c.step_events)=jsonb_array_length(binding.items)
           and not exists(select 1 from jsonb_array_elements(c.step_events) e
             where not (e ?& array['item_id','worker_id','recorded_by','recorded_at','passed'])
               or e->>'passed'<>'true'
               or not exists(select 1 from jsonb_array_elements(binding.items) i where i->>'id'=e->>'item_id')
               or (e->>'worker_id')::uuid<>all(private.quality_crew_ids(new)))
         ))
    ) then raise exception 'Required quality checklist and assigned step evidence must pass for the current crew' using errcode='55000'; end if;
  end if;
  return new;
end$$;

create or replace function private.get_service_quality(p_order uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare o public.business_orders; b private.service_quality_bindings; checks jsonb; crew jsonb;
begin
  o:=private.quality_work_order(p_order);
  select * into b from private.service_quality_bindings where order_id=o.order_id;
  select coalesce(jsonb_agg(jsonb_build_object('id',s.user_id,'name',s.full_name) order by s.full_name,s.user_id),'[]'::jsonb)
    into crew from public.staff_profiles s
   where s.is_active and s.user_id=any(private.quality_crew_ids(o))
     and (s.role='owner' or exists(select 1 from public.staff_branch_access a
       where a.user_id=s.user_id and a.branch_id=b.branch_id));
  select coalesce(jsonb_agg(v order by inspection_number desc),'[]'::jsonb) into checks
    from (select jsonb_build_object('request_id',c.request_id,'passed',c.passed,
      'answers',c.payload->'answers','note',c.payload->'note','step_events',c.step_events,
      'actor_id',c.actor_id,'created_at',c.created_at,
      'current_crew',c.crew_snapshot=private.quality_crew(o)) v,c.inspection_number
      from private.service_quality_checks c where c.order_id=o.order_id
      order by c.inspection_number desc limit 25) s;
  return jsonb_build_object('order_id',o.order_id,'status',o.status,
    'start_snapshot_exists',b.order_id is not null,'required',coalesce(b.required,false),
    'items',coalesce(b.items,'[]'::jsonb),'policy_request',b.policy_request,
    'service_item_id',b.service_item_id,'service_policy_request',b.service_policy_request,
    'step_tracking_required',coalesce(b.step_tracking_required,false),'crew',crew,
    'can_submit',coalesce(b.required,false) and o.status='quality_check','checks',checks);
end$$;

create function private.submit_service_quality_steps(
  p_request uuid,p_order uuid,p_answers jsonb,p_step_workers jsonb,p_note text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare o public.business_orders; b private.service_quality_bindings; prior private.service_quality_checks;
  item jsonb; worker uuid; workers uuid[]; payload jsonb; events jsonb:='[]'::jsonb;
  passed boolean; record_time timestamptz; worker_name text;
begin
  o:=private.quality_work_order(p_order);
  if p_request is null or jsonb_typeof(p_answers) is distinct from 'object'
    or jsonb_typeof(p_step_workers) is distinct from 'object' or length(coalesce(p_note,''))>1000 then
    raise exception 'Step results and assigned worker are required for every item' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('quality-command:'||p_request::text,0));
  select * into o from public.business_orders where order_id=p_order for update;
  perform private.quality_work_order(p_order);
  payload:=jsonb_build_object('order',p_order,'answers',p_answers,'step_workers',p_step_workers,'note',trim(coalesce(p_note,'')));
  select * into prior from private.service_quality_checks where request_id=p_request;
  if found then
    if prior.actor_id<>auth.uid() or prior.payload<>payload then raise exception 'Quality command conflicts' using errcode='22023'; end if;
    return jsonb_build_object('request_id',prior.request_id,'passed',prior.passed,
      'step_count',jsonb_array_length(prior.step_events));
  end if;
  select * into b from private.service_quality_bindings where order_id=p_order;
  if not found or not b.required or not b.step_tracking_required or o.status<>'quality_check' then
    raise exception 'Required active service quality step phase expected' using errcode='55000';
  end if;
  if (select count(*) from jsonb_object_keys(p_answers))<>jsonb_array_length(b.items)
     or (select count(*) from jsonb_object_keys(p_step_workers))<>jsonb_array_length(b.items)
     or exists(select 1 from jsonb_array_elements(b.items) i
       where jsonb_typeof(p_answers->(i->>'id')) is distinct from 'boolean'
          or jsonb_typeof(p_step_workers->(i->>'id')) is distinct from 'string') then
    raise exception 'Every frozen checklist item requires one answer and assigned crew worker' using errcode='22023';
  end if;
  workers:=private.quality_crew_ids(o);
  for item in select value from jsonb_array_elements(b.items) loop
    begin worker:=(p_step_workers->>(item->>'id'))::uuid;
    exception when others then raise exception 'Invalid worker assignment for quality step' using errcode='22023'; end;
    if not(worker=any(workers)) or not exists(select 1 from public.staff_profiles s
      where s.user_id=worker and s.is_active
        and (s.role='owner' or exists(select 1 from public.staff_branch_access a
          where a.user_id=s.user_id and a.branch_id=b.branch_id))) then
      raise exception 'Quality step worker must be active and assigned to this service' using errcode='42501';
    end if;
    select full_name into strict worker_name from public.staff_profiles
     where user_id=worker and is_active;
    record_time:=clock_timestamp();
    events:=events||jsonb_build_array(jsonb_build_object(
      'item_id',item->>'id','passed',(p_answers->>(item->>'id'))::boolean,
      'worker_id',worker,'worker_name',worker_name,
      'recorded_by',auth.uid(),'recorded_at',record_time));
  end loop;
  select bool_and(value='true'::jsonb) into passed from jsonb_each(p_answers);
  insert into private.service_quality_checks(request_id,order_id,actor_id,payload,passed,crew_snapshot,step_events)
  values(p_request,p_order,auth.uid(),payload,passed,private.quality_crew(o),events);
  return jsonb_build_object('request_id',p_request,'passed',passed,
    'step_count',jsonb_array_length(events));
end$$;

create function public.get_quality_service_options(p_branch uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.get_quality_service_options(p_branch)
$$;
create function public.get_quality_service_template(p_branch uuid,p_service uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.get_quality_service_template(p_branch,p_service)
$$;
create function public.save_quality_service_template(
  p_request uuid,p_branch uuid,p_service uuid,p_expected_version integer,
  p_enabled boolean,p_items jsonb,p_reason text
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.save_quality_service_template(p_request,p_branch,p_service,p_expected_version,p_enabled,p_items,p_reason)
$$;
create function public.submit_service_quality_steps(
  p_request uuid,p_order uuid,p_answers jsonb,p_step_workers jsonb,p_note text
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.submit_service_quality_steps(p_request,p_order,p_answers,p_step_workers,p_note)
$$;

revoke all on function private.quality_service_id(public.business_orders),
  private.get_quality_service_options(uuid),private.get_quality_service_template(uuid,uuid),
  private.save_quality_service_template(uuid,uuid,uuid,integer,boolean,jsonb,text),
  private.quality_crew_ids(public.business_orders),private.submit_service_quality_steps(uuid,uuid,jsonb,jsonb,text),
  public.get_quality_service_options(uuid),public.get_quality_service_template(uuid,uuid),
  public.save_quality_service_template(uuid,uuid,uuid,integer,boolean,jsonb,text),
  public.submit_service_quality_steps(uuid,uuid,jsonb,jsonb,text)
from public,anon,authenticated,service_role;
grant execute on function private.get_quality_service_options(uuid),private.get_quality_service_template(uuid,uuid),
  private.save_quality_service_template(uuid,uuid,uuid,integer,boolean,jsonb,text),
  private.submit_service_quality_steps(uuid,uuid,jsonb,jsonb,text),
  public.get_quality_service_options(uuid),public.get_quality_service_template(uuid,uuid),
  public.save_quality_service_template(uuid,uuid,uuid,integer,boolean,jsonb,text),
  public.submit_service_quality_steps(uuid,uuid,jsonb,jsonb,text) to authenticated;

commit;
