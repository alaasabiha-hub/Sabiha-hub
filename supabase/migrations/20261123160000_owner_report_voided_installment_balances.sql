begin;

-- Owner installment balances are net of collection returns. A voided invoice
-- remains in its audit/return history but is not shown as an open receivable.
do $$
declare source text; changed text; old_query text; new_query text;
begin
 source:=pg_get_functiondef('private.admin_console_data(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)'::regprocedure);
 old_query:=$old$select coalesce(jsonb_agg(jsonb_build_object('invoice_id',q.invoice_id,'collected',q.collected,
    'remaining',greatest(q.due-q.collected,0),'payment_status',case when q.collected=0 then 'unpaid' when q.collected<q.due then 'partially_paid' else 'paid' end)),'[]'::jsonb),
    coalesce(sum(greatest(q.due-q.collected,0)) filter(where q.collected<q.due),0)
    into balances,outstanding_parts from (select x.invoice_id,private.cashier_invoice_payable(x.invoice_id) due,sum(x.amount) collected
      from private.cashier_invoice_payment_parts x where x.branch_id=any(branch_scope) group by x.invoice_id) q;$old$;
 new_query:=$new$select coalesce(jsonb_agg(jsonb_build_object('invoice_id',q.invoice_id,
    'collected',case when q.status='void' then 0 else q.collected end,
    'remaining',case when q.status='void' then 0 else greatest(q.due-q.collected,0) end,
    'payment_status',case when q.status='void' then 'cancelled' when q.collected=0 then 'unpaid' when q.collected<q.due then 'partially_paid' else 'paid' end)),'[]'::jsonb),
    coalesce(sum(case when q.status='void' then 0 else greatest(q.due-q.collected,0) end) filter(where q.status<>'void' and q.collected<q.due),0)
    into balances,outstanding_parts from (select x.invoice_id,private.cashier_invoice_payable(x.invoice_id) due,
      greatest(sum(x.amount)-coalesce(r.returned,0),0) collected,i.status
      from private.cashier_invoice_payment_parts x join public.business_invoices i using(invoice_id)
      left join (select invoice_id,sum(amount) returned from public.business_payment_events where event_type='collection_refund' group by invoice_id) r using(invoice_id)
      where x.branch_id=any(branch_scope) group by x.invoice_id,i.status,r.returned) q;$new$;
 if position(old_query in source)=0 then raise exception 'Owner installment balance query shape changed'; end if;
 changed:=replace(source,old_query,new_query);
 if position('''installment_outstanding'',outstanding_parts+collection_refund_cash+collection_refund_card,' in changed)=0 then
  raise exception 'Owner installment outstanding field shape changed';
 end if;
 changed:=replace(changed,'''installment_outstanding'',outstanding_parts+collection_refund_cash+collection_refund_card,','''installment_outstanding'',outstanding_parts,');
 execute changed;
end$$;

commit;
