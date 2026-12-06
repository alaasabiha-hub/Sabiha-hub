-- Customer-owned address book for delivery checkout. Addresses are private
-- customer data; checkout still revalidates service zones and price on server.
create table public.customer_delivery_addresses (
  address_id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete cascade,
  label text not null check (length(trim(label)) between 2 and 60),
  address text not null check (length(trim(address)) between 10 and 700),
  phone text not null check (phone ~ '^\+[1-9][0-9]{7,14}$'),
  delivery_note text check (delivery_note is null or length(delivery_note) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (customer_id, label)
);

create index customer_delivery_addresses_owner_idx
  on public.customer_delivery_addresses(customer_id, created_at desc);

alter table public.customer_delivery_addresses enable row level security;
revoke all on public.customer_delivery_addresses from anon, authenticated;
grant select, insert, update, delete on public.customer_delivery_addresses to authenticated;
grant all on public.customer_delivery_addresses to service_role;

create policy customer_delivery_addresses_read_own
  on public.customer_delivery_addresses for select to authenticated
  using (
    customer_id = (select auth.uid())
    and (select private.active_staff_role()) is null
    and exists (select 1 from public.customers c where c.id = (select auth.uid()))
  );

create policy customer_delivery_addresses_insert_own
  on public.customer_delivery_addresses for insert to authenticated
  with check (
    customer_id = (select auth.uid())
    and (select private.active_staff_role()) is null
    and exists (select 1 from public.customers c where c.id = (select auth.uid()))
  );

create policy customer_delivery_addresses_update_own
  on public.customer_delivery_addresses for update to authenticated
  using (
    customer_id = (select auth.uid())
    and (select private.active_staff_role()) is null
    and exists (select 1 from public.customers c where c.id = (select auth.uid()))
  )
  with check (
    customer_id = (select auth.uid())
    and (select private.active_staff_role()) is null
    and exists (select 1 from public.customers c where c.id = (select auth.uid()))
  );

create policy customer_delivery_addresses_delete_own
  on public.customer_delivery_addresses for delete to authenticated
  using (
    customer_id = (select auth.uid())
    and (select private.active_staff_role()) is null
    and exists (select 1 from public.customers c where c.id = (select auth.uid()))
  );

create function private.touch_customer_delivery_address()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  new.updated_at := clock_timestamp();
  return new;
end;
$$;
revoke all on function private.touch_customer_delivery_address() from public, anon, authenticated;
create trigger customer_delivery_addresses_touch_updated_at
  before update on public.customer_delivery_addresses
  for each row execute function private.touch_customer_delivery_address();
