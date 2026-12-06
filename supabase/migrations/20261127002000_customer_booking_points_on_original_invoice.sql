begin;

-- The reservation ledger is shared with POS, but an app booking has an
-- immutable source invoice rather than a cashier draft. NULL intent_id is
-- reserved for this separately witnessed original-booking path.
alter table private.mixed_points_reservations alter column intent_id drop not null;
alter table private.mixed_points_invoice_bindings
  drop constraint mixed_points_invoice_bindings_invoice_id_fkey;
alter table private.mixed_points_invoice_bindings
  add constraint mixed_points_invoice_bindings_invoice_id_fkey
  foreign key(invoice_id) references public.business_invoices(invoice_id);

create table private.mixed_points_booking_context(
  reservation_id uuid primary key references private.mixed_points_reservations(request_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  booking_id uuid not null references public.bookings(id),
  branch_id uuid not null references public.business_branches(branch_id),
  customer_id uuid not null references public.customers(id),
  source_terms_hash text not null check(source_terms_hash ~ '^[0-9a-f]{64}$'),
  quote jsonb not null,
  expires_at timestamptz not null,
  created_at timestamptz not null default clock_timestamp()
);
create index mixed_points_booking_context_invoice on private.mixed_points_booking_context(invoice_id,expires_at);
create table private.mixed_points_booking_applications(
  request_id uuid primary key,
  reservation_id uuid not null unique references private.mixed_points_booking_context(reservation_id),
  consent_id uuid not null unique references private.mixed_points_reservation_consents(request_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  customer_id uuid not null references public.customers(id),
  branch_id uuid not null references public.business_branches(branch_id),
  source_terms_hash text not null check(source_terms_hash ~ '^[0-9a-f]{64}$'),
  prior_total numeric(12,2) not null,
  next_total numeric(12,2) not null check(next_total>0),
  prior_discount numeric(12,2) not null,
  next_discount numeric(12,2) not null check(next_discount>=prior_discount),
  snapshot jsonb not null,
  session_id uuid not null,
  creator_xid bigint not null,
  created_at timestamptz not null default clock_timestamp()
);
do $$declare t text;begin
 foreach t in array array['mixed_points_booking_context','mixed_points_booking_applications'] loop
   execute format('alter table private.%I enable row level security',t);
   execute format('revoke all on private.%I from public,anon,authenticated,service_role',t);
   execute format('create trigger immutable_customer_booking_points before update or delete on private.%I for each row execute function private.guard_booking_tax_witness_immutable()',t);
 end loop;
end $$;

-- Keep the existing customer-booking invoice base/line schema and tax evidence;
-- only return the current accepted terms hash and an explicit readiness signal.
create or replace function private.get_booking_invoice_terms(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; customer_access boolean; staff_access boolean;
  snapshot jsonb; paid boolean;
begin
  if auth.uid() is null or p_invoice is null then raise exception 'Sign in and exact invoice required' using errcode='42501'; end if;
  select * into i from public.business_invoices where invoice_id=p_invoice;
  if not found then raise exception 'Invoice unavailable' using errcode='42501'; end if;
  select * into o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id;
  if not found then raise exception 'Original order unavailable' using errcode='42501'; end if;
  customer_access:=o.customer_id=auth.uid();
  select private.active_staff_role()='owner' or (private.can_cashier_branch(i.branch_id)
    and exists(select 1 from public.staff_profiles s where s.user_id=auth.uid() and s.is_active
      and coalesce((s.permissions->>'booking_management')::boolean,false))) into staff_access;
  if not coalesce(customer_access,false) and not coalesce(staff_access,false) then
    raise exception 'Customer ownership or branch booking permission required' using errcode='42501';
  end if;
  snapshot:=coalesce(i.current_terms_snapshot,i.tax_terms_snapshot);
  select exists(select 1 from public.business_payment_events e where e.invoice_id=p_invoice and e.event_type='sale')
    or exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=p_invoice) into paid;
  return jsonb_build_object('invoice_id',i.invoice_id,'booking_id',o.booking_id,'order_id',o.order_id,
    'branch_id',i.branch_id,'invoice_total',i.total,'discount',i.discount,'tax_amount',
      case when snapshot->>'state' in('owner_reviewed_quote','customer_accepted','cashier_discount_applied') then (snapshot#>>'{quote,tax_amount_exact}')::numeric else null end,
    'state',coalesce(snapshot->>'state','legacy_unreviewed'),
    'original_terms_hash',i.tax_terms_snapshot->>'terms_hash','terms_hash',snapshot->>'terms_hash',
    'tax_assumed',false,'snapshot',snapshot,'collected',paid,
    'customer_acceptance_available',customer_access and snapshot->>'state'='customer_acceptance_required' and not paid and i.status='active',
    'collection_allowed',private.customer_booking_tax_terms_collectible(i.invoice_id),
    'points_redemption_available',customer_access and i.created_by='customer_booking' and i.status='active' and not paid
      and coalesce(i.discount,0)=0 and private.mixed_points_branch_redemption_enabled(i.branch_id)
      and (select coalesce(v.rules->>'allow_booking','false')='true'
        from private.mixed_points_policy_current c join private.mixed_points_policy_versions v on v.version_id=c.version_id
        where c.branch_id=i.branch_id),
    'payment_gateway_invoked',false);
end $$;
revoke all on function private.get_booking_invoice_terms(text) from public,anon,authenticated,service_role;
grant execute on function private.get_booking_invoice_terms(text) to authenticated;
create or replace function public.get_booking_invoice_terms(p_invoice text)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.get_booking_invoice_terms(p_invoice)
$$;
revoke all on function public.get_booking_invoice_terms(text) from public,anon,service_role;
grant execute on function public.get_booking_invoice_terms(text) to authenticated;

create or replace function private.mixed_points_hold_live(p_reservation uuid) returns boolean
language sql volatile security invoker set search_path=pg_catalog as $$
 select exists(
   select 1 from private.mixed_points_reservations r
   where r.request_id=p_reservation
     and not exists(select 1 from private.mixed_points_reservation_releases x where x.reservation_id=r.request_id)
     and (
       exists(select 1 from private.mixed_points_invoice_bindings z where z.reservation_id=r.request_id)
       or r.expires_at>clock_timestamp() and (
         (r.intent_id is not null and exists(
           select 1 from private.cashier_loyalty_draft_intents i
           join private.cashier_reviewed_drafts d on d.draft_id=i.draft_id and d.version=i.draft_version
           join private.cashier_draft_subjects b on b.draft_id=d.draft_id and b.version=i.binding_version and b.draft_version=d.version
           where i.request_id=r.intent_id and not exists(select 1 from private.cashier_invoice_postings p where p.draft_id=d.draft_id)))
         or (r.intent_id is null and exists(
           select 1 from private.mixed_points_booking_context c
           join public.business_invoices i on i.invoice_id=c.invoice_id and i.branch_id=c.branch_id
             and i.created_by='customer_booking' and i.status='active' and i.total=(c.quote->>'source_total')::numeric
           where c.reservation_id=r.request_id and c.expires_at>clock_timestamp()
             and coalesce(i.current_terms_snapshot,i.tax_terms_snapshot)->>'terms_hash'=c.source_terms_hash
             and not exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=c.invoice_id)
             and not exists(select 1 from public.business_payment_events e where e.invoice_id=c.invoice_id)))
       )
     )
 )
$$;

create or replace function private.mixed_points_reservation_customer(p_reservation uuid) returns uuid
language plpgsql security definer set search_path=pg_catalog as $$
declare w private.mixed_points_wallets; link private.offline_customer_trusted_links;
  booking private.mixed_points_booking_context; sid uuid; user_row auth.users;
begin
 if auth.uid() is null then raise exception 'Actual confirmed customer session required' using errcode='42501'; end if;
 select x.* into w from private.mixed_points_wallets x join private.mixed_points_reservations r using(wallet_id)
   where r.request_id=p_reservation;
 if not found then raise exception 'Reservation unavailable' using errcode='42501'; end if;
 if w.subject_kind='app_customer' then
   if w.subject_id<>auth.uid() then raise exception 'Reservation unavailable' using errcode='42501'; end if;
   select * into booking from private.mixed_points_booking_context where reservation_id=p_reservation;
   begin sid:=(auth.jwt()->>'session_id')::uuid; exception when invalid_text_representation then sid:=null; end;
   if sid is null then raise exception 'Active customer session required' using errcode='42501'; end if;
   select * into user_row from auth.users where id=auth.uid() and email_confirmed_at is not null
     and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp()) for share;
   if not found or exists(select 1 from public.staff_profiles where user_id=auth.uid() and is_active)
     or not exists(select 1 from auth.sessions where id=sid and user_id=auth.uid() and (not_after is null or not_after>clock_timestamp())) then
     raise exception 'Active independent customer session required' using errcode='42501';
   end if;
   if booking.reservation_id is not null and booking.customer_id<>auth.uid() then raise exception 'Reservation unavailable' using errcode='42501'; end if;
   return null;
 end if;
 if not coalesce(private.has_live_invoice_session(),false) or private.active_staff_role() is not null
    or not exists(select 1 from auth.users where id=auth.uid() and email_confirmed_at is not null) then
   raise exception 'Actual confirmed customer session required' using errcode='42501'; end if;
 link:=private.require_offline_financial_customer();
 if link.profile_id<>w.subject_id then raise exception 'Reservation unavailable' using errcode='42501'; end if;
 return link.link_id;
end $$;

create function private.customer_booking_points_quote(p_invoice text,p_earning_policy uuid,p_points bigint)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; b public.bookings;
  terms jsonb; line_witness jsonb; quote_line jsonb; source_quote jsonb; lines jsonb:='[]'::jsonb;
  points_quote jsonb; rules jsonb; source_total numeric;
  earning private.mixed_points_policy_versions; spending private.mixed_points_policy_versions;
begin
 if auth.uid() is null or p_invoice is null or p_earning_policy is null or p_points is null or p_points<=0 then
   raise exception 'Exact booking invoice and points required' using errcode='22023'; end if;
 perform private.require_typed_reward_document_session(null);
 if private.active_staff_role() is not null or not exists(select 1 from public.customers where id=auth.uid()) then
   raise exception 'Signed-in app customer required' using errcode='42501'; end if;
 select * into i from public.business_invoices where invoice_id=p_invoice;
 select * into o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id and customer_id=auth.uid();
 select * into b from public.bookings where id=o.booking_id and branch_id=o.branch_id and customer_id=auth.uid();
 if i.invoice_id is null or o.order_id is null or b.id is null or i.created_by<>'customer_booking'
    or i.invoice_id<>'BOOKING-'||b.id::text or i.status<>'active' or i.reward_snapshot is not null
    or coalesce(i.discount,0)<>0 or i.total<=0 or not private.mixed_points_branch_redemption_enabled(i.branch_id)
    or private.customer_booking_installment_branch(i.invoice_id) is distinct from i.branch_id then
   raise exception 'Own active original booking invoice with branch redemption enabled required' using errcode='55000'; end if;
 if not coalesce(private.customer_booking_tax_terms_collectible(i.invoice_id),false) then
   raise exception 'Owner-reviewed tax terms and any required customer price acceptance are required first' using errcode='55000'; end if;
 if exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=i.invoice_id)
    or exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id)
    or exists(select 1 from private.mixed_points_invoice_bindings x where x.invoice_id=i.invoice_id) then
   raise exception 'Points must be reviewed on the original unpaid invoice before collection' using errcode='55000'; end if;
 terms:=coalesce(i.current_terms_snapshot,i.tax_terms_snapshot);
 if terms->>'state' not in('owner_reviewed_quote','customer_accepted')
    or (terms#>>'{quote,total}')::numeric is distinct from i.total then
   raise exception 'Current reviewed invoice quote required' using errcode='55000'; end if;
 select * into earning from private.mixed_points_policy_versions where version_id=p_earning_policy and branch_id=i.branch_id;
 if not found then raise exception 'Original earning policy for the selected point balance required' using errcode='22023'; end if;
 select v.* into spending from private.mixed_points_policy_versions v join private.mixed_points_policy_current c on c.version_id=v.version_id
   where c.branch_id=i.branch_id for share of c;
 if not found or spending.rules->>'allow_booking' is distinct from 'true' then
   raise exception 'Current branch owner policy does not allow booking redemption' using errcode='42501'; end if;
 if not exists(select 1 from private.mixed_points_earned_lots l join private.mixed_points_wallets w using(wallet_id)
   where w.branch_id=i.branch_id and w.subject_kind='app_customer' and w.subject_id=auth.uid() and l.policy_id=earning.version_id) then
   raise exception 'No own earned points for this booking branch and earning policy' using errcode='22023'; end if;
 rules:=spending.rules||jsonb_build_object('point_value_egp',earning.rules->'point_value_egp','point_value_basis',earning.rules->'point_value_basis');
 source_quote:=terms->'quote';
 source_total:=i.total;
 for line_witness in select value from jsonb_array_elements(coalesce(terms->'lines','[]'::jsonb)) loop
   select value into quote_line from jsonb_array_elements(source_quote->'lines') where value->>'line_id'=line_witness->>'line_id';
   if quote_line is null or line_witness->'classification' is null
      or line_witness->'classification'->>'legal_basis' is null then
     raise exception 'Exact line-by-line reviewed classification required' using errcode='55000'; end if;
   lines:=lines||jsonb_build_array(jsonb_build_object('line_id',quote_line->>'line_id','item_id',line_witness->>'item_id',
     'quantity',quote_line->'quantity','net_amount_exact',quote_line->'net_amount_exact',
     'tax_amount_exact',quote_line->'tax_amount_exact','line_total_exact',quote_line->'line_total_exact',
     'tax_rate',line_witness->'classification'->'rate_percent','tax_mode',line_witness->'classification'->'tax_mode',
     'name',line_witness->'name','name_en',line_witness->'name_en',
     'item_discount_exact',coalesce(quote_line->'item_discount_exact','0'::jsonb),
     'invoice_discount_exact',coalesce(quote_line->'invoice_discount_exact','0'::jsonb)));
 end loop;
 if jsonb_array_length(lines)<>jsonb_array_length(source_quote->'lines') then
   raise exception 'Every current invoice line requires matching reviewed source evidence' using errcode='55000'; end if;
 points_quote:=private.mixed_loyalty_discount_core(jsonb_build_object('kind','cashier_cart_reviewed_quote_v2',
   'currency','EGP','discount_source','authorized_manual_invoice_only','invoice_discount_exact',0,
   'total',i.total,'lines',lines),rules,p_points);
 return points_quote||jsonb_build_object('invoice_id',i.invoice_id,'booking_id',b.id,'branch_id',i.branch_id,
   'source_terms_hash',terms->>'terms_hash','source_total',source_total,'earning_policy_id',earning.version_id,
   'spending_policy_id',spending.version_id,'redemption_enabled',true,
   'customer_acceptance_required',true,'payment_confirmed',false);
end $$;
revoke all on function private.customer_booking_points_quote(text,uuid,bigint) from public,anon,authenticated,service_role;

create function public.get_customer_booking_points_options(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; w private.mixed_points_wallets; frozen boolean; buckets jsonb;
begin
 select * into i from public.business_invoices where invoice_id=p_invoice;
 if auth.uid() is null or not exists(select 1 from public.business_orders o where o.order_id=i.order_id and o.customer_id=auth.uid()) then
   raise exception 'Own booking invoice required' using errcode='42501'; end if;
 if not private.mixed_points_branch_redemption_enabled(i.branch_id) then
   return jsonb_build_object('enabled',false,'reason','owner_policy_or_branch_redemption_not_enabled','buckets','[]'::jsonb); end if;
 if (select coalesce(v.rules->>'allow_booking','false')<>'true' from private.mixed_points_policy_current c
      join private.mixed_points_policy_versions v on v.version_id=c.version_id where c.branch_id=i.branch_id) then
   return jsonb_build_object('enabled',false,'reason','booking_redemption_not_allowed_by_current_policy','buckets','[]'::jsonb); end if;
 select * into w from private.mixed_points_wallets where branch_id=i.branch_id and subject_kind='app_customer' and subject_id=auth.uid();
 if not found then return jsonb_build_object('enabled',true,'state','no_earned_points','buckets','[]'::jsonb); end if;
 select exists(select 1 from private.mixed_points_refund_reviews r join private.mixed_points_earned_lots l using(lot_id)
   where l.wallet_id=w.wallet_id and not exists(select 1 from private.mixed_points_review_decisions d where d.lot_id=r.lot_id)) into frozen;
 with available as(
   select l.policy_id,l.points-coalesce(o.points,0)-case when d.decision='offset_points' then l.points else 0 end
     -coalesce((select sum(a.points-coalesce((select sum(z.points) from private.mixed_points_lot_restorations z
       where z.reservation_id=a.reservation_id and z.lot_id=a.lot_id),0)) from private.mixed_points_reservation_lots a
       where a.lot_id=l.lot_id and private.mixed_points_hold_live(a.reservation_id)),0) points
   from private.mixed_points_earned_lots l left join private.mixed_points_refund_offsets o using(lot_id)
   left join private.mixed_points_review_decisions d using(lot_id) where l.wallet_id=w.wallet_id), totals as(
   select policy_id,sum(greatest(points,0)) points from available group by policy_id)
 select coalesce(jsonb_agg(jsonb_build_object('earning_policy_id',t.policy_id,'available_points',t.points::text,
   'point_value_egp',p.rules->'point_value_egp','point_value_basis',p.rules->'point_value_basis') order by p.version),'[]'::jsonb)
   into buckets from totals t join private.mixed_points_policy_versions p on p.version_id=t.policy_id where t.points>0;
 return jsonb_build_object('enabled',true,'state',case when frozen then'owner_review_required' else'ready' end,
   'buckets',buckets,'points_locked_by_review',frozen,'phone_is_not_identity_proof',true,
   'customer_acceptance_required',true,'payment_confirmed',false);
end $$;
revoke all on function public.get_customer_booking_points_options(text) from public,anon,service_role;
grant execute on function public.get_customer_booking_points_options(text) to authenticated;

create function private.reserve_customer_booking_points(p_request uuid,p_invoice text,p_earning_policy uuid,p_points bigint)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog set lock_timeout='20s' as $$
declare actor uuid:=auth.uid(); quote_data jsonb; i public.business_invoices; o public.business_orders;
  wallet private.mixed_points_wallets; old private.mixed_points_reservations; earning private.mixed_points_policy_versions;
  fingerprint text; remaining bigint; part bigint; lot record; due timestamptz:=clock_timestamp()+interval '10 minutes';
begin
 if p_request is null or actor is null then raise exception 'Exact authenticated reservation request required' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended('mixed-points-reservation-command:'||p_request,0));
 select * into old from private.mixed_points_reservations where request_id=p_request;
 if found then
   if old.actor_id<>actor or old.intent_id is not null or old.points<>p_points then raise exception 'Immutable booking points reservation retry' using errcode='22023'; end if;
   select * into strict wallet from private.mixed_points_wallets where wallet_id=old.wallet_id;
   if not exists(select 1 from private.mixed_points_booking_context c where c.reservation_id=old.request_id and c.invoice_id=p_invoice and c.customer_id=actor) then
     raise exception 'Reservation unavailable' using errcode='42501'; end if;
   return jsonb_build_object('reservation_id',old.request_id,'invoice_id',p_invoice,'fingerprint',old.fingerprint,
     'expires_at',old.expires_at,'balance_reserved',private.mixed_points_hold_live(old.request_id),
     'customer_acceptance_required',true,'payment_confirmed',false,'quote',old.quote,
     'notice_ar',private.mixed_points_reservation_notice('ar',private.mixed_loyalty_customer_terms(old.quote)),
     'notice_en',private.mixed_points_reservation_notice('en',private.mixed_loyalty_customer_terms(old.quote)));
 end if;
 perform private.require_typed_reward_document_session(null);
 select * into i from public.business_invoices where invoice_id=p_invoice for update;
 select * into o from public.business_orders where order_id=i.order_id and customer_id=actor and branch_id=i.branch_id;
 if i.invoice_id is null or o.order_id is null then raise exception 'Own original booking invoice required' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended('mixed-points-wallet:'||i.branch_id||':'||actor,0));
 if exists(select 1 from private.mixed_points_booking_context c join private.mixed_points_reservations r on r.request_id=c.reservation_id
   where c.invoice_id=p_invoice and private.mixed_points_hold_live(r.request_id)) then
   raise exception 'An active points quote already exists for this invoice' using errcode='40001'; end if;
 quote_data:=private.customer_booking_points_quote(p_invoice,p_earning_policy,p_points);
 select * into earning from private.mixed_points_policy_versions where version_id=p_earning_policy and branch_id=i.branch_id;
 select * into wallet from private.mixed_points_wallets where branch_id=i.branch_id and subject_kind='app_customer' and subject_id=actor;
 if not found then raise exception 'Own funded booking points wallet required' using errcode='22023'; end if;
 if exists(select 1 from private.mixed_points_refund_reviews v join private.mixed_points_earned_lots l using(lot_id)
     where l.wallet_id=wallet.wallet_id and not exists(select 1 from private.mixed_points_review_decisions x where x.lot_id=v.lot_id)) then
   raise exception 'Wallet requires independent owner refund review before redemption' using errcode='55000'; end if;
 perform pg_advisory_xact_lock(hashtextextended('mixed-points-wallet-id:'||wallet.wallet_id,0));
 fingerprint:=encode(extensions.digest(jsonb_build_object('request',p_request,'invoice',p_invoice,'wallet',wallet.wallet_id,
   'source_terms_hash',quote_data->>'source_terms_hash','earning_policy',p_earning_policy,
   'spending_policy',quote_data->>'spending_policy_id','points',p_points,'quote',quote_data)::text,'sha256'),'hex');
 insert into private.mixed_points_reservations(request_id,actor_id,wallet_id,intent_id,earning_policy_id,spending_policy_id,
   points,quote,fingerprint,expires_at)
 values(p_request,actor,wallet.wallet_id,null,p_earning_policy,(quote_data->>'spending_policy_id')::uuid,
   p_points,quote_data,fingerprint,due);
 remaining:=p_points;
 for lot in
   select l.lot_id,l.points-coalesce(o.points,0)-case when d.decision='offset_points' then l.points else 0 end
     -coalesce((select sum(a.points-coalesce((select sum(z.points) from private.mixed_points_lot_restorations z
       where z.reservation_id=a.reservation_id and z.lot_id=a.lot_id),0)) from private.mixed_points_reservation_lots a
       where a.lot_id=l.lot_id and private.mixed_points_hold_live(a.reservation_id)),0) available
   from private.mixed_points_earned_lots l left join private.mixed_points_refund_offsets o using(lot_id)
   left join private.mixed_points_review_decisions d using(lot_id)
   where l.wallet_id=wallet.wallet_id and l.policy_id=p_earning_policy order by l.created_at,l.lot_id
 loop
   part:=least(remaining,greatest(lot.available,0));
   if part>0 then insert into private.mixed_points_reservation_lots values(p_request,lot.lot_id,part); remaining:=remaining-part; end if;
   exit when remaining=0;
 end loop;
 if remaining<>0 then raise exception 'Insufficient unreserved points under this earning policy' using errcode='22023'; end if;
 insert into private.mixed_points_booking_context(reservation_id,invoice_id,booking_id,branch_id,customer_id,source_terms_hash,quote,expires_at)
 values(p_request,p_invoice,o.booking_id,i.branch_id,actor,quote_data->>'source_terms_hash',quote_data,due);
 return jsonb_build_object('reservation_id',p_request,'invoice_id',p_invoice,'fingerprint',fingerprint,'expires_at',due,
   'balance_reserved',true,'customer_acceptance_required',true,'payment_confirmed',false,'quote',quote_data,
   'notice_ar',private.mixed_points_reservation_notice('ar',private.mixed_loyalty_customer_terms(quote_data)),
   'notice_en',private.mixed_points_reservation_notice('en',private.mixed_loyalty_customer_terms(quote_data)));
