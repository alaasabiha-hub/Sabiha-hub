begin;

-- Some canonical refund snapshots encode the returned quantity as the
-- previous/cumulative interval instead of a unit_numbers array. Match the
-- same unit-range fallback already used by spent-point restoration.
do $$
declare source text; changed text; old_unit_match text; new_unit_match text;
begin
  source:=pg_get_functiondef('private.mixed_points_refund_received()'::regprocedure);
  old_unit_match:=$old$coalesce(f.snapshot->'unit_numbers','[]')@>to_jsonb(array[w.unit_number])$old$;
  new_unit_match:=$new$case when f.snapshot?'unit_numbers' then f.snapshot->'unit_numbers'@>to_jsonb(array[w.unit_number]) else w.unit_number>(f.snapshot->>'previous_quantity')::integer and w.unit_number<=(f.snapshot->>'cumulative_quantity')::integer end$new$;
  changed:=replace(source,old_unit_match,new_unit_match);
  if changed=source then raise exception 'Mixed points refund unit matcher not found'; end if;
  if changed not like '%f.snapshot->>''previous_quantity''%' or changed not like '%f.snapshot->>''cumulative_quantity''%' then
    raise exception 'Refund unit-range safeguards missing';
  end if;
  execute changed;
end$$;

-- A confirmed mixed cash/card settlement is a completed sale too. Reconcile
-- earnings only when the recorded tender parts exactly cover the payable and
-- the card part has its immutable terminal confirmation.
do $$
declare source text; changed text; old_guard text; new_guard text;
begin
  source:=pg_get_functiondef('private.reconcile_mixed_points_earning(text,uuid)'::regprocedure);
  old_guard:=$old$or sale.method not in('cash','card_terminal')or(sale.method='card_terminal'and not exists(select 1 from private.card_terminal_confirmations c where c.payment_id=sale.payment_id and c.invoice_id=p_invoice and c.amount=sale.amount))then return;end if;$old$;
  new_guard:=$new$or sale.method not in('cash','card_terminal','mixed')
    or(sale.method='card_terminal'and not exists(select 1 from private.card_terminal_confirmations c where c.payment_id=sale.payment_id and c.invoice_id=p_invoice and c.amount=sale.amount))
    or(sale.method='mixed'and(
      (select coalesce(sum(amount),0)from private.cashier_invoice_payment_parts where invoice_id=p_invoice)<>sale.amount
      or not exists(select 1 from private.cashier_invoice_payment_parts where invoice_id=p_invoice and method='cash' and amount>0)
      or not exists(select 1 from private.cashier_invoice_payment_parts p join private.card_terminal_confirmations c on c.payment_id=p.request_id and c.invoice_id=p.invoice_id and c.shift_id=p.shift_id and c.actor_id=p.actor_id and c.amount=p.amount and c.creator_xid=p.creator_xid where p.invoice_id=p_invoice and p.method='card_terminal')
    ))then return;end if;$new$;
  changed:=replace(source,old_guard,new_guard);
  if changed=source then raise exception 'Mixed points earning settlement guard not found'; end if;
  if changed not like '%sale.method not in(''cash'',''card_terminal'',''mixed'')%' or changed not like '%c.creator_xid=p.creator_xid%' then
    raise exception 'Mixed settlement proof safeguards missing';
  end if;
  execute changed;
end$$;

commit;
