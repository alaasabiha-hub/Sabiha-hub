begin;

-- Original customer bookings keep their canonical invoice. At insertion time
-- freeze its catalog prices and only the tax classification that the owner had
-- already reviewed for that branch/item. Missing or price-changing tax terms
-- are recorded as blockers; they are never filled with an assumed rate.
alter table public.business_invoices
  add column tax_terms_snapshot jsonb,
  add column accepted_tax_terms_snapshot jsonb,
  add column current_terms_snapshot jsonb;

create table private.customer_booking_tax_acceptances (
  invoice_id text primary key references public.business_invoices(invoice_id),
  request_id uuid not null unique,
  actor_id uuid not null references auth.users(id),
  branch_id uuid not null references public.business_branches(branch_id),
  quote_hash text not null check (quote_hash ~ '^[0-9a-f]{64}$'),
  snapshot jsonb not null,
  creator_xid bigint not null,
  accepted_at timestamptz not null default clock_timestamp()
);
create table private.customer_booking_tax_acceptance_commands (
  request_id uuid primary key,
  actor_id uuid not null references auth.users(id),
  payload jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.customer_booking_tax_acceptances enable row level security;
alter table private.customer_booking_tax_acceptance_commands enable row level security;
revoke all on private.customer_booking_tax_acceptances,
  private.customer_booking_tax_acceptance_commands from public,anon,authenticated,service_role;

create function private.customer_booking_invoice_tax_snapshot(p_invoice text,p_order uuid,p_branch uuid,p_total numeric)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare o public.business_orders; b public.bookings;
  line record; classification jsonb; operands jsonb:='[]'::jsonb; lines jsonb:='[]'::jsonb;
  calc jsonb; quote_lines jsonb; quote_total numeric; missing boolean:=false;
  state_name text; snapshot jsonb;
begin
  if p_invoice is null or p_invoice not like 'BOOKING-%' or p_order is null or p_branch is null or p_total is null then return null; end if;
  select * into o from public.business_orders where order_id=p_order and order_type='service'
    and created_by='customer_booking' and branch_id=p_branch and order_number=p_invoice;
  select * into b from public.bookings where id=o.booking_id and branch_id=o.branch_id;
  if o.order_id is null or b.id is null or p_invoice<>'BOOKING-'||b.id::text then
    raise exception 'Canonical original booking invoice required' using errcode='42501';
  end if;
  for line in select x.order_item_id,x.item_id,x.item_name,x.quantity,x.unit_price,x.subtotal,c.item_type
    from public.business_order_items x left join public.business_catalog_items c on c.item_id=x.item_id and c.branch_id=p_branch
    where x.order_id=p_order order by x.created_at,x.order_item_id loop
    if line.item_id is null or line.item_type is null or line.quantity<=0 or line.unit_price<0
       or round(line.unit_price*line.quantity,2)<>line.subtotal then
      raise exception 'Canonical frozen booking line required' using errcode='55000';
    end if;
    classification:=private.resolve_owner_reviewed_tax(p_branch,line.item_id);
    lines:=lines||jsonb_build_array(jsonb_build_object(
      'line_id',line.order_item_id::text,'item_id',line.item_id,'item_type',line.item_type,
      'name',line.item_name,'quantity',line.quantity,'unit_price',line.unit_price,
      'catalog_subtotal',line.subtotal,
      'classification',case when classification is null then null else
        classification-'evidence_reference' end));
    if classification is null then
      missing:=true;
    else
      operands:=operands||jsonb_build_array(jsonb_build_object(
        'line_id',line.order_item_id::text,'unit_price',line.unit_price,'quantity',line.quantity,
        'tax_mode',classification->'tax_mode','tax_rate',classification->'rate_percent',
        'tax_status','verified','legal_basis',classification->'legal_basis',
        'max_discount_percent',100,'allow_invoice_discount',true,'allow_stacking',false));
    end if;
  end loop;
  if jsonb_array_length(lines)=0 then raise exception 'Booking invoice requires frozen service lines' using errcode='55000'; end if;
  if missing then
    state_name:='review_required'; quote_total:=null;
  else
    calc:=private.cashier_tax_amounts_core(operands,'fixed',0);
    quote_lines:=calc->'lines'; quote_total:=(calc->>'total')::numeric;
    state_name:=case when quote_total=p_total then 'owner_reviewed_quote' else 'customer_acceptance_required' end;
  end if;
  snapshot:=jsonb_build_object('version','booking-tax-terms-v1','invoice_id',p_invoice,
    'order_id',p_order,'booking_id',b.id,'branch_id',p_branch,'currency','EGP',
    'captured_at',clock_timestamp(),'source','frozen_booking_order_items',
    'state',state_name,'original_invoice_total',p_total,'lines',lines,
    'tax_snapshot_required_before_collection',true,
    'tax_assumed',false,'customer_acceptance_required',state_name='customer_acceptance_required');
  if calc is not null then snapshot:=snapshot||jsonb_build_object('quote',calc,'proposed_invoice_total',quote_total); end if;
  return snapshot||jsonb_build_object('terms_hash',encode(extensions.digest(snapshot::text,'sha256'),'hex'));
end $$;
revoke all on function private.customer_booking_invoice_tax_snapshot(text,uuid,uuid,numeric) from public,anon,authenticated,service_role;

create function private.capture_customer_booking_invoice_tax_snapshot()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if new.created_by='customer_booking' and new.invoice_id like 'BOOKING-%' then
    new.tax_terms_snapshot:=private.customer_booking_invoice_tax_snapshot(new.invoice_id,new.order_id,new.branch_id,new.total);
    new.current_terms_snapshot:=new.tax_terms_snapshot;
  end if;
  return new;
end $$;
revoke all on function private.capture_customer_booking_invoice_tax_snapshot() from public,anon,authenticated,service_role;
create trigger capture_customer_booking_invoice_tax_snapshot
  before insert on public.business_invoices for each row
  execute function private.capture_customer_booking_invoice_tax_snapshot();

create table private.customer_booking_invoice_financial_revisions (
  revision_id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique,
  invoice_id text not null references public.business_invoices(invoice_id),
  branch_id uuid not null references public.business_branches(branch_id),
  actor_id uuid not null references auth.users(id),
  cashier_worker_id uuid references private.operational_workers(worker_id),
  manager_worker_id uuid references private.operational_workers(worker_id),
  approval_id uuid,
  prior_total numeric(12,2) not null,
  next_total numeric(12,2) not null,
  prior_discount numeric(12,2) not null,
  next_discount numeric(12,2) not null,
  snapshot jsonb not null,
  reason text not null check(length(trim(reason)) between 5 and 500),
  creator_xid bigint not null,
  created_at timestamptz not null default clock_timestamp(),
  check(next_total>=0 and next_discount>=prior_discount)
);
alter table private.customer_booking_invoice_financial_revisions enable row level security;
revoke all on private.customer_booking_invoice_financial_revisions from public,anon,authenticated,service_role;

create function private.guard_customer_booking_invoice_terms()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare evidence private.customer_booking_tax_acceptances;
  revision private.customer_booking_invoice_financial_revisions;
begin
  if new.tax_terms_snapshot is distinct from old.tax_terms_snapshot then
    raise exception 'Original booking price and tax snapshot are immutable' using errcode='55000';
  end if;
  if new.accepted_tax_terms_snapshot is distinct from old.accepted_tax_terms_snapshot then
    if old.accepted_tax_terms_snapshot is not null or new.accepted_tax_terms_snapshot is null
       or current_setting('app.customer_booking_tax_acceptance_invoice',true) is distinct from old.invoice_id then
      raise exception 'Customer tax-term acceptance must use the original booking quote' using errcode='42501';
    end if;
    select * into evidence from private.customer_booking_tax_acceptances
      where invoice_id=old.invoice_id and actor_id=auth.uid() and creator_xid=txid_current()
        and snapshot=new.accepted_tax_terms_snapshot;
    if not found or new.total is distinct from (new.accepted_tax_terms_snapshot#>>'{quote,total}')::numeric
       or new.discount is distinct from old.discount then
      raise exception 'Exact customer-accepted reviewed tax quote required' using errcode='42501';
    end if;
  elsif new.total is distinct from old.total or new.discount is distinct from old.discount then
    if old.created_by='customer_booking' and old.reward_snapshot is null then
      if current_setting('app.customer_booking_discount_invoice',true)=old.invoice_id then
        select * into revision from private.customer_booking_invoice_financial_revisions
          where invoice_id=old.invoice_id and request_id=nullif(current_setting('app.customer_booking_discount_request',true),'')::uuid
            and actor_id=auth.uid() and creator_xid=txid_current()
            and next_total=new.total and next_discount=new.discount
            and snapshot=new.current_terms_snapshot;
        if found then return new; end if;
      end if;
      raise exception 'Original booking financial terms require a separately approved revision' using errcode='55000';
    end if;
  end if;
  return new;
end $$;
revoke all on function private.guard_customer_booking_invoice_terms() from public,anon,authenticated,service_role;
create trigger guard_customer_booking_invoice_terms
  before update of total,discount,tax_terms_snapshot,accepted_tax_terms_snapshot
  on public.business_invoices for each row execute function private.guard_customer_booking_invoice_terms();

create function private.guard_customer_booking_invoice_current_terms()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare revision private.customer_booking_invoice_financial_revisions;
  acceptance private.customer_booking_tax_acceptances;
begin
  if new.current_terms_snapshot is not distinct from old.current_terms_snapshot then return new; end if;
  if old.created_by<>'customer_booking' or old.reward_snapshot is not null then
    raise exception 'Current booking terms may only change through a reviewed operation' using errcode='55000';
  end if;
  if current_setting('app.customer_booking_tax_acceptance_invoice',true)=old.invoice_id then
    select * into acceptance from private.customer_booking_tax_acceptances
      where invoice_id=old.invoice_id and actor_id=auth.uid() and creator_xid=txid_current()
        and snapshot=new.current_terms_snapshot;
    if found and new.total=(new.current_terms_snapshot#>>'{quote,total}')::numeric then return new; end if;
  end if;
  if current_setting('app.customer_booking_discount_invoice',true)=old.invoice_id then
    select * into revision from private.customer_booking_invoice_financial_revisions
      where invoice_id=old.invoice_id and request_id=nullif(current_setting('app.customer_booking_discount_request',true),'')::uuid
        and actor_id=auth.uid() and creator_xid=txid_current() and snapshot=new.current_terms_snapshot
        and next_total=new.total and next_discount=new.discount;
    if found then return new; end if;
  end if;
  raise exception 'Booking invoice terms require a matching customer acceptance or discount revision' using errcode='42501';
end $$;
revoke all on function private.guard_customer_booking_invoice_current_terms() from public,anon,authenticated,service_role;
create trigger guard_customer_booking_invoice_current_terms
  before update of current_terms_snapshot on public.business_invoices for each row
  execute function private.guard_customer_booking_invoice_current_terms();

create table private.customer_booking_invoice_discount_approvals (
  approval_id uuid primary key default gen_random_uuid(),
  approval_request_id uuid not null unique,
  token_hash text not null unique check(token_hash ~ '^[0-9a-f]{64}$'),
  actor_id uuid not null references auth.users(id),
  branch_id uuid not null references public.business_branches(branch_id),
  invoice_id text not null references public.business_invoices(invoice_id),
  cashier_worker_id uuid not null references private.operational_workers(worker_id),
  manager_worker_id uuid not null references private.operational_workers(worker_id),
  terms_hash text not null check(terms_hash ~ '^[0-9a-f]{64}$'),
  invoice_total numeric(12,2) not null,
  discount_mode text not null check(discount_mode in('fixed','percentage')),
  discount_value numeric(12,2) not null check(discount_value>0),
  discount_amount numeric(12,2) not null check(discount_amount>0),
  reason text not null check(length(trim(reason)) between 5 and 500),
  payload jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp()+interval '5 minutes',
  consumed_at timestamptz,
  consumed_request_id uuid unique,
  check(manager_worker_id<>cashier_worker_id),
  check(expires_at>created_at and expires_at<=created_at+interval '5 minutes'),
  check((consumed_at is null)=(consumed_request_id is null))
);
alter table private.customer_booking_invoice_discount_approvals enable row level security;
revoke all on private.customer_booking_invoice_discount_approvals from public,anon,authenticated,service_role;
alter table private.customer_booking_invoice_financial_revisions
  add constraint customer_booking_discount_approval_fk foreign key(approval_id)
  references private.customer_booking_invoice_discount_approvals(approval_id);
create table private.customer_booking_invoice_discount_commands (
  request_id uuid primary key,
  actor_id uuid not null references auth.users(id),
  payload jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);
alter table private.customer_booking_invoice_discount_commands enable row level security;
revoke all on private.customer_booking_invoice_discount_commands from public,anon,authenticated,service_role;

create function private.guard_booking_tax_witness_immutable()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  raise exception 'Booking tax acceptance and financial revisions are append-only' using errcode='55000';
end $$;
revoke all on function private.guard_booking_tax_witness_immutable() from public,anon,authenticated,service_role;
create trigger immutable_customer_booking_tax_acceptance
  before update or delete on private.customer_booking_tax_acceptances
  for each row execute function private.guard_booking_tax_witness_immutable();
create trigger immutable_customer_booking_tax_acceptance_command
  before update or delete on private.customer_booking_tax_acceptance_commands
  for each row execute function private.guard_booking_tax_witness_immutable();
create trigger immutable_customer_booking_invoice_financial_revision
  before update or delete on private.customer_booking_invoice_financial_revisions
  for each row execute function private.guard_booking_tax_witness_immutable();
create trigger immutable_customer_booking_invoice_discount_command
  before update or delete on private.customer_booking_invoice_discount_commands
  for each row execute function private.guard_booking_tax_witness_immutable();

create function private.guard_booking_discount_approval_consumption()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if tg_op='DELETE' then raise exception 'Booking discount approvals are retained' using errcode='55000'; end if;
  if (to_jsonb(new)-array['consumed_at','consumed_request_id']) is distinct from
     (to_jsonb(old)-array['consumed_at','consumed_request_id'])
     or old.consumed_at is not null or old.consumed_request_id is not null
     or new.consumed_at is null or new.consumed_request_id is null then
    raise exception 'Approval is immutable except for its single consumption' using errcode='55000';
  end if;
  return new;
end $$;
revoke all on function private.guard_booking_discount_approval_consumption() from public,anon,authenticated,service_role;
create trigger single_use_customer_booking_discount_approval
  before update or delete on private.customer_booking_invoice_discount_approvals
  for each row execute function private.guard_booking_discount_approval_consumption();

create function private.customer_booking_discount_quote(p_invoice text,p_mode text,p_value numeric)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; terms jsonb; line jsonb; operands jsonb:='[]'::jsonb;
  calc jsonb; base numeric; discount_amount numeric; result jsonb;
begin
  select * into i from public.business_invoices where invoice_id=p_invoice;
  if not found or i.created_by<>'customer_booking' or i.reward_snapshot is not null
     or p_mode not in('fixed','percentage') or p_value is null or p_value<=0
     or p_value::text in('NaN','Infinity','-Infinity') or round(p_value,2)<>p_value
     or (p_mode='percentage' and p_value>100) then raise exception 'Valid original booking invoice discount required' using errcode='22023'; end if;
  terms:=i.tax_terms_snapshot;
  if terms->>'state' not in('owner_reviewed_quote','customer_acceptance_required')
     or terms->'lines' is null or exists(select 1 from jsonb_array_elements(terms->'lines') x where x->'classification' is null) then
    raise exception 'Owner-reviewed tax and frozen price snapshot required before discount' using errcode='55000';
  end if;
  if i.current_terms_snapshot->>'state' not in('owner_reviewed_quote','customer_accepted')
     or i.discount<>0 or exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=p_invoice)
     or exists(select 1 from public.business_payment_events p where p.invoice_id=p_invoice) then
    raise exception 'Discount must be applied once before any collection to the original booking invoice' using errcode='55000';
  end if;
  for line in select value from jsonb_array_elements(terms->'lines') loop
    operands:=operands||jsonb_build_array(jsonb_build_object(
      'line_id',line->>'line_id','unit_price',line->'unit_price','quantity',line->'quantity',
      'tax_mode',line#>'{classification,tax_mode}','tax_rate',line#>'{classification,rate_percent}',
      'tax_status','verified','legal_basis',line#>'{classification,legal_basis}',
      'max_discount_percent',100,'allow_invoice_discount',true,'allow_stacking',false));
  end loop;
  calc:=private.cashier_tax_amounts_core(operands,'fixed',0);
  base:=(calc->>'subtotal_before_discount_exact')::numeric;
  discount_amount:=case when p_mode='percentage' then round(base*p_value/100,2) else p_value end;
  if discount_amount<=0 or discount_amount>base then raise exception 'Discount exceeds the reviewed pre-tax service value' using errcode='22023'; end if;
  calc:=private.cashier_tax_amounts_core(operands,'fixed',discount_amount);
  result:=calc||jsonb_build_object('kind','booking_invoice_discount_quote_v1','invoice_id',p_invoice,
    'branch_id',i.branch_id,'booking_id',(terms->>'booking_id'),'original_terms_hash',terms->>'terms_hash',
    'discount_mode',p_mode,'discount_value',p_value,'discount_amount',discount_amount,
    'discount_tax_treatment','commercial_before_tax','quote_only',true,'payment_recorded',false,
    'commission_basis','pre_discount_before_tax','commission_created',false);
  return result;
end $$;
revoke all on function private.customer_booking_discount_quote(text,text,numeric) from public,anon,authenticated,service_role;

-- Cashier can preview only a canonical booking invoice in the paired branch.
-- The response marks whether the active cashier's own ceiling is sufficient;
-- it never grants a discount or substitutes for manager PIN verification.
create function public.quote_customer_booking_invoice_discount(
  p_invoice text,p_mode text,p_value numeric
) returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; session_data jsonb; permissions jsonb; quote jsonb; amount numeric;
begin
  select * into i from public.business_invoices where invoice_id=p_invoice;
  if not found or i.branch_id is null
     or private.customer_booking_installment_branch(p_invoice) is distinct from i.branch_id then
    raise exception 'Original booking invoice in the paired branch required' using errcode='42501';
  end if;
  session_data:=private.require_cashier_pin_session(i.branch_id);
  if session_data is null then raise exception 'Active cashier PIN session required' using errcode='42501'; end if;
  permissions:=session_data->'permissions';
  quote:=private.customer_booking_discount_quote(p_invoice,p_mode,p_value);
  amount:=(quote->>'discount_amount')::numeric;
  return quote||jsonb_build_object('cashier_can_apply',
    coalesce((permissions->>'invoice_discount')::boolean,false)
      and coalesce((permissions->>'discount_order')::boolean,false)
      and (p_mode<>'percentage' or p_value<=coalesce((permissions->>'max_discount_percent')::numeric,0))
      and amount<=coalesce((permissions->>'max_discount_amount')::numeric,0));
end $$;
revoke all on function public.quote_customer_booking_invoice_discount(text,text,numeric) from public,anon,service_role;
grant execute on function public.quote_customer_booking_invoice_discount(text,text,numeric) to authenticated;

create function public.issue_cashier_booking_discount_approval(
  p_request uuid,p_invoice text,p_branch uuid,p_manager_worker uuid,p_manager_pin text,
  p_mode text,p_value numeric,p_reason text,p_token_hash text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); session_data jsonb; cashier_worker uuid; manager_pin private.cashier_worker_pins;
  manager private.operational_workers; i public.business_invoices; quote jsonb; payload jsonb;
  prior private.customer_booking_invoice_discount_approvals; amount numeric; perms jsonb; allowed boolean;
begin
  if actor is null or p_request is null or p_invoice is null or p_branch is null or p_manager_worker is null
     or p_manager_pin is null or p_manager_pin !~ '^[0-9]{6}$' or p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$'
     or length(trim(coalesce(p_reason,''))) not between 5 and 500 then
    raise exception 'Complete booking invoice discount approval required' using errcode='22023';
  end if;
  if not exists(select 1 from private.cashier_pin_branch_policy where branch_id=p_branch and pin_required) then
    raise exception 'Cashier PIN security must be enabled for manager approval' using errcode='42501';
  end if;
  session_data:=private.require_cashier_pin_session(p_branch);
  cashier_worker:=(session_data->>'worker_id')::uuid; perms:=session_data->'permissions';
  perform pg_advisory_xact_lock(hashtextextended('booking-discount-approval:'||p_request::text,0));
  select * into prior from private.customer_booking_invoice_discount_approvals where approval_request_id=p_request for update;
  if found then
    if prior.actor_id<>actor or prior.invoice_id<>p_invoice or prior.branch_id<>p_branch
       or prior.cashier_worker_id<>cashier_worker or prior.manager_worker_id<>p_manager_worker
       or prior.discount_mode<>p_mode or prior.discount_value<>p_value or prior.reason<>trim(p_reason)
       or prior.token_hash<>p_token_hash then raise exception 'Immutable original invoice approval retry' using errcode='22023'; end if;
    return prior.result;
  end if;
  select * into i from public.business_invoices where invoice_id=p_invoice and branch_id=p_branch for update;
  if not found or private.customer_booking_installment_branch(p_invoice) is distinct from p_branch then
    raise exception 'Canonical original booking invoice in the current branch required' using errcode='42501';
  end if;
  quote:=private.customer_booking_discount_quote(p_invoice,p_mode,p_value);
  amount:=(quote->>'discount_amount')::numeric;
  allowed:=coalesce((perms->>'invoice_discount')::boolean,false)
    and coalesce((perms->>'discount_order')::boolean,false)
    and (p_mode<>'percentage' or p_value<=coalesce((perms->>'max_discount_percent')::numeric,0))
    and amount<=coalesce((perms->>'max_discount_amount')::numeric,0);
  if allowed then raise exception 'Manager approval is not needed within the cashier permission limit' using errcode='22023'; end if;
  payload:=jsonb_build_object('invoice',p_invoice,'branch',p_branch,'cashier_worker',cashier_worker,
    'manager_worker',p_manager_worker,'terms_hash',quote->>'original_terms_hash','mode',p_mode,
    'value',p_value,'amount',amount,'reason',trim(p_reason));
  if p_manager_worker=cashier_worker then raise exception 'Independent manager approval required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cashier-pin:'||p_manager_worker::text,0));
  select * into manager_pin from private.cashier_worker_pins where worker_id=p_manager_worker and branch_id=p_branch for update;
  select * into manager from private.operational_workers where worker_id=p_manager_worker and branch_id=p_branch and is_active;
  if not found or not manager_pin.is_active or not coalesce((manager_pin.permissions->>'manager_discount_approval')::boolean,false)
     or manager_pin.worker_id is null or manager.worker_id is null or not manager.is_active
     or not private.cashier_manager_discount_approval_enabled(p_manager_worker,p_branch) then
    return jsonb_build_object('ok',false,'code','manager_not_authorized','invoice_id',p_invoice);
  end if;
  if manager_pin.locked_until>clock_timestamp() then return jsonb_build_object('ok',false,'locked',true); end if;
  if extensions.crypt(p_manager_pin,manager_pin.pin_hash)<>manager_pin.pin_hash then
    update private.cashier_worker_pins set failed_attempts=least(5,failed_attempts+1),
      locked_until=case when failed_attempts+1>=5 then clock_timestamp()+interval '15 minutes' else null end,
      updated_at=clock_timestamp() where worker_id=p_manager_worker;
    insert into private.cashier_pin_audit(actor_id,worker_id,branch_id,action,details)
      values(actor,p_manager_worker,p_branch,case when manager_pin.failed_attempts+1>=5 then 'pin_locked' else 'pin_failed' end,
        jsonb_build_object('purpose','booking_invoice_discount_approval','invoice_id',p_invoice));
    return jsonb_build_object('ok',false,'locked',manager_pin.failed_attempts+1>=5);
  end if;
  update private.cashier_worker_pins set failed_attempts=0,locked_until=null,updated_at=clock_timestamp() where worker_id=p_manager_worker;
  insert into private.customer_booking_invoice_discount_approvals(
    approval_request_id,token_hash,actor_id,branch_id,invoice_id,cashier_worker_id,manager_worker_id,
    terms_hash,invoice_total,discount_mode,discount_value,discount_amount,reason,payload,result)
  values(p_request,p_token_hash,actor,p_branch,p_invoice,cashier_worker,p_manager_worker,
    quote->>'original_terms_hash',i.total,p_mode,p_value,amount,trim(p_reason),payload,
    jsonb_build_object('ok',true,'invoice_id',p_invoice,'approval_request_id',p_request,'discount_amount',amount,
      'expires_in_seconds',300,'single_use',true,'same_original_booking_invoice',true)) returning * into prior;
  return prior.result;
