begin;
-- Broadcast only an invalidation signal. Owner reports are always re-read through
-- the existing authenticated report RPCs; no invoice/payment contents are sent.
do $$begin
 if to_regprocedure('realtime.send(jsonb,text,text,boolean)') is null
    or to_regprocedure('realtime.topic()') is null
    or not coalesce((select relrowsecurity from pg_class where oid='realtime.messages'::regclass),false) then
  raise exception 'Authorized private Realtime broadcast with RLS is required' using errcode='55000';
 end if;
end$$;

create function private.can_receive_owner_sales_hint(p_topic text)
returns boolean language plpgsql volatile security definer set search_path=pg_catalog as $$
declare branch_text text; requested_branch uuid;
begin
 if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then return false; end if;
 if p_topic='owner-sales:all' then return true; end if;
 if p_topic is null or p_topic not like 'owner-sales:%' then return false; end if;
 branch_text:=substring(p_topic from length('owner-sales:')+1);
 begin requested_branch:=branch_text::uuid; exception when invalid_text_representation then return false; end;
 return exists(select 1 from public.business_branches b where b.branch_id=requested_branch);
end$$;
revoke all on function private.can_receive_owner_sales_hint(text) from public,anon,authenticated,service_role;
grant execute on function private.can_receive_owner_sales_hint(text) to authenticated;

create policy owner_sales_receive_authorized_hint on realtime.messages for select to authenticated
 using(extension='broadcast' and topic=(select realtime.topic()) and private.can_receive_owner_sales_hint(topic));
create policy owner_sales_private_namespace_guard on realtime.messages as restrictive for select to authenticated
 using(topic not like 'owner-sales:%' or (extension='broadcast' and topic=(select realtime.topic()) and private.can_receive_owner_sales_hint(topic)));
create policy owner_sales_no_anon_receive on realtime.messages as restrictive for select to anon
 using(topic not like 'owner-sales:%');
create policy owner_sales_no_client_publish on realtime.messages as restrictive for insert to anon,authenticated
 with check(topic not like 'owner-sales:%');

create function private.dispatch_owner_sales_hint() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare b uuid; prior_branch uuid; invoice text;
begin
 if tg_table_name='business_invoices' then
  if tg_op='DELETE' then b:=old.branch_id; else b:=new.branch_id; end if;
  if tg_op='UPDATE' then prior_branch:=old.branch_id; end if;
 elsif tg_table_name='business_payment_events' then
  if tg_op='DELETE' then invoice:=old.invoice_id; else invoice:=new.invoice_id; end if;
  select branch_id into b from public.business_invoices where invoice_id=invoice;
 elsif tg_table_name='business_expenses' then
  if tg_op='DELETE' then b:=old.branch_id; else b:=new.branch_id; end if;
  if tg_op='UPDATE' then prior_branch:=old.branch_id; end if;
 end if;
 begin
  if b is not null then perform realtime.send(jsonb_build_object('kind','sales_changed'),'sales_changed','owner-sales:'||b::text,true); end if;
  if prior_branch is not null and prior_branch is distinct from b then
   perform realtime.send(jsonb_build_object('kind','sales_changed'),'sales_changed','owner-sales:'||prior_branch::text,true);
  end if;
  perform realtime.send(jsonb_build_object('kind','sales_changed'),'sales_changed','owner-sales:all',true);
 exception when others then
  -- A Realtime outage must never roll back a completed business operation.
  null;
 end;
 if tg_op='DELETE' then return old; end if;
 return new;
end$$;
revoke all on function private.dispatch_owner_sales_hint() from public,anon,authenticated,service_role;
create trigger owner_sales_hint_invoice after insert or update or delete on public.business_invoices
 for each row execute function private.dispatch_owner_sales_hint();
create trigger owner_sales_hint_payment after insert or update or delete on public.business_payment_events
 for each row execute function private.dispatch_owner_sales_hint();
create trigger owner_sales_hint_expense after insert or update or delete on public.business_expenses
 for each row execute function private.dispatch_owner_sales_hint();
commit;
