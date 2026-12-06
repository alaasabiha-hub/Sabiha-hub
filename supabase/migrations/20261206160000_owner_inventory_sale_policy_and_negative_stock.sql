begin;

-- Cashier inventory sale policy is owner controlled and branch scoped.
-- A missing row deliberately resolves to `allow`: unrecorded stock must not
-- prevent an otherwise valid cashier sale. Negative inventory is retained as
-- a real deficit, not silently clamped to zero.
create table if not exists private.branch_inventory_sale_policies (
  branch_id uuid primary key references public.business_branches(branch_id),
  policy text not null check (policy in ('allow','warn','block')),
  updated_by uuid,
  updated_at timestamptz not null default clock_timestamp()
);
revoke all on private.branch_inventory_sale_policies from public, anon, authenticated, service_role;

create table if not exists private.branch_inventory_sale_policy_requests (
  request_id uuid primary key,
  branch_id uuid not null references public.business_branches(branch_id),
  policy text not null check (policy in ('allow','warn','block')),
  actor_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
revoke all on private.branch_inventory_sale_policy_requests from public, anon, authenticated, service_role;

insert into private.branch_inventory_sale_policies(branch_id,policy,updated_by)
select branch_id,'allow',null
from public.business_branches
on conflict(branch_id) do nothing;

alter table public.business_inventory_movements
  add column if not exists before_quantity_was_untracked boolean not null default false;

alter table public.business_catalog_items
  drop constraint if exists business_catalog_items_stock_quantity_check;
alter table public.business_catalog_items
  add constraint business_catalog_items_stock_quantity_check
  check (stock_quantity is null or stock_quantity between -1000000000 and 1000000000);

alter table public.business_inventory_movements
  drop constraint if exists business_inventory_movements_after_quantity_check;
alter table public.business_inventory_movements
  add constraint business_inventory_movements_after_quantity_check
  check (after_quantity >= 0 or event_type in ('pos_sale','pos_refund','purchase_receipt','service_use','customer_fulfillment_sale'));

create or replace function private.cashier_inventory_sale_policy(p_branch uuid)
returns text language sql stable security definer set search_path=pg_catalog as $$
  select case when exists(select 1 from public.business_branches b where b.branch_id=p_branch)
    then coalesce((select s.policy from private.branch_inventory_sale_policies s where s.branch_id=p_branch),'allow')
    else 'block' end
$$;
revoke all on function private.cashier_inventory_sale_policy(uuid) from public,anon,authenticated,service_role;

create or replace function private.cashier_inventory_shortages(p_branch uuid,p_items jsonb)
returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'item_id',x.item_id,'name',x.name,'name_en',x.name_en,
    'available_quantity',x.available_quantity,'untracked',x.untracked,
    'requested_quantity',x.requested_quantity,'shortage_quantity',x.requested_quantity-x.available_quantity
  ) order by x.name,x.item_id),'[]'::jsonb)
  from (
    select c.item_id,c.name,c.name_en,greatest(coalesce(c.stock_quantity,0),0)::integer available_quantity,
      c.stock_quantity is null untracked,
      sum((i.value->>'quantity')::integer)::integer requested_quantity
    from jsonb_array_elements(coalesce(p_items,'[]'::jsonb)) i
    join public.business_catalog_items c on c.item_id=(i.value->>'item_id')::uuid
    where c.branch_id=p_branch and c.item_type='product'
    group by c.item_id,c.name,c.name_en,c.stock_quantity
  ) x
  where x.requested_quantity>x.available_quantity
$$;
revoke all on function private.cashier_inventory_shortages(uuid,jsonb) from public,anon,authenticated,service_role;

