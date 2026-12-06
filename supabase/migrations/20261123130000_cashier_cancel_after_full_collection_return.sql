begin;

-- An unsettled invoice can be cancelled after every recorded installment has
-- been returned.  This is deliberately narrower than a sale refund: it does
-- not create another money movement and cannot touch a settled invoice.
create or replace function private.cashier_invoice_installments_fully_returned(p_invoice text)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select exists(select 1 from public.business_invoices i
    where i.invoice_id=p_invoice and i.status='active')
    and exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=p_invoice)
    and not exists(select 1 from public.business_payment_events e where e.invoice_id=p_invoice and e.event_type='sale')
    and not exists(select 1 from private.paymob_intents x where x.invoice_id=p_invoice)
    and (select coalesce(sum(p.amount) filter(where p.method='cash'),0)
         from private.cashier_invoice_payment_parts p where p.invoice_id=p_invoice)
      = (select coalesce(sum(e.amount) filter(where e.method='cash'),0)
         from public.business_payment_events e where e.invoice_id=p_invoice and e.event_type='collection_refund')
    and (select coalesce(sum(p.amount) filter(where p.method='card_terminal'),0)
         from private.cashier_invoice_payment_parts p where p.invoice_id=p_invoice)
      = (select coalesce(sum(e.amount) filter(where e.method='card_terminal'),0)
         from public.business_payment_events e where e.invoice_id=p_invoice and e.event_type='collection_refund')
$$;
revoke all on function private.cashier_invoice_installments_fully_returned(text) from public,anon,authenticated,service_role;

