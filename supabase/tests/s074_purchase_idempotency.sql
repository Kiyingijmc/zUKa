-- =====================================================================
-- S074 (purchase-idempotency-key) — client idempotency key on the paid
-- ticket-purchase path
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260721100000_ticket_idempotency_key.sql            (column + partial unique idx)
--   20260721100001_fn_issue_pending_ticket_idempotency.sql (engine converge)
--   20260721100002_fn_initiate_ticket_purchase_idempotency.sql (wrapper pass-through)
--
-- Posture: demo-skeptic. Every assertion RAISE EXCEPTIONs on failure (not RAISE
-- NOTICE), so a broken invariant aborts the script with a non-zero exit — "green"
-- is machine-enforced. Ticket / tickets_sold / tx_ref / event counts are checked
-- DIRECTLY against the tables, never inferred from a lack of exception.
--
-- CLAIM (S074): with a client-supplied p_idempotency_key, a double-tapped / retried
-- 3-tap purchase converges to the EXISTING PAYMENT_PENDING ticket —
--   * exactly ONE ticket, ONE tickets_sold reserve, ONE tx_ref, ONE
--     PaymentIntentCreated (ADR-015: the replay emits nothing);
--   * a replay consumes NO rate-limit slot (it is not a new attempt);
--   * different keys (same person) and the same key (different persons) each mint
--     INDEPENDENT tickets — no false dedup;
--   * a replay does NOT consume a velocity slot AND the ZK429 cap still fires for
--     genuine attempts after the converge/rate-check reorder ([9], both directions);
--   * the recreated wrapper still rejects a vendor tier on the attendee path ([10],
--     RS024-F1 not regressed by the drop+recreate);
--   * a NULL key (the not-yet-updated client) behaves exactly as today — two calls
--     mint two tickets — so the 3-tap proof never regresses;
--   * the partial UNIQUE(owner_id, idempotency_key) index is load-bearing (a raw
--     duplicate hard-errors 23505).
--
-- EVIDENCE BOUNDARY (zuka-tester review, this session, stated honestly):
--   * [2]/[3] converge via SAME-TXN visibility (calls share one uncommitted txn),
--     which exercises the EARLY converge branch's logic but not the committed
--     cross-request snapshot production hits. The cross-session COMMITTED
--     convergence + the two-simultaneous-calls contention are proven by the S021
--     two-psql harness s018_16 (registered in run_all.sh; CI runs it — .github/
--     workflows/supabase-checks.yml:93). Both s018_16 [16b] and the single-txn
--     paths reach the EARLY converge (loser blocks on the advisory lock, then reads
--     a fresh post-commit snapshot).
--   * The `ON CONFLICT (owner_id, idempotency_key) DO NOTHING` graceful re-SELECT
--     branch is a DEFENSIVE backstop reachable only if the advisory lock is bypassed
--     / hashtext collides; no deterministic test drives its return-existing path.
--     What IS enforced is the load-bearing property it rests on — the partial unique
--     index raises 23505 on a duplicate ([7] here, [16c] in the harness) — which is
--     what makes DO NOTHING safe.
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE: entire suite runs inside ONE ROLLBACK transaction.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXED UUIDs (suffix ...0074)
--   auth_o / person_o: organiser
--   auth_a / person_a: Buyer A (idempotency subject)
--   auth_b / person_b: Buyer B (cross-person independence + NULL-key control)
--   g1: LIVE gathering, one high-capacity tier
--   KEY1 / KEY2: client idempotency keys
-- =========================================================================

INSERT INTO auth.users (id) VALUES
    ('00740000-aaaa-aaaa-aaaa-000000000074'),   -- organiser
    ('00740000-bbbb-bbbb-bbbb-000000000074'),   -- Buyer A
    ('00740000-cccc-cccc-cccc-000000000074'),   -- Buyer B
    ('00740000-dddd-dddd-dddd-000000000074');   -- Buyer C (rate-limit test)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11110000-0000-0000-0000-000000000074',
     '00740000-aaaa-aaaa-aaaa-000000000074', 'Organiser S074', '+256700000741', true),
    ('22220000-0000-0000-0000-000000000074',
     '00740000-bbbb-bbbb-bbbb-000000000074', 'Buyer A S074',   '+256700000742', true),
    ('33330000-0000-0000-0000-000000000074',
     '00740000-cccc-cccc-cccc-000000000074', 'Buyer B S074',   '+256700000743', true),
    ('77770000-0000-0000-0000-000000000074',
     '00740000-dddd-dddd-dddd-000000000074', 'Buyer C S074',   '+256700000744', true);

INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES
    ('44440000-0000-0000-0000-000000000074'::uuid, 'Venue KLA S074', 'venue-kla-s074', true,
     ST_SetSRID(ST_MakePoint(32.5825, 0.3476), 4326)::geography);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('55550000-0000-0000-0000-000000000074'::uuid,
     '44440000-0000-0000-0000-000000000074'::uuid, '11110000-0000-0000-0000-000000000074',
     'Idempotency Test S074', now() + interval '2 hours', now() + interval '6 hours',
     'LIVE', true, 'physical', ARRAY['concert']);

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
VALUES
    ('66660000-0000-0000-0000-000000000074'::uuid, '55550000-0000-0000-0000-000000000074'::uuid,
     'Idempotent', 30000, 100, true);

-- A vendor tier (non-null vendor_category_id) on the SAME gathering — for the
-- wrapper vendor-reject regression test [10]. The reject reads only
-- gt.vendor_category_id, so a bare vendor_category row is enough (no fee/team).
INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES ('88880000-0000-0000-0000-000000000074'::uuid, 'Food S074', 'fully', true, 1);

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active, vendor_category_id)
VALUES
    ('99990000-0000-0000-0000-000000000074'::uuid, '55550000-0000-0000-0000-000000000074'::uuid,
     'Vendor Slot', 500, 10, true, '88880000-0000-0000-0000-000000000074'::uuid);

-- =========================================================================
-- [1] Buyer A first purchase with KEY1 — the genuine first insert.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '00740000-bbbb-bbbb-bbbb-000000000074';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT; v_amt BIGINT;
BEGIN
    SELECT ticket_id, tx_ref, amount_ugx INTO v_tid, v_txref, v_amt
      FROM public.initiate_ticket_purchase(
          '55550000-0000-0000-0000-000000000074'::uuid,
          '66660000-0000-0000-0000-000000000074'::uuid,
          'aaaa0000-0000-0000-0000-0000000000f1'::uuid);   -- KEY1
    PERFORM set_config('s074.a_t1', v_tid::text, true);
    PERFORM set_config('s074.a_x1', v_txref, true);
    IF v_tid IS NULL OR v_txref IS NULL OR v_amt <> 30000 THEN
        RAISE EXCEPTION '[FAIL][1] first purchase returned tid=% txref=% amt=%', v_tid, v_txref, v_amt;
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_sold INT; v_events INT; v_rows INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66660000-0000-0000-0000-000000000074'::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE recorded_by = '22220000-0000-0000-0000-000000000074'::uuid
          AND event_type = 'PaymentIntentCreated';
    SELECT count(*) INTO v_rows FROM public.ticket
        WHERE owner_id = '22220000-0000-0000-0000-000000000074'::uuid
          AND idempotency_key = 'aaaa0000-0000-0000-0000-0000000000f1'::uuid;
    IF v_sold = 1 AND v_events = 1 AND v_rows = 1 THEN
        RAISE NOTICE '[PASS][1] Buyer A first purchase with KEY1: 1 ticket, tickets_sold=1, 1 PaymentIntentCreated';
    ELSE
        RAISE EXCEPTION '[FAIL][1] tickets_sold=% events=% rows=% (expected 1,1,1)', v_sold, v_events, v_rows;
    END IF;
END $$;

