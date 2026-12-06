begin;

-- Append-only recording of owner-confirmed staff commission payouts.
-- This records a payout that happened elsewhere; it never transfers funds.
create table private.owner_commission_payouts (
  payout_id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique,
  branch_id uuid not null references public.business_branches(branch_id),
  staff_id uuid not null references public.staff_profiles(user_id),
  period_from date not null,
  period_to date not null,
  amount numeric(14,2) not null check (amount > 0 and amount < 'NaN'::numeric),
  method text not null check (method in ('cash','bank_transfer')),
  external_reference text,
  reason text not null check (length(trim(reason)) between 3 and 500),
  request_payload jsonb not null,
  recorded_by uuid not null references auth.users(id),
  recorded_at timestamptz not null default clock_timestamp(),
  check (period_to >= period_from)
);
create index owner_commission_payout_lookup
  on private.owner_commission_payouts(branch_id,staff_id,period_from,period_to);

create table private.owner_commission_payout_audit (
  audit_id bigint generated always as identity primary key,
  payout_id uuid not null references private.owner_commission_payouts(payout_id),
  request_id uuid not null,
  actor_id uuid not null references auth.users(id),
  action text not null check (action='recorded'),
  after_data jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.owner_commission_payouts enable row level security;
alter table private.owner_commission_payout_audit enable row level security;
revoke all on private.owner_commission_payouts, private.owner_commission_payout_audit
  from public,anon,authenticated,service_role;

create function private.owner_commission_payout_context(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); zone_name text; result jsonb; can_record boolean;
begin
  if actor is null or p_branch is null or p_from is null or p_to is null
     or p_to<p_from or p_to-p_from>366
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Commission report access or date range is invalid' using errcode='42501';
  end if;
  select time_zone into zone_name from public.business_branches
   where branch_id=p_branch and is_active;
  if zone_name is null then raise exception 'Active branch required' using errcode='42501'; end if;
  can_record:=private.active_staff_role()='owner';
  select coalesce(jsonb_agg(to_jsonb(q) order by q.full_name),'[]'::jsonb) into result
  from (
    select s.user_id staff_id,s.full_name,
      coalesce(sum(c.amount),0) commission_earned,
      count(distinct coalesce(w.booking_id,e.order_id)) cars_serviced,
      count(distinct e.order_id) completed_services,
      coalesce((select sum(p.amount) from private.owner_commission_payouts p
        where p.branch_id=p_branch and p.staff_id=s.user_id
          and p.period_from=p_from and p.period_to=p_to),0) commission_paid,
      greatest(coalesce(sum(c.amount),0)-coalesce((select sum(p.amount)
        from private.owner_commission_payouts p where p.branch_id=p_branch
          and p.staff_id=s.user_id and p.period_from=p_from and p.period_to=p_to),0),0) commission_remaining,
      can_record can_record_payout,
      'owner_recorded_payout_ledger'::text payment_basis
    from private.cashier_service_earnings e
    join private.cashier_service_commissions c using(order_id,staff_id)
    join public.staff_profiles s on s.user_id=c.staff_id
    left join lateral (
      select min(w.booking_id::text)::uuid booking_id
      from private.cashier_service_worklines w
      where w.order_id=e.order_id and w.branch_id=p_branch
    ) w on true
    where exists(select 1 from private.cashier_service_worklines w
      where w.order_id=e.order_id and w.branch_id=p_branch)
      and e.earned_at>=p_from::timestamp at time zone zone_name
      and e.earned_at<(p_to+1)::timestamp at time zone zone_name
      and s.is_active
    group by s.user_id,s.full_name
  ) q;
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,
    'can_record_payout',can_record,'commissions',coalesce(result,'[]'::jsonb));
end $$;
revoke all on function private.owner_commission_payout_context(uuid,date,date)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_commission_payout_context(uuid,date,date)
  to authenticated;