end $$;
revoke all on function private.reserve_customer_booking_points(uuid,text,uuid,bigint) from public,anon,authenticated,service_role;
-- Keep the API wrapper as security invoker while allowing authenticated
-- customers to reach the guarded internal implementation.
grant execute on function private.reserve_customer_booking_points(uuid,text,uuid,bigint) to authenticated;
create function public.reserve_customer_booking_points(p_request uuid,p_invoice text,p_earning_policy uuid,p_points bigint)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.reserve_customer_booking_points(p_request,p_invoice,p_earning_policy,p_points)
$$;
revoke all on function public.reserve_customer_booking_points(uuid,text,uuid,bigint) from public,anon,service_role;
grant execute on function public.reserve_customer_booking_points(uuid,text,uuid,bigint) to authenticated;

create function private.accept_customer_booking_points(p_request uuid,p_reservation uuid,p_fingerprint text,p_language text,p_notice text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
begin
 if not exists(select 1 from private.mixed_points_booking_context c where c.reservation_id=p_reservation and c.customer_id=auth.uid()) then
   raise exception 'Own original booking points reservation required' using errcode='42501'; end if;
 return private.accept_mixed_points_reservation(p_request,p_reservation,p_fingerprint,p_language,p_notice);
end $$;
revoke all on function private.accept_customer_booking_points(uuid,uuid,text,text,text) from public,anon,authenticated,service_role;
grant execute on function private.accept_customer_booking_points(uuid,uuid,text,text,text) to authenticated;
create function public.accept_customer_booking_points(p_request uuid,p_reservation uuid,p_fingerprint text,p_language text,p_notice text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.accept_customer_booking_points(p_request,p_reservation,p_fingerprint,p_language,p_notice)
$$;
revoke all on function public.accept_customer_booking_points(uuid,uuid,text,text,text) from public,anon,service_role;
grant execute on function public.accept_customer_booking_points(uuid,uuid,text,text,text) to authenticated;

create function private.guard_customer_booking_points_release()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare invoice text; i public.business_invoices; app_id uuid;
begin
 select invoice_id into invoice from private.mixed_points_invoice_bindings where reservation_id=new.reservation_id;
 if not found then return new; end if;
 select * into i from public.business_invoices where invoice_id=invoice;
 -- Preserve the existing, independently authorized cashier-cancellation proof
 -- for a non-booking POS invoice after all installment money was returned.
 if exists(select 1 from private.cashier_service_cancellations c
   where c.invoice_id=invoice and c.creator_xid=txid_current()
     and c.result->>'collection_returns_reconciled'='true') then return new; end if;
 app_id:=nullif(current_setting('app.customer_booking_points_cancel_request',true),'')::uuid;
 if i.status='void' and app_id is not null and exists(
   select 1 from private.customer_booking_change_requests r
   join public.business_orders o on o.booking_id=r.booking_id and o.customer_id=r.actor_id
   where r.request_id=app_id and r.payload->>'action'='cancel' and r.actor_id=new.actor_id
     and 'BOOKING-'||r.booking_id::text=invoice and r.created_at<=clock_timestamp())
   and not exists(select 1 from public.business_payment_events e where e.invoice_id=invoice)
   and not exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=invoice)
   and not exists(select 1 from private.mixed_points_spend_commits c where c.reservation_id=new.reservation_id) then
   return new;
 end if;
 if exists(select 1 from public.business_payment_events e where e.invoice_id=invoice and e.event_type='sale')
   or private.cashier_invoice_payable(invoice)>0 then
   raise exception 'Issued discount remains reserved; use canonical cancellation/refund' using errcode='55000';
 end if;
 return new;
end $$;
revoke all on function private.guard_customer_booking_points_release() from public,anon,authenticated,service_role;
drop trigger guard_issued_points_release on private.mixed_points_reservation_releases;
create trigger guard_issued_points_release before insert on private.mixed_points_reservation_releases
  for each row execute function private.guard_customer_booking_points_release();

create function private.release_points_after_customer_booking_cancel()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare invoice text; reservation uuid; i public.business_invoices;
begin
 if new.payload->>'action'<>'cancel' then return new; end if;
 invoice:='BOOKING-'||new.booking_id::text;
 select * into i from public.business_invoices where invoice_id=invoice and created_by='customer_booking' and status='void';
 if not found or exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=invoice)
   or exists(select 1 from public.business_payment_events e where e.invoice_id=invoice) then return new; end if;
 select b.reservation_id into reservation from private.mixed_points_invoice_bindings b
   join private.mixed_points_booking_context c on c.reservation_id=b.reservation_id
   where b.invoice_id=invoice and c.customer_id=new.actor_id;
 if reservation is null or exists(select 1 from private.mixed_points_spend_commits c where c.reservation_id=reservation) then return new; end if;
 perform set_config('app.customer_booking_points_cancel_request',new.request_id::text,true);
 insert into private.mixed_points_reservation_releases(request_id,reservation_id,actor_id,reason)
 values(new.request_id,reservation,new.actor_id,'Canonical uncollected original booking cancellation')
 on conflict(reservation_id) do nothing;
 return new;
