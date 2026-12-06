begin;

-- Return one exact service line from a multi-service original customer-booking
-- invoice. Financial terms remain immutable. Only cash already collected on a
-- fully settled cash invoice can be returned; card/mixed/provider cases fail
-- closed until an approved processor-confirmed route exists.
create sequence private.customer_booking_service_return_number_seq;
revoke all on sequence private.customer_booking_service_return_number_seq
  from public,anon,authenticated,service_role;

create table private.customer_booking_service_returns (
  request_id uuid primary key,
  return_number bigint not null unique,
  invoice_id text not null references public.business_invoices(invoice_id),
  order_id uuid not null references public.business_orders(order_id),
  booking_id uuid not null references public.bookings(id),
  line_id text not null,
  branch_id uuid not null references public.business_branches(branch_id),
  shift_id uuid not null references public.business_cashier_shifts(shift_id),
  actor_id uuid not null references auth.users(id),
  expected_status text not null,
  cancelled boolean not null,
  physical_clearance_confirmed boolean not null,
  line_amount numeric(12,2) not null check(line_amount>=0 and round(line_amount,2)=line_amount),
  refund_amount numeric(12,2) not null check(refund_amount>=0 and round(refund_amount,2)=refund_amount),
  tax_amount_exact numeric(18,5) not null check(tax_amount_exact>=0),
  discount_exact numeric(18,5) not null check(discount_exact>=0),
  quote_hash text not null check(quote_hash ~ '^[0-9a-f]{64}$'),
  reason text not null check(length(trim(reason)) between 5 and 500),
  payload jsonb not null,
  allocation_snapshot jsonb not null,
  result jsonb not null,
  creator_xid bigint not null,
  created_at timestamptz not null default clock_timestamp(),
  unique(invoice_id,line_id),
  unique(request_id,invoice_id)
);
alter table private.customer_booking_service_returns enable row level security;
revoke all on private.customer_booking_service_returns from public,anon,authenticated,service_role;
create trigger immutable_customer_booking_service_return
  before update or delete on private.customer_booking_service_returns
  for each row execute function private.immutable_loyalty_policy();

alter table public.business_payment_events
  add column booking_service_return_id uuid
    references private.customer_booking_service_returns(request_id)
    deferrable initially deferred;
drop index if exists public.one_invoice_legacy_full_refund;
create unique index one_invoice_legacy_full_refund
  on public.business_payment_events(invoice_id)
  where event_type='refund' and refund_part_id is null and booking_service_return_id is null;
create unique index one_booking_service_return_payment
  on public.business_payment_events(booking_service_return_id)
  where booking_service_return_id is not null;

-- Keep owner reporting on the immutable invoice plus append-only cash return
-- facts. No official tax-credit document is created from this internal split.
create or replace function private.cashier_invoice_refunded_amount(p_invoice text)
returns numeric language sql stable security invoker set search_path=pg_catalog as $$
  select case when exists(select 1 from private.cashier_invoice_postings p where p.invoice_id=p_invoice)
                   or exists(select 1 from public.business_invoices i where i.invoice_id=p_invoice
                     and i.created_by='customer_booking')
                   or exists(select 1 from private.customer_booking_full_cash_refunds f where f.invoice_id=p_invoice)
    then coalesce((select sum(e.amount) from public.business_payment_events e
                   where e.invoice_id=p_invoice and e.event_type='refund'),0)
    else 0 end
