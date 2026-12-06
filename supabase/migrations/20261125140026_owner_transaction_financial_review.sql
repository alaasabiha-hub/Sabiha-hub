begin;

-- Transaction-level financial review signals. These are leads for human review,
-- never findings of fraud or misconduct. The tables stay in the private schema;
-- owner-only RPCs are the sole read/write surface.
create table private.owner_financial_review_cases (
  case_id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.business_branches(branch_id),
  finding_key text not null,
  finding_code text not null check (finding_code in (
    'unusual_discount','refund_review','invoice_cancellation_review',
    'cash_variance_review','duplicate_attempt_review','permission_attempt_review',
    'catalog_price_change_review','loyalty_activity_review','commission_mismatch_review'
  )),
  transaction_number text not null,
  employee_id uuid,
  occurred_at timestamptz not null,
  amount numeric(18,2),
  amount_unit text not null default 'EGP' check (amount_unit in ('EGP','points','count')),
  severity text not null check (severity in ('low','medium','high')),
  reason_code text not null,
  reason text not null,
  evidence jsonb not null default '{}'::jsonb,
  review_status text not null default 'open' check (review_status in ('open','no_issue_found','action_needed','monitor')),
  reviewed_by uuid references public.staff_profiles(user_id),
  reviewed_at timestamptz,
  review_note text,
  detected_at timestamptz not null default clock_timestamp(),
  last_seen_at timestamptz not null default clock_timestamp(),
  unique(branch_id,finding_key),
  check ((review_status='open' and reviewed_by is null and reviewed_at is null and review_note is null)
    or (review_status<>'open' and reviewed_by is not null and reviewed_at is not null and length(trim(coalesce(review_note,'')))>=5))
);
create index owner_financial_review_cases_branch_period
  on private.owner_financial_review_cases(branch_id,occurred_at desc,severity,review_status);
alter table private.owner_financial_review_cases enable row level security;
revoke all on private.owner_financial_review_cases from public,anon,authenticated,service_role;

create table private.owner_financial_review_decisions (
  request_id uuid primary key,
  case_id uuid not null references private.owner_financial_review_cases(case_id),
  branch_id uuid not null references public.business_branches(branch_id),
  reviewer_id uuid not null references public.staff_profiles(user_id),
  outcome text not null check (outcome in ('no_issue_found','action_needed','monitor')),
  note text not null check (length(trim(note)) between 5 and 1000),
  created_at timestamptz not null default clock_timestamp()
);
alter table private.owner_financial_review_decisions enable row level security;
revoke all on private.owner_financial_review_decisions from public,anon,authenticated,service_role;
create index owner_financial_review_decisions_case on private.owner_financial_review_decisions(case_id,created_at desc);

create function private.owner_financial_review_immutable() returns trigger
language plpgsql security invoker set search_path=pg_catalog as $$
begin raise exception 'Financial review decision history is append-only' using errcode='55000'; end $$;
revoke all on function private.owner_financial_review_immutable() from public,anon,authenticated,service_role;
create trigger immutable_owner_financial_review_decision before update or delete
  on private.owner_financial_review_decisions for each row execute function private.owner_financial_review_immutable();

