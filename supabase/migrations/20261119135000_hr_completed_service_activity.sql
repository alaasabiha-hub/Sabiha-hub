begin;

-- Read-only completed-service details for the employee earnings view.
-- Employees may query only their own activity; owners may select a staff UUID.
create or replace function private.hr_completed_service_activity(
  p_from timestamptz,
  p_to timestamptz,
  p_staff uuid default null
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog
set timezone = 'UTC'
as $function$
declare
  actor uuid := auth.uid();
  actor_role text := private.active_staff_role();
  target uuid;
begin
  if actor is null or actor_role is null then
    raise exception 'Active staff access required' using errcode='42501';
  end if;
  target := coalesce(p_staff, actor);
  if actor_role <> 'owner' and target <> actor then
    raise exception 'Own HR records only' using errcode='42501';
  end if;
  if p_from is null or p_to is null or p_to <= p_from or p_to-p_from > interval '366 days' then
    raise exception 'A valid period up to 366 days is required' using errcode='22023';
  end if;
  if not exists (select 1 from public.staff_profiles s where s.user_id=target and s.is_active) then
    raise exception 'Active staff required' using errcode='42501';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'order_id', x.order_id,
      'completed_at', x.completed_at,
      'invoice_id', x.invoice_id,
      'booking_id', x.booking_id,
      'plate_number', x.plate_number,
      'vehicle_type', x.vehicle_type,
      'service_name', x.service_name,
      'commission_base_before_discount', x.commission_base_before_discount,
      'commission', x.commission,
      'assigned_count', x.assigned_count,
      'branch_id', x.branch_id
    ) order by x.completed_at desc, x.order_id)
    from (
      select e.order_id,
        min(e.earned_at) as completed_at,
        max(w.invoice_id) as invoice_id,
        max(w.booking_id::text)::uuid as booking_id,
        max(o.plate_number) as plate_number,
        max(coalesce(o.vehicle_type, b.vehicle_type, '')) as vehicle_type,
        max(coalesce(ci.name, o.service_name, b.service_name, '')) as service_name,
        max(c.base_before_discount_exact) as commission_base_before_discount,
        max(c.amount) as commission,
        max(c.assigned_count) as assigned_count,
        min(w.branch_id::text)::uuid as branch_id
      from private.cashier_service_earnings e
      join private.cashier_service_commissions c using (order_id, staff_id)
      join private.cashier_service_worklines w using (order_id)
      left join public.business_orders o using (order_id)
      left join public.bookings b on b.id=w.booking_id
      left join public.business_catalog_items ci on ci.item_id=w.item_id
      where e.staff_id=target and e.earned_at>=p_from and e.earned_at<p_to
      group by e.order_id
    ) x
  ), '[]'::jsonb);
end
$function$;

revoke all on function private.hr_completed_service_activity(timestamptz,timestamptz,uuid) from public, anon, authenticated, service_role;

create or replace function public.hr_completed_service_activity(
  p_from timestamptz,
  p_to timestamptz,
  p_staff uuid default null
) returns jsonb
language sql
security definer
set search_path = pg_catalog
as $function$
  select private.hr_completed_service_activity(p_from,p_to,p_staff)
$function$;
revoke all on function public.hr_completed_service_activity(timestamptz,timestamptz,uuid) from public, anon;
grant execute on function public.hr_completed_service_activity(timestamptz,timestamptz,uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
