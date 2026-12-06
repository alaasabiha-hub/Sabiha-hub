begin;

-- A deliberately stopped recurring expense leaves its future occurrence rows
-- as audited `void` records. Those records are not missing installments and
-- must not make the period's expense coverage appear incomplete. Keep the
-- absence check for occurrences that were never materialized at all.
do $$
declare
  function_definition text;
  old_fragment text := $old$
      where e.recurrence_group=x.recurrence_group and e.expense_date=x.expense_date
        and e.status<>'void');$old$;
  new_fragment text := $new$
      where e.recurrence_group=x.recurrence_group and e.expense_date=x.expense_date);$new$;
begin
  select pg_get_functiondef(
    'private.owner_finance_profit_assessment(uuid,date,date)'::regprocedure
  ) into function_definition;

  if function_definition is null
     or length(function_definition)-length(replace(function_definition,old_fragment,''))
        <> length(old_fragment) then
    raise exception 'Expected exactly one recurring occurrence void-filter in owner finance assessment';
  end if;

  execute replace(function_definition,old_fragment,new_fragment);

  select pg_get_functiondef(
    'private.owner_finance_profit_assessment(uuid,date,date)'::regprocedure
  ) into function_definition;
  if position(new_fragment in function_definition)=0 then
    raise exception 'Owner finance assessment patch verification failed';
  end if;
end
$$;

notify pgrst,'reload schema';
commit;
