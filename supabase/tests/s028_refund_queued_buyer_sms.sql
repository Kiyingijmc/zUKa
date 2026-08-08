-- =====================================================================
-- s028 — S033 (refund-queued-buyer-sms-notification) suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260714100000_notification_dispatch.sql
--   20260714100001_notify_sms_queue.sql
--   20260714100002_fn_notification_pipeline.sql
--   20260714100003_schedule_notification_pipeline_cron.sql
--
-- Posture: demo-skeptic; every assertion RAISE EXCEPTIONs on failure (trap 5 —
-- no NOTICE-only sinks). States/aggregates are read back from the rows, never
-- inferred from the absence of an exception. Effective ACLs asserted via
-- has_table_privilege / has_function_privilege (trap 1), never REVOKE text.
-- Single transaction, BEGIN..ROLLBACK — persists no data. pgmq.send/read/delete
-- write regular tables, so they roll back with the transaction.
--
-- Assertions (traps cited by NAME):
--   [1]  drain: 1 event → 1 PENDING dispatch (grain); re-drain enqueues nothing
--        (ON CONFLICT DO NOTHING dedupe — the coalescing-grain dedupe key)
--   [2]  coalescing per (buyer × gathering): 3 events one buyer×gathering → ONE
--        dispatch, ticket_count=3, total_amount_ugx = SUM, read back
--   [3]  amount ÷100 contract: aggregate stored in MINOR units (the renderer's
--        ÷100 input; a raw print would be 100× wrong)
--   [4]  PENDING→SENDING→SENT no-double-send: 2nd claim not claimable; 2nd
--        mark_sent is a no-op (redelivery guard)
--   [5]  no-phone → NO_PHONE terminal; a re-claim is not claimable
--   [6]  mark_failed: below cap → PENDING (retry); at cap → DEAD; scrubbed
--        status code stored (no PII column)
--   [7]  UNTRUSTED-INPUT: the queue payload is handle-only (structurally cannot
--        carry flw — keys = {dispatch_id}); claim re-derives flw_transaction_id
--        from the money-fn-written domain_events row (never from the queue) +
--        gathering name from the gathering row (ignores caller input)
--   [8]  PII-never-stored: no phone column exists; no phone-shaped string in any
--        notification_dispatch text column after a full run
--   [9]  RLS deny: anon/authenticated cannot read notification_dispatch
--        (effective ACL false + a live SET ROLE SELECT is refused); no
--        human-readable view over the table
--   [10] pgmq trap-1: anon/authenticated denied the notify_sms backing table +
--        pgmq send/read/delete (effective ACL)
--   [11] fn least-privilege: anon/authenticated EXECUTE=false on all pipeline
--        fns; service_role=true only on the Edge surface; drain not granted
--   [12] drain LIMIT N enforced IN the function (105 grains → exactly 100)
--   [13] ADR-015 byte-untouched: confirm_ticket_payment prosrc md5 unchanged;
--        domain_events UPDATE/DELETE denied (append-only intact)
--   [14] cron smoke-test: both jobs registered '* * * * *'; drain command
--        resolves; invoke command references net.http_post + vault (RS029 guard)
--   [15] pgmq end-to-end: drain → sms_queue_read yields the handle → delete
--   [16] untrusted-handle: a spoofed/unknown dispatch_id → claimable=false, no
--        side effect (the NOT-FOUND / stale-queue-handle defense)
--   [17] allowlist guard: a PENDING row with a non-allowlisted event_type →
--        claimable=false, no state change (defense-in-depth)
--   [18] intended one-SMS-per-grain (founder-ruled 2026-07-14): a refund event
--        committing AFTER the grain's dispatch exists is NOT re-notified —
--        re-drain enqueues 0 and the grain's count/total/state are unchanged
--        (snapshot ≤ true total, never overstates; my_tickets is the record)

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- Seed: an organiser Person + a terminal Gathering (suffix ...0033).
-- =========================================================================
INSERT INTO public.person (id, display_name)
VALUES ('11111111-1111-1111-1111-111111110033', 'Organiser S033');

INSERT INTO public.gathering (id, organiser_id, title, starts_at, ends_at, status, gathering_types)
VALUES ('44444444-0033-0000-0000-000000000001',
        '11111111-1111-1111-1111-111111110033',
        'Nyege Nyege', now() - interval '2 hours', now() - interval '1 hour', 'ENDED', ARRAY['concert']);

-- Helper seed of a PaidTicketRefundQueued event (append-only INSERT is allowed;
-- only UPDATE/DELETE are forbidden on domain_events).
-- Grains use distinct owner/gathering per assertion to avoid cross-contamination
-- within this single transaction.

