begin;

-- Cashier staff can discover and start an existing customer booking only when
-- the owner explicitly grants both cashier and booking_management in that
-- branch. The booking/order/invoice created by customer checkout is reused.
create or replace function private.list_cashier_existing_bookings(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); role_name text:=private.active_staff_role();
  can_manage boolean:=false; result jsonb; more boolean;
begin
  if actor is null or p_branch is null
     or not coalesce(private.can_access_branch(p_branch),false)
     or not coalesce(private.can_cashier_branch(p_branch),false) then
    raise exception 'Scoped cashier branch access required' using errcode='42501';
  end if;
  select role_name='owner' or coalesce((s.permissions->>'booking_management')::boolean,false)
    and (role_name='manager' or (role_name='employee' and coalesce((s.permissions->>'cashier')::boolean,false)))
    into can_manage
    from public.staff_profiles s where s.user_id=actor and s.is_active;
  if not coalesce(can_manage,false) then
    raise exception 'Cashier booking-management permission required' using errcode='42501';
  end if;
  with eligible as (
    select b.id booking_id,o.order_id,i.invoice_id,b.booking_date,b.booking_time,
      b.status booking_status,o.status work_status,b.service_name,b.branch_id,
      b.customer_id,c.full_name customer_name,c.phone customer_phone,
      b.vehicle_id,v.plate_number,b.assigned_staff_ids,
      coalesce((
        select jsonb_agg(distinct s.full_name order by s.full_name)
        from unnest(coalesce(b.assigned_staff_ids,'{}'::uuid[])) assigned(staff_id)
        join public.staff_profiles s on s.user_id=assigned.staff_id and s.is_active
        where nullif(trim(s.full_name),'') is not null
      ),'[]'::jsonb) assigned_staff_names,
      coalesce(i.total,0) invoice_total,(i.reward_snapshot is not null) reward_covered,
      exists(select 1 from public.business_payment_events p where p.invoice_id=i.invoice_id and p.event_type='sale') paid
    from public.bookings b
    join public.business_orders o on o.booking_id=b.id and o.order_type='service' and o.branch_id=b.branch_id
    join public.business_invoices i on i.order_id=o.order_id and i.branch_id=b.branch_id
    left join public.customers c on c.id=b.customer_id
    left join public.vehicles v on v.id=b.vehicle_id and v.customer_id=b.customer_id
    where b.branch_id=p_branch and b.status in ('confirmed','in_progress')
      and o.status in ('received','in_progress','quality_check','completed')
      and o.created_by='customer_booking'
      and i.invoice_id='BOOKING-'||b.id::text
      and (select count(*) from public.business_orders pair where pair.booking_id=b.id and pair.order_type='service')=1
      and not exists(select 1 from public.business_orders extra where extra.booking_id=b.id and extra.order_type='service' and extra.order_id<>o.order_id)
      and i.status='active'
      and not exists(select 1 from public.business_payment_events p where p.invoice_id=i.invoice_id and p.event_type='refund')
    order by b.booking_date,b.booking_time,b.id limit 101
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'booking_id',booking_id,'order_id',order_id,'invoice_id',invoice_id,
    'booking_date',booking_date,'booking_time',booking_time,
    'booking_status',booking_status,'work_status',work_status,'service_name',service_name,
    'branch_id',branch_id,'customer_id',customer_id,'customer_name',customer_name,
    'customer_phone',customer_phone,'vehicle_id',vehicle_id,'plate_number',plate_number,
    'assigned_staff_ids',assigned_staff_ids,'assigned_staff_names',assigned_staff_names,
    'invoice_total',invoice_total,'reward_covered',reward_covered,'paid',paid)
    order by booking_date,booking_time,booking_id) filter(where rn<=100),'[]'::jsonb),
    coalesce(bool_or(rn>100),false)
    into result,more from (select eligible.*,row_number() over(order by booking_date,booking_time,booking_id) rn from eligible) page;
  return jsonb_build_object('branch_id',p_branch,'items',result,'more_available',more,
    'open_shifts',(select coalesce(jsonb_agg(jsonb_build_object('id',s.shift_id,'opened_at',s.opened_at)
      order by s.opened_at),'[]'::jsonb) from public.business_cashier_shifts s
      where s.branch_id=p_branch and s.status='open'
        and (s.cashier_id=actor or role_name in ('owner','manager'))),
    'scope','explicit_cashier_booking_management');