end $$;
revoke all on function private.release_points_after_customer_booking_cancel() from public,anon,authenticated,service_role;
create trigger release_booking_points_after_customer_cancel after insert on private.customer_booking_change_requests
  for each row execute function private.release_points_after_customer_booking_cancel();

create function private.apply_customer_booking_points(p_request uuid,p_reservation uuid,p_consent uuid)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog set lock_timeout='20s' as $$
declare actor uuid:=auth.uid(); context private.mixed_points_booking_context; r private.mixed_points_reservations;
  c private.mixed_points_reservation_consents; i public.business_invoices; o public.business_orders;
  prior private.mixed_points_booking_applications; snapshot jsonb; next_total numeric; next_discount numeric;
  sid uuid; result jsonb; acceptance_request uuid;
begin
 if p_request is null or p_reservation is null or p_consent is null or actor is null then
   raise exception 'Exact customer points application request required' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended('mixed-points-booking-apply:'||p_request,0));
 select * into prior from private.mixed_points_booking_applications where request_id=p_request;
 if found then
   if prior.customer_id<>actor or prior.reservation_id<>p_reservation or prior.consent_id<>p_consent then
     raise exception 'Immutable original booking points application retry' using errcode='22023'; end if;
   return jsonb_build_object('invoice_id',prior.invoice_id,'total',prior.next_total,'discount',prior.next_discount,
     'points_applied',true,'payment_confirmed',false,'replayed',true,'snapshot',prior.snapshot);
 end if;
 perform pg_advisory_xact_lock(hashtextextended('mixed-points-booking-reservation:'||p_reservation,0));
 select * into strict context from private.mixed_points_booking_context where reservation_id=p_reservation and customer_id=actor;
 select * into strict r from private.mixed_points_reservations where request_id=p_reservation and actor_id=actor and intent_id is null;
 if not private.mixed_points_branch_redemption_enabled(context.branch_id)
   or not exists(select 1 from private.mixed_points_policy_current pc join private.mixed_points_policy_versions p on p.version_id=pc.version_id
      where pc.branch_id=context.branch_id and p.version_id=r.spending_policy_id and p.rules->>'allow_booking'='true') then
   raise exception 'Current owner booking-redemption policy required' using errcode='42501'; end if;
 perform private.lock_mixed_points_consent(p_reservation,p_consent);
 if not private.mixed_points_hold_live(p_reservation) then raise exception 'Current reserved points quote required' using errcode='40001'; end if;
 select * into strict c from private.mixed_points_reservation_consents where request_id=p_consent and reservation_id=p_reservation and actor_id=actor;
 begin sid:=(auth.jwt()->>'session_id')::uuid; exception when invalid_text_representation then sid:=null; end;
 if sid is null or c.session_id<>sid then raise exception 'Same active customer session required' using errcode='42501'; end if;
 select * into strict i from public.business_invoices where invoice_id=context.invoice_id for update;
 select * into strict o from public.business_orders where order_id=i.order_id and customer_id=actor and branch_id=context.branch_id;
 if i.status<>'active' or i.created_by<>'customer_booking' or i.reward_snapshot is not null or i.discount<>0
   or i.total<>(context.quote->>'source_total')::numeric or i.invoice_id<>'BOOKING-'||context.booking_id::text
   or coalesce(i.current_terms_snapshot,i.tax_terms_snapshot)->>'terms_hash'<>context.source_terms_hash
   or exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=i.invoice_id)
   or exists(select 1 from public.business_payment_events e where e.invoice_id=i.invoice_id)
   or exists(select 1 from private.mixed_points_invoice_bindings b where b.invoice_id=i.invoice_id) then
   raise exception 'Original invoice changed, collected or already redeemed; request fresh consent' using errcode='40001'; end if;
 if not coalesce(private.customer_booking_tax_terms_collectible(i.invoice_id),false) then
   raise exception 'Current reviewed tax terms required' using errcode='55000'; end if;
 next_total:=(r.quote->>'total')::numeric;
 next_discount:=i.discount+(r.quote->>'loyalty_payable_reduction')::numeric;
 snapshot:=coalesce(i.current_terms_snapshot,i.tax_terms_snapshot)||jsonb_build_object(
   'state','customer_accepted','quote',r.quote,'loyalty',jsonb_build_object('unit','reward_points_v1',
     'points',r.points,'reservation_id',r.request_id,'earning_policy_id',r.earning_policy_id,
     'spending_policy_id',r.spending_policy_id,'payable_discount',r.quote->'loyalty_payable_reduction',
     'value_basis',r.quote->'loyalty_value_basis','payment_confirmed',false,
     'refund_behavior',(select p.rules->>'cancellation' from private.mixed_points_policy_versions p where p.version_id=r.spending_policy_id)),
   'customer_points_consent_id',p_consent,'customer_points_accepted_at',clock_timestamp(),
   'customer_points_application_request_id',p_request,'payment_gateway_invoked',false);
 snapshot:=snapshot||jsonb_build_object('terms_hash',encode(extensions.digest(snapshot::text,'sha256'),'hex'));
 acceptance_request:=p_request;
 insert into private.mixed_points_booking_applications(request_id,reservation_id,consent_id,invoice_id,customer_id,branch_id,
   source_terms_hash,prior_total,next_total,prior_discount,next_discount,snapshot,session_id,creator_xid)
 values(p_request,p_reservation,p_consent,i.invoice_id,actor,context.branch_id,context.source_terms_hash,
   i.total,next_total,i.discount,next_discount,snapshot,sid,txid_current());
 perform set_config('app.customer_booking_points_invoice',i.invoice_id,true);
 perform set_config('app.customer_booking_points_request',acceptance_request::text,true);
 insert into private.mixed_points_issue_authorizations(request_id,reservation_id,consent_id,actor_id,creator_xid)
 values(p_request,p_reservation,p_consent,actor,txid_current());
 update public.business_invoices set total=next_total,discount=next_discount,current_terms_snapshot=snapshot
   where invoice_id=i.invoice_id;
 insert into private.mixed_points_invoice_bindings(invoice_id,reservation_id) values(i.invoice_id,p_reservation);
 result:=jsonb_build_object('invoice_id',i.invoice_id,'booking_id',context.booking_id,'reservation_id',p_reservation,
   'points',r.points,'discount',r.quote->'loyalty_payable_reduction','total',next_total,'invoice_discount',next_discount,
   'points_applied',true,'payment_confirmed',false,'replayed',false);
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
 values(actor::text,actor,'customer_booking_points_applied','business_invoices',i.invoice_id,context.branch_id,
   jsonb_build_object('reservation_id',p_reservation,'consent_id',p_consent,'points',r.points,
     'discount',r.quote->'loyalty_payable_reduction','prior_total',i.total,'next_total',next_total,
     'payment_confirmed',false,'gateway_invoked',false));
 return result;
