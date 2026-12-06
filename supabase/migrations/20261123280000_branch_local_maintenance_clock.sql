begin;

create or replace function private.service_resource_maintenance_context(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare selected uuid:=p_branch; items jsonb; zone_name text; local_now timestamp;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner' then
    raise exception 'Owner required' using errcode='42501';
  end if;
  if selected is null then
    select branch_id into selected from public.business_branches
      where is_default and is_active;
  end if;
  if not coalesce(private.can_manage_finance_branch(selected,false),false) then
    raise exception 'Owner branch access required' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches
    where branch_id=selected and is_active;
  if zone_name is null then
    raise exception 'Active branch required' using errcode='22023';
  end if;
  local_now:=clock_timestamp() at time zone zone_name;
  select coalesce(jsonb_agg(jsonb_build_object(
      'block_id',m.block_id,'resource_key',m.resource_key,
      'starts_at',m.starts_at,'ends_at',m.ends_at,
      'branch_time_zone',m.branch_time_zone,
      'local_start',to_char(m.starts_at at time zone m.branch_time_zone,'YYYY-MM-DD HH24:MI'),
      'local_end',to_char(m.ends_at at time zone m.branch_time_zone,'YYYY-MM-DD HH24:MI'),
      'reason',m.reason,'created_at',m.created_at,
      'cancelled_at',m.cancelled_at,'cancel_reason',m.cancel_reason
    ) order by m.starts_at desc),'[]'::jsonb) into items
  from private.service_resource_maintenance_blocks m
  where m.branch_id=selected and m.starts_at>now()-interval '90 days';
  return jsonb_build_object(
    'branch_id',selected,'time_zone',zone_name,
    'local_now',to_char(local_now,'YYYY-MM-DD"T"HH24:MI:SS'),
    'blocks',items
  );
end $$;

notify pgrst,'reload schema';
commit;
