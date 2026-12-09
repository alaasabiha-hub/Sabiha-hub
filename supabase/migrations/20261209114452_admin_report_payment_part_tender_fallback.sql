begin;

-- New cashier checkouts persist tendered cash and change in the immutable
-- cashier_invoice_payment_parts ledger. Older report enrichment only looked
-- at cashier_cash_tender_details, which made valid new-flow exports show
-- "Not recorded" and mark those cash payments missing during shift review.
-- Keep the established role/branch-filtered report as the authorization gate,
-- and enrich only rows already returned by that gate.
alter function private.admin_console_data(
  timestamp without time zone, timestamp without time zone, uuid, uuid, text, text, text
) rename to admin_console_data_before_payment_part_tender;
revoke all on function private.admin_console_data_before_payment_part_tender(
  timestamp without time zone, timestamp without time zone, uuid, uuid, text, text, text
) from public, anon, authenticated, service_role;

create function private.admin_console_data(
  p_from_local timestamp without time zone,
  p_to_local timestamp without time zone,
  p_branch uuid,
  p_employee uuid,
  p_service text,
  p_method text,
  p_search text
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog
as $$
declare
  report jsonb;
  payment_rows jsonb;
  shift_rows jsonb;
begin
  report := private.admin_console_data_before_payment_part_tender(
    p_from_local, p_to_local, p_branch, p_employee, p_service, p_method, p_search
  );
  if report->>'financial' is distinct from 'true' then
    return report;
  end if;

  select coalesce(jsonb_agg(
    case
      when d.payment_id is not null or p.request_id is not null then x.value || jsonb_build_object(
        'cash_tendered', coalesce(d.tendered_amount, p.cash_tendered),
        'cash_collected', coalesce(d.collected_amount, p.amount),
        'change_given', coalesce(d.change_amount, p.change_amount)
      )
      else x.value
    end order by x.ordinality
  ), '[]'::jsonb)
  into payment_rows
  from jsonb_array_elements(coalesce(report->'payments', '[]'::jsonb))
    with ordinality x(value, ordinality)
  left join private.cashier_cash_tender_details d
    on d.payment_id = (x.value->>'payment_id')::uuid
  left join private.cashier_invoice_payment_parts p
    on p.request_id = (x.value->>'payment_id')::uuid
   and p.invoice_id = (x.value->>'invoice_id')::uuid
   and p.method = 'cash';

  select coalesce(jsonb_agg(
    x.value || jsonb_build_object(
      'cash_tendered_total', t.tendered,
      'change_given_total', t.change_given,
      'cash_collected_tender_total', t.collected,
      'cash_tender_records', t.records,
      'cash_tender_missing_records', t.missing
    ) order by x.ordinality
  ), '[]'::jsonb)
  into shift_rows
  from jsonb_array_elements(coalesce(report->'shifts', '[]'::jsonb))
    with ordinality x(value, ordinality)
  cross join lateral (
    select
      coalesce(sum(coalesce(d.tendered_amount, p.cash_tendered))
        filter (where e.event_type = 'sale' and e.method = 'cash'), 0) as tendered,
      coalesce(sum(coalesce(d.change_amount, p.change_amount))
        filter (where e.event_type = 'sale' and e.method = 'cash'), 0) as change_given,
      coalesce(sum(coalesce(d.collected_amount, p.amount))
        filter (where e.event_type = 'sale' and e.method = 'cash'), 0) as collected,
      count(*) filter (where e.event_type = 'sale' and e.method = 'cash'
        and (d.payment_id is not null or p.request_id is not null)) as records,
      count(*) filter (where e.event_type = 'sale' and e.method = 'cash'
        and d.payment_id is null and p.request_id is null) as missing
    from public.business_payment_events e
    left join private.cashier_cash_tender_details d using (payment_id)
    left join private.cashier_invoice_payment_parts p
      on p.request_id = e.payment_id and p.invoice_id = e.invoice_id and p.method = 'cash'
    where e.shift_id = (x.value->>'shift_id')::uuid
  ) t;

  return report || jsonb_build_object('payments', payment_rows, 'shifts', shift_rows);
end;
$$;
grant execute on function private.admin_console_data(
  timestamp without time zone, timestamp without time zone, uuid, uuid, text, text, text
) to authenticated;

create or replace function public.get_admin_console(
  p_from_local timestamp without time zone,
  p_to_local timestamp without time zone,
  p_branch uuid default null,
  p_employee uuid default null,
  p_service text default null,
  p_method text default null,
  p_search text default ''
)
returns jsonb
language sql
stable
security invoker
set search_path = pg_catalog
as $$
  select private.admin_console_data($1, $2, $3, $4, $5, $6, $7)
$$;
revoke all on function public.get_admin_console(
  timestamp without time zone, timestamp without time zone, uuid, uuid, text, text, text
) from public, anon;
grant execute on function public.get_admin_console(
  timestamp without time zone, timestamp without time zone, uuid, uuid, text, text, text
) to authenticated;

notify pgrst, 'reload schema';
commit;
