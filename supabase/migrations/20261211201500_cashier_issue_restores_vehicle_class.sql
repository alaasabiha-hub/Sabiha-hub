-- Rebuild the cashier quote in the checkout request's transaction using the
-- class already reviewed and saved on the draft. PostgREST starts each RPC in
-- a fresh transaction, so a request-local class setting from quote-save does
-- not survive into invoice issuance.
do $$
declare
  definition text;
  old_context text;
  new_context text;
begin
  definition := pg_get_functiondef(
    'private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure
  );
  old_context := $old$perform set_config('app.sabiha_cashier_vehicle_id',coalesce(b.car_id::text,''),true);
current_quote:=private.quote_cashier_cart_reviewed(p_branch,d.payload->'items',d.payload->>'discount_mode',(d.payload->>'discount_value')::numeric);$old$;
  new_context := $new$perform set_config('app.sabiha_cashier_vehicle_id',coalesce(b.car_id::text,''),true);
perform set_config('app.sabiha_cashier_vehicle_class_code',coalesce(d.payload->>'vehicle_class_code',''),true);
current_quote:=private.quote_cashier_cart_reviewed(p_branch,d.payload->'items',d.payload->>'discount_mode',(d.payload->>'discount_value')::numeric);$new$;

  if position(new_context in definition) > 0 then
    raise notice 'Cashier issue already restores the reviewed vehicle class';
    return;
  end if;
  if position(old_context in definition) = 0 then
    raise exception 'Expected cashier quote context was not found; refusing to patch an unknown function version';
  end if;

  definition := replace(definition, old_context, new_context);
  execute definition;
end
$$;

notify pgrst, 'reload schema';
