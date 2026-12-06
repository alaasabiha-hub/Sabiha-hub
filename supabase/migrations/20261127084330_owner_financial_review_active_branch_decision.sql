begin;

-- Match the decision writer's branch-state requirement to the owner read path.
-- A previously opened case cannot be updated after its branch is disabled.
create or replace function private.record_owner_financial_review_decision_live(
  p_request uuid,
  p_case uuid,
  p_outcome text,
  p_note text
) returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog
as $$
declare
  case_branch uuid;
begin
  if auth.uid() is null
     or private.active_staff_role() is distinct from 'owner'
     or p_case is null then
    raise exception 'Owner access required' using errcode = '42501';
  end if;

  select c.branch_id into case_branch
  from private.owner_financial_review_cases c
  where c.case_id = p_case;

  if case_branch is null
     or not private.can_access_branch(case_branch)
     or not exists (
       select 1 from public.business_branches b
       where b.branch_id = case_branch and b.is_active
     ) then
    raise exception 'Financial review case is unavailable in an active branch'
      using errcode = '42501';
  end if;

  return private.record_owner_financial_review_decision(
    p_request, p_case, p_outcome, p_note
  );
end;
$$;

revoke all on function private.record_owner_financial_review_decision_live(
  uuid, uuid, text, text
) from public, anon, service_role;
grant execute on function private.record_owner_financial_review_decision_live(
  uuid, uuid, text, text
) to authenticated;

commit;
