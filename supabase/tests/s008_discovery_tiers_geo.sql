-- =====================================================================
-- S008 (discovery-tiers-geo) — Tier creation + geo/pricing discovery suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260701090000_fn_create_tier.sql
--   20260701090001_fn_discovery_feed_tier_pricing.sql
--   20260701090002_fn_discovery_feed_nearby.sql
--
-- Posture: demo-skeptic. Every "can" gets its "cannot". Every claim is checked
-- against actual seeded rows, not just "did the function not throw".
--
-- Assertions (create_tier):
--   [1]  organiser creates a tier → returns UUID; row lands with correct fields
--   [2]  non-organiser authenticated caller → insufficient_privilege
--   [3]  anon / unauthenticated caller → insufficient_privilege
--   [4]  grant check: anon has NO EXECUTE, authenticated HAS EXECUTE
--   [5]  gathering in CANCELLED/ENDED/CLOSED → check_violation
--   [6]  negative price → check_violation; negative capacity → check_violation
--   [7]  8-tier cap: 8 succeed, 9th → check_violation
--   [8]  GatheringTierCreated domain event actually persisted after success
--
-- Assertions (discovery_feed tier pricing):
--   [9]  min_price_ugx = MIN across ACTIVE tiers; inactive-cheaper tier excluded
--   [10] min_price_ugx NULL for a discoverable gathering with zero tiers
--   [11] discovery_feed() still anon-callable with zero args (MVP Proof 2)
--
-- Assertions (discovery_feed_nearby):
--   [12] LIVE + venue → section='live_now', NOT 'ranked'
--   [13] LIVE + digital (venue_id NULL) → section='live_now', NOT 'digital_only'
--   [14] non-LIVE digital → 'digital_only' even from a far-away query point
--   [15] proximity ordering: nearer venue has strictly higher score, ranked first
--   [16] radius auto-widen: a 5-10km gathering appears when <5 exist within 5km
--   [17] min_price_ugx wired through nearby output (NULL vs actual-min)
--   [18] grant check: anon HAS EXECUTE on discovery_feed_nearby
--
-- Non-regression:
--   [19] Full chain: publish_gathering → go_live → initiate_ticket_purchase →
--        confirm_ticket_payment → create_scanner_session → check_in_ticket
--        (MVP Proofs 1+2+3) — proves S008 did not break S006/S007's flow.
--   [20] discovery_feed_nearby anon-callable end to end (MVP Proof 2, geo path)
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE: entire suite runs inside ONE ROLLBACK transaction.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXED UUIDs (suffix ...0008)
--   auth_a / person_a:  organiser of most gatherings
--   auth_b / person_b:  a different authenticated person (non-organiser)
--   venue_near / venue_far / venue_widen: geo venues at known distances from the
--     REMOTE isolated query point (-20.0 lng, 5.0 lat) used by the nearby tests.
--     near  ~1.00 km (lat 5.0090)   far ~3.98 km (lat 5.0360)   widen ~6.97 km (lat 5.0630)
--     This point is chosen far from any real seed data so the ranked-count /
--     radius-widen logic is fully controlled by THIS suite's rows.
--   venue_kla: a plain Kampala venue for the live_now / pricing gatherings.
-- =========================================================================

INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0008'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0008'),
    ('cccccccc-cccc-cccc-cccc-cccccccc0008'),
    ('dddddddd-dddd-dddd-dddd-dddddddd0008');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111110008',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0008', 'Organiser S008', '+256700000201', true),
    ('22222222-2222-2222-2222-222222220008',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0008', 'Bystander S008', '+256700000202', true),
    -- S093 fixture repair: gatherings that acquire paid exposure of their OWN
    -- (tests 7 and 19) must NOT share organiser 0008 with gathering 002's [1]
    -- paid tier — organiser 0008 already holds the one L0 concurrency slot
    -- from [1]'s registration, and neither test is testing organiser-sharing.
    ('66666666-6666-6666-6666-666666660008',
     'cccccccc-cccc-cccc-cccc-cccccccc0008', 'Organiser Cap S008', '+256700000203', true),
    ('77777777-7777-7777-7777-777777770008',
     'dddddddd-dddd-dddd-dddd-dddddddd0008', 'Organiser E2E S008', '+256700000204', true);

INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES
    ('33333333-3333-3333-3333-333333330001'::uuid, 'Venue KLA S008', 'venue-kla-s008', true,
     ST_SetSRID(ST_MakePoint(32.5825, 0.3476), 4326)::geography),
    ('33333333-3333-3333-3333-333333330002'::uuid, 'Venue Near S008', 'venue-near-s008', true,
     ST_SetSRID(ST_MakePoint(-20.0, 5.0090), 4326)::geography),
    ('33333333-3333-3333-3333-333333330003'::uuid, 'Venue Far S008', 'venue-far-s008', true,
     ST_SetSRID(ST_MakePoint(-20.0, 5.0360), 4326)::geography),
    ('33333333-3333-3333-3333-333333330004'::uuid, 'Venue Widen S008', 'venue-widen-s008', true,
     ST_SetSRID(ST_MakePoint(-20.0, 5.0630), 4326)::geography);

-- Gatherings:
--   g_price     : LIVE? no — PUBLISHED, KLA venue, discoverable — 2 active tiers + 1 inactive-cheaper (tests 9, 17)
--   g_notiers   : PUBLISHED, KLA venue, discoverable, ZERO tiers (test 10)
--   g_live_venue: LIVE, KLA venue, discoverable (test 12)
--   g_live_digi : LIVE, venue_id NULL, discoverable (test 13)
--   g_digi      : PUBLISHED, venue_id NULL, discoverable (test 14)
--   g_near      : PUBLISHED, near venue, discoverable (tests 15)
--   g_far       : PUBLISHED, far venue, discoverable (tests 15)
--   g_widen     : PUBLISHED, widen venue (5-10km), discoverable (test 16)
--   g_cancelled : CANCELLED, KLA venue (test 5 create_tier)
--   g_captest   : DRAFT, KLA venue (test 7, 8-tier cap)
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('44444444-0000-0000-0000-000000000001'::uuid,
     '33333333-3333-3333-3333-333333330001'::uuid, '11111111-1111-1111-1111-111111110008',
     'Priced S008', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'PUBLISHED', true, 'physical', ARRAY['concert']),
    ('44444444-0000-0000-0000-000000000002'::uuid,
     '33333333-3333-3333-3333-333333330001'::uuid, '11111111-1111-1111-1111-111111110008',
     'No Tiers S008', now() + interval '3 hours', now() + interval '3 hours' + interval '4 hours', 'PUBLISHED', true, 'physical', ARRAY['concert']),
    ('44444444-0000-0000-0000-000000000003'::uuid,
     '33333333-3333-3333-3333-333333330001'::uuid, '11111111-1111-1111-1111-111111110008',
     'Live Venue S008', now() + interval '1 hour', now() + interval '1 hour' + interval '4 hours', 'LIVE', true, 'physical', ARRAY['concert']),
    ('44444444-0000-0000-0000-000000000004'::uuid,
     NULL, '11111111-1111-1111-1111-111111110008',
     'Live Digital S008', now() + interval '1 hour', now() + interval '1 hour' + interval '4 hours', 'LIVE', true, 'digital', ARRAY['livestream']),
    ('44444444-0000-0000-0000-000000000005'::uuid,
     NULL, '11111111-1111-1111-1111-111111110008',
     'Digital Only S008', now() + interval '5 hours', now() + interval '5 hours' + interval '4 hours', 'PUBLISHED', true, 'digital', ARRAY['livestream']),
    ('44444444-0000-0000-0000-000000000006'::uuid,
     '33333333-3333-3333-3333-333333330002'::uuid, '11111111-1111-1111-1111-111111110008',
     'Near S008', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'PUBLISHED', true, 'physical', ARRAY['concert']),
    ('44444444-0000-0000-0000-000000000007'::uuid,
     '33333333-3333-3333-3333-333333330003'::uuid, '11111111-1111-1111-1111-111111110008',
     'Far S008', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'PUBLISHED', true, 'physical', ARRAY['concert']),
    ('44444444-0000-0000-0000-000000000008'::uuid,
     '33333333-3333-3333-3333-333333330004'::uuid, '11111111-1111-1111-1111-111111110008',
     'Widen S008', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'PUBLISHED', true, 'physical', ARRAY['concert']),
    ('44444444-0000-0000-0000-000000000009'::uuid,
     '33333333-3333-3333-3333-333333330001'::uuid, '11111111-1111-1111-1111-111111110008',
     'Cancelled S008', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'CANCELLED', false, 'physical', ARRAY['concert']),
    ('44444444-0000-0000-0000-00000000000a'::uuid,
     '33333333-3333-3333-3333-333333330001'::uuid, '66666666-6666-6666-6666-666666660008',
     -- S093 fixture repair: own organiser (not 0008) — see person-seed comment above.
     'Cap Test S008', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'DRAFT', false, 'physical', ARRAY['concert']);

-- Tiers for g_price: active 15000, active 12000, inactive 5000 (cheaper but must be excluded)
INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
VALUES
    ('55555555-0000-0000-0000-000000000001'::uuid, '44444444-0000-0000-0000-000000000001'::uuid, 'VIP',      15000, 10, true),
    ('55555555-0000-0000-0000-000000000002'::uuid, '44444444-0000-0000-0000-000000000001'::uuid, 'Standard', 12000, 20, true),
    ('55555555-0000-0000-0000-000000000003'::uuid, '44444444-0000-0000-0000-000000000001'::uuid, 'Retired',   5000, 20, false);

-- A single active tier on g_near / g_far so nearby min_price wiring (test 17) has data.
INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
VALUES
    ('55555555-0000-0000-0000-000000000004'::uuid, '44444444-0000-0000-0000-000000000006'::uuid, 'Standard', 8000, 50, true);

DO $$
DECLARE v_persons INT; v_venues INT; v_gatherings INT; v_tiers INT;
BEGIN
    SELECT count(*) INTO v_persons FROM public.person WHERE id::text LIKE '%0008';
    SELECT count(*) INTO v_venues FROM public.venue WHERE slug LIKE '%-s008';
    SELECT count(*) INTO v_gatherings FROM public.gathering WHERE title LIKE '%S008';
    SELECT count(*) INTO v_tiers FROM public.gathering_tier
        WHERE gathering_id IN (SELECT id FROM public.gathering WHERE title LIKE '%S008');
    RAISE NOTICE '[SETUP] persons=% venues=% gatherings=% tiers=% (expect 4, 4, 10, 4)',
        v_persons, v_venues, v_gatherings, v_tiers;
END $$;

-- =====================================================================
-- [1] create_tier: organiser succeeds; row lands with correct fields
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0008';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tier_id UUID; v_gid UUID; v_name TEXT; v_price BIGINT; v_cap INT;
BEGIN
    v_tier_id := public.create_tier(
        '44444444-0000-0000-0000-000000000002'::uuid, 'Early Bird', 9000, 30, gen_random_uuid()
    );
    SELECT gathering_id, tier_name, price_ugx, capacity
      INTO v_gid, v_name, v_price, v_cap
      FROM public.gathering_tier WHERE id = v_tier_id;
    IF v_tier_id IS NOT NULL
       AND v_gid = '44444444-0000-0000-0000-000000000002'::uuid
       AND v_name = 'Early Bird' AND v_price = 9000 AND v_cap = 30 THEN
        RAISE NOTICE '[PASS][1] create_tier by organiser → % (fields match: %/%/%)', v_tier_id, v_name, v_price, v_cap;
        PERFORM set_config('s008.tier1', v_tier_id::text, true);
    ELSE
        RAISE EXCEPTION '[FAIL][1] tier=% gid=% name=% price=% cap=%', v_tier_id, v_gid, v_name, v_price, v_cap;
    END IF;
END $$;

-- =====================================================================
-- [2] create_tier by a different authenticated person (non-organiser) → denied
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0008';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_tier(
        '44444444-0000-0000-0000-000000000002'::uuid, 'Rogue', 1000, 5, gen_random_uuid()
    );
    RAISE EXCEPTION '[FAIL][2] non-organiser create_tier SUCCEEDED (ownership guard broken)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][2] non-organiser create_tier raised insufficient_privilege';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- insufficient_privilege, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [3] create_tier by anon / unauthenticated → denied
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.create_tier(
        '44444444-0000-0000-0000-000000000002'::uuid, 'Anon Rogue', 1000, 5, gen_random_uuid()
    );
    RAISE EXCEPTION '[FAIL][3] anon create_tier SUCCEEDED (must be denied)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][3] anon create_tier denied (insufficient_privilege)';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- insufficient_privilege, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [4] grant check: anon has NO EXECUTE; authenticated HAS EXECUTE
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    SELECT has_function_privilege('anon',
        'public.create_tier(uuid,text,bigint,int,uuid,int)', 'EXECUTE') INTO v_anon;
    SELECT has_function_privilege('authenticated',
        'public.create_tier(uuid,text,bigint,int,uuid,int)', 'EXECUTE') INTO v_auth;
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][4] anon EXECUTE=false, authenticated EXECUTE=true (grants correct)';
    ELSE
        RAISE EXCEPTION '[FAIL][4] anon=% authenticated=% (expected false, true)', v_anon, v_auth;
    END IF;
