begin;

-- Employee service evidence follows the same selected active branch as the
-- owner report; assignment counts are not a productivity score.
create function private.owner_employee_service_evidence_for_branch(
  p_branch uuid,p_from date,p_to date
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare branch_ar text;branch_en text;lo timestamptz;hi timestamptz;staff jsonb;
begin
  perform private.require_offline_channel_owner();
  if p_branch is null or p_from is null or p_to is null
     or p_to<p_from or p_to-p_from>366 then
    raise exception 'Owner employee evidence scope is invalid'
      using errcode='42501';
  end if;
  select b.name_ar,b.name_en into branch_ar,branch_en
    from public.business_branches b
   where b.branch_id=p_branch and b.is_active;
  if not found then raise exception 'Active branch required' using errcode='22023';end if;
  lo:=p_from::timestamp at time zone 'Africa/Cairo';
  hi:=(p_to+1)::timestamp at time zone 'Africa/Cairo';

  select coalesce(jsonb_agg(jsonb_build_object(
      'employee_id',s.user_id,
      'employee_name',s.full_name,
      'assigned_completed_services',coalesce(done.service_count,0),
      'review_count',coalesce(reviews.review_count,0),
      'average_stars',case when coalesce(reviews.review_count,0)>=3
        then reviews.average_stars end,
      'rating_suppressed',coalesce(reviews.review_count,0)<3
    ) order by s.full_name,s.user_id),'[]'::jsonb)
    into staff
    from public.staff_profiles s
    join public.staff_branch_access a on a.user_id=s.user_id and a.branch_id=p_branch
    left join lateral(
      select count(*)::bigint service_count
        from public.bookings b
       where b.branch_id=p_branch and b.status='completed'
         and b.booking_date between p_from and p_to
         and s.user_id=any(b.assigned_staff_ids)
    ) done on true
    left join lateral(
      select count(*)::bigint review_count,round(avg(r.stars)::numeric,2) average_stars
        from public.employee_service_reviews r
       where r.branch_id=p_branch and r.employee_id=s.user_id
         and r.created_at>=lo and r.created_at<hi
    ) reviews on true
   where s.is_active and s.role='employee';

  return jsonb_build_object(
    'branch_id',p_branch,'branch_name_ar',branch_ar,'branch_name_en',branch_en,
    'scope','selected_active_branch','period_from',p_from,'period_to',p_to,
    'review_minimum_sample',3,
    'basis','assigned_completed_bookings_and_voluntary_employee_reviews',
    'interpretation_ar','عدد الخدمات هو عدد المواعيد المكتملة المسندة للموظف، وليس قياسًا للإنتاجية أو دليلًا على مسؤوليته المنفردة. التقييمات اختيارية؛ يُخفى المتوسط عند أقل من 3 تقييمات.',
    'interpretation_en','Service counts are completed bookings assigned to the employee, not a productivity measure or proof of sole responsibility. Reviews are voluntary; averages are suppressed below 3 reviews.',
    'employees',staff);
end $$;
revoke all on function private.owner_employee_service_evidence_for_branch(uuid,date,date)
  from public,anon,authenticated,service_role;

create function private.owner_employee_service_evidence_for_branch_live(
  p_branch uuid,p_from date,p_to date
) returns jsonb language plpgsql volatile security definer
set search_path=pg_catalog set lock_timeout='20s' as $$
begin
  perform private.require_offline_channel_owner();
  return private.owner_employee_service_evidence_for_branch(p_branch,p_from,p_to);
end $$;
revoke all on function private.owner_employee_service_evidence_for_branch_live(uuid,date,date)
  from public,anon,authenticated,service_role;
grant execute on function private.owner_employee_service_evidence_for_branch_live(uuid,date,date)
  to authenticated;

create function public.get_owner_employee_service_evidence_for_branch(
  p_branch uuid,p_from date,p_to date
) returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.owner_employee_service_evidence_for_branch_live(p_branch,p_from,p_to)
$$;
revoke all on function public.get_owner_employee_service_evidence_for_branch(uuid,date,date)
  from public,anon,service_role;
grant execute on function public.get_owner_employee_service_evidence_for_branch(uuid,date,date)
  to authenticated;

notify pgrst,'reload schema';
commit;
