begin;

-- Return only the signed-in cashier's own open shift. The UI must not choose a
-- different employee's drawer just because a manager can inspect it.
create or replace function private.get_cashier_checkout_state_with_actor_capabilities(
  p_branch uuid,
  p_draft uuid
) returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog
as $$
declare
  actor uuid;
  current_shift uuid;
  own_open_shift_count integer;
  state jsonb;
begin
  actor := private.cashier_cart_actor(p_branch);
  state := private.get_cashier_checkout_state(p_branch, p_draft);

  select count(*)::integer
    into own_open_shift_count
    from public.business_cashier_shifts s
   where s.branch_id = p_branch
     and s.cashier_id = actor
     and s.status = 'open';

  if own_open_shift_count = 1 then
    select s.shift_id
      into current_shift
      from public.business_cashier_shifts s
     where s.branch_id = p_branch
       and s.cashier_id = actor
       and s.status = 'open'
     order by s.opened_at desc, s.shift_id
     limit 1;
  end if;

  return state || jsonb_build_object(
    'current_shift_id', current_shift,
    'can_collect', current_shift is not null,
    'collection_block_reason', case
      when own_open_shift_count = 0 then 'open_shift_required'
      when own_open_shift_count > 1 then 'multiple_open_shifts_for_employee'
      else null
    end
  );
end;
$$;

revoke all on function private.get_cashier_checkout_state_with_actor_capabilities(uuid, uuid)
  from public, anon, service_role;
grant execute on function private.get_cashier_checkout_state_with_actor_capabilities(uuid, uuid)
  to authenticated;

create or replace function public.get_cashier_checkout_state(
  p_branch uuid,
  p_draft uuid
) returns jsonb
language sql
volatile
security invoker
set search_path = pg_catalog
as $$
  select private.get_cashier_checkout_state_with_actor_capabilities($1, $2)
$$;

revoke all on function public.get_cashier_checkout_state(uuid, uuid)
  from public, anon, service_role;
grant execute on function public.get_cashier_checkout_state(uuid, uuid)
  to authenticated;

do $$
begin
  if not (select prosecdef and 'search_path=pg_catalog' = any(proconfig)
          from pg_proc
         where oid = 'private.get_cashier_checkout_state_with_actor_capabilities(uuid,uuid)'::regprocedure) then
    raise exception 'Cashier context helper must be SECURITY DEFINER with fixed search_path';
  end if;
  if (select prosecdef from pg_proc
       where oid = 'public.get_cashier_checkout_state(uuid,uuid)'::regprocedure) then
    raise exception 'Public cashier context wrapper must remain SECURITY INVOKER';
  end if;
end;
$$;

notify pgrst, 'reload schema';
commit;