create or replace function private.get_inventory_sale_policy(p_branch uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare is_owner boolean; mode text;
begin
  if auth.uid() is null or not coalesce(private.can_inventory_branch(p_branch),false) then
    raise exception 'Inventory branch access required' using errcode='42501';
  end if;
  is_owner:=private.active_staff_role()='owner';
  select policy into mode from private.branch_inventory_sale_policies where branch_id=p_branch;
  return jsonb_build_object('branch_id',p_branch,'policy',coalesce(mode,'allow'),'is_owner',is_owner,
    'negative_stock_supported',true,'policy_options',jsonb_build_array('allow','warn','block'));
end$$;

create or replace function public.get_inventory_sale_policy(p_branch uuid)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.get_inventory_sale_policy(p_branch)
$$;
revoke all on function private.get_inventory_sale_policy(uuid),public.get_inventory_sale_policy(uuid) from public,anon;
grant execute on function private.get_inventory_sale_policy(uuid),public.get_inventory_sale_policy(uuid) to authenticated;

create or replace function private.save_inventory_sale_policy(p_request uuid,p_branch uuid,p_policy text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare prior private.branch_inventory_sale_policy_requests; old_policy text; result jsonb;
begin
  if auth.uid() is null or private.active_staff_role() is distinct from 'owner' then
    raise exception 'Owner authorization required' using errcode='42501';
  end if;
  if p_request is null or p_branch is null or p_policy not in ('allow','warn','block') then
    raise exception 'Valid branch inventory policy required' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('inventory-sale-policy:'||p_request::text,0));
  select * into prior from private.branch_inventory_sale_policy_requests where request_id=p_request;
  if found then
    if prior.actor_id<>auth.uid() or prior.branch_id<>p_branch or prior.policy<>p_policy then
      raise exception 'Policy request already used' using errcode='22023';
    end if;
    return prior.result;
  end if;
  if not exists(select 1 from public.business_branches where branch_id=p_branch and is_active) then
    raise exception 'Active branch required' using errcode='22023';
  end if;
  select policy into old_policy from private.branch_inventory_sale_policies where branch_id=p_branch for update;
  insert into private.branch_inventory_sale_policies(branch_id,policy,updated_by,updated_at)
    values(p_branch,p_policy,auth.uid(),clock_timestamp())
    on conflict(branch_id) do update set policy=excluded.policy,updated_by=excluded.updated_by,updated_at=excluded.updated_at;
  result:=jsonb_build_object('branch_id',p_branch,'policy',p_policy,'previous_policy',coalesce(old_policy,'allow'));
  insert into private.branch_inventory_sale_policy_requests(request_id,branch_id,policy,actor_id,result)
    values(p_request,p_branch,p_policy,auth.uid(),result);
  if coalesce(old_policy,'allow') is distinct from p_policy then
    insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,before_data,after_data,reason)
    values(auth.uid()::text,auth.uid(),'inventory_sale_policy_changed','branch_inventory_sale_policies',p_branch::text,p_branch,
      jsonb_build_object('policy',coalesce(old_policy,'allow')),jsonb_build_object('policy',p_policy),
      'Owner changed cashier policy for inventory shortages');
  end if;
  return result;
end$$;