create function private.refresh_owner_financial_review_cases(p_branch uuid,p_from date,p_to date)
returns integer language plpgsql volatile security definer set search_path=pg_catalog as $$
declare lo timestamptz; hi timestamptz; changed integer;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366
     or not private.can_access_branch(p_branch)
     or not exists(select 1 from public.business_branches b where b.branch_id=p_branch and b.is_active) then
    raise exception 'Owner financial review access or period is invalid' using errcode='42501';
  end if;
  lo:=p_from::timestamp at time zone 'Africa/Cairo';
  hi:=(p_to+1)::timestamp at time zone 'Africa/Cairo';

  with invoice_window as (
    select i.*,
      case when coalesce(i.created_by,'') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        then i.created_by::uuid end as actor_id,
      coalesce(i.total,0)+coalesce(i.discount,0) as gross_amount
    from public.business_invoices i
    where i.branch_id=p_branch and i.issued_at>=lo and i.issued_at<hi
  ), discount_stats as (
    select actor_id,count(*) filter(where discount>0)::integer as count,
      coalesce(sum(discount) filter(where discount>0),0)::numeric as total
    from invoice_window where actor_id is not null group by actor_id
  ), refund_window as (
    select e.payment_id,e.invoice_id,e.actor_id,e.created_at,e.amount,e.event_type,e.method,i.branch_id
    from public.business_payment_events e join public.business_invoices i using(invoice_id)
    where i.branch_id=p_branch and e.event_type in('refund','collection_refund')
      and e.created_at>=lo and e.created_at<hi
  ), refund_stats as (
    select actor_id,count(*)::integer as count,coalesce(sum(amount),0)::numeric as total
    from refund_window group by actor_id
  ), shift_variances as (
    select s.shift_id,s.cashier_id,s.branch_id,s.closed_at,abs(s.difference)::numeric amount,
      s.difference,s.expected_cash,s.actual_cash,s.difference_reason
    from public.business_cashier_shifts s
    where s.branch_id=p_branch and s.status in('awaiting_approval','closed')
      and s.closed_at>=lo and s.closed_at<hi and abs(coalesce(s.difference,0))>=50
  ), price_changes as (
    select a.audit_id,a.actor_id,a.branch_id,a.entity_id,a.created_at,a.reason,a.before_data,a.after_data,
      case when coalesce(a.before_data->>'price','') ~ '^[0-9]+(\\.[0-9]+)?$' then (a.before_data->>'price')::numeric end old_price,
      case when coalesce(a.after_data->>'price','') ~ '^[0-9]+(\\.[0-9]+)?$' then (a.after_data->>'price')::numeric end new_price
    from public.business_audit_log a
    where a.branch_id=p_branch and a.action='owner_catalog_item_saved' and a.created_at>=lo and a.created_at<hi
  ), candidate_rows as (
    -- High single discounts and repeated discount patterns. Thresholds are
    -- visible in evidence and deliberately produce review signals only.
    select 'discount:'||i.invoice_id finding_key,'unusual_discount' finding_code,
      coalesce(i.display_number,i.invoice_id) transaction_number,i.actor_id employee_id,i.issued_at occurred_at,
      i.discount::numeric amount,'EGP' amount_unit,
      case when i.discount/greatest(i.gross_amount,0.01)>=0.35 or coalesce(ds.count,0)>=10 then 'high' else 'medium' end severity,
      case when coalesce(ds.count,0)>=5 and coalesce(ds.total,0)>=500 then 'repeated_discounts' else 'discount_share_at_least_20_percent' end reason_code,
      case when coalesce(ds.count,0)>=5 and coalesce(ds.total,0)>=500
      then 'Repeated discounts by the same employee in the selected review period: at least 5 invoices and EGP 500 in discount value.'
        else 'Discount is at least 20% of the pre-discount amount and at least EGP 100.' end reason,
      jsonb_build_object('discount',i.discount,'invoice_total',i.total,'pre_discount_total',i.gross_amount,
        'discount_percent',round(100*i.discount/greatest(i.gross_amount,0.01),2),'actor_period_count',coalesce(ds.count,0),
        'actor_period_discount_total',coalesce(ds.total,0),'thresholds_are_review_rules',true) evidence
    from invoice_window i left join discount_stats ds using(actor_id)
    where i.issued_at>=lo and i.issued_at<hi and i.discount>0 and i.gross_amount>0
      and ((i.discount/i.gross_amount>=0.20 and i.discount>=100)
        or (coalesce(ds.count,0)>=5 and coalesce(ds.total,0)>=500))

    union all
    select 'refund:'||r.payment_id::text,'refund_review',coalesce(i.display_number,i.invoice_id)||' / RFD-'||r.payment_id::text,
      r.actor_id,r.created_at,r.amount,'EGP',
      case when r.amount>=1000 or coalesce(rs.total,0)>=5000 then 'high' else 'medium' end,
      case when coalesce(rs.count,0)>=3 and coalesce(rs.total,0)>=1000 then 'repeated_refunds' else 'refund_amount_review' end,
      case when coalesce(rs.count,0)>=3 and coalesce(rs.total,0)>=1000
        then 'Repeated refund activity by the same employee in the selected review period: at least 3 events and EGP 1,000.'
        else 'Refund of at least EGP 300 is queued for owner review.' end,
      jsonb_build_object('payment_id',r.payment_id,'invoice_id',r.invoice_id,'event_type',r.event_type,
        'method',r.method,'actor_period_count',coalesce(rs.count,0),'actor_period_refund_total',coalesce(rs.total,0),
        'card_refund_confirmation_is_external',r.method='card_terminal')
    from refund_window r join public.business_invoices i using(invoice_id) left join refund_stats rs using(actor_id)
    where r.created_at>=lo and r.created_at<hi and
      (r.amount>=300 or (coalesce(rs.count,0)>=3 and coalesce(rs.total,0)>=1000))

    union all
    select 'cancel:'||a.audit_id::text,'invoice_cancellation_review',coalesce(i.display_number,i.invoice_id),
      a.actor_id,a.created_at,coalesce(i.total,0)+coalesce(i.discount,0),'EGP',
      case when coalesce(i.total,0)+coalesce(i.discount,0)>=2000 then 'high' else 'medium' end,
      'invoice_cancellation_review','Invoice cancellation was recorded; review the reason, payment state, and linked service/order before closing this signal.',
      jsonb_build_object('invoice_id',i.invoice_id,'invoice_status',i.status,'audit_action',a.action,'audit_reason',a.reason)
    from public.business_audit_log a join public.business_invoices i on i.invoice_id=a.entity_id
    where a.branch_id=p_branch and a.created_at>=lo and a.created_at<hi and i.status='void'
      and (a.entity='business_invoices' or a.entity='invoice')
      and (a.action ilike '%cancel%' or a.action ilike '%void%')

    union all
    select 'shift:'||s.shift_id::text,'cash_variance_review','SHIFT-'||s.shift_id::text,s.cashier_id,s.closed_at,s.amount,'EGP',
      case when s.amount>=200 then 'high' else 'medium' end,'cash_variance_at_close',
      'Cash counted at close differs from the recorded expected balance by at least EGP 50; this is a reconciliation signal, not proof of cause.',
      jsonb_build_object('signed_difference',s.difference,'expected_cash',s.expected_cash,'actual_cash',s.actual_cash,'cashier_explanation',s.difference_reason)
    from shift_variances s

    union all
    select 'retry:'||a.audit_id::text,'duplicate_attempt_review',coalesce(a.entity_id,'UNNUMBERED'),a.actor_id,a.created_at,
      case when coalesce(a.after_data->>'amount',a.details->>'amount','') ~ '^[0-9]+(\\.[0-9]+)?$' then coalesce(a.after_data->>'amount',a.details->>'amount')::numeric end,'EGP','medium','recorded_duplicate_or_idempotency_retry',
      'A duplicate-payment, duplicate-refund, or idempotency retry was explicitly recorded. Retries may be benign; compare the request and final ledger event.',
      jsonb_build_object('action',a.action,'entity',a.entity,'details',a.details,'reason',a.reason)
    from public.business_audit_log a
    where a.branch_id=p_branch and a.created_at>=lo and a.created_at<hi
      and (a.action ilike '%duplicate%attempt%' or a.action ilike '%idempotency%retry%'
        or a.action in('cashier_payment_duplicate_attempt','cashier_refund_duplicate_attempt'))

    union all
    select 'permission:'||a.audit_id::text,'permission_attempt_review',coalesce(a.entity_id,'UNNUMBERED'),a.actor_id,a.created_at,
      case when coalesce(a.after_data->>'amount',a.details->>'amount','') ~ '^[0-9]+(\\.[0-9]+)?$' then coalesce(a.after_data->>'amount',a.details->>'amount')::numeric end,'EGP','high','recorded_financial_permission_denial',
      'A denied financial action attempt was explicitly recorded by the application. Verify the requested action and the permission snapshot; this is not a finding of misconduct.',
      jsonb_build_object('action',a.action,'entity',a.entity,'details',a.details,'reason',a.reason)
    from public.business_audit_log a
    where a.branch_id=p_branch and a.created_at>=lo and a.created_at<hi
      and (a.action ilike '%permission%denied%' or a.action ilike '%unauthorized%financial%'
        or a.after_data->>'authorization_result'='denied' or a.details->>'authorization_result'='denied')

    union all
    select 'price:'||p.audit_id::text,'catalog_price_change_review','ITEM-'||p.entity_id,p.actor_id,p.created_at,
      abs(p.new_price-p.old_price),'EGP',case when abs(p.new_price-p.old_price)/greatest(p.old_price,1)>=0.5 then 'high' else 'medium' end,
      'catalog_price_change_review','Catalogue price changed by at least 20%; confirm the approved price, effective branch, and change reason.',
      jsonb_build_object('old_price',p.old_price,'new_price',p.new_price,'percentage_change',round(100*abs(p.new_price-p.old_price)/greatest(p.old_price,1),2),'change_reason',p.reason)
    from price_changes p where p.old_price is not null and p.new_price is not null and p.old_price<>p.new_price
      and abs(p.new_price-p.old_price)/greatest(p.old_price,1)>=0.20

    union all
    select 'loyalty:'||l.transaction_id::text,'loyalty_activity_review','LOYALTY-'||l.transaction_id::text,l.created_by,l.created_at,
      abs(l.points)::numeric,'points',case when abs(l.points)>=1000 then 'high' else 'medium' end,
      'unusual_loyalty_adjustment','Large loyalty point movement or manual correction requires review against its original sale/refund and customer consent record.',
      jsonb_build_object('points',l.points,'loyalty_reason',l.reason,'order_id',l.order_id)
    from public.business_loyalty_transactions l join public.business_orders o using(order_id)
    where o.branch_id=p_branch and l.created_at>=lo and l.created_at<hi
      and (abs(l.points)>=250 or l.reason ilike '%manual%' or l.reason ilike '%adjust%')

    union all
    select 'commission:'||x.order_id::text||':'||x.worker_id::text,'commission_mismatch_review',
      'COMM-'||x.order_id::text||'-'||x.worker_id::text,x.worker_id,x.latest_at,abs(x.net_amount-x.expected_amount),'EGP',
      case when abs(x.net_amount-x.expected_amount)>=500 then 'high' else 'medium' end,
      'commission_ledger_differs_from_frozen_amount','Net commission ledger entries differ from the frozen commission snapshot; reconcile reversals and payment events before changing any payout.',
      jsonb_build_object('earned_and_reversed_net',x.net_amount,'frozen_commission_amount',x.expected_amount,'order_id',x.order_id,'invoice_id',x.invoice_id)
    from (
      select c.order_id,c.worker_id,c.invoice_id,c.amount expected_amount,
        coalesce(sum(case when l.event_type='earned' then l.amount else -l.amount end),0)::numeric net_amount,
        max(l.created_at) latest_at
      from private.operational_service_commissions c
      join public.business_orders o using(order_id)
      join private.operational_commission_ledger l on l.order_id=c.order_id and l.worker_id=c.worker_id
      where o.branch_id=p_branch and l.created_at>=lo and l.created_at<hi
      group by c.order_id,c.worker_id,c.invoice_id,c.amount
    ) x where x.net_amount>x.expected_amount+0.01 or x.net_amount< -0.01
  )
  insert into private.owner_financial_review_cases(
    branch_id,finding_key,finding_code,transaction_number,employee_id,occurred_at,
    amount,amount_unit,severity,reason_code,reason,evidence,last_seen_at
  )
  select p_branch,finding_key,finding_code,transaction_number,employee_id,occurred_at,
    amount,amount_unit,severity,reason_code,reason,evidence,clock_timestamp()
  from candidate_rows
  where occurred_at>=lo and occurred_at<hi
  order by occurred_at desc limit 500
  on conflict(branch_id,finding_key) do update set
    finding_code=excluded.finding_code,transaction_number=excluded.transaction_number,
    employee_id=excluded.employee_id,occurred_at=excluded.occurred_at,amount=excluded.amount,
    amount_unit=excluded.amount_unit,severity=excluded.severity,reason_code=excluded.reason_code,
    reason=excluded.reason,evidence=excluded.evidence,last_seen_at=clock_timestamp();
  get diagnostics changed = row_count;
  return changed;
