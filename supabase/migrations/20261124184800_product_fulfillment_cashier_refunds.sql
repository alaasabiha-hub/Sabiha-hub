-- Canonical refund bridge for product invoices issued by the customer fulfillment workflow.
-- It is cash-only until a provider-confirmed refund adapter exists; restocking is explicit and audited.
create table private.product_fulfillment_refund_proofs (
  request_id uuid primary key,
  actor_id uuid not null references auth.users(id),
  order_id uuid not null references public.business_orders(order_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  shift_id uuid not null references public.business_cashier_shifts(shift_id),
  restock boolean not null,
  reason text not null check(length(trim(reason)) between 5 and 500),
  payload jsonb not null,
  creator_xid bigint not null,
  created_at timestamptz not null default clock_timestamp(),
  unique(invoice_id)
);
revoke all on private.product_fulfillment_refund_proofs from public,anon,authenticated,service_role;

create function private.refund_product_fulfillment(p_request uuid,p_shift uuid,p_order uuid,p_restock boolean,p_reason text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); role_name text:=private.active_staff_role(); f public.business_order_fulfillments%rowtype; o public.business_orders%rowtype; i public.business_invoices%rowtype; s public.business_cashier_shifts%rowtype; sale public.business_payment_events%rowtype; old private.product_fulfillment_refund_proofs%rowtype; invoice text; payload jsonb; payment uuid;
begin
 if actor is null or p_request is null or p_shift is null or p_order is null or p_restock is null or length(trim(coalesce(p_reason,''))) not between 5 and 500 then raise exception 'Shift, refund choice, and reason are required'; end if;
 select * into strict f from public.business_order_fulfillments where order_id=p_order for update;
 select * into strict o from public.business_orders where order_id=p_order for update;
 if o.order_type<>'product' or o.customer_id is distinct from f.customer_id or f.status<>'delivered' then raise exception 'Only a delivered customer product order can use this refund path'; end if;
 if not coalesce(private.can_cashier_branch(f.branch_id),false) then raise exception 'Cashier permission for this branch required' using errcode='42501'; end if;
 if role_name not in ('owner','manager') and not exists(select 1 from public.staff_profiles where user_id=actor and is_active and permissions->>'refunds'='true') then raise exception 'Explicit refund permission required' using errcode='42501'; end if;
 if role_name in ('owner','manager') and not coalesce(private.can_access_branch(f.branch_id),false) then raise exception 'Branch access denied' using errcode='42501'; end if;
 invoice:='FULFILL-'||p_order::text;
 payload:=jsonb_build_object('shift_id',p_shift,'order_id',p_order,'invoice_id',invoice,'restock',p_restock,'reason',trim(p_reason));
 perform pg_advisory_xact_lock(hashtextextended('product-fulfillment-refund:'||p_request::text,0));
 select * into old from private.product_fulfillment_refund_proofs where request_id=p_request;
 if found then
   if old.actor_id<>actor or old.payload<>payload then raise exception 'Immutable refund request'; end if;
   return jsonb_build_object('payment_id',p_request,'invoice_id',invoice,'amount',(select total from public.business_invoices where invoice_id=invoice),'restocked',old.restock,'reused',true,'provider_refund_confirmed',false);
 end if;
 select * into strict i from public.business_invoices where invoice_id=invoice and order_id=p_order and branch_id=f.branch_id for update;
 if i.status<>'active' then raise exception 'Fulfillment invoice is not refundable'; end if;
 select * into strict s from public.business_cashier_shifts where shift_id=p_shift for update;
 if s.status<>'open' or s.branch_id<>f.branch_id or (s.cashier_id<>actor and role_name not in ('owner','manager')) then raise exception 'Open branch cashier shift required'; end if;
 select * into sale from public.business_payment_events where invoice_id=invoice and event_type='sale' for update;
 if not found or sale.amount<>i.total then raise exception 'A full recorded collection is required before refund'; end if;
 if sale.method<>'cash' then raise exception 'Use a provider-confirmed refund workflow for electronic collection'; end if;
 if p_restock and exists(select 1 from public.business_order_items oi join public.business_catalog_items ci on ci.item_id=oi.item_id where oi.order_id=p_order and ci.stock_quantity is null) then raise exception 'Inventory is untracked; review each item before choosing stock return'; end if;
 if exists(select 1 from private.product_fulfillment_refund_proofs where invoice_id=invoice) or exists(select 1 from public.business_payment_events where invoice_id=invoice and event_type='refund') then raise exception 'Product invoice already refunded'; end if;
 insert into private.product_fulfillment_refund_proofs(request_id,actor_id,order_id,invoice_id,shift_id,restock,reason,payload,creator_xid)
 values(p_request,actor,p_order,invoice,p_shift,p_restock,trim(p_reason),payload,txid_current());
 payment:=private.record_shift_payment(p_request,p_shift,invoice,'refund','cash');
 return jsonb_build_object('payment_id',payment,'invoice_id',invoice,'amount',sale.amount,'restocked',p_restock,'reused',false,'provider_refund_confirmed',false);
end; $$;
revoke all on function private.refund_product_fulfillment(uuid,uuid,uuid,boolean,text) from public,anon,authenticated,service_role;
grant execute on function private.refund_product_fulfillment(uuid,uuid,uuid,boolean,text) to authenticated;
create function public.refund_product_fulfillment(p_request uuid,p_shift uuid,p_order uuid,p_restock boolean,p_reason text)
returns jsonb language sql security invoker set search_path=pg_catalog as $$ select private.refund_product_fulfillment(p_request,p_shift,p_order,p_restock,p_reason); $$;
revoke all on function public.refund_product_fulfillment(uuid,uuid,uuid,boolean,text) from public,anon;
grant execute on function public.refund_product_fulfillment(uuid,uuid,uuid,boolean,text) to authenticated;

create function private.guard_product_fulfillment_refund()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
 if new.event_type='refund' and exists(select 1 from public.business_order_fulfillments f join public.business_orders o using(order_id) where o.order_id=(select i.order_id from public.business_invoices i where i.invoice_id=new.invoice_id) and o.order_type='product') then
   if not exists(select 1 from private.product_fulfillment_refund_proofs p where p.request_id=new.payment_id and p.order_id=(select i.order_id from public.business_invoices i where i.invoice_id=new.invoice_id) and p.invoice_id=new.invoice_id and p.shift_id=new.shift_id and p.actor_id=auth.uid() and p.creator_xid=txid_current() and p.reason<>'' and new.amount=(select total from public.business_invoices where invoice_id=new.invoice_id) and new.method='cash') then raise exception 'Canonical product fulfillment refund proof required' using errcode='42501'; end if;
 end if;
 return new;
end; $$;
revoke all on function private.guard_product_fulfillment_refund() from public,anon,authenticated,service_role;
create trigger guard_product_fulfillment_refund before insert on public.business_payment_events for each row execute function private.guard_product_fulfillment_refund();

create function private.restore_product_fulfillment_stock_after_refund()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare proof private.product_fulfillment_refund_proofs%rowtype; item record;
begin
 if new.event_type<>'refund' then return new; end if;
 select * into proof from private.product_fulfillment_refund_proofs where request_id=new.payment_id and invoice_id=new.invoice_id and shift_id=new.shift_id and actor_id=auth.uid() and creator_xid=txid_current();
 if not found then return new; end if;
 if proof.restock then
  perform 1 from public.business_catalog_items ci join public.business_order_items oi on oi.item_id=ci.item_id where oi.order_id=proof.order_id order by ci.item_id for update of ci;
  for item in select ci.item_id,ci.stock_quantity,sum(oi.quantity)::integer quantity from public.business_catalog_items ci join public.business_order_items oi on oi.item_id=ci.item_id where oi.order_id=proof.order_id group by ci.item_id,ci.stock_quantity order by ci.item_id loop
   update public.business_catalog_items set stock_quantity=item.stock_quantity+item.quantity,updated_at=clock_timestamp() where item_id=item.item_id;
   insert into public.business_inventory_movements(request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,invoice_id)
   select new.payment_id,f.branch_id,item.item_id,'pos_refund',item.stock_quantity,item.stock_quantity+item.quantity,proof.reason,proof.actor_id,new.invoice_id from public.business_order_fulfillments f where f.order_id=proof.order_id;
  end loop;
 end if;
 insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,after_data)
 select proof.actor_id::text,proof.actor_id,'product_fulfillment_refund','business_orders',proof.order_id::text,f.branch_id,proof.reason,jsonb_build_object('invoice_id',proof.invoice_id,'amount',new.amount,'restocked',proof.restock,'payment_id',new.payment_id) from public.business_order_fulfillments f where f.order_id=proof.order_id;
 return new;
