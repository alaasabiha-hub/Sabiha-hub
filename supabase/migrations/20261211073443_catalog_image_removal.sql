begin;

-- Detach a catalogue image without deleting immutable audit history or the
-- private Storage object. Storage read policies deny non-owner access to the
-- detached version; a later upload creates a new immutable version.
create table private.catalog_image_removals (
  item_id uuid not null references public.business_catalog_items(item_id),
  version integer not null check (version > 0),
  request_id uuid not null unique,
  actor_id uuid not null references auth.users(id),
  reason text not null check (length(trim(reason)) between 5 and 500),
  created_at timestamptz not null default clock_timestamp(),
  primary key (item_id, version)
);
alter table private.catalog_image_removals enable row level security;
revoke all on private.catalog_image_removals
  from public, anon, authenticated, service_role;
create trigger immutable_catalog_image_removal
  before update or delete on private.catalog_image_removals
  for each row execute function private.owner_tax_immutable();

create or replace function private.can_read_catalog_image(p_path text)
returns boolean
language plpgsql stable security definer set search_path=pg_catalog as $$
declare b uuid; i uuid; image_version integer;
begin
  -- Owners may still inspect retained historical media in their own branch.
  if private.can_upload_catalog_image(p_path) then return true; end if;
  select c.branch_id, iv.item_id, iv.version into b, i, image_version
  from private.catalog_image_versions iv
  join public.business_catalog_items c using (item_id)
  where iv.path = p_path;
  if b is null then return false; end if;
  if exists (
    select 1 from private.catalog_image_removals r
    where r.item_id = i and r.version = image_version
  ) then return false; end if;
  if exists (
    select 1 from private.catalog_image_versions iv
    join public.business_catalog_items ci using (item_id)
    where iv.path = p_path and ci.is_active and ci.is_public
  ) then return true; end if;
  return private.can_read_cashier_catalog_revision(b);
exception when sqlstate '42501' then return false;
end
$$;
revoke all on function private.can_read_catalog_image(text)
  from public, anon, authenticated, service_role;
grant execute on function private.can_read_catalog_image(text)
  to anon, authenticated;

create or replace function private.get_catalog_image_paths(p_items uuid[])
returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  if coalesce(cardinality(p_items), 0) > 100 then
    raise exception 'At most 100 catalogue images' using errcode='22023';
  end if;
  select coalesce(jsonb_agg(to_jsonb(x)), '[]') into result
  from (
    select distinct on (v.item_id) v.item_id, v.version, v.path
    from private.catalog_image_versions v
    where v.item_id = any(p_items)
      and private.can_read_catalog_image(v.path)
      and not exists (
        select 1 from private.catalog_image_removals r
        where r.item_id = v.item_id and r.version = v.version
      )
    order by v.item_id, v.version desc
  ) x;
  return jsonb_build_object('images', result);
end
$$;

create or replace function private.remove_owner_catalog_image(
  p_request uuid, p_branch uuid, p_item uuid,
  p_expected_version integer, p_reason text
) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
  actor uuid;
  payload jsonb;
  prior private.catalog_image_commands;
  latest_version integer;
  result jsonb;
begin
  actor := private.require_owner_tax_branch(p_branch);
  if p_request is null or p_branch is null or p_item is null
     or p_expected_version is null or p_expected_version < 1
     or length(trim(coalesce(p_reason, ''))) not between 5 and 500 then
    raise exception 'Valid owner image removal request required'
      using errcode='22023';
  end if;
  payload := jsonb_build_object(
    'action', 'remove', 'branch', p_branch, 'item', p_item,
    'version', p_expected_version, 'reason', trim(p_reason)
  );
  perform pg_advisory_xact_lock(
    hashtextextended('catalog-image-request:' || p_request, 0)
  );
  select * into prior from private.catalog_image_commands
  where request_id = p_request;
  if found then
    if prior.actor_id <> actor or prior.payload <> payload then
      raise exception 'Image request mismatch' using errcode='22023';
    end if;
    return prior.result;
  end if;
  perform 1 from public.business_catalog_items
  where item_id = p_item and branch_id = p_branch for update;
  if not found then
    raise exception 'Owner branch item required' using errcode='42501';
  end if;
  select max(version) into latest_version
  from private.catalog_image_versions where item_id = p_item;
  if latest_version is distinct from p_expected_version
     or exists (
       select 1 from private.catalog_image_removals
       where item_id = p_item and version = p_expected_version
     ) then
    raise exception 'Image changed; reload' using errcode='40001';
  end if;
  insert into private.catalog_image_removals
    (item_id, version, request_id, actor_id, reason)
  values (p_item, p_expected_version, p_request, actor, trim(p_reason));
  result := jsonb_build_object(
    'item_id', p_item, 'removed_version', p_expected_version,
    'image_removed', true, 'storage_object_retained', true
  );
  insert into private.catalog_image_commands
    (request_id, actor_id, payload, result)
  values (p_request, actor, payload, result);
  insert into public.cashier_catalog_revisions values (p_branch, 1)
  on conflict (branch_id) do update
    set revision = cashier_catalog_revisions.revision + 1;
  return result;
end
$$;

create or replace function public.remove_owner_catalog_image(
  p_request uuid, p_branch uuid, p_item uuid,
  p_expected_version integer, p_reason text
) returns jsonb
language sql security invoker set search_path=pg_catalog as $$
  select private.remove_owner_catalog_image(
    p_request, p_branch, p_item, p_expected_version, p_reason
  )
$$;
revoke all on function private.remove_owner_catalog_image(uuid,uuid,uuid,integer,text),
  public.remove_owner_catalog_image(uuid,uuid,uuid,integer,text)
  from public, anon, authenticated, service_role;
grant execute on function private.remove_owner_catalog_image(uuid,uuid,uuid,integer,text),
  public.remove_owner_catalog_image(uuid,uuid,uuid,integer,text)
  to authenticated;

notify pgrst, 'reload schema';
commit;
