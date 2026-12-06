begin;

-- Managers may read customer-visible return outcomes when they have booking
-- management access, but internal reasons, commissions, stock disposition and
-- actor identity are restricted to managers who hold the explicit return
-- action permissions. The owner remains branch-scoped. Do not require the
-- invoice to remain active: historical audit detail remains reviewable after
-- its final service return closes the original invoice.
create or replace function private.customer_booking_service_returns_reader(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; actor uuid:=auth.uid();
  allowed boolean; manager_view boolean; result jsonb;
begin
  if actor is null or p_invoice is null then
    raise exception 'Sign-in and exact invoice required' using errcode='42501';
  end if;
  select * into i from public.business_invoices where invoice_id=p_invoice
    and created_by='customer_booking';
  if not found then raise exception 'Original booking invoice required' using errcode='42501'; end if;
  select * into o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id;
  manager_view:=
    (private.active_staff_role()='owner' and private.can_access_branch(i.branch_id))
    or (private.active_staff_role()='manager'
      and private.can_access_branch(i.branch_id)
      and private.can_cashier_branch(i.branch_id)
      and exists(select 1 from public.staff_profiles s where s.user_id=actor and s.is_active
        and coalesce((s.permissions->>'booking_management')::boolean,false)
        and coalesce((s.permissions->>'cancel')::boolean,false)
        and coalesce((s.permissions->>'refunds')::boolean,false)));
  select coalesce(o.customer_id=actor,false)
    or (private.active_staff_role()='owner' and private.can_access_branch(i.branch_id))
    or (private.active_staff_role()='manager' and private.can_access_branch(i.branch_id)
      and exists(select 1 from public.staff_profiles s where s.user_id=actor and s.is_active
        and coalesce((s.permissions->>'booking_management')::boolean,false)))
    into allowed;
  if not coalesce(allowed,false) then
    raise exception 'Own booking or scoped manager access required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',r.request_id,
    'return_number','SH-SRV-RET-'||lpad(r.return_number::text,greatest(6,length(r.return_number::text)),'0'),
    'order_id',r.order_id,'booking_id',r.booking_id,'line_id',r.line_id,
    'service_name',r.allocation_snapshot->'quote_line'->>'name',
    'service_name_en',r.allocation_snapshot->'quote_line'->>'name_en',
    'expected_status',r.expected_status,'cancelled',r.cancelled,
    'customer_status',case when r.cancelled then 'cancelled' else 'refunded' end,
    'refund_amount',r.refund_amount,'tax_amount_exact',r.tax_amount_exact,
    'discount_exact',r.discount_exact,
    'points_spent',coalesce((select sum(s.points) from private.mixed_points_invoice_bindings binding
       join private.mixed_points_spend_lines s on s.reservation_id=binding.reservation_id
      where binding.invoice_id=r.invoice_id and s.line_id=r.line_id),0),
    'points_restored',coalesce((select sum(x.points) from private.mixed_points_invoice_bindings binding
       join private.mixed_points_lot_restorations x on x.reservation_id=binding.reservation_id
      where binding.invoice_id=r.invoice_id and x.source_id=r.request_id),0),
    'commission_reversed',case when manager_view then coalesce((select sum(c.amount)
      from private.customer_booking_commission_reversals c where c.invoice_id=r.invoice_id
        and c.order_id=r.order_id),0) else null end,
    'inventory_restored',case when manager_view then coalesce((r.result->>'inventory_restored')::boolean,false) else null end,
    'inventory_note',case when manager_view then r.result->>'inventory_note' else null end,
    'reason',case when manager_view then r.reason else null end,
    'created_at',r.created_at,
    'actor_id',case when manager_view then r.actor_id else null end,
    'actor_name',case when manager_view then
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

notify pgrst,'reload schema';
commit;
