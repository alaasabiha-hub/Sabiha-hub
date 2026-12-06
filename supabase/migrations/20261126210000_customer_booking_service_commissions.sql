begin;

-- Original app bookings have a canonical business order/invoice but no
-- cashier_service_worklines row. Allow the shared commission ledger to retain
-- that original order identity while preserving cashier workline rows.
do $$
declare fk_name text; fk_count integer;
begin
  select count(*),min(c.conname) into fk_count,fk_name
    from pg_catalog.pg_constraint c
   where c.conrelid='private.cashier_service_commissions'::regclass
     and c.confrelid='private.cashier_service_worklines'::regclass
     and c.contype='f';
  if fk_count<>1 then
    raise exception 'Expected one cashier commission workline FK; review before enabling booking commissions';
  end if;
  execute format('alter table private.cashier_service_commissions drop constraint %I',fk_name);
  alter table private.cashier_service_commissions
    add constraint cashier_service_commissions_order_id_business_order_fkey
    foreign key(order_id) references public.business_orders(order_id);
end $$;

create function private.cashier_commission_source_branch(p_order uuid)
returns uuid language sql stable security definer set search_path=pg_catalog as $$
  select coalesce(
    (select w.branch_id from private.cashier_service_worklines w where w.order_id=p_order),
    (select o.branch_id from public.business_orders o
      join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
      join public.business_invoices i on i.order_id=o.order_id and i.branch_id=o.branch_id
        and i.invoice_id='BOOKING-'||b.id::text
      where o.order_id=p_order and o.order_type='service'
        and o.created_by='customer_booking' and i.created_by='customer_booking'
        and (select count(*) from public.business_orders x
          where x.booking_id=b.id and x.order_type='service')=1
        and (select count(*) from public.business_invoices x
          where x.order_id=o.order_id and x.status<>'void')=1)
  )
$$;
revoke all on function private.cashier_commission_source_branch(uuid)
  from public,anon,authenticated,service_role;

