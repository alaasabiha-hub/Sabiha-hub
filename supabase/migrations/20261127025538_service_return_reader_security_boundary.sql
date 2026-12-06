begin;

-- Keep the ownership/branch-scoped reader in the private schema. The public
-- Data API entrypoint is invoker-only and delegates to this checked reader.
create or replace function private.customer_booking_service_returns_reader(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; actor uuid:=auth.uid(); allowed boolean; result jsonb;
begin
  if actor is null or p_invoice is null then
    raise exception 'Sign-in and exact invoice required' using errcode='42501';
  end if;
  select * into i from public.business_invoices
   where invoice_id=p_invoice and created_by='customer_booking';
  if not found then raise exception 'Original booking invoice required' using errcode='42501'; end if;
  select * into o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id;
  select coalesce(o.customer_id=actor,false)
    or (private.active_staff_role()='owner' and private.can_access_branch(i.branch_id))
    or (private.active_staff_role()='manager' and private.can_access_branch(i.branch_id)
      and exists(select 1 from public.staff_profiles s where s.user_id=actor and s.is_active
        and coalesce((s.permissions->>'booking_management')::boolean,false))) into allowed;
  if not coalesce(allowed,false) then
    raise exception 'Own booking or scoped manager access required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('request_id',r.request_id,
    'return_number','SH-SRV-RET-'||lpad(r.return_number::text,greatest(6,length(r.return_number::text)),'0'),
    'order_id',r.order_id,'booking_id',r.booking_id,'line_id',r.line_id,
    'service_name',r.allocation_snapshot->'quote_line'->>'name',
    'service_name_en',r.allocation_snapshot->'quote_line'->>'name_en',
    'expected_status',r.expected_status,'cancelled',r.cancelled,
    'refund_amount',r.refund_amount,'tax_amount_exact',r.tax_amount_exact,
    'discount_exact',r.discount_exact,'reason',r.reason,'created_at',r.created_at,
    'actor_id',case when private.active_staff_role() in('owner','manager') then r.actor_id else null end)
    order by r.created_at,r.request_id),'[]'::jsonb) into result
    from private.customer_booking_service_returns r where r.invoice_id=p_invoice;
  return jsonb_build_object('invoice_id',p_invoice,'service_returns',result,
    'original_invoice_unchanged',true,'card_refunds_enabled',false);
end $$;
revoke all on function private.customer_booking_service_returns_reader(text)
  from public,anon,authenticated,service_role;
grant execute on function private.customer_booking_service_returns_reader(text) to authenticated;

create or replace function public.list_customer_booking_service_returns(p_invoice text)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.customer_booking_service_returns_reader($1)
$$;
revoke all on function public.list_customer_booking_service_returns(text) from public,anon,service_role;
grant execute on function public.list_customer_booking_service_returns(text) to authenticated;

notify pgrst,'reload schema';
commit;
