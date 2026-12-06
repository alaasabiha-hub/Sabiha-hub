begin;

-- Do not let a negative unassigned payroll adjustment cancel an unassigned
-- base salary when deciding whether branch profit can be confirmed. Each
-- unattributed component remains visible until it is separately allocated.
do $$
declare
  definition text;
  old_fragment text;
  new_fragment text;
begin
  definition:=pg_get_functiondef(
    'private.owner_finance_branch_payroll_allocation(uuid,date,date)'::regprocedure
  );
  old_fragment:=$old$+ coalesce((p.branch_allocation->>'unallocated_adjustments')::numeric,
          coalesce((p.snapshot->>'adjustments')::numeric,0))$old$;
  new_fragment:=$new$+ abs(coalesce((p.branch_allocation->>'unallocated_adjustments')::numeric,
          coalesce((p.snapshot->>'adjustments')::numeric,0)))$new$;
  if position(old_fragment in definition)=0 then
    raise exception 'Payroll unallocated adjustment source changed';
  end if;
  definition:=replace(definition,old_fragment,new_fragment);
  execute definition;
end $$;

notify pgrst,'reload schema';
commit;