-- =========================================================================
-- [1] drain: 1 event → 1 PENDING dispatch; re-drain = 0 (ON CONFLICT dedupe)
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0033-0000-0000-000000000001';
        v_gath  UUID := '44444444-0033-0000-0000-000000000001';
        v_n1 INT; v_n2 INT; v_state TEXT; v_rows INT;
BEGIN
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 2000000, 'currency', 'UGX',
                               'flw_transaction_id', 'FLW-TX-1'),
            jsonb_build_object('source','test'), NULL);

    SELECT count(*) INTO v_n1 FROM public.notification_dispatch
     WHERE owner_id=v_owner AND gathering_id=v_gath;
    IF v_n1 <> 0 THEN RAISE EXCEPTION '[FAIL][1] pre-drain rows=% (expected 0)', v_n1; END IF;

    PERFORM public.drain_notification_dispatch();
    SELECT count(*), max(state) INTO v_rows, v_state FROM public.notification_dispatch
     WHERE owner_id=v_owner AND gathering_id=v_gath;
    IF v_rows <> 1 OR v_state <> 'PENDING' THEN
        RAISE EXCEPTION '[FAIL][1] after drain rows=% state=% (expected 1/PENDING)', v_rows, v_state;
    END IF;

    -- Re-drain must enqueue NOTHING for this grain (NOT EXISTS + ON CONFLICT).
    PERFORM public.drain_notification_dispatch();
    SELECT count(*) INTO v_rows FROM public.notification_dispatch
     WHERE owner_id=v_owner AND gathering_id=v_gath;
    IF v_rows <> 1 THEN RAISE EXCEPTION '[FAIL][1] re-drain duplicated grain rows=%', v_rows; END IF;

    RAISE NOTICE '[PASS][1] drain creates one PENDING dispatch; re-drain dedupes (ON CONFLICT DO NOTHING)';
END $$;

-- =========================================================================
-- [2]/[3] coalescing per (buyer × gathering) + ÷100 minor-unit aggregate
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0033-0000-0000-000000000002';
        v_gath  UUID := '44444444-0033-0000-0000-000000000001';
        v_count INT; v_total BIGINT; v_rows INT;
BEGIN
    -- 3 refund events, same buyer × gathering, different tickets/tx.
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    SELECT 'Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
           jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                              'amount_ugx', 2000000, 'currency', 'UGX',
                              'flw_transaction_id', 'FLW-'||g::text),
           '{}'::jsonb, NULL
      FROM generate_series(1,3) g;

    PERFORM public.drain_notification_dispatch();

    SELECT count(*), max(ticket_count), max(total_amount_ugx)
      INTO v_rows, v_count, v_total
      FROM public.notification_dispatch
     WHERE owner_id=v_owner AND gathering_id=v_gath;

    IF v_rows <> 1 THEN
        RAISE EXCEPTION '[FAIL][2] coalescing produced % dispatch rows (expected 1)', v_rows;
    END IF;
    IF v_count <> 3 THEN
        RAISE EXCEPTION '[FAIL][2] ticket_count=% (expected 3)', v_count;
    END IF;
    -- SUM(minor) = 3 × 2,000,000 = 6,000,000 minor → renderer ÷100 → UGX 60,000.
    IF v_total <> 6000000 THEN
        RAISE EXCEPTION '[FAIL][3] total_amount_ugx=% minor (expected 6000000 → UGX 60,000)', v_total;
    END IF;
    IF (v_total / 100) <> 60000 THEN
        RAISE EXCEPTION '[FAIL][3] ÷100 display=% (expected 60000)', v_total/100;
    END IF;

    RAISE NOTICE '[PASS][2] N tickets one buyer×gathering → ONE dispatch, ticket_count=3';
    RAISE NOTICE '[PASS][3] aggregate stored in MINOR units (6,000,000 → UGX 60,000 via ÷100)';
END $$;

-- =========================================================================
-- [4] PENDING→SENDING→SENT no-double-send guard
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0033-0000-0000-000000000004';
        v_gath  UUID := '44444444-0033-0000-0000-000000000001';
        v_id UUID; v_claimable BOOLEAN; v_state TEXT;
