begin;

alter table public.marketing_campaigns
  add column if not exists coupon_id uuid
  references public.business_coupons(coupon_id) on delete set null;

create or replace function private.validate_marketing_campaign_coupon_branch()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
declare
  v_branch uuid;
  v_coupon_branch uuid;
  v_coupon_active boolean;
begin
  if new.coupon_id is null then return new; end if;
  if new.target_segment->>'type' is distinct from 'branch'
     or coalesce(new.target_segment->>'branch_id', '') = '' then
    raise exception 'A linked coupon requires a single-branch campaign';
  end if;
  v_branch := (new.target_segment->>'branch_id')::uuid;
  select c.branch_id, c.is_active into v_coupon_branch, v_coupon_active
    from public.business_coupons c where c.coupon_id = new.coupon_id;
  if not found or not coalesce(v_coupon_active, false) or v_coupon_branch is distinct from v_branch then
    raise exception 'Campaign coupon must be active and belong to the targeted branch';
  end if;
  return new;
end;
$$;
revoke all on function private.validate_marketing_campaign_coupon_branch()
  from public, anon, authenticated, service_role;

drop trigger if exists validate_marketing_campaign_coupon_branch on public.marketing_campaigns;
create trigger validate_marketing_campaign_coupon_branch
before insert or update of coupon_id, target_segment on public.marketing_campaigns
for each row execute function private.validate_marketing_campaign_coupon_branch();

create or replace function private.owner_marketing_campaign_metrics(p_campaign_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog
as $$
declare
  v_result jsonb;
  v_coupon uuid;
  v_branch uuid;
  v_coupon_orders bigint;
  v_coupon_discount numeric(12,2);
begin
  if auth.uid() is null or not exists (
    select 1 from public.staff_profiles s
    where s.user_id = auth.uid() and s.is_active and s.role = 'owner'
  ) then
    raise exception 'Owner access required' using errcode = '42501';
  end if;
  select c.coupon_id,
         case when c.target_segment->>'type' = 'branch'
           then (c.target_segment->>'branch_id')::uuid end
    into v_coupon, v_branch
    from public.marketing_campaigns c where c.campaign_id = p_campaign_id;
  if not found then raise exception 'Campaign not found' using errcode = 'P0002'; end if;

  select jsonb_build_object(
    'scope', 'aggregate_only',
    'campaign_id', p_campaign_id,
    'coupon_attribution_available', v_coupon is not null,
    'coupon_redemption_basis', case when v_coupon is null then null else 'same-branch recipient redeemed linked coupon within 30 days after run; not causal or payment proof' end,
    'attributed_coupon_order_count', case when v_coupon is null then null else coalesce(sum((run_row->>'coupon_redemption_order_count')::bigint), 0) end,
    'attributed_coupon_discount_amount', case when v_coupon is null then null else coalesce(sum((run_row->>'coupon_discount_amount')::numeric), 0) end,
    'sale_revenue_attribution_available', false,
    'runs', coalesce(jsonb_agg(run_row order by (run_row->>'scheduled_for'), run_row->>'run_id'), '[]'::jsonb)
  ) into v_result
  from (
    select jsonb_build_object(
      'run_id', r.run_id,
      'scheduled_for', r.scheduled_for,
      'status', r.status,
      'started_at', r.started_at,
      'finished_at', r.finished_at,
      'recipient_count', r.recipient_count,
      'accepted_count', r.accepted_count,
      'failed_count', r.failed_count,
      'in_app_count', r.in_app_count,
      'opened_count', coalesce(o.opened_count, 0),
      'open_rate_percent', case when r.recipient_count > 0
        then round(100.0 * coalesce(o.opened_count, 0) / r.recipient_count, 1)
        else null end,
      'coupon_redemption_order_count', case when v_coupon is null then null else coalesce(cr.order_count, 0) end,
      'coupon_discount_amount', case when v_coupon is null then null else coalesce(cr.discount_amount, 0) end
    ) as run_row
    from public.marketing_campaign_runs r
    left join lateral (
      select count(*)::integer as opened_count
      from public.marketing_campaign_recipients mr
      where mr.run_id = r.run_id and mr.opened_at is not null
    ) o on true
    left join lateral (
      select count(*)::bigint as order_count,
             coalesce(sum(redemption.discount_amount), 0)::numeric(12,2) as discount_amount
      from (
        select cr.order_id, max(cr.discount_amount) as discount_amount
        from public.business_coupon_redemptions cr
        join public.business_orders ord on ord.order_id = cr.order_id
        where v_coupon is not null
          and cr.coupon_id = v_coupon
          and ord.branch_id = v_branch
          and cr.created_at >= r.scheduled_for
          and cr.created_at < r.scheduled_for + interval '30 days'
          and exists (
            select 1 from public.marketing_campaign_recipients recipient
            where recipient.run_id = r.run_id
              and recipient.customer_id = cr.customer_id
              and recipient.status in ('accepted', 'opened')
          )
          and not exists (
            select 1 from public.marketing_campaign_runs later_run
            join public.marketing_campaign_recipients later_recipient
              on later_recipient.run_id = later_run.run_id
            where later_run.campaign_id = r.campaign_id
              and later_run.scheduled_for > r.scheduled_for
              and later_run.scheduled_for <= cr.created_at
              and later_recipient.customer_id = cr.customer_id
              and later_recipient.status in ('accepted', 'opened')
          )
        group by cr.order_id
      ) redemption
    ) cr on true
    where r.campaign_id = p_campaign_id
  ) runs;
  return v_result;
end;
$$;

revoke all on function private.owner_marketing_campaign_metrics(uuid)
  from public, anon, authenticated, service_role;

create or replace function public.owner_marketing_campaign_metrics(p_campaign_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog
as $$ select private.owner_marketing_campaign_metrics(p_campaign_id) $$;

revoke all on function public.owner_marketing_campaign_metrics(uuid)
  from public, anon, service_role;
grant execute on function public.owner_marketing_campaign_metrics(uuid)
  to authenticated;

notify pgrst, 'reload schema';
commit;
