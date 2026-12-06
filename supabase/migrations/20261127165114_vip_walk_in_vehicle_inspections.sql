begin;

-- Extend the approved vehicle intake inspection lifecycle to typed Walk-in
-- orders. Existing booking rows and RPCs keep their original identities.
alter table public.vehicle_inspections
  alter column booking_id drop not null,
  alter column vehicle_id drop not null,
  alter column customer_id drop not null,
  add column walk_in_order_id uuid references public.business_orders(order_id),
  add column offline_profile_id uuid references private.offline_customer_profiles(profile_id),
  add column offline_car_ref_id uuid references private.offline_customer_car_refs(car_ref_id),
  add constraint vehicle_inspection_exact_subject check (
    num_nonnulls(booking_id, walk_in_order_id) = 1
    and num_nonnulls(customer_id, offline_profile_id) = 1
    and num_nonnulls(vehicle_id, offline_car_ref_id) = 1
  );
create unique index one_walk_in_draft_inspection
  on public.vehicle_inspections(walk_in_order_id, phase)
  where status = 'draft' and walk_in_order_id is not null;
create index walk_in_inspections_profile_idx
  on public.vehicle_inspections(offline_profile_id, created_at desc)
  where offline_profile_id is not null;

create or replace function private.can_inspect_walk_in(p_order uuid)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select auth.uid() is not null and p_order is not null and exists (
    select 1
    from private.offline_walk_in_subjects s
    join public.business_orders o on o.order_id=s.order_id and o.booking_id is null
    where s.order_id=p_order and o.order_type='service' and o.status<>'cancelled'
      and (
        private.active_staff_role()='owner'
        or coalesce(private.can_access_branch(s.branch_id),false) and (
          private.active_staff_role()='manager'
          or private.active_staff_role()='employee' and auth.uid()=any(s.staff_ids)
          or coalesce(private.can_cashier_branch(s.branch_id),false)
        )
      )
  );
$$;
revoke all on function private.can_inspect_walk_in(uuid) from public,anon,service_role;
grant execute on function private.can_inspect_walk_in(uuid) to authenticated;

drop policy "Staff and approved customer inspection reads" on public.vehicle_inspections;
create policy "Staff and approved customer inspection reads"
  on public.vehicle_inspections for select to authenticated
  using (
    (booking_id is not null and (select private.can_inspect_booking(booking_id)))
    or (walk_in_order_id is not null and (select private.can_inspect_walk_in(walk_in_order_id)))
    or (status='approved' and customer_id=(select auth.uid()))
  );

create or replace function private.can_inspect_vehicle_record(p_inspection uuid)
returns boolean language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.vehicle_inspections;
begin
  if auth.uid() is null or p_inspection is null then return false; end if;
  select * into i from public.vehicle_inspections where inspection_id=p_inspection;
  if not found then return false; end if;
  if i.booking_id is not null then return coalesce(private.can_inspect_booking(i.booking_id),false); end if;
  return coalesce(private.can_inspect_walk_in(i.walk_in_order_id),false);
end;
$$;
revoke all on function private.can_inspect_vehicle_record(uuid) from public,anon,authenticated,service_role;

create function private.begin_walk_in_vehicle_inspection(
  p_order uuid,p_phase text,p_previous uuid default null,p_reason text default null
) returns uuid language plpgsql volatile security definer set search_path=pg_catalog as $$
declare s private.offline_walk_in_subjects; o public.business_orders; prior public.vehicle_inspections;
  draft public.vehicle_inspections; new_id uuid; next_revision integer;
