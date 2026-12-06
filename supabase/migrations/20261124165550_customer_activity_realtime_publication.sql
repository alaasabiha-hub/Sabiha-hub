-- Customer order-history realtime hints. The client re-queries through the
-- existing customer-scoped RPC/RLS after a change; it never renders payloads.
-- Keep the publication addition idempotent for environments where a table was
-- enabled manually before this migration.
DO $migration$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_publication
    WHERE pubname = 'supabase_realtime'
  ) THEN
    IF NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'bookings'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.bookings;
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'business_orders'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.business_orders;
    END IF;
  END IF;
END;
$migration$;