-- =========================================================================
-- [2] Buyer A REPLAY with the SAME KEY1 — must converge to the SAME ticket:
--     no 2nd ticket, no 2nd reserve, no new tx_ref, no 2nd event.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '00740000-bbbb-bbbb-bbbb-000000000074';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref
      FROM public.initiate_ticket_purchase(
          '55550000-0000-0000-0000-000000000074'::uuid,
          '66660000-0000-0000-0000-000000000074'::uuid,
          'aaaa0000-0000-0000-0000-0000000000f1'::uuid);   -- KEY1 again
    PERFORM set_config('s074.a_t1_replay', v_tid::text, true);
    PERFORM set_config('s074.a_x1_replay', v_txref, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_sold INT; v_events INT; v_rows INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66660000-0000-0000-0000-000000000074'::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE recorded_by = '22220000-0000-0000-0000-000000000074'::uuid
          AND event_type = 'PaymentIntentCreated';
    SELECT count(*) INTO v_rows FROM public.ticket
        WHERE owner_id = '22220000-0000-0000-0000-000000000074'::uuid
          AND idempotency_key = 'aaaa0000-0000-0000-0000-0000000000f1'::uuid;
    IF current_setting('s074.a_t1_replay') = current_setting('s074.a_t1')
       AND current_setting('s074.a_x1_replay') = current_setting('s074.a_x1')
       AND v_sold = 1 AND v_events = 1 AND v_rows = 1 THEN
        RAISE NOTICE '[PASS][2] KEY1 replay returned the SAME ticket (%) and SAME tx_ref — still 1 ticket, tickets_sold=1, 1 event (no double-mint, no double-charge)',
            current_setting('s074.a_t1');
    ELSE
        RAISE EXCEPTION '[FAIL][2] replay tid=% (want %) txref=% (want %) tickets_sold=% events=% rows=% (want 1,1,1)',
            current_setting('s074.a_t1_replay'), current_setting('s074.a_t1'),
            current_setting('s074.a_x1_replay'), current_setting('s074.a_x1'),
            v_sold, v_events, v_rows;
    END IF;
END $$;

-- =========================================================================
-- [3] Idempotency is STABLE across many retries: fire KEY1 four MORE times (6
--     total same-key calls) — all converge to the same ticket, exactly 1 event,
--     tickets_sold stays 1. (This proves stability, NOT the rate-limit interaction
--     — that is the dedicated positive/negative ZK429 proof in [9]. zuka-tester
--     review, this session: the earlier "replays consume no slot" framing here was
--     misleading — a replay emits no event so it can never itself trip the
--     event-counted cap; [9] proves the real property with genuine attempts.)
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '00740000-bbbb-bbbb-bbbb-000000000074';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; i INT; v_all_same BOOL := true;
BEGIN
    FOR i IN 1..4 LOOP
        SELECT ticket_id INTO v_tid
          FROM public.initiate_ticket_purchase(
              '55550000-0000-0000-0000-000000000074'::uuid,
              '66660000-0000-0000-0000-000000000074'::uuid,
              'aaaa0000-0000-0000-0000-0000000000f1'::uuid);
        IF v_tid::text <> current_setting('s074.a_t1') THEN v_all_same := false; END IF;
    END LOOP;
    PERFORM set_config('s074.replay_all_same', v_all_same::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_sold INT; v_events INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66660000-0000-0000-0000-000000000074'::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE recorded_by = '22220000-0000-0000-0000-000000000074'::uuid
          AND event_type = 'PaymentIntentCreated';
    IF current_setting('s074.replay_all_same') = 'true' AND v_sold = 1 AND v_events = 1 THEN
        RAISE NOTICE '[PASS][3] 6 same-key calls total — all returned the same ticket, tickets_sold=1, 1 event: idempotency is stable across many retries';
    ELSE
        RAISE EXCEPTION '[FAIL][3] all_same=% tickets_sold=% events=% (expected true,1,1)',
            current_setting('s074.replay_all_same'), v_sold, v_events;
    END IF;
END $$;

-- =========================================================================
-- [4] No false dedup — DIFFERENT key (same person) mints an INDEPENDENT ticket.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '00740000-bbbb-bbbb-bbbb-000000000074';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT ticket_id INTO v_tid
      FROM public.initiate_ticket_purchase(
          '55550000-0000-0000-0000-000000000074'::uuid,
          '66660000-0000-0000-0000-000000000074'::uuid,
          'aaaa0000-0000-0000-0000-0000000000f2'::uuid);   -- KEY2
    IF v_tid::text = current_setting('s074.a_t1') THEN
        RAISE EXCEPTION '[FAIL][4] KEY2 returned KEY1''s ticket — false dedup across keys';
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_sold INT; v_events INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66660000-0000-0000-0000-000000000074'::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE recorded_by = '22220000-0000-0000-0000-000000000074'::uuid
          AND event_type = 'PaymentIntentCreated';
    IF v_sold = 2 AND v_events = 2 THEN
        RAISE NOTICE '[PASS][4] different key (same person) minted an independent ticket — tickets_sold=2, 2 events';
    ELSE
        RAISE EXCEPTION '[FAIL][4] tickets_sold=% events=% (expected 2,2)', v_sold, v_events;
    END IF;
END $$;

-- =========================================================================
-- [5] No false dedup — SAME key as A, DIFFERENT person (Buyer B) mints an
--     INDEPENDENT ticket (the UNIQUE index is scoped by owner_id).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '00740000-cccc-cccc-cccc-000000000074';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT ticket_id INTO v_tid
      FROM public.initiate_ticket_purchase(
          '55550000-0000-0000-0000-000000000074'::uuid,
          '66660000-0000-0000-0000-000000000074'::uuid,
          'aaaa0000-0000-0000-0000-0000000000f1'::uuid);   -- KEY1 (A's key)
    IF v_tid IS NULL OR v_tid::text = current_setting('s074.a_t1') THEN
        RAISE EXCEPTION '[FAIL][5] Buyer B with A''s key returned tid=% (A''s ticket or NULL) — false cross-person dedup', v_tid;
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_sold INT; v_events_b INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66660000-0000-0000-0000-000000000074'::uuid;
    SELECT count(*) INTO v_events_b FROM public.domain_events
        WHERE recorded_by = '33330000-0000-0000-0000-000000000074'::uuid
          AND event_type = 'PaymentIntentCreated';
    IF v_sold = 3 AND v_events_b = 1 THEN
        RAISE NOTICE '[PASS][5] same key + different person minted an independent ticket — tickets_sold=3, Buyer B has 1 event (key scope is per-owner)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] tickets_sold=% events_b=% (expected 3,1)', v_sold, v_events_b;
    END IF;
END $$;

-- =========================================================================
-- [6] Backward compat — a NULL key (the not-yet-updated client) behaves exactly
--     as today: two calls mint TWO tickets. The 3-tap proof never regresses.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '00740000-cccc-cccc-cccc-000000000074';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_t1 UUID; v_t2 UUID;
BEGIN
    -- 2-arg call (positional) — the exact call the current client makes; the new
    -- 3rd param resolves via DEFAULT NULL.
    SELECT ticket_id INTO v_t1 FROM public.initiate_ticket_purchase(
        '55550000-0000-0000-0000-000000000074'::uuid,
        '66660000-0000-0000-0000-000000000074'::uuid);
    SELECT ticket_id INTO v_t2 FROM public.initiate_ticket_purchase(
        '55550000-0000-0000-0000-000000000074'::uuid,
        '66660000-0000-0000-0000-000000000074'::uuid);
    IF v_t1 IS NULL OR v_t2 IS NULL OR v_t1 = v_t2 THEN
        RAISE EXCEPTION '[FAIL][6] NULL-key calls did not mint two distinct tickets (t1=% t2=%)', v_t1, v_t2;
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_sold INT; v_null_rows INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66660000-0000-0000-0000-000000000074'::uuid;
    -- Buyer B's two NULL-key tickets (idempotency_key IS NULL — excluded from the index)
    SELECT count(*) INTO v_null_rows FROM public.ticket
        WHERE owner_id = '33330000-0000-0000-0000-000000000074'::uuid
          AND idempotency_key IS NULL;
    IF v_sold = 5 AND v_null_rows = 2 THEN
        RAISE NOTICE '[PASS][6] two NULL-key calls minted two independent tickets (tickets_sold=5, 2 untracked rows) — no false dedup on NULL, 3-tap proof intact';
    ELSE
        RAISE EXCEPTION '[FAIL][6] tickets_sold=% null_rows=% (expected 5,2)', v_sold, v_null_rows;
    END IF;
END $$;

-- =========================================================================
-- [7] TEETH: the partial UNIQUE(owner_id, idempotency_key) index is load-bearing.
--     A raw INSERT of a SECOND ticket with the same (owner, key) as A's KEY1 must
--     hard-error 23505 — proving the durable dedup survives even if the fn logic
--     were ever refactored away.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_sqlstate TEXT;
BEGIN
    BEGIN
        INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id, ticket_type,
                                   status, provenance_origin, price_ugx, idempotency_key)
        VALUES ('55550000-0000-0000-0000-000000000074'::uuid,
                '22220000-0000-0000-0000-000000000074'::uuid,
                '22220000-0000-0000-0000-000000000074'::uuid,
                'standard', 'PAYMENT_PENDING', 'purchase', 30000,
                'aaaa0000-0000-0000-0000-0000000000f1'::uuid);   -- duplicate of A's KEY1
        v_sqlstate := 'NO_EXCEPTION';
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_sqlstate = RETURNED_SQLSTATE;
    END;
    IF v_sqlstate = '23505' THEN
        RAISE NOTICE '[PASS][7] TEETH: raw duplicate (owner, key) hard-errored 23505 unique_violation — the partial index is the durable dedup backstop';
    ELSE
        RAISE EXCEPTION '[FAIL][7] raw duplicate insert gave % (expected 23505) — the unique index is not enforcing', v_sqlstate;
    END IF;
END $$;

-- =========================================================================
-- [8] Grant regression on the new 3-arg signatures: the public wrapper is
--     anon=false / authenticated=true; the internal engine is locked to no
--     client role (anon=false / authenticated=false).
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_wrap_anon BOOL; v_wrap_auth BOOL; v_eng_anon BOOL; v_eng_auth BOOL;
BEGIN
    SELECT has_function_privilege('anon',
        'public.initiate_ticket_purchase(uuid,uuid,uuid)', 'EXECUTE') INTO v_wrap_anon;
    SELECT has_function_privilege('authenticated',
        'public.initiate_ticket_purchase(uuid,uuid,uuid)', 'EXECUTE') INTO v_wrap_auth;
    SELECT has_function_privilege('anon',
        'public._issue_pending_ticket(uuid,uuid,uuid)', 'EXECUTE') INTO v_eng_anon;
    SELECT has_function_privilege('authenticated',
        'public._issue_pending_ticket(uuid,uuid,uuid)', 'EXECUTE') INTO v_eng_auth;
    IF v_wrap_anon = false AND v_wrap_auth = true AND v_eng_anon = false AND v_eng_auth = false THEN
        RAISE NOTICE '[PASS][8] grants after drop+recreate: wrapper anon=f/auth=t, engine anon=f/auth=f (internal, REVOKE FROM PUBLIC held)';
    ELSE
        RAISE EXCEPTION '[FAIL][8] wrapper(anon=%,auth=%) engine(anon=%,auth=%) — expected f,t,f,f',
            v_wrap_anon, v_wrap_auth, v_eng_anon, v_eng_auth;
    END IF;
END $$;

-- =========================================================================
-- [9] Rate-limit interaction proven BOTH ways (zuka-tester review, this session):
--     a replay must NOT consume a velocity slot, AND the ZK429 cap must STILL fire
--     for genuine attempts after the converge/rate-check reorder (the early converge
--     now runs BEFORE the velocity read). Buyer C: 4 genuine distinct-key purchases
--     (4 events), then replay one 3× (still 4 events — no slot consumed), then a 5th
--     genuine purchase SUCCEEDS (4 < 5 → cap not yet reached, proving the replays
--     did not count), then a 6th genuine purchase is REJECTED with ZK429 (recent=5
--     → cap fires). If replays consumed slots, the 5th genuine would already trip;
--     if the reorder broke the cap, the 6th would not.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '00740000-dddd-dddd-dddd-000000000074';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; i INT; v_replay_stable BOOL := true; v_key UUID;
BEGIN
    -- 4 genuine distinct-key purchases (4 events, under the 5/window cap)
    FOR i IN 1..4 LOOP
        PERFORM public.initiate_ticket_purchase(
            '55550000-0000-0000-0000-000000000074'::uuid,
            '66660000-0000-0000-0000-000000000074'::uuid,
            ('cccc0000-0000-0000-0000-00000000000'||i)::uuid);
    END LOOP;
    -- replay the first genuine key 3×: converges, emits nothing, consumes no slot
    FOR i IN 1..3 LOOP
        SELECT ticket_id INTO v_tid FROM public.initiate_ticket_purchase(
            '55550000-0000-0000-0000-000000000074'::uuid,
            '66660000-0000-0000-0000-000000000074'::uuid,
            'cccc0000-0000-0000-0000-000000000001'::uuid);
    END LOOP;
    -- 5th GENUINE purchase — must SUCCEED (recent events = 4, < 5). If the 3 replays
    -- had counted, recent would be 7 and this would have raised ZK429.
    BEGIN
        PERFORM public.initiate_ticket_purchase(
            '55550000-0000-0000-0000-000000000074'::uuid,
            '66660000-0000-0000-0000-000000000074'::uuid,
            'cccc0000-0000-0000-0000-000000000005'::uuid);
        PERFORM set_config('s074.c_5th', 'OK', true);
    EXCEPTION WHEN OTHERS THEN
        PERFORM set_config('s074.c_5th', SQLSTATE, true);
    END;
    -- 6th GENUINE purchase — must be REJECTED ZK429 (recent events = 5 >= 5).
    BEGIN
        PERFORM public.initiate_ticket_purchase(
            '55550000-0000-0000-0000-000000000074'::uuid,
            '66660000-0000-0000-0000-000000000074'::uuid,
            'cccc0000-0000-0000-0000-000000000006'::uuid);
        PERFORM set_config('s074.c_6th', 'NO_EXCEPTION', true);
    EXCEPTION WHEN OTHERS THEN
        PERFORM set_config('s074.c_6th', SQLSTATE, true);
    END;
END $$;

RESET ROLE;
DO $$
DECLARE v_events INT; v_rows INT;
BEGIN
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE recorded_by = '77770000-0000-0000-0000-000000000074'::uuid
          AND event_type = 'PaymentIntentCreated';
    SELECT count(*) INTO v_rows FROM public.ticket
        WHERE owner_id = '77770000-0000-0000-0000-000000000074'::uuid;
    -- 5 genuine tickets/events (4 + the 5th); replays added none; the 6th was rejected.
    IF current_setting('s074.c_5th') = 'OK'
       AND current_setting('s074.c_6th') = 'ZK429'
       AND v_events = 5 AND v_rows = 5 THEN
        RAISE NOTICE '[PASS][9] replays consumed NO velocity slot (5th genuine succeeded), and the ZK429 cap STILL fires (6th genuine rejected) after the converge/rate-check reorder — 5 events, 5 tickets';
    ELSE
        RAISE EXCEPTION '[FAIL][9] 5th=% 6th=% events=% rows=% (expected OK, ZK429, 5, 5)',
            current_setting('s074.c_5th'), current_setting('s074.c_6th'), v_events, v_rows;
    END IF;
END $$;

-- =========================================================================
-- [10] Wrapper vendor-reject regression (RS024-F1): migration ...100002
--      DROP+recreated initiate_ticket_purchase INCLUDING the vendor-tier reject
--      guard. Prove the recreate did not drop it — a vendor tier on the attendee
--      purchase path must raise check_violation, mint no ticket, reserve nothing.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '00740000-bbbb-bbbb-bbbb-000000000074';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT;
BEGIN
    BEGIN
        PERFORM public.initiate_ticket_purchase(
            '55550000-0000-0000-0000-000000000074'::uuid,
            '99990000-0000-0000-0000-000000000074'::uuid,   -- the vendor tier
            'aaaa0000-0000-0000-0000-0000000000f9'::uuid);
        v_state := 'NO_EXCEPTION';
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
    END;
    PERFORM set_config('s074.vendor_reject', v_state, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_state TEXT; v_sold INT; v_rows INT;
BEGIN
    v_state := current_setting('s074.vendor_reject');
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '99990000-0000-0000-0000-000000000074'::uuid;
    SELECT count(*) INTO v_rows FROM public.ticket
        WHERE idempotency_key = 'aaaa0000-0000-0000-0000-0000000000f9'::uuid;
    IF v_state = '23514' AND v_sold = 0 AND v_rows = 0 THEN
        RAISE NOTICE '[PASS][10] recreated wrapper still rejects a vendor tier on the attendee path (check_violation), no ticket, no reserve — RS024-F1 not regressed by the drop+recreate';
    ELSE
        RAISE EXCEPTION '[FAIL][10] state=% (want 23514) tickets_sold=% (want 0) rows=% (want 0)', v_state, v_sold, v_rows;
    END IF;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S074 suite complete (transaction rolled back; no test data persisted) ---'