END $$;

-- =====================================================================
-- [5] create_tier on a dead gathering → check_violation, for ALL THREE dead
--     states (CANCELLED, ENDED, CLOSED). The spec says all three must reject;
--     a skeptic proves all three, not just one. g_cancelled starts CANCELLED;
--     we flip its status (as postgres, inside the tx) to ENDED then CLOSED and
--     re-check each. All flips roll back with the suite.
-- =====================================================================
DO $$
DECLARE
    st TEXT;
    v_cancelled BOOLEAN := false;
    v_ended     BOOLEAN := false;
    v_closed    BOOLEAN := false;
BEGIN
    FOREACH st IN ARRAY ARRAY['CANCELLED','ENDED','CLOSED'] LOOP
        -- flip status as postgres (owner, bypasses the state machine RPCs)
        RESET ROLE;
        UPDATE public.gathering SET status = st
            WHERE id = '44444444-0000-0000-0000-000000000009'::uuid;
        -- attempt create_tier as the organiser
        SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0008';
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM public.create_tier(
                '44444444-0000-0000-0000-000000000009'::uuid, 'Too Late ' || st, 5000, 10, gen_random_uuid()
            );
            -- if we get here, the guard failed for this state
            RESET ROLE;
            RAISE EXCEPTION '[FAIL][5] create_tier on % SUCCEEDED (state guard broken)', st;
        EXCEPTION WHEN check_violation THEN
            IF st = 'CANCELLED' THEN v_cancelled := true;
            ELSIF st = 'ENDED'   THEN v_ended := true;
            ELSE                      v_closed := true;
            END IF;
        -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
        -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
        -- check_violation, so it too propagates and aborts the suite.
        END;
        RESET ROLE;
    END LOOP;

    IF v_cancelled AND v_ended AND v_closed THEN
        RAISE NOTICE '[PASS][5] create_tier rejects ALL dead states with check_violation (CANCELLED, ENDED, CLOSED)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] cancelled=% ended=% closed=% (expected all true)', v_cancelled, v_ended, v_closed;
    END IF;
