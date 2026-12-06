begin;

-- Preserve the paired terminal Auth identity for RLS/FKs, while adding the
-- authenticated operational worker to transaction and audit evidence.
alter table public.business_invoices
  add column if not exists cashier_worker_id uuid references private.operational_workers(worker_id) on delete set null;
alter table public.business_payment_events
  add column if not exists cashier_worker_id uuid references private.operational_workers(worker_id) on delete set null;
alter table public.business_cashier_shifts
  add column if not exists cashier_worker_id uuid references private.operational_workers(worker_id) on delete set null;
alter table public.business_audit_log
  add column if not exists cashier_worker_id uuid references private.operational_workers(worker_id) on delete set null;
alter table private.cashier_invoice_payment_parts
  add column if not exists cashier_worker_id uuid references private.operational_workers(worker_id) on delete set null;
alter table private.cashier_cash_tender_details
  add column if not exists cashier_worker_id uuid references private.operational_workers(worker_id) on delete set null;

create index if not exists business_invoices_cashier_worker_time
  on public.business_invoices(cashier_worker_id,issued_at desc) where cashier_worker_id is not null;
create index if not exists business_payment_events_cashier_worker_time
  on public.business_payment_events(cashier_worker_id,created_at desc) where cashier_worker_id is not null;
create index if not exists business_audit_log_cashier_worker_time
  on public.business_audit_log(cashier_worker_id,created_at desc) where cashier_worker_id is not null;
create index if not exists cashier_invoice_payment_parts_worker_time
  on private.cashier_invoice_payment_parts(cashier_worker_id,created_at desc) where cashier_worker_id is not null;

create or replace function private.current_cashier_worker_id(p_branch uuid)
returns uuid language plpgsql stable security definer set search_path=pg_catalog as $$
declare headers jsonb; token text; worker uuid;
begin
  if p_branch is null or auth.uid() is null then return null; end if;
  begin
    headers:=nullif(current_setting('request.headers',true),'')::jsonb;
  exception when others then headers:='{}'::jsonb;
  end;
  token:=headers->>'x-cashier-pin-session';
  if token is null or length(token)<40 or length(token)>200 then return null; end if;
  select s.worker_id into worker
  from private.cashier_pin_sessions s
  join private.operational_workers w on w.worker_id=s.worker_id
  join private.cashier_terminals t on t.auth_user_id=s.auth_user_id
    and t.branch_id=s.branch_id and t.is_active and t.revoked_at is null
  where s.token_hash=encode(extensions.digest(token,'sha256'),'hex')
    and s.auth_user_id=auth.uid() and s.branch_id=p_branch
    and s.revoked_at is null and s.expires_at>clock_timestamp()
    and s.permissions->'cashier'='true'::jsonb
    and w.branch_id=p_branch and w.is_active;
  return worker;
end $$;
revoke all on function private.current_cashier_worker_id(uuid) from public,anon,authenticated,service_role;

create or replace function private.stamp_cashier_worker_on_invoice()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if tg_op='UPDATE' then
    new.cashier_worker_id:=old.cashier_worker_id;
  else
    new.cashier_worker_id:=private.current_cashier_worker_id(new.branch_id);
  end if;
  return new;
end $$;
revoke all on function private.stamp_cashier_worker_on_invoice() from public,anon,authenticated,service_role;
drop trigger if exists stamp_cashier_worker_on_invoice on public.business_invoices;
create trigger stamp_cashier_worker_on_invoice before insert or update of cashier_worker_id
  on public.business_invoices for each row execute function private.stamp_cashier_worker_on_invoice();

create or replace function private.stamp_cashier_worker_on_payment_event()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare b uuid;
begin
  if tg_op='UPDATE' then
    new.cashier_worker_id:=old.cashier_worker_id;
  else
    select branch_id into b from public.business_invoices where invoice_id=new.invoice_id;
    new.cashier_worker_id:=private.current_cashier_worker_id(b);
  end if;
  return new;
end $$;
revoke all on function private.stamp_cashier_worker_on_payment_event() from public,anon,authenticated,service_role;
drop trigger if exists stamp_cashier_worker_on_payment_event on public.business_payment_events;
create trigger stamp_cashier_worker_on_payment_event before insert or update of cashier_worker_id
  on public.business_payment_events for each row execute function private.stamp_cashier_worker_on_payment_event();

