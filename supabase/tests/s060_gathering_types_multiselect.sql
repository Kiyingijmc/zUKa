-- ============================================================================
-- S060 gathering-experiences-backend — the multi-select invariant, with teeth
--
-- WHY THIS SUITE EXISTS (RS060-F1): S060's entire deliverable is
-- "gathering_type scalar -> gathering_types TEXT[] carrying 1..6 values". The
-- ~50 pre-existing suites were mechanically rewritten 'concert' ->
-- ARRAY['concert'] — every one of them submits exactly ONE element, so not a
-- single test exercised "multi" or either bound. The capability shipped
-- unverified: drop the create_gathering guard or the table CHECK and the whole
-- suite would still pass green. This file is the enforcing test.
--
-- What it pins:
--   [1][2] multi actually works — 2- and 6-element arrays round-trip in order
--   [3][4][5] the RPC guard rejects 7, 0, and NULL (check_violation)
--   [6] the RPC guard rejects a NULL ELEMENT (RS060-F3)
--   [7][8] the TABLE CHECK bites independently of the RPC — a direct INSERT of
--          7 elements / a NULL element is rejected even when the RPC is bypassed
--          (so removing the RPC guard alone cannot silently reopen the hole)
--   [9] readers project the FULL array, not just element 1 (gathering_detail)
--   [10] the GatheringCreated payload carries the array, not a scalar
--
-- Run:
--   PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
--     -v ON_ERROR_STOP=1 -f supabase/tests/s060_gathering_types_multiselect.sql
--
-- HARD-FAIL: every assertion RAISEs EXCEPTION on defect (house convention).
-- CLEANUP: one ROLLBACK transaction IS the cleanup — append-only forbids DELETE.
-- ============================================================================

\set ON_ERROR_STOP on

BEGIN;

-- Fixed UUIDs — S060 only (6060… namespace, no overlap with other suites).
INSERT INTO auth.users (id) VALUES
    ('a0600000-0000-0000-0000-000000000060');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES ('60600000-0000-0000-0000-000000000060',
        'a0600000-0000-0000-0000-000000000060',
        'S060 Organiser', '+256700000600', true);

INSERT INTO public.venue (id, name, slug, city, country_code, is_active)
VALUES ('60600000-0000-0000-0000-0000000000c0',
        'S060 Test Venue', 'zzz-s060-multiselect-venue', 'Kampala', 'UG', true);