END $$;

-- =====================================================================
-- [6] negative price → check_violation; negative capacity → check_violation
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0008';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_price_ok BOOLEAN := false; v_cap_ok BOOLEAN := false;
BEGIN
    BEGIN
        PERFORM public.create_tier('44444444-0000-0000-0000-000000000002'::uuid, 'NegPrice', -1, 10, gen_random_uuid());
    EXCEPTION WHEN check_violation THEN v_price_ok := true;
              WHEN OTHERS THEN RAISE EXCEPTION '[FAIL][6a] neg price raised % (%) — expected check_violation', SQLSTATE, SQLERRM;
    END;
    BEGIN
        PERFORM public.create_tier('44444444-0000-0000-0000-000000000002'::uuid, 'NegCap', 1000, -5, gen_random_uuid());
    EXCEPTION WHEN check_violation THEN v_cap_ok := true;
              WHEN OTHERS THEN RAISE EXCEPTION '[FAIL][6b] neg cap raised % (%) — expected check_violation', SQLSTATE, SQLERRM;
    END;
    IF v_price_ok AND v_cap_ok THEN
        RAISE NOTICE '[PASS][6] negative price AND negative capacity both raise check_violation';
    ELSE
        RAISE EXCEPTION '[FAIL][6] price_rejected=% cap_rejected=% (expected both true)', v_price_ok, v_cap_ok;
    END IF;
