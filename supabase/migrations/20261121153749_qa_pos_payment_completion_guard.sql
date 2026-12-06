begin;
create or replace function private.guard_qa_simulation_paid_edits()
returns trigger language plpgsql set search_path=pg_catalog as $$
begin
  if old.state='open' and new.state='paid_simulated'
     and not exists(select 1 from private.qa_pos_simulation_payments p
       where p.simulation_id=old.simulation_id
         and p.result->>'payment_status'='sandbox_succeeded') then
    raise exception 'QA sale completion requires a unique simulated tender record' using errcode='55000';
  end if;
  if coalesce((old.snapshot->>'paid_amount')::numeric,0)>0 and
     (new.subtotal is distinct from old.subtotal or new.discount is distinct from old.discount
      or new.total is distinct from old.total
      or new.snapshot->'lines' is distinct from old.snapshot->'lines') then
    raise exception 'A QA simulation with recorded tenders cannot be repriced or edited' using errcode='55000';
  end if;
  return new;
end$$;
commit;
