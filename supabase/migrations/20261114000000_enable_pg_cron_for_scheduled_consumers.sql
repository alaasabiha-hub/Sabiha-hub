-- pg_cron is required by the canonical loyalty outbox consumer below.
-- Install it before the migration that registers the consumer, and enable run
-- logging so operational health checks can verify completed executions.
create extension if not exists pg_cron with schema pg_catalog;

grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;