begin
  if not coalesce(private.can_inspect_walk_in(p_order),false) then
    raise exception 'Authorized assigned or branch intake inspection required' using errcode='42501';
  end if;
  if p_phase not in ('before','after') then raise exception 'Choose before or after'; end if;
  select * into s from private.offline_walk_in_subjects where order_id=p_order;
  select * into o from public.business_orders where order_id=p_order for update;
  if not found or s.order_id is null or o.branch_id<>s.branch_id or o.status='cancelled'
     or o.customer_id is not null or o.booking_id is not null then
    raise exception 'Actual current typed Walk-in order required' using errcode='55000';
  end if;
  if p_phase='before' and o.status<>'received' then
    raise exception 'Before-service inspection must be recorded before work starts' using errcode='55000';
  end if;
  if p_phase='after' and o.status not in ('in_progress','quality_check','completed','delivered') then
    raise exception 'After-service inspection requires an actually started service' using errcode='55000';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('walkin-inspection:'||p_order::text||':'||p_phase,0));
  select * into draft from public.vehicle_inspections
    where walk_in_order_id=p_order and phase=p_phase and status='draft' for update;
  if found then
    if draft.supersedes_id is distinct from p_previous then raise exception 'Another draft revision exists'; end if;
    return draft.inspection_id;
  end if;
  select * into prior from public.vehicle_inspections
    where walk_in_order_id=p_order and phase=p_phase and status='approved'
    order by revision desc limit 1;
  if found and p_previous is null then return prior.inspection_id; end if;
  if p_previous is not null and (
      private.active_staff_role() is distinct from 'owner'
      or prior.inspection_id is distinct from p_previous
      or length(trim(coalesce(p_reason,''))) not between 5 and 1000
    ) then raise exception 'Latest approved report, owner and amendment reason required' using errcode='42501'; end if;
  select coalesce(max(revision),0)+1 into next_revision
    from public.vehicle_inspections where walk_in_order_id=p_order and phase=p_phase;
  new_id:=gen_random_uuid();
  insert into public.vehicle_inspections(
    inspection_id,walk_in_order_id,offline_profile_id,offline_car_ref_id,
    branch_id,phase,revision,supersedes_id,amendment_reason,notes,
    vehicle_condition,odometer,damage_markers,created_by
  ) values (
    new_id,p_order,s.profile_id,s.car_ref_id,s.branch_id,p_phase,next_revision,
    p_previous,nullif(trim(p_reason),''),coalesce(prior.notes,''),
    coalesce(prior.vehicle_condition,''),prior.odometer,coalesce(prior.damage_markers,'[]'),auth.uid()
  );
  if p_previous is not null then
    insert into public.vehicle_inspection_media(inspection_id,kind,storage_path,caption,created_at,created_by)
    select new_id,kind,storage_path,caption,created_at,created_by
      from public.vehicle_inspection_media where inspection_id=p_previous and kind<>'signature';
  end if;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
  values(auth.uid()::text,auth.uid(),'begin_walk_in_inspection','vehicle_inspections',new_id::text,s.branch_id,p_reason,
    jsonb_build_object('order_id',p_order,'phase',p_phase,'revision',next_revision,'supersedes_id',p_previous));
  return new_id;
end;
$$;
revoke all on function private.begin_walk_in_vehicle_inspection(uuid,text,uuid,text) from public,anon,service_role;
grant execute on function private.begin_walk_in_vehicle_inspection(uuid,text,uuid,text) to authenticated;
create function public.begin_walk_in_vehicle_inspection(p_order uuid,p_phase text,p_previous uuid default null,p_reason text default null)
returns uuid language sql security invoker set search_path=pg_catalog as
$$ select private.begin_walk_in_vehicle_inspection(p_order,p_phase,p_previous,p_reason) $$;
revoke all on function public.begin_walk_in_vehicle_inspection(uuid,text,uuid,text) from public,anon,service_role;
grant execute on function public.begin_walk_in_vehicle_inspection(uuid,text,uuid,text) to authenticated;

create or replace function private.save_vehicle_inspection(
  p_inspection uuid,p_expected bigint,p_notes text,p_condition text,p_odometer integer,
  p_markers jsonb,p_consent boolean,p_unsigned_reason text
) returns bigint language plpgsql volatile security definer set search_path=pg_catalog as $$
declare i public.vehicle_inspections; marker jsonb; result_version bigint;
begin
  select * into i from public.vehicle_inspections where inspection_id=p_inspection for update;
  if not found or not coalesce(private.can_inspect_vehicle_record(p_inspection),false) then
    raise exception 'Inspection access denied' using errcode='42501';
  end if;
  if i.revision>1 and private.active_staff_role() is distinct from 'owner' then
    raise exception 'Only owner can edit an amended inspection' using errcode='42501';
  end if;
  if i.status<>'draft' or i.version<>p_expected then raise exception 'Report is approved or changed; refresh'; end if;
  if p_markers is null or jsonb_typeof(p_markers)<>'array' or jsonb_array_length(p_markers)>50 then raise exception 'Invalid damage markers'; end if;
  for marker in select * from jsonb_array_elements(p_markers) loop
    if jsonb_typeof(marker)<>'object' or coalesce(marker->>'view','') not in ('front','back','left','right','interior')
       or coalesce(marker->>'type','') not in ('scratch','dent','other')
       or jsonb_typeof(marker->'x')<>'number' or jsonb_typeof(marker->'y')<>'number'
       or not(marker?'x' and marker?'y') or (marker->>'x')::numeric not between 0 and 1
       or (marker->>'y')::numeric not between 0 and 1 or length(coalesce(marker->>'note',''))>300 then
      raise exception 'Invalid damage position';
    end if;
  end loop;
  update public.vehicle_inspections set notes=coalesce(p_notes,''),vehicle_condition=coalesce(p_condition,''),
    odometer=p_odometer,damage_markers=p_markers,signature_consent=coalesce(p_consent,false),
    signature_unavailable_reason=nullif(trim(p_unsigned_reason),''),version=version+1
    where inspection_id=p_inspection returning version into result_version;
  return result_version;
