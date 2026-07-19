-- =====================================================================
-- S005 (rls-identity-layer) — RLS + auth-binding verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260630160001_rls_person.sql
--   20260630160002_rls_ticket.sql
--   20260630160003_rls_venue.sql
--   20260630160004_fn_rpc_auth_bind.sql
--   20260630160005_trust_profile.sql
--
-- Invariants asserted:
--   * Person RLS: authenticated reads/updates ONLY own row; anon denied.
--   * Ticket RLS: authenticated reads ONLY own tickets.
--   * Venue RLS: anon+authenticated read ACTIVE venues; no client writes.
--   * Trust-state non-exposure (SOUL.md red line 1): NO client role reads
--     trust_profile dimensions (REVOKE ALL + default-deny RLS).
--   * auth.uid() binding: mutating RPCs reject impersonation / no-auth.
--   * Non-regression: discovery_feed() still serves anon / no-auth.
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
-- so each assertion sets:  SET LOCAL "request.jwt.claim.sub" TO '<uuid>'
--
-- CLEANUP POSTURE — IMPORTANT:
--   The whole suite runs inside ONE transaction that is ROLLED BACK at the end.
--   This is the cleanup. DELETE-based teardown is structurally IMPOSSIBLE here:
--   seed_trust_profile() emits an append-only domain_events row whose
--   recorded_by FK pins person_a, and the event store forbids DELETE/TRUNCATE
--   (ADR-015). ROLLBACK disposes every test row — including the auth.users
--   fixtures and the append-only event — leaving zero trace even on failure.
-- =====================================================================

\set ON_ERROR_STOP on

-- Fixed UUIDs so every assertion can reference fixtures without RETURNING plumbing.
--   person_a            : 11111111-...
--   person_b            : 22222222-...
--   venue (active)      : 33333333-...
--   venue (inactive)    : 44444444-...
--   gathering (DRAFT)   : 55555555-...   organiser = person_a
--   gathering (PUBLISHED, discoverable) : 66666666-...   organiser = person_a
--   ticket (ISSUED)     : 77777777-...   owner = person_a

BEGIN;

-- ---------------------------------------------------------------------
-- SETUP (as postgres — owner + BYPASSRLS)
-- ---------------------------------------------------------------------