BEGIN
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 500000, 'currency','UGX', 'flw_transaction_id','FLW-4'),
            '{}'::jsonb, NULL);
    PERFORM public.drain_notification_dispatch();
    SELECT id INTO v_id FROM public.notification_dispatch WHERE owner_id=v_owner AND gathering_id=v_gath;

    -- First claim: claimable, transitions to SENDING.
    SELECT claimable INTO v_claimable FROM public.sms_dispatch_claim(v_id);
    IF NOT v_claimable THEN RAISE EXCEPTION '[FAIL][4] first claim not claimable'; END IF;
    SELECT state INTO v_state FROM public.notification_dispatch WHERE id=v_id;
    IF v_state <> 'SENDING' THEN RAISE EXCEPTION '[FAIL][4] state after claim=% (expected SENDING)', v_state; END IF;

    -- Second claim (redelivery): NOT claimable (guard).
    SELECT claimable INTO v_claimable FROM public.sms_dispatch_claim(v_id);
    IF v_claimable THEN RAISE EXCEPTION '[FAIL][4] redelivery re-claimed a SENDING row (double-send risk)'; END IF;

    -- mark_sent: SENDING→SENT.
    SELECT public.sms_dispatch_mark_sent(v_id, 'AT-MSG-1') INTO v_state;
    IF v_state <> 'SENT' THEN RAISE EXCEPTION '[FAIL][4] mark_sent returned % (expected SENT)', v_state; END IF;
    -- Second mark_sent: no-op (guard state=SENDING no longer matches) → NULL.
    SELECT public.sms_dispatch_mark_sent(v_id, 'AT-MSG-DUP') INTO v_state;
    IF v_state IS NOT NULL THEN RAISE EXCEPTION '[FAIL][4] second mark_sent not a no-op (got %)', v_state; END IF;

    RAISE NOTICE '[PASS][4] PENDING→SENDING→SENT; redelivery re-claim + double mark_sent are no-ops';
END $$;

-- =========================================================================
-- [5] no-phone → NO_PHONE terminal
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0033-0000-0000-000000000005';
        v_gath  UUID := '44444444-0033-0000-0000-000000000001';
        v_id UUID; v_state TEXT; v_claimable BOOLEAN;
BEGIN
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 500000, 'currency','UGX', 'flw_transaction_id','FLW-5'),
            '{}'::jsonb, NULL);
    PERFORM public.drain_notification_dispatch();
    SELECT id INTO v_id FROM public.notification_dispatch WHERE owner_id=v_owner AND gathering_id=v_gath;

    PERFORM public.sms_dispatch_claim(v_id); -- → SENDING
    SELECT public.sms_dispatch_mark_no_phone(v_id) INTO v_state;
    IF v_state <> 'NO_PHONE' THEN RAISE EXCEPTION '[FAIL][5] mark_no_phone returned % (expected NO_PHONE)', v_state; END IF;

    SELECT claimable INTO v_claimable FROM public.sms_dispatch_claim(v_id);
    IF v_claimable THEN RAISE EXCEPTION '[FAIL][5] NO_PHONE row re-claimed (should be terminal)'; END IF;

    RAISE NOTICE '[PASS][5] no-phone → NO_PHONE terminal; not re-claimable';
END $$;

-- =========================================================================
-- [6] mark_failed: below cap → PENDING; at cap → DEAD; scrubbed code stored
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0033-0000-0000-000000000006';
        v_gath  UUID := '44444444-0033-0000-0000-000000000001';
        v_id UUID; v_state TEXT; v_code SMALLINT;
BEGIN
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 500000, 'currency','UGX', 'flw_transaction_id','FLW-6'),
            '{}'::jsonb, NULL);
    PERFORM public.drain_notification_dispatch();
    SELECT id INTO v_id FROM public.notification_dispatch WHERE owner_id=v_owner AND gathering_id=v_gath;

    -- attempt 1 → below cap (3) → PENDING
    PERFORM public.sms_dispatch_claim(v_id);
    SELECT public.sms_dispatch_mark_failed(v_id, 502) INTO v_state;
    IF v_state <> 'PENDING' THEN RAISE EXCEPTION '[FAIL][6] attempt 1 state=% (expected PENDING)', v_state; END IF;

    -- attempt 2 → still below cap → PENDING
    PERFORM public.sms_dispatch_claim(v_id);
    SELECT public.sms_dispatch_mark_failed(v_id, 500) INTO v_state;
    IF v_state <> 'PENDING' THEN RAISE EXCEPTION '[FAIL][6] attempt 2 state=% (expected PENDING)', v_state; END IF;

    -- attempt 3 → at cap → DEAD
    PERFORM public.sms_dispatch_claim(v_id);
    SELECT public.sms_dispatch_mark_failed(v_id, 400) INTO v_state;
    IF v_state <> 'DEAD' THEN RAISE EXCEPTION '[FAIL][6] attempt 3 state=% (expected DEAD)', v_state; END IF;

    SELECT last_status_code INTO v_code FROM public.notification_dispatch WHERE id=v_id;
    IF v_code <> 400 THEN RAISE EXCEPTION '[FAIL][6] last_status_code=% (expected 400, scrubbed code only)', v_code; END IF;

    RAISE NOTICE '[PASS][6] mark_failed: PENDING below cap, DEAD at cap, scrubbed status code stored';
