-- The owner clock uses clock_timestamp(), so PostgreSQL must not cache its
-- result as stable for the duration of a statement.
alter function public.get_owner_campaign_schedule_clock(uuid, timestamptz) volatile;
