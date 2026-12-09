begin;

-- Owner loyalty settings are not cashier-cart actions. The previous function
-- called cashier_cart_actor(), which requires an active cashier PIN session,
-- before checking that the caller is the owner. Use the existing strict
-- owner-and-active-branch guard instead; this does not grant cashier access or
-- change either function's existing EXECUTE ACL.
do $$
declare
  source text;
  changed text;
  old_call constant text := 'private.cashier_cart_actor(p_branch)';
  new_call constant text := 'private.require_owner_tax_branch(p_branch)';
  occurrences integer;
begin
  source := pg_get_functiondef(
    'private.save_owner_mixed_points_policy(uuid,uuid,integer,jsonb,text)'::regprocedure
  );
  occurrences := (length(source) - length(replace(source, old_call, ''))) / length(old_call);
  if occurrences <> 2 then
    raise exception 'Unexpected owner points save guard count: %', occurrences;
  end if;
  changed := replace(source, old_call, new_call);
  if changed = source then
    raise exception 'Owner points save guard replacement did not apply';
  end if;
  execute changed;

  source := pg_get_functiondef(
    'private.get_owner_mixed_points_policy(uuid)'::regprocedure
  );
  occurrences := (length(source) - length(replace(source, old_call, ''))) / length(old_call);
  if occurrences <> 1 then
    raise exception 'Unexpected owner points read guard count: %', occurrences;
  end if;
  changed := replace(source, old_call, new_call);
  if changed = source then
    raise exception 'Owner points read guard replacement did not apply';
  end if;
  execute changed;
end;
$$;

commit;
