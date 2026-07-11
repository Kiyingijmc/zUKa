-- Migration: schedule_expire_pending_tickets_ttl_90
-- Session: S029 (purchase-ui-backend-prereqs) — plan-gate item ① (founder-ruled).
-- Parent: 20260702100001_schedule_expire_pending_tickets_cron.sql (S009)
--
-- WHY (R009-F2, CONFIRMED): the PENDING TTL was 30 min (the S009 cron passed no
--   override, so expire_pending_tickets() used its 30-min default). Flutterwave
--   retries webhook delivery up to 3× at 30-min intervals — delivery can lag
--   ~90 min. Known-trap 8 (client/provider clock windows) fires at ANY TTL below
--   the provider window: at 30 (or even 60) min a genuinely-PAID ticket whose
--   webhook is still in the retry tail is swept EXPIRED, and the later
--   confirm_ticket_payment hard-raises against a terminal row. The prescribed
--   fix is expire_pending_tickets(90) — a hold just longer than the provider's
--   worst-case delivery window, so the sweep only ever reclaims genuinely
--   abandoned reservations, never in-flight paid ones.
--
--   Buyer-side USSD/MoMo latency (the naive reason to bump the TTL) is NOT the
--   binding constraint — the webhook retry tail is. 90 min covers both.
--
-- SCOPE (deliberately narrow): this migration ONLY re-runs cron.schedule in
--   place to pass the 90-minute override. R009-F2's OTHER half — an
--   EXPIRED-recovery branch in confirm_ticket_payment (so a late-arriving
--   webhook can still resurrect a swept ticket) — is a settlement/webhook
--   concern and stays OUT of S029.
--
-- MECHANISM: cron.schedule(job_name, schedule, command) is idempotent on the
--   job NAME (pg_cron >=1.4 updates the existing job's schedule/command in place
--   rather than duplicating it — see the S009 parent header). Same job name
--   ('expire-pending-tickets'), same 5-minute cadence; only the command changes
--   from expire_pending_tickets() to expire_pending_tickets(90).
--
-- Authority: R009-F2 (CONFIRMED) · Vol 20 Ch4 / ADR-016 (pg_cron is the locked
--   scheduler) · known-trap 8 (provider/client time windows). No new dependency.
-- Forward-only. No rollback migration.

SELECT cron.schedule(
    'expire-pending-tickets',
    '*/5 * * * *',
    $$SELECT public.expire_pending_tickets(90);$$
);
