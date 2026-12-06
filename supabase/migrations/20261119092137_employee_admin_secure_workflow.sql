begin;

-- Private employment contact fields stay out of PostgREST and are served only
-- through the owner-authenticated staff-admin Edge Function.
create table if not exists private.staff_admin_details (
  user_id uuid primary key references public.staff_profiles(user_id),
  phone text not null default '',
  job_title text not null default '',
  avatar_path text not null default '',
  archived_at timestamptz,
  updated_at timestamptz not null default clock_timestamp(),
  check (length(phone) <= 64),
  check (length(job_title) <= 120),
  check (length(avatar_path) <= 300)
);
alter table private.staff_admin_details enable row level security;
revoke all on private.staff_admin_details from public, anon, authenticated;

create table if not exists private.staff_admin_audit (
  event_id bigint generated always as identity primary key,
  actor_id uuid not null references auth.users(id),
  target_id uuid not null,
  action text not null check (action in ('invite','update','email_change','deactivate','reactivate','archive','password_reset')),
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.staff_admin_audit enable row level security;
revoke all on private.staff_admin_audit from public, anon, authenticated;

-- This check endpoint reveals no employee data. The calling Edge Function also
-- verifies the bearer with Auth before initializing its service client.
create or replace function public.staff_admin_owner_check()
returns boolean language sql stable security invoker set search_path=pg_catalog as $$
  select private.active_staff_role() = 'owner'
$$;
revoke all on function public.staff_admin_owner_check() from public, anon;
grant execute on function public.staff_admin_owner_check() to authenticated;

-- Only the server-side Edge Function can run mutations. The service key is
-- never placed in Flutter or SQL source. Its caller passes the verified owner
-- id after checking the request JWT and the owner_check RPC.
create or replace function private.staff_admin_apply(p_actor uuid, p_action text, p_data jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog set timezone='UTC' as $$
declare
  target uuid;
  v_role text;
  v_permissions jsonb;
  v_branch_ids uuid[];
  v_branch uuid;
  v_salary numeric(14,2);
  v_commission numeric(7,4);
  v_name text;
  v_email text;
  v_phone text;
  v_title text;
  v_avatar text;
  v_exists boolean;
  v_profile public.staff_profiles%rowtype;
  v_result jsonb;
begin
  if p_actor is null or not exists (
    select 1 from public.staff_profiles s join auth.users u on u.id=s.user_id
    where s.user_id=p_actor and s.role='owner' and s.is_active
      and u.deleted_at is null and (u.banned_until is null or u.banned_until<=clock_timestamp())
  ) then raise exception 'Active owner required' using errcode='42501'; end if;

  target := nullif(p_data->>'user_id','')::uuid;
  if p_action='list' then
    return jsonb_build_object(
      'staff', coalesce((select jsonb_agg(jsonb_build_object(
        'user_id',s.user_id,'full_name',s.full_name,'role',s.role,'permissions',s.permissions,
        'is_active',s.is_active,'phone',coalesce(d.phone,''),'job_title',coalesce(d.job_title,''),
        'avatar_path',coalesce(d.avatar_path,''),'archived_at',d.archived_at,
        'branches',coalesce((select jsonb_agg(jsonb_build_object('branch_id',a.branch_id,'can_edit_prices',a.can_edit_prices))
          from public.staff_branch_access a where a.user_id=s.user_id),'[]'::jsonb),
        'employment',(select jsonb_build_object('salary',e.salary,'commission_percent',e.commission_percent,
          'currency',e.currency,'starts_on',e.starts_on,'ends_on',e.ends_on)
          from private.hr_employment e where e.staff_id=s.user_id)
      ) order by s.full_name nulls last,s.user_id)
      from public.staff_profiles s left join private.staff_admin_details d on d.user_id=s.user_id
      where s.role<>'owner'), '[]'::jsonb),
      'branches',coalesce((select jsonb_agg(jsonb_build_object('branch_id',b.branch_id,'name_ar',b.name_ar,'name_en',b.name_en)
        order by b.name_ar) from public.business_branches b where b.is_active),'[]'::jsonb));
  end if;

  if p_action in ('email_change','password_reset') then
    if target is null or not exists(select 1 from public.staff_profiles where user_id=target and role<>'owner') then
      raise exception 'Staff not found or protected';
    end if;
    insert into private.staff_admin_audit(actor_id,target_id,action,details)
      values(p_actor,target,p_action,coalesce(p_data->'details','{}'::jsonb));
    return jsonb_build_object('user_id',target,'recorded',true);
  end if;

  if p_action='create' then
    if target is null or not exists(select 1 from auth.users u where u.id=target and u.deleted_at is null) then
      raise exception 'Invited Auth user required';
    end if;
    if exists(select 1 from public.staff_profiles where user_id=target) then raise exception 'Staff profile already exists'; end if;
  elsif p_action in ('update','deactivate','reactivate','archive') then
    if target is null then raise exception 'Staff user id required'; end if;
    select * into v_profile from public.staff_profiles where user_id=target for update;
    if not found then raise exception 'Staff not found'; end if;
    if v_profile.role='owner' then raise exception 'Owner account is protected'; end if;
  elsif p_action='delete' then
    -- Referential history is retained. The supported removal operation is an
    -- archive; permanent Auth deletion is intentionally unavailable here.
    if target is null then raise exception 'Staff user id required'; end if;
    select * into v_profile from public.staff_profiles where user_id=target for update;
    if not found then raise exception 'Staff not found'; end if;
    if v_profile.role='owner' then raise exception 'Owner account is protected'; end if;
    update public.staff_profiles set is_active=false where user_id=target;
    update private.staff_admin_details set archived_at=clock_timestamp(),updated_at=clock_timestamp() where user_id=target;
    insert into private.staff_admin_audit(actor_id,target_id,action,details) values(p_actor,target,'archive',jsonb_build_object('requested_action','delete','preserved_history',true));
    return jsonb_build_object('user_id',target,'state','archived','history_preserved',true);
  else
    raise exception 'Unsupported staff action';
  end if;

  v_name := nullif(trim(p_data->>'full_name'),'');
  v_role := coalesce(nullif(p_data->>'role',''),'employee');
  if v_role not in ('employee','manager') then raise exception 'Only employee or manager roles can be assigned'; end if;
  v_permissions := coalesce(p_data->'permissions','{}'::jsonb);
  if jsonb_typeof(v_permissions)<>'object' then raise exception 'Permissions must be an object'; end if;
  if exists(select 1 from jsonb_each(v_permissions) x where x.key not in ('cashier','financial_reports','inventory','invoice_discount','manage_expenses','refunds','vip_reception') or jsonb_typeof(x.value)<>'boolean') then
    raise exception 'Unsupported permission key';
  end if;
  v_phone := left(coalesce(trim(p_data->>'phone'),''),64);
  v_title := left(coalesce(trim(p_data->>'job_title'),''),120);
  v_avatar := left(coalesce(trim(p_data->>'avatar_path'),''),300);
  v_salary := coalesce(nullif(p_data->>'salary','')::numeric,0);
  v_commission := coalesce(nullif(p_data->>'commission_percent','')::numeric,0);
  if v_salary<0 or v_salary='NaN'::numeric or v_commission<0 or v_commission>100 then raise exception 'Invalid salary or commission'; end if;
  if length(coalesce(v_name,'')) not between 2 and 120 then raise exception 'Employee name must contain 2 to 120 characters'; end if;

  v_branch_ids := array(select distinct value::uuid from jsonb_array_elements_text(coalesce(p_data->'branch_ids','[]'::jsonb)));
  if coalesce(cardinality(v_branch_ids),0)=0 then raise exception 'At least one active branch is required'; end if;
  if exists(select 1 from unnest(v_branch_ids) x where not exists(select 1 from public.business_branches b where b.branch_id=x and b.is_active)) then raise exception 'Unknown or inactive branch'; end if;

  if p_action='create' then
    insert into public.staff_profiles(user_id,full_name,role,permissions,is_active)
      values(target,v_name,v_role,v_permissions,true);
    insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on)
      values(target,v_salary,v_commission,'EGP',coalesce(nullif(p_data->>'starts_on','')::date,current_date));
    insert into private.staff_admin_details(user_id,phone,job_title,avatar_path)
      values(target,v_phone,v_title,v_avatar);
    insert into public.staff_branch_access(user_id,branch_id,can_edit_prices)
      select target,x,false from unnest(v_branch_ids) x;
    insert into private.staff_admin_audit(actor_id,target_id,action,details)
      values(p_actor,target,'invite',jsonb_build_object('role',v_role,'branches',v_branch_ids,'email_confirmation_required',true));
    return jsonb_build_object('user_id',target,'state','invited_pending_email_confirmation','is_active',true);
  end if;

  if p_action='update' then
    update public.staff_profiles set full_name=v_name,role=v_role,permissions=v_permissions where user_id=target;
    insert into private.staff_admin_details(user_id,phone,job_title,avatar_path,archived_at,updated_at)
      values(target,v_phone,v_title,v_avatar,null,clock_timestamp())
      on conflict(user_id) do update set phone=excluded.phone,job_title=excluded.job_title,
        avatar_path=excluded.avatar_path,archived_at=null,updated_at=clock_timestamp();
    insert into private.hr_employment(staff_id,salary,commission_percent,currency,starts_on,ends_on)
      values(target,v_salary,v_commission,'EGP',coalesce(nullif(p_data->>'starts_on','')::date,current_date),nullif(p_data->>'ends_on','')::date)
      on conflict(staff_id) do update set salary=excluded.salary,commission_percent=excluded.commission_percent,
        currency='EGP',starts_on=excluded.starts_on,ends_on=excluded.ends_on,updated_at=clock_timestamp();
    delete from public.staff_branch_access where user_id=target;
    insert into public.staff_branch_access(user_id,branch_id,can_edit_prices)
      select target,x,false from unnest(v_branch_ids) x;
    insert into private.staff_admin_audit(actor_id,target_id,action,details)
      values(p_actor,target,'update',jsonb_build_object('role',v_role,'permissions',v_permissions,'branches',v_branch_ids));
    return jsonb_build_object('user_id',target,'state','updated');
  elsif p_action='deactivate' then
    update public.staff_profiles set is_active=false where user_id=target;
    update private.staff_admin_details set updated_at=clock_timestamp() where user_id=target;
    insert into private.staff_admin_audit(actor_id,target_id,action) values(p_actor,target,'deactivate');
    return jsonb_build_object('user_id',target,'state','inactive');
  elsif p_action='reactivate' then
    if not exists(select 1 from auth.users where id=target and deleted_at is null) then raise exception 'Auth account unavailable'; end if;
    update public.staff_profiles set is_active=true where user_id=target;
    update private.staff_admin_details set archived_at=null,updated_at=clock_timestamp() where user_id=target;
    insert into private.staff_admin_audit(actor_id,target_id,action) values(p_actor,target,'reactivate');
    return jsonb_build_object('user_id',target,'state','active');
  elsif p_action='archive' then
    update public.staff_profiles set is_active=false where user_id=target;
    update private.staff_admin_details set archived_at=clock_timestamp(),updated_at=clock_timestamp() where user_id=target;
    insert into private.staff_admin_audit(actor_id,target_id,action,details) values(p_actor,target,'archive',jsonb_build_object('history_preserved',true));
    return jsonb_build_object('user_id',target,'state','archived','history_preserved',true);
  end if;
  raise exception 'Unsupported staff action';
end $$;
revoke all on function private.staff_admin_apply(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function private.staff_admin_apply(uuid,text,jsonb) to service_role;
create or replace function public.staff_admin_apply(p_actor uuid,p_action text,p_data jsonb)
returns jsonb language sql security invoker set search_path=pg_catalog as
$$ select private.staff_admin_apply(p_actor,p_action,p_data) $$;
revoke all on function public.staff_admin_apply(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.staff_admin_apply(uuid,text,jsonb) to service_role;

-- Owners can manage staff images in the existing private bucket. Paths are
-- fixed to <staff-user-id>/<random-uuid>.<image-extension>.
create policy owner_upload_staff_profile_avatar on storage.objects for insert to authenticated
with check (bucket_id='staff-profile-avatars'
  and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\\.(jpg|jpeg|png|webp)$'
  and (select private.active_staff_role())='owner');
create policy owner_delete_staff_profile_avatar on storage.objects for delete to authenticated
using (bucket_id='staff-profile-avatars'
  and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\\.(jpg|jpeg|png|webp)$'
  and (select private.active_staff_role())='owner');

commit;