END $$;

-- =========================================================================
-- [7] UNTRUSTED-INPUT: claim re-derives flw_transaction_id from the money-fn
--     event (not the queue) + gathering name from the gathering row
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0033-0000-0000-000000000007';
        v_gath  UUID := '44444444-0033-0000-0000-000000000001';
        v_id UUID; v_flw TEXT; v_name TEXT; v_payload JSONB; v_keys TEXT[];
BEGIN
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 500000, 'currency','UGX', 'flw_transaction_id','FLW-DERIVED-7'),
            '{}'::jsonb, NULL);
    PERFORM public.drain_notification_dispatch();
    SELECT id INTO v_id FROM public.notification_dispatch WHERE owner_id=v_owner AND gathering_id=v_gath;

    -- Property A: the QUEUE payload structurally CANNOT carry flw_transaction_id.
    -- The drain enqueues {dispatch_id} ONLY, so the consumer has no caller-supplied
    -- flw to be tricked by — the re-derivation below is the sole source. Assert the
    -- enqueued handle is exactly {dispatch_id} (no flw/amount/phone/owner keys).
    SELECT message INTO v_payload
      FROM public.sms_queue_read(1000)
     WHERE (message->>'dispatch_id')::uuid = v_id
     LIMIT 1;
    IF v_payload IS NULL THEN RAISE EXCEPTION '[FAIL][7] enqueued handle for the grain not found'; END IF;
    SELECT array_agg(k ORDER BY k) INTO v_keys FROM jsonb_object_keys(v_payload) k;
    IF v_keys <> ARRAY['dispatch_id'] THEN
        RAISE EXCEPTION '[FAIL][7] queue payload keys=% (expected exactly {dispatch_id} — must not carry flw/caller input)', v_keys;
    END IF;

    -- Property B: claim re-derives flw_transaction_id from the money-fn event row
    -- (NOT from any caller/queue input, which per Property A cannot even carry it).
    SELECT flw_transaction_id, gathering_name INTO v_flw, v_name FROM public.sms_dispatch_claim(v_id);
    IF v_flw <> 'FLW-DERIVED-7' THEN
        RAISE EXCEPTION '[FAIL][7] flw_transaction_id=% (expected FLW-DERIVED-7 from the event)', v_flw;
    END IF;
    IF v_name <> 'Nyege Nyege' THEN
        RAISE EXCEPTION '[FAIL][7] gathering_name=% (expected Nyege Nyege)', v_name;
    END IF;

    RAISE NOTICE '[PASS][7] queue payload is handle-only (cannot carry flw); claim re-derives flw + gathering name from the event row (ignores caller input)';
END $$;

-- =========================================================================
-- [8] PII-never-stored: no phone column; no phone-shaped string in any text col
-- =========================================================================
DO $$
DECLARE v_phonecols INT; v_leaks INT;
BEGIN
    SELECT count(*) INTO v_phonecols
      FROM information_schema.columns
     WHERE table_schema='public' AND table_name='notification_dispatch'
       AND column_name ILIKE '%phone%';
    IF v_phonecols <> 0 THEN RAISE EXCEPTION '[FAIL][8] notification_dispatch has a phone-like column'; END IF;

    -- No phone-shaped digit run in any text column across all seeded rows.
    SELECT count(*) INTO v_leaks
      FROM public.notification_dispatch
     WHERE coalesce(template_key,'')     ~ '\+?[0-9]{7,}'
        OR coalesce(channel,'')          ~ '\+?[0-9]{7,}'
        OR coalesce(event_type,'')       ~ '\+?[0-9]{7,}'
        OR coalesce(at_message_id,'')    ~ '\+?[0-9]{7,}';
    IF v_leaks <> 0 THEN RAISE EXCEPTION '[FAIL][8] phone-shaped string found in a notification_dispatch column'; END IF;

    RAISE NOTICE '[PASS][8] no phone column; no phone-shaped string in any text column (PII-by-reference)';
END $$;

