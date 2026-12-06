begin;

-- Enable the existing line-level partial-refund workflow for a fully settled
-- mixed sale. Each refund request is returned through one tender channel;
-- repeated requests can refund further lines through the other channel.
do $$
declare source text; changed text;
begin
  source:=pg_get_functiondef('private.preview_cashier_refund_lines(text,jsonb)'::regprocedure);
  changed:=replace(source,'pe.method in(''cash'',''card_terminal'')','pe.method in(''cash'',''card_terminal'',''mixed'')');
  if changed=source then raise exception 'Could not extend refund preview payment methods'; end if;
  execute changed;

  source:=pg_get_functiondef('private.refund_cashier_invoice_lines(uuid,uuid,text,jsonb,text)'::regprocedure);
  changed:=replace(source,
    'covered_zero boolean;collected_limit numeric;',
    'covered_zero boolean;collected_limit numeric;refund_method text;cash_collected numeric;card_collected numeric;channel_refunded numeric;');
  changed:=replace(changed,
    'sale.method not in(''cash'',''card_terminal'')',
    'sale.method not in(''cash'',''card_terminal'',''mixed'')');
  changed:=replace(changed,
    'collected_limit:=case when covered_zero then 0 else sale.amount end;',
    'collected_limit:=case when covered_zero then 0 else sale.amount end; refund_method:=case when sale.method=''mixed'' and exists(select 1 from private.card_terminal_refund_receipts where request_id=p_request) then ''card_terminal'' when sale.method=''mixed'' then ''cash'' else sale.method end;');
  changed:=replace(changed,
    'number:=nextval(''private.cashier_refund_reference_seq'');',
    'if amount>0 then if sale.method=''mixed'' then select coalesce(sum(pay.amount)filter(where pay.method=''cash''),0),coalesce(sum(pay.amount)filter(where pay.method=''card_terminal''),0) into cash_collected,card_collected from private.cashier_invoice_payment_parts pay where pay.invoice_id=p_invoice; elsif sale.method=''cash'' then cash_collected:=sale.amount;card_collected:=0; else cash_collected:=0;card_collected:=sale.amount;end if; select coalesce(sum(e.amount),0) into channel_refunded from public.business_payment_events e where e.invoice_id=p_invoice and e.event_type=''refund'' and e.method=refund_method; if refund_method=''cash'' and amount+channel_refunded>cash_collected then raise exception ''Refund exceeds collected cash channel''using errcode=''22023'';end if; if refund_method=''card_terminal'' and (amount+channel_refunded>card_collected or not exists(select 1 from private.card_terminal_refund_receipts c where c.request_id=p_request and c.invoice_id=p_invoice and c.shift_id=p_shift and c.actor_id=actor and c.amount=(select coalesce(sum((x->>''amount'')::numeric),0) from jsonb_array_elements(prepared) x) and c.creator_xid=txid_current())) then raise exception ''Verified refund exceeds collected card channel''using errcode=''22023'';end if; end if; number:=nextval(''private.cashier_refund_reference_seq'');');
  changed:=replace(changed,
    'values(p_request,p_shift,p_invoice,''refund'',sale.method,amount,actor,p_request)',
    'values(p_request,p_shift,p_invoice,''refund'',refund_method,amount,actor,p_request)');
  if changed=source then raise exception 'Could not extend mixed-sale refund workflow'; end if;
  if changed not like '%Refund exceeds collected cash channel%' or changed not like '%pay.invoice_id=p_invoice%' then
    raise exception 'Mixed refund channel safeguards are missing';
  end if;
  execute changed;
end$$;

-- The terminal evidence trigger originally focused on sale settlement. Keep
-- sale checks and require matching merchant receipt evidence for card refunds.
create or replace function private.guard_terminal_payment_evidence()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare due numeric; cash_sum numeric; card_sum numeric;
begin
  if new.event_type='refund' then
    if new.method='card_terminal' and exists(select 1 from private.card_terminal_refund_receipts c
      where c.payment_id=new.payment_id and c.invoice_id=new.invoice_id and c.shift_id=new.shift_id
        and c.actor_id=auth.uid() and c.creator_xid=txid_current() and c.amount=new.amount
        and c.request_id=new.refund_part_id) then return new; end if;
    if new.method='cash' then return new; end if;
    raise exception 'Exact cash or verified card refund receipt required' using errcode='42501';
  end if;
  if new.event_type<>'sale' or new.method not in('card_terminal','mixed') then return new; end if;
  if exists(select 1 from private.card_terminal_confirmations c where c.payment_id=new.payment_id
    and c.invoice_id=new.invoice_id and c.shift_id=new.shift_id and c.actor_id=auth.uid()
    and c.creator_xid=txid_current() and c.amount=new.amount) then return new; end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0)
    into cash_sum,card_sum from private.cashier_invoice_payment_parts where invoice_id=new.invoice_id;
  due:=private.cashier_invoice_payable(new.invoice_id);
  if new.method='card_terminal' and cash_sum=0 and card_sum=due and new.amount=due
    and exists(select 1 from private.cashier_invoice_payment_parts where request_id=new.payment_id and creator_xid=txid_current()) then return new; end if;
  if new.method='mixed' and cash_sum>0 and card_sum>0 and cash_sum+card_sum=due and new.amount=due
    and exists(select 1 from private.cashier_invoice_payment_parts where request_id=new.payment_id and creator_xid=txid_current()) then return new; end if;
  raise exception 'Exact terminal or installment proof required' using errcode='42501';
