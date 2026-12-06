begin;
-- Keep shift accounting on the net ledger amount; expose cash handed over and
-- change separately so reconciliation/reporting cannot mistake either for sales.
create or replace function private.cashier_shift_totals(p_shift uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare s public.business_cashier_shifts%rowtype;v_cash numeric;v_electronic numeric;v_movements numeric;
  tendered numeric;change_given numeric;collected numeric;tender_count bigint;missing_count bigint;
begin
 select * into strict s from public.business_cashier_shifts where shift_id=p_shift;
 if auth.uid() is null or not coalesce(private.can_cashier_branch(s.branch_id),false)
   or (s.cashier_id<>auth.uid() and private.active_staff_role() not in ('owner','manager')) then
   raise exception 'Shift access denied';
 end if;
 select coalesce(sum(case when event_type='sale' then amount else -amount end) filter(where method='cash'),0),
        coalesce(sum(case when event_type='sale' then amount else -amount end) filter(where method='electronic'),0)
   into v_cash,v_electronic from public.business_payment_events where shift_id=p_shift;
 select coalesce(sum(case when movement_type='deposit' then amount else -amount end),0)
   into v_movements from public.business_shift_cash_movements where shift_id=p_shift;
 select coalesce(sum(d.tendered_amount),0),coalesce(sum(d.change_amount),0),coalesce(sum(d.collected_amount),0),
        count(d.payment_id),count(*) filter(where e.event_type='sale' and e.method='cash' and d.payment_id is null)
   into tendered,change_given,collected,tender_count,missing_count
   from public.business_payment_events e left join private.cashier_cash_tender_details d using(payment_id)
  where e.shift_id=p_shift;
 return jsonb_build_object('shift_id',p_shift,'branch_id',s.branch_id,'status',s.status,
   'opening_cash',s.opening_cash,'cash_payments_net',v_cash,'electronic_payments_net',v_electronic,
   'cash_movements_net',v_movements,'cash_tendered_total',tendered,'change_given_total',change_given,
   'cash_collected_tender_total',collected,'cash_tender_records',tender_count,
   'cash_tender_missing_records',missing_count,
   'card_terminal_payments_net',(select coalesce(sum(case when event_type='sale' then amount else -amount end),0)
      from public.business_payment_events where shift_id=p_shift and method='card_terminal'),
   'expected_cash',s.opening_cash+v_cash+v_movements,'actual_cash',s.actual_cash,
   'difference',s.difference,'difference_reason',s.difference_reason);
end; $$;

-- Enrich only rows already selected by the established role/branch-filtered
-- owner report. Keep the original report function as the authorization gate.
alter function private.admin_console_data(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)
  rename to admin_console_data_before_cash_tender;
revoke all on function private.admin_console_data_before_cash_tender(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)
  from public,anon,authenticated,service_role;
create function private.admin_console_data(
 p_from_local timestamp without time zone,p_to_local timestamp without time zone,
 p_branch uuid,p_employee uuid,p_service text,p_method text,p_search text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare report jsonb;payment_rows jsonb;shift_rows jsonb;
begin
 report:=private.admin_console_data_before_cash_tender(p_from_local,p_to_local,p_branch,p_employee,p_service,p_method,p_search);
 if report->>'financial' is distinct from 'true' then return report; end if;
 select coalesce(jsonb_agg(case when d.payment_id is null then x.value else x.value||jsonb_build_object(
   'cash_tendered',d.tendered_amount,'cash_collected',d.collected_amount,'change_given',d.change_amount)
   end order by x.value->>'created_at'),'[]') into payment_rows
 from jsonb_array_elements(coalesce(report->'payments','[]'::jsonb)) x(value)
 left join private.cashier_cash_tender_details d on d.payment_id=(x.value->>'payment_id')::uuid;
 select coalesce(jsonb_agg(x.value||jsonb_build_object(
   'cash_tendered_total',t.tendered,'change_given_total',t.change_given,
   'cash_collected_tender_total',t.collected,'cash_tender_records',t.records,
   'cash_tender_missing_records',t.missing)
   order by x.ordinality),'[]') into shift_rows
 from jsonb_array_elements(coalesce(report->'shifts','[]'::jsonb)) with ordinality x(value,ordinality)
 cross join lateral (
   select coalesce(sum(d.tendered_amount),0) tendered,coalesce(sum(d.change_amount),0) change_given,
          coalesce(sum(d.collected_amount),0) collected,count(d.payment_id) records,
          count(*) filter(where e.event_type='sale' and e.method='cash' and d.payment_id is null) missing
     from public.business_payment_events e left join private.cashier_cash_tender_details d using(payment_id)
    where e.shift_id=(x.value->>'shift_id')::uuid
 ) t;
 return report||jsonb_build_object('payments',payment_rows,'shifts',shift_rows);
end; $$;
grant execute on function private.admin_console_data(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text) to authenticated;

-- Rebind the invoker RPC after the private function was renamed; keep its defaults.
create or replace function public.get_admin_console(
 p_from_local timestamp without time zone,p_to_local timestamp without time zone,
 p_branch uuid default null,p_employee uuid default null,p_service text default null,
 p_method text default null,p_search text default '')
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
 select private.admin_console_data(p_from_local,p_to_local,p_branch,p_employee,p_service,p_method,p_search)
$$;
revoke all on function public.get_admin_console(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)
 from public,anon;
grant execute on function public.get_admin_console(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text) to authenticated;
notify pgrst,'reload schema';
commit;
