begin;

-- Supabase Auth admin invitations set invited_at. These identities are linked
-- to a staff profile by the owner-only staff-admin flow; they must not also be
-- provisioned as customers using the invited worker's contact phone.
create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.invited_at is not null then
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

commit;
