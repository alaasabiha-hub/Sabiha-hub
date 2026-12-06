-- Prevent an owner UI/direct API write from turning a future scheduled
-- campaign into an immediate dispatch. Keep this database-enforced so the
-- disabled immediate-send control cannot be bypassed by calling the gateway.
begin;

create or replace function public.guard_marketing_minimum_schedule()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  if new.status = 'scheduled'
     and new.scheduled_at < statement_timestamp() + interval '5 minutes' then
    raise exception 'Scheduled campaigns must be at least five minutes in the future'
      using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function public.guard_marketing_minimum_schedule()
  from public, anon, authenticated, service_role;

drop trigger if exists z_guard_marketing_minimum_schedule
  on public.marketing_campaigns;
create trigger z_guard_marketing_minimum_schedule
before insert or update
on public.marketing_campaigns
for each row execute function public.guard_marketing_minimum_schedule();

commit;