end$$;
revoke all on function private.guard_terminal_payment_evidence() from public,anon,authenticated,service_role;

-- A refund on an installment-backed invoice must reduce the channel that was
-- actually returned, rather than leaving gross cash/card totals untouched.
do $$
declare source text; changed text;
begin
  source:=pg_get_functiondef('private.cashier_shift_totals(uuid)'::regprocedure);
  changed:=replace(source,
    'records:=records+coalesce((select count(*) from private.cashier_invoice_payment_parts where shift_id=p_shift and method=''cash''),0);',
    'records:=records+coalesce((select count(*) from private.cashier_invoice_payment_parts where shift_id=p_shift and method=''cash''),0);'||chr(10)||
    ' v_cash:=v_cash-coalesce((select sum(e.amount) from public.business_payment_events e where e.shift_id=p_shift and e.event_type=''refund'' and e.method=''cash'' and exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id)),0);'||chr(10)||
    ' v_terminal:=v_terminal-coalesce((select sum(e.amount) from public.business_payment_events e where e.shift_id=p_shift and e.event_type=''refund'' and e.method=''card_terminal'' and exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id)),0);'||chr(10)||
    ' collected:=collected-coalesce((select sum(e.amount) from public.business_payment_events e where e.shift_id=p_shift and e.event_type=''refund'' and e.method=''cash'' and exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id)),0);');
  changed:=replace(changed,
    '''installment_cash_collected'',(select coalesce(sum(amount),0) from private.cashier_invoice_payment_parts where shift_id=p_shift and method=''cash''),',
    '''installment_cash_collected'',(select coalesce(sum(amount),0) from private.cashier_invoice_payment_parts where shift_id=p_shift and method=''cash'')-coalesce((select sum(e.amount) from public.business_payment_events e where e.shift_id=p_shift and e.event_type=''refund'' and e.method=''cash'' and exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id)),0),');
  changed:=replace(changed,
    '''installment_card_collected'',(select coalesce(sum(amount),0) from private.cashier_invoice_payment_parts where shift_id=p_shift and method=''card_terminal''));',
    '''installment_card_collected'',(select coalesce(sum(amount),0) from private.cashier_invoice_payment_parts where shift_id=p_shift and method=''card_terminal'')-coalesce((select sum(e.amount) from public.business_payment_events e where e.shift_id=p_shift and e.event_type=''refund'' and e.method=''card_terminal'' and exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id)),0));');
  if changed=source then raise exception 'Could not update installment shift refund totals'; end if;
  execute changed;
end$$;