end;
$$;

create or replace function private.register_inspection_media(p_inspection uuid,p_kind text,p_path text,p_caption text)
returns uuid language plpgsql volatile security definer set search_path=pg_catalog as $$
declare i public.vehicle_inspections; v_media_id uuid;
begin
  select * into i from public.vehicle_inspections where inspection_id=p_inspection for update;
  if not found or not coalesce(private.can_inspect_vehicle_record(p_inspection),false) or i.status<>'draft' then
    raise exception 'Authorized draft required' using errcode='42501';
  end if;
  if p_kind not in ('front','back','left','right','interior','damage','signature')
     or split_part(p_path,'/',1)<>p_inspection::text or split_part(p_path,'/',2)<>p_kind
     or not exists(select 1 from storage.objects where bucket_id='vehicle-inspections' and name=p_path) then
    raise exception 'Upload an authorized inspection image first';
  end if;
  insert into public.vehicle_inspection_media(inspection_id,kind,storage_path,caption,created_by)
  values(p_inspection,p_kind,p_path,coalesce(p_caption,''),auth.uid())
  on conflict(inspection_id,storage_path) do nothing returning vehicle_inspection_media.media_id into v_media_id;
  if v_media_id is null then
    select m.media_id into v_media_id from public.vehicle_inspection_media m where m.inspection_id=p_inspection and m.storage_path=p_path;
  else
    update public.vehicle_inspections set version=version+1 where inspection_id=p_inspection;
  end if;
  return v_media_id;
end;
$$;

create or replace function private.approve_vehicle_inspection(p_inspection uuid,p_expected bigint)
returns void language plpgsql volatile security definer set search_path=pg_catalog as $$
declare i public.vehicle_inspections; phases integer; required_angles integer;
begin
  select * into i from public.vehicle_inspections where inspection_id=p_inspection for update;
  if not found or not coalesce(private.can_inspect_vehicle_record(p_inspection),false) then
    raise exception 'Inspection access denied' using errcode='42501';
  end if;
  if i.revision>1 and private.active_staff_role() is distinct from 'owner' then raise exception 'Only owner can approve an amended inspection'; end if;
  if i.status='approved' then return; end if;
  if i.version<>p_expected then raise exception 'Report changed; refresh before approval'; end if;
  if length(trim(i.vehicle_condition))<3 then raise exception 'Record vehicle condition'; end if;
  select count(distinct kind) into required_angles from public.vehicle_inspection_media
    where inspection_id=p_inspection and kind in ('front','back','left','right','interior');
  if required_angles<>5 then raise exception 'Front, back, left, right and interior images required'; end if;
  if exists(select 1 from public.vehicle_inspection_media where inspection_id=p_inspection and kind='signature') then
    if not i.signature_consent then raise exception 'Record customer consent before accepting signature'; end if;
  elsif length(trim(coalesce(i.signature_unavailable_reason,'')))<5 then
    raise exception 'Customer signature or documented inability is required';
  end if;
  if i.walk_in_order_id is not null then
    if i.phase='before' and not exists(select 1 from public.business_orders where order_id=i.walk_in_order_id and status='received') then
      raise exception 'Before-service inspection must be approved before work starts';
    elsif i.phase='after' and not exists(select 1 from public.business_orders where order_id=i.walk_in_order_id and status in ('in_progress','quality_check','completed','delivered')) then
      raise exception 'After-service inspection requires an actually started service';
    end if;
  end if;
  update public.vehicle_inspections set status='approved',approved_by=auth.uid(),approved_at=clock_timestamp(),version=version+1
    where inspection_id=p_inspection;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
  values(auth.uid()::text,auth.uid(),'approve_inspection','vehicle_inspections',p_inspection::text,i.branch_id,
    i.amendment_reason,jsonb_build_object('booking_id',i.booking_id,'walk_in_order_id',i.walk_in_order_id,'phase',i.phase,'revision',i.revision));
