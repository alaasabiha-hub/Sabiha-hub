begin;

-- Realtime remains a wake-up signal only. Durable notification content stays
-- behind list_admin_notifications and its role/branch checks.
do $preflight$
begin
  if to_regprocedure('realtime.send(jsonb,text,text,boolean)') is null
     or to_regprocedure('realtime.topic()') is null then
    raise exception 'Installed private Realtime broadcast is required'
      using errcode = '55000';
  end if;
  if not coalesce((
    select c.relrowsecurity
    from pg_catalog.pg_class c
    where c.oid = 'realtime.messages'::regclass
  ), false) then
    raise exception 'Realtime message authorization must use RLS'
      using errcode = '55000';
  end if;
  if to_regprocedure('private.admin_notification_actor()') is null then
    raise exception 'Admin notification session guard is required'
      using errcode = '55000';
  end if;
end
$preflight$;

create or replace function private.can_receive_admin_notification_hint(p_topic text)
returns boolean
language plpgsql volatile security definer set search_path = pg_catalog as $$
begin
  if auth.uid() is null
     or p_topic is distinct from 'admin-notifications:' || auth.uid()::text then
    return false;
  end if;
  perform private.admin_notification_actor();
  return true;
exception when others then
  return false;
end
$$;
revoke all on function private.can_receive_admin_notification_hint(text)
  from public, anon, authenticated, service_role;
grant execute on function private.can_receive_admin_notification_hint(text)
  to authenticated;

create policy admin_notification_receive_own_hint
on realtime.messages for select to authenticated
using (
  extension = 'broadcast'
  and topic = (select realtime.topic())
  and private.can_receive_admin_notification_hint(topic)
);

create policy admin_notification_guard_private_namespace
on realtime.messages as restrictive for select to authenticated
using (
  topic not like 'admin-notifications:%'
  or (
    extension = 'broadcast'
    and topic = (select realtime.topic())
    and private.can_receive_admin_notification_hint(topic)
  )
);

create policy admin_notification_no_client_publish
on realtime.messages as restrictive for insert to anon, authenticated
with check (topic not like 'admin-notifications:%');

create function private.dispatch_admin_notification_hint()
returns trigger
language plpgsql security definer set search_path = pg_catalog as $$
declare
  recipient uuid;
begin
  for recipient in
    select distinct s.user_id
    from public.staff_profiles s
    join auth.users u on u.id = s.user_id
    join private.admin_notification_settings cfg on cfg.category = new.category
    where s.is_active
      and u.deleted_at is null
      and (u.banned_until is null or u.banned_until <= clock_timestamp())
      and cfg.enabled
      and (
        (s.role = 'owner' and cfg.recipient_roles @> array['owner']::text[])
        or (
          s.role in ('manager', 'employee')
          and cfg.recipient_roles @> array[s.role]::text[]
          and new.branch_id is not null
          and exists (
            select 1 from public.staff_branch_access a
            where a.user_id = s.user_id and a.branch_id = new.branch_id
          )
        )
        or (
          s.role in ('manager', 'employee')
          and coalesce(s.permissions ->> 'cashier', 'false') = 'true'
          and cfg.recipient_roles @> array['cashier']::text[]
          and new.category = 'cashier'
          and new.branch_id is not null
          and exists (
            select 1 from public.staff_branch_access a
            where a.user_id = s.user_id and a.branch_id = new.branch_id
          )
        )
      )
    order by s.user_id
  loop
    begin
      perform realtime.send(
        jsonb_build_object('kind', 'admin_notification_changed'),
        'admin_notification_changed',
        'admin-notifications:' || recipient::text,
        true
      );
    exception when others then
      -- A transport outage never rolls back a durable notification.
      null;
    end;
  end loop;
  return new;
exception when others then
  -- Notifications remain available from the authorized polling/RPC path.
  return new;
end
$$;
revoke all on function private.dispatch_admin_notification_hint()
  from public, anon, authenticated, service_role;

create trigger dispatch_admin_notification_hint
after insert on private.admin_notification_events
for each row execute function private.dispatch_admin_notification_hint();

commit;
