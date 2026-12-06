-- Privacy-preserving owner preview for campaign audiences. The RPC returns
-- aggregate counts only and never exposes customer identities or contact data.
create or replace function private.owner_marketing_audience_preview(p_segment jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog
as $$
declare
  v_segment_type text;
  v_days_back integer;
  v_max_days integer;
  v_points_before integer;
  v_branch_id uuid;
  selected_ids uuid[];
  eligible_count bigint;
  opted_in_count bigint;
begin
  if auth.uid() is null or not exists (
    select 1 from public.staff_profiles s
     where s.user_id = auth.uid() and s.is_active and s.role = 'owner'
  ) then
    raise exception 'Owner access required' using errcode = '42501';
  end if;
  if p_segment is null or jsonb_typeof(p_segment) <> 'object'
     or pg_column_size(p_segment) > 8192 then
    raise exception 'Invalid campaign segment' using errcode = '22023';
  end if;

  v_segment_type := coalesce(p_segment->>'type', 'all');
  if v_segment_type not in ('all','selected','new_customers','inactive','loyalty_near_reward','branch') then
    raise exception 'Unsupported campaign segment' using errcode = '22023';
  end if;
  if v_segment_type in ('new_customers','inactive') then
    begin v_days_back := (p_segment->>'days')::integer;
    exception when others then raise exception 'Valid segment days required' using errcode = '22023'; end;
    v_max_days := case when v_segment_type='new_customers' then 365 else 730 end;
    if v_days_back < 1 or v_days_back > v_max_days then
      raise exception 'Segment days are outside the supported range' using errcode = '22023';
    end if;
  end if;
  if v_segment_type = 'loyalty_near_reward' then
    begin v_points_before := (p_segment->>'points_before_reward')::integer;
    exception when others then raise exception 'Valid loyalty threshold required' using errcode = '22023'; end;
    if v_points_before < 1 or v_points_before > 20 then
      raise exception 'Loyalty threshold is outside the supported range' using errcode = '22023';
    end if;
  end if;
  if v_segment_type = 'branch' then
    begin v_branch_id := (p_segment->>'branch_id')::uuid;
    exception when others then raise exception 'Active branch required' using errcode = '22023'; end;
    if not exists(select 1 from public.business_branches b where b.branch_id=v_branch_id and b.is_active) then
      raise exception 'Active branch required' using errcode = '22023';
    end if;
  end if;
  if v_segment_type = 'selected' then
    if jsonb_typeof(p_segment->'customer_ids') <> 'array'
       or jsonb_array_length(p_segment->'customer_ids') not between 1 and 500 then
      raise exception 'A bounded customer selection is required' using errcode = '22023';
    end if;
    begin
      select array_agg(distinct value::uuid) into selected_ids
        from jsonb_array_elements_text(p_segment->'customer_ids') x(value);
    exception when others then raise exception 'Invalid selected customer id' using errcode = '22023'; end;
  end if;

  with opted_in as (
    select p.customer_id, c.created_at
      from public.customer_marketing_preferences p
      join public.customers c on c.id=p.customer_id
     where p.marketing_push_enabled or p.marketing_in_app_enabled
  ), eligible as (
    select distinct o.customer_id
      from opted_in o
     where case v_segment_type
       when 'all' then true
       when 'selected' then o.customer_id=any(selected_ids)
       when 'new_customers' then o.created_at >= clock_timestamp() - make_interval(days=>v_days_back)
       when 'inactive' then not exists (
         select 1 from public.business_orders bo
         join public.business_invoices i on i.order_id=bo.order_id and i.status='active'
          where bo.customer_id=o.customer_id and i.issued_at > clock_timestamp()-make_interval(days=>v_days_back)
       )
       when 'loyalty_near_reward' then exists (
         select 1 from public.business_loyalty_balances l
          where l.customer_id=o.customer_id and l.points_balance >= v_points_before
       )
       when 'branch' then (
         exists(select 1 from public.business_orders bo where bo.customer_id=o.customer_id and bo.branch_id=v_branch_id)
         or exists(select 1 from public.bookings b where b.customer_id=o.customer_id and b.branch_id=v_branch_id and b.status<>'cancelled')
       )
       else false
     end
  )
  select (select count(*) from opted_in), (select count(*) from eligible)
    into opted_in_count, eligible_count;

  return jsonb_build_object(
    'consented_customer_count', opted_in_count,
    'segment_customer_count', eligible_count,
    'scope', 'aggregate_only',
    'delivery_confirmed', false,
    'channels', 'current_customer_consent'
  );
end;
$$;

revoke all on function private.owner_marketing_audience_preview(jsonb) from public, anon, authenticated, service_role;

create or replace function public.owner_marketing_audience_preview(p_segment jsonb)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog
as $$ select private.owner_marketing_audience_preview(p_segment) $$;
revoke all on function public.owner_marketing_audience_preview(jsonb) from public, anon, service_role;
grant execute on function public.owner_marketing_audience_preview(jsonb) to authenticated;
