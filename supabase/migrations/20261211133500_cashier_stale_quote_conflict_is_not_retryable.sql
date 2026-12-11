begin;

-- A reviewed quote becoming stale is a business conflict, not a Postgres
-- serialization failure. SQLSTATE 40001 makes PostgREST retry the entire RPC
-- repeatedly; use 55000 so the cashier receives the conflict immediately and
-- can refresh/review the quote without repeating a financial operation.
do $$
declare
  definition text;
  stale_guard text;
  corrected_guard text;
begin
  definition := pg_get_functiondef(
    'private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure
  );

  stale_guard := 'if((current_quote-''as_of'')#-''{fleet_contract_snapshot,effective_on}'')is distinct from((d.quote-''as_of'')#-''{fleet_contract_snapshot,effective_on}'')then raise exception ''Prices, stock or classification changed; save and confirm again''using errcode=''40001'';end if;';
  corrected_guard := replace(stale_guard, '40001', '55000');

  if position(corrected_guard in definition) > 0 then
    raise notice 'Cashier stale quote conflict is already non-retryable';
    return;
  end if;
  if position(stale_guard in definition) = 0 then
    raise exception 'Expected cashier stale-quote guard was not found; refusing to patch an unknown function version';
  end if;

  definition := replace(definition, stale_guard, corrected_guard);
  execute definition;
end
$$;

notify pgrst, 'reload schema';
commit;