end $$;
revoke all on function public.issue_cashier_booking_discount_approval(uuid,text,uuid,uuid,text,text,numeric,text,text) from public,anon,authenticated,service_role;
grant execute on function public.issue_cashier_booking_discount_approval(uuid,text,uuid,uuid,text,text,numeric,text,text) to authenticated;

create function public.apply_cashier_booking_invoice_discount(
  p_request uuid,p_invoice text,p_mode text,p_value numeric,p_reason text,p_manager_approval_token text default null
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); branch uuid; session_data jsonb; cashier_worker uuid; perms jsonb;
  i public.business_invoices; quote jsonb; amount numeric; allowed boolean; payload jsonb;
  prior private.customer_booking_invoice_discount_commands; approval private.customer_booking_invoice_discount_approvals;
  approval_id uuid; manager_worker uuid; snapshot jsonb; result jsonb;
begin
  if actor is null or p_request is null or p_invoice is null or length(trim(coalesce(p_reason,''))) not between 5 and 500 then
    raise exception 'Original booking invoice, discount reason and request required' using errcode='22023';
  end if;
  select branch_id into branch from public.business_invoices where invoice_id=p_invoice;
  if branch is null or private.customer_booking_installment_branch(p_invoice) is distinct from branch then
    raise exception 'Canonical original booking invoice required' using errcode='42501';
  end if;
  session_data:=private.require_cashier_pin_session(branch);
  if session_data is null then raise exception 'An active cashier PIN session is required to discount an original booking invoice' using errcode='42501'; end if;
  cashier_worker:=(session_data->>'worker_id')::uuid; perms:=session_data->'permissions';
  payload:=jsonb_build_object('invoice',p_invoice,'mode',p_mode,'value',p_value,'reason',trim(p_reason),
    'approval_hash',case when p_manager_approval_token is null then null else encode(extensions.digest(p_manager_approval_token,'sha256'),'hex') end);
  perform pg_advisory_xact_lock(hashtextextended('booking-discount-apply:'||p_request::text,0));
  select * into prior from private.customer_booking_invoice_discount_commands where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.payload-'amount'<>payload then raise exception 'Immutable booking discount retry' using errcode='22023'; end if;
    return prior.result;
  end if;
  quote:=private.customer_booking_discount_quote(p_invoice,p_mode,p_value);
  amount:=(quote->>'discount_amount')::numeric;
  allowed:=coalesce((perms->>'invoice_discount')::boolean,false)
    and coalesce((perms->>'discount_order')::boolean,false)
    and (p_mode<>'percentage' or p_value<=coalesce((perms->>'max_discount_percent')::numeric,0))
    and amount<=coalesce((perms->>'max_discount_amount')::numeric,0);
  payload:=payload||jsonb_build_object('amount',amount);
  perform pg_advisory_xact_lock(hashtextextended('cashier-installment-invoice:'||p_invoice,0));
  select * into i from public.business_invoices where invoice_id=p_invoice for update;
  if not found or i.branch_id<>branch or i.status<>'active' then raise exception 'Active original booking invoice required' using errcode='55000'; end if;
  if allowed then
    if p_manager_approval_token is not null then raise exception 'Manager approval token is unnecessary within the cashier limit' using errcode='22023'; end if;
  else
    if p_manager_approval_token is null or length(p_manager_approval_token) not between 40 and 200 then
      raise exception 'Manager PIN approval for this exact original invoice is required' using errcode='42501';
    end if;
    select * into approval from private.customer_booking_invoice_discount_approvals
      where token_hash=encode(extensions.digest(p_manager_approval_token,'sha256'),'hex') for update;
    if not found or approval.actor_id<>actor or approval.branch_id<>branch or approval.invoice_id<>p_invoice
       or approval.cashier_worker_id<>cashier_worker or approval.terms_hash<>quote->>'original_terms_hash'
       or approval.invoice_total<>i.total or approval.discount_mode<>p_mode or approval.discount_value<>p_value
       or approval.discount_amount<>amount or approval.reason<>trim(p_reason)
       or approval.consumed_at is not null or approval.expires_at<=clock_timestamp() then
      raise exception 'Manager approval is invalid, expired, or bound to another invoice/amount/employee' using errcode='42501';
    end if;
    approval_id:=approval.approval_id; manager_worker:=approval.manager_worker_id;
    update private.customer_booking_invoice_discount_approvals as a
      set consumed_at=clock_timestamp(),consumed_request_id=p_request
      where a.approval_id=approval.approval_id;
  end if;
  if i.current_terms_snapshot->>'state' not in('owner_reviewed_quote','customer_accepted')
     or i.total is distinct from (i.current_terms_snapshot#>>'{quote,total}')::numeric then
    raise exception 'Original booking terms changed; refresh and review before discount' using errcode='40001';
  end if;
  snapshot:=quote||jsonb_build_object('state','cashier_discount_applied','discount_reason',trim(p_reason),
    'cashier_worker_id',cashier_worker,'manager_worker_id',manager_worker,
    'discount_approval_id',approval_id,'accepted_at',clock_timestamp(),'quote_only',false,
    'payment_recorded',false,'commission_created',false);
  insert into private.customer_booking_invoice_financial_revisions(request_id,invoice_id,branch_id,actor_id,
    cashier_worker_id,manager_worker_id,approval_id,prior_total,next_total,prior_discount,next_discount,snapshot,reason,creator_xid)
  values(p_request,p_invoice,branch,actor,cashier_worker,manager_worker,approval_id,i.total,(quote->>'total')::numeric,
    i.discount,amount,snapshot,trim(p_reason),txid_current());
  result:=jsonb_build_object('invoice_id',p_invoice,'booking_invoice_reused',true,'discount_amount',amount,
    'previous_total',i.total,'total',(quote->>'total')::numeric,'tax_amount',(quote->>'tax_amount_exact')::numeric,
    'cashier_worker_id',cashier_worker,'manager_worker_id',manager_worker,'approval_id',approval_id,
    'reason',trim(p_reason),'commission_basis','before_discount_ex_tax','stock_changed',false,
    'payment_recorded',false,'single_use',true);
  insert into private.customer_booking_invoice_discount_commands(request_id,actor_id,payload,result)
    values(p_request,actor,payload,result);
  perform set_config('app.customer_booking_discount_invoice',p_invoice,true);
  perform set_config('app.customer_booking_discount_request',p_request::text,true);
  update public.business_invoices set total=(quote->>'total')::numeric,discount=amount,current_terms_snapshot=snapshot
    where invoice_id=p_invoice;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,reason,before_data,after_data)
    values(actor::text,actor,'cashier_booking_invoice_discount','business_invoices',p_invoice,branch,trim(p_reason),
      jsonb_build_object('total',i.total,'discount',i.discount),result||jsonb_build_object('quote_hash',quote->>'original_terms_hash'));
  return result;