END $$;

-- =====================================================================
-- [7] 8-tier cap: g_captest starts with 0 tiers. Create 8, expect the 9th to fail.
-- g_captest's organiser is the dedicated 'cccccccc'/0008-Cap person (S093 fixture
-- repair) so this loop's own paid potential is gated purely on the 8-tier cap,
-- not on organiser 0008's [1] concurrency slot.
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0008';
SET LOCAL ROLE authenticated;
DO $$
DECLARE i INT; v_ok INT := 0; v_ninth_blocked BOOLEAN := false;
BEGIN
    FOR i IN 1..8 LOOP
        PERFORM public.create_tier(
            '44444444-0000-0000-0000-00000000000a'::uuid, 'Tier ' || i, 1000 * i, 10, gen_random_uuid()
        );
        v_ok := v_ok + 1;
    END LOOP;
    BEGIN
        PERFORM public.create_tier('44444444-0000-0000-0000-00000000000a'::uuid, 'Tier 9', 9000, 10, gen_random_uuid());
        RAISE EXCEPTION '[FAIL][7] 9th tier SUCCEEDED (cap not enforced)';
    EXCEPTION WHEN check_violation THEN
        v_ninth_blocked := true;
    END;
    IF v_ok = 8 AND v_ninth_blocked THEN
        RAISE NOTICE '[PASS][7] 8 tiers created, 9th blocked with check_violation (cap enforced)';
    ELSE
        RAISE EXCEPTION '[FAIL][7] created=% ninth_blocked=% (expected 8, true)', v_ok, v_ninth_blocked;
    END IF;
END $$;

-- =====================================================================
-- [8] GatheringTierCreated event actually persisted for the [1] tier
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_events INT; v_agg_type TEXT; v_payload_price BIGINT;
BEGIN
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE event_type = 'GatheringTierCreated'
          AND aggregate_id = current_setting('s008.tier1')::uuid;
    SELECT aggregate_type, (payload->>'price_ugx')::bigint
      INTO v_agg_type, v_payload_price
      FROM public.domain_events
        WHERE event_type = 'GatheringTierCreated'
          AND aggregate_id = current_setting('s008.tier1')::uuid;
    IF v_events = 1 AND v_agg_type = 'GatheringTier' AND v_payload_price = 9000 THEN
        RAISE NOTICE '[PASS][8] GatheringTierCreated persisted (aggregate_type=GatheringTier, payload price=9000)';
    ELSE
        RAISE EXCEPTION '[FAIL][8] events=% aggregate_type=% payload_price=%', v_events, v_agg_type, v_payload_price;
    END IF;
END $$;

-- =====================================================================
-- [9] discovery_feed min_price_ugx = MIN across ACTIVE tiers;
--     inactive cheaper tier (5000) excluded → expect 12000 for g_price.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_min BIGINT;
BEGIN
    SELECT min_price_ugx INTO v_min FROM public.discovery_feed(50, 0)
        WHERE id = '44444444-0000-0000-0000-000000000001'::uuid;
    IF v_min = 12000 THEN
        RAISE NOTICE '[PASS][9] min_price_ugx=12000 (min of active 15000/12000; inactive 5000 excluded)';
    ELSE
        RAISE EXCEPTION '[FAIL][9] min_price_ugx=% (expected 12000 — if 5000, inactive tier leaked into MIN)', v_min;
    END IF;
END $$;

