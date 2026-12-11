-- Inventory availability is operational state, not a price/classification
-- term. The cashier quote includes the current inventory policy and shortage
-- snapshot for review, but stock can change between that review and the
-- atomic service checkout. The product issuer already ignores these two
-- volatile fields and enforces the live policy/stock under catalog row locks.
-- Keep service checkout consistent while preserving all monetary, tax,
-- vehicle-class, fleet-contract and service-price comparisons.
do $$
declare
  definition text;
  stale_guard text;
  corrected_guard text;
begin
  definition := pg_get_functiondef(
    'private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure
  );

  stale_guard := 'if((current_quote-''as_of'')#-''{fleet_contract_snapshot,effective_on}'')is distinct from((d.quote-''as_of'')#-''{fleet_contract_snapshot,effective_on}'')then raise exception ''Prices, stock or classification changed; save and confirm again''using errcode=''55000'';end if;';
  corrected_guard := 'if(((current_quote-''as_of''-''inventory_policy''-''inventory_shortages'')#-''{fleet_contract_snapshot,effective_on}'')is distinct from((d.quote-''as_of''-''inventory_policy''-''inventory_shortages'')#-''{fleet_contract_snapshot,effective_on}''))then raise exception ''Prices, stock or classification changed; save and confirm again''using errcode=''55000'';end if;';

  if position(corrected_guard in definition) > 0 then
    raise notice 'Mixed-service quote guard already ignores live inventory drift';
    return;
  end if;
  if position(stale_guard in definition) = 0 then
    raise exception 'Expected mixed-service quote guard was not found; refusing to patch an unknown function version';
  end if;

  definition := replace(definition, stale_guard, corrected_guard);
  execute definition;
end
$$;

notify pgrst, 'reload schema';