end $$;
revoke all on function public.apply_cashier_booking_invoice_discount(uuid,text,text,numeric,text,text) from public,anon,service_role;
grant execute on function public.apply_cashier_booking_invoice_discount(uuid,text,text,numeric,text,text) to authenticated;

create function private.accept_customer_booking_tax_quote(p_request uuid,p_invoice text,p_terms_hash text)
returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare actor uuid:=auth.uid(); i public.business_invoices; o public.business_orders; terms jsonb;
  payload jsonb; prior private.customer_booking_tax_acceptance_commands; accepted jsonb; result jsonb;
begin
  if actor is null then raise exception 'Customer sign-in required' using errcode='42501'; end if;
  if p_request is null or p_invoice is null or p_terms_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Exact booking quote acceptance required' using errcode='22023';
  end if;
  payload:=jsonb_build_object('invoice_id',p_invoice,'terms_hash',p_terms_hash);
  perform pg_advisory_xact_lock(hashtextextended('booking-tax-accept-request:'||p_request,0));
  select * into prior from private.customer_booking_tax_acceptance_commands where request_id=p_request;
  if found then
    if prior.actor_id<>actor or prior.payload<>payload then raise exception 'Immutable tax acceptance retry' using errcode='22023'; end if;
    return prior.result;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('booking-tax-invoice:'||p_invoice,0));
  select * into strict i from public.business_invoices where invoice_id=p_invoice for update;
  select * into strict o from public.business_orders where order_id=i.order_id and customer_id=actor and branch_id=i.branch_id;
  terms:=i.tax_terms_snapshot;
  if i.created_by<>'customer_booking' or o.created_by<>'customer_booking' or o.order_type<>'service'
     or p_invoice<>'BOOKING-'||o.booking_id::text or i.reward_snapshot is not null or i.status<>'active'
     or i.discount<>0 or terms->>'state'<>'customer_acceptance_required'
     or terms->>'terms_hash'<>p_terms_hash or terms#>>'{quote,total}' is null
     or i.total is distinct from (terms->>'original_invoice_total')::numeric
     or exists(select 1 from private.cashier_invoice_payment_parts where invoice_id=p_invoice)
     or exists(select 1 from public.business_payment_events where invoice_id=p_invoice) then
    raise exception 'Booking quote is unavailable, changed, unreviewed, or already used' using errcode='55000';
  end if;
  accepted:=terms||jsonb_build_object('state','customer_accepted','accepted_by_customer',actor,
    'accepted_at',clock_timestamp(),'accepted_terms_hash',p_terms_hash,
    'customer_acceptance_required',false);
  insert into private.customer_booking_tax_acceptances(invoice_id,request_id,actor_id,branch_id,quote_hash,snapshot,creator_xid)
    values(p_invoice,p_request,actor,i.branch_id,p_terms_hash,accepted,txid_current());
  insert into private.customer_booking_tax_acceptance_commands(request_id,actor_id,payload,result)
    values(p_request,actor,payload,jsonb_build_object('invoice_id',p_invoice,'state','customer_accepted',
      'total',(terms#>>'{quote,total}')::numeric,'tax_amount',(terms#>>'{quote,tax_amount_exact}')::numeric,
      'terms_hash',p_terms_hash,'invoice_reused',true,'payment_recorded',false));
  perform set_config('app.customer_booking_tax_acceptance_invoice',p_invoice,true);
  update public.business_invoices set total=(terms#>>'{quote,total}')::numeric,
    accepted_tax_terms_snapshot=accepted,current_terms_snapshot=accepted where invoice_id=p_invoice;
  select c.result into result
    from private.customer_booking_tax_acceptance_commands c
    where c.request_id=p_request;
  insert into public.business_audit_log(actor,actor_id,action,entity,entity_id,branch_id,after_data)
    values(actor::text,actor,'customer_booking_tax_quote_accepted','business_invoices',p_invoice,i.branch_id,result);
  return result;
end $$;
revoke all on function private.accept_customer_booking_tax_quote(uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function private.accept_customer_booking_tax_quote(uuid,text,text) to authenticated;

create function public.accept_customer_booking_tax_quote(p_request uuid,p_invoice text,p_terms_hash text)
returns jsonb language sql volatile security invoker set search_path=pg_catalog as $$
  select private.accept_customer_booking_tax_quote(p_request,p_invoice,p_terms_hash)
$$;
revoke all on function public.accept_customer_booking_tax_quote(uuid,text,text) from public,anon,service_role;
grant execute on function public.accept_customer_booking_tax_quote(uuid,text,text) to authenticated;

create function private.customer_booking_tax_terms_collectible(p_invoice text)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select exists(select 1 from public.business_invoices i
    where i.invoice_id=p_invoice and i.created_by='customer_booking'
      and i.invoice_id like 'BOOKING-%'
      and ((i.current_terms_snapshot->>'state' in ('owner_reviewed_quote','customer_accepted','cashier_discount_applied')
          and (i.current_terms_snapshot#>>'{quote,total}')::numeric=i.total)
      ))
$$;
revoke all on function private.customer_booking_tax_terms_collectible(text) from public,anon,authenticated,service_role;

create or replace function private.customer_booking_installment_branch(p_invoice text)
returns uuid language sql stable security definer set search_path=pg_catalog as $$
  select b.branch_id
  from public.business_invoices i
  join public.business_orders o on o.order_id=i.order_id
  join public.bookings b on b.id=o.booking_id and b.branch_id=o.branch_id
  where i.invoice_id=p_invoice and i.invoice_id='BOOKING-'||b.id::text
    and i.created_by='customer_booking' and o.order_type='service' and o.created_by='customer_booking'
    and i.sale_type='service' and i.status='active' and i.reward_snapshot is null
    and i.total>0 and coalesce(i.discount,0)>=0
    and (select count(*) from public.business_orders x where x.booking_id=b.id and x.order_type='service')=1
    and (select count(*) from public.business_invoices x where x.order_id=o.order_id and x.status<>'void')=1
$$;
revoke all on function private.customer_booking_installment_branch(text) from public,anon,authenticated,service_role;

-- The installment engine still owns its durable cash/change/idempotency ledger;
-- relax only its old zero-discount condition when the reviewed immutable quote
-- and the new one-time discount revision agree with the invoice.
do $$
declare body text; old_fragment text; new_fragment text;
begin
  body:=pg_get_functiondef('private.record_cashier_installment(uuid,uuid,text,text,numeric,numeric,text,text,boolean,text)'::regprocedure);
  old_fragment:=$old$or coalesce(i.discount,0)<>0$old$;
  new_fragment:=$new$or i.discount<0$new$;
  if position(old_fragment in body)=0 then
    raise exception 'Original booking installment discount guard changed; review before replacing';
  end if;
  execute replace(body,old_fragment,new_fragment);
end $$;

create function private.get_booking_invoice_terms(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare i public.business_invoices; o public.business_orders; customer_access boolean; staff_access boolean;
  snapshot jsonb; paid boolean;
begin
  if auth.uid() is null or p_invoice is null then raise exception 'Sign in and exact invoice required' using errcode='42501'; end if;
  select * into i from public.business_invoices where invoice_id=p_invoice;
  if not found then raise exception 'Invoice unavailable' using errcode='42501'; end if;
  select * into o from public.business_orders where order_id=i.order_id and branch_id=i.branch_id;
  if not found then raise exception 'Original order unavailable' using errcode='42501'; end if;
  customer_access:=o.customer_id=auth.uid();
  select private.active_staff_role()='owner' or (private.can_cashier_branch(i.branch_id)
    and exists(select 1 from public.staff_profiles s where s.user_id=auth.uid() and s.is_active
      and coalesce((s.permissions->>'booking_management')::boolean,false))) into staff_access;
  if not coalesce(customer_access,false) and not coalesce(staff_access,false) then
    raise exception 'Customer ownership or branch booking permission required' using errcode='42501';
  end if;
  snapshot:=coalesce(i.current_terms_snapshot,i.tax_terms_snapshot);
  select exists(select 1 from public.business_payment_events e where e.invoice_id=p_invoice and e.event_type='sale')
    or exists(select 1 from private.cashier_invoice_payment_parts p where p.invoice_id=p_invoice) into paid;
  return jsonb_build_object('invoice_id',i.invoice_id,'booking_id',o.booking_id,'order_id',o.order_id,
    'branch_id',i.branch_id,'invoice_total',i.total,'discount',i.discount,'tax_amount',
      case when snapshot->>'state' in('owner_reviewed_quote','customer_accepted','cashier_discount_applied') then (snapshot#>>'{quote,tax_amount_exact}')::numeric else null end,
    'state',coalesce(snapshot->>'state','legacy_unreviewed'),'terms_hash',i.tax_terms_snapshot->>'terms_hash',
    'tax_assumed',false,'snapshot',snapshot,'collected',paid,
    'customer_acceptance_available',customer_access and snapshot->>'state'='customer_acceptance_required' and not paid and i.status='active',
    'collection_allowed',private.customer_booking_tax_terms_collectible(i.invoice_id),
    'payment_gateway_invoked',false);
end $$;
revoke all on function private.get_booking_invoice_terms(text) from public,anon,authenticated,service_role;
grant execute on function private.get_booking_invoice_terms(text) to authenticated;
create function public.get_booking_invoice_terms(p_invoice text)
returns jsonb language sql stable security invoker set search_path=pg_catalog as $$
  select private.get_booking_invoice_terms(p_invoice)
$$;
revoke all on function public.get_booking_invoice_terms(text) from public,anon,service_role;
grant execute on function public.get_booking_invoice_terms(text) to authenticated;

create function private.guard_customer_booking_tax_collection()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare i public.business_invoices;
begin
  if tg_table_name='cashier_invoice_payment_parts' then
    select * into i from public.business_invoices where invoice_id=new.invoice_id;
  elsif new.event_type='sale' then
    select * into i from public.business_invoices where invoice_id=new.invoice_id;
  else return new;
  end if;
  if i.created_by='customer_booking' and i.invoice_id like 'BOOKING-%'
     and not private.customer_booking_tax_terms_collectible(i.invoice_id) then
    raise exception 'Owner-reviewed tax snapshot and, when needed, customer acceptance are required before collection' using errcode='55000';
  end if;
  return new;
end $$;
revoke all on function private.guard_customer_booking_tax_collection() from public,anon,authenticated,service_role;
create trigger guard_customer_booking_tax_installment
  before insert on private.cashier_invoice_payment_parts for each row
  execute function private.guard_customer_booking_tax_collection();
create trigger guard_customer_booking_tax_sale
  before insert on public.business_payment_events for each row
  execute function private.guard_customer_booking_tax_collection();

create or replace function private.invoice_snapshot(p_invoice text) returns jsonb
language sql stable security definer set search_path=pg_catalog as $$
  select jsonb_build_object(
    'branch',jsonb_build_object('name_ar',b.name_ar,'name_en',b.name_en,'address_ar',b.address_ar,'address_en',b.address_en),
    'lines',coalesce((select jsonb_agg(jsonb_build_object('name',x.item_name,'quantity',x.quantity,'unit_price',x.unit_price,'subtotal',x.subtotal) order by x.created_at,x.order_item_id) from public.business_order_items x where x.order_id=i.order_id),jsonb_build_array(jsonb_build_object('name',i.service_name,'quantity',1,'unit_price',i.total+i.discount,'subtotal',i.total+i.discount))),
    'currency','EGP','discount',i.discount,'total',i.total,
    'tax_amount',case when i.current_terms_snapshot->>'state' in ('owner_reviewed_quote','customer_accepted','cashier_discount_applied') then (i.current_terms_snapshot#>>'{quote,tax_amount_exact}')::numeric else null end,
    'tax_configuration',coalesce(i.current_terms_snapshot->>'state',i.tax_terms_snapshot->>'state','not_recorded_in_legacy_invoice'),
    'tax_snapshot',coalesce(i.current_terms_snapshot,i.tax_terms_snapshot),
    'delivery_fee',(select delivery_fee from public.business_order_fulfillments f where f.order_id=i.order_id))
  from public.business_invoices i join public.business_branches b using(branch_id)
  where i.invoice_id=p_invoice
$$;
revoke all on function private.invoice_snapshot(text) from public,anon,authenticated,service_role;

create or replace function private.stamp_invoice_document()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if tg_op='INSERT' then
    update public.business_invoices set document_snapshot=private.invoice_snapshot(new.invoice_id),
      document_origin=(select public_origin from public.business_invoice_portal_settings where id)
      where invoice_id=new.invoice_id;
    return new;
  end if;
  if old.document_origin<>'' and new.document_origin is distinct from old.document_origin then
    raise exception 'Invoice QR origin is immutable';
  end if;
  if old.document_snapshot is not null and (new.document_snapshot is distinct from old.document_snapshot
      or new.document_token is distinct from old.document_token or new.branch_id is distinct from old.branch_id
      or new.order_id is distinct from old.order_id) then
    raise exception 'Invoice document identity and snapshot are immutable';
  end if;
  if new.total is distinct from old.total or new.discount is distinct from old.discount
      or new.accepted_tax_terms_snapshot is distinct from old.accepted_tax_terms_snapshot
      or new.current_terms_snapshot is distinct from old.current_terms_snapshot then
    new.document_snapshot:=old.document_snapshot||jsonb_build_object('total',new.total,'discount',new.discount,
      'tax_snapshot',coalesce(new.current_terms_snapshot,new.tax_terms_snapshot),
      'tax_configuration',coalesce(new.current_terms_snapshot->>'state',new.tax_terms_snapshot->>'state','not_recorded_in_legacy_invoice'),
      'tax_amount',case when new.current_terms_snapshot->>'state' in ('owner_reviewed_quote','customer_accepted','cashier_discount_applied') then (new.current_terms_snapshot#>>'{quote,tax_amount_exact}')::numeric else null end);
  end if;
  return new;
end $$;
revoke all on function private.stamp_invoice_document() from public,anon,authenticated,service_role;

notify pgrst,'reload schema';
commit;
