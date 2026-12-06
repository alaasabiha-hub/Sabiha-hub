begin;

-- This quote takes a row share lock on the current owner policy to bind the
-- redemption price to one policy revision. PostgreSQL disallows that lock in
-- a STABLE routine; declare the routine VOLATILE (the accurate classification)
-- so policy changes cannot race the customer's quote.
alter function private.customer_booking_points_quote(text,uuid,bigint) volatile;

-- Customers discover only service quotes attached to their own original
-- booking invoice. Internal worker IDs and owner tax evidence are omitted.
create function public.list_customer_booking_service_addon_quotes(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  if auth.uid() is null or p_invoice is null then
    raise exception 'Sign in and exact booking invoice required' using errcode='42501';
  end if;
  if not exists(select 1 from public.business_invoices i
      join public.business_orders o on o.order_id=i.order_id and o.branch_id=i.branch_id
      join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
     where i.invoice_id=p_invoice and i.invoice_id='BOOKING-'||b.id::text
       and i.created_by='customer_booking' and o.created_by='customer_booking'
       and o.customer_id=auth.uid()) then
    raise exception 'Own canonical booking invoice required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'request_id',q.request_id,'invoice_id',q.invoice_id,
    'service_name',q.quote->>'service_name','service_name_en',q.quote->>'service_name_en',
    'service_price',q.quote->'service_price',
    'booking_date',(q.starts_at at time zone br.time_zone)::date,
    'booking_time',(q.starts_at at time zone br.time_zone)::time,
    'total',q.quote#>'{quote,total}','expires_at',q.expires_at,
    'accepted',a.request_id is not null,'booking_created',x.addon_id is not null,
    'booking_id',x.service_booking_id,'order_id',x.service_order_id,
    'status',bk.status,
    'quote_hash',case when a.request_id is null and q.expires_at>clock_timestamp() then q.quote_hash else null end
  ) order by q.created_at,q.request_id),'[]'::jsonb)
    into result
    from private.customer_booking_service_addon_quotes q
    left join private.customer_booking_service_addon_acceptances a on a.request_id=q.request_id
      and a.customer_id=auth.uid()
    left join private.customer_booking_service_addons x on x.request_id=q.request_id
      and x.accepted_by=auth.uid()
    left join public.bookings bk on bk.id=x.service_booking_id and bk.customer_id=auth.uid()
    join public.business_branches br on br.branch_id=q.branch_id
    where q.invoice_id=p_invoice;
  return jsonb_build_object('invoice_id',p_invoice,'service_addons',result);
end $$;
revoke all on function public.list_customer_booking_service_addon_quotes(text) from public,anon,service_role;
grant execute on function public.list_customer_booking_service_addon_quotes(text) to authenticated;

-- Avoid PL/pgSQL name resolution treating the refund-offset table alias as
-- the function's local business-order row variable (`o`).
do $$
declare body text; old_join text; old_amount text;
begin
  body:=pg_get_functiondef('private.reserve_customer_booking_points(uuid,text,uuid,bigint)'::regprocedure);
  old_join:=$old$left join private.mixed_points_refund_offsets o using(lot_id)$old$;
  old_amount:=$old$coalesce(o.points,0)$old$;
  if position(old_join in body)=0 or position(old_amount in body)=0 then
    raise exception 'Booking points reservation query changed; inspect alias resolution before patching';
  end if;
  body:=replace(body,old_join,'left join private.mixed_points_refund_offsets offset_row using(lot_id)');
  body:=replace(body,old_amount,'coalesce(offset_row.points,0)');
  execute body;
end $$;

