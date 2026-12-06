begin;

-- These private tables are accessed only by authenticated, narrowly scoped
-- SECURITY DEFINER profile functions. Keep direct Data API access closed.
alter table private.staff_profile_preferences enable row level security;
alter table private.staff_profile_events enable row level security;

revoke all on table private.staff_profile_preferences from public, anon, authenticated;
revoke all on table private.staff_profile_events from public, anon, authenticated;

-- No direct policies are intentional: the profile RPCs validate auth.uid(),
-- require an active staff record, and expose only the caller's own profile.

commit;