end $$;
revoke all on function private.apply_customer_booking_points(uuid,uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function private.apply_customer_booking_points(uuid,uuid,uuid) to authenticated;
create function public.apply_customer_booking_points(p_request uuid,p_reservation uuid,p_consent uuid)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
 select private.apply_customer_booking_points(p_request,p_reservation,p_consent)
$$;
revoke all on function public.apply_customer_booking_points(uuid,uuid,uuid) from public,anon,service_role;
grant execute on function public.apply_customer_booking_points(uuid,uuid,uuid) to authenticated;

-- Customer-point application is a transaction-local witness bound to the exact
-- invoice, authenticated owner, accepted snapshot and calculated amounts.
do $$declare d text; old_fragment text; new_fragment text;begin
 d:=pg_get_functiondef('private.guard_customer_booking_invoice_terms()'::regprocedure);
 old_fragment:=$old$if current_setting('app.customer_booking_addon_invoice',true)=old.invoice_id$old$;
 new_fragment:=$new$if current_setting('app.customer_booking_points_invoice',true)=old.invoice_id
        and exists(select 1 from private.mixed_points_booking_applications a
          where a.request_id=nullif(current_setting('app.customer_booking_points_request',true),'')::uuid
            and a.invoice_id=old.invoice_id and a.customer_id=auth.uid() and a.creator_xid=txid_current()
            and a.snapshot=new.current_terms_snapshot and a.next_total=new.total and a.next_discount=new.discount)
        and new.discount>=old.discount then return new; end if;
      if current_setting('app.customer_booking_addon_invoice',true)=old.invoice_id$new$;
 if position(old_fragment in d)=0 then raise exception 'Booking invoice guard changed; review points integration'; end if;
 execute replace(d,old_fragment,new_fragment);

 d:=pg_get_functiondef('private.guard_customer_booking_invoice_current_terms()'::regprocedure);
 old_fragment:=$old$if current_setting('app.customer_booking_addon_invoice',true)=old.invoice_id$old$;
 new_fragment:=$new$if current_setting('app.customer_booking_points_invoice',true)=old.invoice_id
     and exists(select 1 from private.mixed_points_booking_applications a
       where a.request_id=nullif(current_setting('app.customer_booking_points_request',true),'')::uuid
         and a.invoice_id=old.invoice_id and a.customer_id=auth.uid() and a.creator_xid=txid_current()
         and a.snapshot=new.current_terms_snapshot and a.next_total=new.total and a.next_discount=new.discount)
     and new.discount>=old.discount then return new; end if;
  if current_setting('app.customer_booking_addon_invoice',true)=old.invoice_id$new$;
 if position(old_fragment in d)=0 then raise exception 'Booking current-terms guard changed; review points integration'; end if;
 execute replace(d,old_fragment,new_fragment);
end $$;

-- When a booking is cancelled before collection, reserved points were never
-- spent: release their hold once after the canonical cancellation record exists.
do $$
declare d text; old_fragment text; new_fragment text;
begin
 d:=pg_get_functiondef('private.guard_customer_booking_points_release()'::regprocedure);
 old_fragment:=$old$if i.status='void' and app_id is not null and exists(
   select 1 from private.customer_booking_change_requests r
   join public.business_orders o on o.booking_id=r.booking_id and o.customer_id=r.actor_id
   where r.request_id=app_id and r.payload->>'action'='cancel' and r.actor_id=new.actor_id
     and 'BOOKING-'||r.booking_id::text=invoice and r.created_at<=clock_timestamp())$old$;
 new_fragment:=$new$if i.status='void' and app_id is not null and exists(
   select 1 from private.customer_booking_change_requests r
   join public.business_orders o on o.booking_id=r.booking_id and o.customer_id=r.actor_id
   where r.request_id=app_id and r.payload->>'action'='cancel' and r.actor_id=new.actor_id
     and 'BOOKING-'||r.booking_id::text=invoice and r.created_at<=clock_timestamp()
     and r.booking_id=(select booking_id from private.mixed_points_booking_context where reservation_id=new.reservation_id))$new$;
 if position(old_fragment in d)=0 then raise exception 'Booking points cancellation release guard changed'; end if;
 execute replace(d,old_fragment,new_fragment);
end $$;

-- Keep immutable receipt lines synchronized with append-only original-invoice
-- service items while leaving its QR/document identity unchanged.
create or replace function private.stamp_invoice_document()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare current_doc jsonb;
begin
 if tg_op='INSERT' then
   update public.business_invoices set document_snapshot=private.invoice_snapshot(new.invoice_id),
     document_origin=(select public_origin from public.business_invoice_portal_settings where id)
     where invoice_id=new.invoice_id;
   return new;
 end if;
 if old.document_origin<>'' and new.document_origin is distinct from old.document_origin then raise exception 'Invoice QR origin is immutable'; end if;
 if old.document_snapshot is not null and (new.document_snapshot is distinct from old.document_snapshot
      or new.document_token is distinct from old.document_token or new.branch_id is distinct from old.branch_id
      or new.order_id is distinct from old.order_id) then raise exception 'Invoice document identity and snapshot are immutable'; end if;
 if new.total is distinct from old.total or new.discount is distinct from old.discount
      or new.accepted_tax_terms_snapshot is distinct from old.accepted_tax_terms_snapshot
      or new.current_terms_snapshot is distinct from old.current_terms_snapshot then
   current_doc:=private.invoice_snapshot(new.invoice_id);
   new.document_snapshot:=old.document_snapshot||jsonb_build_object('lines',current_doc->'lines',
      'total',new.total,'discount',new.discount,
      'tax_snapshot',coalesce(new.current_terms_snapshot,new.tax_terms_snapshot),
      'tax_configuration',coalesce(new.current_terms_snapshot->>'state',new.tax_terms_snapshot->>'state','not_recorded_in_legacy_invoice'),
      'tax_amount',case when new.current_terms_snapshot->>'state' in ('owner_reviewed_quote','customer_accepted','cashier_discount_applied')
        then (new.current_terms_snapshot#>>'{quote,tax_amount_exact}')::numeric else null end);
 end if;
 return new;
end $$;
revoke all on function private.stamp_invoice_document() from public,anon,authenticated,service_role;

-- Never leave an uncommitted points selection under a cancelled invoice. A
-- later sale still commits only from the existing full verified sale trigger;
-- refunds use the existing original-lot restoration policy and idempotency keys.
notify pgrst,'reload schema';
commit;
