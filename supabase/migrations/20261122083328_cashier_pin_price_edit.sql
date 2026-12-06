begin;

create or replace function private.can_price_branch(p_branch uuid)
returns boolean language sql stable security definer set search_path=pg_catalog as $$
  select case
    when exists(select 1 from private.cashier_pin_branch_policy b where b.branch_id=p_branch and b.pin_required)
      then private.cashier_pin_has_permission(p_branch,'price_edit')
    else private.active_staff_role()='owner'
      or (private.active_staff_role()='manager' and exists(
        select 1 from public.staff_branch_access a
        where a.user_id=auth.uid() and a.branch_id=p_branch and a.can_edit_prices))
  end
$$;

notify pgrst,'reload schema';
commit;
