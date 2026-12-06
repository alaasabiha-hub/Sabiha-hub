-- A customer may not assert ownership of a new phone number by editing their
-- profile row. Keep ordinary profile writes atomic and bind phone changes to
-- the verified phone on the caller's Supabase Auth user.
revoke update(phone) on public.customers from authenticated;

create or replace function private.save_customer_profile(
  p_full_name text,
  p_phone text,
  p_date_of_birth date default null
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  actor uuid := auth.uid();
  prior_phone text;
  auth_phone text;
  auth_phone_confirmed_at timestamptz;
begin
  if actor is null then
    raise exception 'Customer authentication required' using errcode='42501';
  end if;
  if p_full_name is null or length(btrim(p_full_name)) not between 1 and 120
     or p_phone is null or length(btrim(p_phone)) not between 5 and 32
     or (p_date_of_birth is not null and p_date_of_birth > current_date) then
    raise exception 'Valid profile fields required';
  end if;

  select c.phone into prior_phone
    from public.customers c where c.id=actor for update;
  if not found then
    raise exception 'Customer profile not found' using errcode='42501';
  end if;

  if p_phone is distinct from prior_phone then
    select u.phone, u.phone_confirmed_at
      into auth_phone, auth_phone_confirmed_at
      from auth.users u where u.id=actor for share;
    if auth_phone_confirmed_at is null or auth_phone is distinct from p_phone then
      raise exception 'Phone ownership verification required' using errcode='42501';
    end if;
  end if;

  update public.customers
     set full_name=btrim(p_full_name), phone=btrim(p_phone), date_of_birth=p_date_of_birth
   where id=actor;
  return jsonb_build_object('saved',true,'phone_verified',true);
end
$$;
revoke all on function private.save_customer_profile(text,text,date) from public, anon;
grant execute on function private.save_customer_profile(text,text,date) to authenticated;

create or replace function public.save_customer_profile(
  p_full_name text,
  p_phone text,
  p_date_of_birth date default null
) returns jsonb
language sql
security invoker
set search_path = pg_catalog
as $$
  select private.save_customer_profile(p_full_name,p_phone,p_date_of_birth)
$$;
revoke all on function public.save_customer_profile(text,text,date) from public, anon;
grant execute on function public.save_customer_profile(text,text,date) to authenticated;
