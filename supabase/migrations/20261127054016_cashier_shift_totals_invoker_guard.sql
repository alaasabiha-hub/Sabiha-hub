begin;

-- The public RPC is used by cashiers and owners, so retain its authenticated
-- API while removing SECURITY DEFINER from the exposed public entry point.
-- The private calculator remains SECURITY DEFINER because it reads the sealed
-- ledger, but it now repeats the same actor/branch guard as the shift RLS rule
-- before doing any calculations. This makes granting its EXECUTE privilege to
-- authenticated safe even if it is called directly from SQL.
do $$
declare
  definition text;
  old_start text;
  new_start text;
begin
  definition := pg_get_functiondef('private.cashier_shift_totals(uuid)'::regprocedure);
  old_start := E'begin\n  base:=private.cashier_shift_totals_before_installments(p_shift);';
  new_start := E'begin\n  select * into strict s from public.business_cashier_shifts where shift_id=p_shift;\n'
    || E'  if auth.uid() is null\n'
    || E'    or not coalesce(private.can_cashier_branch(s.branch_id),false)\n'
    || E'    or (s.cashier_id<>auth.uid()\n'
    || E'      and private.active_staff_role()<>''owner''\n'
    || E'      and not coalesce(private.can_manage_finance_branch(s.branch_id,false),false)) then\n'
    || E'    raise exception ''Shift access denied'' using errcode=''42501'';\n'
    || E'  end if;\n'
    || E'  base:=private.cashier_shift_totals_before_installments(p_shift);';
  if position(old_start in definition)=0 then
    raise exception 'Unexpected cashier shift totals definition; review before changing it';
  end if;
  execute replace(definition,old_start,new_start);
end;
$$;

revoke all on function private.cashier_shift_totals(uuid) from public,anon,authenticated,service_role;
grant execute on function private.cashier_shift_totals(uuid) to authenticated;

alter function public.cashier_shift_totals(uuid) security invoker;
revoke all on function public.cashier_shift_totals(uuid) from public,anon;
grant execute on function public.cashier_shift_totals(uuid) to authenticated;

notify pgrst,'reload schema';
commit;
