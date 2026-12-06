begin;
-- Use one statement timestamp for the short-lived quote deadline. The prior
-- clock_timestamp()+10m default could be microseconds later than the separate
-- created_at default and fail the table's strict ten-minute maximum check.
alter table private.customer_booking_service_addon_quotes
  alter column expires_at set default (statement_timestamp()+interval '10 minutes');
commit;
