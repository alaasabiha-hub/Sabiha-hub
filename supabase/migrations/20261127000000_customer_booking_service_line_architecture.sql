begin;

-- A customer booking invoice owns one canonical order. Additional services are
-- separate scheduled service units linked to that invoice rather than extra
-- business_orders on the original booking (which would violate the historic
-- one-order/one-booking invariant used by capacity and work authorization).
create table private.customer_booking_service_addon_quotes (
  request_id uuid primary key,
  actor_id uuid not null references auth.users(id),
  invoice_id text not null references public.business_invoices(invoice_id),
  original_order_id uuid not null references public.business_orders(order_id),
  original_booking_id uuid not null references public.bookings(id),
  branch_id uuid not null references public.business_branches(branch_id),
  service_item_id uuid not null references public.business_catalog_items(item_id),
  starts_at timestamptz not null,
  assigned_staff_ids uuid[] not null check(cardinality(assigned_staff_ids) between 1 and 20),
  payload jsonb not null,
  source_terms_hash text not null check(source_terms_hash ~ '^[0-9a-f]{64}$'),
  quote jsonb not null,
  quote_hash text not null check(quote_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp()+interval '10 minutes',
  check(starts_at>created_at and expires_at>created_at and expires_at<=created_at+interval '10 minutes')
);
create table private.customer_booking_service_addons (
  addon_id uuid primary key,
  request_id uuid not null unique references private.customer_booking_service_addon_quotes(request_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  original_order_id uuid not null references public.business_orders(order_id),
  original_booking_id uuid not null references public.bookings(id),
  service_order_id uuid not null unique references public.business_orders(order_id),
  service_booking_id uuid not null unique references public.bookings(id),
  order_item_id uuid not null unique references public.business_order_items(order_item_id),
  invoice_order_item_id uuid not null unique references public.business_order_items(order_item_id),
  branch_id uuid not null references public.business_branches(branch_id),
  service_item_id uuid not null references public.business_catalog_items(item_id),
  line_id text not null,
  pre_tax_base numeric(18,5) not null check(pre_tax_base>0),
  tax_classification jsonb not null,
  assigned_staff_ids uuid[] not null check(cardinality(assigned_staff_ids) between 1 and 20),
  terms_snapshot jsonb not null,
  accepted_by uuid not null references auth.users(id),
  created_at timestamptz not null default clock_timestamp(),
  unique(invoice_id,line_id),
  unique(original_booking_id,service_booking_id)
);
create table private.customer_booking_service_addon_acceptances (
  request_id uuid primary key references private.customer_booking_service_addon_quotes(request_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  customer_id uuid not null references public.customers(id),
  branch_id uuid not null references public.business_branches(branch_id),
  quote_hash text not null check(quote_hash ~ '^[0-9a-f]{64}$'),
  snapshot jsonb not null,
  session_id uuid not null,
  creator_xid bigint not null,
  accepted_at timestamptz not null default clock_timestamp()
);
do $$ declare t text; begin
  foreach t in array array['customer_booking_service_addon_quotes','customer_booking_service_addons','customer_booking_service_addon_acceptances'] loop
    execute format('alter table private.%I enable row level security',t);
    execute format('revoke all on private.%I from public,anon,authenticated,service_role',t);
    execute format('create trigger immutable_customer_booking_addon before update or delete on private.%I for each row execute function private.guard_booking_tax_witness_immutable()',t);
  end loop;
end $$;

-- Quotes read current catalogue/tax evidence but create no booking, invoice,
-- reservation, or stock movement. The authenticated customer must accept the
-- exact combined invoice quote before a second service unit is created.
create function private.quote_customer_booking_service_addon(
  p_request uuid,p_invoice text,p_service uuid,p_starts_at timestamptz,p_staff uuid[]
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); i public.business_invoices; o public.business_orders; b public.bookings;
  c public.business_catalog_items; terms jsonb; prior private.customer_booking_service_addon_quotes;
  classification jsonb; service_classification jsonb; operands jsonb:='[]'::jsonb; calc jsonb; new_line text; item_row record;
  source_line jsonb; addon private.customer_booking_service_addons;
  payload jsonb; quote_data jsonb; h text; zone text; local_start timestamp; occupancy jsonb;
begin
  actor:=private.cashier_cart_actor((select branch_id from public.business_invoices where invoice_id=p_invoice));
  if p_request is null or p_invoice is null or p_service is null or p_starts_at is null
     or not isfinite(p_starts_at) or p_staff is null or cardinality(p_staff) not between 1 and 20
     or array_position(p_staff,null) is not null or (select count(distinct x) from unnest(p_staff)x)<>cardinality(p_staff) then
    raise exception 'Exact invoice, service, start time and assigned crew required' using errcode='22023';
  end if;
  select * into i from public.business_invoices where invoice_id=p_invoice for share;
  if not found or i.created_by<>'customer_booking' or i.reward_snapshot is not null or i.status<>'active'
     or i.discount<>0 or i.total<=0 or private.customer_booking_installment_branch(p_invoice) is distinct from i.branch_id then
    raise exception 'Unsettled canonical original booking invoice without prior financial adjustments required' using errcode='55000';
  end if;
  if exists(select 1 from private.cashier_invoice_payment_parts where invoice_id=p_invoice)
     or exists(select 1 from public.business_payment_events where invoice_id=p_invoice) then
    raise exception 'Add services before any collection; do not rewrite collected invoice balances' using errcode='55000';
  end if;
  if not coalesce(private.can_cashier_branch(i.branch_id),false)
     or (private.active_staff_role()<>'owner' and not exists(select 1 from public.staff_profiles s
       where s.user_id=actor and s.is_active and coalesce((s.permissions->>'booking_management')::boolean,false))) then
    raise exception 'Explicit branch booking-management permission required' using errcode='42501';
  end if;
  select * into strict o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id
    and order_type='service' and created_by='customer_booking';
  select * into strict b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  if p_invoice<>'BOOKING-'||b.id::text or (select count(*) from public.business_orders x
       where x.booking_id=b.id and x.order_type='service')<>1 then
    raise exception 'Canonical original invoice/booking pair required' using errcode='55000';
  end if;
  terms:=coalesce(i.current_terms_snapshot,i.tax_terms_snapshot);
  if terms->>'state' not in('owner_reviewed_quote','customer_accepted')
     or terms->'quote'->'lines' is null
     or (terms#>>'{quote,total}')::numeric is distinct from i.total then
    raise exception 'Complete owner-reviewed and current invoice tax terms required before adding a service' using errcode='55000';
  end if;
  select * into strict c from public.business_catalog_items where item_id=p_service and branch_id=i.branch_id
    and item_type='service' and is_active and is_public and price>0 for share;
  service_classification:=private.resolve_owner_reviewed_tax(i.branch_id,p_service);
  if service_classification is null then raise exception 'Owner-reviewed tax classification required; no rate is inferred' using errcode='55000'; end if;
  if c.resource_key not in('wash','polish') or c.duration_minutes not between 5 and 480 then
    raise exception 'Configured service resource and duration required' using errcode='55000'; end if;
  select time_zone into strict zone from public.business_branches where branch_id=i.branch_id and is_active and not temporarily_closed;
  local_start:=p_starts_at at time zone zone;
  if local_start at time zone zone<>p_starts_at or p_starts_at<=clock_timestamp() then
    raise exception 'Future unambiguous local service time required' using errcode='22023'; end if;
  if exists(select 1 from unnest(p_staff) sid where not exists(select 1 from public.staff_profiles s
      join private.hr_employment e on e.staff_id=s.user_id and e.currency='EGP' and e.starts_on<=current_date and (e.ends_on is null or e.ends_on>=current_date)
      where s.user_id=sid and s.is_active and (s.role='owner' or exists(select 1 from public.staff_branch_access a where a.user_id=sid and a.branch_id=i.branch_id)))) then
    raise exception 'Every assigned worker must be active and employed in this branch' using errcode='42501'; end if;
  payload:=jsonb_build_object('invoice',p_invoice,'service',p_service,'branch',i.branch_id,
    'starts_at',p_starts_at,'staff_ids',to_jsonb(p_staff),'source_terms_hash',terms->>'terms_hash');
  perform pg_advisory_xact_lock(hashtextextended('booking-addon-quote:'||p_request,0));
  select * into prior from private.customer_booking_service_addon_quotes where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.payload<>payload then raise exception 'Immutable add-on quote retry' using errcode='22023'; end if;
    return jsonb_build_object('request_id',prior.request_id,'invoice_id',prior.invoice_id,'quote',prior.quote,
      'quote_hash',prior.quote_hash,'expires_at',prior.expires_at,'quote_only',true,'booking_created',false);
  end if;
  -- Revalidate the shared wash/polish capacity under the same date locks used by booking admission.
  perform private.lock_service_resource_days(i.branch_id,c.resource_key,array[(p_starts_at at time zone zone)::date,((p_starts_at+make_interval(mins=>c.duration_minutes)) at time zone zone)::date]);
  occupancy:=private.service_resource_occupancy(i.branch_id,c.resource_key,p_starts_at,
    p_starts_at+make_interval(mins=>c.duration_minutes),null,null,false);
  if greatest((occupancy->>'planned_peak')::integer,(occupancy->>'admission_peak')::integer)>=(occupancy->>'capacity')::integer
     or (occupancy->>'ambiguous_booking_count')::integer>0 then
    raise exception 'Service resource capacity is full or requires management review' using errcode='55000'; end if;
  -- Rebuild the quote from the immutable invoice order lines and their frozen
  -- owner-reviewed classification. cashier_tax_amounts_core output is only
  -- arithmetic evidence and intentionally does not carry the legal evidence.
  -- Each add-on line resolves through its immutable add-on mapping; base lines
  -- resolve through the original accepted booking snapshot.
  for item_row in
    select x.order_item_id,x.item_id,x.quantity,x.unit_price,x.subtotal
      from public.business_order_items x where x.order_id=o.order_id
      order by x.created_at,x.order_item_id
  loop
    select a.* into addon from private.customer_booking_service_addons a
      where a.invoice_order_item_id=item_row.order_item_id and a.invoice_id=p_invoice;
    if found then
      classification:=addon.tax_classification;
    else
      select l.value->'classification' into classification
        from jsonb_array_elements(coalesce(terms->'lines','[]'::jsonb)) l(value)
        where l.value->>'line_id'=item_row.order_item_id::text;
    end if;
    if classification is null or classification->>'tax_mode' not in('inclusive','exclusive','exempt','non_taxable')
       or classification->'legal_basis' is null or classification->'legal_basis'='null'::jsonb then
      raise exception 'Every invoice order line must retain owner-reviewed tax evidence' using errcode='55000';
    end if;
    if round(item_row.unit_price*item_row.quantity,2)<>item_row.subtotal then
      raise exception 'Invoice order line arithmetic changed; refresh before adding a service' using errcode='55000';
    end if;
    operands:=operands||jsonb_build_array(jsonb_build_object('line_id',item_row.order_item_id::text,
      'unit_price',item_row.unit_price,'quantity',item_row.quantity,
      'tax_mode',classification->'tax_mode','tax_rate',classification->'rate_percent','tax_status','verified',
      'legal_basis',classification->'legal_basis',
      'max_discount_percent',100,'allow_invoice_discount',true,'allow_stacking',false));
  end loop;
  new_line:=p_request::text;
  operands:=operands||jsonb_build_array(jsonb_build_object('line_id',new_line,'unit_price',c.price,
    'quantity',1,'tax_mode',service_classification->'tax_mode','tax_rate',service_classification->'rate_percent',
    'tax_status','verified','legal_basis',service_classification->'legal_basis',
    'max_discount_percent',100,'allow_invoice_discount',true,'allow_stacking',false));
  calc:=private.cashier_tax_amounts_core(operands,'fixed',0);
  quote_data:=jsonb_build_object('version','booking-addon-quote-v1','invoice_id',p_invoice,
    'original_booking_id',b.id,'original_order_id',o.order_id,'branch_id',i.branch_id,
    'service_item_id',c.item_id,'service_name',c.name,'service_name_en',c.name_en,
    'service_price',c.price,'pre_tax_base',((calc->'lines'->(jsonb_array_length(calc->'lines')-1))->>'base_before_discount_exact')::numeric,
    'service_tax_classification',service_classification-'evidence_reference','starts_at',p_starts_at,
    'resource_key',c.resource_key,'duration_minutes',c.duration_minutes,'staff_ids',to_jsonb(p_staff),
    'source_terms_hash',terms->>'terms_hash','quote',calc,'quote_only',true,
    'tax_assumed',false,'payment_recorded',false,'booking_created',false);
  h:=encode(extensions.digest(quote_data::text,'sha256'),'hex');
  insert into private.customer_booking_service_addon_quotes(request_id,actor_id,invoice_id,original_order_id,
    original_booking_id,branch_id,service_item_id,starts_at,assigned_staff_ids,payload,source_terms_hash,quote,quote_hash)
  values(p_request,actor,p_invoice,o.order_id,b.id,i.branch_id,p_service,p_starts_at,p_staff,payload,terms->>'terms_hash',quote_data,h);
  return jsonb_build_object('request_id',p_request,'invoice_id',p_invoice,'quote',quote_data,
    'quote_hash',h,'expires_at',clock_timestamp()+interval '10 minutes','quote_only',true,'customer_acceptance_required',true,
    'booking_created',false,'payment_recorded',false);
end $$;
revoke all on function private.quote_customer_booking_service_addon(uuid,text,uuid,timestamptz,uuid[]) from public,anon,authenticated,service_role;
-- The public invoker wrapper must remain an invoker; grant the guarded
-- security-definer implementation only to signed-in callers.
grant execute on function private.quote_customer_booking_service_addon(uuid,text,uuid,timestamptz,uuid[]) to authenticated;
create function public.quote_customer_booking_service_addon(p_request uuid,p_invoice text,p_service uuid,p_starts_at timestamptz,p_staff uuid[])
returns jsonb language sql security invoker set search_path=pg_catalog as $$select private.quote_customer_booking_service_addon(p_request,p_invoice,p_service,p_starts_at,p_staff)$$;
revoke all on function public.quote_customer_booking_service_addon(uuid,text,uuid,timestamptz,uuid[]) from public,anon,service_role;
grant execute on function public.quote_customer_booking_service_addon(uuid,text,uuid,timestamptz,uuid[]) to authenticated;

create function public.get_customer_booking_service_addon_quote(p_request uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare q private.customer_booking_service_addon_quotes; i public.business_invoices; o public.business_orders;
begin
  if auth.uid() is null or p_request is null then raise exception 'Exact customer booking quote required' using errcode='42501'; end if;
  select * into q from private.customer_booking_service_addon_quotes where request_id=p_request;
  if not found then raise exception 'Quote unavailable' using errcode='42501'; end if;
  select * into i from public.business_invoices where invoice_id=q.invoice_id;
  select * into o from public.business_orders where order_id=q.original_order_id;
  if o.customer_id<>auth.uid() or i.branch_id<>q.branch_id then raise exception 'Own booking quote required' using errcode='42501'; end if;
  return jsonb_build_object('request_id',q.request_id,'invoice_id',q.invoice_id,'quote',q.quote,
    'quote_hash',q.quote_hash,'expires_at',q.expires_at,'accepted',exists(select 1 from private.customer_booking_service_addon_acceptances a where a.request_id=q.request_id),
    'payment_recorded',false,'booking_created',exists(select 1 from private.customer_booking_service_addons a where a.request_id=q.request_id));
end $$;
revoke all on function public.get_customer_booking_service_addon_quote(uuid) from public,anon,service_role;
grant execute on function public.get_customer_booking_service_addon_quote(uuid) to authenticated;

create function public.accept_customer_booking_service_addon(p_request uuid,p_quote_hash text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); q private.customer_booking_service_addon_quotes; prior private.customer_booking_service_addons;
  i public.business_invoices; o public.business_orders; base_booking public.bookings; service public.business_catalog_items;
  branch public.business_branches; current_terms jsonb; accepted jsonb; acceptance_session uuid; zone text;
  addon_id uuid:=gen_random_uuid(); service_booking uuid:=gen_random_uuid(); service_order uuid:=gen_random_uuid();
  order_item uuid:=gen_random_uuid(); invoice_order_item uuid:=gen_random_uuid(); line jsonb; invoice_total numeric; tax_class jsonb; staff_names jsonb;
begin
  if actor is null or p_request is null or p_quote_hash is null or p_quote_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Signed-in customer and exact quote hash required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('booking-addon-accept:'||p_request,0));
  select * into q from private.customer_booking_service_addon_quotes where request_id=p_request;
  if not found then raise exception 'Quote unavailable' using errcode='42501'; end if;
  select * into prior from private.customer_booking_service_addons where request_id=p_request;
  if found then
    if prior.accepted_by<>actor or prior.invoice_id<>q.invoice_id then raise exception 'Add-on unavailable' using errcode='42501'; end if;
    return jsonb_build_object('request_id',p_request,'invoice_id',prior.invoice_id,'addon_id',prior.addon_id,
      'booking_id',prior.service_booking_id,'order_id',prior.service_order_id,'service_line_id',prior.line_id,
      'total',(prior.terms_snapshot#>>'{quote,total}')::numeric,'booking_created',true,'invoice_reused',true,
      'payment_recorded',false,'replayed',true);
  end if;
  if p_quote_hash<>q.quote_hash or q.expires_at<=clock_timestamp() then raise exception 'Quote expired or changed; request a fresh quote' using errcode='40001'; end if;
  select * into strict i from public.business_invoices where invoice_id=q.invoice_id for update;
  select * into strict o from public.business_orders where order_id=q.original_order_id and customer_id=actor and branch_id=q.branch_id;
  select * into strict base_booking from public.bookings where id=q.original_booking_id and customer_id=actor and branch_id=q.branch_id;
  if i.created_by<>'customer_booking' or i.reward_snapshot is not null or i.status<>'active' or i.discount<>0
     or i.order_id<>o.order_id or i.invoice_id<>'BOOKING-'||base_booking.id::text
     or private.customer_booking_installment_branch(i.invoice_id) is distinct from q.branch_id
     or exists(select 1 from private.cashier_invoice_payment_parts x where x.invoice_id=i.invoice_id)
     or exists(select 1 from public.business_payment_events x where x.invoice_id=i.invoice_id) then
    raise exception 'Original invoice is paid, adjusted or no longer canonical' using errcode='55000'; end if;
  current_terms:=coalesce(i.current_terms_snapshot,i.tax_terms_snapshot);
  if current_terms->>'terms_hash' is distinct from q.source_terms_hash
     or (current_terms#>>'{quote,total}')::numeric is distinct from i.total then
    raise exception 'Invoice tax terms changed; refresh before accepting this service' using errcode='40001'; end if;
  select * into strict service from public.business_catalog_items where item_id=q.service_item_id and branch_id=q.branch_id
    and item_type='service' and is_active and is_public and price=(q.quote->>'service_price')::numeric for share;
  tax_class:=private.resolve_owner_reviewed_tax(q.branch_id,service.item_id);
  if tax_class is null or (tax_class-'evidence_reference') is distinct from q.quote->'service_tax_classification' then
    raise exception 'Owner-reviewed service tax terms changed; refresh quote' using errcode='40001'; end if;
  select time_zone into strict zone from public.business_branches where branch_id=q.branch_id and is_active and not temporarily_closed;
  select coalesce(jsonb_agg(s.full_name order by s.user_id),'[]'::jsonb) into staff_names
    from public.staff_profiles s where s.user_id=any(q.assigned_staff_ids) and s.is_active;
  if jsonb_array_length(staff_names)<>cardinality(q.assigned_staff_ids) then raise exception 'Assigned crew changed' using errcode='40001'; end if;
  -- The booking table's existing trigger rechecks service hours, maintenance,
  -- vehicle and resource capacity; its advisory mutex serializes overlapping additions.
  insert into public.bookings(id,customer_id,branch_id,vehicle_id,catalog_item_id,service_name,
    booking_date,booking_time,status,assigned_staff_ids,assigned_workers,duration_minutes,resource_key,notes)
  values(service_booking,actor,q.branch_id,base_booking.vehicle_id,service.item_id,service.name,
    (q.starts_at at time zone zone)::date,(q.starts_at at time zone zone)::time,
    'confirmed',q.assigned_staff_ids,staff_names,service.duration_minutes,service.resource_key,
    'Add-on to original invoice '||q.invoice_id);
  insert into public.business_orders(order_id,order_number,customer_id,customer_name,customer_phone,
    plate_number,service_name,booking_id,order_type,branch_id,assigned_staff_ids,assigned_workers,created_by)
  values(service_order,'ADDON-'||service_booking,actor,o.customer_name,o.customer_phone,o.plate_number,
    service.name,service_booking,'service',q.branch_id,q.assigned_staff_ids,
    (select coalesce(jsonb_agg(s.full_name order by s.user_id),'[]'::jsonb) from public.staff_profiles s where s.user_id=any(q.assigned_staff_ids)),
    'customer_booking_addon');
  insert into public.business_order_items(order_item_id,order_id,item_id,item_name,quantity,unit_price,subtotal)
  values(order_item,service_order,service.item_id,service.name,1,service.price,service.price);
  -- Append a single immutable service line to the canonical invoice order. The
  -- customer accepted the full reviewed-tax quote above; no parallel invoice is issued.
  insert into public.business_order_items(order_item_id,order_id,item_id,item_name,quantity,unit_price,subtotal)
  values(invoice_order_item,o.order_id,service.item_id,service.name,1,service.price,service.price);
  accepted:=current_terms||jsonb_build_object('state','customer_accepted','quote',q.quote->'quote',
    'accepted_by_customer',actor,'accepted_at',clock_timestamp(),'accepted_terms_hash',p_quote_hash,
    'customer_acceptance_required',false,'quote_only',false,'payment_recorded',false,
    'booking_created',true,'service_addon_request_id',q.request_id,
    'lines',coalesce(current_terms->'lines','[]'::jsonb)||jsonb_build_array(jsonb_build_object(
      'line_id',q.request_id::text,'item_id',service.item_id,'item_type','service',
      'name',service.name,'name_en',service.name_en,'quantity',1,'unit_price',service.price,
      'catalog_subtotal',service.price,'classification',q.quote->'service_tax_classification')));
  accepted:=accepted||jsonb_build_object('terms_hash',encode(extensions.digest(accepted::text,'sha256'),'hex'));
  acceptance_session:=nullif(auth.jwt()->>'session_id','')::uuid;
  if acceptance_session is null or not exists(select 1 from auth.sessions where id=acceptance_session and user_id=actor
      and (not_after is null or not_after>clock_timestamp())) then raise exception 'Active customer Auth session required' using errcode='42501'; end if;
  insert into private.customer_booking_service_addon_acceptances(request_id,invoice_id,customer_id,branch_id,
    quote_hash,snapshot,session_id,creator_xid)
  values(q.request_id,i.invoice_id,actor,q.branch_id,p_quote_hash,accepted,acceptance_session,txid_current());
  insert into private.customer_booking_service_addons(addon_id,request_id,invoice_id,original_order_id,
    original_booking_id,service_order_id,service_booking_id,order_item_id,invoice_order_item_id,branch_id,service_item_id,
    line_id,pre_tax_base,tax_classification,assigned_staff_ids,terms_snapshot,accepted_by)
  values(addon_id,q.request_id,i.invoice_id,o.order_id,base_booking.id,service_order,service_booking,
    order_item,invoice_order_item,q.branch_id,service.item_id,q.request_id::text,(q.quote->>'pre_tax_base')::numeric,
    q.quote->'service_tax_classification',q.assigned_staff_ids,accepted,actor);
  invoice_total:=(q.quote#>>'{quote,total}')::numeric;
  perform set_config('app.customer_booking_addon_invoice',i.invoice_id,true);
  perform set_config('app.customer_booking_addon_request',q.request_id::text,true);
  update public.business_invoices set total=invoice_total,current_terms_snapshot=accepted where invoice_id=i.invoice_id;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
  values(actor::text,actor,'customer_booking_service_addon_accepted','business_invoices',i.invoice_id,q.branch_id,
    jsonb_build_object('request_id',q.request_id,'addon_id',addon_id,'base_booking_id',base_booking.id,
      'service_booking_id',service_booking,'service_order_id',service_order,'service_item_id',service.item_id,
      'line_id',q.request_id::text,'tax_assumed',false,'total',invoice_total,'separate_invoice_created',false));
  return jsonb_build_object('request_id',q.request_id,'invoice_id',i.invoice_id,'addon_id',addon_id,
    'booking_id',service_booking,'order_id',service_order,'service_line_id',q.request_id::text,
    'total',invoice_total,'booking_created',true,'invoice_reused',true,'payment_recorded',false,'replayed',false);
end $$;
revoke all on function public.accept_customer_booking_service_addon(uuid,text) from public,anon,service_role;
grant execute on function public.accept_customer_booking_service_addon(uuid,text) to authenticated;

-- Both invoice guards accept only an append-only customer acceptance created
-- inside the same transaction, invoice and exact new snapshot.
do $$ declare d text; old_fragment text; new_fragment text; patched text; begin
  d:=pg_get_functiondef('private.guard_customer_booking_invoice_terms()'::regprocedure);
  old_fragment:=$old$if old.created_by='customer_booking' and old.reward_snapshot is null then$old$;
  new_fragment:=$new$if current_setting('app.customer_booking_addon_invoice',true)=old.invoice_id
        and exists(select 1 from private.customer_booking_service_addon_acceptances a
          where a.request_id=nullif(current_setting('app.customer_booking_addon_request',true),'')::uuid
            and a.invoice_id=old.invoice_id and a.customer_id=auth.uid() and a.creator_xid=txid_current()
            and a.snapshot=new.current_terms_snapshot)
        and new.total=(new.current_terms_snapshot#>>'{quote,total}')::numeric
        and new.discount is not distinct from old.discount then return new; end if;
      if old.created_by='customer_booking' and old.reward_snapshot is null then$new$;
  if position(old_fragment in d)=0 then raise exception 'Booking invoice financial guard changed; review add-on integration'; end if;
  patched:=replace(d,old_fragment,new_fragment); execute patched;

  d:=pg_get_functiondef('private.guard_customer_booking_invoice_current_terms()'::regprocedure);
  old_fragment:=$old$if current_setting('app.customer_booking_tax_acceptance_invoice',true)=old.invoice_id then$old$;
  new_fragment:=$new$if current_setting('app.customer_booking_addon_invoice',true)=old.invoice_id
    and exists(select 1 from private.customer_booking_service_addon_acceptances a
      where a.request_id=nullif(current_setting('app.customer_booking_addon_request',true),'')::uuid
        and a.invoice_id=old.invoice_id and a.customer_id=auth.uid() and a.creator_xid=txid_current()
        and a.snapshot=new.current_terms_snapshot)
    and new.total=(new.current_terms_snapshot#>>'{quote,total}')::numeric
    and new.discount is not distinct from old.discount then return new; end if;
  if current_setting('app.customer_booking_tax_acceptance_invoice',true)=old.invoice_id then$new$;
  if position(old_fragment in d)=0 then raise exception 'Booking current-terms guard changed; review add-on integration'; end if;
  patched:=replace(d,old_fragment,new_fragment); execute patched;
end $$;

notify pgrst,'reload schema';
commit;