-- =========================================================================
-- [9] RLS deny: anon/authenticated cannot read; no human-readable view
-- =========================================================================
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN; v_views INT; v_denied BOOLEAN := false;
BEGIN
    SELECT has_table_privilege('anon','public.notification_dispatch','SELECT') INTO v_anon;
    SELECT has_table_privilege('authenticated','public.notification_dispatch','SELECT') INTO v_auth;
    IF v_anon OR v_auth THEN
        RAISE EXCEPTION '[FAIL][9] effective SELECT ACL anon=% auth=% (expected both false)', v_anon, v_auth;
    END IF;

    -- Live refusal under SET ROLE (belt-and-suspenders vs the ACL read).
    BEGIN
        SET LOCAL ROLE authenticated;
        PERFORM 1 FROM public.notification_dispatch LIMIT 1;
        RESET ROLE;
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
        RESET ROLE;
    END;
    IF NOT v_denied THEN RAISE EXCEPTION '[FAIL][9] authenticated SELECT was not refused at runtime'; END IF;

    -- No view re-exposes the ledger.
    SELECT count(*) INTO v_views FROM information_schema.view_column_usage
     WHERE table_schema='public' AND table_name='notification_dispatch';
    IF v_views <> 0 THEN RAISE EXCEPTION '[FAIL][9] a view references notification_dispatch (re-exposes it)'; END IF;

    RAISE NOTICE '[PASS][9] anon/authenticated denied notification_dispatch (ACL + runtime); no human-readable view';
END $$;

-- =========================================================================
-- [10] pgmq trap-1: backing table + send/read/delete denied to client roles
-- =========================================================================
DO $$
DECLARE v1 BOOLEAN; v2 BOOLEAN; v3 BOOLEAN; v4 BOOLEAN; v5 BOOLEAN;
BEGIN
    SELECT has_table_privilege('anon','pgmq.q_notify_sms','SELECT') INTO v1;
    SELECT has_table_privilege('authenticated','pgmq.q_notify_sms','SELECT') INTO v2;
    SELECT has_function_privilege('anon','pgmq.send(text,jsonb)','EXECUTE') INTO v3;
    SELECT has_function_privilege('authenticated','pgmq.read(text,integer,integer,jsonb)','EXECUTE') INTO v4;
    SELECT has_function_privilege('anon','pgmq.delete(text,bigint)','EXECUTE') INTO v5;
    IF v1 OR v2 OR v3 OR v4 OR v5 THEN
        RAISE EXCEPTION '[FAIL][10] pgmq surface reachable by a client role: q.sel a=% au=% send=% read=% del=%', v1,v2,v3,v4,v5;
    END IF;
    RAISE NOTICE '[PASS][10] pgmq trap-1: notify_sms backing table + send/read/delete denied to anon/authenticated';
END $$;