end $$;
revoke all on function private.list_cashier_existing_bookings(uuid) from public,anon,service_role;
grant execute on function private.list_cashier_existing_bookings(uuid) to authenticated;
create or replace function public.list_cashier_existing_bookings(p_branch uuid)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.list_cashier_existing_bookings($1)
$$;
revoke all on function public.list_cashier_existing_bookings(uuid) from public,anon,service_role;
grant execute on function public.list_cashier_existing_bookings(uuid) to authenticated;

create or replace function private.confirm_cashier_existing_booking_cash(
  p_request uuid,p_branch uuid,p_shift uuid,p_booking uuid,p_cash_tendered numeric,p_expected_total numeric
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid; b public.bookings; o public.business_orders; i public.business_invoices;
  s public.business_cashier_shifts; prior public.business_payment_events; payment uuid; due numeric;
  already_paid boolean:=false;
begin
  actor:=private.cashier_cart_actor(p_branch);
  if p_request is null or p_shift is null or p_booking is null or p_cash_tendered is null
     or p_cash_tendered<=0 or round(p_cash_tendered,2)<>p_cash_tendered
     or p_expected_total is null or p_expected_total<=0 then
    raise exception 'Exact current booking cash confirmation required' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('existing-booking-cash:'||p_booking::text,0));
  select * into b from public.bookings where id=p_booking and branch_id=p_branch for update;
  if not found or b.status not in ('confirmed','in_progress') then
    raise exception 'Active booking in this branch required' using errcode='42501';
  end if;
  select * into o from public.business_orders where booking_id=b.id and branch_id=b.branch_id
    and order_type='service' and created_by='customer_booking';
  if not found or (select count(*) from public.business_orders x where x.booking_id=b.id and x.order_type='service')<>1 then
    raise exception 'Unambiguous original customer booking order required' using errcode='55000';
  end if;
  select * into i from public.business_invoices where invoice_id='BOOKING-'||b.id::text
    and order_id=o.order_id and branch_id=p_branch for update;
  if not found or i.status<>'active' or i.reward_snapshot is not null then
    raise exception 'Active positive-price booking invoice required; reward-covered invoices use their approved route' using errcode='55000';
  end if;
  due:=i.total;
  if due<=0 or due<>p_expected_total or p_cash_tendered<due then
    raise exception 'Booking amount changed or cash tender is insufficient; refresh and confirm again' using errcode='40001';
  end if;
  select * into s from public.business_cashier_shifts where shift_id=p_shift and branch_id=p_branch
    and status='open' and (cashier_id=actor or private.active_staff_role() in ('owner','manager')) for update;
  if not found then raise exception 'Open same-branch cashier shift required' using errcode='42501'; end if;
  select * into prior from public.business_payment_events where invoice_id=i.invoice_id and event_type='sale';
  if found then
    already_paid:=true;
    if prior.payment_id<>p_request or prior.shift_id<>p_shift or prior.actor_id<>actor or prior.method<>'cash'
       or not exists(select 1 from private.cashier_cash_tender_details t where t.payment_id=prior.payment_id
         and t.invoice_id=i.invoice_id and t.tendered_amount=p_cash_tendered and t.collected_amount=due) then
      raise exception 'Booking invoice already collected; no duplicate payment allowed' using errcode='40001';
    end if;
    payment:=prior.payment_id;
  else
    payment:=private.record_shift_payment(p_request,p_shift,i.invoice_id,'sale','cash');
    insert into private.cashier_cash_tender_details(payment_id,invoice_id,shift_id,actor_id,
      tendered_amount,collected_amount,change_amount,creator_xid)
    values(payment,i.invoice_id,p_shift,actor,p_cash_tendered,due,p_cash_tendered-due,txid_current());
  end if;
  return jsonb_build_object('booking_id',b.id,'order_id',o.order_id,'invoice_id',i.invoice_id,
    'invoice_number',i.display_number,'payment_id',payment,'collected_amount',due,
    'cash_tendered',p_cash_tendered,'change_given',p_cash_tendered-due,
    'booking_created',false,'idempotent',already_paid);
