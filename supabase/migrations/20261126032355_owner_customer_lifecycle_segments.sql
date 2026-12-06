begin;

-- Adds privacy-suppressed, branch-scoped lifecycle counts to the existing
-- owner-only operational assistant payload. No customer identifiers leave SQL.
create function private.owner_customer_lifecycle_metrics(
  p_branch uuid, p_to date
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  total_customers bigint;
  active_customers bigint;
  at_risk_customers bigint;
  lapsed_customers bigint;
  publish_lifecycle boolean;
begin
  if auth.uid() is null
     or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or p_to is null
     or not exists(select 1 from public.business_branches
                   where branch_id=p_branch and is_active) then
    raise exception 'Owner lifecycle analytics access is invalid'
      using errcode='42501';
  end if;

  with last_visits as (
    select b.customer_id, max(b.booking_date) last_visit
    from public.bookings b
    where b.branch_id=p_branch and b.customer_id is not null
      and b.status='completed' and b.booking_date<=p_to
    group by b.customer_id
  )
  select count(*)::bigint,
    count(*) filter(where last_visit >= p_to-89)::bigint,
    count(*) filter(where last_visit between p_to-179 and p_to-90)::bigint,
    count(*) filter(where last_visit < p_to-179)::bigint
  into total_customers,active_customers,at_risk_customers,lapsed_customers
  from last_visits;

  -- Suppress all buckets together. Showing the large buckets beside one
  -- suppressed small bucket would reveal that bucket by subtraction.
  publish_lifecycle := total_customers>=20
    and (active_customers=0 or active_customers>=20)
    and (at_risk_customers=0 or at_risk_customers>=20)
    and (lapsed_customers=0 or lapsed_customers>=20);

  return jsonb_build_array(
    jsonb_build_object('code','customer_lifecycle_sample',
      'value',case when total_customers>=20 then total_customers end,
      'unit','count','source','get_owner_operational_assistant_analytics',
      'count',case when total_customers>=20 then total_customers else 0 end,
      'basis','branch_history_as_of_window_end'),
    jsonb_build_object('code','customer_lifecycle_active_90d',
      'value',case when publish_lifecycle then active_customers end,
      'unit','count','source','get_owner_operational_assistant_analytics',
      'count',case when total_customers>=20 then total_customers else 0 end,
      'basis','last_completed_booking_0_to_90_days'),
    jsonb_build_object('code','customer_lifecycle_at_risk_91_180d',
      'value',case when publish_lifecycle then at_risk_customers end,
      'unit','count','source','get_owner_operational_assistant_analytics',
      'count',case when total_customers>=20 then total_customers else 0 end,
      'basis','last_completed_booking_91_to_180_days'),
    jsonb_build_object('code','customer_lifecycle_lapsed_over_180d',
      'value',case when publish_lifecycle then lapsed_customers end,
      'unit','count','source','get_owner_operational_assistant_analytics',
      'count',case when total_customers>=20 then total_customers else 0 end,
      'basis','last_completed_booking_over_180_days')
  );
end $$;
revoke all on function private.owner_customer_lifecycle_metrics(uuid,date)
  from public,anon,authenticated,service_role;

create or replace function public.get_owner_operational_assistant_analytics(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  result:=private.owner_operational_assistant_analytics(p_branch,p_from,p_to);
  result:=jsonb_set(result,'{metrics}',
    (result->'metrics')||private.owner_customer_lifecycle_metrics(p_branch,p_to));
  result:=jsonb_set(result,'{limitations}',
    (result->'limitations')||jsonb_build_array(
      'customer_lifecycle_is_branch_completed_booking_recency_proxy_suppressed_below_20',
      'lifecycle_counts_are_not_marketing_consent_or_campaign_eligibility'
    ));
  return result;
end $$;
revoke all on function public.get_owner_operational_assistant_analytics(uuid,date,date)
  from public,anon,service_role;
grant execute on function public.get_owner_operational_assistant_analytics(uuid,date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
