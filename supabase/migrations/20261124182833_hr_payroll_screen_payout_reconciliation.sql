begin;

-- Keep the authorized HR payroll reader aligned with the append-only payout
-- ledger. Employee calls still resolve only their own staff_id; owner calls use
-- the already owner-checked selected staff identity in hr_api.
do $$
declare
  definition text;
  old_fragment text := $old$'payroll',(select coalesce(jsonb_agg(to_jsonb(x) order by from_date desc),'[]') from private.hr_payroll x where staff_id=s))$old$;
  new_fragment text := $new$'payroll',(select coalesce(jsonb_agg(to_jsonb(x)||jsonb_build_object(
   'paid_amount',coalesce((select sum(p.amount) from private.owner_payroll_payouts p
     where p.payroll_id=x.id and p.staff_id=x.staff_id),0),
   'remaining_amount',greatest(coalesce((x.snapshot->>'net')::numeric,0)-coalesce(
     (select sum(p.amount) from private.owner_payroll_payouts p
       where p.payroll_id=x.id and p.staff_id=x.staff_id),0),0))
   order by from_date desc),'[]') from private.hr_payroll x where staff_id=s))$new$;
begin
  definition := pg_get_functiondef('private.hr_execute(text,jsonb)'::regprocedure);
  if position(old_fragment in definition) = 0 then
    raise exception 'HR payroll reader changed; review payout reconciliation';
  end if;
  execute replace(definition, old_fragment, new_fragment);
end
$$;

notify pgrst, 'reload schema';
commit;
