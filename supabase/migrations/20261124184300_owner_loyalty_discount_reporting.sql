begin;

-- Preserve the existing owner/manager role and branch filters as the sole
-- invoice selector. Enrich only invoice rows already returned by that reader.
alter function private.admin_console_data(
  timestamp without time zone, timestamp without time zone, uuid, uuid, text, text, text
) rename to admin_console_data_before_loyalty_discount_reporting;
revoke all on function private.admin_console_data_before_loyalty_discount_reporting(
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
) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare
  result jsonb;
  enriched_invoices jsonb;
  financial_summary jsonb;
  manual_discount numeric;
  before_discount numeric;
  loyalty_points bigint;
  loyalty_gross numeric;
  loyalty_payable numeric;
begin
  result := private.admin_console_data_before_loyalty_discount_reporting(
    p_from_local, p_to_local, p_branch, p_employee, p_service, p_method, p_search
  );
  if result->>'financial' is distinct from 'true' then return result; end if;

  -- The posting snapshot is immutable and created by the trusted issue path.
  -- Never find invoices independently here: use only IDs in the already
  -- authorized, branch/employee-filtered report payload.
  select coalesce(jsonb_agg(
    x.value || jsonb_build_object(
      'manual_discount', coalesce((x.value->>'discount')::numeric, 0),
      'loyalty_points_redeemed', coalesce(lp.points, 0),
      'loyalty_gross_discount', coalesce(lp.gross_discount, 0),
      'loyalty_payable_discount', coalesce(lp.payable_discount, 0)
    ) order by x.ordinality
  ), '[]'::jsonb)
  into enriched_invoices
  from jsonb_array_elements(coalesce(result->'invoices', '[]'::jsonb))
    with ordinality x(value, ordinality)
  left join lateral (
    select
      case when posting.quote->>'loyalty_points' ~ '^[0-9]{1,18}$'
        then (posting.quote->>'loyalty_points')::bigint else 0 end as points,
      case when posting.quote->>'loyalty_gross_discount_exact' ~ '^[0-9]+(\.[0-9]+)?$'
        then (posting.quote->>'loyalty_gross_discount_exact')::numeric else 0 end as gross_discount,
      case when posting.quote->>'loyalty_payable_reduction' ~ '^[0-9]+(\.[0-9]+)?$'
        then (posting.quote->>'loyalty_payable_reduction')::numeric else 0 end as payable_discount
    from private.cashier_invoice_postings posting
    where posting.invoice_id = x.value->>'invoice_id'
    limit 1
  ) lp on true;

  select
    coalesce(sum((invoice->>'loyalty_points_redeemed')::bigint), 0),
    coalesce(sum((invoice->>'loyalty_gross_discount')::numeric), 0),
    coalesce(sum((invoice->>'loyalty_payable_discount')::numeric), 0)
  into loyalty_points, loyalty_gross, loyalty_payable
  from jsonb_array_elements(enriched_invoices) invoice
  where invoice->>'status' = 'active';

  financial_summary := coalesce(result->'report', '{}'::jsonb);
  manual_discount := coalesce((financial_summary->>'discounts')::numeric, 0);
  before_discount := coalesce((financial_summary->>'billed_before_discount')::numeric, 0);

  financial_summary := financial_summary || jsonb_build_object(
    'manual_discounts', manual_discount,
    'loyalty_points_redeemed', loyalty_points,
    'loyalty_discount_gross', loyalty_gross,
    'loyalty_discount_payable', loyalty_payable,
    'discounts', manual_discount + loyalty_payable,
    'billed_before_discount', before_discount,
    'discounts_include_loyalty', true,
    'loyalty_discount_is_separate_from_manual', true
  );

  return jsonb_set(result, '{invoices}', enriched_invoices, false)
    || jsonb_build_object('report', financial_summary);
end
$$;

revoke all on function private.admin_console_data(
  timestamp without time zone, timestamp without time zone, uuid, uuid, text, text, text
) from public, anon, authenticated, service_role;
grant execute on function private.admin_console_data(
  timestamp without time zone, timestamp without time zone, uuid, uuid, text, text, text
) to authenticated;

notify pgrst, 'reload schema';
commit;
