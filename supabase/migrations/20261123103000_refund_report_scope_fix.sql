begin;

-- Keep installment refund deductions aligned to the same branch, employee,
-- service, tender and search filters as the owner report being displayed.
do $$
declare source text; changed text;
begin
  source:=pg_get_functiondef('private.admin_console_data(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)'::regprocedure);
  changed:=replace(source,
    'from public.business_payment_events e where e.event_type=''refund'' and e.created_at>=lo and e.created_at<hi and exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id)',
    'from public.business_payment_events e join public.business_invoices i using(invoice_id) where e.event_type=''refund'' and i.branch_id=any(branch_scope) and e.created_at>=lo and e.created_at<hi and exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id) and (p_employee is null or e.actor_id=p_employee) and (p_service is null or i.service_name=p_service or private.cashier_invoice_matches_service(e.invoice_id,p_service)) and (p_method is null or e.method=case when p_method=''electronic'' then ''card_terminal'' else p_method end) and (coalesce(p_search,'''')='''' or strpos(lower(e.invoice_id||'' ''||coalesce(i.display_number,'''')),lower(p_search))>0)');
  if changed=source then
    if source not like '%i.branch_id=any(branch_scope)%' then raise exception 'Could not scope installment refund report amounts'; end if;
  else execute changed; end if;
end$$;

commit;
