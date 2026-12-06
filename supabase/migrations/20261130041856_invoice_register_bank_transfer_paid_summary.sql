begin;
do $$declare d text; old_marker text; new_marker text;begin
 d:=pg_get_functiondef('private.invoice_snapshot(text)'::regprocedure);
 d:=replace(d,'declare snapshot jsonb; appointments jsonb;','declare snapshot jsonb; appointments jsonb; sale public.business_payment_events; refunded numeric:=0;');
 old_marker:=$m$  if jsonb_array_length(appointments)=0 then return snapshot; end if;$m$;
 new_marker:=$m$  select * into sale from public.business_payment_events where invoice_id=p_invoice and event_type='sale';
  if found then
   select coalesce(sum(amount),0) into refunded from public.business_payment_events where invoice_id=p_invoice and event_type='refund';
   snapshot:=snapshot||jsonb_build_object(
    'payment_status',case when snapshot->>'status'='void' then 'cancelled' when refunded>0 and refunded>=sale.amount then 'refunded' when refunded>0 then 'partially_refunded' else 'paid' end,
    'payment_method',sale.method,'collected_amount',sale.amount,'net_collected',sale.amount-refunded,'remaining_amount',0);
  end if;
  if jsonb_array_length(appointments)=0 then return snapshot; end if;$m$;
 if position(old_marker in d)=0 then raise exception 'Invoice snapshot contract changed; refusing to misreport transfer settlement'; end if;
 execute replace(d,old_marker,new_marker);
end$$;
notify pgrst,'reload schema';
commit;
