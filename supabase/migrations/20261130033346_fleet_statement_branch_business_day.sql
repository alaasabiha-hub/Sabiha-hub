begin;
do $$
declare definition text; marker text; replacement text;
begin
 definition:=pg_get_functiondef('private.get_fleet_receivable_context()'::regprocedure);
 marker:='''due_days'',a.due_days,''credit_limit_egp'',a.credit_limit_egp,''currency'',''EGP'')';
 replacement:='''due_days'',a.due_days,''credit_limit_egp'',a.credit_limit_egp,''business_day'',private.fleet_current_business_day(a.branch_id),''currency'',''EGP'')';
 if position(marker in definition)=0 then raise exception 'Fleet owner account context marker changed'; end if;
 definition:=replace(definition,marker,replacement);
 execute definition;
end $$;
notify pgrst,'reload schema';
commit;