-- =========================================================================
-- [11] fn least-privilege: client denied; service_role granted only the Edge
--      surface; drain not granted
-- =========================================================================
DO $$
DECLARE r RECORD;
BEGIN
    -- anon/authenticated EXECUTE must be false on ALL pipeline functions.
    FOR r IN SELECT unnest(ARRAY[
        'public.drain_notification_dispatch()',
        'public.sms_dispatch_claim(uuid)',
        'public.sms_dispatch_mark_sent(uuid,text)',
        'public.sms_dispatch_mark_no_phone(uuid)',
        'public.sms_dispatch_mark_failed(uuid,integer)',
        'public.sms_queue_read(integer)',
        'public.sms_queue_delete(bigint)']) AS sig
    LOOP
        IF has_function_privilege('anon', r.sig, 'EXECUTE')
           OR has_function_privilege('authenticated', r.sig, 'EXECUTE') THEN
            RAISE EXCEPTION '[FAIL][11] client role has EXECUTE on % (auto-grant trap 1 not revoked)', r.sig;
        END IF;
    END LOOP;

    -- service_role: true ONLY on the Edge-called surface.
    IF NOT has_function_privilege('service_role','public.sms_dispatch_claim(uuid)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.sms_dispatch_mark_sent(uuid,text)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.sms_dispatch_mark_no_phone(uuid)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.sms_dispatch_mark_failed(uuid,integer)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.sms_queue_read(integer)','EXECUTE')
       OR NOT has_function_privilege('service_role','public.sms_queue_delete(bigint)','EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][11] service_role missing EXECUTE on an Edge-surface fn';
    END IF;

    -- drain is NOT granted to service_role (cron runs it as owner — least-priv).
    IF has_function_privilege('service_role','public.drain_notification_dispatch()','EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][11] service_role holds EXECUTE on drain (should be owner-only)';
    END IF;

    RAISE NOTICE '[PASS][11] fn least-privilege: client denied; service_role only on the Edge surface; drain owner-only';
END $$;

-- =========================================================================
-- [12] drain LIMIT N enforced IN the function (105 grains → exactly 100)
-- =========================================================================
DO $$
DECLARE v_enq INT; v_pre INT;
BEGIN
    -- Clear any backlog from earlier assertions so the count is deterministic.
    LOOP
        SELECT public.drain_notification_dispatch() INTO v_enq;
        EXIT WHEN v_enq = 0;
    END LOOP;

    -- 105 distinct grains (distinct owner AND gathering) awaiting dispatch.
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    SELECT 'Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
           jsonb_build_object(
             'owner_id', ('33330000-0000-0000-0000-'||lpad(g::text,12,'0'))::uuid,
             'gathering_id', ('44440000-0000-0000-0000-'||lpad(g::text,12,'0'))::uuid,
             'amount_ugx', 100000, 'currency','UGX', 'flw_transaction_id','FLW-N-'||g::text),
           '{}'::jsonb, NULL
      FROM generate_series(1,105) g;

    SELECT public.drain_notification_dispatch() INTO v_enq;
    IF v_enq <> 100 THEN
        RAISE EXCEPTION '[FAIL][12] drain enqueued % (expected exactly 100 = LIMIT N)', v_enq;
    END IF;
    RAISE NOTICE '[PASS][12] drain LIMIT N=100 enforced in the function (105 grains → 100/tick)';
END $$;

-- =========================================================================
-- [13] ADR-015: money fn byte-untouched + domain_events append-only intact
-- =========================================================================
DO $$
DECLARE v_md5 TEXT; v_upd BOOLEAN; v_del BOOLEAN;
BEGIN
    -- Sentinel re-pinned 2026-08-08 for the N-1 client-compatibility guard
    -- (ORR §2.1, migration 20260807100002). DECLARED CHANGE: exactly one line
    -- was added as the first statement of the body —
    --     PERFORM public._assert_client_contract();
    -- inserted via CREATE OR REPLACE with a byte-identical signature. Nothing
    -- else in the money logic was touched; grants were proven unchanged by a
    -- has_function_privilege snapshot diffed before/after (30 rows, identical).
    --
    -- This sentinel did its job: it caught the edit on the first full-suite run
    -- and forced this declaration. Do not re-pin silently.
    --
    -- NOTE the guard EXEMPTS service_role (20260807100003), because this
    -- function is called server-to-server by
    -- supabase/functions/flutterwave-webhook — without that exemption the guard
    -- broke the webhook and the buyer paid for a ticket that was never issued.
    --
    -- Prior pin (post-S091, RS091-F1 repair, 20260801100001, adds a REVOKED
    -- branch): d691b99d271936f141212f5be04d3565
    SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid='public.confirm_ticket_payment'::regproc;
    IF v_md5 <> '4ad047bede9670d95e815c4dcacb7342' THEN
        RAISE EXCEPTION '[FAIL][13] confirm_ticket_payment prosrc md5=% (pinned post-S091 — an undeclared touch to the money fn)', v_md5;
    END IF;

    SELECT has_table_privilege('anon','public.domain_events','UPDATE') INTO v_upd;
    SELECT has_table_privilege('authenticated','public.domain_events','DELETE') INTO v_del;
    IF v_upd OR v_del THEN
        RAISE EXCEPTION '[FAIL][13] domain_events UPDATE=%/DELETE=% (append-only violated)', v_upd, v_del;
    END IF;

    RAISE NOTICE '[PASS][13] confirm_ticket_payment byte-untouched; domain_events append-only intact';
END $$;

-- =========================================================================
-- [14] cron smoke-test: both jobs registered; commands resolve (RS029 guard)
-- =========================================================================
DO $$
DECLARE v_drain_sched TEXT; v_drain_cmd TEXT; v_inv_sched TEXT; v_inv_cmd TEXT; v_int INT;
BEGIN
    SELECT schedule, command INTO v_drain_sched, v_drain_cmd FROM cron.job WHERE jobname='drain-notification-dispatch';
    SELECT schedule, command INTO v_inv_sched, v_inv_cmd     FROM cron.job WHERE jobname='invoke-send-sms';

    IF v_drain_sched IS NULL OR v_drain_sched <> '* * * * *' THEN
        RAISE EXCEPTION '[FAIL][14] drain cron schedule=% (expected * * * * *)', v_drain_sched;
    END IF;
    IF v_inv_sched IS NULL OR v_inv_sched <> '* * * * *' THEN
        RAISE EXCEPTION '[FAIL][14] invoke cron schedule=% (expected * * * * *)', v_inv_sched;
    END IF;

    -- The drain command actually resolves + runs (returns an int).
    SELECT public.drain_notification_dispatch() INTO v_int;

    -- The invoke command references resolvable objects (do NOT execute it — it
    -- would fire an HTTP request). Smoke: net.http_post + vault are present and
    -- the command names the vault secrets by name.
    IF to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') IS NULL THEN
        RAISE EXCEPTION '[FAIL][14] net.http_post not resolvable (invoke command would fail)';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.views WHERE table_schema='vault' AND table_name='decrypted_secrets') THEN
        RAISE EXCEPTION '[FAIL][14] vault.decrypted_secrets not present (invoke command would fail)';
    END IF;
    IF position('edge_send_sms_url' IN v_inv_cmd) = 0
       OR position('edge_service_role_key' IN v_inv_cmd) = 0
       OR position('net.http_post' IN v_inv_cmd) = 0 THEN
        RAISE EXCEPTION '[FAIL][14] invoke command missing net.http_post / vault-by-name secret refs';
    END IF;
    -- No literal secret smuggled into the command string.
    IF v_inv_cmd ~ 'eyJ' THEN
        RAISE EXCEPTION '[FAIL][14] invoke command appears to embed a JWT/secret literal';
    END IF;

    RAISE NOTICE '[PASS][14] both cron jobs at * * * * *; drain resolves; invoke references net.http_post + vault (no secret literal)';
END $$;

-- =========================================================================
-- [15] pgmq end-to-end: drain enqueues → sms_queue_read handle → delete
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0033-0000-0000-000000000015';
        v_gath  UUID := '44444444-0033-0000-0000-000000000001';
        v_id UUID; v_msgid BIGINT; v_payload JSONB; v_deleted BOOLEAN;
BEGIN
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 500000, 'currency','UGX', 'flw_transaction_id','FLW-15'),
            '{}'::jsonb, NULL);
    PERFORM public.drain_notification_dispatch();
    SELECT id INTO v_id FROM public.notification_dispatch WHERE owner_id=v_owner AND gathering_id=v_gath;

    -- Read the queue via the wrapper; find the handle for this dispatch.
    SELECT msg_id, message INTO v_msgid, v_payload
      FROM public.sms_queue_read(1000)   -- large qty: earlier assertions enqueued ~100+
     WHERE (message->>'dispatch_id')::uuid = v_id
     LIMIT 1;
    IF v_msgid IS NULL THEN RAISE EXCEPTION '[FAIL][15] dispatch handle not found on the queue'; END IF;
    IF (v_payload->>'dispatch_id')::uuid <> v_id THEN
        RAISE EXCEPTION '[FAIL][15] queue payload dispatch_id mismatch';
    END IF;
    -- Payload is handle-only: no phone/amount/tx keys.
    IF v_payload ? 'phone' OR v_payload ? 'amount_ugx' OR v_payload ? 'flw_transaction_id' THEN
        RAISE EXCEPTION '[FAIL][15] queue payload carries PII/money fields (must be handle-only)';
    END IF;

    SELECT public.sms_queue_delete(v_msgid) INTO v_deleted;
    IF NOT v_deleted THEN RAISE EXCEPTION '[FAIL][15] sms_queue_delete did not delete the handle'; END IF;

    RAISE NOTICE '[PASS][15] pgmq end-to-end: drain enqueues a handle-only payload; read + delete work';
