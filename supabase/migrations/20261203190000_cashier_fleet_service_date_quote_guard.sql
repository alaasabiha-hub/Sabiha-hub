begin;

-- A fleet invoice quote is re-resolved for the chosen service appointment.
-- Keep that service-date snapshot in the invoice, while comparing every
-- monetary/security term against the saved quote. The effective date itself
-- is the selected appointment context, so it may differ when the contract
-- rate and all other reviewed terms remain unchanged.
do $$
declare
  d text;
  old text;
  replacement text;
begin
  d := pg_get_functiondef(
    'private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure
  );
  old := 'if(current_quote-''as_of'')is distinct from(d.quote-''as_of'')then raise exception ''Prices, stock or classification changed; save and confirm again''using errcode=''40001'';end if;';
  replacement := 'if((current_quote-''as_of'')#-''{fleet_contract_snapshot,effective_on}'')is distinct from((d.quote-''as_of'')#-''{fleet_contract_snapshot,effective_on}'')then raise exception ''Prices, stock or classification changed; save and confirm again''using errcode=''40001'';end if;';

  if position('fleet_contract_snapshot,effective_on' in d) > 0 then
    raise notice 'Fleet service-date comparison is already installed';
    return;
  end if;
  if position(old in d) = 0 or position('quote_cashier_fleet_draft' in d) = 0 then
    raise exception 'Cashier fleet quote guard did not match the expected reviewed function';
  end if;
  d := replace(d, old, replacement);
  execute d;
end
$$;

notify pgrst, 'reload schema';
commit;