-- Extend service cancellation while retaining the existing role/PIN, lock,
-- physical-clearance, immutable-request, and service-work ledger checks.
create or replace function private.cancel_cashier_service(p_request uuid,p_order uuid,p_expected_status text,p_reason text,p_physical_clearance boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare w private.cashier_service_worklines;o public.business_orders;b public.bookings;posted private.cashier_invoice_postings;
 actor uuid;credit private.cashier_unpaid_service_credits;is_unpaid boolean:=false;fully_returned boolean:=false;
 prior private.cashier_service_cancellations;payload jsonb;v_result jsonb;event uuid;booking_event uuid;
 span private.service_resource_spans;release uuid;now_at timestamptz;dummy jsonb;
begin
 if current_setting('transaction_isolation')<>'read committed'then raise exception 'Service cancellation requires READ COMMITTED'using errcode='55000';end if;
 perform set_config('lock_timeout','20s',true);
 select *into w from private.cashier_service_worklines where order_id=p_order;
 if not found then raise exception 'Billed service unavailable'using errcode='42501';end if;
 actor:=private.cashier_cart_actor(w.branch_id);
 if exists(select 1 from private.cashier_pin_branch_policy where branch_id=w.branch_id and pin_required) then
  perform private.cashier_require_pin_action(w.branch_id,'cancel');
 elsif private.active_staff_role()<>'owner' and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'cancel'='true')then
  raise exception 'Explicit cancellation permission required'using errcode='42501';end if;
 if p_request is null or p_physical_clearance is null or p_expected_status is null or p_expected_status not in('received','in_progress','quality_check')or length(trim(coalesce(p_reason,'')))not between 5 and 500 then raise exception 'Expected unfinished status, reason and physical clearance decision required'using errcode='22023';end if;
 payload:=jsonb_build_object('order_id',p_order,'expected_status',p_expected_status,'reason',trim(p_reason),'physical_clearance',p_physical_clearance);
 perform pg_advisory_xact_lock(hashtextextended('cashier-service-stop:'||p_request,0));
 perform pg_advisory_xact_lock(hashtextextended('service-work-command:'||p_request::text,0));
 select *into prior from private.cashier_service_cancellations where request_id=p_request;
 if found then if prior.actor_id<>actor then raise exception 'Request unavailable'using errcode='42501';end if;if prior.payload<>payload then raise exception 'Immutable cancellation request'using errcode='22023';end if;return prior.result;end if;
 perform pg_advisory_xact_lock(hashtextextended('service-work-actor:'||actor,0));
 perform 1 from public.business_invoices where invoice_id=w.invoice_id for update;
 perform pg_advisory_xact_lock(hashtextextended('service-work-pair:'||w.booking_id::text,0));
 select *into strict o from public.business_orders where order_id=p_order for update;
 select *into strict b from public.bookings where id=w.booking_id for update;
 select *into strict posted from private.cashier_invoice_postings where invoice_id=w.invoice_id;
 if o.status<>p_expected_status or b.status not in('pending','confirmed','in_progress')or exists(select 1 from private.cashier_service_cancellations where order_id=p_order)then raise exception 'Service changed; refresh before cancellation'using errcode='40001';end if;
 if exists(select 1 from private.cashier_service_earnings where order_id=p_order)then raise exception 'Earned completed service cannot be cancelled'using errcode='55000';end if;
 select *into credit from private.cashier_unpaid_service_credits where request_id=p_request and order_id=p_order and actor_id=actor and creator_xid=txid_current();is_unpaid:=found;
 if is_unpaid then
  if not exists(select 1 from public.business_invoices where invoice_id=w.invoice_id and status='active')or exists(select 1 from public.business_payment_events where invoice_id=w.invoice_id)or exists(select 1 from private.paymob_intents where invoice_id=w.invoice_id)then raise exception 'Unpaid-credit state changed'using errcode='40001';end if;
 elsif private.cashier_invoice_installments_fully_returned(w.invoice_id) then fully_returned:=true;
 elsif not exists(select 1 from public.business_invoices i join public.business_payment_events pay using(invoice_id)where i.invoice_id=w.invoice_id and i.status='active'and pay.event_type='sale'and pay.method='cash'and pay.amount=private.cashier_invoice_payable(i.invoice_id))then raise exception 'Confirmed cash or explicit unpaid-credit command required'using errcode='55000';end if;
 if (select coalesce(sum(quantity),0)from private.cashier_partial_refund_lines where invoice_id=w.invoice_id and line_id=w.line_id)>=w.unit_number then raise exception 'This exact service unit is already refunded; review its retained history'using errcode='55000';end if;
 dummy:=private.lock_service_source_resource(w.booking_id,null);
 perform 1 from public.business_orders where order_id=posted.order_id for update;
 select *into span from private.service_resource_spans where booking_id=w.booking_id for update;
 if(o.status in('in_progress','quality_check')or span.span_id is not null)and not p_physical_clearance then raise exception 'Management must confirm vehicle and equipment physically clear before releasing capacity'using errcode='55000';end if;
 if span.span_id is not null and span.ended_at is not null then raise exception 'Physical service already ended; review rather than cancel'using errcode='55000';end if;
 event:=gen_random_uuid();booking_event:=gen_random_uuid();now_at:=clock_timestamp();
 v_result:=jsonb_build_object('kind','cashier_service_cancellation_v1','request_id',p_request,'order_id',p_order,'booking_id',w.booking_id,'invoice_id',w.invoice_id,'status','cancelled','performed_status','cancelled','financial_refund_performed',false,'refund_requires_separate_confirmation',not is_unpaid and not fully_returned,'unpaid_credit_applied',is_unpaid,'credit_number',case when is_unpaid then'SH-CRD-'||lpad(credit.credit_number::text,greatest(6,length(credit.credit_number::text)),'0')end,'credit_amount',case when is_unpaid then credit.amount end,'amount_due_after',case when fully_returned then 0 else private.cashier_invoice_payable(w.invoice_id)end,'collection_returns_reconciled',fully_returned,'invoice_voided',fully_returned,'physical_span_released',span.span_id is not null);
 insert into private.service_work_commands(request_id,actor_id,order_id,branch_id,payload,source_snapshot,state)values(p_request,actor,p_order,w.branch_id,jsonb_build_object('next_status','cancelled','reason',trim(p_reason)),private.service_work_source_snapshot(p_order),'prepared');
 insert into private.cashier_service_cancellations values(p_request,actor,p_order,w.booking_id,w.invoice_id,w.branch_id,o.status,trim(p_reason),p_physical_clearance,payload,v_result,txid_current(),now_at);
 insert into private.service_work_ledger(event_id,command_id,actor_id,target_kind,order_id,expected_status,next_status,reason,purpose,creator_xid)values(event,p_request,actor,'order',p_order,o.status,'cancelled',trim(p_reason),'cashier_explicit_management_stop',txid_current());
 insert into private.service_work_ledger(event_id,command_id,actor_id,target_kind,booking_id,expected_status,next_status,reason,purpose,creator_xid)values(booking_event,p_request,actor,'booking',w.booking_id,b.status,'cancelled',trim(p_reason),'cashier_explicit_management_stop',txid_current());
 if span.span_id is not null then
  release:=gen_random_uuid();insert into private.service_resource_events(event_id,request_id,actor_id,source_kind,booking_id,action,payload,occurred_at,creator_xid)values(release,event,actor,'booking',w.booking_id,'release',jsonb_build_object('cancellation_request',p_request,'work_event_id',event,'reason',trim(p_reason),'physical_clearance_confirmed',true),now_at,txid_current());
  update private.service_resource_spans set ended_at=now_at,end_event_id=release where span_id=span.span_id;
 end if;
 if fully_returned then
  update public.business_invoices set status='void' where invoice_id=w.invoice_id;
  insert into private.mixed_points_reservation_releases(request_id,reservation_id,actor_id,reason)
   select gen_random_uuid(),binding.reservation_id,actor,'Invoice void after all installment collections were returned: '||p_request::text
   from private.mixed_points_invoice_bindings binding where binding.invoice_id=w.invoice_id
    and not exists(select 1 from private.mixed_points_spend_commits commit_row where commit_row.reservation_id=binding.reservation_id)
   on conflict(reservation_id)do nothing;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data,reason)
   values(actor::text,actor,'cashier_installment_invoice_void','business_invoices',w.invoice_id,w.branch_id,
    jsonb_build_object('request_id',p_request,'order_id',p_order,'collection_returns_reconciled',true,'invoice_voided',true),trim(p_reason));
 end if;
 update public.bookings set status='cancelled'where id=w.booking_id;
 update public.business_orders set status='cancelled',updated_at=now_at where order_id=p_order;
 update private.service_work_commands set state='succeeded',result=v_result,resolved_at=now_at where request_id=p_request;
 update private.service_work_commands set acknowledged_at=now_at where request_id=p_request;
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason)values(actor::text,actor,'cashier_service_cancel','business_orders',p_order::text,w.branch_id,trim(p_reason));
 return v_result;
