begin;

-- Preserve the amount actually handed over and the change returned without
-- inflating the cash ledger: the payment event remains the net invoice amount.
create table private.cashier_cash_tender_details (
  payment_id uuid primary key references public.business_payment_events(payment_id),
  invoice_id text not null unique references public.business_invoices(invoice_id),
  shift_id uuid not null references public.business_cashier_shifts(shift_id),
  actor_id uuid not null references auth.users(id),
  tendered_amount numeric(12,2) not null check(tendered_amount > 0),
  collected_amount numeric(12,2) not null check(collected_amount > 0),
  change_amount numeric(12,2) not null check(change_amount >= 0),
  creator_xid bigint not null,
  created_at timestamptz not null default clock_timestamp(),
  check(tendered_amount = collected_amount + change_amount)
);
alter table private.cashier_cash_tender_details enable row level security;
revoke all on private.cashier_cash_tender_details from public,anon,authenticated,service_role;
create trigger immutable_cashier_cash_tender before update or delete
  on private.cashier_cash_tender_details for each row execute function private.immutable_loyalty_policy();

create function private.guard_cashier_cash_tender_details()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare e public.business_payment_events;
begin
  select * into e from public.business_payment_events where payment_id=new.payment_id;
  if not found or e.invoice_id<>new.invoice_id or e.shift_id<>new.shift_id or e.actor_id<>new.actor_id
    or e.method<>'cash' or e.event_type<>'sale' or e.amount<>new.collected_amount
    or new.actor_id<>auth.uid() or new.creator_xid<>txid_current() then
    raise exception 'Exact current cash tender proof required' using errcode='42501';
  end if;
  return new;
end $$;
revoke all on function private.guard_cashier_cash_tender_details() from public,anon,authenticated,service_role;
create trigger verify_cashier_cash_tender_details before insert
  on private.cashier_cash_tender_details for each row execute function private.guard_cashier_cash_tender_details();

create function private.confirm_cashier_cash_payment_with_tender(
  p_request uuid,p_shift uuid,p_invoice text,p_cash_tendered numeric,
  p_expected_payable numeric,p_credit_version text
) returns jsonb language plpgsql volatile security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings;actor uuid;existing public.business_payment_events;
  detail private.cashier_cash_tender_details;result jsonb;due numeric;
begin
  select * into p from private.cashier_invoice_postings where invoice_id=p_invoice;
  if not found then raise exception 'Cashier invoice required' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(p.branch_id);
  if p_request is null or p_shift is null or p_cash_tendered is null or p_cash_tendered<=0
    or round(p_cash_tendered,2)<>p_cash_tendered
    or ((p_expected_payable is null)<>(p_credit_version is null)) then
    raise exception 'Exact cash tender and current invoice confirmation required' using errcode='22023';
  end if;
  due:=private.cashier_invoice_payable(p_invoice);
  if due<=0 or p_cash_tendered<due then raise exception 'Cash tender must cover current payable' using errcode='22023'; end if;
  if p_expected_payable is not null and
    (p_expected_payable<>due or p_credit_version<>private.cashier_unpaid_credit_version(p_invoice)) then
    raise exception 'Payable or credits changed; review current amount before collecting' using errcode='40001';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('cashier-cash-tender:'||p_invoice,0));
  select * into existing from public.business_payment_events where invoice_id=p_invoice and event_type='sale';
  if found then
    select * into detail from private.cashier_cash_tender_details where payment_id=existing.payment_id;
    if not found or existing.payment_id<>p_request or existing.shift_id<>p_shift or existing.actor_id<>actor
      or detail.tendered_amount<>p_cash_tendered or detail.collected_amount<>due then
      raise exception 'Cash already confirmed with different or incomplete tender evidence' using errcode='40001';
    end if;
    return jsonb_build_object('payment_id',existing.payment_id,'invoice_id',p_invoice,'sale_recorded',true,
      'cash_tendered',detail.tendered_amount,'collected_amount',detail.collected_amount,'change_given',detail.change_amount);
  end if;

  if p_expected_payable is null then
    result:=private.confirm_cashier_cash_payment(p_request,p_shift,p_invoice);
  else
    result:=private.confirm_cashier_adjusted_cash(p_request,p_shift,p_invoice,p_expected_payable,p_credit_version);
  end if;
  select * into strict existing from public.business_payment_events where payment_id=(result->>'payment_id')::uuid;
  if existing.method<>'cash' or existing.event_type<>'sale' or existing.amount<>due
    or existing.shift_id<>p_shift or existing.actor_id<>actor then
    raise exception 'Canonical cash collection did not match current sale' using errcode='55000';
  end if;
  insert into private.cashier_cash_tender_details(payment_id,invoice_id,shift_id,actor_id,
    tendered_amount,collected_amount,change_amount,creator_xid)
  values(existing.payment_id,p_invoice,p_shift,actor,p_cash_tendered,due,p_cash_tendered-due,txid_current());
  return jsonb_build_object('payment_id',existing.payment_id,'invoice_id',p_invoice,'sale_recorded',true,
    'cash_tendered',p_cash_tendered,'collected_amount',due,'change_given',p_cash_tendered-due);
end $$;

create function public.confirm_cashier_cash_payment_with_tender(
  p_request uuid,p_shift uuid,p_invoice text,p_cash_tendered numeric,
  p_expected_payable numeric,p_credit_version text
) returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.confirm_cashier_cash_payment_with_tender($1,$2,$3,$4,$5,$6)
$$;

create function private.get_cashier_cash_tender(p_invoice text)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog as $$
declare p private.cashier_invoice_postings;d private.cashier_cash_tender_details;actor uuid;
begin
  select * into p from private.cashier_invoice_postings where invoice_id=p_invoice;
  if not found then raise exception 'Cashier invoice required' using errcode='42501'; end if;
  actor:=private.cashier_cart_actor(p.branch_id);
  select * into d from private.cashier_cash_tender_details where invoice_id=p_invoice;
  if not found then return jsonb_build_object('exists',false); end if;
  if d.actor_id<>actor and private.active_staff_role() not in('owner','manager') then
    raise exception 'Authorized cashier required' using errcode='42501';
  end if;
  return jsonb_build_object('exists',true,'payment_id',d.payment_id,'tendered_amount',d.tendered_amount,
    'collected_amount',d.collected_amount,'change_given',d.change_amount,'created_at',d.created_at);
end $$;
create function public.get_cashier_cash_tender(p_invoice text)
returns jsonb language sql security invoker set search_path=pg_catalog as $$
  select private.get_cashier_cash_tender($1)
$$;

revoke all on function private.confirm_cashier_cash_payment_with_tender(uuid,uuid,text,numeric,numeric,text),
  public.confirm_cashier_cash_payment_with_tender(uuid,uuid,text,numeric,numeric,text),
  private.get_cashier_cash_tender(text),public.get_cashier_cash_tender(text)
  from public,anon,authenticated,service_role;
grant execute on function public.confirm_cashier_cash_payment_with_tender(uuid,uuid,text,numeric,numeric,text),
  public.get_cashier_cash_tender(text) to authenticated;

notify pgrst,'reload schema';
commit;
