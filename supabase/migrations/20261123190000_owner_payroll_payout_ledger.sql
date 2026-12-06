begin;

-- Append-only ledger for owner-confirmed payouts against immutable payroll
-- snapshots. This records a payment made outside the application; it does not
-- initiate cash or bank transfers.
create table private.owner_payroll_payouts (
  payout_id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique,
  payroll_id uuid not null references private.hr_payroll(id),
  branch_id uuid not null references public.business_branches(branch_id),
  staff_id uuid not null references public.staff_profiles(user_id),
  amount numeric(14,2) not null check (amount>0 and amount<'NaN'::numeric),
  method text not null check (method in ('cash','bank_transfer')),
  external_reference text,
  reason text not null check (length(trim(reason)) between 3 and 500),
  request_payload jsonb not null,
  recorded_by uuid not null references auth.users(id),
  recorded_at timestamptz not null default clock_timestamp(),
  unique(payout_id,payroll_id)
);
create index owner_payroll_payout_payroll_idx
  on private.owner_payroll_payouts(payroll_id,branch_id,recorded_at);

create table private.owner_payroll_payout_audit (
  audit_id bigint generated always as identity primary key,
  payout_id uuid not null references private.owner_payroll_payouts(payout_id),
  request_id uuid not null,
  actor_id uuid not null references auth.users(id),
  action text not null check(action='recorded'),
  after_data jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.owner_payroll_payouts enable row level security;
alter table private.owner_payroll_payout_audit enable row level security;
revoke all on private.owner_payroll_payouts,private.owner_payroll_payout_audit
  from public,anon,authenticated,service_role;
create trigger immutable_owner_payroll_payout
  before update or delete on private.owner_payroll_payouts
  for each row execute function private.hr_immutable();
create trigger immutable_owner_payroll_payout_audit
  before update or delete on private.owner_payroll_payout_audit
  for each row execute function private.hr_immutable();

create function private.owner_payroll_payout_context(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); payroll_rows jsonb; row_count integer;
  approved_total numeric; paid_total numeric; paid_branch numeric;
  remaining_total numeric; can_record boolean;
begin
  if actor is null or p_branch is null or p_from is null or p_to is null
     or p_to<p_from or p_to-p_from>366
     or private.active_staff_role()<>'owner'
     or not coalesce(private.can_manage_finance_branch(p_branch,false),false) then
    raise exception 'Owner payroll payout report access or date range is invalid' using errcode='42501';
  end if;
  can_record:=coalesce(private.can_manage_finance_branch(p_branch,true),false);
  select count(*),coalesce(sum(q.approved_net),0),coalesce(sum(q.paid_total),0),
      coalesce(sum(q.paid_in_branch),0),coalesce(sum(q.remaining),0),
      coalesce(jsonb_agg(to_jsonb(q) order by q.full_name,q.from_date),'[]'::jsonb)
    into row_count,approved_total,paid_total,paid_branch,remaining_total,payroll_rows
  from (
    select p.id payroll_id,p.staff_id,s.full_name,p.from_date,p.to_date,
      coalesce((p.snapshot->>'net')::numeric,0) approved_net,
      coalesce((select sum(x.amount) from private.owner_payroll_payouts x
        where x.payroll_id=p.id),0) paid_total,
      coalesce((select sum(x.amount) from private.owner_payroll_payouts x
        where x.payroll_id=p.id and x.branch_id=p_branch),0) paid_in_branch,
      greatest(coalesce((p.snapshot->>'net')::numeric,0)-coalesce((select sum(x.amount)
        from private.owner_payroll_payouts x where x.payroll_id=p.id),0),0) remaining,
      can_record can_record_payout,
      case when p.snapshot ? 'net' then 'approved_snapshot' else 'invalid_snapshot' end::text payout_basis
    from private.hr_payroll p
    join public.staff_profiles s on s.user_id=p.staff_id and s.is_active
    join public.staff_branch_access a on a.user_id=s.user_id and a.branch_id=p_branch
    where p.from_date>=p_from and p.to_date<=p_to
  ) q;
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,
    'snapshot_count',row_count,'approved_net',approved_total,
    'paid_total',paid_total,'paid_in_branch',paid_branch,
    'remaining_total',remaining_total,'payouts',payroll_rows,
    'can_record_payout',can_record,
    'payout_status',case when row_count=0 then 'no_approved_payroll'
      when remaining_total=0 then 'paid'
      when paid_total>0 then 'partially_paid' else 'unpaid' end,
    'payment_basis','owner-confirmed external payment; append-only ledger');
end $$;
revoke all on function private.owner_payroll_payout_context(uuid,date,date)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_payroll_payout_context(uuid,date,date)
  to authenticated;