DO $$
DECLARE
    c_org    UUID := '60600000-0000-0000-0000-000000000060';
    c_auth   UUID := 'a0600000-0000-0000-0000-000000000060';
    c_venue  UUID := '60600000-0000-0000-0000-0000000000c0';

    v_g2     UUID;   -- 2-type gathering
    v_g6     UUID;   -- 6-type gathering (upper bound)
    v_types  TEXT[];
    v_cnt    BIGINT;
    v_denied BOOLEAN;
    v_detail TEXT[];
    v_payload JSONB;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', c_auth::text, true);

    -- ---------------------------------------------------------------------
    -- [1] MULTI actually works: a 2-element array round-trips BOTH elements.
    -- ---------------------------------------------------------------------
    v_g2 := public.create_gathering(
        c_org, c_venue, 'S060 Two Types',
        now() + interval '7 days', now() + interval '7 days' + interval '4 hours',
        ARRAY['concert','live_music'], 'physical', gen_random_uuid());

    SELECT gathering_types INTO v_types FROM public.gathering WHERE id = v_g2;
    IF v_types = ARRAY['concert','live_music'] THEN
        RAISE NOTICE '[PASS][1] 2-element array round-trips in order: %', v_types;
    ELSE
        RAISE EXCEPTION '[FAIL][1] expected {concert,live_music}, got % — multi-select does not persist', v_types;
    END IF;

    -- ---------------------------------------------------------------------
    -- [2] UPPER BOUND: 6 elements is accepted and all six survive.
    -- ---------------------------------------------------------------------
    v_g6 := public.create_gathering(
        c_org, c_venue, 'S060 Six Types',
        now() + interval '8 days', now() + interval '8 days' + interval '4 hours',
        ARRAY['concert','live_music','comedy','festival','bar','nightclub'],
        'physical', gen_random_uuid());

    SELECT gathering_types INTO v_types FROM public.gathering WHERE id = v_g6;
    IF cardinality(v_types) = 6 THEN
        RAISE NOTICE '[PASS][2] upper bound: 6 types accepted and all 6 persisted';
    ELSE
        RAISE EXCEPTION '[FAIL][2] expected cardinality 6, got % (%)', cardinality(v_types), v_types;
    END IF;

    -- ---------------------------------------------------------------------
    -- [3] OVER the bound: 7 elements rejected by the RPC guard.
    -- ---------------------------------------------------------------------
    v_denied := false;
    BEGIN
        PERFORM public.create_gathering(
            c_org, c_venue, 'S060 Seven Types',
            now() + interval '9 days', now() + interval '9 days' + interval '4 hours',
            ARRAY['a','b','c','d','e','f','g'], 'physical', gen_random_uuid());
    EXCEPTION WHEN check_violation THEN v_denied := true;
    END;
    IF v_denied THEN RAISE NOTICE '[PASS][3] 7 types rejected (check_violation)';
    ELSE RAISE EXCEPTION '[FAIL][3] 7 types ACCEPTED — the 1..6 upper bound is not enforced'; END IF;

    -- ---------------------------------------------------------------------
    -- [4] ZERO: an empty array is rejected (not silently stored as '{}').
    -- ---------------------------------------------------------------------
    v_denied := false;
    BEGIN
        PERFORM public.create_gathering(
            c_org, c_venue, 'S060 Zero Types',
            now() + interval '9 days', now() + interval '9 days' + interval '4 hours',
            ARRAY[]::text[], 'physical', gen_random_uuid());
    EXCEPTION WHEN check_violation THEN v_denied := true;
    END;
    IF v_denied THEN RAISE NOTICE '[PASS][4] empty array rejected (check_violation)';
    ELSE RAISE EXCEPTION '[FAIL][4] empty array ACCEPTED — a gathering can have no type'; END IF;

    -- ---------------------------------------------------------------------
    -- [5] NULL array rejected.
    -- ---------------------------------------------------------------------
    v_denied := false;
    BEGIN
        PERFORM public.create_gathering(
            c_org, c_venue, 'S060 Null Types',
            now() + interval '9 days', now() + interval '9 days' + interval '4 hours',
            NULL, 'physical', gen_random_uuid());
    EXCEPTION WHEN check_violation THEN v_denied := true;
    END;
    IF v_denied THEN RAISE NOTICE '[PASS][5] NULL array rejected (check_violation)';
    ELSE RAISE EXCEPTION '[FAIL][5] NULL array ACCEPTED'; END IF;

    -- ---------------------------------------------------------------------
    -- [6] RS060-F3: a NULL ELEMENT is rejected. cardinality(ARRAY[NULL]) = 1,
    --     so a count-only guard would let this phantom type through.
    -- ---------------------------------------------------------------------
    v_denied := false;
    BEGIN
        PERFORM public.create_gathering(
            c_org, c_venue, 'S060 Null Element',
            now() + interval '9 days', now() + interval '9 days' + interval '4 hours',
            ARRAY[NULL]::text[], 'physical', gen_random_uuid());
    EXCEPTION WHEN check_violation THEN v_denied := true;
    END;
    IF v_denied THEN RAISE NOTICE '[PASS][6] NULL element rejected (RS060-F3) — cardinality alone would have passed it';
    ELSE RAISE EXCEPTION '[FAIL][6] ARRAY[NULL] ACCEPTED — a gathering persists with a phantom NULL type'; END IF;

    -- ---------------------------------------------------------------------
    -- [7] TABLE-CHECK TEETH: bypass the RPC entirely. Removing the RPC guard
    --     alone must NOT reopen the hole — the constraint is the backstop.
    -- ---------------------------------------------------------------------
    v_denied := false;
    BEGIN
        INSERT INTO public.gathering
            (venue_id, organiser_id, title, starts_at, ends_at, status,
             is_discoverable, gathering_medium, gathering_types)
        VALUES (c_venue, c_org, 'S060 Direct Seven',
                now() + interval '9 days', now() + interval '9 days' + interval '4 hours',
                'DRAFT', false, 'physical', ARRAY['a','b','c','d','e','f','g']);
    EXCEPTION WHEN check_violation THEN v_denied := true;
    END;
    IF v_denied THEN RAISE NOTICE '[PASS][7] direct INSERT of 7 types rejected by gathering_types_cardinality_chk (RPC bypassed)';
    ELSE RAISE EXCEPTION '[FAIL][7] direct INSERT of 7 types ACCEPTED — the table CHECK does not bite'; END IF;

    -- ---------------------------------------------------------------------
    -- [8] TABLE-CHECK TEETH for the NULL element (RS060-F3 backstop).
    -- ---------------------------------------------------------------------
    v_denied := false;
    BEGIN
        INSERT INTO public.gathering
            (venue_id, organiser_id, title, starts_at, ends_at, status,
             is_discoverable, gathering_medium, gathering_types)
        VALUES (c_venue, c_org, 'S060 Direct Null Element',
                now() + interval '9 days', now() + interval '9 days' + interval '4 hours',
                'DRAFT', false, 'physical', ARRAY[NULL]::text[]);
    EXCEPTION WHEN check_violation THEN v_denied := true;
    END;
    IF v_denied THEN RAISE NOTICE '[PASS][8] direct INSERT of ARRAY[NULL] rejected by the CHECK (RS060-F3 backstop)';
    ELSE RAISE EXCEPTION '[FAIL][8] direct INSERT of ARRAY[NULL] ACCEPTED'; END IF;

    -- ---------------------------------------------------------------------
    -- [9] READERS PROJECT THE FULL ARRAY — not just element 1. Publish the
    --     2-type gathering (gathering_detail has a DRAFT floor) and read it back.
    -- ---------------------------------------------------------------------
    PERFORM public.publish_gathering(v_g2);

    SELECT gd.gathering_types INTO v_detail
      FROM public.gathering_detail(v_g2) gd;
    IF v_detail = ARRAY['concert','live_music'] THEN
        RAISE NOTICE '[PASS][9] gathering_detail projects the FULL array: %', v_detail;
    ELSE
        RAISE EXCEPTION '[FAIL][9] gathering_detail returned % (expected {concert,live_music}) — reader truncates or drops the array', v_detail;
    END IF;

    -- ---------------------------------------------------------------------
    -- [10] The GatheringCreated payload carries the ARRAY, not a scalar.
    -- ---------------------------------------------------------------------
    SELECT payload INTO v_payload
      FROM public.domain_events
     WHERE aggregate_id = v_g2 AND event_type = 'GatheringCreated'
     LIMIT 1;

    IF jsonb_typeof(v_payload->'gathering_types') = 'array'
       AND jsonb_array_length(v_payload->'gathering_types') = 2 THEN
        RAISE NOTICE '[PASS][10] GatheringCreated payload carries a 2-element gathering_types array';
    ELSE
        RAISE EXCEPTION '[FAIL][10] GatheringCreated payload gathering_types = % (expected a 2-element array)',
            v_payload->'gathering_types';
    END IF;

    RAISE NOTICE '[S060] all assertions passed — multi-select (1..6) is enforced at the RPC AND the table, NULL elements are rejected, readers project the full array, and the event carries it';
END $$;

ROLLBACK;

\echo '--- S060 (s060) suite complete (transaction rolled back; no test data persisted) ---'
