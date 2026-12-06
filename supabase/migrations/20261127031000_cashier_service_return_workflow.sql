begin;

-- Return permissions are computed by the server, independently from the
-- broader cashier/refund hint already present in the booking queue.
create function private.can_manage_customer_booking_service_return(p_branch uuid,p_invoice text)
returns boolean language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); role_name text:=private.active_staff_role(); permitted boolean:=false;
  i public.business_invoices; accepted_lines jsonb; service_count integer;
begin
  if actor is null or p_branch is null or p_invoice is null
     or not coalesce(private.can_access_branch(p_branch),false)
     or not coalesce(private.can_cashier_branch(p_branch),false) then return false; end if;
  select * into i from public.business_invoices where invoice_id=p_invoice and branch_id=p_branch
    and created_by='customer_booking' and status='active' and reward_snapshot is null;
  if not found then return false; end if;
  if role_name='owner' then
    permitted:=true;
  elsif role_name='manager' then
    select coalesce(s.is_active and coalesce((s.permissions->>'booking_management')::boolean,false)
      and coalesce((s.permissions->>'cancel')::boolean,false)
      and coalesce((s.permissions->>'refunds')::boolean,false),false)
      into permitted from public.staff_profiles s where s.user_id=actor;
  end if;
  if not coalesce(permitted,false) then return false; end if;
  select coalesce(a.terms_snapshot->'lines',i.accepted_tax_terms_snapshot->'lines',
    i.tax_terms_snapshot->'lines','[]'::jsonb) into accepted_lines
    from public.business_invoices invoice
    left join lateral (select x.terms_snapshot from private.customer_booking_service_addons x
      where x.invoice_id=invoice.invoice_id order by x.created_at desc,x.request_id desc limit 1) a on true
   where invoice.invoice_id=i.invoice_id;
  select count(*) into service_count from jsonb_array_elements(coalesce(accepted_lines,'[]'::jsonb)) l(value)
    where l.value->>'item_type'='service';
  return service_count>=2;
end $$;
revoke all on function private.can_manage_customer_booking_service_return(uuid,text)
  from public,anon,authenticated,service_role;

create or replace function private.customer_booking_service_returns_reader(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; actor uuid:=auth.uid(); allowed boolean; result jsonb;
begin
  if actor is null or p_invoice is null then raise exception 'Sign-in and exact invoice required' using errcode='42501'; end if;
  select * into i from public.business_invoices where invoice_id=p_invoice and created_by='customer_booking';
  if not found then raise exception 'Original booking invoice required' using errcode='42501'; end if;
  select * into o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id;
  select coalesce(o.customer_id=actor,false)
    or (private.active_staff_role()='owner' and private.can_access_branch(i.branch_id))
    or (private.active_staff_role()='manager' and private.can_access_branch(i.branch_id)
      and exists(select 1 from public.staff_profiles s where s.user_id=actor and s.is_active
        and coalesce((s.permissions->>'booking_management')::boolean,false))) into allowed;
  if not coalesce(allowed,false) then raise exception 'Own booking or scoped manager access required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('request_id',r.request_id,
    'return_number','SH-SRV-RET-'||lpad(r.return_number::text,greatest(6,length(r.return_number::text)),'0'),
    'order_id',r.order_id,'booking_id',r.booking_id,'line_id',r.line_id,
    'service_name',r.allocation_snapshot->'quote_line'->>'name',
    'service_name_en',r.allocation_snapshot->'quote_line'->>'name_en',
    'expected_status',r.expected_status,'cancelled',r.cancelled,
    'refund_amount',r.refund_amount,'tax_amount_exact',r.tax_amount_exact,
    'discount_exact',r.discount_exact,
    'points_spent',coalesce((select sum(s.points) from private.mixed_points_invoice_bindings binding
       join private.mixed_points_spend_lines s on s.reservation_id=binding.reservation_id
      where binding.invoice_id=r.invoice_id and s.line_id=r.line_id),0),
    'points_restored',coalesce((select sum(x.points) from private.mixed_points_invoice_bindings binding
       join private.mixed_points_lot_restorations x on x.reservation_id=binding.reservation_id
      where binding.invoice_id=r.invoice_id and x.source_id=r.request_id),0),
    'commission_reversed',coalesce((select sum(c.amount) from private.customer_booking_commission_reversals c
      where c.invoice_id=r.invoice_id and c.order_id=r.order_id),0),
    'inventory_restored',coalesce((r.result->>'inventory_restored')::boolean,false),
    'inventory_note',r.result->>'inventory_note','reason',r.reason,
    'created_at',r.created_at,
    'actor_id',case when private.active_staff_role() in('owner','manager') then r.actor_id else null end,
    'actor_name',case when private.active_staff_role() in('owner','manager') then
      (select s.full_name from public.staff_profiles s where s.user_id=r.actor_id and s.is_active limit 1)
      else null end)
    order by r.created_at,r.request_id),'[]'::jsonb) into result
    from private.customer_booking_service_returns r where r.invoice_id=p_invoice;
  return jsonb_build_object('invoice_id',p_invoice,'invoice_status',i.status,'invoice_total',i.total,
    'refunded_amount',private.cashier_invoice_refunded_amount(p_invoice),
    'refunded_tax_amount',private.cashier_invoice_refunded_tax(p_invoice),
    'service_returns',result,
    'original_invoice_unchanged',true,'card_refunds_enabled',false);