create function public.get_owner_payroll_payout_context(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_payroll_payout_context(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_payroll_payout_context(uuid,date,date)
  from public,anon;
grant execute on function public.get_owner_payroll_payout_context(uuid,date,date)
  to authenticated;

create function private.owner_record_payroll_payout(
  p_request uuid,p_payroll uuid,p_branch uuid,p_amount numeric,
  p_method text,p_reference text,p_reason text
) returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); snapshot_row private.hr_payroll%rowtype;
  prior private.owner_payroll_payouts%rowtype; created private.owner_payroll_payouts%rowtype;
  approved_net numeric; already_paid numeric; payload jsonb;
begin
  if actor is null or p_request is null or p_payroll is null or p_branch is null
     or p_amount is null or p_amount<=0 or p_amount>999999999999
     or p_amount='NaN'::numeric or p_method not in ('cash','bank_transfer')
     or length(trim(coalesce(p_reason,''))) not between 3 and 500
     or length(coalesce(p_reference,''))>160 then
    raise exception 'Valid payroll payout details required' using errcode='22023';
  end if;
  if private.active_staff_role()<>'owner'
     or not coalesce(private.can_manage_finance_branch(p_branch,true),false) then
    raise exception 'Owner payroll payout permission required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('payroll-payout-request:'||p_request::text,0));
  payload:=jsonb_build_object('payroll_id',p_payroll,'branch_id',p_branch,
    'amount',p_amount,'method',p_method,
    'external_reference',nullif(trim(p_reference),''),'reason',trim(p_reason));
  select * into prior from private.owner_payroll_payouts where request_id=p_request;
  if found then
    if prior.recorded_by<>actor or prior.request_payload<>payload then
      raise exception 'Payroll payout request was already used with different details' using errcode='23505';
    end if;
    return jsonb_build_object('status','recorded','payout_id',prior.payout_id,
      'amount',prior.amount,'idempotent_replay',true);
  end if;
  perform pg_advisory_xact_lock(hashtextextended('payroll-payout:'||p_payroll::text,0));
  select * into prior from private.owner_payroll_payouts where request_id=p_request;
  if found then
    if prior.recorded_by<>actor or prior.request_payload<>payload then
      raise exception 'Payroll payout request was already used with different details' using errcode='23505';
    end if;
    return jsonb_build_object('status','recorded','payout_id',prior.payout_id,
      'amount',prior.amount,'idempotent_replay',true);
  end if;
  select * into snapshot_row from private.hr_payroll where id=p_payroll for share;
  if not found or not exists(select 1 from public.staff_profiles s
      join public.staff_branch_access a on a.user_id=s.user_id
      where s.user_id=snapshot_row.staff_id and s.is_active and a.branch_id=p_branch) then
    raise exception 'Approved payroll snapshot and active branch employee required' using errcode='22023';
  end if;
  approved_net:=coalesce((snapshot_row.snapshot->>'net')::numeric,0);
  if approved_net<=0 or approved_net='NaN'::numeric then
    raise exception 'Positive approved payroll net required' using errcode='22023';
  end if;
  select coalesce(sum(amount),0) into already_paid
    from private.owner_payroll_payouts where payroll_id=p_payroll;
  if p_amount>approved_net-already_paid then
    raise exception 'Payout exceeds approved payroll remaining' using errcode='22023';
  end if;
  insert into private.owner_payroll_payouts(request_id,payroll_id,branch_id,staff_id,
    amount,method,external_reference,reason,request_payload,recorded_by)
  values(p_request,p_payroll,p_branch,snapshot_row.staff_id,p_amount,p_method,
    nullif(trim(p_reference),''),trim(p_reason),payload,actor)
  returning * into created;
  insert into private.owner_payroll_payout_audit(payout_id,request_id,actor_id,action,after_data)
  values(created.payout_id,p_request,actor,'recorded',jsonb_build_object(
    'payroll_id',p_payroll,'staff_id',snapshot_row.staff_id,'branch_id',p_branch,
    'from_date',snapshot_row.from_date,'to_date',snapshot_row.to_date,
    'approved_net',approved_net,'amount',p_amount,'method',p_method,
    'external_reference',nullif(trim(p_reference),''),'reason',trim(p_reason)));
  return jsonb_build_object('status','recorded','payout_id',created.payout_id,
    'amount',created.amount,'idempotent_replay',false);
end $$;
revoke all on function private.owner_record_payroll_payout(uuid,uuid,uuid,numeric,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_record_payroll_payout(uuid,uuid,uuid,numeric,text,text,text)
  to authenticated;
create function public.record_owner_payroll_payout(
  p_request uuid,p_payroll uuid,p_branch uuid,p_amount numeric,
  p_method text,p_reference text,p_reason text
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.owner_record_payroll_payout(p_request,p_payroll,p_branch,p_amount,
    p_method,p_reference,p_reason)
$$;
revoke all on function public.record_owner_payroll_payout(uuid,uuid,uuid,numeric,text,text,text)
  from public,anon;
grant execute on function public.record_owner_payroll_payout(uuid,uuid,uuid,numeric,text,text,text)
  to authenticated;

notify pgrst,'reload schema';
commit;