create table private.customer_booking_commission_holds (
  order_id uuid primary key references public.business_orders(order_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  branch_id uuid not null references public.business_branches(branch_id),
  reason text not null check(reason='reviewed_tax_basis_required'),
  created_at timestamptz not null default clock_timestamp()
);
alter table private.customer_booking_commission_holds enable row level security;
revoke all on private.customer_booking_commission_holds from public,anon,authenticated,service_role;
create trigger immutable_customer_booking_commission_hold
  before update or delete on private.customer_booking_commission_holds
  for each row execute function private.guard_booking_tax_witness_immutable();

-- The earlier material-cost trigger intentionally requires POS worklines.
-- Original app bookings have their own canonical completion consumer, so the
-- shared earnings ledger must not make that established path fail.
do $$
declare definition text; old_fragment text; new_fragment text;
begin
  definition:=pg_get_functiondef('private.consume_service_material_recipe()'::regprocedure);
  old_fragment:=$old$if not found then raise exception 'Frozen service line required for material costing' using errcode='55000'; end if;$old$;
  new_fragment:=$new$if not found then
    if exists(select 1 from public.business_orders o where o.order_id=new.order_id
      and o.created_by='customer_booking' and o.booking_id is not null) then return new; end if;
    raise exception 'Frozen service line required for material costing' using errcode='55000';
  end if;$new$;
  if position(old_fragment in definition)=0 then
    raise exception 'Material-cost earnings trigger changed; review before adapting original booking commissions';
  end if;
  execute replace(definition,old_fragment,new_fragment);
end $$;

-- Keep the existing cashier validation while adding a separate proof path for
-- the unique original app-booking order. Commission base is the immutable
-- invoice-creation price, before any discount; no tax rate is inferred here.
create or replace function private.validate_service_policy_commission()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare w private.cashier_service_worklines; o public.business_orders; b public.bookings;
  invoice_row public.business_invoices; base numeric; crew uuid[]; e private.hr_employment;
  expected jsonb; allocation numeric; profile public.staff_profiles;
begin
  select * into w from private.cashier_service_worklines where order_id=new.order_id;
  if found then
    select assigned_staff_ids into crew from public.business_orders where order_id=new.order_id;
    perform pg_advisory_xact_lock(hashtextextended('owner-service-commission:'||w.branch_id||':'||w.item_id,0));
    expected:=private.calculate_service_commission(w.branch_id,w.item_id,w.base_before_discount_exact,crew);
    if expected->>'configured'='true' then
      if new.service_policy_snapshot is distinct from expected
         or new.base_before_discount_exact<>w.base_before_discount_exact
         or new.assigned_count<>cardinality(crew) or not(new.staff_id=any(crew))
         or new.amount is distinct from (select (x->>'amount')::numeric from jsonb_array_elements(expected->'allocations') x where (x->>'staff_id')::uuid=new.staff_id)
         or not exists(select 1 from private.service_work_ledger x where x.order_id=new.order_id
           and x.actor_id=auth.uid() and x.command_id is not null and x.creator_xid=txid_current()
           and x.next_status='in_progress') then
        raise exception 'Canonical future service policy allocation and actual start required' using errcode='55000';
      end if;
    elsif new.service_policy_snapshot is not null then
      raise exception 'Unconfigured service cannot forge commission policy' using errcode='55000';
    end if;
    return new;
  end if;

  select * into o from public.business_orders where order_id=new.order_id;
  if not found or o.order_type<>'service' or o.created_by<>'customer_booking'
     or o.booking_id is null then
    raise exception 'Canonical cashier workline or original customer booking required' using errcode='55000';
  end if;
  select * into b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  select * into invoice_row from public.business_invoices where order_id=o.order_id
    and branch_id=o.branch_id and invoice_id='BOOKING-'||o.booking_id::text
    and created_by='customer_booking' and status='active';
  if not found then
    raise exception 'Unique original booking invoice required' using errcode='55000';
  end if;
  if (select count(*) from public.business_orders x
        where x.booking_id=b.id and x.order_type='service')<>1
     or (select count(*) from public.business_invoices x
        where x.order_id=o.order_id and x.status<>'void')<>1 then
    raise exception 'Ambiguous original booking invoice is not commissionable' using errcode='55000';
  end if;
  crew:=o.assigned_staff_ids;
  if crew is null or cardinality(crew)=0 or array_position(crew,null)is not null
     or (select count(distinct x) from unnest(crew) x)<>cardinality(crew)
     or crew is distinct from b.assigned_staff_ids
     or not(new.staff_id=any(crew)) then
    raise exception 'Exact original-booking service crew required' using errcode='55000';
  end if;
  base:=coalesce((invoice_row.tax_terms_snapshot#>>'{quote,subtotal_before_discount_exact}')::numeric,0);
  if (select count(*) from jsonb_array_elements(coalesce(invoice_row.tax_terms_snapshot->'lines','[]'::jsonb)))<>1
     or not exists(select 1 from jsonb_array_elements(coalesce(invoice_row.tax_terms_snapshot->'lines','[]'::jsonb)) x
       where x->>'item_type'='service' and x->>'item_id'=b.catalog_item_id::text
         and (x->>'quantity')::numeric=1 and x->'classification' is not null
         and x->'classification'<>'null'::jsonb)
     or base<=0 or new.base_before_discount_exact<>base
     or new.assigned_count<>cardinality(crew)
     or not exists(select 1 from private.service_work_ledger x where x.order_id=o.order_id
       and x.actor_id=auth.uid() and x.command_id is not null and x.creator_xid=txid_current()
       and x.next_status='in_progress') then
    raise exception 'Frozen original price and authorized actual service start required' using errcode='55000';
  end if;
  select * into profile from public.staff_profiles where user_id=new.staff_id and is_active
    and (role='owner' or exists(select 1 from public.staff_branch_access x
      where x.user_id=new.staff_id and x.branch_id=o.branch_id));
  select * into e from private.hr_employment where staff_id=new.staff_id and currency='EGP'
    and starts_on<=current_date and (ends_on is null or ends_on>=current_date);
  if profile.user_id is null or e.staff_id is null or new.employment_snapshot is distinct from to_jsonb(e)
     or new.staff_name is distinct from profile.full_name then
    raise exception 'Active branch employee with current EGP employment required' using errcode='55000';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('owner-service-commission:'||o.branch_id||':'||b.catalog_item_id,0));
  expected:=private.calculate_service_commission(o.branch_id,b.catalog_item_id,base,crew);
  if expected->>'configured'='true' then
    select (x->>'amount')::numeric into allocation from jsonb_array_elements(expected->'allocations') x
      where (x->>'staff_id')::uuid=new.staff_id;
    if new.service_policy_snapshot is distinct from expected or new.amount is distinct from allocation
       or new.rate_percent<>0 then
      raise exception 'Owner-reviewed original-booking commission policy required' using errcode='55000';
    end if;
  elsif new.service_policy_snapshot is not null or new.rate_percent is distinct from e.commission_percent
     or new.amount is distinct from round(base*e.commission_percent/100/cardinality(crew),2) then
    raise exception 'Frozen employee commission must use the original pre-discount service base' using errcode='55000';
  end if;
  return new;
end $$;
revoke all on function private.validate_service_policy_commission()
  from public,anon,authenticated,service_role;

create function private.customer_booking_commission_after_service_status()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare b public.bookings; inv public.business_invoices; event_id uuid;
  crew uuid[]; worker uuid; e private.hr_employment; staff_name text;
  base numeric; line_count integer; reviewed boolean; policy jsonb; allocated numeric;
begin
  if old.status is not distinct from new.status or new.order_type<>'service'
     or new.created_by<>'customer_booking' or new.booking_id is null then return new; end if;
  if new.status not in('in_progress','completed') then return new; end if;
  select * into b from public.bookings where id=new.booking_id and branch_id=new.branch_id;
  if not found or (select count(*) from public.business_orders x
      where x.booking_id=b.id and x.order_type='service')<>1 then
    raise exception 'Unambiguous original customer booking required' using errcode='55000';
  end if;
  select * into inv from public.business_invoices where order_id=new.order_id
    and branch_id=new.branch_id and invoice_id='BOOKING-'||b.id::text
    and created_by='customer_booking' and status='active';
  if not found or (select count(*) from public.business_invoices x
      where x.order_id=new.order_id and x.status<>'void')<>1 then
    raise exception 'Canonical original booking invoice required for commission' using errcode='55000';
  end if;
  select ledger_row.event_id into event_id from private.service_work_ledger ledger_row
   where ledger_row.target_kind='order' and ledger_row.order_id=new.order_id and ledger_row.actor_id=auth.uid()
     and ledger_row.creator_xid=txid_current() and ledger_row.next_status=new.status
   order by ledger_row.created_at desc limit 1;
  if event_id is null then
    raise exception 'Current authorized service work event required for commission' using errcode='42501';
  end if;
  if new.status='in_progress' then
    crew:=new.assigned_staff_ids;
    if crew is null or cardinality(crew)=0 or array_position(crew,null)is not null
       or (select count(distinct x) from unnest(crew) x)<>cardinality(crew)
       or crew is distinct from b.assigned_staff_ids then
      raise exception 'Assigned original-booking crew must be current and unique' using errcode='55000';
    end if;
    select count(*)::integer,coalesce((inv.tax_terms_snapshot#>>'{quote,subtotal_before_discount_exact}')::numeric,0),
      coalesce(bool_and(x->>'item_type'='service' and x->>'item_id'=b.catalog_item_id::text
        and (x->>'quantity')::numeric=1 and x->'classification' is not null
        and x->'classification'<>'null'::jsonb),false)
      into line_count,base,reviewed
      from jsonb_array_elements(coalesce(inv.tax_terms_snapshot->'lines','[]'::jsonb)) x;
    if line_count=0 or not reviewed or base<=0 then
      -- Do not infer the employee's pre-tax basis from unresolved tax terms.
      -- Keep service usable but prevent a guessed amount becoming payable.
      insert into private.customer_booking_commission_holds(order_id,invoice_id,branch_id,reason)
      values(new.order_id,inv.invoice_id,new.branch_id,'reviewed_tax_basis_required')
      on conflict(order_id) do nothing;
      return new;
    end if;
    policy:=private.calculate_service_commission(new.branch_id,b.catalog_item_id,base,crew);
    for worker in select x from unnest(crew) x order by x loop
      perform pg_advisory_xact_lock(hashtextextended('hr:'||worker,0));
      select * into e from private.hr_employment where staff_id=worker and currency='EGP'
        and starts_on<=current_date and (ends_on is null or ends_on>=current_date) for share;
      select full_name into staff_name from public.staff_profiles where user_id=worker and is_active
        and (role='owner' or exists(select 1 from public.staff_branch_access a
          where a.user_id=worker and a.branch_id=new.branch_id));
      if e.staff_id is null or staff_name is null then
        raise exception 'Active branch employee with EGP employment required for commission' using errcode='55000';
      end if;
      if policy->>'configured'='true' then
        select (x->>'amount')::numeric into allocated from jsonb_array_elements(policy->'allocations') x
          where (x->>'staff_id')::uuid=worker;
        insert into private.cashier_service_commissions(order_id,staff_id,staff_name,
          base_before_discount_exact,rate_percent,assigned_count,amount,employment_snapshot,service_policy_snapshot)
        values(new.order_id,worker,staff_name,base,0,cardinality(crew),allocated,to_jsonb(e),policy);
      else
        insert into private.cashier_service_commissions(order_id,staff_id,staff_name,
          base_before_discount_exact,rate_percent,assigned_count,amount,employment_snapshot)
        values(new.order_id,worker,staff_name,base,e.commission_percent,cardinality(crew),
          round(base*e.commission_percent/100/cardinality(crew),2),to_jsonb(e));
      end if;
    end loop;
    return new;
  end if;
  if new.status='completed' then
    if exists(select 1 from private.customer_booking_commission_holds h where h.order_id=new.order_id)
       and not exists(select 1 from private.cashier_service_commissions c where c.order_id=new.order_id) then
      return new;
    end if;
    if (select count(*) from private.cashier_service_commissions c where c.order_id=new.order_id)
         <>cardinality(new.assigned_staff_ids)
       or exists(select 1 from private.cashier_service_commissions c where c.order_id=new.order_id
         and not(c.staff_id=any(new.assigned_staff_ids))) then
      raise exception 'Exact performed crew must have a frozen commission before completion' using errcode='55000';
    end if;
    for worker in select c.staff_id from private.cashier_service_commissions c
      where c.order_id=new.order_id order by c.staff_id loop
      perform pg_advisory_xact_lock(hashtextextended('hr:'||worker,0));
      insert into private.cashier_service_earnings(order_id,staff_id,work_event)
        values(new.order_id,worker,event_id);
    end loop;
  end if;
  return new;
end $$;
revoke all on function private.customer_booking_commission_after_service_status()
  from public,anon,authenticated,service_role;
create trigger customer_booking_commission_after_service_status
  after update of status on public.business_orders
  for each row execute function private.customer_booking_commission_after_service_status();

-- Shared branch lookup makes the existing owner payout ledger include both
-- POS-issued booking worklines and customer-originated original booking orders.
create or replace function private.owner_commission_payout_context(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); zone_name text; result jsonb; can_record boolean;
begin
  if actor is null or p_branch is null or p_from is null or p_to is null
     or p_to<p_from or p_to-p_from>366
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Commission report access or date range is invalid' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  can_record:=private.active_staff_role()='owner';
  select coalesce(jsonb_agg(to_jsonb(q) order by q.full_name),'[]'::jsonb) into result from (
    select s.user_id staff_id,s.full_name,coalesce(sum(c.amount),0) commission_earned,
      count(distinct coalesce(w.booking_id,o.booking_id)) cars_serviced,
      count(distinct e.order_id) completed_services,
      coalesce((select sum(p.amount) from private.owner_commission_payouts p where p.branch_id=p_branch
        and p.staff_id=s.user_id and p.period_from=p_from and p.period_to=p_to),0) commission_paid,
      greatest(coalesce(sum(c.amount),0)-coalesce((select sum(p.amount) from private.owner_commission_payouts p
        where p.branch_id=p_branch and p.staff_id=s.user_id and p.period_from=p_from and p.period_to=p_to),0),0) commission_remaining,
      can_record can_record_payout,'owner_recorded_payout_ledger'::text payment_basis
    from private.cashier_service_earnings e
    join private.cashier_service_commissions c using(order_id,staff_id)
    join public.staff_profiles s on s.user_id=c.staff_id
    left join public.business_orders o on o.order_id=e.order_id
    left join lateral (select min(x.booking_id::text)::uuid booking_id
      from private.cashier_service_worklines x where x.order_id=e.order_id and x.branch_id=p_branch) w on true
    where private.cashier_commission_source_branch(e.order_id)=p_branch
      and e.earned_at>=p_from::timestamp at time zone zone_name
      and e.earned_at<(p_to+1)::timestamp at time zone zone_name and s.is_active
    group by s.user_id,s.full_name
  ) q;
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,
    'can_record_payout',can_record,'commissions',coalesce(result,'[]'::jsonb),
    'commission_review_holds',coalesce((select jsonb_agg(jsonb_build_object(
      'order_id',h.order_id,'invoice_id',h.invoice_id,'reason',h.reason,'created_at',h.created_at)
      order by h.created_at) from private.customer_booking_commission_holds h
      where h.branch_id=p_branch and h.created_at>=p_from::timestamp at time zone zone_name
        and h.created_at<(p_to+1)::timestamp at time zone zone_name),'[]'::jsonb));
end $$;

create or replace function private.owner_record_commission_payout(
  p_request uuid,p_branch uuid,p_staff uuid,p_from date,p_to date,p_amount numeric,
  p_method text,p_reference text,p_reason text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); zone_name text; earned numeric; already_paid numeric;
  payload jsonb; prior private.owner_commission_payouts%rowtype; created private.owner_commission_payouts%rowtype;
  overlapping boolean; result jsonb;
begin
  if actor is null or p_request is null or p_branch is null or p_staff is null
     or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366
     or p_amount is null or p_amount<=0 or p_amount>999999999999
     or p_amount='NaN'::numeric or p_method not in('cash','bank_transfer')
     or length(trim(coalesce(p_reason,''))) not between 3 and 500 or length(coalesce(p_reference,''))>160 then
    raise exception 'Valid payout details required' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('commission-payout-request:'||p_request::text,0));
  if private.active_staff_role()<>'owner' or not coalesce(private.can_manage_finance_branch(p_branch,true),false) then
    raise exception 'Owner commission payout permission required' using errcode='42501';
  end if;
  payload:=jsonb_build_object('branch_id',p_branch,'staff_id',p_staff,'period_from',p_from,'period_to',p_to,
    'amount',p_amount,'method',p_method,'external_reference',nullif(trim(p_reference),''),'reason',trim(p_reason));
  select * into prior from private.owner_commission_payouts where request_id=p_request;
  if found then
    if prior.recorded_by<>actor or prior.request_payload<>payload then raise exception 'Payout request id was already used with different details' using errcode='23505'; end if;
    return jsonb_build_object('status','recorded','payout_id',prior.payout_id,'amount',prior.amount,'idempotent_replay',true);
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_branch::text||':'||p_staff::text,0));
  select * into prior from private.owner_commission_payouts where request_id=p_request;
  if found then
    if prior.recorded_by<>actor or prior.request_payload<>payload then raise exception 'Payout request id was already used with different details' using errcode='23505'; end if;
    return jsonb_build_object('status','recorded','payout_id',prior.payout_id,'amount',prior.amount,'idempotent_replay',true);
  end if;
  select time_zone into zone_name from public.business_branches where branch_id=p_branch and is_active;
  if zone_name is null or not exists(select 1 from public.staff_profiles s join public.staff_branch_access a on a.user_id=s.user_id
      where s.user_id=p_staff and s.is_active and a.branch_id=p_branch) then
    raise exception 'Active branch employee required' using errcode='22023';
  end if;
  select exists(select 1 from private.owner_commission_payouts p where p.branch_id=p_branch and p.staff_id=p_staff
      and daterange(p.period_from,p.period_to,'[]')&&daterange(p_from,p_to,'[]')
      and (p.period_from<>p_from or p.period_to<>p_to)) into overlapping;
  if overlapping then raise exception 'Commission payout periods may not overlap' using errcode='22023'; end if;
  select coalesce(sum(c.amount),0) into earned
    from private.cashier_service_earnings e join private.cashier_service_commissions c using(order_id,staff_id)
    join public.staff_profiles s on s.user_id=c.staff_id
   where private.cashier_commission_source_branch(e.order_id)=p_branch and c.staff_id=p_staff and s.is_active
     and e.earned_at>=p_from::timestamp at time zone zone_name and e.earned_at<(p_to+1)::timestamp at time zone zone_name;
  select coalesce(sum(amount),0) into already_paid from private.owner_commission_payouts
    where branch_id=p_branch and staff_id=p_staff and period_from=p_from and period_to=p_to;
  if earned<=0 or p_amount>earned-already_paid then raise exception 'Payout exceeds verified remaining commission' using errcode='22023'; end if;
  insert into private.owner_commission_payouts(request_id,branch_id,staff_id,period_from,period_to,amount,
    method,external_reference,reason,request_payload,recorded_by)
  values(p_request,p_branch,p_staff,p_from,p_to,p_amount,p_method,nullif(trim(p_reference),''),trim(p_reason),payload,actor)
  returning * into created;
  insert into private.owner_commission_payout_audit(payout_id,request_id,actor_id,action,after_data)
  values(created.payout_id,p_request,actor,'recorded',jsonb_build_object('branch_id',p_branch,'staff_id',p_staff,
    'period_from',p_from,'period_to',p_to,'amount',p_amount,'method',p_method,
    'external_reference',nullif(trim(p_reference),''),'reason',trim(p_reason)));
  return jsonb_build_object('status','recorded','payout_id',created.payout_id,'amount',created.amount,'idempotent_replay',false);
