-- Refresh customer order history when fulfillment status/method details change.
-- The client ignores event payloads and re-reads through the customer's
-- existing RLS policy. Keep this migration safe to replay where the table was
-- already added to the publication manually.
DO $migration$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_publication WHERE pubname = 'supabase_realtime'
  ) AND EXISTS (
    SELECT 1 FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'business_order_fulfillments'
      AND c.relkind = 'r'
  ) AND NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'business_order_fulfillments'
  ) THEN
    ALTER PUBLICATION supabase_realtime
      ADD TABLE public.business_order_fulfillments;
  END IF;
END;
$migration$;