end; $$;
revoke all on function private.restore_product_fulfillment_stock_after_refund() from public,anon,authenticated,service_role;
create trigger restore_product_fulfillment_stock_after_refund after insert on public.business_payment_events for each row execute function private.restore_product_fulfillment_stock_after_refund();

create or replace function private.shift_invoice_options(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare result jsonb;
begin
 if not coalesce(private.can_cashier_branch(p_branch),false) then raise exception 'Cashier branch permission required'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'invoice_id',i.invoice_id,'invoice_number',coalesce(i.display_number,i.invoice_id),'total',i.total,'status',i.status,
   'paid',exists(select 1 from public.business_payment_events p where p.invoice_id=i.invoice_id and p.event_type='sale'),
   'refunded',case when exists(select 1 from private.cashier_partial_refunds r where r.invoice_id=i.invoice_id) then coalesce((select sum(amount) filter(where event_type='refund')>=sum(amount) filter(where event_type='sale') from public.business_payment_events where invoice_id=i.invoice_id),false) else exists(select 1 from public.business_payment_events p where p.invoice_id=i.invoice_id and p.event_type='refund') end,
   'refunded_amount',coalesce((select sum(amount) from public.business_payment_events where invoice_id=i.invoice_id and event_type='refund'),0),
   'partially_refunded',coalesce((select sum(amount) filter(where event_type='refund')>0 and sum(amount) filter(where event_type='refund')<sum(amount) filter(where event_type='sale') from public.business_payment_events where invoice_id=i.invoice_id),false),
   'order_id',o.order_id,'order_type',o.order_type,'fulfillment_status',f.status,'fulfillment_method',f.fulfillment_method
 )),'[]') into result
 from (select * from public.business_invoices where branch_id=p_branch and status<>'void' and not(total=0 and coalesce(private.reward_invoice_coverage(invoice_id)->>'state'='covered_by_reward',false)) order by issued_at desc limit 200) i
 left join public.business_orders o on o.order_id=i.order_id left join public.business_order_fulfillments f on f.order_id=o.order_id;
 return result;
end; $$;
revoke all on function private.shift_invoice_options(uuid) from public,anon;
grant execute on function private.shift_invoice_options(uuid) to authenticated;
create or replace function public.shift_invoice_options(p_branch uuid) returns jsonb language sql security invoker set search_path=pg_catalog as $$select private.shift_invoice_options(p_branch);$$;
revoke all on function public.shift_invoice_options(uuid) from public,anon;
grant execute on function public.shift_invoice_options(uuid) to authenticated;
notify pgrst,'reload schema';
