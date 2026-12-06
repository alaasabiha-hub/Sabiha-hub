begin;

-- A fully settled sandbox split payment writes only the QA simulation stock
-- and commission ledgers. It never touches operating inventory, canonical
-- invoices/payments, or payroll.
create or replace function private.record_qa_pos_simulation_payment(
  p_request uuid,p_simulation uuid,p_expected_version integer,p_branch uuid,
  p_cash_tendered numeric,p_card_amount numeric,p_card_reference text default null
) returns jsonb
language plpgsql volatile security definer set search_path=pg_catalog as $$
declare
  actor uuid; old private.qa_pos_simulation_sales; prior private.qa_pos_simulation_payments;
  payload jsonb; result jsonb; due numeric; cash_applied numeric; change_value numeric;
  applied numeric; method_value text; pay_status text; line jsonb; estimate jsonb;
begin
  if p_branch <> 'cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid then
    raise exception 'QA simulation branch only' using errcode='42501';
  end if;
  actor:=private.require_owner_tax_branch(p_branch);
  if p_request is null or p_simulation is null or p_expected_version is null
     or p_cash_tendered is null or p_card_amount is null
     or p_cash_tendered<0 or p_card_amount<0
     or p_cash_tendered::text in ('NaN','Infinity','-Infinity')
     or p_card_amount::text in ('NaN','Infinity','-Infinity')
     or round(p_cash_tendered,2)<>p_cash_tendered or round(p_card_amount,2)<>p_card_amount
     or p_cash_tendered+p_card_amount<=0 or length(coalesce(p_card_reference,''))>80 then
    raise exception 'Valid QA tender amounts required' using errcode='22023';
  end if;
  payload:=jsonb_build_object('simulation',p_simulation,'version',p_expected_version,
    'branch',p_branch,'cash_tendered',p_cash_tendered,'card_amount',p_card_amount,
    'card_reference',nullif(trim(p_card_reference),''));
  perform pg_advisory_xact_lock(hashtextextended('qa-pos-payment:'||p_request,0));
  select * into prior from private.qa_pos_simulation_payments where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.simulation_id<>p_simulation
       or prior.cash_tendered<>p_cash_tendered or prior.card_amount<>p_card_amount
       or prior.card_reference is distinct from nullif(trim(p_card_reference),'') then
      raise exception 'Immutable QA payment request' using errcode='22023';
    end if;
    return prior.result;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('qa-pos-simulation-row:'||p_simulation,0));
  select * into old from private.qa_pos_simulation_sales where simulation_id=p_simulation for update;
  if old.simulation_id is null or old.actor_id<>actor or old.branch_id<>p_branch then
    raise exception 'Simulation unavailable' using errcode='42501';
  end if;
  if old.state<>'open' then raise exception 'Open simulation required' using errcode='55000'; end if;
  if old.version<>p_expected_version then raise exception 'Simulation version conflict' using errcode='40001'; end if;
  due:=round(greatest(0,old.total-coalesce((old.snapshot->>'paid_amount')::numeric,0)),2);
  if due<=0 or p_card_amount>due then raise exception 'Payment exceeds balance due' using errcode='22023'; end if;
  cash_applied:=least(p_cash_tendered,greatest(0,due-p_card_amount));
  change_value:=p_cash_tendered-cash_applied;
  applied:=cash_applied+p_card_amount;
  if applied<=0 then raise exception 'Payment amount must be positive' using errcode='22023'; end if;
  pay_status:=case when applied=due then 'sandbox_succeeded' else 'partially_paid_simulated' end;
  method_value:=case when p_card_amount=0 then 'cash_simulated'
    when cash_applied=0 then 'card_manual_simulated' else 'split_simulated' end;
  result:=old.snapshot||jsonb_build_object(
    'simulation_id',p_simulation,'version',old.version+1,
    'state',case when applied=due then 'paid_simulated' else 'open' end,
    'payment_status',pay_status,'payment_method',method_value,
    'paid_amount',coalesce((old.snapshot->>'paid_amount')::numeric,0)+applied,
    'amount_outstanding',greatest(0,due-applied),'cash_tendered',p_cash_tendered,
    'cash_applied',cash_applied,'card_amount',p_card_amount,'change_amount',change_value,
    'card_reference',nullif(trim(p_card_reference),''),
    'simulated_paid_at',case when applied=due then clock_timestamp() else null end,
    'payment_event_recorded',false,'canonical_payment_created',false,
    'real_payment_processed',false);
  insert into private.qa_pos_simulation_payments(request_id,simulation_id,actor_id,
    cash_tendered,cash_applied,card_amount,change_amount,card_reference,method,result)
  values(p_request,p_simulation,actor,p_cash_tendered,cash_applied,p_card_amount,
    change_value,nullif(trim(p_card_reference),''),method_value,result);
  update private.qa_pos_simulation_sales set state=case when applied=due then 'paid_simulated' else 'open' end,
    version=old.version+1,snapshot=result,updated_at=clock_timestamp(),
    simulated_paid_at=case when applied=due then clock_timestamp() else null end
    where simulation_id=p_simulation;
  if applied=due then
    for line in select value from jsonb_array_elements(old.snapshot->'lines') loop
      if line->>'item_type'='product' then
        insert into private.qa_pos_simulation_inventory(simulation_id,line_id,item_id,quantity_delta)
        values(p_simulation,line->>'line_id',(line->>'item_id')::uuid,-((line->>'quantity')::integer))
        on conflict(simulation_id,line_id) do nothing;
      elsif line->>'item_type'='service' then
        for estimate in select value from jsonb_array_elements(coalesce(line->'commission_estimates','[]'::jsonb)) loop
          insert into private.qa_pos_simulation_commissions(
            simulation_id,line_id,worker_id,service_item_id,base_before_discount,
            rate_percent,amount,worker_name_snapshot
          ) values(
            p_simulation,line->>'line_id',(estimate->>'worker_id')::uuid,(line->>'item_id')::uuid,
            (line->>'subtotal')::numeric,(estimate->>'rate_percent')::numeric,
            (estimate->>'amount')::numeric,coalesce(estimate->>'worker_name','QA test worker')
          ) on conflict(simulation_id,line_id,worker_id) do nothing;
        end loop;
      end if;
    end loop;
  end if;
  return result;
