begin;

-- Mirror owner-controlled recruitment transitions into the owner audit log.
-- Candidate contact details, application text, CV metadata and compensation
-- are deliberately omitted; the private HR ledger remains the source of truth.
create or replace function private.audit_recruitment_event()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  application_row private.recruitment_applications;
  job_row private.recruitment_jobs;
  audit_data jsonb;
begin
  select * into application_row
  from private.recruitment_applications
  where id = new.application_id;
  if application_row.id is null then
    raise exception 'Recruitment application missing for audit event';
  end if;

  select * into job_row
  from private.recruitment_jobs
  where id = application_row.job_id;
  if job_row.id is null then
    raise exception 'Recruitment branch missing for audit event';
  end if;

  audit_data := jsonb_build_object(
    'event_id', new.id,
    'application_id', new.application_id,
    'action', new.action,
    'status_after', new.status_after
  );

  if new.action in ('prepare_employee', 'activate_employee')
      and application_row.linked_user is not null then
    audit_data := audit_data || jsonb_build_object(
      'employee_id', application_row.linked_user,
      'branch_id', job_row.branch_id
    );
  end if;

  insert into public.business_audit_log(
    actor, actor_id, action, entity, entity_id, branch_id, after_data
  ) values (
    new.actor::text,
    new.actor,
    'recruitment_' || new.action,
    'recruitment_applications',
    new.application_id::text,
    job_row.branch_id,
    audit_data
  );

  return new;
end;
$$;

revoke all on function private.audit_recruitment_event()
  from public, anon, authenticated, service_role;

create trigger audit_recruitment_event
after insert on private.recruitment_events
for each row execute function private.audit_recruitment_event();

commit;