end;
$$;

create or replace function private.can_upload_inspection_object(p_path text)
returns boolean language plpgsql volatile security definer set search_path=pg_catalog as $$
declare i public.vehicle_inspections;
begin
  select * into i from public.vehicle_inspections where inspection_id::text=split_part(p_path,'/',1) and status='draft';
  if not found or not coalesce(private.can_inspect_vehicle_record(i.inspection_id),false)
     or split_part(p_path,'/',2) not in ('front','back','left','right','interior','damage','signature') then return false; end if;
  perform pg_advisory_xact_lock(hashtextextended(i.inspection_id::text,0));
  return (select count(*) from storage.objects where bucket_id='vehicle-inspections' and split_part(name,'/',1)=i.inspection_id::text)<21;
end;
$$;
create or replace function private.can_read_inspection_object(p_path text)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select auth.uid() is not null and exists(
    select 1 from public.vehicle_inspections i
    where i.inspection_id::text=split_part(p_path,'/',1)
      and (private.can_inspect_vehicle_record(i.inspection_id)
        or (i.booking_id is not null and i.status='approved' and i.customer_id=auth.uid()))
      and (exists(select 1 from public.vehicle_inspection_media m where m.inspection_id=i.inspection_id and m.storage_path=p_path)
        or i.status='draft')
  );
$$;

