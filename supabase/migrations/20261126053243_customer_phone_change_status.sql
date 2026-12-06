begin;

-- Customer self-service reads only the caller's latest phone-change status.
-- The requested number itself, the owner's review evidence, and audit details
-- stay private. Email verification is not represented as phone ownership.
create or replace function private.get_my_customer_phone_change_status()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog
as $$
declare
  actor uuid := auth.uid();
  request_row private.customer_phone_change_requests;
  display_status text;
begin
  if actor is null or not exists (
    select 1 from public.customers where id = actor
  ) then
    raise exception 'Customer authentication required' using errcode = '42501';
  end if;

  select * into request_row
  from private.customer_phone_change_requests
  where customer_id = actor
  order by requested_at desc, request_id desc
  limit 1;

  if request_row.request_id is null then
    return null;
  end if;

  display_status := case
    when request_row.status = 'pending'
      and request_row.expires_at <= clock_timestamp() then 'expired'
    else request_row.status
  end;

  return jsonb_build_object(
    'request_id', request_row.request_id,
    'status', display_status,
    'requested_phone_last4', right(request_row.requested_phone, 4),
    'requested_at', request_row.requested_at,
    'expires_at', request_row.expires_at,
    'reviewed_at', request_row.reviewed_at
  );
end;
$$;

create or replace function public.get_my_customer_phone_change_status()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog
as $$
  select private.get_my_customer_phone_change_status()
$$;

revoke all on function private.get_my_customer_phone_change_status(),
  public.get_my_customer_phone_change_status()
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_customer_phone_change_status()
  to authenticated;

notify pgrst, 'reload schema';
commit;