-- =====================================================================
-- [10] discovery_feed min_price_ugx NULL for a discoverable zero-tier gathering.
--      NOTE: [1] added a tier to g_notiers, so use g_far... no — g_far has a tier.
--      Use a fresh discoverable gathering with no tiers created in setup for this.
-- =====================================================================
RESET ROLE;
DO $$
BEGIN
    INSERT INTO public.gathering
        (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
    VALUES
        ('44444444-0000-0000-0000-00000000000b'::uuid,
         '33333333-3333-3333-3333-333333330001'::uuid, '11111111-1111-1111-1111-111111110008',
         'Zero Tier S008', now() + interval '6 hours', now() + interval '6 hours' + interval '4 hours', 'PUBLISHED', true, 'physical', ARRAY['concert']);
END $$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_min BIGINT; v_rows INT;
BEGIN
    SELECT count(*), min(min_price_ugx) INTO v_rows, v_min
      FROM public.discovery_feed(50, 0)
        WHERE id = '44444444-0000-0000-0000-00000000000b'::uuid;
    IF v_rows = 1 AND v_min IS NULL THEN
        RAISE NOTICE '[PASS][10] zero-tier discoverable gathering → min_price_ugx NULL (price TBA, not 0)';
    ELSE
        RAISE EXCEPTION '[FAIL][10] rows=% min_price=% (expected 1 row, NULL price)', v_rows, v_min;
    END IF;
END $$;

-- =====================================================================
-- [11] discovery_feed() still callable by anon with zero args (MVP Proof 2)
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.discovery_feed();
    IF v_count >= 1 THEN
        RAISE NOTICE '[PASS][11] discovery_feed() zero-arg anon → % rows (MVP Proof 2 unbroken)', v_count;
    ELSE
        RAISE EXCEPTION '[FAIL][11] discovery_feed() returned % rows (expected >= 1)', v_count;
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][11] discovery_feed() raised for anon: % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- [12] discovery_feed_nearby: LIVE + venue → section='live_now', not 'ranked'
--      Query from the KLA venue point.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_section TEXT; v_is_live BOOLEAN;
BEGIN
    SELECT section, is_live INTO v_section, v_is_live
      FROM public.discovery_feed_nearby(0.3476, 32.5825, 50)
        WHERE id = '44444444-0000-0000-0000-000000000003'::uuid;
    IF v_section = 'live_now' AND v_is_live = true THEN
        RAISE NOTICE '[PASS][12] LIVE venue gathering → section=live_now, is_live=true';
    ELSE
        RAISE EXCEPTION '[FAIL][12] section=% is_live=% (expected live_now, true)', v_section, v_is_live;
    END IF;
END $$;

-- =====================================================================
-- [13] discovery_feed_nearby: LIVE + digital (venue NULL) → live_now, NOT digital_only
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_section TEXT;
BEGIN
    SELECT section INTO v_section
      FROM public.discovery_feed_nearby(0.3476, 32.5825, 50)
        WHERE id = '44444444-0000-0000-0000-000000000004'::uuid;
    IF v_section = 'live_now' THEN
        RAISE NOTICE '[PASS][13] LIVE digital gathering → live_now (live outranks digital)';
    ELSE
        RAISE EXCEPTION '[FAIL][13] section=% (expected live_now; digital_only would be the bug)', v_section;
    END IF;
END $$;

-- =====================================================================
-- [14] discovery_feed_nearby: non-LIVE digital → digital_only even from a far
--      query point (digital is never radius-filtered). Query from the remote
--      isolated point, nowhere near Kampala — it must still appear.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_section TEXT; v_dist DOUBLE PRECISION;
BEGIN
    SELECT section, distance_km INTO v_section, v_dist
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
        WHERE id = '44444444-0000-0000-0000-000000000005'::uuid;
    IF v_section = 'digital_only' AND v_dist IS NULL THEN
        RAISE NOTICE '[PASS][14] non-LIVE digital → digital_only from a remote point (never radius-filtered); distance NULL';
    ELSE
        RAISE EXCEPTION '[FAIL][14] section=% distance_km=% (expected digital_only, NULL)', v_section, v_dist;
    END IF;
END $$;

-- =====================================================================
-- [15] Proximity ordering: near (~1km) vs far (~3.98km) from the remote point,
--      both PUBLISHED, similar starts_at → nearer must have strictly higher
--      score AND come first among ranked rows.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE
    v_near_score DOUBLE PRECISION; v_far_score DOUBLE PRECISION;
    v_near_dist DOUBLE PRECISION; v_far_dist DOUBLE PRECISION;
    v_first_id UUID;
