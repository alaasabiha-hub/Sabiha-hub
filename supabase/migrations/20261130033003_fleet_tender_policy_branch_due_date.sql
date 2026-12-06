begin;

-- A fleet quote's approved tender must match the collection path.  Credit
-- remains available only through its separate authorized settlement RPC.
-- Bank transfer is deliberately fail-closed until a reviewed transfer-proof
-- workflow exists; it must never be silently recorded as cash or card.
create function private.fleet_contract_tender_method_allowed(p_contract_method text,p_tender_method text)
returns boolean language sql immutable security invoker set search_path=pg_catalog as $$
 select case p_contract_method
   when 'cash' then p_tender_method='cash'
   when 'electronic' then p_tender_method='card_terminal'
   when 'credit' then p_tender_method in('cash','card_terminal')
   else false
 end
$$;
revoke all on function private.fleet_contract_tender_method_allowed(text,text) from public,anon,authenticated,service_role;
create function private.guard_fleet_contract_tender_method()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare invoice_row public.business_invoices; contract_method text;
begin
 select * into invoice_row from public.business_invoices where invoice_id=new.invoice_id;
 if not found or invoice_row.fleet_party_id is null then return new; end if;
 contract_method:=invoice_row.fleet_terms_snapshot->>'payment_method';
 if contract_method='credit' then return new; end if;
 if private.fleet_contract_tender_method_allowed(contract_method,new.method) then return new; end if;
 if contract_method='bank_transfer' then
   raise exception 'Company bank-transfer collection requires an owner-reviewed transfer proof workflow; no payment was recorded'
     using errcode='55000';
 end if;
 raise exception 'Collection method does not match the approved company contract terms; no payment was recorded'
   using errcode='55000';
end $$;
revoke all on function private.guard_fleet_contract_tender_method() from public,anon,authenticated,service_role;
create trigger guard_fleet_contract_tender_method
before insert on private.cashier_invoice_payment_parts
for each row execute function private.guard_fleet_contract_tender_method();

-- When an owner asks for all branches, each balance is overdue relative to
-- that branch's business date, not the database/session timezone.
do $$
declare definition text; marker text; replacement text; occurrences integer;
begin
 definition:=pg_get_functiondef('private.list_fleet_receivables(uuid,uuid,text,integer)'::regprocedure);
 marker:='c.due_on<today_value';
 select (length(definition)-length(replace(definition,marker,''))) / length(marker) into occurrences;
 if occurrences<>2 then raise exception 'Fleet receivable status calculation changed; expected two guarded replacements'; end if;
 replacement:='c.due_on<private.fleet_current_business_day(c.branch_id)';
 definition:=replace(definition,marker,replacement);
 execute definition;
end $$;

-- Cover each FK access path used by the owner account screen and audit reads.
create index fleet_receivable_activation_branch_date
 on private.fleet_receivable_events(activation_id,branch_id,created_at desc);
create index fleet_receivable_actor_date
 on private.fleet_receivable_events(actor_id,created_at desc);
create index fleet_settlement_authorization_invoice_branch
 on private.fleet_receivable_settlement_authorizations(invoice_id,branch_id);
create index fleet_settlement_authorization_actor_date
 on private.fleet_receivable_settlement_authorizations(actor_id,created_at desc);
create index fleet_settlement_authorization_branch_date
 on private.fleet_receivable_settlement_authorizations(branch_id,created_at desc);
create index fleet_statement_activation_date
 on private.fleet_billing_statement_commands(activation_id,created_at desc);
create index fleet_statement_actor_date
 on private.fleet_billing_statement_commands(actor_id,created_at desc);
create index fleet_statement_branch_date
 on private.fleet_billing_statement_commands(branch_id,created_at desc);
create index fleet_statement_item_invoice
 on private.fleet_billing_statement_items(invoice_id);

notify pgrst,'reload schema';
commit;
