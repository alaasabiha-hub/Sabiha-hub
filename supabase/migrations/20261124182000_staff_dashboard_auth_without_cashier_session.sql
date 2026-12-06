begin;

-- Employee email/password sessions can open their own dashboard without a
-- cashier PIN or live invoice session. Sales RPCs retain their live-session
-- guard; this reader independently checks the authenticated user's active
-- staff profile and role.
do $$
declare
  d text;
  old_fragment text;
  new_fragment text;
begin
  d := pg_get_functiondef('private.get_my_staff_dashboard()'::regprocedure);
  old_fragment := $old$actor_role text := private.active_staff_role();$old$;
  new_fragment := $new$actor_role text;$new$;
  if position(old_fragment in d)=0 then
    raise exception 'Dashboard role reader changed; review session boundary';
  end if;
  d := replace(d,old_fragment,new_fragment);

  old_fragment := $old$
  if actor is null or actor_role not in ('employee','manager') then
    raise exception 'Active employee session required' using errcode = '42501';
  end if;
  select * into profile
    from public.staff_profiles s
   where s.user_id = actor and s.is_active and s.role = actor_role;
  if not found then
    raise exception 'Active employee profile required' using errcode = '42501';
  end if;$old$;
  new_fragment := $new$
  if actor is null then
    raise exception 'Authenticated employee account required' using errcode = '42501';
  end if;
  select s.role into actor_role
    from public.staff_profiles s
   where s.user_id=actor and s.is_active and s.role in ('employee','manager');
  if not found then
    raise exception 'Active employee profile required' using errcode = '42501';
  end if;
  select * into profile
    from public.staff_profiles s
   where s.user_id = actor and s.is_active and s.role = actor_role;
  if not found then
    raise exception 'Active employee profile required' using errcode = '42501';
  end if;$new$;
  if position(old_fragment in d)=0 then
    raise exception 'Dashboard profile guard changed; review session boundary';
  end if;
  execute replace(d,old_fragment,new_fragment);
end;
$$;

commit;