end $$;
revoke all on function private.refresh_owner_financial_review_cases(uuid,date,date) from public,anon,authenticated,service_role;

create function private.get_owner_financial_review_cases(p_branch uuid,p_from date,p_to date,p_refresh boolean default false)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare total_count bigint; open_count bigint; high_count bigint; result jsonb; actor uuid:=auth.uid();
begin
  if actor is null or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366
     or not private.can_access_branch(p_branch)
     or not exists(select 1 from public.business_branches b where b.branch_id=p_branch and b.is_active) then
    raise exception 'Owner financial review access or period is invalid' using errcode='42501';
  end if;
  if coalesce(p_refresh,false) then perform private.refresh_owner_financial_review_cases(p_branch,p_from,p_to); end if;
  select count(*),count(*) filter(where c.review_status='open'),count(*) filter(where c.severity='high' and c.review_status='open'),
    coalesce(jsonb_agg(jsonb_build_object(
      'case_id',c.case_id,'finding_code',c.finding_code,'transaction_number',c.transaction_number,
      'employee_id',c.employee_id,'employee_name',coalesce(sp.full_name,ow.full_name,'غير محدد / Unassigned'),
      'branch_id',c.branch_id,'branch_name_ar',b.name_ar,'branch_name_en',b.name_en,
      'occurred_at',c.occurred_at,'amount',c.amount,'amount_unit',c.amount_unit,
      'severity',c.severity,'reason_code',c.reason_code,'reason',c.reason,'evidence',c.evidence,
      'review_status',c.review_status,'reviewed_by',c.reviewed_by,'reviewed_at',c.reviewed_at,
      'review_note',c.review_note,'last_seen_at',c.last_seen_at
    ) order by case c.severity when 'high' then 0 when 'medium' then 1 else 2 end,c.occurred_at desc),'[]'::jsonb)
  into total_count,open_count,high_count,result
  from private.owner_financial_review_cases c
  join public.business_branches b using(branch_id)
  left join public.staff_profiles sp on sp.user_id=c.employee_id
  left join private.operational_workers ow on ow.worker_id=c.employee_id
  where c.branch_id=p_branch and c.occurred_at>=p_from::timestamp at time zone 'Africa/Cairo'
    and c.occurred_at<(p_to+1)::timestamp at time zone 'Africa/Cairo';
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,
    'scope','selected_active_branch','currency','EGP','review_only',true,
    'not_proof_of_misconduct',true,'case_count',total_count,'open_count',open_count,'open_high_count',high_count,
    'cases',result,'limitations',jsonb_build_array(
      'review_signals_are_not_proof_of_fraud_or_misconduct',
      'permission_denial_attempts_appear_only_when_an_application_audit_event_exists_payment_and_refund_idempotent_replays_are_logged',
      'discount_refund_and_price_thresholds_are_versioned_in_this_migration_review_operational_context_before_action'
    ));
