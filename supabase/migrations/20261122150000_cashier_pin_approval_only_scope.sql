begin;

-- PIN records may represent a cashier, a discount approver, or both.
-- An approval-only PIN must never be usable to start a cashier session.
alter table private.cashier_worker_pins
  drop constraint if exists cashier_worker_pins_permissions_check;
alter table private.cashier_worker_pins
  add constraint cashier_worker_pins_permissions_check check (
    jsonb_typeof(permissions) = 'object'
    and (permissions->'cashier' = 'true'::jsonb
      or permissions->'manager_discount_approval' = 'true'::jsonb)
    and (not (permissions ? 'cashier')
      or jsonb_typeof(permissions->'cashier') = 'boolean')
    and (not (permissions ? 'manager_discount_approval')
      or jsonb_typeof(permissions->'manager_discount_approval') = 'boolean')
  );

-- Keep the normal PIN sign-in endpoint restricted to cashier identities.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d := pg_get_functiondef('private.cashier_pin_issue(uuid,uuid,uuid,text,text)'::regprocedure);
  old_fragment := $old$if not found or pin_row.worker_id is null or not pin_row.is_active then return jsonb_build_object('ok',false); end if;$old$;
  new_fragment := $new$if not found or pin_row.worker_id is null or not pin_row.is_active then return jsonb_build_object('ok',false); end if;
  if pin_row.permissions->'cashier' is distinct from 'true'::jsonb then
    return jsonb_build_object('ok',false);
  end if;$new$;
  if position(old_fragment in d)=0 then
    raise exception 'Cashier PIN issue guard changed; review this migration';
  end if;
  execute replace(d,old_fragment,new_fragment);

  -- Filter approval-only PINs from the sign-in roster and context. The
  -- separate discount-approval roster remains available to authorized cashiers.
  d := pg_get_functiondef('private.cashier_pin_roster(uuid)'::regprocedure);
  old_fragment := $old$and coalesce(p.locked_until,'-infinity')<clock_timestamp());$old$;
  new_fragment := $new$and coalesce(p.locked_until,'-infinity')<clock_timestamp()
      and p.permissions->'cashier'='true'::jsonb);$new$;
  if position(old_fragment in d)=0 then
    raise exception 'Cashier PIN roster filter changed; review this migration';
  end if;
  execute replace(d,old_fragment,new_fragment);

  d := pg_get_functiondef('private.cashier_pin_context(uuid)'::regprocedure);
  old_fragment := $old$and coalesce(p.locked_until,'-infinity')<clock_timestamp())$old$;
  new_fragment := $new$and coalesce(p.locked_until,'-infinity')<clock_timestamp()
        and p.permissions->'cashier'='true'::jsonb)$new$;
  if position(old_fragment in d)=0 then
    raise exception 'Cashier PIN context filter changed; review this migration';
  end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
