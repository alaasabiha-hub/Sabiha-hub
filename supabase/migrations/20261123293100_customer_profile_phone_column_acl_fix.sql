-- Remove inherited table-level UPDATE before restoring only the profile fields
-- that customers may edit directly. A table grant overrides a column revoke.
revoke update on table public.customers from authenticated;
grant update(full_name,date_of_birth) on table public.customers to authenticated;