end$$;

-- Idempotent backfill repairs the three previously completed sandbox records.
-- Canonical invoices, payment events, stock movements and payroll are untouched.
insert into private.qa_pos_simulation_inventory(simulation_id,line_id,item_id,quantity_delta)
select s.simulation_id,line->>'line_id',(line->>'item_id')::uuid,-((line->>'quantity')::integer)
from private.qa_pos_simulation_sales s
cross join lateral jsonb_array_elements(coalesce(s.snapshot->'lines','[]'::jsonb)) line
where s.branch_id='cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid
  and s.state='paid_simulated' and line->>'item_type'='product'
on conflict(simulation_id,line_id) do nothing;

insert into private.qa_pos_simulation_commissions(
  simulation_id,line_id,worker_id,service_item_id,base_before_discount,
  rate_percent,amount,worker_name_snapshot
)
select s.simulation_id,line->>'line_id',(estimate->>'worker_id')::uuid,(line->>'item_id')::uuid,
  (line->>'subtotal')::numeric,(estimate->>'rate_percent')::numeric,
  (estimate->>'amount')::numeric,coalesce(estimate->>'worker_name','QA test worker')
from private.qa_pos_simulation_sales s
cross join lateral jsonb_array_elements(coalesce(s.snapshot->'lines','[]'::jsonb)) line
cross join lateral jsonb_array_elements(coalesce(line->'commission_estimates','[]'::jsonb)) estimate
where s.branch_id='cdfebc95-f914-46a7-af66-25feb5e472ee'::uuid
  and s.state='paid_simulated' and line->>'item_type'='service'
on conflict(simulation_id,line_id,worker_id) do nothing;

notify pgrst,'reload schema';
commit;