end $$;
revoke all on function private.confirm_cashier_existing_booking_cash(uuid,uuid,uuid,uuid,numeric,numeric) from public,anon,service_role;
grant execute on function private.confirm_cashier_existing_booking_cash(uuid,uuid,uuid,uuid,numeric,numeric) to authenticated;
create or replace function public.confirm_cashier_existing_booking_cash(
  p_request uuid,p_branch uuid,p_shift uuid,p_booking uuid,p_cash_tendered numeric,p_expected_total numeric
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.confirm_cashier_existing_booking_cash($1,$2,$3,$4,$5,$6)
$$;
revoke all on function public.confirm_cashier_existing_booking_cash(uuid,uuid,uuid,uuid,numeric,numeric) from public,anon,service_role;
grant execute on function public.confirm_cashier_existing_booking_cash(uuid,uuid,uuid,uuid,numeric,numeric) to authenticated;

-- Extend service-work admission only for an employee explicitly granted both
-- cashier and booking management. Assigned staff and owner/manager rules stay.
do $$
declare d text; new_definition text;
begin
  d:=pg_get_functiondef('private.service_work_authorized(uuid,text)'::regprocedure);
  new_definition:=regexp_replace(d,
    'a[.]role[[:space:]]*=[[:space:]]*''manager''',
    '(a.role=''manager'' or (a.role=''employee'' and coalesce((a.permissions->>''cashier'')::boolean,false)))','g');
  if new_definition=d then raise exception 'Service-work permission contract changed; review required'; end if;
  execute new_definition;

  d:=pg_get_functiondef('private.get_service_work_context(uuid,uuid)'::regprocedure);
  new_definition:=regexp_replace(d,
    'v_manage[[:space:]]*:=[[:space:]]*v_role[[:space:]]*=[[:space:]]*''owner''[[:space:]]+or[[:space:]]*[(]v_role[[:space:]]*=[[:space:]]*''manager''[[:space:]]+and[[:space:]]+coalesce[(][(]v_permissions->>''booking_management''[)][[:space:]]*::boolean[[:space:]]*,[[:space:]]*false[)][)];',
    'v_manage := v_role=''owner'' or ((v_role=''manager'' or (v_role=''employee'' and coalesce((v_permissions->>''cashier'')::boolean,false))) and coalesce((v_permissions->>''booking_management'')::boolean,false));');
  if new_definition=d then raise exception 'Service-work management contract changed; review required'; end if;
  execute new_definition;

  d:=pg_get_functiondef('private.list_service_work_queue(uuid)'::regprocedure);
  new_definition:=regexp_replace(d,
    'v_role[[:space:]]*=[[:space:]]*''manager''[[:space:]]+and[[:space:]]+coalesce[(][(]s[.]permissions->>''booking_management''[)][[:space:]]*::boolean[[:space:]]*,[[:space:]]*false[)]',
    '(v_role=''manager'' or (v_role=''employee'' and coalesce((s.permissions->>''cashier'')::boolean,false))) and coalesce((s.permissions->>''booking_management'')::boolean,false)');
  if new_definition=d then raise exception 'Service queue permission contract changed; review required'; end if;
  execute new_definition;
end $$;

commit;
