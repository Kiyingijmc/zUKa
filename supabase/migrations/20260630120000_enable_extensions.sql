-- Migration: enable_extensions
-- Session: S002 (supabase-extensions-eventstore)
-- Purpose: Enable the five core PostgreSQL extensions required by the ZUKA MVP.
--
-- Extensions and their role in ZUKA:
--   pgmq      → async queue backing Supabase Queues (background jobs, ADR-016)
--   pg_graphql → native GraphQL API layer (pg_graphql + PostgREST, Vol 20 Ch 10)
--   postgis   → geo/spatial queries (venue discovery, proximity, Vol 15)
--   pg_cron   → scheduled Postgres jobs (crowd-meter TTL, feed refresh, Vol 20 Ch 4)
--   pg_trgm   → trigram fuzzy-search + GIN index support (discovery search, Vol 15)
--
-- Schema conventions (Supabase):
--   Most extensions → "extensions" schema (in extra_search_path, keeps public clean).
--   pg_cron        → "pg_catalog" (Supabase-recommended; avoids cron.job ACL issues
--                    when the cron schema is restricted to superuser).
--   pg_graphql     → no WITH SCHEMA clause; Supabase manages the graphql/graphql_public
--                    schemas automatically. The extension may already be enabled in
--                    the local stack — CREATE EXTENSION IF NOT EXISTS is idempotent.
--   pgmq           → no WITH SCHEMA clause; pgmq creates its own "pgmq" schema on
--                    first installation.
--
-- Forward-only. No rollback migration — corrections append per ADR-015.

CREATE EXTENSION IF NOT EXISTS "pgmq";

CREATE EXTENSION IF NOT EXISTS "pg_graphql";

CREATE EXTENSION IF NOT EXISTS "postgis"
    WITH SCHEMA "extensions";

CREATE EXTENSION IF NOT EXISTS "pg_cron"
    WITH SCHEMA "pg_catalog";

CREATE EXTENSION IF NOT EXISTS "pg_trgm"
    WITH SCHEMA "extensions";
