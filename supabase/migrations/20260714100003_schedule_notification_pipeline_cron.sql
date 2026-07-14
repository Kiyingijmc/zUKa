-- Migration: schedule_notification_pipeline_cron
-- Session: S033 (refund-queued-buyer-sms-notification).
-- Capability: the two pg_cron jobs that drive the pipeline every minute:
--   (a) drain-notification-dispatch — event store → ledger → pgmq (in-DB).
--   (b) invoke-send-sms            — pg_net POST that wakes the send-sms Edge
--                                     Function to drain pgmq → Africa's Talking.
-- DRL target: 0.
--
-- CADENCE (founder ruling): '* * * * *' (every minute) — a refund notice should
-- land within ~a minute of the REFUND_QUEUED event; the buyer whose Gathering
-- died will not open the app, so latency is the whole point.
--
-- SECURITY (zuka-security CRITICAL — caller-auth + secrets):
--   * The Edge Function keeps verify_jwt = ON. This cron POSTs via pg_net
--     presenting the SERVICE_ROLE bearer; the Supabase gateway rejects any other
--     caller, and the function additionally asserts the role claim = service_role.
--   * NO secret literal in this migration (SOUL.md §7 — secrets never touch the
--     repo or a migration file). The Edge URL and the service_role key are read
--     at run time from Supabase Vault BY NAME. The operator MUST seed them once
--     (outside version control), e.g.:
--         SELECT vault.create_secret('<service_role_key>', 'edge_service_role_key');
--         SELECT vault.create_secret('https://<ref>.functions.supabase.co/send-sms',
--                                    'edge_send_sms_url');
--     Until seeded, the vault lookup yields NULL and net.http_post is a harmless
--     no-op target (no send) — the DB drain still runs and the ledger fills; the
--     send simply waits, exactly as the ZUKA Sender-ID go-live gate intends.
--
-- cron.schedule is idempotent on the job NAME (pg_cron >= 1.4 updates in place),
-- so a from-scratch apply never duplicates a job.
--
-- Authority: CONCEPT_NotificationPipeline.md §2/§9 · ADR-016 (pg_cron + pg_net
--   are the locked scheduler/egress) · _TEMPLATE §4a cron guard (RS029 — the
--   command string is smoke-tested to resolve in s028). Forward-only.

-- (a) In-DB drain: event store → ledger → pgmq.
SELECT cron.schedule(
    'drain-notification-dispatch',
    '* * * * *',
    $$SELECT public.drain_notification_dispatch();$$
);

-- (b) Wake the Edge consumer. Vault-by-name; no secret in the migration.
SELECT cron.schedule(
    'invoke-send-sms',
    '* * * * *',
    $$
    SELECT net.http_post(
        url     := (SELECT decrypted_secret FROM vault.decrypted_secrets
                     WHERE name = 'edge_send_sms_url'),
        headers := jsonb_build_object(
            'Content-Type',  'application/json',
            'Authorization', 'Bearer ' || (SELECT decrypted_secret
                                             FROM vault.decrypted_secrets
                                            WHERE name = 'edge_service_role_key')
        ),
        body    := '{}'::jsonb
    );
    $$
);
