-- Migration: schedule_send_fcm_cron
-- Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
-- Capability: the pg_cron job that wakes the send-fcm Edge Function every minute
--   to drain notify_fcm → FCM HTTP v1. The FCM twin of invoke-send-sms
--   (20260714100003). The in-DB drain job (drain-notification-dispatch) is SHARED
--   and already scheduled by S033 — it now fans out to fcm too, so NO new drain
--   job is added here (only the consumer wake).
-- DRL target: 0.
--
-- CADENCE: '* * * * *' (every minute) — same latency posture as the SMS pipe.
--
-- SECURITY (zuka-security — caller-auth + secrets, mirrors invoke-send-sms):
--   * send-fcm keeps verify_jwt = ON. This cron POSTs via pg_net presenting the
--     SERVICE_ROLE bearer; the gateway rejects any other caller and the function
--     additionally asserts the role claim = service_role.
--   * NO secret literal in this migration (SOUL.md §7). The Edge URL and the
--     service_role key are read at run time from Supabase Vault BY NAME. The
--     operator MUST seed them once (outside version control):
--         SELECT vault.create_secret('<service_role_key>', 'edge_service_role_key');
--         SELECT vault.create_secret('https://<ref>.functions.supabase.co/send-fcm',
--                                    'edge_send_fcm_url');
--     (edge_service_role_key is shared with invoke-send-sms; seed it once.)
--     Until seeded, the vault lookup yields NULL and net.http_post is a harmless
--     no-op — the DB drain still fills the ledger; the push send simply waits.
--
-- cron.schedule is idempotent on the job NAME, so a from-scratch apply never
-- duplicates a job.
--
-- Authority: 20260714100003 (the sms twin) · CONCEPT §2/§9 · ADR-016 (pg_cron +
--   pg_net) · _TEMPLATE §4a cron guard (RS029 — smoke-tested in s049). Forward-only.

-- Wake the send-fcm Edge consumer. Vault-by-name; no secret in the migration.
SELECT cron.schedule(
    'invoke-send-fcm',
    '* * * * *',
    $$
    SELECT net.http_post(
        url     := (SELECT decrypted_secret FROM vault.decrypted_secrets
                     WHERE name = 'edge_send_fcm_url'),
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
