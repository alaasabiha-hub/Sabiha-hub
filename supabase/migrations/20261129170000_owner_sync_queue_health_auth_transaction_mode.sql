begin;

-- This owner RPC only returns bounded, read-only queue counts, but it calls
-- require_offline_channel_owner(), which takes SHARE locks on the current Auth
-- session and owner profile so a concurrent revoke cannot race authorization.
-- PostgREST treats STABLE RPCs as read-only transactions; PostgreSQL then
-- rejects those SHARE locks with SQLSTATE 25006. Keep the row-locking owner
-- guard and make this RPC VOLATILE so PostgREST uses its normal read-write
-- transaction for the POST RPC call. No writes are added and grants are
-- unchanged.
alter function private.owner_sync_queue_health(uuid) volatile;
alter function public.get_owner_sync_queue_health(uuid) volatile;

commit;