create or replace function public.save_inventory_sale_policy(p_request uuid,p_branch uuid,p_policy text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.save_inventory_sale_policy(p_request,p_branch,p_policy)
$$;
revoke all on function private.save_inventory_sale_policy(uuid,uuid,text),public.save_inventory_sale_policy(uuid,uuid,text) from public,anon;
grant execute on function private.save_inventory_sale_policy(uuid,uuid,text),public.save_inventory_sale_policy(uuid,uuid,text) to authenticated;

-- Quote creation must remain available with missing/insufficient counted stock.
-- The reviewed quote reports the shortage; block-mode is enforced again at the
-- atomic invoice-posting boundary below.
do $$
declare fn text; patched text; original text;
begin
  select pg_get_functiondef('private.quote_cashier_cart(uuid,jsonb,text,numeric)'::regprocedure) into fn;
  original:=fn;
  fn:=replace(fn,
    'if exists(select 1 from jsonb_array_elements(p_items)x join public.business_catalog_items c on c.item_id=(x->>''item_id'')::uuid where c.item_type=''product'' group by c.item_id,c.stock_quantity having sum((x->>''quantity'')::integer)>c.stock_quantity)then raise exception ''Insufficient actual stock''using errcode=''55000'';end if;',
    '');
  if fn=original then raise exception 'Cashier quote inventory guard was not found; migration stopped safely'; end if;
  execute fn;

  select pg_get_functiondef('private.quote_cashier_cart_reviewed(uuid,jsonb,text,numeric)'::regprocedure) into fn;
  original:=fn;
  fn:=regexp_replace(fn,'issuance_ready:=unbound_services=0[^;]*;',
    'issuance_ready:=unbound_services=0 and coalesce((validated->>''staff_configuration_complete'')::boolean,false) and coalesce((calculated->>''total'')::numeric,0)>0 and (private.cashier_inventory_sale_policy(p_branch)<>''block'' or jsonb_array_length(private.cashier_inventory_shortages(p_branch,validated->''lines''))=0);','g');
  if fn=original then raise exception 'Reviewed quote readiness expression was not found; migration stopped safely'; end if;
  fn:=replace(fn,'''can_issue'',issuance_ready,''quote_only'',true',
    '''can_issue'',issuance_ready,''inventory_policy'',private.cashier_inventory_sale_policy(p_branch),''inventory_shortages'',private.cashier_inventory_shortages(p_branch,validated->''lines''),''quote_only'',true');
  if fn=original then raise exception 'Reviewed quote return shape was not updated; migration stopped safely'; end if;
  execute fn;
end$$;

-- The latest cashier issuance functions lock every catalog row first. Keep that
-- lock and idempotency model; only the stock policy decision changes. Null stock
-- means unknown/unrecorded and is treated as zero for movement accounting.
do $$
declare fn text; original text; patched text; fn_name text;
begin
  foreach fn_name in array array['issue_cashier_invoice','issue_cashier_mixed_invoice'] loop
    select pg_get_functiondef(p.oid) into fn
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='private' and p.proname=fn_name
    order by p.oid desc limit 1;
    if fn is null then raise exception 'Expected cashier issuer % not found',fn_name; end if;
    original:=fn;
    fn:=replace(fn,
      'select c.item_id,c.stock_quantity,sum((x.value->>''quantity'')::integer)::integer quantity',
      'select c.item_id,coalesce(c.stock_quantity,0) stock_quantity,c.stock_quantity is null untracked,sum((x.value->>''quantity'')::integer)::integer quantity');
    fn:=replace(fn,
      'request_id,branch_id,item_id,event_type,before_quantity,after_quantity,reason,actor_id,invoice_id)values(p_request,p_branch,stock.item_id,''pos_sale'',stock.stock_quantity,stock.stock_quantity-stock.quantity,''Issued cashier product invoice'',actor,invoice)',
      'request_id,branch_id,item_id,event_type,before_quantity,after_quantity,before_quantity_was_untracked,reason,actor_id,invoice_id)values(p_request,p_branch,stock.item_id,''pos_sale'',stock.stock_quantity,stock.stock_quantity-stock.quantity,stock.untracked,''Issued cashier product invoice'',actor,invoice)');
    fn:=replace(fn,
      'if stock.quantity>stock.stock_quantity then raise exception ''Insufficient stock''using errcode=''55000'';end if;',
      'if stock.quantity>stock.stock_quantity and private.cashier_inventory_sale_policy(p_branch)=''block'' then raise exception ''Insufficient stock''using errcode=''55000'';end if;');
    fn:=replace(fn,
      'if exists(select 1 from public.business_catalog_items c where c.item_id in(select(value->>''item_id'')::uuid from jsonb_array_elements(current_quote->''lines''))and c.stock_quantity is null)then raise exception ''Tracked product stock required''using errcode=''55000'';end if;',
      'if private.cashier_inventory_sale_policy(p_branch)=''block'' and jsonb_array_length(private.cashier_inventory_shortages(p_branch,current_quote->''lines''))>0 then raise exception ''Insufficient stock''using errcode=''55000'';end if;');
    fn:=replace(fn,
      '(current_quote-''as_of'')is distinct from(d.quote-''as_of'')',
      '(current_quote-''as_of''-''inventory_policy''-''inventory_shortages'')is distinct from(d.quote-''as_of''-''inventory_policy''-''inventory_shortages'')');
    if fn=original or position('stock.untracked' in fn)=0 or position('c.stock_quantity is null untracked' in fn)=0 then
      raise exception 'Stock movement accounting patch did not match cashier issuer %',fn_name;
    end if;
    execute fn;
  end loop;
end$$;

-- Material recipes are operational evidence. Missing stock/cost must be visible
-- as a negative quantity and unknown cost, never a reason to block service work.
do $$
declare fn text; original text;
begin
  select pg_get_functiondef('private.consume_service_material_recipe()'::regprocedure) into fn;
  original:=fn;
  fn:=replace(fn,'material.stock_quantity is null','false');
  fn:=replace(fn,'before_qty:=material.stock_quantity; after_qty:=before_qty-(line->>''quantity'')::integer;','before_qty:=coalesce(material.stock_quantity,0); after_qty:=before_qty-(line->>''quantity'')::integer;');
  fn:=replace(fn,
    'event_type,before_quantity,after_quantity,reason,actor_id,invoice_id)',
    'event_type,before_quantity,after_quantity,before_quantity_was_untracked,reason,actor_id,invoice_id)');
  fn:=replace(fn,'''service_use'',before_qty,after_qty,','''service_use'',before_qty,after_qty,material.stock_quantity is null,');
  fn:=replace(fn,'if after_qty<0 then raise exception ''Insufficient service material stock: %'',material.name using errcode=''55000''; end if;','');
  if fn=original then raise exception 'Cashier service-material guard was not found'; end if;
  execute fn;

  select pg_get_functiondef('private.consume_customer_booking_material(uuid,uuid)'::regprocedure) into fn;
  original:=fn;
  fn:=replace(fn,'or material.stock_quantity is null','');
  fn:=replace(fn,'before_qty:=material.stock_quantity;','before_qty:=coalesce(material.stock_quantity,0);');
  fn:=replace(fn,
    'before_quantity,after_quantity,reason,actor_id,invoice_id)',
    'before_quantity,after_quantity,before_quantity_was_untracked,reason,actor_id,invoice_id)');
  fn:=replace(fn,'''service_use'',before_qty,after_qty,','''service_use'',before_qty,after_qty,material.stock_quantity is null,');
  fn:=replace(fn,'if after_qty<0 then raise exception ''Insufficient service material stock: %'',material.name using errcode=''55000''; end if;','');
  if fn=original then raise exception 'Customer-booking service-material guard was not found'; end if;
  execute fn;
end$$;

-- Notify only when a sale/service-use crosses into zero or deficit. A sustained
-- deficit does not flood the owner inbox on every subsequent line.
do $$
declare fn text; original text;
begin
  select pg_get_functiondef('private.admin_notification_source_trigger()'::regprocedure) into fn;
  original:=fn;
  fn:=replace(fn,
    'if new.after_quantity>0 then return new;end if;v_id:=new.movement_id;v_branch:=new.branch_id;v_category:=''inventory'';v_template:=''inventory_zero'';v_revision:=''zero:''||new.after_quantity::text;',
    'if new.event_type not in (''pos_sale'',''service_use'',''customer_fulfillment_sale'') or new.before_quantity<0 or new.after_quantity>0 then return new;end if;v_id:=new.movement_id;v_branch:=new.branch_id;v_category:=''inventory'';v_template:=''inventory_zero'';v_revision:=''threshold:''||new.before_quantity::text||'':''||new.after_quantity::text;');
  if fn=original then raise exception 'Inventory notification threshold was not found'; end if;
  execute fn;
  select pg_get_functiondef('private.admin_notification_template(text)'::regprocedure) into fn;
  fn:=replace(fn,'وصل مخزون أحد الأصناف إلى الصفر.','انخفض مخزون صنف أثناء البيع أو استهلاك مواد الخدمة إلى الصفر أو أقل.');
  fn:=replace(fn,'An item’s stock reached zero.','A sale or service use brought an item to zero or below.');
  execute fn;
end$$;

create or replace function private.owner_inventory_sale_policy_context(p_branch uuid)
returns jsonb language sql stable security definer set search_path=pg_catalog as $$
  select private.get_inventory_sale_policy(p_branch)
$$;
revoke all on function private.owner_inventory_sale_policy_context(uuid) from public,anon,authenticated,service_role;

notify pgrst,'reload schema';
commit;
