-- Migration: notify_sms_queue
-- Session: S033 (refund-queued-buyer-sms-notification).
-- Capability: the pgmq queue that carries a dispatch handle (NO PII) from the
--             cron drain to the send-sms Edge consumer. At-least-once delivery
--             with a visibility timeout; the notification_dispatch grain is the
--             dedupe authority (CONCEPT §2).
-- DRL target: 0.
--
-- PAYLOAD CONTRACT: {"dispatch_id": <uuid>} ONLY — a handle into the ledger.
-- No phone, no amount, no tx: the consumer re-fetches everything BY ID from the
-- ledger + the money-fn-written domain_events row (zuka-security: queue input is
-- UNTRUSTED; never trust the body for money/PII fields).
--
-- SECURITY (zuka-security HIGH — pgmq trap-1): pgmq's backing tables and DML
-- functions are auto-reachable by Supabase client roles unless revoked. Lock the
-- whole pgmq surface away from PUBLIC/anon/authenticated — no client role has
-- any business enqueuing/reading/deleting SMS work. The ONLY writers/readers are
-- the SECURITY DEFINER wrapper functions (next migration), owned by postgres,
-- which retain access as owner. service_role reaches the queue solely THROUGH
-- those wrappers (it is never granted direct pgmq access). Effective ACL is
-- proven in s028 via has_table_privilege / has_function_privilege, never
-- inferred from this REVOKE text.
--
-- Authority: CONCEPT_NotificationPipeline.md §2/§7 · ADR-016 (pgmq is the locked
--   queue) · trap 1 (auto-grant). Forward-only. No rollback migration.

-- Create the queue idempotently (pgmq.create builds pgmq.q_notify_sms +
-- pgmq.a_notify_sms; it is safe to re-run — the backing tables use IF NOT EXISTS
-- internally, but wrap defensively so a from-scratch apply never aborts).
DO $$
BEGIN
    PERFORM pgmq.create('notify_sms');
EXCEPTION
    WHEN duplicate_table OR duplicate_object THEN
        NULL; -- queue already present (idempotent re-apply)
END $$;

-- Backing table + archive: no client role may read/write the raw messages.
REVOKE ALL ON TABLE pgmq.q_notify_sms FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE pgmq.a_notify_sms FROM PUBLIC, anon, authenticated, service_role;

-- pgmq DML functions: deny send/read/delete/pop to every client role. The
-- wrappers (postgres-owned SECURITY DEFINER) are unaffected — an owner keeps its
-- privilege independent of these grants. Revoke across the whole pgmq function
-- surface (notify_sms is the only queue; client roles never belong here).
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA pgmq FROM PUBLIC, anon, authenticated;
