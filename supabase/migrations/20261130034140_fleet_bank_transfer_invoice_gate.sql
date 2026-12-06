begin;
-- Do not leave a bank-transfer company invoice in an untracked, unpaid state.
-- The existing contract enum supports this business term, but this release
-- deliberately blocks invoice issue until owner-reviewed transfer evidence is
-- available. Cash, card terminal and approved credit terms remain unchanged.
do $$
declare definition text; marker text; replacement text;
begin
 definition:=pg_get_functiondef('private.issue_cashier_mixed_invoice(uuid,uuid,uuid,integer,integer,timestamp with time zone)'::regprocedure);
 marker:=$marker$if exists(select 1 from private.cashier_fleet_draft_bindings fb where fb.draft_id=p_draft) then current_quote:=private.quote_cashier_fleet_draft(p_branch,p_draft,current_quote,case when p_start is null then private.fleet_current_business_day(p_branch) else (p_start at time zone (select time_zone from public.business_branches where branch_id=p_branch))::date end);end if;$marker$;
 if position(marker in definition)=0 then raise exception 'Fleet cashier repricing point changed; refusing to weaken invoice safety'; end if;
 replacement:=marker||E'\nif current_quote#>>''{fleet_contract_snapshot,payment_method}''=''bank_transfer'' then\n raise exception ''Company bank-transfer terms require owner-reviewed transfer evidence; no invoice or payment was issued'' using errcode=''55000'';\nend if;';
 definition:=replace(definition,marker,replacement);
 execute definition;
end $$;
notify pgrst,'reload schema';
commit;
