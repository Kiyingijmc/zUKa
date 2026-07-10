-- Migration: schedule_expire_vendor_orders_cron
-- Session: S025 (vendor-order-fulfilment) — VENDOR SESSION H
-- Parent: 20260710100001_fn_vendor_order.sql
--
-- Capability: registers the pg_cron job that lapses uncollected READY orders to
--   EXPIRED (ADR-016 — pg_cron is the locked scheduling mechanism, enabled in
--   20260630120000_enable_extensions.sql; the cron schema is fixed regardless).
--   Mirrors S009's schedule_expire_pending_tickets_cron exactly.
--
-- Schedule: every 5 minutes; the 4h TTL (plan-gate 2a) is the function default,
--   not overridden here. A 5-minute cadence over a 4h window is generous — the
--   sweep only ever touches orders already ≥4h past READY; a late in-window
--   collection still supersedes it (collect_vendor_order G4 branch).
--
-- Idempotency: cron.schedule(job_name, …) updates the job in place if the name
--   already exists (pg_cron ≥1.4). Safe in a forward-only, apply-once migration.
--
-- Posture: cron.schedule runs as the migration role (postgres locally / the
--   Supabase migration role hosted) — superuser-equivalent, so it bypasses the
--   REVOKE on expire_vendor_orders the same way S009 does.
--
-- Forward-only. No rollback migration.

SELECT cron.schedule(
    'expire-vendor-orders',
    '*/5 * * * *',
    $$SELECT public.expire_vendor_orders();$$
);