BEGIN
    SELECT score, distance_km INTO v_near_score, v_near_dist
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
        WHERE id = '44444444-0000-0000-0000-000000000006'::uuid;
    SELECT score, distance_km INTO v_far_score, v_far_dist
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
        WHERE id = '44444444-0000-0000-0000-000000000007'::uuid;
    -- first ranked row overall
    SELECT id INTO v_first_id FROM public.discovery_feed_nearby(5.0, -20.0, 50)
        WHERE section = 'ranked' ORDER BY score DESC LIMIT 1;

    IF v_near_score > v_far_score
       AND v_near_dist < v_far_dist
       AND v_first_id = '44444444-0000-0000-0000-000000000006'::uuid THEN
        RAISE NOTICE '[PASS][15] near score % > far score % (dist %km < %km); near ranks first',
            round(v_near_score::numeric,4), round(v_far_score::numeric,4),
            round(v_near_dist::numeric,2), round(v_far_dist::numeric,2);
    ELSE
        RAISE EXCEPTION '[FAIL][15] near_score=% far_score=% near_dist=% far_dist=% first_ranked=%',
            v_near_score, v_far_score, v_near_dist, v_far_dist, v_first_id;
    END IF;
END $$;

-- =====================================================================
-- [16] Radius auto-widen: from the remote point, within 5km there are only
--      near(~1km) + far(~3.98km) = 2 ranked-eligible (< 5), so the function
--      widens to 10km and g_widen (~6.97km) must appear. Its distance_km must
--      be non-NULL and ~6.97.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_present INT; v_dist DOUBLE PRECISION;
BEGIN
    SELECT count(*), max(distance_km) INTO v_present, v_dist
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
        WHERE id = '44444444-0000-0000-0000-000000000008'::uuid AND section = 'ranked';
    IF v_present = 1 AND v_dist > 6.5 AND v_dist < 7.5 THEN
        RAISE NOTICE '[PASS][16] widen fired: 5-10km gathering appears in ranked at distance ~%km', round(v_dist::numeric,2);
    ELSE
        RAISE EXCEPTION '[FAIL][16] present=% distance_km=% (expected 1 row, ~6.97km — widen may not have fired)', v_present, v_dist;
    END IF;
END $$;

-- =====================================================================
-- [17] min_price_ugx wired through discovery_feed_nearby: g_near has an active
--      8000 tier → expect 8000; g_far has none → NULL.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_near_min BIGINT; v_far_min BIGINT; v_far_rows INT;
BEGIN
    SELECT min_price_ugx INTO v_near_min
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
        WHERE id = '44444444-0000-0000-0000-000000000006'::uuid;
    SELECT count(*), min(min_price_ugx) INTO v_far_rows, v_far_min
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
        WHERE id = '44444444-0000-0000-0000-000000000007'::uuid;
    IF v_near_min = 8000 AND v_far_rows = 1 AND v_far_min IS NULL THEN
        RAISE NOTICE '[PASS][17] nearby min_price_ugx wired: near=8000, far=NULL (no tiers)';
    ELSE
        RAISE EXCEPTION '[FAIL][17] near_min=% far_rows=% far_min=% (expected 8000, 1, NULL)', v_near_min, v_far_rows, v_far_min;
    END IF;
END $$;

-- =====================================================================
-- [18] grant check: anon HAS EXECUTE on discovery_feed_nearby
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    SELECT has_function_privilege('anon',
        'public.discovery_feed_nearby(double precision,double precision,int)', 'EXECUTE') INTO v_anon;
    SELECT has_function_privilege('authenticated',
        'public.discovery_feed_nearby(double precision,double precision,int)', 'EXECUTE') INTO v_auth;
    IF v_anon = true AND v_auth = true THEN
        RAISE NOTICE '[PASS][18] anon AND authenticated have EXECUTE on discovery_feed_nearby (zero-login geo)';
    ELSE
        RAISE EXCEPTION '[FAIL][18] anon=% authenticated=% (expected both true)', v_anon, v_auth;
    END IF;
END $$;

