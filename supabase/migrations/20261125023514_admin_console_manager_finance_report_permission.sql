begin;

-- Managers keep their branch-scoped operational console, but the manager role
-- alone is not a financial-report permission. Preserve the established
-- branch/employee/service filters, then fail closed on financial payloads for
-- managers without the independent financial_reports capability.
alter function private.admin_console_data(
  timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text
) rename to admin_console_data_before_manager_finance_permission;
revoke all on function private.admin_console_data_before_manager_finance_permission(
  timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text
) from public,anon,authenticated,service_role;

create function private.admin_console_data(
  p_from_local timestamp without time zone,
  p_to_local timestamp without time zone,
  p_branch uuid,
  p_employee uuid,
  p_service text,
  p_method text,
  p_search text
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
  result:=private.admin_console_data_before_manager_finance_permission(
    p_from_local,p_to_local,p_branch,p_employee,p_service,p_method,p_search
  );
  if result->>'role'='manager' and not exists(
    select 1 from public.staff_profiles s
    where s.user_id=auth.uid() and s.is_active
      and s.permissions->>'financial_reports'='true'
  ) then
    return result||jsonb_build_object(
      'financial',false,
      'invoices','[]'::jsonb,
      'payments','[]'::jsonb,
      'shifts','[]'::jsonb,
      'report',null,
      'installment_collections','[]'::jsonb,
      'invoice_payment_balances','[]'::jsonb,
      'installment_collections_total',null,
      'financial_access_basis','explicit_manager_financial_reports_permission_required'
    );
  end if;
  return result;
end $$;
revoke all on function private.admin_console_data(
  timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text
) from public,anon,authenticated,service_role;
grant execute on function private.admin_console_data(
  timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text
) to authenticated;

-- Rebind the public endpoint by name to the guarded private wrapper.
create or replace function public.get_admin_console(
  p_from_local timestamp without time zone,
  p_to_local timestamp without time zone,
  p_branch uuid default null,
  p_employee uuid default null,
  p_service text default null,
  p_method text default null,
  p_search text default ''
) returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.admin_console_data(
    p_from_local,p_to_local,p_branch,p_employee,p_service,p_method,p_search
  )
$$;
revoke all on function public.get_admin_console(
  timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text
) from public,anon;
grant execute on function public.get_admin_console(
  timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text
) to authenticated;

notify pgrst,'reload schema';
commit;