create or replace function private.stamp_cashier_worker_on_shift()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if tg_op='UPDATE' then
    new.cashier_worker_id:=old.cashier_worker_id;
  else
    new.cashier_worker_id:=private.current_cashier_worker_id(new.branch_id);
  end if;
  return new;
end $$;
revoke all on function private.stamp_cashier_worker_on_shift() from public,anon,authenticated,service_role;
drop trigger if exists stamp_cashier_worker_on_shift on public.business_cashier_shifts;
create trigger stamp_cashier_worker_on_shift before insert or update of cashier_worker_id
  on public.business_cashier_shifts for each row execute function private.stamp_cashier_worker_on_shift();

create or replace function private.stamp_cashier_worker_on_audit()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare worker uuid; name text;
begin
  if tg_op='UPDATE' then
    new.cashier_worker_id:=old.cashier_worker_id;
    return new;
  end if;
  worker:=private.current_cashier_worker_id(new.branch_id);
  if worker is not null then
    select full_name into name from private.operational_workers where worker_id=worker;
    new.cashier_worker_id:=worker;
    new.actor:=coalesce(name,new.actor);
    new.after_data:=coalesce(new.after_data,'{}'::jsonb)||jsonb_build_object(
      'cashier_worker_id',worker,'cashier_name',coalesce(name,'')
    );
  end if;
  return new;
end $$;
revoke all on function private.stamp_cashier_worker_on_audit() from public,anon,authenticated,service_role;
drop trigger if exists stamp_cashier_worker_on_audit on public.business_audit_log;
create trigger stamp_cashier_worker_on_audit before insert or update of cashier_worker_id
  on public.business_audit_log for each row execute function private.stamp_cashier_worker_on_audit();

create or replace function private.stamp_cashier_worker_on_payment_part()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
  if tg_op='UPDATE' then
    new.cashier_worker_id:=old.cashier_worker_id;
  else
    new.cashier_worker_id:=private.current_cashier_worker_id(new.branch_id);
  end if;
  return new;
end $$;
revoke all on function private.stamp_cashier_worker_on_payment_part() from public,anon,authenticated,service_role;
drop trigger if exists stamp_cashier_worker_on_payment_part on private.cashier_invoice_payment_parts;
create trigger stamp_cashier_worker_on_payment_part before insert or update of cashier_worker_id
  on private.cashier_invoice_payment_parts for each row execute function private.stamp_cashier_worker_on_payment_part();

create or replace function private.stamp_cashier_worker_on_cash_tender()
returns trigger language plpgsql security definer set search_path=pg_catalog as $$
declare b uuid;
begin
  if tg_op='UPDATE' then
    new.cashier_worker_id:=old.cashier_worker_id;
  else
    select branch_id into b from public.business_cashier_shifts where shift_id=new.shift_id;
    new.cashier_worker_id:=private.current_cashier_worker_id(b);
  end if;
  return new;
end $$;
revoke all on function private.stamp_cashier_worker_on_cash_tender() from public,anon,authenticated,service_role;
drop trigger if exists stamp_cashier_worker_on_cash_tender on private.cashier_cash_tender_details;
create trigger stamp_cashier_worker_on_cash_tender before insert or update of cashier_worker_id
  on private.cashier_cash_tender_details for each row execute function private.stamp_cashier_worker_on_cash_tender();

-- A cash-change proof must carry the same worker as the canonical payment.
do $$ declare d text; old_fragment text; new_fragment text;
begin
  d:=pg_get_functiondef('private.guard_cashier_cash_tender_details()'::regprocedure);
  old_fragment:=$old$or e.method<>'cash' or e.event_type<>'sale' or e.amount<>new.collected_amount$old$;
  new_fragment:=$new$or e.method<>'cash' or e.event_type<>'sale' or e.amount<>new.collected_amount
    or e.cashier_worker_id is distinct from new.cashier_worker_id$new$;
  if position(old_fragment in d)=0 then raise exception 'Cash tender guard changed; review worker attribution'; end if;
  execute replace(d,old_fragment,new_fragment);
end $$;

notify pgrst,'reload schema';
commit;
