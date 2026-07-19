-- ============================================================================
-- S004 go-live-slice — end-to-end verification of the three MVP proofs
--   Proof 1: 60-second Go Live (lifecycle DRAFT→PUBLISHED→LIVE, event-sourced)
--   Proof 2: zero-login discovery (anon reads the feed, no auth context)
--   Proof 3: 3-tap ticket (issue_ticket lands at ISSUED with QR + ref)
--
-- Plus the constitutional invariants in scope:
--   - Event Store append-only (ADR-015): UPDATE/DELETE on domain_events fail
--   - Writes-only-via-RPC (RLS): anon cannot INSERT gathering; cannot see DRAFTs
--   - State-machine guards: illegal transitions are REJECTED, not silently run
--   - auth.uid() binding (S005): the mutating RPCs reject impersonation
--
-- Run:
--   PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
--     -v ON_ERROR_STOP=1 -f supabase/tests/s004_go_live_slice_verify.sql
--
-- HARD-FAIL (S015): every assertion RAISEs EXCEPTION on defect (was NOTICE-only).
-- A regression aborts the run with a non-zero exit — the suite now BITES.
--
-- SCHEMA ALIGNMENT (S015): realigned to the live, auth-bound RPC surface —
--   * create_gathering is 7-arg (organiser, venue, title, starts_at, ENDS_AT,
--     type, medium) since S011's ends_at NOT NULL migration;
--   * publish_gathering / go_live are 1-arg — the actor is derived from
--     auth.uid(), not passed in (S005 auth-binding);
--   * issue_ticket is the deprecated service_role bypass path (5-arg, owner NULL);
--   so this suite establishes an authenticated organiser identity (JWT sub) and
--   a second "intruder" identity for the non-organiser negative test.
--
-- CLEANUP POSTURE:
--   Entire suite runs inside ONE ROLLBACK transaction — that IS the cleanup.
--   Every fixture, ticket, gathering, and append-only domain_events row created
--   during the run is disposed by ROLLBACK, leaving zero trace even on failure
--   (mirrors s005/s006; append-only forbids DELETE so ROLLBACK is the only path).
-- ============================================================================

\set ON_ERROR_STOP on

BEGIN;

-- ---------------------------------------------------------------------------
-- Fixed UUIDs — S004 tests only; chosen to not overlap production data.
--   auth_org:       aaaaaaaa-...   auth_intruder:  bbbbbbbb-...
--   person_org:     11111111-...   (organiser)
--   person_intruder:22222222-...   (valid Person, NOT the organiser — for 7.2)
--   venue:          33333333-...
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111111111',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'S004 Organiser', '+256700000401', true),
    ('22222222-2222-2222-2222-222222222222',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'S004 Intruder',  '+256700000402', true);