create function public.get_owner_commission_payout_context(p_branch uuid,p_from date,p_to date)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_commission_payout_context(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_commission_payout_context(uuid,date,date)
  from public,anon;
grant execute on function public.get_owner_commission_payout_context(uuid,date,date)
  to authenticated;

create function private.owner_record_commission_payout(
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
     or p_amount='NaN'::numeric or p_method not in ('cash','bank_transfer')
     or length(trim(coalesce(p_reason,''))) not between 3 and 500
     or length(coalesce(p_reference,''))>160 then
    raise exception 'Valid payout details required' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('commission-payout-request:'||p_request::text,0));
  if private.active_staff_role()<>'owner'
     or not coalesce(private.can_manage_finance_branch(p_branch,true),false) then
    raise exception 'Owner commission payout permission required' using errcode='42501';
  end if;
  payload:=jsonb_build_object('branch_id',p_branch,'staff_id',p_staff,
    'period_from',p_from,'period_to',p_to,'amount',p_amount,
    'method',p_method,'external_reference',nullif(trim(p_reference),''),'reason',trim(p_reason));

  select * into prior from private.owner_commission_payouts where request_id=p_request;
  if found then
    if prior.recorded_by<>actor or prior.request_payload<>payload then
      raise exception 'Payout request id was already used with different details' using errcode='23505';
    end if;
    return jsonb_build_object('status','recorded','payout_id',prior.payout_id,
      'amount',prior.amount,'idempotent_replay',true);
  end if;

  -- Serialize this employee's payout validation; partial payouts for the same
  -- exact window are allowed, while overlapping windows are rejected.
  perform pg_advisory_xact_lock(hashtextextended(p_branch::text||':'||p_staff::text,0));
  -- Recheck after acquiring the employee lock so identical concurrent retries
  -- return the already committed result instead of surfacing a unique error.
  select * into prior from private.owner_commission_payouts where request_id=p_request;
  if found then
    if prior.recorded_by<>actor or prior.request_payload<>payload then
      raise exception 'Payout request id was already used with different details' using errcode='23505';
    end if;
    return jsonb_build_object('status','recorded','payout_id',prior.payout_id,
      'amount',prior.amount,'idempotent_replay',true);
  end if;
  select time_zone into zone_name from public.business_branches
   where branch_id=p_branch and is_active;
  if zone_name is null or not exists(select 1 from public.staff_profiles s
      join public.staff_branch_access a on a.user_id=s.user_id
      where s.user_id=p_staff and s.is_active and a.branch_id=p_branch) then
    raise exception 'Active branch employee required' using errcode='22023';
  end if;
  select exists(select 1 from private.owner_commission_payouts p
    where p.branch_id=p_branch and p.staff_id=p_staff
      and daterange(p.period_from,p.period_to,'[]') && daterange(p_from,p_to,'[]')
      and (p.period_from<>p_from or p.period_to<>p_to)) into overlapping;
  if overlapping then
    raise exception 'Commission payout periods may not overlap' using errcode='22023';
  end if;
  select coalesce(sum(c.amount),0) into earned
    from private.cashier_service_earnings e
    join private.cashier_service_commissions c using(order_id,staff_id)
    join public.staff_profiles s on s.user_id=c.staff_id
   where exists(select 1 from private.cashier_service_worklines w
     where w.order_id=e.order_id and w.branch_id=p_branch)
     and c.staff_id=p_staff and s.is_active
     and e.earned_at>=p_from::timestamp at time zone zone_name
     and e.earned_at<(p_to+1)::timestamp at time zone zone_name;
  select coalesce(sum(amount),0) into already_paid
    from private.owner_commission_payouts
   where branch_id=p_branch and staff_id=p_staff
     and period_from=p_from and period_to=p_to;
  if earned<=0 or p_amount>earned-already_paid then
    raise exception 'Payout exceeds verified remaining commission' using errcode='22023';
  end if;
  insert into private.owner_commission_payouts(request_id,branch_id,staff_id,
    period_from,period_to,amount,method,external_reference,reason,request_payload,recorded_by)
  values(p_request,p_branch,p_staff,p_from,p_to,p_amount,p_method,
    nullif(trim(p_reference),''),trim(p_reason),payload,actor)
  returning * into created;
  insert into private.owner_commission_payout_audit(payout_id,request_id,actor_id,action,after_data)
  values(created.payout_id,p_request,actor,'recorded',jsonb_build_object(
    'branch_id',p_branch,'staff_id',p_staff,'period_from',p_from,'period_to',p_to,
    'amount',p_amount,'method',p_method,'external_reference',nullif(trim(p_reference),''),
    'reason',trim(p_reason)));
  result:=jsonb_build_object('status','recorded','payout_id',created.payout_id,
    'amount',created.amount,'idempotent_replay',false);
  return result;
end $$;
revoke all on function private.owner_record_commission_payout(uuid,uuid,uuid,date,date,numeric,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_record_commission_payout(uuid,uuid,uuid,date,date,numeric,text,text,text)
  to authenticated;
create function public.record_owner_commission_payout(
  p_request uuid,p_branch uuid,p_staff uuid,p_from date,p_to date,p_amount numeric,
  p_method text,p_reference text,p_reason text
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.owner_record_commission_payout(p_request,p_branch,p_staff,p_from,p_to,
    p_amount,p_method,p_reference,p_reason)
$$;
revoke all on function public.record_owner_commission_payout(uuid,uuid,uuid,date,date,numeric,text,text,text)
  from public,anon;
grant execute on function public.record_owner_commission_payout(uuid,uuid,uuid,date,date,numeric,text,text,text)
  to authenticated;

commit;
