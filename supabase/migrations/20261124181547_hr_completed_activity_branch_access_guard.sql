begin;

-- HR activity is employee-self scoped, but access to the source branch can be
-- revoked independently of employment. Re-check the current branch grant for
-- each workline so former branch assignments are not retained in the reader.
do $$
declare
  definition text;
  old_fragment text := 'where e.staff_id=target and e.earned_at>=p_from and e.earned_at<p_to';
  new_fragment text := 'where e.staff_id=target and private.can_access_branch(w.branch_id) and e.earned_at>=p_from and e.earned_at<p_to';
begin
  definition := pg_get_functiondef(
    'private.hr_completed_service_activity(timestamptz,timestamptz,uuid)'::regprocedure
  );
  if position(old_fragment in definition) = 0 then
    raise exception 'HR activity query changed; review branch-access guard';
  end if;
  execute replace(definition, old_fragment, new_fragment);
end
$$;

notify pgrst, 'reload schema';
commit;
