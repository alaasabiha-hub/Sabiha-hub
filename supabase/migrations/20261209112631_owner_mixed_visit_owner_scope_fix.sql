begin;

-- Owner-managed future visit terms must not depend on a cashier PIN session.
-- Keep the existing live-owner and branch-bound rule checks, but replace the
-- cashier-cart guard that made the authenticated owner UI fail with 42501.
do $$
declare
  source text;
  changed text;
  old_call constant text := 'private.cashier_cart_actor(p_branch)';
  new_call constant text := 'private.require_owner_tax_branch(p_branch)';
  occurrences integer;
begin
  source := pg_get_functiondef(
    'private.owner_mixed_visit_actor(uuid,uuid)'::regprocedure
  );
  occurrences := (length(source) - length(replace(source, old_call, ''))) / length(old_call);
  if occurrences <> 1 then
    raise exception 'Unexpected mixed visit owner guard count: %', occurrences;
  end if;
  changed := replace(source, old_call, new_call);
  if changed = source then
    raise exception 'Mixed visit owner guard replacement did not apply';
  end if;
  execute changed;
end;
$$;

commit;
