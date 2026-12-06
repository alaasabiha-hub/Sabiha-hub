begin;

-- A saved cashier draft can change after a fleet selection. Let the same
-- authorized cashier replace a stale binding with a fresh, versioned snapshot;
-- request/binding version checks still prevent races and replay conflicts.
do $$
declare
  d text;
  old_clause text;
  new_clause text;
begin
  d := pg_get_functiondef(
    'private.bind_cashier_fleet_draft(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid)'::regprocedure
  );
  old_clause := $old$
  if current_binding.draft_version<>d.version or current_binding.version<>p_expected_binding_version then
   raise exception 'Fleet binding or draft version changed; refresh before retrying' using errcode='40001';
  end if;
$old$;
  new_clause := $new$
  if current_binding.draft_version>d.version or current_binding.version<>p_expected_binding_version then
   raise exception 'Fleet binding version changed; refresh before retrying' using errcode='40001';
  end if;
$new$;
  if position(old_clause in d)=0 then
    raise exception 'Cashier fleet binding guard changed; stale-binding refresh not applied';
  end if;
  d := replace(d,old_clause,new_clause);
  execute d;
end;
$$;

notify pgrst,'reload schema';
commit;