-- auth.users fixtures (person.auth_user_id has a FK to auth.users.id)
INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111111111',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Person A', '+256700000001', true),
    ('22222222-2222-2222-2222-222222222222',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'Person B', '+256700000002', true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES
    ('33333333-3333-3333-3333-333333333333', 'Test Venue',     'test-venue-s005',     true),
    ('44444444-4444-4444-4444-444444444444', 'Inactive Venue', 'inactive-venue-s005', false);

-- ends_at is NOT NULL since S011 (20260702120001) — supplied here so this
-- direct INSERT stays aligned with the live schema.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('55555555-5555-5555-5555-555555555555',
     '33333333-3333-3333-3333-333333333333',
     '11111111-1111-1111-1111-111111111111',
     'Draft Gathering S005', now() + interval '7 days', now() + interval '7 days' + interval '4 hours',
     'DRAFT', false, 'physical', ARRAY['concert']),
    ('66666666-6666-6666-6666-666666666666',
     '33333333-3333-3333-3333-333333333333',
     '11111111-1111-1111-1111-111111111111',
     'Published Gathering S005', now() + interval '3 days', now() + interval '3 days' + interval '4 hours',
     'PUBLISHED', true, 'physical', ARRAY['concert']);

INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status, provenance_origin, price_ugx)
VALUES
    ('77777777-7777-7777-7777-777777777777',
     '66666666-6666-6666-6666-666666666666',
     '11111111-1111-1111-1111-111111111111',
     '11111111-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 0);

-- Seed person_a's trust profile (emits append-only TrustProfileSeeded event).
SELECT public.seed_trust_profile('11111111-1111-1111-1111-111111111111') AS seeded_profile_id;

-- Confirm setup landed.
DO $$
DECLARE
    v_person INT; v_venue INT; v_gath INT; v_ticket INT; v_trust INT;
BEGIN
    SELECT count(*) INTO v_person FROM public.person
        WHERE id IN ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
    SELECT count(*) INTO v_venue  FROM public.venue
        WHERE id IN ('33333333-3333-3333-3333-333333333333','44444444-4444-4444-4444-444444444444');
    SELECT count(*) INTO v_gath   FROM public.gathering
        WHERE id IN ('55555555-5555-5555-5555-555555555555','66666666-6666-6666-6666-666666666666');
    SELECT count(*) INTO v_ticket FROM public.ticket
        WHERE id = '77777777-7777-7777-7777-777777777777';
    SELECT count(*) INTO v_trust  FROM public.trust_profile
        WHERE subject_id = '11111111-1111-1111-1111-111111111111';

    IF v_person = 2 AND v_venue = 2 AND v_gath = 2 AND v_ticket = 1 AND v_trust = 1 THEN
        RAISE NOTICE '[SETUP] OK — 2 persons, 2 venues, 2 gatherings, 1 ticket, 1 trust_profile';
    ELSE
        RAISE EXCEPTION '[SETUP][FAIL] person=% venue=% gathering=% ticket=% trust=%',
            v_person, v_venue, v_gath, v_ticket, v_trust;
    END IF;
END $$;

-- =====================================================================
-- PERSON RLS
-- =====================================================================

-- [1] authenticated person_a CAN read own row
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.person
        WHERE id = '11111111-1111-1111-1111-111111111111';
    IF v_count = 1 THEN
        RAISE NOTICE '[PASS] authenticated person_a can SELECT own row';
    ELSE
        RAISE EXCEPTION '[FAIL] authenticated person_a own row: expected 1, got %', v_count;
    END IF;
END $$;

-- [2] authenticated person_a gets 0 rows for person_b's row
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.person
        WHERE id = '22222222-2222-2222-2222-222222222222';
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS] authenticated person_a sees 0 rows for person_b (RLS hides)';
    ELSE
        RAISE EXCEPTION '[FAIL] authenticated person_a saw person_b: expected 0, got %', v_count;
    END IF;
END $$;

-- [3] anon gets 0 rows / denied on person
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.person;
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS] anon sees 0 rows from person (RLS default-deny)';
    ELSE
        RAISE EXCEPTION '[FAIL] anon saw % person rows', v_count;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS] anon denied on person (REVOKE ALL — no grant, non-exposure)';
END $$;

-- [4] authenticated person_a CAN update display_name on own row
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    UPDATE public.person SET display_name = 'Person A (edited)'
        WHERE id = '11111111-1111-1111-1111-111111111111';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 1 THEN
        RAISE NOTICE '[PASS] authenticated person_a updated display_name on own row';
    ELSE
        RAISE EXCEPTION '[FAIL] person_a own UPDATE affected % rows (expected 1)', v_count;
    END IF;
END $$;

-- [5] authenticated person_a UPDATE on person_b's row affects 0 rows
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    UPDATE public.person SET display_name = 'hacked by A'
        WHERE id = '22222222-2222-2222-2222-222222222222';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS] authenticated person_a UPDATE on person_b affected 0 rows (RLS blocks)';
    ELSE
        RAISE EXCEPTION '[FAIL] person_a UPDATE on person_b affected % rows (expected 0)', v_count;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS] authenticated person_a UPDATE on person_b denied (RLS/grant blocks)';
END $$;

-- =====================================================================
-- TICKET RLS
-- =====================================================================

-- [6] authenticated person_a CAN read own ticket
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.ticket
        WHERE owner_id = '11111111-1111-1111-1111-111111111111';
    IF v_count = 1 THEN
        RAISE NOTICE '[PASS] authenticated person_a can SELECT own ticket';
    ELSE
        RAISE EXCEPTION '[FAIL] person_a own ticket: expected 1, got %', v_count;
    END IF;
END $$;

-- [7] authenticated person_b gets 0 rows from ticket (owns none)
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.ticket;
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS] authenticated person_b sees 0 tickets (owns none)';
    ELSE
        RAISE EXCEPTION '[FAIL] person_b saw % tickets (expected 0)', v_count;
    END IF;