end $$;
revoke all on function private.customer_booking_service_returns_reader(text)
  from public,anon,authenticated,service_role;
grant execute on function private.customer_booking_service_returns_reader(text) to authenticated;

-- Add an explicit per-service action gate without changing the queue's existing
-- cashier/refund permissions. Fail rather than silently patching unexpected SQL.
do $$
declare definition text; needle text; replacement text;
begin
  definition:=pg_get_functiondef('private.list_cashier_existing_bookings(uuid)'::regprocedure);
  needle:='''can_return_cash'',can_return_permission and not paid and refundable_cash_amount>0)';
  replacement:='''can_return_cash'',can_return_permission and not paid and refundable_cash_amount>0,''can_return_service'',private.can_manage_customer_booking_service_return(branch_id,invoice_id))';
  if position(needle in definition)=0 then
    raise exception 'Cashier booking queue JSON shape changed; add service-return permission explicitly';
  end if;
  execute replace(definition,needle,replacement);
end $$;

create function private.list_customer_booking_service_return_units(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; base_order public.business_orders; actor uuid:=auth.uid();
  unit record; ctx jsonb; slice jsonb; items jsonb:='[]'::jsonb; already_returned boolean;
  materials_used boolean; can_return boolean;
begin
  if actor is null or p_invoice is null then
    raise exception 'Signed-in owner or authorized manager required' using errcode='42501';
  end if;
  select * into i from public.business_invoices where invoice_id=p_invoice
    and created_by='customer_booking' and status='active' and reward_snapshot is null;
  if not found or not private.can_manage_customer_booking_service_return(i.branch_id,p_invoice) then
    raise exception 'Authorized multi-service booking return required' using errcode='42501';
  end if;
  select * into strict base_order from public.business_orders where order_id=i.order_id
    and branch_id=i.branch_id and order_type='service' and created_by='customer_booking';

  for unit in
    select o.order_id,b.id booking_id,b.branch_id,o.status work_status,b.status booking_status,
      o.service_name,
      coalesce(a.line_id,(select oi.order_item_id::text from public.business_order_items oi
        where oi.order_id=o.order_id and oi.item_id=b.catalog_item_id and oi.quantity=1
        order by oi.created_at,oi.order_item_id limit 1)) line_id
    from public.business_orders o
    join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
    left join private.customer_booking_service_addons a on a.service_order_id=o.order_id
      and a.invoice_id=i.invoice_id and a.service_booking_id=b.id
    where o.branch_id=i.branch_id and o.order_type='service'
      and ((o.order_id=i.order_id and o.created_by='customer_booking')
        or (a.service_order_id is not null and o.created_by='customer_booking_addon'))
    order by b.booking_date,b.booking_time,o.order_id
  loop
    if unit.line_id is null then continue; end if;
    select exists(select 1 from private.customer_booking_service_returns r
      where r.invoice_id=p_invoice and r.line_id=unit.line_id)
      or exists(select 1 from private.cashier_service_cancellations c
      where c.order_id=unit.order_id or c.booking_id=unit.booking_id) into already_returned;
    select exists(select 1 from private.service_material_consumptions c
        join private.service_work_ledger e on e.event_id=c.work_event where e.order_id=unit.order_id)
      or exists(select 1 from private.service_material_cost_assessments m
        where m.order_id=unit.order_id and m.material_quantity>0) into materials_used;
    can_return:=not already_returned and not materials_used and unit.work_status in('received','in_progress','completed','delivered')
      and (unit.work_status not in('completed','delivered') or unit.booking_status in('completed','delivered'));
    ctx:=private.customer_booking_service_return_context(p_invoice,unit.order_id);
    slice:=private.cashier_refund_slice_core(ctx->'quote',unit.line_id,0,1);
    items:=items||jsonb_build_array(jsonb_build_object(
      'order_id',unit.order_id,'booking_id',unit.booking_id,'line_id',unit.line_id,
      'service_name',unit.service_name,'work_status',unit.work_status,'booking_status',unit.booking_status,
      'line_amount',(slice->>'amount')::numeric,'refund_amount',(slice->>'amount')::numeric,
      'tax_amount_exact',(slice->>'tax_amount_exact')::numeric,'discount_exact',(slice->>'discount_exact')::numeric,
      'points_spent',coalesce((select sum(spend.points) from private.mixed_points_invoice_bindings binding
        join private.mixed_points_spend_lines spend on spend.reservation_id=binding.reservation_id
        where binding.invoice_id=p_invoice and spend.line_id=unit.line_id),0),
      'points_restored',coalesce((select sum(restoration.points) from private.mixed_points_invoice_bindings binding
        join private.mixed_points_lot_restorations restoration on restoration.reservation_id=binding.reservation_id
        where binding.invoice_id=p_invoice and restoration.source_id in
          (select r.request_id from private.customer_booking_service_returns r
            where r.invoice_id=p_invoice and r.line_id=unit.line_id)),0),
      'commission_earned',coalesce((select sum(c.amount) from private.cashier_service_commissions c
        where c.order_id=unit.order_id),0),
      'commission_reversed',coalesce((select sum(c.amount) from private.customer_booking_commission_reversals c
        where c.invoice_id=p_invoice and c.order_id=unit.order_id),0),
      'materials_used',materials_used,
      'manager_approval_required',true,
      'required_permissions',case when unit.work_status in('received','in_progress')
        then jsonb_build_array('booking_management','refunds','cancel')
        else jsonb_build_array('booking_management','refunds') end,
      'pin_policy_active',coalesce((select p.pin_required from private.cashier_pin_branch_policy p where p.branch_id=unit.branch_id),false),
      'already_returned',already_returned,'material_use_review_required',materials_used,
      'returnable',can_return));
  end loop;
  return jsonb_build_object('invoice_id',p_invoice,'branch_id',i.branch_id,
    'invoice_total',i.total,'invoice_status',i.status,'service_units',items,
    'card_refund_enabled',false,'provider_invoked',false,'tax_credit_note_issued',false);
end $$;
revoke all on function private.list_customer_booking_service_return_units(text)
  from public,anon,authenticated,service_role;
grant execute on function private.list_customer_booking_service_return_units(text) to authenticated;

create function public.list_customer_booking_service_return_units(p_invoice text)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.list_customer_booking_service_return_units($1)
$$;
revoke all on function public.list_customer_booking_service_return_units(text) from public,anon,service_role;
grant execute on function public.list_customer_booking_service_return_units(text) to authenticated;

notify pgrst,'reload schema';
commit;
