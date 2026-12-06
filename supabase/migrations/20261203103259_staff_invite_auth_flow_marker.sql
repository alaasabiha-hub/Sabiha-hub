-- Auth admin invitation insertion may invoke the auth.users trigger before
-- invited_at is populated. Mark the owner-only staff-admin invite flow explicitly
-- so it cannot provision an unrelated customer row (or collide on phone).
-- The marker only skips customer auto-provisioning; it grants no staff access.
create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.invited_at is not null
     or new.raw_user_meta_data->>'sabiha_auth_flow' = 'staff_invite' then
    return new;
  end if;

  insert into public.customers (
    id, full_name, phone, email, date_of_birth
  ) values (
    new.id,
    coalesce(nullif(trim(new.raw_user_meta_data->>'full_name'), ''), 'عميل جديد'),
    coalesce(nullif(trim(new.raw_user_meta_data->>'phone'), ''), 'غير مسجل-' || new.id::text),
    new.email,
    nullif(new.raw_user_meta_data->>'date_of_birth', '')::date
  )
  on conflict (id) do nothing;

  return new;
end;
$function$;

revoke all on function public.handle_new_auth_user() from public, anon, authenticated;
