begin;

-- Expose the existing owner-controlled terminal activation flag on the
-- authenticated cashier booking queue. This is display-only: the separate
-- record_cashier_installment RPC still enforces the flag and receipt evidence.
do $$
declare
  definition text;
  old_fragment text := $old$'scope','explicit_cashier_booking_management'$old$;
  new_fragment text := $new$'scope','explicit_cashier_booking_management',
    'terminal_manual_enabled',coalesce((select manual_enabled from private.card_terminal_runtime where singleton),false)$new$;
begin
  definition:=pg_get_functiondef('private.list_cashier_existing_bookings(uuid)'::regprocedure);
  if position('terminal_manual_enabled' in definition)>0 then
    return;
  end if;
  if position(old_fragment in definition)=0 or
     position(old_fragment in substr(definition,position(old_fragment in definition)+length(old_fragment)))>0 then
    raise exception 'Existing booking queue contract changed; review before exposing terminal readiness';
  end if;
  definition:=replace(definition,old_fragment,new_fragment);
  execute definition;
end
$$;

commit;
