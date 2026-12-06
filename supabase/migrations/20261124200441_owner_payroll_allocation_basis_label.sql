begin;

-- Keep the owner report label in sync with the audited override, which now
-- independently replaces both base salary and net payroll adjustments.
do $$
declare
  definition text;
  old_label text := 'Recorded attendance minutes by branch; service commissions by service branch; owner overrides replace the salary base allocation only';
  new_label text := 'Recorded attendance minutes by branch; service commissions by service branch; owner overrides replace base salary and net adjustment allocations';
begin
  definition := pg_get_functiondef(
    'private.owner_finance_branch_payroll_allocation(uuid,date,date)'::regprocedure
  );
  if position(old_label in definition) = 0 then
    if position(new_label in definition) > 0 then return; end if;
    raise exception 'Unexpected payroll allocation basis label';
  end if;
  execute replace(definition, old_label, new_label);
end $$;

notify pgrst, 'reload schema';
commit;