END $$;

-- =========================================================================
-- [16] UNTRUSTED-HANDLE: a spoofed/unknown dispatch_id is NOT claimable
--      (the NOT-FOUND / stale-queue-handle branch — the actual defense a
--      forged queue message would hit). Previously unexercised.
-- =========================================================================
DO $$
DECLARE v_claimable BOOLEAN; v_rows INT;
BEGIN
    -- An id that maps to no ledger row (a forged or long-stale handle).
    SELECT claimable INTO v_claimable
      FROM public.sms_dispatch_claim('00000000-0000-0000-0000-0000000000ff');
    IF v_claimable IS DISTINCT FROM false THEN
        RAISE EXCEPTION '[FAIL][16] unknown dispatch_id claimable=% (expected false — NOT-FOUND branch)', v_claimable;
    END IF;

    -- And it created NOTHING (no side effect from an untrusted handle).
    SELECT count(*) INTO v_rows FROM public.notification_dispatch
     WHERE id = '00000000-0000-0000-0000-0000000000ff';
    IF v_rows <> 0 THEN RAISE EXCEPTION '[FAIL][16] spoofed handle created a ledger row'; END IF;

    RAISE NOTICE '[PASS][16] spoofed/unknown dispatch_id → claimable=false, zero side effect';
END $$;

-- =========================================================================
-- [17] ALLOWLIST GUARD: a dispatch whose event_type is NOT on the one-value
--      allowlist is NOT claimable (defense-in-depth even if a row for a
--      future event_type were ever created). Previously unexercised.
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0033-0000-0000-000000000017';
        v_gath  UUID := '44444444-0033-0000-0000-000000000001';
        v_id UUID; v_claimable BOOLEAN; v_state TEXT;
