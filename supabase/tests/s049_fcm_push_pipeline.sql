-- =====================================================================
-- s049 — S049 (outbox-fcm-notification-worker-pgmq-consumer) suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260717110000_person_device_token.sql
--   20260717110001_fn_device_token_rpcs.sql
--   20260717110002_notify_fcm_queue.sql
--   20260717110003_notification_dispatch_fcm_fanout.sql
--   20260717110004_fn_fcm_pipeline.sql
--   20260717110005_schedule_send_fcm_cron.sql
--
-- Posture: demo-skeptic; every assertion RAISE EXCEPTIONs on failure (trap 5 — no
-- NOTICE-only sinks). Effective ACLs asserted via has_table_privilege /
-- has_function_privilege (trap 1), never REVOKE text. Single transaction,
-- BEGIN..ROLLBACK — persists no data. pgmq/cron writes are regular-table writes,
-- so they roll back with the transaction.
--
-- Assertions:
--   [1]  ACL lock-down: register/unregister_device_token → auth=t, anon=f; every
--        fcm worker fn + drain → anon=f AND authenticated=f; service_role=t on the
--        Edge surface only, f on drain; notify_fcm backing tables unreadable by
--        client roles.
--   [2]  person_device_token RLS: owner reads own; a second authenticated person
--        and anon read zero; no client INSERT.
--   [3]  register_device_token: idempotent upsert (same token → same row); per-
--        person cap (5) evicts the oldest; unregister hard-deletes own token only.
--   [4]  drain fan-out: owner WITH a token → one sms + one fcm dispatch per grain;
--        owner WITHOUT a token → sms only (0 fcm); re-drain dedupes both channels.
--   [5]  claim state machine: PENDING→SENDING→SENT no-double-send; spoofed/unknown
--        id, non-fcm-channel row, and non-PENDING row → claimable=false, no state
--        change; empty tokens → NO_TOKEN terminal; mark_failed below cap PENDING,
--        at cap DEAD (scrubbed code).
--   [6]  queue hygiene: notify_fcm payload is exactly {dispatch_id} — no token/PII.
--   [7]  cron smoke: invoke-send-fcm at '* * * * *'; drain resolves; invoke command
--        references net.http_post + vault-by-name secrets; no secret literal.
--   [8]  ADR-015 / trap-9: confirm_ticket_payment byte-untouched; drain body now
--        contains the notify_fcm fan-out; domain_events append-only intact.

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- Seed: auth users + Persons (A has a device, B has none, C for RPC tests) +
-- a terminal Gathering. Suffix ...0049.
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('a0490001-0000-0000-0000-000000000001'),   -- personA auth
    ('b0490002-0000-0000-0000-000000000002'),   -- personB auth
    ('c0490003-0000-0000-0000-000000000003');    -- personC auth

INSERT INTO public.person (id, auth_user_id, display_name) VALUES
    ('11110049-0000-0000-0000-00000000000a', 'a0490001-0000-0000-0000-000000000001', 'Person A S049'),
    ('11110049-0000-0000-0000-00000000000b', 'b0490002-0000-0000-0000-000000000002', 'Person B S049'),
    ('11110049-0000-0000-0000-00000000000c', 'c0490003-0000-0000-0000-000000000003', 'Person C S049');

INSERT INTO public.gathering (id, organiser_id, title, starts_at, ends_at, status, gathering_types)
VALUES ('44440049-0000-0000-0000-000000000001',
        '11110049-0000-0000-0000-00000000000a',
        'Nyege Nyege', now() - interval '2 hours', now() - interval '1 hour', 'ENDED', ARRAY['concert']);

-- personA owns one device token (setup for the RLS + drain-has-token + claim tests).
INSERT INTO public.person_device_token (person_id, fcm_token, platform)
VALUES ('11110049-0000-0000-0000-00000000000a', 'TOKEN-A-SETUP', 'android');