end $$;

-- Employee activity uses the same earned ledger but resolves the original
-- booking invoice/order when no cashier workline exists.
create or replace function private.hr_completed_service_activity(
  p_from timestamptz,p_to timestamptz,p_staff uuid default null
) returns jsonb language plpgsql security definer set search_path=pg_catalog set timezone='UTC' as $$
declare actor uuid:=auth.uid(); actor_role text:=private.active_staff_role(); target uuid;
begin
  if actor is null or actor_role is null then raise exception 'Active staff access required' using errcode='42501'; end if;
  target:=coalesce(p_staff,actor);
  if actor_role<>'owner' and target<>actor then raise exception 'Own HR records only' using errcode='42501'; end if;
  if p_from is null or p_to is null or p_to<=p_from or p_to-p_from>interval '366 days' then
    raise exception 'A valid period up to 366 days is required' using errcode='22023'; end if;
  if not exists(select 1 from public.staff_profiles s where s.user_id=target and s.is_active) then
    raise exception 'Active staff required' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('order_id',x.order_id,'completed_at',x.completed_at,
      'invoice_id',x.invoice_id,'booking_id',x.booking_id,'plate_number',x.plate_number,
      'vehicle_type',x.vehicle_type,'service_name',x.service_name,
      'commission_base_before_discount',x.commission_base_before_discount,'commission',x.commission,
      'assigned_count',x.assigned_count,'branch_id',x.branch_id) order by x.completed_at desc,x.order_id)
    from (
      select e.order_id,min(e.earned_at) completed_at,coalesce(max(w.invoice_id),max(i.invoice_id)) invoice_id,
        coalesce(max(w.booking_id::text)::uuid,max(o.booking_id::text)::uuid) booking_id,
        max(o.plate_number) plate_number,max(coalesce(o.vehicle_type,b.vehicle_type,'')) vehicle_type,
        max(coalesce(ci.name,o.service_name,b.service_name,'')) service_name,
        max(c.base_before_discount_exact) commission_base_before_discount,max(c.amount) commission,
        max(c.assigned_count) assigned_count,coalesce(min(w.branch_id::text)::uuid,min(o.branch_id::text)::uuid) branch_id
      from private.cashier_service_earnings e join private.cashier_service_commissions c using(order_id,staff_id)
      join public.business_orders o on o.order_id=e.order_id
      left join private.cashier_service_worklines w on w.order_id=e.order_id
      left join public.bookings b on b.id=coalesce(w.booking_id,o.booking_id)
      left join public.business_invoices i on i.order_id=o.order_id
        and i.invoice_id=coalesce(w.invoice_id,'BOOKING-'||o.booking_id::text)
      left join public.business_catalog_items ci on ci.item_id=coalesce(w.item_id,b.catalog_item_id)
      where e.staff_id=target and private.can_access_branch(coalesce(w.branch_id,o.branch_id))
        and e.earned_at>=p_from and e.earned_at<p_to
        and private.cashier_commission_source_branch(e.order_id) is not null
      group by e.order_id
    ) x),'[]'::jsonb);