end $$;
revoke all on function private.get_owner_financial_review_cases(uuid,date,date,boolean) from public,anon,authenticated,service_role;

-- The assistant consumes counts only; transaction/person details stay in Finance.
create function private.get_owner_financial_review_case_counts(p_branch uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare total_count bigint; open_count bigint; high_count bigint;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or p_from is null or p_to is null or p_to<p_from or p_to-p_from>366
     or not private.can_access_branch(p_branch)
     or not exists(select 1 from public.business_branches b where b.branch_id=p_branch and b.is_active) then
    raise exception 'Owner financial review access or period is invalid' using errcode='42501';
  end if;
  select count(*),count(*) filter(where c.review_status='open'),
    count(*) filter(where c.severity='high' and c.review_status='open')
  into total_count,open_count,high_count
  from private.owner_financial_review_cases c
  where c.branch_id=p_branch and c.occurred_at>=p_from::timestamp at time zone 'Africa/Cairo'
    and c.occurred_at<(p_to+1)::timestamp at time zone 'Africa/Cairo';
  return jsonb_build_object('branch_id',p_branch,'from',p_from,'to',p_to,
    'scope','selected_active_branch','case_count',total_count,'open_count',open_count,
    'open_high_count',high_count,'review_only',true,'not_proof_of_misconduct',true,
    'limitations',jsonb_build_array('review_signals_are_not_proof_of_fraud_or_misconduct'));
end $$;
revoke all on function private.get_owner_financial_review_case_counts(uuid,date,date) from public,anon,authenticated,service_role;

create function private.record_owner_financial_review_decision(p_request uuid,p_case uuid,p_outcome text,p_note text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); c private.owner_financial_review_cases; prior private.owner_financial_review_decisions; d private.owner_financial_review_decisions;
begin
  if actor is null or private.active_staff_role() is distinct from 'owner'
     or p_request is null or p_case is null or p_outcome not in('no_issue_found','action_needed','monitor')
     or length(trim(coalesce(p_note,''))) not between 5 and 1000 then
    raise exception 'Owner review decision, outcome, and note are required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('owner-financial-review:'||p_request::text,0));
  select * into prior from private.owner_financial_review_decisions where request_id=p_request;
  if found then
    if prior.reviewer_id<>actor or prior.case_id<>p_case or prior.outcome<>p_outcome or prior.note<>trim(p_note) then
      raise exception 'Review request id was already used for a different decision' using errcode='22023';
    end if;
    return jsonb_build_object('case_id',prior.case_id,'outcome',prior.outcome,'reviewed_at',prior.created_at,'idempotent_replay',true);
  end if;
  select * into c from private.owner_financial_review_cases where case_id=p_case for update;
  if not found or not private.can_access_branch(c.branch_id) then raise exception 'Review case is unavailable in this branch' using errcode='42501'; end if;
  insert into private.owner_financial_review_decisions(request_id,case_id,branch_id,reviewer_id,outcome,note)
    values(p_request,p_case,c.branch_id,actor,p_outcome,trim(p_note)) returning * into d;
  update private.owner_financial_review_cases set review_status=p_outcome,reviewed_by=actor,
    reviewed_at=d.created_at,review_note=trim(p_note) where case_id=p_case;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
    values(actor::text,actor,'owner_financial_review_decision','owner_financial_review_cases',p_case::text,c.branch_id,
      trim(p_note),jsonb_build_object('outcome',p_outcome,'finding_code',c.finding_code,'transaction_number',c.transaction_number,'severity',c.severity));
  return jsonb_build_object('case_id',p_case,'outcome',p_outcome,'reviewed_at',d.created_at,'idempotent_replay',false);
end $$;
revoke all on function private.record_owner_financial_review_decision(uuid,uuid,text,text) from public,anon,authenticated,service_role;

-- The only callable entry points are private, guarded definer bridges; the
-- implementation functions above remain non-executable to API roles.
create function private.get_owner_financial_review_cases_live(p_branch uuid,p_from date,p_to date,p_refresh boolean default false)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.get_owner_financial_review_cases(p_branch,p_from,p_to,p_refresh)
$$;
create function private.record_owner_financial_review_decision_live(p_request uuid,p_case uuid,p_outcome text,p_note text)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$
  select private.record_owner_financial_review_decision(p_request,p_case,p_outcome,p_note)
$$;
create function private.get_owner_financial_review_case_counts_live(p_branch uuid,p_from date,p_to date)
returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.get_owner_financial_review_case_counts(p_branch,p_from,p_to)
$$;
revoke all on function private.get_owner_financial_review_cases_live(uuid,date,date,boolean),private.record_owner_financial_review_decision_live(uuid,uuid,text,text),private.get_owner_financial_review_case_counts_live(uuid,date,date)
  from public,anon,service_role;
grant execute on function private.get_owner_financial_review_cases_live(uuid,date,date,boolean),private.record_owner_financial_review_decision_live(uuid,uuid,text,text),private.get_owner_financial_review_case_counts_live(uuid,date,date)
  to authenticated;

create function public.get_owner_financial_review_cases(p_branch uuid,p_from date,p_to date,p_refresh boolean default false)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.get_owner_financial_review_cases_live(p_branch,p_from,p_to,p_refresh)
$$;
create function public.record_owner_financial_review_decision(p_request uuid,p_case uuid,p_outcome text,p_note text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.record_owner_financial_review_decision_live(p_request,p_case,p_outcome,p_note)
$$;
create function public.get_owner_financial_review_case_counts(p_branch uuid,p_from date,p_to date)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.get_owner_financial_review_case_counts_live(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_financial_review_cases(uuid,date,date,boolean),public.record_owner_financial_review_decision(uuid,uuid,text,text),public.get_owner_financial_review_case_counts(uuid,date,date)
  from public,anon,service_role;
grant execute on function public.get_owner_financial_review_cases(uuid,date,date,boolean),public.record_owner_financial_review_decision(uuid,uuid,text,text),public.get_owner_financial_review_case_counts(uuid,date,date)
  to authenticated;

-- Record only server-validated replays of the exact same idempotent request.
-- These retries can be harmless and remain review signals, never duplicate sales.
create or replace function public.record_cashier_installment(
  p_request uuid,p_shift uuid,p_invoice text,p_method text,p_amount numeric,
  p_cash_tendered numeric default 0,p_terminal text default null,p_reference text default null,
  p_verified boolean default false,p_language text default null
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare branch uuid; actor uuid; result jsonb; part private.cashier_invoice_payment_parts;
begin
  select p.branch_id into branch from private.cashier_invoice_postings p where p.invoice_id=p_invoice;
  if not found then raise exception 'Cashier invoice required' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(branch);
  result:=private.record_cashier_installment(p_request,p_shift,p_invoice,p_method,p_amount,
    p_cash_tendered,p_terminal,p_reference,p_verified,p_language);
  select * into part from private.cashier_invoice_payment_parts where request_id=p_request;
  if found and part.creator_xid<>txid_current() then
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
      values(actor::text,actor,'cashier_payment_duplicate_attempt','business_invoices',p_invoice,branch,
        jsonb_build_object('request_id',p_request,'amount',p_amount,'method',p_method,'authorization_result','accepted_idempotent_replay'),
        'Exact payment request replay; it may be a benign network retry.');
  end if;
  return result;
end $$;

create or replace function public.confirm_cashier_refund(
  p_request uuid,p_shift uuid,p_invoice text,p_lines jsonb,p_reason text,p_quote_hash text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare branch uuid; actor uuid; result jsonb; refund private.cashier_partial_refunds;
begin
  select p.branch_id into branch from private.cashier_invoice_postings p where p.invoice_id=p_invoice;
  if not found then raise exception 'Cashier invoice required' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(branch);
  result:=private.confirm_cashier_refund(p_request,p_shift,p_invoice,p_lines,p_reason,p_quote_hash);
  select * into refund from private.cashier_partial_refunds where request_id=p_request;
  if found and refund.creator_xid<>txid_current() then
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
      values(actor::text,actor,'cashier_refund_duplicate_attempt','business_invoices',p_invoice,branch,
        jsonb_build_object('request_id',p_request,'amount',refund.amount,'refund_number',refund.refund_number,'authorization_result','accepted_idempotent_replay'),
        'Exact refund request replay; it may be a benign network retry.');
  end if;
  return result;
end $$;

create or replace function public.confirm_cashier_cash_payment_with_tender(
  p_request uuid,p_shift uuid,p_invoice text,p_cash_tendered numeric,
  p_expected_payable numeric,p_credit_version text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare branch uuid; actor uuid; result jsonb; detail private.cashier_cash_tender_details;
begin
  select p.branch_id into branch from private.cashier_invoice_postings p where p.invoice_id=p_invoice;
  if not found then raise exception 'Cashier invoice required' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(branch);
  result:=private.confirm_cashier_cash_payment_with_tender(
    p_request,p_shift,p_invoice,p_cash_tendered,p_expected_payable,p_credit_version
  );
  select * into detail from private.cashier_cash_tender_details where payment_id=p_request;
  if found and detail.creator_xid<>txid_current() then
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
      values(actor::text,actor,'cashier_payment_duplicate_attempt','business_invoices',p_invoice,branch,
        jsonb_build_object('request_id',p_request,'amount',detail.collected_amount,'method','cash','idempotent_replay',true),
        'Exact cash request replay; it may be a benign network retry.');
  end if;
  return result;
end $$;

create or replace function public.confirm_cashier_terminal_payment(
  p_request uuid,p_shift uuid,p_invoice text,p_terminal text,p_reference text,
  p_verified boolean,p_language text,p_expected_amount numeric,p_credit_version text default null
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare branch uuid; actor uuid; result jsonb; confirmation private.card_terminal_confirmations;
begin
  select i.branch_id into branch from public.business_invoices i where i.invoice_id=p_invoice;
  if not found then raise exception 'Invoice unavailable' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(branch);
  result:=private.confirm_cashier_terminal_payment(
    p_request,p_shift,p_invoice,p_terminal,p_reference,p_verified,p_language,p_expected_amount,p_credit_version
  );
  select * into confirmation from private.card_terminal_confirmations where request_id=p_request;
  if found and confirmation.creator_xid<>txid_current() then
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
      values(actor::text,actor,'cashier_payment_duplicate_attempt','business_invoices',p_invoice,branch,
        jsonb_build_object('request_id',p_request,'amount',confirmation.amount,'method','card_terminal','idempotent_replay',true),
        'Exact terminal confirmation replay; it may be a benign network retry.');
  end if;
  return result;
end $$;

notify pgrst,'reload schema';
commit;