BEGIN
    -- Direct-INSERT a PENDING row with a non-allowlisted event_type (bypassing
    -- the drain, which only ever writes PaidTicketRefundQueued).
    INSERT INTO public.notification_dispatch (owner_id, gathering_id, event_type, total_amount_ugx)
    VALUES (v_owner, v_gath, 'SomeOtherEvent', 500000)
    RETURNING id INTO v_id;

    SELECT claimable INTO v_claimable FROM public.sms_dispatch_claim(v_id);
    IF v_claimable IS DISTINCT FROM false THEN
        RAISE EXCEPTION '[FAIL][17] non-allowlisted event_type claimable=% (expected false)', v_claimable;
    END IF;

    -- Guard must NOT have advanced the row out of PENDING (no state change).
    SELECT state INTO v_state FROM public.notification_dispatch WHERE id=v_id;
    IF v_state <> 'PENDING' THEN
        RAISE EXCEPTION '[FAIL][17] non-allowlisted row state=% (expected unchanged PENDING)', v_state;
    END IF;

    RAISE NOTICE '[PASS][17] non-allowlisted event_type → claimable=false; no state change';
END $$;

-- =========================================================================
-- [18] INTENDED ONE-SMS-PER-GRAIN (founder-ruled 2026-07-14, DOCUMENT + PIN):
--      one SMS per (owner_id, gathering_id, event_type). A refund event that
--      commits AFTER the grain's dispatch already exists is INTENTIONALLY not
--      re-notified — the straggler is covered by the passive my_tickets
--      surface (the system of record). The count/total is a first-drain
--      snapshot: it is ≤ the eventual true total, and NEVER overstates.
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0033-0000-0000-000000000018';
        v_gath  UUID := '44444444-0033-0000-0000-000000000001';
        v_id UUID; v_enq INT; v_rows INT; v_count INT; v_total BIGINT; v_state TEXT;
        v_count0 INT; v_total0 BIGINT;
BEGIN
    -- Clear any backlog so the enqueue count is deterministic for this grain.
    LOOP
        SELECT public.drain_notification_dispatch() INTO v_enq;
        EXIT WHEN v_enq = 0;
    END LOOP;

    -- 1st refund event → one dispatch (the grain).
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 500000, 'currency','UGX', 'flw_transaction_id','FLW-18a'),
            '{}'::jsonb, NULL);
    SELECT public.drain_notification_dispatch() INTO v_enq;
    IF v_enq <> 1 THEN RAISE EXCEPTION '[FAIL][18] first drain enqueued % (expected 1)', v_enq; END IF;

    SELECT id, ticket_count, total_amount_ugx INTO v_id, v_count0, v_total0
      FROM public.notification_dispatch WHERE owner_id=v_owner AND gathering_id=v_gath;

    -- Deliver it (claim → SENDING → SENT). The grain is now satisfied.
    PERFORM public.sms_dispatch_claim(v_id);
    SELECT public.sms_dispatch_mark_sent(v_id, 'AT-MSG-18') INTO v_state;
    IF v_state <> 'SENT' THEN RAISE EXCEPTION '[FAIL][18] mark_sent returned % (expected SENT)', v_state; END IF;

    -- A SECOND refund for the SAME (owner, gathering) lands AFTER the SMS went out.
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 900000, 'currency','UGX', 'flw_transaction_id','FLW-18b'),
            '{}'::jsonb, NULL);

    -- Re-drain: the straggler is INTENTIONALLY not re-notified (NOT EXISTS sees
    -- the existing dispatch, regardless of its terminal state).
    SELECT public.drain_notification_dispatch() INTO v_enq;
    IF v_enq <> 0 THEN
        RAISE EXCEPTION '[FAIL][18] straggler re-notified: re-drain enqueued % (expected 0)', v_enq;
    END IF;

    -- The grain dispatch is UNCHANGED: still exactly one row, same count/total,
    -- still SENT. The count/total is a first-drain snapshot (≤ true total; the
    -- 900,000 straggler is NOT folded in — my_tickets is the system of record).
    SELECT count(*), max(ticket_count), max(total_amount_ugx), max(state)
      INTO v_rows, v_count, v_total, v_state
      FROM public.notification_dispatch WHERE owner_id=v_owner AND gathering_id=v_gath;
    IF v_rows <> 1 THEN RAISE EXCEPTION '[FAIL][18] grain has % dispatch rows (expected 1)', v_rows; END IF;
    IF v_count <> v_count0 OR v_total <> v_total0 THEN
        RAISE EXCEPTION '[FAIL][18] grain aggregates mutated by straggler: count %→%, total %→% (expected unchanged)',
            v_count0, v_count, v_total0, v_total;
    END IF;
    IF v_state <> 'SENT' THEN RAISE EXCEPTION '[FAIL][18] grain state=% (expected unchanged SENT)', v_state; END IF;

    RAISE NOTICE '[PASS][18] one SMS per grain: a post-dispatch refund is NOT re-notified; count/total unchanged (≤ true, never overstates)';
END $$;

ROLLBACK;