-- Unique slug (an older, now-superseded s004 revision left a committed
-- 'zzz-s004-test-venue' row behind; this suite's fixtures all roll back).
INSERT INTO public.venue (id, name, slug, city, country_code, is_active)
VALUES ('33333333-3333-3333-3333-333333333333', 'S004 Test Venue',
        'zzz-s004-verify-venue', 'Kampala', 'UG', true);

-- ---------------------------------------------------------------------------
-- Master verification block (runs as postgres/BYPASSRLS; swaps JWT claims and
-- role to exercise each RPC and RLS surface with the correct caller context).
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    c_org       UUID := '11111111-1111-1111-1111-111111111111';
    c_org_auth  UUID := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
    c_intr_auth UUID := 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
    c_venue     UUID := '33333333-3333-3333-3333-333333333333';

    v_g_main   UUID;   -- DRAFT -> PUBLISHED -> LIVE
    v_g_draft  UUID;   -- stays DRAFT (negative + RLS hidden-row fixture)

    v_status   TEXT;
    v_disc     BOOLEAN;
    v_version  INT;
    v_cnt      BIGINT;

    v_tid      UUID;
    v_tref     TEXT;
    v_qr       UUID;

    v_anon_disc    BIGINT;
    v_anon_hidden  BIGINT;
    v_anon_feed    BIGINT;
    v_denied       BOOLEAN;
BEGIN
    -- Authenticate as the organiser (auth.uid() = c_org_auth) for the RPC chain.
    PERFORM set_config('request.jwt.claim.sub', c_org_auth::text, true);

    -- =====================================================================
    -- STEP 2 — create_gathering (DRAFT)  [7-arg, organiser-bound]
    -- =====================================================================
    v_g_main := public.create_gathering(
        c_org, c_venue, 'S004 Skyline Live',
        now() + interval '7 days', now() + interval '7 days' + interval '4 hours',
        ARRAY['concert'], 'physical', gen_random_uuid());

    SELECT status, is_discoverable INTO v_status, v_disc
      FROM public.gathering WHERE id = v_g_main;
    IF v_status = 'DRAFT' THEN RAISE NOTICE '[PASS][2.1] create -> status=DRAFT';
    ELSE RAISE EXCEPTION '[FAIL][2.1] create -> status=% (expected DRAFT)', v_status; END IF;
    IF v_disc = false THEN RAISE NOTICE '[PASS][2.2] create -> is_discoverable=false';
    ELSE RAISE EXCEPTION '[FAIL][2.2] create -> is_discoverable=% (expected false)', v_disc; END IF;

    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE aggregate_id = v_g_main AND event_type = 'GatheringCreated';
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][2.3] GatheringCreated event appended (=1)';
    ELSE RAISE EXCEPTION '[FAIL][2.3] GatheringCreated events=% (expected 1)', v_cnt; END IF;

    -- A second gathering left in DRAFT: negative-path + RLS hidden-row fixture.
    v_g_draft := public.create_gathering(
        c_org, c_venue, 'S004 Hidden Draft',
        now() + interval '9 days', now() + interval '9 days' + interval '4 hours',
        ARRAY['comedy'], 'physical', gen_random_uuid());

    -- =====================================================================
    -- STEP 3 — publish_gathering (DRAFT -> PUBLISHED)  [1-arg, auth-bound]
    -- =====================================================================
    PERFORM public.publish_gathering(v_g_main);

    SELECT status, is_discoverable, version INTO v_status, v_disc, v_version
      FROM public.gathering WHERE id = v_g_main;
    IF v_status = 'PUBLISHED' THEN RAISE NOTICE '[PASS][3.1] publish -> status=PUBLISHED';
    ELSE RAISE EXCEPTION '[FAIL][3.1] publish -> status=% (expected PUBLISHED)', v_status; END IF;
    IF v_disc = true THEN RAISE NOTICE '[PASS][3.2] publish -> is_discoverable=true';
    ELSE RAISE EXCEPTION '[FAIL][3.2] publish -> is_discoverable=% (expected true)', v_disc; END IF;
    IF v_version = 2 THEN RAISE NOTICE '[PASS][3.3] publish -> version incremented (=2)';
    ELSE RAISE EXCEPTION '[FAIL][3.3] publish -> version=% (expected 2)', v_version; END IF;

    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE aggregate_id = v_g_main AND event_type = 'GatheringPublished';
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][3.4] GatheringPublished event appended (=1)';
    ELSE RAISE EXCEPTION '[FAIL][3.4] GatheringPublished events=% (expected 1)', v_cnt; END IF;

    -- =====================================================================
    -- STEP 4 — go_live (PUBLISHED -> LIVE)  [MVP PROOF 1]  [1-arg, auth-bound]
    -- =====================================================================
    PERFORM public.go_live(v_g_main);

    SELECT status, version INTO v_status, v_version
      FROM public.gathering WHERE id = v_g_main;
    IF v_status = 'LIVE' THEN RAISE NOTICE '[PASS][4.1] go_live -> status=LIVE';
    ELSE RAISE EXCEPTION '[FAIL][4.1] go_live -> status=% (expected LIVE)', v_status; END IF;
    IF v_version = 3 THEN RAISE NOTICE '[PASS][4.2] go_live -> version incremented (=3)';
    ELSE RAISE EXCEPTION '[FAIL][4.2] go_live -> version=% (expected 3)', v_version; END IF;

    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE aggregate_id = v_g_main AND event_type = 'GatheringWentLive';
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][4.3] GatheringWentLive event appended (=1)';
    ELSE RAISE EXCEPTION '[FAIL][4.3] GatheringWentLive events=% (expected 1)', v_cnt; END IF;

    SELECT count(*) INTO v_cnt FROM public.discovery_feed() WHERE id = v_g_main;
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][4.4] LIVE gathering visible in discovery_feed';
    ELSE RAISE EXCEPTION '[FAIL][4.4] LIVE gathering feed_hits=% (expected 1)', v_cnt; END IF;
    RAISE NOTICE '[PASS] PROOF1 — 60-second Go Live: DRAFT->PUBLISHED->LIVE, event-sourced, discoverable';

    -- =====================================================================
    -- STEP 5 — discovery_feed (no auth filter on content) [MVP PROOF 2 setup]
    -- =====================================================================
    SELECT count(*) INTO v_cnt FROM public.discovery_feed();
    IF v_cnt >= 1 THEN RAISE NOTICE '[PASS][5.1] discovery_feed returns rows (>=1)';
    ELSE RAISE EXCEPTION '[FAIL][5.1] discovery_feed rows=% (expected >=1)', v_cnt; END IF;
    SELECT count(*) INTO v_cnt FROM public.discovery_feed() WHERE id = v_g_draft;
    IF v_cnt = 0 THEN RAISE NOTICE '[PASS][5.2] discovery_feed excludes the DRAFT gathering (=0)';
    ELSE RAISE EXCEPTION '[FAIL][5.2] discovery_feed showed DRAFT (hits=%, expected 0)', v_cnt; END IF;

    -- =====================================================================
    -- STEP 6 — issue_ticket (-> ISSUED)  [MVP PROOF 3]
    --   Deprecated direct-issue path: requires p_bypass_payment=true under a
    --   service_role JWT role claim; owner_id is left NULL (comp/test fixture).
    -- =====================================================================
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    SELECT ticket_id, ticket_ref, qr_token INTO v_tid, v_tref, v_qr
      FROM public.issue_ticket(v_g_main, 'standard', 50000, 'comp_issue', true);
    PERFORM set_config('request.jwt.claim.role', NULL, true);

    SELECT status INTO v_status FROM public.ticket WHERE id = v_tid;
    IF v_status = 'ISSUED' THEN RAISE NOTICE '[PASS][6.1] issue_ticket -> status=ISSUED';
    ELSE RAISE EXCEPTION '[FAIL][6.1] issue_ticket -> status=% (expected ISSUED)', v_status; END IF;
    IF v_qr IS NOT NULL THEN RAISE NOTICE '[PASS][6.2] issue_ticket -> qr_token not null';
    ELSE RAISE EXCEPTION '[FAIL][6.2] issue_ticket -> qr_token is null'; END IF;
    IF v_tref IS NOT NULL THEN RAISE NOTICE '[PASS][6.3] issue_ticket -> ticket_ref not null';
    ELSE RAISE EXCEPTION '[FAIL][6.3] issue_ticket -> ticket_ref is null'; END IF;

    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE aggregate_id = v_tid AND event_type = 'TicketPurchased';
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][6.4] TicketPurchased event appended (=1)';
    ELSE RAISE EXCEPTION '[FAIL][6.4] TicketPurchased events=% (expected 1)', v_cnt; END IF;
    RAISE NOTICE '[PASS] PROOF3 — 3-tap ticket: ISSUED with qr_token + ticket_ref + event';

    -- =====================================================================
    -- STEP 7 — Guard tests (illegal / unauthorised transitions MUST be rejected)
    -- =====================================================================
    -- 7.1 go_live on a DRAFT gathering -> reject (state guard)
    BEGIN
        PERFORM public.go_live(v_g_draft);
        RAISE EXCEPTION '[FAIL][7.1] go_live on DRAFT SUCCEEDED (draft went live!)';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][7.1] go_live on DRAFT is rejected (state guard)';
    END;

    -- 7.2 publish by a non-organiser -> reject (ownership guard, auth.uid()-bound)
    PERFORM set_config('request.jwt.claim.sub', c_intr_auth::text, true);
    BEGIN
        PERFORM public.publish_gathering(v_g_draft);
        RAISE EXCEPTION '[FAIL][7.2] publish by non-organiser SUCCEEDED (impersonation not blocked)';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][7.2] publish by non-organiser is rejected (ownership guard)';
    END;
    PERFORM set_config('request.jwt.claim.sub', c_org_auth::text, true);  -- restore organiser

    -- 7.3 issue_ticket against a DRAFT gathering -> reject (state guard)
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    BEGIN
        PERFORM public.issue_ticket(v_g_draft, 'standard', 0, 'comp_issue', true);
        RAISE EXCEPTION '[FAIL][7.3] issue_ticket on DRAFT SUCCEEDED (ticket issued on draft!)';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][7.3] issue_ticket on DRAFT is rejected (state guard)';
    END;
    PERFORM set_config('request.jwt.claim.role', NULL, true);

    -- =====================================================================
    -- STEP 8 — RLS verification (anon role, real row filters)  [MVP PROOF 2]
    -- =====================================================================
    PERFORM set_config('request.jwt.claim.sub', NULL, true);
    EXECUTE 'SET ROLE anon';

    EXECUTE 'SELECT count(*) FROM public.gathering WHERE is_discoverable = true'
        INTO v_anon_disc;
    EXECUTE 'SELECT count(*) FROM public.gathering WHERE is_discoverable = false'
        INTO v_anon_hidden;
    EXECUTE 'SELECT count(*) FROM public.discovery_feed() WHERE id = $1'
        INTO v_anon_feed USING v_g_main;

    -- anon INSERT must be denied (no write policy + no grant). Well-formed row
    -- (ends_at supplied) so the denial is genuinely RLS/grant, not a NOT NULL trip.
    v_denied := false;
    BEGIN
        EXECUTE format(
            'INSERT INTO public.gathering (organiser_id, title, starts_at, ends_at, status, gathering_types) '
            'VALUES (%L, %L, now(), now() + interval ''4 hours'', %L, ARRAY[''concert''])',
            c_org, 'RLS breach attempt', 'DRAFT');
    EXCEPTION WHEN OTHERS THEN
        v_denied := true;
    END;

    EXECUTE 'RESET ROLE';

    IF v_anon_disc >= 1 THEN RAISE NOTICE '[PASS][8.1] anon sees discoverable rows (>=1)';
    ELSE RAISE EXCEPTION '[FAIL][8.1] anon discoverable rows=% (expected >=1)', v_anon_disc; END IF;
    IF v_anon_hidden = 0 THEN RAISE NOTICE '[PASS][8.2] anon sees ZERO non-discoverable rows (RLS hides DRAFTs)';
    ELSE RAISE EXCEPTION '[FAIL][8.2] anon saw % non-discoverable rows (RLS leak!)', v_anon_hidden; END IF;
    IF v_anon_feed = 1 THEN RAISE NOTICE '[PASS][8.3] anon reads LIVE gathering via discovery_feed (zero-login)';
    ELSE RAISE EXCEPTION '[FAIL][8.3] anon discovery_feed hits=% (expected 1)', v_anon_feed; END IF;
    IF v_denied THEN RAISE NOTICE '[PASS][8.4] anon INSERT into gathering is denied';
    ELSE RAISE EXCEPTION '[FAIL][8.4] anon INSERT into gathering SUCCEEDED (anon wrote a row!)'; END IF;
    RAISE NOTICE '[PASS] PROOF2 — zero-login discovery: anon reads LIVE feed, DRAFTs hidden, writes denied';

    -- =====================================================================
    -- STEP 9 — Event Store append-only invariant (ADR-015)
    -- =====================================================================
    v_denied := false;
    BEGIN
        UPDATE public.domain_events SET event_type = 'tampered'
         WHERE aggregate_id = v_g_main;
    EXCEPTION WHEN OTHERS THEN
        v_denied := true;
    END;
    IF v_denied THEN RAISE NOTICE '[PASS][9.1] UPDATE on domain_events is rejected (append-only)';
    ELSE RAISE EXCEPTION '[FAIL][9.1] UPDATE on domain_events SUCCEEDED (event mutated!)'; END IF;

    v_denied := false;
    BEGIN
        DELETE FROM public.domain_events WHERE aggregate_id = v_g_main;
    EXCEPTION WHEN OTHERS THEN
        v_denied := true;
    END;
    IF v_denied THEN RAISE NOTICE '[PASS][9.2] DELETE on domain_events is rejected (append-only)';
    ELSE RAISE EXCEPTION '[FAIL][9.2] DELETE on domain_events SUCCEEDED (event deleted!)'; END IF;

    RAISE NOTICE '[S004] all assertions passed — three MVP proofs hold';
END;
$$;

-- ---------------------------------------------------------------------------
-- TEARDOWN — ROLLBACK is the cleanup (see header note).
-- ---------------------------------------------------------------------------
RESET ROLE;
ROLLBACK;

\echo '--- s004 suite complete (transaction rolled back; no test data persisted) ---'
