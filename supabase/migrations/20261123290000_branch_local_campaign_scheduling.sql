-- Use the branch's own civil clock for campaign authoring. The scheduler keeps
-- using the canonical timestamptz; the local value is for display/editing.
alter table public.marketing_campaigns
  add column scheduled_local timestamp without time zone;

update public.marketing_campaigns
   set scheduled_local = scheduled_at at time zone time_zone;

alter table public.marketing_campaigns
  alter column scheduled_local set not null;

create or replace function public.validate_marketing_campaign_schedule()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
declare
  selected_branch_id uuid;
  branch_zone text;
  resolve_branch boolean;
begin
  if jsonb_typeof(new.target_segment) <> 'object' then
    raise exception 'Campaign audience must be an object';
  end if;

  resolve_branch := tg_op = 'INSERT'
    or new.target_segment is distinct from old.target_segment
    or new.scheduled_local is distinct from old.scheduled_local
    or new.scheduled_at is distinct from old.scheduled_at;

  if not resolve_branch then
    branch_zone := old.time_zone;
  elsif new.target_segment->>'type' = 'branch' then
    begin
      selected_branch_id := (new.target_segment->>'branch_id')::uuid;
    exception when others then
      raise exception 'An active branch is required for a branch campaign';
    end;
  else
    selected_branch_id := null;
  end if;

  if resolve_branch and selected_branch_id is null then
    select b.branch_id, b.time_zone into selected_branch_id, branch_zone
      from public.business_branches b
     where b.is_default and b.is_active;
  elsif resolve_branch then
    select b.time_zone into branch_zone
      from public.business_branches b
     where b.branch_id = selected_branch_id and b.is_active;
  end if;
  if branch_zone is null then
    raise exception 'An active campaign branch is required';
  end if;
  if not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = branch_zone) then
    raise exception 'Unknown branch time zone';
  end if;
  new.time_zone := branch_zone;

  if tg_op = 'INSERT' then
    if new.scheduled_local is null then
      new.scheduled_local := new.scheduled_at at time zone branch_zone;
    end if;
    new.scheduled_at := new.scheduled_local at time zone branch_zone;
    new.next_scheduled_at := new.scheduled_at;
  else
    if old.status in ('sending', 'sent') and (
      new.title is distinct from old.title
      or new.body is distinct from old.body
      or new.title_en is distinct from old.title_en
      or new.body_en is distinct from old.body_en
      or new.image_url is distinct from old.image_url
      or new.deep_link is distinct from old.deep_link
      or new.offer_id is distinct from old.offer_id
      or new.target_segment is distinct from old.target_segment
      or new.scheduled_at is distinct from old.scheduled_at
      or new.scheduled_local is distinct from old.scheduled_local
      or new.time_zone is distinct from old.time_zone
      or new.recurrence is distinct from old.recurrence
      or new.recurrence_ends_at is distinct from old.recurrence_ends_at
    ) then
      raise exception 'Campaign content cannot be changed after dispatch begins';
    end if;

    if new.scheduled_local is distinct from old.scheduled_local
       or new.target_segment is distinct from old.target_segment then
      new.scheduled_at := new.scheduled_local at time zone branch_zone;
    elsif new.scheduled_at is distinct from old.scheduled_at then
      -- Keep compatibility with older authenticated clients that submit UTC.
      new.scheduled_local := new.scheduled_at at time zone branch_zone;
    end if;

    if (old.status in ('draft', 'paused') and new.status = 'scheduled')
       or new.scheduled_at is distinct from old.scheduled_at then
      new.next_scheduled_at := new.scheduled_at;
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

create or replace function public.get_owner_campaign_schedule_clock(
  p_branch uuid default null,
  p_scheduled_at timestamptz default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog
as $$
declare
  zone_name text;
  selected_branch uuid;
begin
  if auth.uid() is null or not exists (
    select 1 from public.staff_profiles s
     where s.user_id = auth.uid() and s.is_active and s.role = 'owner'
  ) then
    raise exception 'Owner access required' using errcode = '42501';
  end if;

  if p_branch is null then
    select b.branch_id, b.time_zone into selected_branch, zone_name
      from public.business_branches b
     where b.is_default and b.is_active;
  else
    select b.branch_id, b.time_zone into selected_branch, zone_name
      from public.business_branches b
     where b.branch_id = p_branch and b.is_active;
  end if;
  if selected_branch is null or zone_name is null then
    raise exception 'Active branch required' using errcode = '22023';
  end if;

  return jsonb_build_object(
    'branch_id', selected_branch,
    'time_zone', zone_name,
    'local_now', to_char(clock_timestamp() at time zone zone_name, 'YYYY-MM-DD HH24:MI:SS'),
    'local_scheduled', case when p_scheduled_at is null then null
      else to_char(p_scheduled_at at time zone zone_name, 'YYYY-MM-DD HH24:MI:SS') end
  );
end;
$$;

revoke all on function public.get_owner_campaign_schedule_clock(uuid,timestamptz) from public, anon;
grant execute on function public.get_owner_campaign_schedule_clock(uuid,timestamptz) to authenticated;