-- =====================================================================
-- [19] Full-chain non-regression: publish → go_live → initiate_ticket_purchase →
--      confirm_ticket_payment → create_scanner_session → check_in_ticket.
--      Uses create_tier (S008) to build the tier, proving the new RPC feeds the
--      existing purchase flow untouched.
-- =====================================================================
RESET ROLE;
DO $$
BEGIN
    INSERT INTO public.gathering
        (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
    VALUES
        ('44444444-0000-0000-0000-00000000000c'::uuid,
         '33333333-3333-3333-3333-333333330001'::uuid, '77777777-7777-7777-7777-777777770008',
         -- S093 fixture repair: own organiser (not 0008) — organiser 0008 already
         -- holds its one L0 concurrency slot from [1]'s registration on gathering
         -- 002, and this e2e chain is not testing organiser-sharing either.
         'E2E Proof S008', now() + interval '4 hours', now() + interval '4 hours' + interval '4 hours', 'DRAFT', false, 'physical', ARRAY['concert']);
    RAISE NOTICE '[SETUP][19] fresh DRAFT gathering for e2e proof';
END $$;

-- organiser builds a tier via the NEW create_tier RPC
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0008';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tier UUID;
BEGIN
    v_tier := public.create_tier('44444444-0000-0000-0000-00000000000c'::uuid, 'Standard', 20000, 10, gen_random_uuid());
    PERFORM set_config('s008.e2e_tier', v_tier::text, true);
    PERFORM public.publish_gathering('44444444-0000-0000-0000-00000000000c'::uuid);
    PERFORM public.go_live('44444444-0000-0000-0000-00000000000c'::uuid);
    RAISE NOTICE '[PASS][19a] create_tier + publish_gathering + go_live succeeded (MVP Proof 1)';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][19a] raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- buyer initiates purchase
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0008';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref
      FROM public.initiate_ticket_purchase(
          '44444444-0000-0000-0000-00000000000c'::uuid,
          current_setting('s008.e2e_tier')::uuid
      );
    PERFORM set_config('s008.e2e_ticket', v_tid::text, true);
    PERFORM set_config('s008.e2e_txref', v_txref, true);
    RAISE NOTICE '[PASS][19b] initiate_ticket_purchase succeeded (MVP Proof 3 step 1)';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][19b] raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- webhook (superuser stand-in for service_role) confirms payment
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_qr UUID;
BEGIN
    SELECT status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s008.e2e_txref'), 'flw-s008-e2e', 'successful', 20000, 'UGX'
    );
    SELECT qr_token INTO v_qr FROM public.ticket WHERE id = current_setting('s008.e2e_ticket')::uuid;
    IF v_status = 'ISSUED' AND v_qr IS NOT NULL THEN
        PERFORM set_config('s008.e2e_qr', v_qr::text, true);
        RAISE NOTICE '[PASS][19c] confirm_ticket_payment → ISSUED (MVP Proof 3 step 2)';
    ELSE
        RAISE EXCEPTION '[FAIL][19c] status=% qr=%', v_status, v_qr;
    END IF;
END $$;

-- organiser opens scanner session
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0008';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_scanner_session('44444444-0000-0000-0000-00000000000c'::uuid, '246810');
    RAISE NOTICE '[PASS][19d] create_scanner_session succeeded';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][19d] raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- anon scanner checks in
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT ticket_id INTO v_tid
      FROM public.check_in_ticket(current_setting('s008.e2e_qr')::uuid, '246810');
    IF v_tid IS NOT NULL THEN
        RAISE NOTICE '[PASS][19e] check_in_ticket succeeded — full loop ✓ (MVP Proofs 1+2+3 non-regression)';
    ELSE
        RAISE EXCEPTION '[FAIL][19e] check_in_ticket returned NULL';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][19e] raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- [20] discovery_feed_nearby anon-callable end to end (MVP Proof 2, geo path)
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.discovery_feed_nearby(0.3476, 32.5825, 50);
    IF v_count >= 1 THEN
        RAISE NOTICE '[PASS][20] discovery_feed_nearby anon → % rows (zero-login geo discovery ✓)', v_count;
    ELSE
        RAISE EXCEPTION '[FAIL][20] discovery_feed_nearby returned % rows (expected >= 1)', v_count;
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][20] discovery_feed_nearby raised for anon: % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S008 suite complete (transaction rolled back; no test data persisted) ---'
