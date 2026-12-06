begin;

create function private.owner_till_variance_review_analytics(
  p_branch uuid,p_from date,p_to date
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare lo timestamptz; hi timestamptz; metrics jsonb;
begin
  if auth.uid() is null
     or private.active_staff_role() is distinct from 'owner'
     or p_branch is null or p_from is null or p_to is null
     or p_to<p_from or p_to-p_from>366 then
    raise exception 'Owner cash variance review access or period is invalid' using errcode='42501';
  end if;
  if not exists(select 1 from public.business_branches where branch_id=p_branch and is_active) then
    raise exception 'Active branch required' using errcode='22023';
  end if;
  lo:=p_from::timestamp at time zone 'Africa/Cairo';
  hi:=(p_to+1)::timestamp at time zone 'Africa/Cairo';

  select jsonb_agg(jsonb_build_object(
    'code',code,'value',value,'unit',unit,
    'source','get_owner_till_variance_review_analytics',
    'count',n,'basis','window'
  ) order by ordinal) into metrics
  from (
    select 1 ordinal,'till_variance_review_shifts' code,
      count(*) filter(where abs(coalesce(s.difference,0))>1)::numeric value,
      'count' unit,count(*)::bigint n
    from public.business_cashier_shifts s
    where s.branch_id=p_branch and s.status in('awaiting_approval','closed')
      and s.closed_at>=lo and s.closed_at<hi
    union all
    select 2,'till_variance_review_amount_abs',
      coalesce(sum(abs(s.difference)) filter(where abs(s.difference)>1),0)::numeric,
      'EGP',count(*) filter(where abs(s.difference)>1)::bigint
    from public.business_cashier_shifts s
    where s.branch_id=p_branch and s.status in('awaiting_approval','closed')
      and s.closed_at>=lo and s.closed_at<hi
  ) facts;

  return jsonb_build_object('branch_id',p_branch,'scope','selected_active_branch',
    'from',p_from,'to',p_to,'currency','EGP','metrics',metrics,
    'limitations',jsonb_build_array(
      'till_variance_review_only_sealed_shifts_over_one_egp_no_identity_or_fraud_finding',
      'open_shifts_and_differences_at_or_below_one_egp_are_excluded'
    ));
end $$;
revoke all on function private.owner_till_variance_review_analytics(uuid,date,date)
  from public,anon,authenticated,service_role;

create function public.get_owner_till_variance_review_analytics(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.owner_till_variance_review_analytics(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_till_variance_review_analytics(uuid,date,date)
  from public,anon,service_role;
grant execute on function public.get_owner_till_variance_review_analytics(uuid,date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