END $$;

-- =====================================================================
-- VENUE RLS
-- =====================================================================

-- [8] anon sees active venue
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.venue
        WHERE id = '33333333-3333-3333-3333-333333333333';
    IF v_count = 1 THEN
        RAISE NOTICE '[PASS] anon sees active venue (is_active=true)';
    ELSE
        RAISE EXCEPTION '[FAIL] anon active venue: expected 1, got %', v_count;
    END IF;
END $$;

-- [9] anon does NOT see inactive venue
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.venue
        WHERE id = '44444444-4444-4444-4444-444444444444';
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS] anon does NOT see inactive venue (is_active=false)';
    ELSE
        RAISE EXCEPTION '[FAIL] anon saw inactive venue: expected 0, got %', v_count;
    END IF;
END $$;

-- [10] authenticated sees active venue
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.venue
        WHERE id = '33333333-3333-3333-3333-333333333333';
    IF v_count = 1 THEN
        RAISE NOTICE '[PASS] authenticated sees active venue';
    ELSE
        RAISE EXCEPTION '[FAIL] authenticated active venue: expected 1, got %', v_count;
    END IF;
END $$;

-- [11] authenticated CANNOT INSERT a venue
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_denied BOOLEAN := false;
BEGIN
    BEGIN
        INSERT INTO public.venue (name, slug, is_active)
            VALUES ('Rogue Venue', 'rogue-venue-s005', true);
    EXCEPTION WHEN OTHERS THEN
        v_denied := true;   -- any block (RLS policy or missing grant) is a valid denial
    END;
    IF v_denied THEN
        RAISE NOTICE '[PASS] authenticated cannot INSERT venue (denied)';
    ELSE
        RAISE EXCEPTION '[FAIL] authenticated INSERT on venue SUCCEEDED (should be denied)';
    END IF;
END $$;

-- =====================================================================
-- TRUST PROFILE — non-exposure invariant (SOUL.md red line 1)
-- =====================================================================

-- [12] anon gets 0 rows / denied on trust_profile
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.trust_profile;
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS] anon sees 0 trust_profile rows (default-deny RLS)';
    ELSE
        RAISE EXCEPTION '[FAIL] anon saw % trust_profile rows', v_count;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS] anon denied on trust_profile (REVOKE ALL — non-exposure enforced)';
END $$;

-- [13] authenticated gets 0 rows / denied on trust_profile (even though one exists)
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.trust_profile;
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS] authenticated sees 0 trust_profile rows (default-deny RLS)';
    ELSE
        RAISE EXCEPTION '[FAIL] authenticated saw % trust_profile rows', v_count;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS] authenticated denied on trust_profile (REVOKE ALL — non-exposure enforced)';
END $$;

-- [14] authenticated CANNOT read raw dimension column (reliability)
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_val NUMERIC;
BEGIN
    SELECT reliability INTO v_val FROM public.trust_profile LIMIT 1;
    IF v_val IS NULL THEN
        RAISE NOTICE '[PASS] authenticated SELECT reliability returned no row (non-exposure)';
    ELSE
        RAISE EXCEPTION '[FAIL] authenticated READ raw trust dimension reliability=% (INVARIANT BREACH)', v_val;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS] authenticated denied reading reliability (no column grant — non-exposure)';
END $$;

-- =====================================================================
-- auth.uid() BINDING — impersonation / no-auth rejection
-- =====================================================================

-- [15] publish_gathering as person_b for person_a's gathering -> insufficient_privilege
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.publish_gathering('55555555-5555-5555-5555-555555555555');
    RAISE EXCEPTION '[FAIL] publish_gathering by non-organiser SUCCEEDED (impersonation not blocked)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS] publish_gathering by person_b on person_a gathering raised insufficient_privilege';
    -- any OTHER error propagates -> hard-fail (wrong rejection mechanism is a regression)
END $$;