-- A settled original booking is not refundable through the generic one-shot
-- payment RPC: that endpoint does not prove that all service orders finished.
-- The owner-only canonical refund below records its exact transaction proof.
create table private.customer_booking_full_cash_refunds (
  request_id uuid primary key,
  invoice_id text not null unique references public.business_invoices(invoice_id),
  branch_id uuid not null references public.business_branches(branch_id),
  shift_id uuid not null references public.business_cashier_shifts(shift_id),
  actor_id uuid not null references auth.users(id),
  amount numeric(12,2) not null check(amount>0 and round(amount,2)=amount),
  reason text not null check(length(trim(reason)) between 5 and 500),
  quote_hash text not null check(quote_hash ~ '^[0-9a-f]{64}$'),
  payload jsonb not null,
  result jsonb not null,
  creator_xid bigint not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.customer_booking_full_cash_refunds enable row level security;
revoke all on private.customer_booking_full_cash_refunds from public,anon,authenticated,service_role;
create trigger immutable_customer_booking_full_cash_refund
  before update or delete on private.customer_booking_full_cash_refunds
  for each row execute function private.immutable_loyalty_policy();

create or replace function private.guard_customer_booking_installment_invoice_status()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare total_collected numeric; total_returned numeric;
begin
  if old.status='active' and new.status in('void','refunded')
    and old.created_by='customer_booking' and old.reward_snapshot is null then
    select coalesce(sum(amount),0) into total_collected
      from private.cashier_invoice_payment_parts where invoice_id=old.invoice_id;
    select coalesce(sum(amount),0) into total_returned
      from public.business_payment_events where invoice_id=old.invoice_id and event_type='collection_refund';
    if (new.status='void' and total_returned<total_collected)
      or (new.status='refunded' and not exists(
        select 1 from private.customer_booking_full_cash_refunds proof
        join public.business_payment_events refund on refund.payment_id=proof.request_id
          and refund.invoice_id=proof.invoice_id and refund.event_type='refund'
          and refund.method='cash' and refund.amount=proof.amount
        where proof.invoice_id=old.invoice_id and proof.actor_id=auth.uid()
          and proof.creator_xid=txid_current() and private.active_staff_role()='owner'
          and proof.amount=private.cashier_invoice_payable(old.invoice_id)
          and total_returned=0)) then
      raise exception 'Return collected booking installments before voiding invoice' using errcode='55000';
    end if;
  end if;
  return new;
end $$;
revoke all on function private.guard_customer_booking_installment_invoice_status()
  from public,anon,authenticated,service_role;

create function private.preview_customer_booking_full_cash_refund(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare branch uuid; booking_id uuid; payable numeric; sale public.business_payment_events;
  collected numeric; service_count integer; completed_count integer; payload jsonb;
begin
  if auth.uid() is null or private.active_staff_role()<>'owner' then
    raise exception 'Owner review required' using errcode='42501';
  end if;
  select b.branch_id,b.id,i.total into branch,booking_id,payable
    from public.business_invoices i
    join public.business_orders o on o.order_id=i.order_id and o.branch_id=i.branch_id
    join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
   where i.invoice_id=p_invoice and i.invoice_id='BOOKING-'||b.id::text
     and i.created_by='customer_booking' and i.reward_snapshot is null and i.status='active'
     and o.created_by='customer_booking' and o.order_type='service';
  if not found or not coalesce(private.can_manage_finance_branch(branch,false),false) then
    raise exception 'Owner-scoped active original booking invoice required' using errcode='42501';
  end if;
  select * into sale from public.business_payment_events
   where invoice_id=p_invoice and event_type='sale';
  if not found or sale.method<>'cash' or sale.amount<>payable
     or exists(select 1 from public.business_payment_events
        where invoice_id=p_invoice and event_type in('refund','collection_refund'))
     or exists(select 1 from private.cashier_invoice_payment_parts
        where invoice_id=p_invoice and method<>'cash')
     or (exists(select 1 from private.cashier_invoice_payment_parts where invoice_id=p_invoice)
       and (select coalesce(sum(amount),0) from private.cashier_invoice_payment_parts
          where invoice_id=p_invoice)<>payable) then
    raise exception 'One fully settled cash sale without earlier returns is required' using errcode='55000';
  end if;
  select count(*),count(*) filter(where q.status='completed' and bk.status='completed')
    into service_count,completed_count
    from (
      select o.order_id,o.booking_id,o.status from public.business_orders o
       where o.order_id=(select i.order_id from public.business_invoices i where i.invoice_id=p_invoice)
      union all
      select a.service_order_id,o.booking_id,o.status
        from private.customer_booking_service_addons a
        join public.business_orders o on o.order_id=a.service_order_id
       where a.invoice_id=p_invoice and a.accepted_by is not null
    ) q join public.bookings bk on bk.id=q.booking_id;
  if service_count<1 or completed_count<>service_count then
    raise exception 'Complete every service on the original invoice before a full financial refund' using errcode='55000';
  end if;
  payload:=jsonb_build_object('invoice_id',p_invoice,'branch_id',branch,'amount',payable,
    'method','cash','booking_id',booking_id,'sale_payment_id',sale.payment_id,
    'services_completed',completed_count);
  return jsonb_build_object('quote_only',true,'refund_created',false,'invoice_id',p_invoice,
    'branch_id',branch,'amount',payable,'method','cash','services_completed',completed_count,
    'quote_hash',encode(extensions.digest(payload::text,'sha256'),'hex'));
end $$;
revoke all on function private.preview_customer_booking_full_cash_refund(text)
  from public,anon,authenticated,service_role;
grant execute on function private.preview_customer_booking_full_cash_refund(text) to authenticated;

create function public.preview_customer_booking_full_cash_refund(p_invoice text)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.preview_customer_booking_full_cash_refund($1)
$$;
revoke all on function public.preview_customer_booking_full_cash_refund(text) from public,anon;
grant execute on function public.preview_customer_booking_full_cash_refund(text) to authenticated;

create function private.refund_customer_booking_full_cash(
  p_request uuid,p_shift uuid,p_invoice text,p_reason text,p_quote_hash text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare preview jsonb; proof private.customer_booking_full_cash_refunds; branch uuid;
  shift_row public.business_cashier_shifts; actor uuid; payload jsonb; result jsonb;
begin
  actor:=auth.uid();
  if actor is null or private.active_staff_role()<>'owner' or p_request is null or p_shift is null
     or length(trim(coalesce(p_reason,''))) not between 5 and 500
     or coalesce(p_quote_hash,'') !~ '^[0-9a-f]{64}$' then
    raise exception 'Owner, request, shift, reason and exact quote required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('customer-booking-full-refund-request:'||p_request,0));
  select * into proof from private.customer_booking_full_cash_refunds where request_id=p_request;
  if found then
    if proof.actor_id<>actor or proof.shift_id<>p_shift or proof.invoice_id<>p_invoice
       or proof.reason<>trim(p_reason) or proof.quote_hash<>p_quote_hash then
      raise exception 'Refund request already used with different details' using errcode='22023';
    end if;
    return proof.result||jsonb_build_object('replayed',true);
  end if;
  preview:=private.preview_customer_booking_full_cash_refund(p_invoice);
  if preview->>'quote_hash' is distinct from p_quote_hash then
    raise exception 'Refund quote changed; review the current invoice' using errcode='40001';
  end if;
  branch:=(preview->>'branch_id')::uuid;
  if not coalesce(private.can_manage_finance_branch(branch,false),false) then
    raise exception 'Owner finance branch scope required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('customer-booking-full-refund-invoice:'||p_invoice,0));
  select * into strict shift_row from public.business_cashier_shifts where shift_id=p_shift for update;
  if shift_row.branch_id<>branch or shift_row.status<>'open' then
    raise exception 'Open owner shift in the invoice branch required' using errcode='42501';
  end if;
  if exists(select 1 from private.customer_booking_full_cash_refunds where invoice_id=p_invoice)
     or exists(select 1 from public.business_payment_events where invoice_id=p_invoice and event_type='refund') then
    raise exception 'Original booking invoice already fully returned' using errcode='40001';
  end if;
  payload:=jsonb_build_object('request_id',p_request,'shift_id',p_shift,'invoice_id',p_invoice,
    'branch_id',branch,'amount',(preview->>'amount')::numeric,'method','cash','reason',trim(p_reason),
    'quote_hash',p_quote_hash);
  result:=jsonb_build_object('refund_id',p_request,'invoice_id',p_invoice,'branch_id',branch,
    'amount',(preview->>'amount')::numeric,'method','cash','event_type','refund',
    'provider_status','cash_return_recorded','services_remain_completed',true);
  insert into private.customer_booking_full_cash_refunds(
    request_id,invoice_id,branch_id,shift_id,actor_id,amount,reason,quote_hash,payload,result,creator_xid)
  values(p_request,p_invoice,branch,p_shift,actor,(preview->>'amount')::numeric,
    trim(p_reason),p_quote_hash,payload,result,txid_current());
  perform private.record_shift_payment(p_request,p_shift,p_invoice,'refund','cash');
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(actor::text,actor,'customer_booking_full_cash_refund','business_invoices',p_invoice,branch,
      trim(p_reason),result||jsonb_build_object('quote_hash',p_quote_hash));
  return result;
end $$;
revoke all on function private.refund_customer_booking_full_cash(uuid,uuid,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.refund_customer_booking_full_cash(uuid,uuid,text,text,text) to authenticated;

create function public.refund_customer_booking_full_cash(
  p_request uuid,p_shift uuid,p_invoice text,p_reason text,p_quote_hash text
) returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.refund_customer_booking_full_cash($1,$2,$3,$4,$5)
$$;
revoke all on function public.refund_customer_booking_full_cash(uuid,uuid,text,text,text) from public,anon;
grant execute on function public.refund_customer_booking_full_cash(uuid,uuid,text,text,text) to authenticated;

-- Original-invoice refunds must reverse completed commissions for every
-- service order represented by that invoice, including separately scheduled
-- add-on service orders. Keep immutable earned rows and append one capped
-- reversal per refund/order/worker as the existing reconciler already does.
do $$
declare body text; old_filter text; new_filter text;
begin
  body:=pg_get_functiondef('private.reconcile_customer_booking_commission_reversals(text)'::regprocedure);
  old_filter:=$old$where commission.order_id=o.order_id$old$;
  new_filter:=$new$where commission.order_id in (
        select o.order_id
        union
        select a.service_order_id from private.customer_booking_service_addons a
         where a.invoice_id=p_invoice)$new$;
  if position(old_filter in body)=0 then
    raise exception 'Booking commission reversal source changed; inspect before including add-on service orders';
  end if;
  execute replace(body,old_filter,new_filter);
end $$;

-- A booking invoice may have a non-zero discount only while the exact
-- customer-consented points application still matches its immutable invoice
-- revision. Manual invoice edits remain rejected by the installment engine.
create or replace function private.customer_booking_points_application_valid(p_invoice text)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select exists(
    select 1
      from private.mixed_points_booking_applications a
      join private.mixed_points_booking_context x on x.reservation_id=a.reservation_id
      join private.mixed_points_reservations r on r.request_id=a.reservation_id
      join private.mixed_points_invoice_bindings b on b.invoice_id=a.invoice_id
        and b.reservation_id=a.reservation_id
      join private.mixed_points_issue_authorizations z on z.reservation_id=a.reservation_id
        and z.actor_id=a.customer_id and z.creator_xid=a.creator_xid
      join private.mixed_points_reservation_consents c on c.request_id=z.consent_id
        and c.reservation_id=a.reservation_id and c.actor_id=a.customer_id
        and c.fingerprint=r.fingerprint
      join public.business_invoices i on i.invoice_id=a.invoice_id and i.branch_id=a.branch_id
      join public.business_orders o on o.order_id=i.order_id and o.branch_id=i.branch_id
        and o.customer_id=a.customer_id and o.booking_id=x.booking_id
      join public.bookings booking on booking.id=x.booking_id and booking.customer_id=a.customer_id
        and booking.branch_id=a.branch_id
     where a.invoice_id=p_invoice
       and i.invoice_id='BOOKING-'||booking.id::text
       and i.created_by='customer_booking' and i.sale_type='service'
       and i.status='active' and i.reward_snapshot is null
       and i.total=a.next_total and i.discount=a.next_discount
       and a.next_total>0 and a.next_discount>a.prior_discount
       and i.current_terms_snapshot=a.snapshot
       and a.snapshot->>'customer_points_application_request_id'=a.request_id::text
       and a.snapshot#>>'{loyalty,reservation_id}'=a.reservation_id::text
       and (a.snapshot#>>'{loyalty,payable_discount}')::numeric=a.next_discount-a.prior_discount
       and a.snapshot#>>'{loyalty,unit}'='reward_points_v1'
       and a.snapshot->>'payment_gateway_invoked'='false'
       and private.customer_booking_tax_terms_collectible(i.invoice_id)
       and not exists(select 1 from private.mixed_points_reservation_releases q
         where q.reservation_id=a.reservation_id)
  )
$$;
revoke all on function private.customer_booking_points_application_valid(text)
  from public,anon,authenticated,service_role;

-- Retain the independently approved cashier/PIN discount path. Its immutable
-- financial revision is a separate valid invoice adjustment; this function
-- never infers approval from the current discount amount alone.
create or replace function private.customer_booking_invoice_discount_valid(p_invoice text)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select exists(
    select 1 from private.customer_booking_invoice_financial_revisions r
      join public.business_invoices i on i.invoice_id=r.invoice_id and i.branch_id=r.branch_id
     where r.invoice_id=p_invoice and i.created_by='customer_booking'
       and i.reward_snapshot is null and i.status='active'
       and i.total=r.next_total and i.discount=r.next_discount
       and i.current_terms_snapshot=r.snapshot
       and r.next_total>0 and r.next_discount>r.prior_discount
       and r.snapshot->>'state'='cashier_discount_applied'
       and r.snapshot->>'discount_reason'=r.reason
       and r.snapshot->>'cashier_worker_id'=r.cashier_worker_id::text
       and nullif(r.snapshot->>'manager_worker_id','')::uuid is not distinct from r.manager_worker_id
       and ((r.approval_id is null and r.manager_worker_id is null)
         or exists(select 1 from private.customer_booking_invoice_discount_approvals a
           where a.approval_id=r.approval_id and a.invoice_id=r.invoice_id
             and a.branch_id=r.branch_id and a.actor_id=r.actor_id
             and a.cashier_worker_id=r.cashier_worker_id and a.manager_worker_id=r.manager_worker_id
             and a.consumed_request_id=r.request_id and a.consumed_at is not null))
  )
$$;
revoke all on function private.customer_booking_invoice_discount_valid(text)
  from public,anon,authenticated,service_role;

-- Keep the invoice/booking identity gate. Only a point application with an
-- immutable customer consent and matching current invoice can pass the price
-- predicate; service add-ons are intentionally completed before redemption.
create or replace function private.customer_booking_installment_branch(p_invoice text)
returns uuid language sql stable security definer set search_path=pg_catalog as $$
  select b.branch_id
    from public.business_invoices i
    join public.business_orders o on o.order_id=i.order_id and o.branch_id=i.branch_id
    join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
   where i.invoice_id=p_invoice and i.invoice_id='BOOKING-'||b.id::text
     and i.created_by='customer_booking' and o.order_type='service'
     and o.created_by='customer_booking' and i.sale_type='service'
     and i.status='active' and i.reward_snapshot is null and i.total>0
     and coalesce(i.discount,0)>=0
     and (i.discount=0 or private.customer_booking_points_application_valid(i.invoice_id)
       or private.customer_booking_invoice_discount_valid(i.invoice_id))
     and (select count(*) from public.business_orders x
       where x.booking_id=b.id and x.order_type='service')=1
     and (select count(*) from public.business_invoices x
       where x.order_id=o.order_id and x.status<>'void')=1
$$;
revoke all on function private.customer_booking_installment_branch(text)
  from public,anon,authenticated,service_role;

-- Preserve the canonical installment transaction/idempotency engine, but do
-- not accept arbitrary positive discounts on an original booking invoice.
do $$
declare body text; old_fragment text; new_fragment text;
begin
  body:=pg_get_functiondef('private.record_cashier_installment(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text)'::regprocedure);
  old_fragment:=$old$or i.discount<0$old$;
  new_fragment:=$new$or (i.discount<0 or (i.discount<>0
    and not private.customer_booking_points_application_valid(i.invoice_id)
    and not private.customer_booking_invoice_discount_valid(i.invoice_id)))$new$;
  if position(old_fragment in body)=0 then
    raise exception 'Original booking installment discount check changed; inspect before extending collection';
  end if;
  execute replace(body,old_fragment,new_fragment);
end $$;

-- Commit points only on a canonical final installment. The proof binds the
-- last request, actor, shift, invoice and transaction; the aggregate tender
-- must reconcile exactly after any prior cash returns.
create or replace function private.commit_mixed_points_collection()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare r private.mixed_points_reservations; last_part private.cashier_invoice_payment_parts;
  cash_sum numeric; card_sum numeric; returned_cash numeric; returned_card numeric;
  branch uuid; due numeric;
begin
  if new.event_type<>'sale' then return new; end if;
  select x.* into r
    from private.mixed_points_reservations x
    join private.mixed_points_invoice_bindings b on b.reservation_id=x.request_id
   where b.invoice_id=new.invoice_id;
  if not found then return new; end if;
  perform pg_advisory_xact_lock(hashtextextended('mixed-points-wallet-id:'||r.wallet_id,0));
  select p.* into last_part from private.cashier_invoice_payment_parts p
   where p.request_id=new.payment_id and p.invoice_id=new.invoice_id
     and p.shift_id=new.shift_id and p.actor_id=auth.uid()
     and p.creator_xid=txid_current();
  select branch_id into branch from private.cashier_invoice_postings where invoice_id=new.invoice_id;
  if not found then branch:=private.customer_booking_installment_branch(new.invoice_id); end if;
  select coalesce(sum(p.amount) filter(where p.method='cash'),0),
         coalesce(sum(p.amount) filter(where p.method='card_terminal'),0)
    into cash_sum,card_sum from private.cashier_invoice_payment_parts p
   where p.invoice_id=new.invoice_id;
  select coalesce(sum(e.amount) filter(where e.method='cash'),0),
         coalesce(sum(e.amount) filter(where e.method='card_terminal'),0)
    into returned_cash,returned_card from public.business_payment_events e
   where e.invoice_id=new.invoice_id and e.event_type='collection_refund';
  cash_sum:=cash_sum-returned_cash;
  card_sum:=card_sum-returned_card;
  due:=private.cashier_invoice_payable(new.invoice_id);
  if branch is null or not private.mixed_points_hold_live(r.request_id)
     or not private.customer_booking_points_application_valid(new.invoice_id)
     or not exists(select 1 from private.mixed_points_issue_authorizations a
       join private.mixed_points_invoice_bindings b on b.reservation_id=a.reservation_id
       join private.mixed_points_reservation_consents c
         on c.request_id=a.consent_id and c.reservation_id=a.reservation_id
       where a.reservation_id=r.request_id and b.invoice_id=new.invoice_id
         and a.actor_id=r.actor_id and c.actor_id=r.actor_id and c.fingerprint=r.fingerprint)
     or last_part.request_id is null or last_part.result->>'sale_recorded'<>'true'
     or last_part.result->>'payment_status'<>'paid'
     or last_part.result->>'payment_gateway_invoked'<>'false'
     or last_part.amount<=0 or last_part.branch_id<>branch
     or new.amount<>due or cash_sum+card_sum<>due
     or new.method is distinct from (case when cash_sum>0 and card_sum>0 then 'mixed'
       when cash_sum>0 then 'cash' else 'card_terminal' end)
     or (cash_sum>0 and last_part.method not in('cash','card_terminal'))
     or (card_sum>0 and not exists(select 1 from private.card_terminal_confirmations c
       where c.payment_id=new.payment_id and c.invoice_id=new.invoice_id
         and c.shift_id=new.shift_id and c.branch_id=branch and c.actor_id=auth.uid()
         and c.creator_xid=txid_current() and c.amount=card_sum)) then
    raise exception 'Exact original-invoice points settlement required' using errcode='55000';
  end if;
  insert into private.mixed_points_spend_commits(reservation_id,payment_id,created_at)
    values(r.request_id,new.payment_id,clock_timestamp()) on conflict(reservation_id) do nothing;
  return new;
end $$;
revoke all on function private.commit_mixed_points_collection()
  from public,anon,authenticated,service_role;

-- A pending booking with only partially collected funds may be cancelled after
-- the exact collected amount has been returned. Its points were held, not
-- spent, so release the hold once; a settled/refunded booking follows the
-- immutable spend-restoration ledger instead.
create or replace function private.release_points_after_customer_booking_cancel()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare invoice text; reservation uuid; i public.business_invoices;
  collected numeric; returned numeric;
begin
  if new.payload->>'action'<>'cancel' then return new; end if;
  invoice:='BOOKING-'||new.booking_id::text;
  select * into i from public.business_invoices where invoice_id=invoice
    and created_by='customer_booking' and status='void';
  if not found then return new; end if;
  if exists(select 1 from public.business_payment_events e
      where e.invoice_id=invoice and e.event_type='sale') then return new; end if;
  select coalesce(sum(p.amount),0) into collected
    from private.cashier_invoice_payment_parts p where p.invoice_id=invoice;
  select coalesce(sum(e.amount),0) into returned
    from public.business_payment_events e where e.invoice_id=invoice and e.event_type='collection_refund';
  if collected<>returned then return new; end if;
  select b.reservation_id into reservation
    from private.mixed_points_invoice_bindings b
    join private.mixed_points_booking_context c on c.reservation_id=b.reservation_id
   where b.invoice_id=invoice and c.customer_id=new.actor_id and c.booking_id=new.booking_id;
  if reservation is null or exists(select 1 from private.mixed_points_spend_commits c
      where c.reservation_id=reservation) then return new; end if;
  perform set_config('app.customer_booking_points_cancel_request',new.request_id::text,true);
  insert into private.mixed_points_reservation_releases(request_id,reservation_id,actor_id,reason)
    values(new.request_id,reservation,new.actor_id,'Canonical original booking cancellation after all collected installments were returned')
    on conflict(reservation_id) do nothing;
  return new;
end $$;
revoke all on function private.release_points_after_customer_booking_cancel()
  from public,anon,authenticated,service_role;

-- The release trigger itself verifies the canonical customer cancellation,
-- absence of a sale/points spend, and exact net-zero installment balance.
do $$
declare body text; old_fragment text; new_fragment text;
begin
  body:=pg_get_functiondef('private.guard_customer_booking_points_release()'::regprocedure);
  old_fragment:=$old$   and not exists(select 1 from public.business_payment_events e where e.invoice_id=invoice)
   and not exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=invoice)
   and not exists(select 1 from private.mixed_points_spend_commits c where c.reservation_id=new.reservation_id) then$old$;
  new_fragment:=$new$   and not exists(select 1 from public.business_payment_events e
     where e.invoice_id=invoice and e.event_type='sale')
   and coalesce((select sum(p.amount) from private.cashier_invoice_payment_parts p where p.invoice_id=invoice),0)
     =coalesce((select sum(e.amount) from public.business_payment_events e
       where e.invoice_id=invoice and e.event_type='collection_refund'),0)
   and not exists(select 1 from private.mixed_points_spend_commits c where c.reservation_id=new.reservation_id) then$new$;
  if position(old_fragment in body)=0 then
    raise exception 'Customer booking points release guard changed; inspect before enabling returned-installment cancellation';
  end if;
  execute replace(body,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