$$;
create or replace function private.cashier_invoice_refunded_tax(p_invoice text)
returns numeric language sql stable security invoker set search_path=pg_catalog as $$
  select case
    when exists(select 1 from private.cashier_full_refunds f where f.invoice_id=p_invoice)
      then coalesce((select (coalesce(i.current_terms_snapshot,i.tax_terms_snapshot)#>>'{quote,tax_amount_exact}')::numeric
        from public.business_invoices i where i.invoice_id=p_invoice),0)
    when exists(select 1 from private.customer_booking_full_cash_refunds f where f.invoice_id=p_invoice)
      then coalesce((select (coalesce(i.current_terms_snapshot,i.tax_terms_snapshot)#>>'{quote,tax_amount_exact}')::numeric
        from public.business_invoices i where i.invoice_id=p_invoice),0)
    else coalesce((select sum(x.tax_amount_exact) from private.cashier_partial_refund_lines x
                    where x.invoice_id=p_invoice),0)
       + coalesce((select sum(r.tax_amount_exact) from private.customer_booking_service_returns r
                    where r.invoice_id=p_invoice and r.refund_amount>0),0)
  end
$$;
revoke all on function private.cashier_invoice_refunded_amount(text),
  private.cashier_invoice_refunded_tax(text) from public,anon,authenticated,service_role;

create function private.customer_booking_service_return_context(p_invoice text,p_order uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; b public.bookings;
  addon private.customer_booking_service_addons; snapshot jsonb; source_terms jsonb;
  source_quote jsonb; discounted_quote jsonb; line_id text;
  service_id uuid; quoted jsonb; terms_line jsonb;
begin
  select * into i from public.business_invoices where invoice_id=p_invoice;
  if not found or i.created_by<>'customer_booking' or i.reward_snapshot is not null
     or i.status<>'active' or i.invoice_id not like 'BOOKING-%' then
    raise exception 'Active original customer booking invoice required' using errcode='55000';
  end if;
  select * into o from public.business_orders where order_id=p_order and branch_id=i.branch_id
    and order_type='service' and booking_id is not null
    and created_by in('customer_booking','customer_booking_addon');
  if not found then raise exception 'Service order on this original booking invoice required' using errcode='42501'; end if;
  select * into b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  if not found then raise exception 'Linked service booking required' using errcode='55000'; end if;

  select * into addon from private.customer_booking_service_addons
    where service_order_id=o.order_id and invoice_id=i.invoice_id;
  if found then
    line_id:=addon.line_id; service_id:=addon.service_item_id;
    if o.created_by<>'customer_booking_addon' or addon.branch_id<>i.branch_id
       or addon.service_booking_id<>b.id or addon.original_order_id<>i.order_id
       or not exists(select 1 from private.customer_booking_service_addon_acceptances a
         where a.request_id=addon.request_id and a.invoice_id=i.invoice_id
           and a.customer_id=addon.accepted_by and a.branch_id=i.branch_id) then
      raise exception 'Accepted add-on service linkage is inconsistent' using errcode='55000';
    end if;
  else
    if o.created_by<>'customer_booking' or o.order_id<>i.order_id
       or i.invoice_id<>'BOOKING-'||b.id::text then
      raise exception 'Canonical original booking service required' using errcode='42501';
    end if;
    service_id:=b.catalog_item_id;
    -- The original order line is the first line written with the booking.
    -- Accepted add-ons append later lines to this same original order, so
    -- item id alone is not a sufficient identity when the same service repeats.
    select oi.order_item_id::text into line_id
      from public.business_order_items oi
     where oi.order_id=o.order_id and oi.item_id=service_id and oi.quantity=1
     order by oi.created_at,oi.order_item_id limit 1;
    if line_id is null then raise exception 'Exact original service line required' using errcode='55000'; end if;
  end if;

  -- Points replace current_terms_snapshot.quote with a loyalty quote that is
  -- not the tax/refund arithmetic snapshot. Rebuild the source from immutable
  -- accepted terms (latest add-on snapshot when present), then prefer the
  -- immutable cashier discount revision if one was approved before collection.
  select a.terms_snapshot into source_terms from private.customer_booking_service_addons a
   where a.invoice_id=i.invoice_id order by a.created_at desc,a.request_id desc limit 1;
  source_terms:=coalesce(source_terms,i.accepted_tax_terms_snapshot,i.tax_terms_snapshot);
  select r.snapshot into discounted_quote from private.customer_booking_invoice_financial_revisions r
   where r.invoice_id=i.invoice_id order by r.created_at desc,r.revision_id desc limit 1;
  snapshot:=coalesce(i.current_terms_snapshot,i.tax_terms_snapshot);
  if snapshot->>'state'='cashier_discount_applied' then
    source_quote:=snapshot;
  elsif snapshot->'loyalty' ? 'reservation_id' then
    -- The accepted points quote already contains the exact post-redemption
    -- per-line refundable cents and tax. Add only the arithmetic version tag
    -- needed by the shared slicer; do not reconstruct the reduction.
    source_quote:=(snapshot->'quote')||jsonb_build_object('arithmetic_version','cashier_tax_v2');
  else
    source_quote:=coalesce(discounted_quote,source_terms->'quote');
  end if;
  if source_terms is null or source_quote is null then
    raise exception 'Immutable pre-collection price and tax quote required for service return' using errcode='55000';
  end if;
  select q.value into quoted from jsonb_array_elements(source_quote->'lines') q(value)
    where q.value->>'line_id'=line_id;
  select t.value into terms_line from jsonb_array_elements(source_terms->'lines') t(value)
    where t.value->>'line_id'=line_id;
  if line_id is null or quoted is null or terms_line is null
     or terms_line->>'item_type'<>'service' or terms_line->>'item_id'<>service_id::text
     or terms_line->'classification' is null
     or jsonb_typeof(quoted->'quantity') is distinct from 'number'
     or (quoted->>'quantity')::integer<>1 then
    raise exception 'Frozen single-service line and reviewed tax classification required' using errcode='55000';
  end if;
  return jsonb_build_object('invoice_id',i.invoice_id,'branch_id',i.branch_id,'invoice_total',i.total,
    'invoice_discount',i.discount,'order_id',o.order_id,'booking_id',b.id,'line_id',line_id,
    'item_id',service_id,'item_type','service','status',o.status,'booking_status',b.status,
    'quote',source_quote,'invoice_lines',source_terms->'lines',
    'quoted_line',quoted,'terms_line',terms_line,
    'terms_hash',source_terms->>'terms_hash','tax_assumed',false);
end $$;
revoke all on function private.customer_booking_service_return_context(text,uuid)
  from public,anon,authenticated,service_role;

create function private.preview_customer_booking_service_return(
  p_invoice text,p_order uuid,p_expected_status text,p_physical_clearance boolean
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare ctx jsonb; branch uuid; actor uuid; role_name text; o public.business_orders;
  b public.bookings; inv public.business_invoices; sale public.business_payment_events;
  line jsonb; slice jsonb; prior_refunds numeric:=0; cash_available numeric:=0;
  amount numeric; cancellation boolean; span private.service_resource_spans;
  hash_payload jsonb; service_count integer;
begin
  ctx:=private.customer_booking_service_return_context(p_invoice,p_order);
  branch:=(ctx->>'branch_id')::uuid;
  actor:=private.cashier_cart_actor(branch);
  role_name:=private.active_staff_role();
  if role_name not in('owner','manager') then
    raise exception 'Management approval required for service return' using errcode='42501';
  end if;
  if role_name='manager' and not exists(select 1 from public.staff_profiles s
      where s.user_id=actor and s.is_active
        and coalesce((s.permissions->>'booking_management')::boolean,false)
        and coalesce((s.permissions->>'cancel')::boolean,false)
        and coalesce((s.permissions->>'refunds')::boolean,false)) then
    raise exception 'Explicit booking, cancellation and refund permissions required' using errcode='42501';
  end if;
  if exists(select 1 from private.cashier_pin_branch_policy p where p.branch_id=branch and p.pin_required) then
    perform private.cashier_require_pin_action(branch,'refunds');
    if p_expected_status in('received','in_progress') then
      perform private.cashier_require_pin_action(branch,'cancel');
    end if;
  end if;

  select * into strict inv from public.business_invoices where invoice_id=p_invoice;
  select * into strict o from public.business_orders where order_id=p_order and branch_id=branch;
  select * into strict b from public.bookings where id=(ctx->>'booking_id')::uuid and branch_id=branch;
  if p_expected_status is distinct from o.status or o.status in('cancelled','void')
     or p_expected_status not in('received','in_progress','quality_check','completed','delivered') then
    raise exception 'Service changed or is not returnable; refresh first' using errcode='40001';
  end if;
  cancellation:=p_expected_status in('received','in_progress');
  if cancellation and b.status not in('pending','confirmed','in_progress') then
    raise exception 'Only an unfinished original booking can be canceled through this route' using errcode='55000';
  end if;
  if cancellation and p_expected_status='in_progress' and p_physical_clearance is distinct from true then
    raise exception 'Confirm the vehicle and equipment are physically clear before stopping service' using errcode='55000';
  end if;
  if p_expected_status='quality_check' then
    raise exception 'Quality-check services require owner review; no automatic service return was recorded' using errcode='55000';
  end if;
  if p_expected_status in('completed','delivered') and b.status not in('completed','delivered') then
    raise exception 'Completed service and booking status must agree before financial return' using errcode='55000';
  end if;
  if exists(select 1 from private.cashier_service_cancellations c
       where c.order_id=p_order or c.booking_id=b.id)
     or exists(select 1 from private.customer_booking_service_returns r
       where r.invoice_id=p_invoice and r.line_id=ctx->>'line_id') then
    raise exception 'This exact service line was already canceled or returned' using errcode='40001';
  end if;
  if exists(select 1 from private.service_material_consumptions c
       join private.service_work_ledger e on e.event_id=c.work_event where e.order_id=p_order)
     or exists(select 1 from private.service_material_cost_assessments a
       where a.order_id=p_order and a.material_quantity>0) then
    raise exception 'Recorded material use requires a separately reviewed inventory adjustment' using errcode='55000';
  end if;
  if not private.customer_booking_tax_terms_collectible(p_invoice)
     or private.customer_booking_installment_branch(p_invoice) is distinct from branch then
    raise exception 'Current owner-reviewed invoice tax terms required; no tax is inferred' using errcode='55000';
  end if;
  select count(*) into service_count from jsonb_array_elements(ctx->'invoice_lines') q(value)
    where q.value->>'item_type'='service';
  if service_count<2 then raise exception 'Multi-service original invoice required for a service-line return' using errcode='55000'; end if;
  select q.value into line from jsonb_array_elements(ctx->'invoice_lines') q(value)
    where q.value->>'line_id'=ctx->>'line_id';
  slice:=private.cashier_refund_slice_core(ctx->'quote',ctx->>'line_id',0,1);
  amount:=(slice->>'amount')::numeric;
  if amount<0 or amount<>round(amount,2) then raise exception 'Exact reviewed line amount required' using errcode='55000'; end if;

  -- Only a cash sale with no card/gateway evidence is supported. If it settled
  -- from installments, every installment must be cash and net to the one sale.
  select * into sale from public.business_payment_events e
   where e.invoice_id=p_invoice and e.event_type='sale';
  if not found or sale.method<>'cash' or sale.amount<>inv.total or inv.status<>'active'
     or exists(select 1 from private.customer_booking_full_cash_refunds f where f.invoice_id=p_invoice)
     or exists(select 1 from private.paymob_intents g where g.invoice_id=p_invoice)
     or exists(select 1 from private.cashier_invoice_payment_parts x where x.invoice_id=p_invoice and x.method<>'cash')
     or exists(select 1 from private.card_terminal_confirmations c where c.invoice_id=p_invoice) then
    raise exception 'One fully settled cash-only booking invoice is required; card/provider returns are disabled' using errcode='55000';
  end if;
  if exists(select 1 from private.cashier_invoice_payment_parts x where x.invoice_id=p_invoice)
     and (select coalesce(sum(x.amount),0) from private.cashier_invoice_payment_parts x where x.invoice_id=p_invoice)
       - (select coalesce(sum(e.amount),0) from public.business_payment_events e
           where e.invoice_id=p_invoice and e.event_type='collection_refund' and e.method='cash')<>sale.amount then
    raise exception 'Cash installment settlement does not reconcile exactly to the original sale' using errcode='55000';
  end if;
  select coalesce(sum(e.amount),0) into prior_refunds from public.business_payment_events e
    where e.invoice_id=p_invoice and e.event_type='refund';
  cash_available:=greatest(sale.amount-prior_refunds,0);
  if amount>cash_available then raise exception 'Service return exceeds collected cash still available' using errcode='22023'; end if;
  if p_expected_status in('completed','delivered') and amount=0
     and exists(select 1 from private.cashier_service_earnings e where e.order_id=p_order) then
    raise exception 'Zero-cash completed service needs owner compensation review' using errcode='55000';
  end if;

  select count(*) into service_count from jsonb_array_elements(ctx->'quote'->'lines') q(value)
   where q.value->>'item_type'='service';
  hash_payload:=jsonb_build_object('version','customer_booking_service_return_v1',
    'invoice_id',p_invoice,'order_id',p_order,'booking_id',b.id,'branch_id',branch,
    'line_id',ctx->>'line_id','expected_status',p_expected_status,'cancelled',cancellation,
    'physical_clearance',coalesce(p_physical_clearance,false),'line_amount',amount,
    'refund_amount',amount,'cash_available',cash_available,'tax_amount_exact',slice->'tax_amount_exact',
    'discount_exact',slice->'discount_exact','terms_hash',ctx->>'terms_hash',
    'sale_payment_id',sale.payment_id,'slice',slice,'quote_line',line);
  return jsonb_build_object('kind','customer_booking_service_return_quote_v1','quote_only',true,
    'financial_event_created',false,'invoice_id',p_invoice,'order_id',p_order,'booking_id',b.id,
    'line_id',ctx->>'line_id','service_status',p_expected_status,'cancelled',cancellation,
    'line_amount',amount,'refund_amount',amount,'cash_available',cash_available,
    'tax_amount_exact',slice->'tax_amount_exact','discount_exact',slice->'discount_exact',
    'currency','EGP','card_refund_enabled',false,'provider_invoked',false,
    'tax_credit_note_issued',false,
    'quote_hash',encode(extensions.digest(hash_payload::text,'sha256'),'hex'));
end $$;
revoke all on function private.preview_customer_booking_service_return(text,uuid,text,boolean)
  from public,anon,authenticated,service_role;
grant execute on function private.preview_customer_booking_service_return(text,uuid,text,boolean)
  to authenticated;
create function public.preview_customer_booking_service_return(
  p_invoice text,p_order uuid,p_expected_status text,p_physical_clearance boolean default false
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.preview_customer_booking_service_return($1,$2,$3,$4)
$$;
revoke all on function public.preview_customer_booking_service_return(text,uuid,text,boolean)
  from public,anon;
grant execute on function public.preview_customer_booking_service_return(text,uuid,text,boolean)
  to authenticated;

create function private.guard_customer_booking_service_return_payment()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if new.booking_service_return_id is null then return new; end if;
  if new.event_type<>'refund' or new.method<>'cash'
     or new.payment_id<>new.booking_service_return_id
     or not exists(select 1 from private.customer_booking_service_returns r
       join public.business_cashier_shifts s on s.shift_id=r.shift_id
       where r.request_id=new.booking_service_return_id and r.invoice_id=new.invoice_id
         and r.shift_id=new.shift_id and r.actor_id=auth.uid()
         and r.creator_xid=txid_current() and r.refund_amount=new.amount
         and r.refund_amount>0 and r.branch_id=s.branch_id) then
    raise exception 'Exact current cash service-return proof required' using errcode='42501';
  end if;
  return new;
end $$;
revoke all on function private.guard_customer_booking_service_return_payment()
  from public,anon,authenticated,service_role;
create trigger guard_customer_booking_service_return_payment
  before insert on public.business_payment_events
  for each row execute function private.guard_customer_booking_service_return_payment();

create function private.restore_customer_booking_service_return_points(p_request uuid)
returns void language plpgsql security definer set search_path=pg_catalog set lock_timeout='20s' as $$
declare r private.customer_booking_service_returns; binding private.mixed_points_invoice_bindings;
  reservation private.mixed_points_reservations; policy private.mixed_points_policy_versions;
  spend private.mixed_points_spend_lines; restored_points bigint:=0; remaining bigint; part bigint; lot record;
  should_restore boolean;
begin
  select * into r from private.customer_booking_service_returns where request_id=p_request;
  if not found or r.creator_xid<>txid_current() or r.actor_id<>auth.uid() then
    raise exception 'Current canonical booking service return proof required' using errcode='55000';
  end if;
  select * into binding from private.mixed_points_invoice_bindings where invoice_id=r.invoice_id;
  if not found then return; end if;
  select * into strict reservation from private.mixed_points_reservations where request_id=binding.reservation_id;
  perform pg_advisory_xact_lock(hashtextextended('mixed-points-wallet-id:'||reservation.wallet_id::text,0));
  select * into strict policy from private.mixed_points_policy_versions where version_id=reservation.spending_policy_id;
  should_restore:=policy.rules->>'cancellation'='restore_points';
  select * into spend from private.mixed_points_spend_lines
    where reservation_id=reservation.request_id and line_id=r.line_id;
  if not found then return; end if;
  if spend.quantity<>1 then raise exception 'Booking service line point allocation must be one unit' using errcode='55000'; end if;
  insert into private.mixed_points_returned_units(reservation_id,line_id,unit_number,source_id,source_kind,points,restored)
    values(reservation.request_id,spend.line_id,1,r.request_id,'refund',spend.points,should_restore)
    on conflict(reservation_id,line_id,unit_number) do nothing;
  if not should_restore then return; end if;
  select coalesce(sum(points),0) into restored_points from private.mixed_points_returned_units
    where reservation_id=reservation.request_id and source_id=r.request_id and restored;
  remaining:=restored_points;
  for lot in select x.lot_id,x.points-coalesce((select sum(y.points)
      from private.mixed_points_lot_restorations y where y.reservation_id=x.reservation_id
        and y.lot_id=x.lot_id),0) available
      from private.mixed_points_reservation_lots x
      where x.reservation_id=reservation.request_id order by x.lot_id loop
    part:=least(remaining,lot.available);
    if part>0 then
      insert into private.mixed_points_lot_restorations(reservation_id,lot_id,source_id,points)
        values(reservation.request_id,lot.lot_id,r.request_id,part) on conflict do nothing;
      remaining:=remaining-part;
    end if;
    exit when remaining=0;
  end loop;
  if remaining<>0 then raise exception 'Service-return point restoration exceeds original reservation' using errcode='55000'; end if;
end $$;
revoke all on function private.restore_customer_booking_service_return_points(uuid)
  from public,anon,authenticated,service_role;

-- Route points returns to the exact service line and preserve the existing
-- cashier paths. There is no repricing and no restoration if the saved policy
-- says to forfeit the points on cancellation.
create or replace function private.mixed_points_canonical_return_received()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if tg_table_name='business_payment_events' then
    if new.booking_service_return_id is not null then
      perform private.restore_customer_booking_service_return_points(new.booking_service_return_id);
    elsif new.event_type='refund' then
      perform private.restore_mixed_points_units(new.invoice_id,coalesce(new.refund_part_id,new.payment_id),
        case when new.refund_part_id is null then 'full' else 'refund' end);
    end if;
  elsif tg_table_name='cashier_unpaid_service_credits' then
    perform private.restore_mixed_points_units(new.invoice_id,new.request_id,'credit');
  elsif tg_table_name='cashier_partial_refund_lines'
      and exists(select 1 from private.cashier_partial_refunds f where f.request_id=new.request_id and f.amount=0) then
    perform private.restore_mixed_points_units(new.invoice_id,new.request_id,'refund');
  end if;
  return new;
end $$;
revoke all on function private.mixed_points_canonical_return_received()
  from public,anon,authenticated,service_role;

-- Reconcile a service-line refund against only that service's completed
-- commission. Older full-invoice refunds still use the existing proportional
-- reconciler for the whole booking invoice.
create or replace function private.reconcile_customer_booking_commission_reversals(p_invoice text)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; b public.bookings;
  returned numeric; c record; target numeric; reversed numeric; delta numeric; payment uuid;
  service_return private.customer_booking_service_returns; service_return_id uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('booking-commission-return:'||p_invoice,0));
  select * into i from public.business_invoices where invoice_id=p_invoice for share;
  if not found or i.created_by<>'customer_booking' or i.total<=0 then return; end if;

  select e.payment_id,e.booking_service_return_id into payment,service_return_id
    from public.business_payment_events e
   where e.invoice_id=p_invoice and e.event_type='refund'
     and e.booking_service_return_id is not null
   order by e.created_at desc,e.payment_id desc limit 1;
  if service_return_id is not null then
    select * into strict service_return from private.customer_booking_service_returns
      where request_id=service_return_id;
    for c in select commission.order_id,commission.staff_id,commission.amount
      from private.cashier_service_commissions commission
      join private.cashier_service_earnings earning using(order_id,staff_id)
     where commission.order_id=service_return.order_id loop
      select coalesce(sum(x.amount),0) into reversed from private.customer_booking_commission_reversals x
       where x.order_id=c.order_id and x.staff_id=c.staff_id;
      delta:=c.amount-reversed;
      if delta>0 then
        insert into private.customer_booking_commission_reversals
          (payment_id,order_id,staff_id,invoice_id,branch_id,amount)
        values(payment,c.order_id,c.staff_id,p_invoice,i.branch_id,delta)
        on conflict(payment_id,order_id,staff_id) do nothing;
      end if;
    end loop;
    return;
  end if;

  select * into o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id
    and created_by='customer_booking' and order_type='service' and booking_id is not null;
  if not found or p_invoice<>'BOOKING-'||o.booking_id::text then return; end if;
  select * into b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  if not found or (select count(*) from public.business_orders x where x.booking_id=b.id and x.order_type='service')<>1 then return; end if;
  select coalesce(sum(e.amount),0), (array_agg(e.payment_id order by e.created_at desc,e.payment_id desc))[1]
    into returned,payment from public.business_payment_events e
    where e.invoice_id=p_invoice and e.event_type in('refund','collection_refund');
  if returned<=0 then return; end if;
  for c in
    select commission.order_id,commission.staff_id,commission.amount
      from private.cashier_service_commissions commission
      join private.cashier_service_earnings earning using(order_id,staff_id)
     where commission.order_id=o.order_id
        or exists(select 1 from private.customer_booking_service_addons addon
          where addon.invoice_id=p_invoice and addon.service_order_id=commission.order_id)
  loop
    target:=least(c.amount,round(c.amount*least(1,returned/i.total),2));
    select coalesce(sum(r.amount),0) into reversed from private.customer_booking_commission_reversals r
      where r.order_id=c.order_id and r.staff_id=c.staff_id;
    delta:=target-reversed;
    if delta>0 then
      insert into private.customer_booking_commission_reversals(payment_id,order_id,staff_id,invoice_id,branch_id,amount)
      values(payment,c.order_id,c.staff_id,p_invoice,i.branch_id,delta)
      on conflict(payment_id,order_id,staff_id) do nothing;
    end if;
  end loop;
end $$;

-- A booking invoice becomes refunded only after every immutable service line
-- has an exact cash return. Preserve the existing owner-only full-refund path.
create or replace function private.guard_customer_booking_installment_invoice_status()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare total_collected numeric; total_returned numeric; sale_amount numeric;
  service_line_count integer; accepted_lines jsonb;
begin
  if old.status='active' and new.status in('void','refunded')
    and old.created_by='customer_booking' and old.reward_snapshot is null then
    select coalesce(sum(amount),0) into total_collected
      from private.cashier_invoice_payment_parts where invoice_id=old.invoice_id;
    select coalesce(sum(amount),0) into total_returned
      from public.business_payment_events where invoice_id=old.invoice_id and event_type='collection_refund';
    if new.status='void' and total_returned<total_collected then
      raise exception 'Return collected booking installments before voiding invoice' using errcode='55000';
    end if;
    if new.status='refunded' then
      if exists(
        select 1 from private.customer_booking_full_cash_refunds proof
        join public.business_payment_events refund on refund.payment_id=proof.request_id
          and refund.invoice_id=proof.invoice_id and refund.event_type='refund'
          and refund.method='cash' and refund.amount=proof.amount
        where proof.invoice_id=old.invoice_id and proof.actor_id=auth.uid()
          and proof.creator_xid=txid_current() and private.active_staff_role()='owner'
          and proof.amount=private.cashier_invoice_payable(old.invoice_id)
          and total_returned=0
      ) then
        return new;
      end if;

      if current_setting('app.customer_booking_service_return_finalize_invoice',true)
           is distinct from old.invoice_id
        or not coalesce(private.can_access_branch(old.branch_id),false)
        or private.active_staff_role() not in('owner','manager') then
        raise exception 'Return collected booking installments before voiding invoice' using errcode='55000';
      end if;
      select coalesce(a.terms_snapshot->'lines',i.accepted_tax_terms_snapshot->'lines',
        i.tax_terms_snapshot->'lines','[]'::jsonb) into accepted_lines
        from public.business_invoices i
        left join lateral (select x.terms_snapshot from private.customer_booking_service_addons x
          where x.invoice_id=i.invoice_id order by x.created_at desc,x.request_id desc limit 1) a on true
       where i.invoice_id=old.invoice_id;
      select count(*) into service_line_count from jsonb_array_elements(coalesce(accepted_lines,'[]'::jsonb)) l(value)
       where l.value->>'item_type'='service';
      select e.amount into sale_amount from public.business_payment_events e
       where e.invoice_id=old.invoice_id and e.event_type='sale' and e.method='cash';
      if service_line_count<2 or sale_amount is null or sale_amount<>old.total
        or (select count(distinct r.line_id) from private.customer_booking_service_returns r
             where r.invoice_id=old.invoice_id)<>service_line_count
        or (select coalesce(sum(e.amount),0) from public.business_payment_events e
             where e.invoice_id=old.invoice_id and e.event_type='refund'
               and e.method='cash' and e.booking_service_return_id is not null)<>sale_amount
        or exists(select 1 from public.business_payment_events e where e.invoice_id=old.invoice_id
             and e.event_type='refund' and (e.method<>'cash' or e.booking_service_return_id is null))
        or exists(select 1 from private.paymob_intents p where p.invoice_id=old.invoice_id)
        or exists(select 1 from private.card_terminal_confirmations c where c.invoice_id=old.invoice_id) then
        raise exception 'Return collected booking installments before voiding invoice' using errcode='55000';
      end if;
    end if;
  end if;
  return new;
end $$;
revoke all on function private.guard_customer_booking_installment_invoice_status()
  from public,anon,authenticated,service_role;

create function private.confirm_customer_booking_service_return(
  p_request uuid,p_shift uuid,p_invoice text,p_order uuid,p_expected_status text,
  p_reason text,p_physical_clearance boolean,p_quote_hash text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare ctx jsonb; preview jsonb; actor uuid; branch uuid; shift_row public.business_cashier_shifts;
  o public.business_orders; b public.bookings; i public.business_invoices;
  prior private.customer_booking_service_returns; payload jsonb; result jsonb;
  sale public.business_payment_events; slice jsonb; line_id text; cancellation boolean;
  span private.service_resource_spans; event_id uuid; booking_event uuid; release_id uuid;
  now_at timestamptz; cash_refunds numeric:=0; returned_tax numeric;
  service_line_count integer; returned_line_count integer; returned_amount numeric;
  return_no bigint; return_display text;
begin
  if current_setting('transaction_isolation')<>'read committed' then
    raise exception 'Service returns require READ COMMITTED' using errcode='55000';
  end if;
  if p_request is null or p_shift is null or length(trim(coalesce(p_reason,''))) not between 5 and 500
     or coalesce(p_quote_hash,'') !~ '^[0-9a-f]{64}$' then
    raise exception 'Request, open shift, reason and current service-return quote required' using errcode='22023';
  end if;
  -- Idempotent replay must survive the final return changing the invoice from
  -- active to refunded. Authenticate against the proof's branch first.
  select * into prior from private.customer_booking_service_returns where request_id=p_request;
  if found then
    actor:=private.cashier_cart_actor(prior.branch_id);
    payload:=jsonb_build_object('shift',p_shift,'invoice',p_invoice,'order',p_order,
      'expected_status',p_expected_status,'reason',trim(p_reason),
      'physical_clearance',p_physical_clearance,'quote_hash',p_quote_hash);
    if prior.actor_id<>actor or prior.payload<>payload then
      raise exception 'Service-return request was already used with different details' using errcode='22023';
    end if;
    return prior.result||jsonb_build_object('replayed',true);
  end if;
  ctx:=private.customer_booking_service_return_context(p_invoice,p_order);
  branch:=(ctx->>'branch_id')::uuid;
  actor:=private.cashier_cart_actor(branch);
  payload:=jsonb_build_object('shift',p_shift,'invoice',p_invoice,'order',p_order,
    'expected_status',p_expected_status,'reason',trim(p_reason),
    'physical_clearance',p_physical_clearance,'quote_hash',p_quote_hash);
  perform pg_advisory_xact_lock(hashtextextended('customer-booking-service-return-request:'||p_request,0));
  select * into prior from private.customer_booking_service_returns where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.payload<>payload then
      raise exception 'Service-return request was already used with different details' using errcode='22023';
    end if;
    return prior.result||jsonb_build_object('replayed',true);
  end if;
  preview:=private.preview_customer_booking_service_return(p_invoice,p_order,p_expected_status,p_physical_clearance);
  if preview->>'quote_hash' is distinct from p_quote_hash then
    raise exception 'Service-return quote changed; refresh before confirmation' using errcode='40001';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-installment-invoice:'||p_invoice,0));
  perform pg_advisory_xact_lock(hashtextextended('service-work-command:'||p_request::text,0));
  perform pg_advisory_xact_lock(hashtextextended('service-work-actor:'||actor::text,0));
  perform pg_advisory_xact_lock(hashtextextended('service-work-pair:'||(ctx->>'booking_id'),0));
  select * into strict shift_row from public.business_cashier_shifts where shift_id=p_shift for update;
  if shift_row.branch_id<>branch or shift_row.status<>'open'
     or (shift_row.cashier_id<>actor and private.active_staff_role() not in('owner','manager')) then
    raise exception 'Authorized open cashier shift in the invoice branch required' using errcode='42501';
  end if;
  select * into strict i from public.business_invoices where invoice_id=p_invoice for update;
  select * into strict o from public.business_orders where order_id=p_order and branch_id=branch for update;
  select * into strict b from public.bookings where id=(ctx->>'booking_id')::uuid and branch_id=branch for update;
  if i.status<>'active' or o.status is distinct from p_expected_status then
    raise exception 'Original invoice or service state changed; refresh before return' using errcode='40001';
  end if;
  if exists(select 1 from private.customer_booking_service_returns r where r.invoice_id=p_invoice and r.line_id=ctx->>'line_id')
     or exists(select 1 from private.cashier_service_cancellations c where c.order_id=p_order or c.booking_id=b.id) then
    raise exception 'This service line already has a cancellation or return' using errcode='40001';
  end if;
  select * into strict sale from public.business_payment_events e
    where e.invoice_id=p_invoice and e.event_type='sale' for update;
  if sale.method<>'cash' then
    raise exception 'Card and mixed refunds require processor confirmation; no return was recorded' using errcode='55000';
  end if;
  select coalesce(sum(e.amount),0) into cash_refunds from public.business_payment_events e
    where e.invoice_id=p_invoice and e.event_type='refund' and e.method='cash';
  if (preview->>'refund_amount')::numeric > sale.amount-cash_refunds then
    raise exception 'Cash already returned exceeds the available original collection' using errcode='40001';
  end if;
  slice:=private.cashier_refund_slice_core(ctx->'quote',ctx->>'line_id',0,1);
  line_id:=ctx->>'line_id';
  cancellation:=coalesce((preview->>'cancelled')::boolean,false);

  if cancellation then
    perform private.lock_service_source_resource(b.id,null);
    select * into span from private.service_resource_spans s where s.booking_id=b.id for update;
    if span.span_id is not null and span.ended_at is not null then
      raise exception 'Physical service already ended; require owner review' using errcode='55000';
    end if;
    if (o.status='in_progress' or span.span_id is not null) and not p_physical_clearance then
      raise exception 'Confirmed physical clearance required before canceling active service' using errcode='55000';
    end if;
    if exists(select 1 from private.cashier_service_earnings e where e.order_id=o.order_id) then
      raise exception 'Earned completed service cannot be canceled' using errcode='55000';
    end if;
  elsif exists(select 1 from private.cashier_service_earnings e where e.order_id=o.order_id)
     and not exists(select 1 from private.cashier_service_commissions c
       join private.cashier_service_earnings e using(order_id,staff_id) where c.order_id=o.order_id) then
    raise exception 'Completed service commission ledger is inconsistent' using errcode='55000';
  end if;

  event_id:=gen_random_uuid(); booking_event:=gen_random_uuid(); now_at:=clock_timestamp();
  return_no:=nextval('private.customer_booking_service_return_number_seq');
  return_display:='SH-SRV-RET-'||lpad(return_no::text,greatest(6,length(return_no::text)),'0');
  result:=jsonb_build_object('kind','customer_booking_service_return_v1',
    'request_id',p_request,'return_number',return_display,'invoice_id',p_invoice,'order_id',p_order,
    'booking_id',b.id,'line_id',line_id,'service_status',o.status,
    'performed_status',case when cancellation then 'cancelled' else o.status end,
    'cancelled',cancellation,'refund_amount',(preview->>'refund_amount')::numeric,
    'tax_amount_exact',(preview->>'tax_amount_exact')::numeric,'discount_exact',(preview->>'discount_exact')::numeric,
    'currency','EGP','payment_event_recorded',(preview->>'refund_amount')::numeric>0,
    'cash_only',true,'provider_status','not_applicable',
    'inventory_restored',false,'inventory_note',case when cancellation then 'No recorded material use; no stock movement created' else 'Completed service materials remain consumed' end,
    'invoice_snapshot_unchanged',true,'tax_credit_note_issued',false,
    'loyalty_restoration_follows_policy',true);
  insert into private.customer_booking_service_returns(
    request_id,return_number,invoice_id,order_id,booking_id,line_id,branch_id,shift_id,actor_id,
    expected_status,cancelled,physical_clearance_confirmed,line_amount,refund_amount,
    tax_amount_exact,discount_exact,quote_hash,reason,payload,allocation_snapshot,result,creator_xid)
  values(p_request,return_no,p_invoice,p_order,b.id,
    line_id,branch,p_shift,actor,p_expected_status,cancellation,coalesce(p_physical_clearance,false),
    (slice->>'amount')::numeric,(preview->>'refund_amount')::numeric,
    (slice->>'tax_amount_exact')::numeric,(slice->>'discount_exact')::numeric,
    p_quote_hash,trim(p_reason),payload,slice,result,txid_current());
  if cancellation then
    insert into private.service_work_commands(request_id,actor_id,order_id,branch_id,payload,source_snapshot,state)
      values(p_request,actor,p_order,branch,jsonb_build_object('next_status','cancelled','reason',trim(p_reason)),
        private.service_work_source_snapshot(p_order),'prepared');
    insert into private.cashier_service_cancellations(request_id,actor_id,order_id,booking_id,invoice_id,
      branch_id,expected_status,reason,physical_clearance_confirmed,payload,result,creator_xid,created_at)
      values(p_request,actor,p_order,b.id,p_invoice,branch,o.status,trim(p_reason),
        coalesce(p_physical_clearance,false),payload,result,txid_current(),now_at);
    insert into private.service_work_ledger(event_id,command_id,actor_id,target_kind,order_id,
      expected_status,next_status,reason,purpose,creator_xid)
      values(event_id,p_request,actor,'order',p_order,o.status,'cancelled',trim(p_reason),
        'customer_booking_service_return',txid_current());
    insert into private.service_work_ledger(event_id,command_id,actor_id,target_kind,booking_id,
      expected_status,next_status,reason,purpose,creator_xid)
      values(booking_event,p_request,actor,'booking',b.id,b.status,'cancelled',trim(p_reason),
        'customer_booking_service_return',txid_current());
    if span.span_id is not null then
      release_id:=gen_random_uuid();
      insert into private.service_resource_events(event_id,request_id,actor_id,source_kind,booking_id,
        action,payload,occurred_at,creator_xid)
      values(release_id,event_id,actor,'booking',b.id,'release',
        jsonb_build_object('service_return_request',p_request,'work_event_id',event_id,
          'reason',trim(p_reason),'physical_clearance_confirmed',true),now_at,txid_current());
      update private.service_resource_spans set ended_at=now_at,end_event_id=release_id where span_id=span.span_id;
    end if;
    update public.bookings set status='cancelled' where id=b.id;
    update public.business_orders set status='cancelled',updated_at=now_at where order_id=o.order_id;
    update private.service_work_commands set state='succeeded',result=jsonb_build_object(
      'order_id',p_order,'booking_id',b.id,'performed_status','cancelled','service_return_id',p_request),
      resolved_at=now_at where request_id=p_request;
    update private.service_work_commands set acknowledged_at=now_at where request_id=p_request;
  end if;

  if (preview->>'refund_amount')::numeric>0 then
    insert into public.business_payment_events(payment_id,shift_id,invoice_id,event_type,method,amount,actor_id,booking_service_return_id)
      values(p_request,p_shift,p_invoice,'refund','cash',(preview->>'refund_amount')::numeric,actor,p_request);
  else
    perform private.restore_customer_booking_service_return_points(p_request);
  end if;
  if (preview->>'refund_amount')::numeric>0 then
    perform private.reconcile_customer_booking_commission_reversals(p_invoice);
  end if;
  -- Close the original invoice only when every exact accepted service line has
  -- been returned and the total cash refund equals the one original sale.
  select count(*) into service_line_count from jsonb_array_elements(ctx->'invoice_lines') l(value)
    where l.value->>'item_type'='service';
  select count(distinct r.line_id),coalesce(sum(e.amount),0)
    into returned_line_count,returned_amount
    from private.customer_booking_service_returns r
    left join public.business_payment_events e on e.booking_service_return_id=r.request_id
      and e.invoice_id=r.invoice_id and e.event_type='refund' and e.method='cash'
   where r.invoice_id=p_invoice;
  if service_line_count>=2 and returned_line_count=service_line_count and returned_amount=sale.amount then
    perform set_config('app.customer_booking_service_return_finalize_invoice',p_invoice,true);
    update public.business_invoices set status='refunded'
      where invoice_id=p_invoice and status='active';
  end if;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(actor::text,actor,'customer_booking_service_return','business_invoices',p_invoice,branch,
      trim(p_reason),result||jsonb_build_object('quote_hash',p_quote_hash));
  return result;
end $$;
revoke all on function private.confirm_customer_booking_service_return(uuid,uuid,text,uuid,text,text,boolean,text)
  from public,anon,authenticated,service_role;
grant execute on function private.confirm_customer_booking_service_return(uuid,uuid,text,uuid,text,text,boolean,text)
  to authenticated;
create function public.confirm_customer_booking_service_return(
  p_request uuid,p_shift uuid,p_invoice text,p_order uuid,p_expected_status text,
  p_reason text,p_physical_clearance boolean,p_quote_hash text
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.confirm_customer_booking_service_return($1,$2,$3,$4,$5,$6,$7,$8)
$$;
revoke all on function public.confirm_customer_booking_service_return(uuid,uuid,text,uuid,text,text,boolean,text)
  from public,anon;
grant execute on function public.confirm_customer_booking_service_return(uuid,uuid,text,uuid,text,text,boolean,text)
  to authenticated;

create function public.list_customer_booking_service_returns(p_invoice text)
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
    'discount_exact',r.discount_exact,'reason',r.reason,'created_at',r.created_at,
    'actor_id',case when private.active_staff_role() in('owner','manager') then r.actor_id else null end)
    order by r.created_at,r.request_id),'[]'::jsonb) into result
    from private.customer_booking_service_returns r where r.invoice_id=p_invoice;
  return jsonb_build_object('invoice_id',p_invoice,'service_returns',result,
    'original_invoice_unchanged',true,'card_refunds_enabled',false);
end $$;
revoke all on function public.list_customer_booking_service_returns(text) from public,anon,service_role;
grant execute on function public.list_customer_booking_service_returns(text) to authenticated;

notify pgrst,'reload schema';
commit;