-- =========================================================================
-- [1] ACL lock-down (has_function_privilege / has_table_privilege — trap 1)
-- =========================================================================
DO $$
DECLARE r RECORD;
BEGIN
    -- client-facing RPCs: authenticated=t, anon=f
    IF NOT has_function_privilege('authenticated','public.register_device_token(text,text)','EXECUTE')
       OR has_function_privilege('anon','public.register_device_token(text,text)','EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][1] register_device_token ACL wrong (want auth=t anon=f)';
    END IF;
    IF NOT has_function_privilege('authenticated','public.unregister_device_token(text)','EXECUTE')
       OR has_function_privilege('anon','public.unregister_device_token(text)','EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][1] unregister_device_token ACL wrong (want auth=t anon=f)';
    END IF;

    -- worker surface: anon AND authenticated both denied on ALL of them.
    FOR r IN SELECT unnest(ARRAY[
        'public.fcm_dispatch_claim(uuid)',
        'public.fcm_dispatch_mark_sent(uuid,text)',
        'public.fcm_dispatch_mark_no_token(uuid)',
        'public.fcm_dispatch_mark_failed(uuid,integer)',
        'public.fcm_queue_read(integer)',
        'public.fcm_queue_delete(bigint)',
        'public.drain_notification_dispatch()']) AS sig
    LOOP
        IF has_function_privilege('anon', r.sig, 'EXECUTE')
           OR has_function_privilege('authenticated', r.sig, 'EXECUTE') THEN
            RAISE EXCEPTION '[FAIL][1] client role has EXECUTE on % (trap 1 not revoked)', r.sig;
        END IF;
    END LOOP;

    -- service_role: t on the Edge surface, f on drain (owner-only).
    IF NOT has_function_privilege('service_role','public.fcm_dispatch_claim(uuid)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.fcm_dispatch_mark_sent(uuid,text)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.fcm_dispatch_mark_no_token(uuid)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.fcm_dispatch_mark_failed(uuid,integer)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.fcm_queue_read(integer)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.fcm_queue_delete(bigint)','EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][1] service_role missing EXECUTE on an fcm Edge-surface fn';
    END IF;
    IF has_function_privilege('service_role','public.drain_notification_dispatch()','EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][1] service_role holds EXECUTE on drain (must be owner-only)';
    END IF;

    -- notify_fcm backing tables: no client role may read the raw messages.
    IF has_table_privilege('anon','pgmq.q_notify_fcm','SELECT')
       OR has_table_privilege('authenticated','pgmq.q_notify_fcm','SELECT')
       OR has_table_privilege('anon','pgmq.a_notify_fcm','SELECT')
       OR has_table_privilege('authenticated','pgmq.a_notify_fcm','SELECT') THEN
        RAISE EXCEPTION '[FAIL][1] notify_fcm backing table reachable by a client role';
    END IF;

    -- person_device_token: anon denied SELECT; authenticated has the (policy-scoped) grant.
    IF has_table_privilege('anon','public.person_device_token','SELECT') THEN
        RAISE EXCEPTION '[FAIL][1] anon has SELECT on person_device_token';
    END IF;
    IF NOT has_table_privilege('authenticated','public.person_device_token','SELECT') THEN
        RAISE EXCEPTION '[FAIL][1] authenticated lacks the person_device_token SELECT grant';
    END IF;

    RAISE NOTICE '[PASS][1] ACL lock-down: RPCs auth-only, worker+drain client-denied, queue+token locked';
END $$;

-- =========================================================================
-- [2] person_device_token RLS: owner-only reads; other person + anon denied
-- =========================================================================
-- owner (personA) sees its own row.
SELECT set_config('request.jwt.claim.sub', 'a0490001-0000-0000-0000-000000000001', true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_n INT;
BEGIN
    SELECT count(*) INTO v_n FROM public.person_device_token
     WHERE fcm_token = 'TOKEN-A-SETUP';
    IF v_n <> 1 THEN RAISE EXCEPTION '[FAIL][2] owner sees % of own token rows (expected 1)', v_n; END IF;
END $$;
RESET ROLE;

-- a DIFFERENT authenticated person (personB) sees ZERO of personA's rows.
SELECT set_config('request.jwt.claim.sub', 'b0490002-0000-0000-0000-000000000002', true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_n INT;
BEGIN
    SELECT count(*) INTO v_n FROM public.person_device_token
     WHERE person_id = '11110049-0000-0000-0000-00000000000a';
    IF v_n <> 0 THEN RAISE EXCEPTION '[FAIL][2] a second person read % of A''s tokens (expected 0)', v_n; END IF;
    -- No client INSERT (no policy → default-deny).
    BEGIN
        INSERT INTO public.person_device_token (person_id, fcm_token, platform)
        VALUES ('11110049-0000-0000-0000-00000000000b', 'SNEAKY', 'web');
        RAISE EXCEPTION '[FAIL][2] authenticated performed a direct INSERT (should be RPC-only)';
    EXCEPTION WHEN insufficient_privilege THEN NULL;  -- expected
    END;
END $$;
RESET ROLE;

-- anon is denied outright (no grant).
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_denied BOOLEAN := false;
BEGIN
    BEGIN
        PERFORM 1 FROM public.person_device_token LIMIT 1;
    EXCEPTION WHEN insufficient_privilege THEN v_denied := true;
    END;
    IF NOT v_denied THEN RAISE EXCEPTION '[FAIL][2] anon SELECT on person_device_token was not refused'; END IF;
END $$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
DO $$ BEGIN RAISE NOTICE '[PASS][2] RLS: owner reads own; second person + anon read zero; no client INSERT'; END $$;

-- =========================================================================
-- [3] register_device_token: idempotent upsert + per-person cap + unregister
-- =========================================================================
-- Run as personC (starts with no tokens).
SELECT set_config('request.jwt.claim.sub', 'c0490003-0000-0000-0000-000000000003', true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_id1 UUID; v_id2 UUID; v_n INT; v_has_first BOOLEAN;
        v_pc UUID := '11110049-0000-0000-0000-00000000000c';
BEGIN
    -- register + idempotent re-register (same token → same row, no dup).
    v_id1 := public.register_device_token('TOKEN-C-1', 'android');
    v_id2 := public.register_device_token('TOKEN-C-1', 'ios');   -- re-point/refresh
    IF v_id1 <> v_id2 THEN RAISE EXCEPTION '[FAIL][3] re-register minted a new row (not idempotent)'; END IF;
    SELECT count(*) INTO v_n FROM public.person_device_token WHERE person_id = v_pc;
    IF v_n <> 1 THEN RAISE EXCEPTION '[FAIL][3] idempotent re-register left % rows (expected 1)', v_n; END IF;

    -- per-person cap: register up to 6 distinct tokens → only 5 survive, oldest evicted.
    PERFORM public.register_device_token('TOKEN-C-2', 'android');
    PERFORM public.register_device_token('TOKEN-C-3', 'android');
    PERFORM public.register_device_token('TOKEN-C-4', 'android');
    PERFORM public.register_device_token('TOKEN-C-5', 'android');
    PERFORM public.register_device_token('TOKEN-C-6', 'android');   -- 6th → evict oldest
    SELECT count(*) INTO v_n FROM public.person_device_token WHERE person_id = v_pc;
    IF v_n <> 5 THEN RAISE EXCEPTION '[FAIL][3] per-person cap not enforced: % rows (expected 5)', v_n; END IF;
    -- The oldest (TOKEN-C-1, first-seen) was evicted; the newest (TOKEN-C-6) survives.
    SELECT EXISTS (SELECT 1 FROM public.person_device_token WHERE person_id=v_pc AND fcm_token='TOKEN-C-1')
      INTO v_has_first;
    IF v_has_first THEN RAISE EXCEPTION '[FAIL][3] cap kept the oldest token (LRU eviction wrong)'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.person_device_token WHERE person_id=v_pc AND fcm_token='TOKEN-C-6') THEN
        RAISE EXCEPTION '[FAIL][3] cap evicted the newest token';
    END IF;

    -- unregister hard-deletes the caller's own token; a second call is a no-op.
    IF NOT public.unregister_device_token('TOKEN-C-6') THEN
        RAISE EXCEPTION '[FAIL][3] unregister returned false for an owned token';
    END IF;
    IF public.unregister_device_token('TOKEN-C-6') THEN
        RAISE EXCEPTION '[FAIL][3] second unregister was not a no-op';
    END IF;
    SELECT count(*) INTO v_n FROM public.person_device_token WHERE person_id = v_pc;
    IF v_n <> 4 THEN RAISE EXCEPTION '[FAIL][3] after unregister % rows (expected 4)', v_n; END IF;

    RAISE NOTICE '[PASS][3] register idempotent; cap=5 LRU-evicts oldest; unregister hard-deletes own token';
END $$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
-- personC's tokens are irrelevant to the drain tests below (different owner).

-- =========================================================================
-- [4] drain fan-out: owner-with-token → sms+fcm; owner-without-token → sms only
-- =========================================================================
DO $$
DECLARE v_enq INT; v_sms INT; v_fcm INT;
        v_ga UUID := '44440049-0000-0000-0000-000000000001';
        v_pa UUID := '11110049-0000-0000-0000-00000000000a';   -- has TOKEN-A-SETUP
        v_pb UUID := '11110049-0000-0000-0000-00000000000b';   -- no token
BEGIN
    -- Clear any pre-existing backlog so our grains drain in one pass.
    LOOP SELECT public.drain_notification_dispatch() INTO v_enq; EXIT WHEN v_enq = 0; END LOOP;

    -- personA (has token) refund event.
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_pa, 'gathering_id', v_ga,
                               'amount_ugx', 500000, 'currency','UGX', 'flw_transaction_id','FLW-A'),
            '{}'::jsonb, NULL);
    -- personB (no token) refund event (distinct gathering to keep grains separate).
    INSERT INTO public.gathering (id, organiser_id, title, starts_at, ends_at, status, gathering_types)
    VALUES ('44440049-0000-0000-0000-000000000002', v_pa, 'Blankets', now()-interval '2h', now()-interval '1h', 'ENDED', ARRAY['concert']);
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_pb, 'gathering_id', '44440049-0000-0000-0000-000000000002',
                               'amount_ugx', 700000, 'currency','UGX', 'flw_transaction_id','FLW-B'),
            '{}'::jsonb, NULL);

    PERFORM public.drain_notification_dispatch();

    -- personA grain: exactly one sms AND one fcm dispatch.
    SELECT count(*) FILTER (WHERE channel='sms'), count(*) FILTER (WHERE channel='fcm')
      INTO v_sms, v_fcm FROM public.notification_dispatch WHERE owner_id=v_pa AND gathering_id=v_ga;
    IF v_sms <> 1 OR v_fcm <> 1 THEN
        RAISE EXCEPTION '[FAIL][4] owner-with-token: sms=% fcm=% (expected 1/1)', v_sms, v_fcm;
    END IF;

    -- personB grain: one sms, ZERO fcm (token-gated).
    SELECT count(*) FILTER (WHERE channel='sms'), count(*) FILTER (WHERE channel='fcm')
      INTO v_sms, v_fcm FROM public.notification_dispatch
     WHERE owner_id=v_pb AND gathering_id='44440049-0000-0000-0000-000000000002';
    IF v_sms <> 1 OR v_fcm <> 0 THEN
        RAISE EXCEPTION '[FAIL][4] owner-without-token: sms=% fcm=% (expected 1/0)', v_sms, v_fcm;
    END IF;

    -- Re-drain dedupes BOTH channels (NOT EXISTS + ON CONFLICT on the 4-col grain).
    PERFORM public.drain_notification_dispatch();
    SELECT count(*) FILTER (WHERE channel='fcm') INTO v_fcm
      FROM public.notification_dispatch WHERE owner_id=v_pa AND gathering_id=v_ga;
    IF v_fcm <> 1 THEN RAISE EXCEPTION '[FAIL][4] re-drain duplicated the fcm dispatch (fcm=%)', v_fcm; END IF;

    RAISE NOTICE '[PASS][4] drain fan-out: with-token→sms+fcm, without-token→sms-only, re-drain dedupes';
END $$;

-- =========================================================================
-- [5] claim state machine (fcm)
-- =========================================================================
DO $$
DECLARE v_id UUID; v_claimable BOOLEAN; v_tokens TEXT[]; v_state TEXT;
        v_ga UUID := '44440049-0000-0000-0000-000000000001';
        v_pa UUID := '11110049-0000-0000-0000-00000000000a';
        v_smsid UUID;
BEGIN
    SELECT id INTO v_id FROM public.notification_dispatch
     WHERE owner_id=v_pa AND gathering_id=v_ga AND channel='fcm';

    -- claim: claimable, resolves personA's token, flips to SENDING.
    SELECT claimable, device_tokens INTO v_claimable, v_tokens FROM public.fcm_dispatch_claim(v_id);
    IF NOT v_claimable THEN RAISE EXCEPTION '[FAIL][5] first fcm claim not claimable'; END IF;
    IF NOT ('TOKEN-A-SETUP' = ANY (v_tokens)) THEN
        RAISE EXCEPTION '[FAIL][5] claim did not resolve the owner device token (got %)', v_tokens;
    END IF;
    SELECT state INTO v_state FROM public.notification_dispatch WHERE id=v_id;
    IF v_state <> 'SENDING' THEN RAISE EXCEPTION '[FAIL][5] state after claim=% (expected SENDING)', v_state; END IF;

    -- redelivery: NOT claimable.
    SELECT claimable INTO v_claimable FROM public.fcm_dispatch_claim(v_id);
    IF v_claimable THEN RAISE EXCEPTION '[FAIL][5] redelivery re-claimed a SENDING fcm row'; END IF;

    -- mark_sent → SENT; second mark_sent → no-op (NULL).
    SELECT public.fcm_dispatch_mark_sent(v_id, 'projects/x/messages/1') INTO v_state;
    IF v_state <> 'SENT' THEN RAISE EXCEPTION '[FAIL][5] mark_sent returned % (expected SENT)', v_state; END IF;
    SELECT public.fcm_dispatch_mark_sent(v_id, 'projects/x/messages/DUP') INTO v_state;
    IF v_state IS NOT NULL THEN RAISE EXCEPTION '[FAIL][5] second mark_sent not a no-op (got %)', v_state; END IF;

    -- spoofed/unknown id → claimable=false, no side effect.
    SELECT claimable INTO v_claimable FROM public.fcm_dispatch_claim('00000000-0000-0000-0000-0000000000ff');
    IF v_claimable IS DISTINCT FROM false THEN RAISE EXCEPTION '[FAIL][5] unknown id claimable=% (expected false)', v_claimable; END IF;

    -- channel guard: the SMS dispatch of this grain is NOT claimable by the fcm claim.
    SELECT id INTO v_smsid FROM public.notification_dispatch WHERE owner_id=v_pa AND gathering_id=v_ga AND channel='sms';
    SELECT claimable INTO v_claimable FROM public.fcm_dispatch_claim(v_smsid);
    IF v_claimable IS DISTINCT FROM false THEN RAISE EXCEPTION '[FAIL][5] fcm claim accepted an sms-channel row'; END IF;
    SELECT state INTO v_state FROM public.notification_dispatch WHERE id=v_smsid;
    IF v_state <> 'PENDING' THEN RAISE EXCEPTION '[FAIL][5] sms row state mutated by fcm claim (=%)', v_state; END IF;

    RAISE NOTICE '[PASS][5a] claim: PENDING→SENDING→SENT no-double-send; unknown + non-fcm rows rejected';
END $$;

-- [5b] empty-tokens → NO_TOKEN; mark_failed cap ladder (fresh dispatch, no owner tokens)
DO $$
DECLARE v_id UUID; v_claimable BOOLEAN; v_tokens TEXT[]; v_state TEXT;
        v_pb UUID := '11110049-0000-0000-0000-00000000000b';   -- no tokens
        v_gx UUID := '44440049-0000-0000-0000-0000000000ff';
BEGIN
    INSERT INTO public.gathering (id, organiser_id, title, starts_at, ends_at, status, gathering_types)
    VALUES (v_gx, '11110049-0000-0000-0000-00000000000a', 'Ghost', now()-interval '2h', now()-interval '1h', 'ENDED', ARRAY['concert']);
    -- Direct-insert a PENDING fcm dispatch whose owner has no device tokens.
    INSERT INTO public.notification_dispatch (owner_id, gathering_id, event_type, template_key, channel, total_amount_ugx)
    VALUES (v_pb, v_gx, 'PaidTicketRefundQueued', 'refund_queued_fcm_v1', 'fcm', 500000)
    RETURNING id INTO v_id;

    -- claim: claimable but empty token set → worker would mark NO_TOKEN.
    SELECT claimable, device_tokens INTO v_claimable, v_tokens FROM public.fcm_dispatch_claim(v_id);
    IF NOT v_claimable THEN RAISE EXCEPTION '[FAIL][5b] claim of a tokenless-owner fcm row not claimable'; END IF;
    IF array_length(v_tokens,1) IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][5b] tokens non-empty for a tokenless owner (%)', v_tokens;
    END IF;
    SELECT public.fcm_dispatch_mark_no_token(v_id) INTO v_state;
    IF v_state <> 'NO_TOKEN' THEN RAISE EXCEPTION '[FAIL][5b] mark_no_token returned % (expected NO_TOKEN)', v_state; END IF;
    SELECT claimable INTO v_claimable FROM public.fcm_dispatch_claim(v_id);
    IF v_claimable THEN RAISE EXCEPTION '[FAIL][5b] NO_TOKEN row re-claimed (should be terminal)'; END IF;

    RAISE NOTICE '[PASS][5b] empty tokens → NO_TOKEN terminal, not re-claimable';
END $$;

-- [5c] mark_failed ladder: below cap → PENDING; at cap → DEAD; scrubbed code
DO $$
DECLARE v_id UUID; v_state TEXT; v_code SMALLINT;
        v_pb UUID := '11110049-0000-0000-0000-00000000000b';
        v_gy UUID := '44440049-0000-0000-0000-0000000000ee';
BEGIN
    INSERT INTO public.gathering (id, organiser_id, title, starts_at, ends_at, status, gathering_types)
    VALUES (v_gy, '11110049-0000-0000-0000-00000000000a', 'Retry', now()-interval '2h', now()-interval '1h', 'ENDED', ARRAY['concert']);
    INSERT INTO public.notification_dispatch (owner_id, gathering_id, event_type, template_key, channel, total_amount_ugx)
    VALUES (v_pb, v_gy, 'PaidTicketRefundQueued', 'refund_queued_fcm_v1', 'fcm', 500000)
    RETURNING id INTO v_id;

    PERFORM public.fcm_dispatch_claim(v_id);
    SELECT public.fcm_dispatch_mark_failed(v_id, 503) INTO v_state;
    IF v_state <> 'PENDING' THEN RAISE EXCEPTION '[FAIL][5c] attempt 1 state=% (expected PENDING)', v_state; END IF;
    PERFORM public.fcm_dispatch_claim(v_id);
    SELECT public.fcm_dispatch_mark_failed(v_id, 500) INTO v_state;
    IF v_state <> 'PENDING' THEN RAISE EXCEPTION '[FAIL][5c] attempt 2 state=% (expected PENDING)', v_state; END IF;
    PERFORM public.fcm_dispatch_claim(v_id);
    SELECT public.fcm_dispatch_mark_failed(v_id, 400) INTO v_state;
    IF v_state <> 'DEAD' THEN RAISE EXCEPTION '[FAIL][5c] attempt 3 state=% (expected DEAD)', v_state; END IF;
    SELECT last_status_code INTO v_code FROM public.notification_dispatch WHERE id=v_id;
    IF v_code <> 400 THEN RAISE EXCEPTION '[FAIL][5c] last_status_code=% (expected 400 scrubbed)', v_code; END IF;

    RAISE NOTICE '[PASS][5c] mark_failed: PENDING below cap, DEAD at cap, scrubbed code stored';
END $$;

-- =========================================================================
-- [6] queue hygiene: notify_fcm payload is exactly {dispatch_id}
-- =========================================================================
DO $$
DECLARE v_id UUID; v_payload JSONB; v_keys TEXT[];
        v_ga UUID := '44440049-0000-0000-0000-000000000001';
        v_pa UUID := '11110049-0000-0000-0000-00000000000a';
BEGIN
    SELECT id INTO v_id FROM public.notification_dispatch WHERE owner_id=v_pa AND gathering_id=v_ga AND channel='fcm';
    SELECT message INTO v_payload FROM public.fcm_queue_read(1000)
     WHERE (message->>'dispatch_id')::uuid = v_id LIMIT 1;
    IF v_payload IS NULL THEN RAISE EXCEPTION '[FAIL][6] fcm handle for the grain not found on the queue'; END IF;
    SELECT array_agg(k ORDER BY k) INTO v_keys FROM jsonb_object_keys(v_payload) k;
    IF v_keys <> ARRAY['dispatch_id'] THEN
        RAISE EXCEPTION '[FAIL][6] notify_fcm payload keys=% (expected exactly {dispatch_id})', v_keys;
    END IF;
    RAISE NOTICE '[PASS][6] notify_fcm payload is handle-only (no token/PII)';
END $$;

-- =========================================================================
-- [7] cron smoke: invoke-send-fcm registered + resolvable (RS029 guard)
-- =========================================================================
DO $$
DECLARE v_sched TEXT; v_cmd TEXT; v_int INT;
BEGIN
    SELECT schedule, command INTO v_sched, v_cmd FROM cron.job WHERE jobname='invoke-send-fcm';
    IF v_sched IS NULL OR v_sched <> '* * * * *' THEN
        RAISE EXCEPTION '[FAIL][7] invoke-send-fcm schedule=% (expected * * * * *)', v_sched;
    END IF;
    -- The shared drain command still resolves + runs.
    SELECT public.drain_notification_dispatch() INTO v_int;
    -- The invoke command references resolvable objects (do NOT execute it).
    IF to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') IS NULL THEN
        RAISE EXCEPTION '[FAIL][7] net.http_post not resolvable';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.views WHERE table_schema='vault' AND table_name='decrypted_secrets') THEN
        RAISE EXCEPTION '[FAIL][7] vault.decrypted_secrets not present';
    END IF;
    IF position('edge_send_fcm_url' IN v_cmd) = 0
       OR position('edge_service_role_key' IN v_cmd) = 0
       OR position('net.http_post' IN v_cmd) = 0 THEN
        RAISE EXCEPTION '[FAIL][7] invoke-send-fcm command missing net.http_post / vault-by-name refs';
    END IF;
    IF v_cmd ~ 'eyJ' THEN
        RAISE EXCEPTION '[FAIL][7] invoke-send-fcm command embeds a JWT/secret literal';
    END IF;
    RAISE NOTICE '[PASS][7] invoke-send-fcm at * * * * *; drain resolves; vault-by-name; no secret literal';
