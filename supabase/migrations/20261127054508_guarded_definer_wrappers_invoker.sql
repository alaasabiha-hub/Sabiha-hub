begin;

-- These public functions are delegators to non-exposed, fixed-search-path
-- SECURITY DEFINER helpers that enforce their own owner/cashier/employee
-- scope. Keep the definer boundary inside the guarded helper instead of also
-- elevating the public PostgREST wrapper.
do $$
declare
  target text;
  helper text;
  definition text;
  marker text;
  helper_oid regprocedure;
begin
  foreach target in array array[
    'public.get_cashier_cash_tender(text)',
    'public.get_cashier_checkout_state(uuid,uuid)',
    'public.get_owner_campaign_performance_for_branch(uuid,date,date)',
    'public.get_owner_inventory_purchase_summary(uuid,date,date)',
    'public.get_owner_operational_assistant_analytics(uuid,date,date)',
    'public.hr_completed_service_activity(timestamp with time zone,timestamp with time zone,uuid)',
    'public.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid)',
    'public.owner_marketing_audience_preview(jsonb)',
    'public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)'
  ] loop
    helper := replace(target,'public.','private.');
    if helper like 'private.get_owner_%' then
      helper := replace(helper,'private.get_owner_','private.owner_');
    end if;
    helper_oid := helper::regprocedure;
    select pg_get_functiondef(helper_oid) into definition;
    if not (select prosecdef and 'search_path=pg_catalog'=any(proconfig)
            from pg_proc where oid=helper_oid) then
      raise exception 'Guarded private helper is not SECURITY DEFINER with fixed search_path: %',helper;
    end if;
    marker := case
      when helper='private.get_cashier_checkout_state(uuid,uuid)' then 'private.get_cashier_checkout_state_before_installments'
      when helper like 'private.get_cashier_%' then 'private.cashier_cart_actor'
      when helper='private.owner_marketing_audience_preview(jsonb)' then 'Owner access required'
      when helper like 'private.owner_%' then 'private.active_staff_role'
      when helper like 'private.hr_completed_service_activity%' then 'Own HR records only'
      when helper like 'private.operational_commission_report%' then 'Current owner session required'
      when helper like 'private.record_owner_payroll_branch_allocation%' then 'private.active_staff_role'
      else null end;
    if marker is null or position(marker in definition)=0 then
      raise exception 'Expected actor-scope guard not found in helper: %',helper;
    end if;
  end loop;
end;
$$;

-- Owner AI analytics combines two independently owner-gated helpers.
do $$
begin
  if not (select prosecdef and 'search_path=pg_catalog'=any(proconfig)
      and position('private.active_staff_role' in pg_get_functiondef(oid))>0
      from pg_proc where oid='private.owner_customer_lifecycle_metrics(uuid,date)'::regprocedure) then
    raise exception 'Customer lifecycle helper lost its owner guard';
  end if;
end;
$$;

revoke execute on function private.get_cashier_cash_tender(text),
  private.get_cashier_checkout_state(uuid,uuid),
  private.owner_campaign_performance_for_branch(uuid,date,date),
  private.owner_inventory_purchase_summary(uuid,date,date),
  private.owner_operational_assistant_analytics(uuid,date,date),
  private.owner_customer_lifecycle_metrics(uuid,date),
  private.hr_completed_service_activity(timestamp with time zone,timestamp with time zone,uuid),
  private.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid),
  private.owner_marketing_audience_preview(jsonb),
  private.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)
  from public,anon;
grant execute on function private.get_cashier_cash_tender(text),
  private.get_cashier_checkout_state(uuid,uuid),
  private.owner_campaign_performance_for_branch(uuid,date,date),
  private.owner_inventory_purchase_summary(uuid,date,date),
  private.owner_operational_assistant_analytics(uuid,date,date),
  private.owner_customer_lifecycle_metrics(uuid,date),
  private.hr_completed_service_activity(timestamp with time zone,timestamp with time zone,uuid),
  private.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid),
  private.owner_marketing_audience_preview(jsonb),
  private.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)
  to authenticated;

alter function public.get_cashier_cash_tender(text) security invoker;
alter function public.get_cashier_checkout_state(uuid,uuid) security invoker;
alter function public.get_owner_campaign_performance_for_branch(uuid,date,date) security invoker;
alter function public.get_owner_inventory_purchase_summary(uuid,date,date) security invoker;
alter function public.get_owner_operational_assistant_analytics(uuid,date,date) security invoker;
alter function public.hr_completed_service_activity(timestamp with time zone,timestamp with time zone,uuid) security invoker;
alter function public.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid) security invoker;
alter function public.owner_marketing_audience_preview(jsonb) security invoker;
alter function public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text) security invoker;

revoke execute on function public.get_cashier_cash_tender(text),
  public.get_cashier_checkout_state(uuid,uuid),
  public.get_owner_campaign_performance_for_branch(uuid,date,date),
  public.get_owner_inventory_purchase_summary(uuid,date,date),
  public.get_owner_operational_assistant_analytics(uuid,date,date),
  public.hr_completed_service_activity(timestamp with time zone,timestamp with time zone,uuid),
  public.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid),
  public.owner_marketing_audience_preview(jsonb),
  public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)
  from public,anon;
grant execute on function public.get_cashier_cash_tender(text),
  public.get_cashier_checkout_state(uuid,uuid),
  public.get_owner_campaign_performance_for_branch(uuid,date,date),
  public.get_owner_inventory_purchase_summary(uuid,date,date),
  public.get_owner_operational_assistant_analytics(uuid,date,date),
  public.hr_completed_service_activity(timestamp with time zone,timestamp with time zone,uuid),
  public.operational_commission_report(timestamp with time zone,timestamp with time zone,uuid,uuid),
  public.owner_marketing_audience_preview(jsonb),
  public.record_owner_payroll_branch_allocation(uuid,uuid,jsonb,text)
  to authenticated;

notify pgrst,'reload schema';
commit;