create function private.walk_in_inspection_context(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare s private.offline_walk_in_subjects; o public.business_orders; p private.offline_customer_profiles;
  c private.offline_customer_car_refs; b public.business_branches; priority_value text; class_value text;
begin
  if not coalesce(private.can_inspect_walk_in(p_order),false) then raise exception 'Walk-in inspection access denied' using errcode='42501'; end if;
  select * into s from private.offline_walk_in_subjects where order_id=p_order;
  select * into o from public.business_orders where order_id=p_order;
  select * into p from private.offline_customer_profiles where profile_id=s.profile_id;
  select * into c from private.offline_customer_car_refs where car_ref_id=s.car_ref_id;
  select * into b from public.business_branches where branch_id=s.branch_id;
  select priority into priority_value from private.offline_walk_in_reception where order_id=p_order;
  class_value:=private.cashier_vehicle_class_code(c.car_ref_id);
  if s.order_id is null or o.order_id is null or p.profile_id is null or c.car_ref_id is null or b.branch_id is null then
    raise exception 'Typed Walk-in inspection record is incomplete' using errcode='55000';
  end if;
  return jsonb_build_object(
    'source_kind','walk_in','walk_in_order_id',o.order_id,'booking_id',null,
    'work_reference',o.order_number,'service_name',o.service_name,'status',o.status,
    'branch_id',b.branch_id,'branch_name_ar',b.name_ar,'branch_name_en',b.name_en,
    'vehicle_brand',c.car_snapshot->>'brand','vehicle_model',c.car_snapshot->>'model',
    'plate_number',c.plate_key,'vehicle_class_code',class_value,
    'customer_name',p.full_name,'priority',coalesce(priority_value,'normal'),
    'arrived_at',(select arrived_at from private.offline_walk_in_reception where order_id=p_order),
    'invoices',jsonb_build_array(jsonb_build_object('invoice_id',s.invoice_id))
  );
end;
$$;
revoke all on function private.walk_in_inspection_context(uuid) from public,anon,authenticated,service_role;
grant execute on function private.walk_in_inspection_context(uuid) to authenticated;
create function public.walk_in_inspection_context(p_order uuid)
returns jsonb language sql security invoker set search_path=pg_catalog as
$$ select private.walk_in_inspection_context(p_order) $$;
revoke all on function public.walk_in_inspection_context(uuid) from public,anon,service_role;
grant execute on function public.walk_in_inspection_context(uuid) to authenticated;

create or replace function private.walk_in_inspection_completion_guard()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare branch_id uuid;
begin
  if new.status in ('completed','delivered') and old.status not in ('completed','delivered')
     and new.booking_id is null
     and exists(select 1 from private.offline_walk_in_subjects s
       join public.business_branches b on b.branch_id=s.branch_id and b.inspection_required
       where s.order_id=new.order_id)
     and (select count(distinct phase) from public.vehicle_inspections
       where walk_in_order_id=new.order_id and status='approved')<>2 then
    raise exception 'Approve before and after Walk-in inspections before completing this branch service' using errcode='55000';
  end if;
  return new;
end;
$$;
revoke all on function private.walk_in_inspection_completion_guard() from public,anon,authenticated,service_role;
create trigger walk_in_inspection_completion_guard
  before update of status on public.business_orders
  for each row execute function private.walk_in_inspection_completion_guard();

-- Replace the former hard block with actual before/after inspection evidence.
-- The start gate requires an approved pre-service report; completion requires
-- both approved phases. The order-level trigger above remains the backstop.
do $$
declare definition text;
  old_fragment text := $old$v_blockers:=array_append(v_blockers,'typed_inspection_adapter_required');$old$;
  new_fragment text := $new$if v_next='in_progress' and not exists(
      select 1 from public.vehicle_inspections
      where walk_in_order_id=v_o.order_id and phase='before' and status='approved'
    ) then
      v_blockers:=array_append(v_blockers,'walk_in_before_inspection_required');
    elsif v_next='completed' and (
      select count(distinct phase) from public.vehicle_inspections
      where walk_in_order_id=v_o.order_id and status='approved'
    )<>2 then
      v_blockers:=array_append(v_blockers,'walk_in_before_after_inspections_required');
    end if;$new$;
begin
  definition:=pg_get_functiondef('private.get_service_work_context(uuid,uuid)'::regprocedure);
  if position(old_fragment in definition)=0 then
    raise exception 'Current typed-inspection work guard changed; review before applying';
  end if;
  execute replace(definition,old_fragment,new_fragment);
end;
$$;

-- Physical admission has its own low-level fail-closed gate. Replace its
-- temporary Walk-in block too; a context-only change must never permit entry.
do $$
declare definition text;
  old_fragment text := $old$if p_exclude_walk_in is not null and v_required then raise exception 'Typed inspection adapter required' using errcode='55000'; end if;$old$;
  new_fragment text := $new$if p_exclude_walk_in is not null and v_required and not exists(
    select 1 from private.offline_walk_in_subjects s
    join public.business_orders o on o.order_id=s.order_id
    where s.order_id=p_exclude_walk_in and s.branch_id=p_branch and o.branch_id=p_branch
      and o.order_type='service' and o.booking_id is null and o.status='received'
      and exists(select 1 from public.vehicle_inspections i
        where i.walk_in_order_id=s.order_id and i.phase='before' and i.status='approved')
  ) then raise exception 'Approved Walk-in intake inspection required before starting service' using errcode='55000'; end if;$new$;
begin
  definition:=pg_get_functiondef('private.assert_service_resource_start(uuid,text,timestamp with time zone,timestamp with time zone,uuid,uuid)'::regprocedure);
  if position(old_fragment in definition)=0 then
    raise exception 'Current physical-admission inspection guard changed; review before applying';
  end if;
  execute replace(definition,old_fragment,new_fragment);
end;
$$;

-- Completion uses the resource-span kernel, not only the order trigger. Keep
-- its low-level guard aligned with the typed inspection evidence as well.
do $$
declare definition text;
  old_fragment text := $old$elsif exists(select 1 from public.business_branches where branch_id=(v->>'branch')::uuid and inspection_required)then raise exception 'Actual typed inspections required; no completion bypass'using errcode='55000';end if;$old$;
  new_fragment text := $new$elsif exists(
      select 1 from public.business_branches b where b.branch_id=(v->>'branch')::uuid and b.inspection_required
    ) and (
      select count(distinct i.phase) from public.vehicle_inspections i
      where i.walk_in_order_id=p_walk_in and i.status='approved'
    )<>2 then raise exception 'Approve actual before and after Walk-in inspections before completing service' using errcode='55000';end if;$new$;
begin
  definition:=pg_get_functiondef('private.complete_service_source(uuid,uuid,uuid)'::regprocedure);
  if position(old_fragment in definition)=0 then
    raise exception 'Current physical-completion inspection guard changed; review before applying';
  end if;
  execute replace(definition,old_fragment,new_fragment);
end;
$$;

notify pgrst,'reload schema';
commit;