-- Net installment tender totals against refund movements in the selected owner
-- report window. Refunds remain distinct payment events, never extra sales.
do $$
declare source text; changed text;
begin
  source:=pg_get_functiondef('private.admin_console_data(timestamp without time zone,timestamp without time zone,uuid,uuid,text,text,text)'::regprocedure);
  changed:=replace(source,'partial_count bigint;',
    'partial_count bigint; refund_cash_parts numeric; refund_card_parts numeric; refund_window numeric;');
  changed:=replace(changed,
    'summary:=coalesce(report->''report'',''{}''::jsonb);',
    'select coalesce(sum(e.amount) filter(where e.method=''cash''),0),coalesce(sum(e.amount) filter(where e.method=''card_terminal''),0) into refund_cash_parts,refund_card_parts from public.business_payment_events e join public.business_invoices i using(invoice_id) where e.event_type=''refund'' and i.branch_id=any(branch_scope) and e.created_at>=lo and e.created_at<hi and (p_employee is null or e.actor_id=p_employee) and (p_service is null or i.service_name=p_service or private.cashier_invoice_matches_service(e.invoice_id,p_service)) and (p_method is null or e.method=case when p_method=''electronic'' then ''card_terminal'' else p_method end) and (coalesce(p_search,'''')='''' or strpos(lower(e.invoice_id||'' ''||coalesce(i.display_number,'''')),lower(p_search))>0); summary:=coalesce(report->''report'',''{}''::jsonb);');
  changed:=replace(changed,
    '''installment_cash_collected'',cash_parts,',
    '''installment_cash_collected'',cash_parts-refund_cash_parts,');
  changed:=replace(changed,
    '''installment_card_collected'',card_parts,',
    '''installment_card_collected'',card_parts-refund_card_parts,');
  changed:=replace(changed,
    'activity:=coalesce(summary->',
    'select coalesce(sum(e.amount),0) into refund_window from public.business_payment_events e join public.business_invoices i using(invoice_id) where e.event_type=''refund'' and i.branch_id=any(branch_scope) and e.created_at>=lo and e.created_at<hi and exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=e.invoice_id) and (p_employee is null or e.actor_id=p_employee) and (p_service is null or i.service_name=p_service or private.cashier_invoice_matches_service(e.invoice_id,p_service)) and (p_method is null or e.method=case when p_method=''electronic'' then ''card_terminal'' else p_method end) and (coalesce(p_search,'''')='''' or strpos(lower(e.invoice_id||'' ''||coalesce(i.display_number,'''')),lower(p_search))>0); activity:=coalesce(summary->');
  changed:=replace(changed,
    '0)+partial_window,',
    '0)+partial_window-refund_window,');
  if changed=source or changed not like '%cash_parts-refund_cash_parts%' or changed not like '%card_parts-refund_card_parts%' or changed not like '%partial_window-refund_window%' then
    raise exception 'Could not net installment refund amounts in owner report';
  end if;
  execute changed;
end$$;

-- Preserve partial-refund status and net collected value in receipt documents.
create or replace function private.invoice_document_data(p_token uuid,p_allow_revoked boolean)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare doc jsonb; invoice text; cash_sum numeric; card_sum numeric; tendered numeric; change_value numeric; parts jsonb; refunded numeric;
begin
  doc:=private.invoice_document_data_before_installments(p_token,p_allow_revoked);
  invoice:=doc->>'invoice_id';
  if doc is null or invoice is null then return doc; end if;
  select coalesce(sum(amount) filter(where method='cash'),0),coalesce(sum(amount) filter(where method='card_terminal'),0),
    coalesce(sum(cash_tendered),0),coalesce(sum(change_amount),0),
    coalesce(jsonb_agg(jsonb_build_object('payment_id',request_id,'method',method,'amount',amount,'cash_tendered',cash_tendered,
      'change_given',change_amount,'created_at',created_at) order by created_at,request_id),'[]'::jsonb)
    into cash_sum,card_sum,tendered,change_value,parts
    from private.cashier_invoice_payment_parts where invoice_id=invoice;
  if cash_sum+card_sum=0 then return doc; end if;
  select coalesce(sum(amount),0) into refunded from public.business_payment_events where invoice_id=invoice and event_type='refund';
  doc:=doc||jsonb_build_object('payment_breakdown',jsonb_build_object('cash',cash_sum,'card',card_sum,
    'tendered_cash',tendered,'change',change_value,'total_collected',cash_sum+card_sum,
    'net_collected',greatest(cash_sum+card_sum-refunded,0),
    'refunded',refunded,'remaining',greatest(private.cashier_invoice_payable(invoice)-cash_sum-card_sum,0),'parts',parts,
    'payment_status',case when refunded>=cash_sum+card_sum and refunded>0 then 'refunded' when refunded>0 then 'partially_refunded' when cash_sum+card_sum>=private.cashier_invoice_payable(invoice) then 'paid' else 'partially_paid' end))
    ||jsonb_build_object('payment_status',case when refunded>=cash_sum+card_sum and refunded>0 then 'refunded' when refunded>0 then 'partially_refunded' when cash_sum+card_sum>=private.cashier_invoice_payable(invoice) then 'paid' else 'partially_paid' end,
      'paid_amount',cash_sum+card_sum,'net_collected',greatest(cash_sum+card_sum-refunded,0),'refund_amount',refunded,
      'amount_outstanding',greatest(private.cashier_invoice_payable(invoice)-cash_sum-card_sum,0),
      'payment_parts',parts);
  return doc;
end$$;
revoke all on function private.invoice_document_data(uuid,boolean) from public,anon,authenticated,service_role;
create or replace function private.resolve_invoice_document(p_token uuid)
returns jsonb language sql volatile security definer set search_path=pg_catalog as $$select private.invoice_document_data($1,false)$$;

notify pgrst,'reload schema';
commit;
