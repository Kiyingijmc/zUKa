-- Migration: notify_fcm_queue
-- Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
-- Capability: the pgmq queue that carries a dispatch handle (NO PII) from the
--   cron drain to the send-fcm Edge consumer — the FCM twin of notify_sms
--   (20260714100001). At-least-once delivery with a visibility timeout; the
--   notification_dispatch grain is the dedupe authority (CONCEPT §2).
-- DRL target: 0.
--
-- PAYLOAD CONTRACT: {"dispatch_id": <uuid>} ONLY — a handle into the ledger. No
-- token, no amount, no person: the consumer re-fetches everything BY ID from the
-- ledger (fcm_dispatch_claim) — the queue body is UNTRUSTED and never carries a
-- device identifier (DPPA: the token stays in person_device_token, never here).
--
-- SECURITY (zuka-security HIGH — pgmq trap-1): pgmq's backing tables and DML
-- functions are auto-reachable by Supabase client roles unless revoked. Lock the
-- notify_fcm backing tables away from PUBLIC/anon/authenticated/service_role — no
-- client role enqueues/reads/deletes push work. The ONLY writers/readers are the
-- SECURITY DEFINER wrapper functions (next migration), owned by postgres. The
-- schema-wide EXECUTE revoke on pgmq functions was already applied by
-- 20260714100001 (notify_sms); it is re-asserted here idempotently so a
-- from-scratch apply in any order stays locked. Effective ACL proven in s049.
--
-- Authority: CONCEPT_NotificationPipeline.md §2/§7/§8 · ADR-016 (pgmq is the
--   locked queue) · trap 1 (auto-grant). Forward-only. No rollback migration.

-- Create the queue idempotently (pgmq.create builds pgmq.q_notify_fcm +
-- pgmq.a_notify_fcm; wrap defensively so a from-scratch apply never aborts).
DO $$
BEGIN
    PERFORM pgmq.create('notify_fcm');
EXCEPTION
    WHEN duplicate_table OR duplicate_object THEN
        NULL; -- queue already present (idempotent re-apply)
END $$;

-- Backing table + archive: no client role may read/write the raw messages.
REVOKE ALL ON TABLE pgmq.q_notify_fcm FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE pgmq.a_notify_fcm FROM PUBLIC, anon, authenticated, service_role;

-- Re-assert the pgmq DML denial across the whole function surface (idempotent;
-- the wrappers are postgres-owned and keep their privilege as owner).
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA pgmq FROM PUBLIC, anon, authenticated;