end $$;

create or replace function private.cashier_payroll_commission_lines(
  p_staff uuid,p_from timestamptz,p_to timestamptz
) returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select coalesce((select jsonb_agg(jsonb_build_object(
    'invoice_id',coalesce(w.invoice_id,i.invoice_id),'order_id',c.order_id,
    'branch_id',coalesce(w.branch_id,o.branch_id),'before_discount',c.base_before_discount_exact,
    'tax_excluded',true,'rate_percent',case when c.service_policy_snapshot is null then c.rate_percent end,
    'service_policy_version',c.service_policy_snapshot->'version',
    'allocation_share_percent',(select x->'share_percent' from jsonb_array_elements(c.service_policy_snapshot->'allocations') x
      where (x->>'staff_id')::uuid=c.staff_id),'assigned_count',c.assigned_count,
    'commission',c.amount,'earned_at',x.earned_at,
    'model',case when c.service_policy_snapshot is not null then 'owner_service_policy'
      when o.created_by='customer_booking' then 'original_booking_pre_discount'
      else 'cashier_frozen_lines' end) order by x.earned_at,c.order_id)
    from private.cashier_service_earnings x
    join private.cashier_service_commissions c using(order_id,staff_id)
    join public.business_orders o on o.order_id=x.order_id
    left join private.cashier_service_worklines w on w.order_id=x.order_id
    left join public.business_invoices i on i.order_id=o.order_id
      and i.invoice_id=coalesce(w.invoice_id,'BOOKING-'||o.booking_id::text)
    where c.staff_id=p_staff and x.earned_at>=p_from and x.earned_at<p_to
      and private.cashier_commission_source_branch(x.order_id) is not null),'[]'::jsonb)
