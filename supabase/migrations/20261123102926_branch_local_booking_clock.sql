begin;

-- Customer booking dates are branch civil time, never the handset timezone.
-- This clock is read-only and exposes no branch or customer data beyond the
-- current clock for an active branch the customer can already book at.
create or replace function public.get_booking_branch_clock(p_branch uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  v_zone text;
  v_local_now timestamp without time zone;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select b.time_zone
    into v_zone
    from public.business_branches b
   where b.branch_id = p_branch
     and b.is_active;

  if not found then
    raise exception 'Active booking branch required' using errcode = '55000';
  end if;

  v_local_now := clock_timestamp() at time zone v_zone;
  return jsonb_build_object(
    'branch_id', p_branch,
    'time_zone', v_zone,
    'local_now', v_local_now,
    'local_today', v_local_now::date
  );
end;
$$;

revoke all on function public.get_booking_branch_clock(uuid) from public, anon;
grant execute on function public.get_booking_branch_clock(uuid) to authenticated;

commit;
