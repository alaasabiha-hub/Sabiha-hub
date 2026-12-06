begin;

-- The owner UI sends explicit false values for disabled capabilities. Allow a
-- false cashier bit only when another supported capability (such as manager
-- discount approval) is enabled; the dedicated login guard remains in place.
do $$
declare d text; old_fragment text; new_fragment text;
begin
  d := pg_get_functiondef('private.cashier_pin_owner_apply(uuid,text,uuid,text,jsonb)'::regprocedure);
  old_fragment := $old$where (key='cashier' and value<>'true'::jsonb)
            or (key not in($old$;
  new_fragment := $new$where (key not in($new$;
  if position(old_fragment in d)=0 then
    raise exception 'PIN permission allowlist changed; review approval-only capability handling';
  end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