$$;

-- Legacy invoice-total payroll commissions must not also count app-booking
-- orders. Their safe frozen commission, when available, is now in the shared
-- completed-work ledger; unresolved tax basis remains explicitly held.
do $$
declare definition text; old_fragment text; new_fragment text;
begin
  definition:=pg_get_functiondef('private.hr_execute(text,jsonb)'::regprocedure);
  old_fragment:=$old$and o.order_type='service' and o.status in ('completed','delivered')$old$;
  new_fragment:=$new$and o.order_type='service' and o.created_by<>'customer_booking'
      and o.status in ('completed','delivered')$new$;
  if length(definition)-length(replace(definition,old_fragment,''))<>length(old_fragment) then
    raise exception 'HR legacy commission predicate changed; review before preventing app-booking double count';
  end if;
  execute replace(definition,old_fragment,new_fragment);
end $$;

revoke all on function private.owner_commission_payout_context(uuid,date,date)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_commission_payout_context(uuid,date,date) to authenticated;
revoke all on function private.owner_record_commission_payout(uuid,uuid,uuid,date,date,numeric,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_record_commission_payout(uuid,uuid,uuid,date,date,numeric,text,text,text)
  to authenticated;
revoke all on function private.hr_completed_service_activity(timestamptz,timestamptz,uuid)
  from public,anon,authenticated,service_role;
grant execute on function private.hr_completed_service_activity(timestamptz,timestamptz,uuid)
  to authenticated;
revoke all on function private.cashier_payroll_commission_lines(uuid,timestamptz,timestamptz)
  from public,anon,authenticated,service_role;

notify pgrst,'reload schema';
commit;