end$$;
revoke all on function private.cancel_cashier_service(uuid,uuid,text,text,boolean) from public,anon,authenticated,service_role;
grant execute on function private.cancel_cashier_service(uuid,uuid,text,text,boolean) to authenticated;

-- The status guard accepts a void transition only with same-transaction proof
-- of explicit service cancellation, no settled sale, and fully returned parts.
create or replace function private.guard_cashier_posting()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings; cancellation_proof boolean;
begin
 if tg_table_schema='private' then
  if exists(select 1 from private.cashier_invoice_postings where draft_id=old.draft_id) then raise exception 'Issued draft and customer binding are sealed' using errcode='55000'; end if;
  return new;
 end if;
 select * into p from private.cashier_invoice_postings
  where invoice_id=case when tg_op='DELETE' then old.invoice_id else new.invoice_id end;
 if not found then if tg_op='DELETE' then return old; end if; return new; end if;
 if tg_op='DELETE' then raise exception 'Issued invoice is retained' using errcode='55000'; end if;
 if tg_op='INSERT' then
  if private.cashier_invoice_has_services(p.invoice_id) and (new.commission_model<>'cashier_frozen_lines'
    or (select count(*) from private.cashier_service_worklines where invoice_id=p.invoice_id)<>
       (select sum((v->>'quantity')::integer) from jsonb_array_elements(p.quote->'lines') v where v->>'item_type'='service')) then
   raise exception 'Complete service work bindings required' using errcode='55000'; end if;
  if p.creator_xid<>txid_current() or new.order_id<>p.order_id or new.branch_id<>p.branch_id
    or new.total<>(p.quote->>'total')::numeric or new.discount<>round((p.quote->>'invoice_discount_exact')::numeric,2)
    or new.sale_type<>(case when private.cashier_invoice_has_services(p.invoice_id) then 'mixed' else 'product' end)
    or new.commission_total<>0 or new.commission_share<>0 or new.workers<>'[]'::jsonb or new.reward_snapshot is not null then
   raise exception 'Complete original posting proof required' using errcode='55000'; end if;
 else
  if (to_jsonb(new)-array['status','payment_method','document_snapshot','document_origin','document_link_enabled'])
    is distinct from (to_jsonb(old)-array['status','payment_method','document_snapshot','document_origin','document_link_enabled']) then
   raise exception 'Issued financial terms are immutable' using errcode='55000'; end if;
  if new.status is distinct from old.status then
   cancellation_proof := new.status='void'
    and exists(select 1 from private.cashier_service_cancellations c
      where c.invoice_id=p.invoice_id and c.actor_id=auth.uid() and c.creator_xid=txid_current()
        and c.result->>'collection_returns_reconciled'='true')
    and private.cashier_invoice_installments_fully_returned(p.invoice_id);
   if not cancellation_proof and not (new.status='refunded' and (
      exists(select 1 from private.cashier_full_refunds r where r.invoice_id=p.invoice_id and r.creator_xid=txid_current())
      or (exists(select 1 from private.cashier_partial_refunds r where r.invoice_id=p.invoice_id and r.creator_xid=txid_current())
        and (select coalesce(sum(amount),0) from public.business_payment_events where invoice_id=p.invoice_id and event_type='refund')
          =private.cashier_invoice_payable(new.invoice_id)))) then
    raise exception 'Use canonical refund or cancellation' using errcode='55000';
   end if;
  end if;
 end if;
 return new;
