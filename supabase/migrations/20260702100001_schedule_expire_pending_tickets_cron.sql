-- Migration: schedule_expire_pending_tickets_cron
-- Session: S009 (payment-expiry-sweep)
-- Parent: 20260702100000_fn_expire_pending_tickets.sql
--
-- Capability: Registers the pg_cron job that runs expire_pending_tickets on a
--             schedule (Vol 20 Ch4 / ADR-016 — pg_cron is the locked scheduling
--             mechanism, already enabled in 20260630120000_enable_extensions.sql
--             WITH SCHEMA pg_catalog — but pg_cron's own functions/job table
--             always live in a fixed "cron" schema regardless of that clause,
--             confirmed against this local stack: `\dn` shows a "cron" schema
--             owned by supabase_admin, and cron.schedule/cron.job resolve
--             there, not in pg_catalog).
--
-- Schedule: every 5 minutes, TTL default (30 min) applied inside the function
--           itself — this migration does not pass a p_ttl_minutes override.
--
-- Idempotency: cron.schedule(job_name, schedule, command) is itself idempotent
--              when a job_name is supplied — pg_cron (>=1.4) updates the
--              existing job's schedule/command in place if the name already
--              exists, rather than creating a duplicate. Safe to be part of a
--              forward-only migration that is only ever applied once per
--              environment, and safe if ever re-applied.
--
-- Posture: cron.schedule is invoked as whichever role runs migrations
--          (postgres locally / the Supabase migration role in hosted envs) —
--          a superuser-equivalent role, so it bypasses the REVOKE on
--          expire_pending_tickets the same way service_role bypasses the
--          REVOKE on confirm_ticket_payment. No separate grant needed.
--
-- Forward-only. No rollback migration.

SELECT cron.schedule(
    'expire-pending-tickets',
    '*/5 * * * *',
    $$SELECT public.expire_pending_tickets();$$
);