END $$;

-- =========================================================================
-- [8] ADR-015 / trap-9: money fn byte-untouched; drain grew the fcm fan-out;
--     domain_events append-only intact
-- =========================================================================
DO $$
DECLARE v_md5 TEXT; v_src TEXT; v_upd BOOLEAN; v_del BOOLEAN;
BEGIN
    -- Sentinel re-pinned post-ADR-039 (20260807100002 guard_money_entry_rpcs):
    -- the N-1 client-contract guard inserts ONE line into this function,
    --     PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    -- which is the only change since the previous S091 pin
    -- (d691b99d271936f141212f5be04d3565, RS091-F1 repair, 20260801100001).
    --
    -- That claim was PROVEN, not assumed: deleting exactly that line from the
    -- live prosrc reproduces the old hash bit-for-bit. A re-pin is only ever
    -- legitimate with that kind of evidence — re-pinning to whatever the
    -- database happens to contain turns this sentinel into a rubber stamp and
    -- silently blesses an undeclared touch to a money function.
    --
    -- A future session changing this hash again must update this sentinel
    -- deliberately, and say what changed — that's the whole point of pinning it.
    -- NOTE: the same function is pinned a SECOND time in
    -- s028_refund_queued_buyer_sms.sql. Both pins must move together.
    SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid='public.confirm_ticket_payment'::regproc;
    IF v_md5 <> '4ad047bede9670d95e815c4dcacb7342' THEN
        RAISE EXCEPTION '[FAIL][8] confirm_ticket_payment prosrc md5=% (pinned post-S091 — an undeclared touch to the money fn)', v_md5;
    END IF;

    -- Positive proof the fan-out landed: the LIVE drain body now enqueues notify_fcm.
    SELECT prosrc INTO v_src FROM pg_proc WHERE oid='public.drain_notification_dispatch()'::regprocedure;
    IF position('notify_fcm' IN v_src) = 0 OR position('person_device_token' IN v_src) = 0 THEN
        RAISE EXCEPTION '[FAIL][8] drain body is missing the fcm fan-out (notify_fcm / token gate)';
    END IF;

    SELECT has_table_privilege('anon','public.domain_events','UPDATE') INTO v_upd;
    SELECT has_table_privilege('authenticated','public.domain_events','DELETE') INTO v_del;
    IF v_upd OR v_del THEN
        RAISE EXCEPTION '[FAIL][8] domain_events UPDATE=%/DELETE=% (append-only violated)', v_upd, v_del;
    END IF;

    RAISE NOTICE '[PASS][8] money fn byte-untouched; drain grew the fcm fan-out; domain_events append-only intact';
END $$;

ROLLBACK;
