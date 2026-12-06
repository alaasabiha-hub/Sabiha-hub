begin;
-- The public PostgREST wrappers execute only their guarded SECURITY DEFINER
-- implementations; callers do not receive EXECUTE on private helpers.
create or replace function public.confirm_cashier_cash_payment_with_tender(
  p_request uuid,p_shift uuid,p_invoice text,p_cash_tendered numeric,
  p_expected_payable numeric,p_credit_version text
) returns jsonb language sql security definer set search_path=pg_catalog as $$
  select private.confirm_cashier_cash_payment_with_tender($1,$2,$3,$4,$5,$6)
$$;
create or replace function public.get_cashier_cash_tender(p_invoice text)
returns jsonb language sql security definer set search_path=pg_catalog as $$
  select private.get_cashier_cash_tender($1)
$$;
alter function private.get_cashier_cash_tender(text) volatile;
revoke all on function public.confirm_cashier_cash_payment_with_tender(uuid,uuid,text,numeric,numeric,text),
  public.get_cashier_cash_tender(text) from public,anon,service_role;
grant execute on function public.confirm_cashier_cash_payment_with_tender(uuid,uuid,text,numeric,numeric,text),
  public.get_cashier_cash_tender(text) to authenticated;
notify pgrst,'reload schema';
commit;