end$$;
revoke all on function private.guard_cashier_posting() from public,anon,authenticated,service_role;

-- A cancelled invoice has no active tender, no outstanding balance, and its
-- exact loyalty reservation is released. Gross installment history remains.
do $$
declare d text;
begin
 select pg_get_functiondef('private.get_cashier_checkout_state(uuid,uuid)'::regprocedure) into d;
 if position($find$inv:=inv||jsonb_build_object('payment_parts',all_parts$find$ in d)=0 then raise exception 'Checkout state shape changed'; end if;
 d := replace(d,
  $find$inv:=inv||jsonb_build_object('payment_parts',all_parts,'collection_refunds',jsonb_build_object('cash',returned_cash,'card_terminal',returned_card),
    'collected_amount',cash_sum+card_sum,'cash_collected',cash_sum,'card_collected',card_sum,
    'remaining_amount',greatest(total_due-cash_sum-card_sum,0));$find$,
  $replace$inv:=inv||jsonb_build_object('payment_parts',all_parts,'collection_refunds',jsonb_build_object('cash',returned_cash,'card_terminal',returned_card),
    'collected_amount',case when inv->>'status'='void' then 0 else cash_sum+card_sum end,'cash_collected',case when inv->>'status'='void' then 0 else cash_sum end,'card_collected',case when inv->>'status'='void' then 0 else card_sum end,
    'remaining_amount',case when inv->>'status'='void' then 0 else greatest(total_due-cash_sum-card_sum,0) end);$replace$);
 if position($find$'payment_status','unpaid','net_collected',0$find$ in d)=0 then raise exception 'Checkout payment status shape changed'; end if;
 d := replace(d,$find$'payment_status','unpaid','net_collected',0$find$,$replace$'payment_status',case when inv->>'status'='void' then 'cancelled' else 'unpaid' end,'net_collected',0$replace$);
 execute d;
end$$;

-- Make a voided, previously installment-paid document report a cancelled
-- receipt with zero net collection and zero balance, while retaining the
-- original payment and return breakdown for audit/history.
do $$
declare d text; old_state text; new_state text;
begin
 select pg_get_functiondef('private.invoice_document_data(uuid,boolean)'::regprocedure) into d;
 if position('due numeric; settled boolean;' in d)=0 then raise exception 'Invoice document declarations changed'; end if;
 d := replace(d,'due numeric; settled boolean;','due numeric; settled boolean; voided boolean:=false;');
 old_state := $find$due:=private.cashier_invoice_payable(invoice);
  settled:=exists(select 1 from public.business_payment_events where invoice_id=invoice and event_type='sale');$find$;
 new_state := $replace$due:=private.cashier_invoice_payable(invoice);
  settled:=exists(select 1 from public.business_payment_events where invoice_id=invoice and event_type='sale');
  voided:=exists(select 1 from public.business_invoices where invoice_id=invoice and status='void');$replace$;
 if position(old_state in d)=0 then raise exception 'Invoice document payment status shape changed'; end if;
 d := replace(d,old_state,new_state);
 old_state := $find$'remaining',case when settled then 0 else greatest(due-cash_sum-card_sum+returned,0) end,$find$;
 new_state := $replace$'remaining',case when settled or voided then 0 else greatest(due-cash_sum-card_sum+returned,0) end,$replace$;
 if position(old_state in d)=0 then raise exception 'Invoice document balance shape changed'; end if;
 d := replace(d,old_state,new_state);
 old_state := $find$case when settled then case when refunded>=due and refunded>0 then 'refunded' when refunded>0 then 'partially_refunded' else 'paid' end
      when cash_sum+card_sum-returned>0 then 'partially_paid' else 'unpaid' end$find$;
 new_state := $replace$case when voided then 'cancelled' when settled then case when refunded>=due and refunded>0 then 'refunded' when refunded>0 then 'partially_refunded' else 'paid' end
      when cash_sum+card_sum-returned>0 then 'partially_paid' else 'unpaid' end$replace$;
 if position(old_state in d)=0 then raise exception 'Invoice document payment status expression changed'; end if;
 d := replace(d,old_state,new_state);
 old_state := $find$'amount_outstanding',case when settled then 0 else greatest(due-cash_sum-card_sum+returned,0) end$find$;
 new_state := $replace$'amount_outstanding',case when settled or voided then 0 else greatest(due-cash_sum-card_sum+returned,0) end$replace$;
 if position(old_state in d)=0 then raise exception 'Invoice document outstanding expression changed'; end if;
 d := replace(d,old_state,new_state);
 execute d;
end$$;

commit;
