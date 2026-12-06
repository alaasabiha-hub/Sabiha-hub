begin;

-- The public branch-scoped report wrapper delegates to a live owner guard that
-- takes a SHARE lock on the current Auth session/profile. When PostgREST sees
-- STABLE it runs the POST RPC in a read-only transaction and PostgreSQL
-- rejects that lock with SQLSTATE 25006 (surfaced as HTTP 405). Keep the lock,
-- owner check, fixed search_path and grants; VOLATILE only selects a compatible
-- transaction mode and does not add writes.
alter function public.get_owner_employee_service_evidence_for_branch(
  uuid, date, date
) volatile;

commit;