-- [16] issue_ticket with no auth (anon, no jwt sub) -> insufficient_privilege
-- NOTE: since S007 REVOKE'd the deprecated issue_ticket from anon/authenticated,
-- the rejection now comes from grant-denial (anon lacks EXECUTE -> 42501) rather
-- than the in-body auth.uid() IS NULL guard. Same errcode, same intent, arguably
-- stronger: anon can't even enter the function body.
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM * FROM public.issue_ticket(
        '66666666-6666-6666-6666-666666666666', 'standard', 0::bigint, 'purchase');
    RAISE EXCEPTION '[FAIL] issue_ticket with no auth SUCCEEDED (should be denied)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS] issue_ticket with no auth raised insufficient_privilege';
    -- any OTHER error propagates -> hard-fail (wrong rejection mechanism is a regression)
END $$;

-- [17] create_gathering as person_b with p_organiser_id = person_a -> insufficient_privilege
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_gathering(
        '11111111-1111-1111-1111-111111111111',   -- p_organiser_id = person_a (impersonation)
        '33333333-3333-3333-3333-333333333333',
        'Impersonated Gathering',
        now() + interval '5 days',
        now() + interval '5 days' + interval '4 hours',   -- p_ends_at (7-arg signature since S011)
        ARRAY['concert'],
        'physical',
        gen_random_uuid());
    RAISE EXCEPTION '[FAIL] create_gathering impersonation SUCCEEDED (should be denied)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS] create_gathering by person_b as person_a raised insufficient_privilege';
    -- any OTHER error propagates -> hard-fail (wrong rejection mechanism is a regression)
END $$;

-- =====================================================================
-- NON-REGRESSION — zero-login discovery (MVP Proof 2)
-- =====================================================================

-- [18] discovery_feed() works for anon role
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.discovery_feed();
    IF v_count >= 1 THEN
        RAISE NOTICE '[PASS] discovery_feed() returns % row(s) for anon role', v_count;
    ELSE
        RAISE EXCEPTION '[FAIL] discovery_feed() returned % rows for anon (expected >= 1)', v_count;
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL] discovery_feed() raised for anon: % (%)', SQLSTATE, SQLERRM;
END $$;

-- [19] discovery_feed() returns results without auth context (no jwt sub)
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT; v_uid UUID;
BEGIN
    v_uid := auth.uid();
    SELECT count(*) INTO v_count FROM public.discovery_feed()
        WHERE id = '66666666-6666-6666-6666-666666666666';
    IF v_uid IS NULL AND v_count = 1 THEN
        RAISE NOTICE '[PASS] discovery_feed() serves PUBLISHED gathering with NO auth (auth.uid() is NULL)';
    ELSE
        RAISE EXCEPTION '[FAIL] discovery_feed() no-auth: auth.uid()=% published-visible=%', v_uid, v_count;
    END IF;
END $$;

-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------
-- [S036] seed_trust_profile is OWNER-ONLY (RNDS001 HIGH; PUBLIC leak closed by
-- 20260715100000). No client role may forge a trust_profile / TrustProfileSeeded
-- event. Effective-ACL check, never the REVOKE text (project_supabase_auto_grant).
-- ---------------------------------------------------------------------
RESET ROLE;
DO $s036$
DECLARE a bool; au bool; s bool;
BEGIN
    a  := has_function_privilege('anon',         'public.seed_trust_profile(uuid)', 'EXECUTE');
    au := has_function_privilege('authenticated', 'public.seed_trust_profile(uuid)', 'EXECUTE');
    s  := has_function_privilege('service_role',  'public.seed_trust_profile(uuid)', 'EXECUTE');
    IF a OR au OR s THEN
        RAISE EXCEPTION '[FAIL][S036] seed_trust_profile EXECUTE reachable by a client role (anon=% auth=% service_role=%) — PUBLIC leak open', a, au, s;
    END IF;
    RAISE NOTICE '[PASS][S036] seed_trust_profile owner-only (anon/auth/service_role EXECUTE denied)';
END $s036$;
-- TEARDOWN — ROLLBACK is the cleanup (see header note).
-- ---------------------------------------------------------------------
RESET ROLE;
ROLLBACK;

\echo '--- suite complete (transaction rolled back; no test data persisted) ---'
