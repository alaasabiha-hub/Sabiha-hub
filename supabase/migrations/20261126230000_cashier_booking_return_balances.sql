begin;

-- Keep the booking queue's displayed balance consistent with the append-only
-- cash/card collection and collection-return ledgers. Expose only the amount
-- that can still be returned as cash; the refund RPC remains authoritative.
create or replace function private.list_cashier_existing_bookings(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); role_name text:=private.active_staff_role();
  can_manage boolean:=false; can_return boolean:=false; result jsonb; more boolean;
begin
  if actor is null or p_branch is null
     or not coalesce(private.can_access_branch(p_branch),false)
     or not coalesce(private.can_cashier_branch(p_branch),false) then
    raise exception 'Scoped cashier branch access required' using errcode='42501';
  end if;
  select role_name='owner' or (coalesce((s.permissions->>'booking_management')::boolean,false)
    and (role_name='manager' or (role_name='employee' and coalesce((s.permissions->>'cashier')::boolean,false)))),
    role_name in('owner','manager') or coalesce((s.permissions->>'refunds')::boolean,false)
    into can_manage,can_return
    from public.staff_profiles s where s.user_id=actor and s.is_active;
  if not coalesce(can_manage,false) then
    raise exception 'Cashier booking-management permission required' using errcode='42501';
  end if;
  with eligible as (
    select b.id booking_id,o.order_id,i.invoice_id,b.booking_date,b.booking_time,
      b.status booking_status,o.status work_status,b.service_name,b.branch_id,
      b.customer_id,c.full_name customer_name,c.phone customer_phone,
      b.vehicle_id,v.plate_number,b.assigned_staff_ids,
      coalesce((select jsonb_agg(distinct s.full_name order by s.full_name)
        from unnest(coalesce(b.assigned_staff_ids,'{}'::uuid[])) assigned(staff_id)
        join public.staff_profiles s on s.user_id=assigned.staff_id and s.is_active
        where nullif(trim(s.full_name),'') is not null),'[]'::jsonb) assigned_staff_names,
      coalesce(i.total,0) invoice_total,(i.reward_snapshot is not null) reward_covered,
      exists(select 1 from public.business_payment_events p
        where p.invoice_id=i.invoice_id and p.event_type='sale') paid,
      greatest(coalesce((select sum(x.amount) from private.cashier_invoice_payment_parts x
        where x.invoice_id=i.invoice_id),0)-coalesce((select sum(p.amount)
        from public.business_payment_events p where p.invoice_id=i.invoice_id
          and p.event_type='collection_refund'),0),0) collected_amount,
      greatest(coalesce(i.total,0)-greatest(coalesce((select sum(x.amount)
        from private.cashier_invoice_payment_parts x where x.invoice_id=i.invoice_id),0)
        -coalesce((select sum(p.amount) from public.business_payment_events p
          where p.invoice_id=i.invoice_id and p.event_type='collection_refund'),0),0),0) remaining_amount,
      greatest(coalesce((select sum(x.amount) from private.cashier_invoice_payment_parts x
        where x.invoice_id=i.invoice_id and x.method='cash'),0)-coalesce((select sum(p.amount)
        from public.business_payment_events p where p.invoice_id=i.invoice_id
          and p.event_type='collection_refund' and p.method='cash'),0),0) refundable_cash_amount,
      can_return can_return_permission
    from public.bookings b
    join public.business_orders o on o.booking_id=b.id and o.order_type='service' and o.branch_id=b.branch_id
    join public.business_invoices i on i.order_id=o.order_id and i.branch_id=b.branch_id
    left join public.customers c on c.id=b.customer_id
    left join public.vehicles v on v.id=b.vehicle_id and v.customer_id=b.customer_id
    where b.branch_id=p_branch and b.status in('confirmed','in_progress')
      and o.status in('received','in_progress','quality_check','completed')
      and o.created_by='customer_booking' and i.invoice_id='BOOKING-'||b.id::text
      and (select count(*) from public.business_orders pair
        where pair.booking_id=b.id and pair.order_type='service')=1
      and not exists(select 1 from public.business_orders extra where extra.booking_id=b.id
        and extra.order_type='service' and extra.order_id<>o.order_id)
      and i.status='active'
      and not exists(select 1 from public.business_payment_events p
        where p.invoice_id=i.invoice_id and p.event_type='refund')
    order by b.booking_date,b.booking_time,b.id limit 101
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'booking_id',booking_id,'order_id',order_id,'invoice_id',invoice_id,
    'booking_date',booking_date,'booking_time',booking_time,'booking_status',booking_status,
    'work_status',work_status,'service_name',service_name,'branch_id',branch_id,
    'customer_id',customer_id,'customer_name',customer_name,'customer_phone',customer_phone,
    'vehicle_id',vehicle_id,'plate_number',plate_number,'assigned_staff_ids',assigned_staff_ids,
    'assigned_staff_names',assigned_staff_names,'invoice_total',invoice_total,
    'reward_covered',reward_covered,'paid',paid,'collected_amount',collected_amount,
    'remaining_amount',remaining_amount,'refundable_cash_amount',refundable_cash_amount,
    'can_return_cash',can_return_permission and not paid and refundable_cash_amount>0)
    order by booking_date,booking_time,booking_id) filter(where rn<=100),'[]'::jsonb),
    coalesce(bool_or(rn>100),false) into result,more
    from (select eligible.*,row_number() over(order by booking_date,booking_time,booking_id) rn from eligible) page;
  return jsonb_build_object('branch_id',p_branch,'items',result,'more_available',more,
    'terminal_manual_enabled',coalesce((select manual_enabled from private.card_terminal_runtime where singleton),false),
    'open_shifts',(select coalesce(jsonb_agg(jsonb_build_object('id',s.shift_id,'opened_at',s.opened_at)
      order by s.opened_at),'[]'::jsonb) from public.business_cashier_shifts s
      where s.branch_id=p_branch and s.status='open'
        and (s.cashier_id=actor or role_name in('owner','manager'))),
    'scope','explicit_cashier_booking_management');
end $$;
revoke all on function private.list_cashier_existing_bookings(uuid) from public,anon,service_role;
grant execute on function private.list_cashier_existing_bookings(uuid) to authenticated;

notify pgrst,'reload schema';
commit;
