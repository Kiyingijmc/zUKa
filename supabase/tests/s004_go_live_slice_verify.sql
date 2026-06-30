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
--
-- Run:
--   PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
--     -v ON_ERROR_STOP=1 -f supabase/tests/s004_go_live_slice_verify.sql
--
-- Cleanup posture: per-run gathering + ticket rows are deleted at the end.
-- The sentinel person + venue rows (fixed UUIDs) are RETAINED on purpose: the
-- append-only Event Store holds permanent FK references (domain_events.recorded_by
-- -> person.id), so the test person can never be deleted. Reruns are idempotent
-- (ON CONFLICT DO NOTHING). Test domain_events rows remain — that is the invariant.
-- ============================================================================

\set QUIET on
\pset pager off
\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- Result sink + assertion helper (temp, session-scoped, postgres-owned).
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS _tr;
CREATE TEMP TABLE _tr (
    seq     SERIAL,
    name    TEXT,
    passed  BOOLEAN,
    detail  TEXT
);

CREATE OR REPLACE FUNCTION pg_temp._assert(p_name TEXT, p_cond BOOLEAN, p_detail TEXT DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $fn$
BEGIN
    INSERT INTO _tr(name, passed, detail) VALUES (p_name, p_cond, p_detail);
    IF p_cond THEN
        RAISE NOTICE 'PASS  %', p_name;
    ELSE
        RAISE WARNING 'FAIL  %  (actual: %)', p_name, COALESCE(p_detail, '<null>');
    END IF;
END;
$fn$;

-- ---------------------------------------------------------------------------
-- Setup: sentinel organiser + venue (fixed UUIDs, idempotent).
-- ---------------------------------------------------------------------------
INSERT INTO public.person (id, display_name, identity_level, verification_level)
VALUES ('00000000-0000-0000-0000-0000000004a1', 'S004 Test Organiser', 0, 0)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.venue (id, name, slug, city, country_code, is_active)
VALUES ('00000000-0000-0000-0000-0000000004b1', 'S004 Test Venue',
        'zzz-s004-test-venue', 'Kampala', 'UG', true)
ON CONFLICT (id) DO NOTHING;

-- ---------------------------------------------------------------------------
-- Master verification block.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    c_org    UUID := '00000000-0000-0000-0000-0000000004a1';
    c_venue  UUID := '00000000-0000-0000-0000-0000000004b1';
    c_wrong  UUID := gen_random_uuid();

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
    v_threw        BOOLEAN;
BEGIN
    -- =====================================================================
    -- STEP 2 — create_gathering (DRAFT)
    -- =====================================================================
    SELECT public.create_gathering(
        c_org, c_venue, 'S004 Skyline Live',
        now() + interval '7 days', 'concert', 'physical'
    ) INTO v_g_main;

    SELECT status, is_discoverable INTO v_status, v_disc
      FROM public.gathering WHERE id = v_g_main;
    PERFORM pg_temp._assert('2.1 create -> status=DRAFT',
        v_status = 'DRAFT', v_status);
    PERFORM pg_temp._assert('2.2 create -> is_discoverable=false',
        v_disc = false, v_disc::text);

    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE aggregate_id = v_g_main AND event_type = 'GatheringCreated';
    PERFORM pg_temp._assert('2.3 GatheringCreated event appended (=1)',
        v_cnt = 1, v_cnt::text);

    -- A second gathering left in DRAFT: negative-path + RLS hidden-row fixture.
    SELECT public.create_gathering(
        c_org, c_venue, 'S004 Hidden Draft',
        now() + interval '9 days', 'comedy', 'physical'
    ) INTO v_g_draft;

    -- =====================================================================
    -- STEP 3 — publish_gathering (DRAFT -> PUBLISHED)
    -- =====================================================================
    PERFORM public.publish_gathering(v_g_main, c_org);

    SELECT status, is_discoverable, version INTO v_status, v_disc, v_version
      FROM public.gathering WHERE id = v_g_main;
    PERFORM pg_temp._assert('3.1 publish -> status=PUBLISHED',
        v_status = 'PUBLISHED', v_status);
    PERFORM pg_temp._assert('3.2 publish -> is_discoverable=true',
        v_disc = true, v_disc::text);
    PERFORM pg_temp._assert('3.3 publish -> version incremented (=2)',
        v_version = 2, v_version::text);

    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE aggregate_id = v_g_main AND event_type = 'GatheringPublished';
    PERFORM pg_temp._assert('3.4 GatheringPublished event appended (=1)',
        v_cnt = 1, v_cnt::text);

    -- =====================================================================
    -- STEP 4 — go_live (PUBLISHED -> LIVE)  [MVP PROOF 1]
    -- =====================================================================
    PERFORM public.go_live(v_g_main, c_org);

    SELECT status, version INTO v_status, v_version
      FROM public.gathering WHERE id = v_g_main;
    PERFORM pg_temp._assert('4.1 go_live -> status=LIVE',
        v_status = 'LIVE', v_status);
    PERFORM pg_temp._assert('4.2 go_live -> version incremented (=3)',
        v_version = 3, v_version::text);

    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE aggregate_id = v_g_main AND event_type = 'GatheringWentLive';
    PERFORM pg_temp._assert('4.3 GatheringWentLive event appended (=1)',
        v_cnt = 1, v_cnt::text);

    SELECT count(*) INTO v_cnt FROM public.discovery_feed() WHERE id = v_g_main;
    PERFORM pg_temp._assert('4.4 PROOF1 LIVE gathering visible in discovery_feed',
        v_cnt = 1, v_cnt::text);
    PERFORM pg_temp._assert('PROOF1',
        v_status = 'LIVE' AND v_cnt = 1,
        format('status=%s feed_hits=%s', v_status, v_cnt));

    -- =====================================================================
    -- STEP 5 — discovery_feed (no auth context) [MVP PROOF 2 setup]
    -- =====================================================================
    SELECT count(*) INTO v_cnt FROM public.discovery_feed();
    PERFORM pg_temp._assert('5.1 discovery_feed returns rows (>=1)',
        v_cnt >= 1, v_cnt::text);
    SELECT count(*) INTO v_cnt FROM public.discovery_feed() WHERE id = v_g_draft;
    PERFORM pg_temp._assert('5.2 discovery_feed excludes the DRAFT gathering (=0)',
        v_cnt = 0, v_cnt::text);

    -- =====================================================================
    -- STEP 6 — issue_ticket (-> ISSUED)  [MVP PROOF 3]
    -- =====================================================================
    SELECT ticket_id, ticket_ref, qr_token INTO v_tid, v_tref, v_qr
      FROM public.issue_ticket(v_g_main, c_org, 'standard', 50000, 'purchase');

    SELECT status INTO v_status FROM public.ticket WHERE id = v_tid;
    PERFORM pg_temp._assert('6.1 issue_ticket -> status=ISSUED',
        v_status = 'ISSUED', v_status);
    PERFORM pg_temp._assert('6.2 issue_ticket -> qr_token not null',
        v_qr IS NOT NULL, COALESCE(v_qr::text, '<null>'));
    PERFORM pg_temp._assert('6.3 issue_ticket -> ticket_ref not null',
        v_tref IS NOT NULL, COALESCE(v_tref, '<null>'));

    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE aggregate_id = v_tid AND event_type = 'TicketPurchased';
    PERFORM pg_temp._assert('6.4 TicketPurchased event appended (=1)',
        v_cnt = 1, v_cnt::text);
    PERFORM pg_temp._assert('PROOF3',
        v_status = 'ISSUED' AND v_qr IS NOT NULL AND v_tref IS NOT NULL AND v_cnt = 1,
        format('status=%s ref=%s qr=%s event=%s', v_status, v_tref, v_qr, v_cnt));

    -- =====================================================================
    -- STEP 7 — Guard tests (illegal transitions MUST be rejected)
    -- =====================================================================
    -- 7.1 go_live on a DRAFT gathering -> reject
    v_threw := false;
    BEGIN
        PERFORM public.go_live(v_g_draft, c_org);
    EXCEPTION WHEN OTHERS THEN
        v_threw := true;
    END;
    PERFORM pg_temp._assert('7.1 go_live on DRAFT is rejected', v_threw,
        CASE WHEN v_threw THEN 'raised' ELSE 'NO ERROR — draft went live!' END);

    -- 7.2 publish with wrong organiser_id -> reject
    v_threw := false;
    BEGIN
        PERFORM public.publish_gathering(v_g_draft, c_wrong);
    EXCEPTION WHEN OTHERS THEN
        v_threw := true;
    END;
    PERFORM pg_temp._assert('7.2 publish with wrong organiser is rejected', v_threw,
        CASE WHEN v_threw THEN 'raised' ELSE 'NO ERROR — non-organiser published!' END);

    -- 7.3 issue_ticket against a DRAFT gathering -> reject
    v_threw := false;
    BEGIN
        PERFORM public.issue_ticket(v_g_draft, c_org, 'standard', 0, 'purchase');
    EXCEPTION WHEN OTHERS THEN
        v_threw := true;
    END;
    PERFORM pg_temp._assert('7.3 issue_ticket on DRAFT is rejected', v_threw,
        CASE WHEN v_threw THEN 'raised' ELSE 'NO ERROR — ticket issued on draft!' END);

    -- =====================================================================
    -- STEP 8 — RLS verification (anon role, real row filters)
    -- =====================================================================
    EXECUTE 'SET ROLE anon';

    EXECUTE 'SELECT count(*) FROM public.gathering WHERE is_discoverable = true'
        INTO v_anon_disc;
    EXECUTE 'SELECT count(*) FROM public.gathering WHERE is_discoverable = false'
        INTO v_anon_hidden;
    EXECUTE 'SELECT count(*) FROM public.discovery_feed() WHERE id = $1'
        INTO v_anon_feed USING v_g_main;

    -- anon INSERT must be denied (no write policy + no grant).
    v_denied := false;
    BEGIN
        EXECUTE format(
            'INSERT INTO public.gathering (organiser_id, title, starts_at, status) '
            'VALUES (%L, %L, now(), %L)', c_org, 'RLS breach attempt', 'DRAFT');
    EXCEPTION WHEN OTHERS THEN
        v_denied := true;
    END;

    EXECUTE 'RESET ROLE';

    PERFORM pg_temp._assert('8.1 anon sees discoverable rows (>=1)',
        v_anon_disc >= 1, v_anon_disc::text);
    PERFORM pg_temp._assert('8.2 anon sees ZERO non-discoverable rows (RLS hides DRAFTs)',
        v_anon_hidden = 0, v_anon_hidden::text);
    PERFORM pg_temp._assert('8.3 PROOF2 anon reads LIVE gathering via discovery_feed (zero-login)',
        v_anon_feed = 1, v_anon_feed::text);
    PERFORM pg_temp._assert('8.4 anon INSERT into gathering is denied',
        v_denied, CASE WHEN v_denied THEN 'denied' ELSE 'NO ERROR — anon wrote a row!' END);
    PERFORM pg_temp._assert('PROOF2',
        v_anon_disc >= 1 AND v_anon_hidden = 0 AND v_anon_feed = 1 AND v_denied,
        format('disc=%s hidden=%s feed=%s insert_denied=%s',
               v_anon_disc, v_anon_hidden, v_anon_feed, v_denied));

    -- =====================================================================
    -- STEP 9 — Event Store append-only invariant (ADR-015)
    -- =====================================================================
    v_threw := false;
    BEGIN
        UPDATE public.domain_events SET event_type = 'tampered'
         WHERE aggregate_id = v_g_main;
    EXCEPTION WHEN OTHERS THEN
        v_threw := true;
    END;
    PERFORM pg_temp._assert('9.1 UPDATE on domain_events is rejected (append-only)',
        v_threw, CASE WHEN v_threw THEN 'raised' ELSE 'NO ERROR — event mutated!' END);

    v_threw := false;
    BEGIN
        DELETE FROM public.domain_events WHERE aggregate_id = v_g_main;
    EXCEPTION WHEN OTHERS THEN
        v_threw := true;
    END;
    PERFORM pg_temp._assert('9.2 DELETE on domain_events is rejected (append-only)',
        v_threw, CASE WHEN v_threw THEN 'raised' ELSE 'NO ERROR — event deleted!' END);

    -- =====================================================================
    -- CLEANUP — per-run rows (ticket -> gathering). Sentinels + events retained.
    -- =====================================================================
    DELETE FROM public.ticket   WHERE gathering_id IN (v_g_main, v_g_draft);
    DELETE FROM public.gathering WHERE id IN (v_g_main, v_g_draft);

    RAISE NOTICE 'cleanup: deleted per-run ticket + gathering rows for % and %',
        v_g_main, v_g_draft;
END;
$$;

-- ---------------------------------------------------------------------------
-- Detailed results table.
-- ---------------------------------------------------------------------------
\set QUIET off
\echo ''
\echo '================ DETAILED ASSERTIONS ================'
SELECT seq,
       CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result,
       name,
       CASE WHEN passed THEN '' ELSE COALESCE(detail, '<null>') END AS actual_if_fail
  FROM _tr
 WHERE name NOT IN ('PROOF1','PROOF2','PROOF3')
 ORDER BY seq;

-- ---------------------------------------------------------------------------
-- Summary.
-- ---------------------------------------------------------------------------
\echo ''
\echo '==================== SUMMARY ===================='
SELECT
    count(*) FILTER (WHERE passed)        AS pass,
    count(*) FILTER (WHERE NOT passed)    AS fail
  FROM _tr
 WHERE name NOT IN ('PROOF1','PROOF2','PROOF3');

\echo ''
\echo '================== MVP PROOFS ==================='
SELECT
    name AS proof,
    CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS verdict,
    detail AS evidence
  FROM _tr
 WHERE name IN ('PROOF1','PROOF2','PROOF3')
 ORDER BY name;

\echo ''
\echo '================== VERDICT ======================'
SELECT CASE
         WHEN count(*) FILTER (WHERE NOT passed) = 0
           THEN 'VERIFIED — all assertions passed; three MVP proofs hold'
         ELSE 'DEFECTS FOUND — ' || count(*) FILTER (WHERE NOT passed)::text || ' assertion(s) failed'
       END AS verdict
  FROM _tr;
