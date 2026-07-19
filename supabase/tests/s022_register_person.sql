-- =====================================================================
-- F003 (organiser-identity-provisioning) — register_person verification suite
-- =====================================================================
-- Suite file: s022 (next-free single-suite number; the suite-file number is
--   decoupled from the session id per the repo convention — this is the FLUTTER
--   TRACK F003 build, NOT an S022/S-chain session. s021 is claimed by the parallel
--   vendor-tier reader-isolation suite). Target: local Supabase
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Migration under test:
--   20260710090000_fn_register_person.sql
--
-- Invariants asserted (PASS is a NOTICE; every FAIL RAISEs → non-zero exit):
--   [1] Effective ACL is real: anon=false, authenticated=true (non-vacuous —
--       has_function_privilege, not inferred from the REVOKE text).
--   [2] anon ROLE is denied EXECUTE (insufficient_privilege).
--   [3] No-auth caller (auth.uid() NULL) is rejected by the body guard.
--   [4] DPPA gate: consent_data_processing=false is rejected; no Person created.
--   [5] Blank display_name is rejected; no Person created.
--   [6] Happy path: exactly one Person (trimmed name, consent captured,
--       identity_level/verification_level=0), a back-linked trust_profile, and
--       exactly one PersonRegistered + one TrustProfileSeeded event.
--   [7] Idempotent: a second call returns the SAME id, mutates nothing, and
--       emits NO second Person/profile/event (no re-seed, no re-emit).
--   [8] An authenticated-ROLE caller can actually invoke it end-to-end (the
--       GRANT works for the real client role, not just for postgres).
--   [9] Integration — the F002 gap is CLOSED: create_gathering SUCCEEDS for a
--       self-registered organiser.
--  [10] Integration — create_gathering still REJECTS a caller with no Person.
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid.
--   Functional cases run as postgres (BYPASSRLS) with the sub GUC set, so the
--   assertions can inspect trust_profile + domain_events (both non-exposed to
--   client roles). Role-based ACL behaviour is asserted separately ([1],[2],[8]).
--
-- CLEANUP POSTURE: the whole suite is ONE transaction, ROLLED BACK at the end.
--   DELETE teardown is structurally impossible — register_person/seed_trust_profile
--   emit append-only domain_events (ADR-015 forbids DELETE/TRUNCATE) whose
--   recorded_by FK pins the Person. ROLLBACK disposes every row, even on failure.
-- =====================================================================

\set ON_ERROR_STOP on

-- Fixed fixtures:
--   U1 (fresh, register_person creates)     : aaaa1111-...
--   U2 (authenticated-ROLE caller test)     : bbbb2222-...
--   U3 (unprovisioned — rejection test)     : cccc3333-...
--   venue                                   : dddd4444-...

BEGIN;

-- ---------------------------------------------------------------------
-- SETUP (as postgres — owner + BYPASSRLS)
-- ---------------------------------------------------------------------
INSERT INTO auth.users (id) VALUES
    ('aaaa1111-1111-1111-1111-111111111111'),
    ('bbbb2222-2222-2222-2222-222222222222'),
    ('cccc3333-3333-3333-3333-333333333333');

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('dddd4444-4444-4444-4444-444444444444', 'Test Venue F003', 'test-venue-f003', true);

-- Captured ids that register_person generates (postgres-owned temp table).
CREATE TEMP TABLE _ids (label TEXT PRIMARY KEY, id UUID) ON COMMIT DROP;

-- =====================================================================
-- [1] Effective ACL is real (non-vacuous)
-- =====================================================================
DO $$
BEGIN
    IF has_function_privilege('anon',
         'public.register_person(text,boolean,boolean)', 'EXECUTE') THEN
        RAISE EXCEPTION '[1][FAIL] anon has EXECUTE on register_person';
    END IF;
    IF NOT has_function_privilege('authenticated',
         'public.register_person(text,boolean,boolean)', 'EXECUTE') THEN
        RAISE EXCEPTION '[1][FAIL] authenticated lacks EXECUTE on register_person';
    END IF;
    RAISE NOTICE '[PASS][1] effective ACL: anon=false, authenticated=true';
END $$;

-- =====================================================================
-- [2] anon ROLE denied EXECUTE
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.register_person('Anon Attempt', true);
    RAISE EXCEPTION '[2][FAIL] anon was able to call register_person';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][2] anon denied EXECUTE (insufficient_privilege)';
    WHEN OTHERS THEN
        RAISE EXCEPTION '[2][FAIL] anon got wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;
RESET ROLE;

-- =====================================================================
-- [3] No-auth caller (auth.uid() NULL) rejected by the body guard
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
DO $$
BEGIN
    PERFORM public.register_person('No Auth', true);
    RAISE EXCEPTION '[3][FAIL] no-auth caller was not rejected';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][3] no-auth caller rejected (insufficient_privilege)';
    WHEN OTHERS THEN
        RAISE EXCEPTION '[3][FAIL] no-auth got wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;

-- =====================================================================
-- [4] DPPA gate — consent_data_processing=false rejected, no Person created
-- =====================================================================
SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';
DO $$
BEGIN
    PERFORM public.register_person('Consent Refuser', false);
    RAISE EXCEPTION '[4][FAIL] consent=false was not rejected';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][4] consent=false rejected (check_violation)';
    WHEN OTHERS THEN
        RAISE EXCEPTION '[4][FAIL] consent=false wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM public.person
               WHERE auth_user_id = 'aaaa1111-1111-1111-1111-111111111111') THEN
        RAISE EXCEPTION '[4][FAIL] a Person was created despite refused consent';
    END IF;
    RAISE NOTICE '[PASS][4] no Person created on refused consent';
END $$;

-- =====================================================================
-- [5] Blank display_name rejected, no Person created
-- =====================================================================
DO $$
BEGIN
    PERFORM public.register_person('   ', true);
    RAISE EXCEPTION '[5][FAIL] blank display_name was not rejected';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][5] blank display_name rejected (check_violation)';
    WHEN OTHERS THEN
        RAISE EXCEPTION '[5][FAIL] blank name wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM public.person
               WHERE auth_user_id = 'aaaa1111-1111-1111-1111-111111111111') THEN
        RAISE EXCEPTION '[5][FAIL] a Person was created despite blank name';
    END IF;
    RAISE NOTICE '[PASS][5] no Person created on blank name';
END $$;

-- [5b] Over-long display_name rejected server-side (the RPC is directly callable,
-- so the client maxLength is not a trust boundary — zuka-security F003 LOW).
DO $$
BEGIN
    PERFORM public.register_person(repeat('x', 121), true);
    RAISE EXCEPTION '[5b][FAIL] a 121-char display_name was not rejected';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][5b] over-long display_name rejected server-side (check_violation)';
    WHEN OTHERS THEN
        RAISE EXCEPTION '[5b][FAIL] over-long name wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM public.person
               WHERE auth_user_id = 'aaaa1111-1111-1111-1111-111111111111') THEN
        RAISE EXCEPTION '[5b][FAIL] a Person was created despite an over-long name';
    END IF;
    RAISE NOTICE '[PASS][5b] no Person created on over-long name';
END $$;

-- =====================================================================
-- [6] Happy path — Person + back-linked trust_profile + one of each event
-- =====================================================================
DO $$
DECLARE
    v_id       UUID;
    r          public.person%ROWTYPE;
    v_tp_id    UUID;
    v_tp_subj  UUID;
    v_tp_level SMALLINT;
    v_evt_reg  INT;
    v_evt_seed INT;
BEGIN
    v_id := public.register_person('  Test Organiser  ', true);  -- marketing defaults false
    IF v_id IS NULL THEN RAISE EXCEPTION '[6][FAIL] returned NULL id'; END IF;
    INSERT INTO _ids VALUES ('u1_person', v_id);

    SELECT * INTO r FROM public.person WHERE id = v_id;
    IF r.auth_user_id <> 'aaaa1111-1111-1111-1111-111111111111' THEN
        RAISE EXCEPTION '[6][FAIL] auth_user_id not bound to the caller';
    END IF;
    IF r.display_name <> 'Test Organiser' THEN
        RAISE EXCEPTION '[6][FAIL] display_name not trimmed: "%"', r.display_name;
    END IF;
    IF r.consent_data_processing IS NOT TRUE THEN
        RAISE EXCEPTION '[6][FAIL] consent_data_processing not captured';
    END IF;
    IF r.consent_marketing IS NOT FALSE THEN
        RAISE EXCEPTION '[6][FAIL] consent_marketing default should be false';
    END IF;
    IF r.identity_level <> 0 OR r.verification_level <> 0 THEN
        RAISE EXCEPTION '[6][FAIL] identity/verification level not left at 0 (% / %)',
            r.identity_level, r.verification_level;
    END IF;
    IF r.trust_profile_id IS NULL THEN
        RAISE EXCEPTION '[6][FAIL] trust_profile_id not back-linked';
    END IF;

    SELECT id, subject_id, pyramid_level INTO v_tp_id, v_tp_subj, v_tp_level
      FROM public.trust_profile WHERE subject_id = v_id;
    IF v_tp_id IS NULL THEN RAISE EXCEPTION '[6][FAIL] no trust_profile seeded'; END IF;
    IF v_tp_id <> r.trust_profile_id THEN
        RAISE EXCEPTION '[6][FAIL] person.trust_profile_id != trust_profile.id';
    END IF;
    IF v_tp_subj <> v_id OR v_tp_level <> 1 THEN
        RAISE EXCEPTION '[6][FAIL] trust_profile subject/level wrong (% / %)',
            v_tp_subj, v_tp_level;
    END IF;

    SELECT count(*) INTO v_evt_reg FROM public.domain_events
     WHERE event_type = 'PersonRegistered' AND aggregate_type = 'Person'
       AND aggregate_id = v_id
       AND payload->>'person_id' = v_id::text
       AND (payload->>'identity_level') = '0'
       AND (payload->>'consent_data_processing')::boolean = true;
    IF v_evt_reg <> 1 THEN
        RAISE EXCEPTION '[6][FAIL] expected exactly 1 PersonRegistered, got %', v_evt_reg;
    END IF;

    SELECT count(*) INTO v_evt_seed FROM public.domain_events
     WHERE event_type = 'TrustProfileSeeded'
       AND payload->>'person_id' = v_id::text;
    IF v_evt_seed <> 1 THEN
        RAISE EXCEPTION '[6][FAIL] expected exactly 1 TrustProfileSeeded, got %', v_evt_seed;
    END IF;

    RAISE NOTICE '[PASS][6] Person provisioned, trust_profile back-linked, 1 PersonRegistered + 1 TrustProfileSeeded';
END $$;

-- =====================================================================
-- [7] Idempotent — second call returns SAME id, mutates & emits nothing new
-- =====================================================================
DO $$
DECLARE
    v_first  UUID;
    v_again  UUID;
    v_people INT;
    v_name   TEXT;
    v_mkt    BOOLEAN;
    v_tp     INT;
    v_reg    INT;
    v_seed   INT;
BEGIN
    SELECT id INTO v_first FROM _ids WHERE label = 'u1_person';

    -- Different args on purpose; the no-op path must ignore them.
    v_again := public.register_person('Different Name', true, true);

    IF v_again <> v_first THEN
        RAISE EXCEPTION '[7][FAIL] second call returned a different id (% vs %)',
            v_again, v_first;
    END IF;

    SELECT count(*) INTO v_people FROM public.person
     WHERE auth_user_id = 'aaaa1111-1111-1111-1111-111111111111';
    IF v_people <> 1 THEN RAISE EXCEPTION '[7][FAIL] duplicate Person (% rows)', v_people; END IF;

    SELECT display_name, consent_marketing INTO v_name, v_mkt
      FROM public.person WHERE id = v_first;
    IF v_name <> 'Test Organiser' THEN
        RAISE EXCEPTION '[7][FAIL] no-op path mutated display_name: "%"', v_name;
    END IF;
    IF v_mkt IS NOT FALSE THEN
        RAISE EXCEPTION '[7][FAIL] no-op path mutated consent_marketing';
    END IF;

    SELECT count(*) INTO v_tp   FROM public.trust_profile WHERE subject_id = v_first;
    SELECT count(*) INTO v_reg  FROM public.domain_events
     WHERE event_type='PersonRegistered' AND aggregate_id = v_first;
    SELECT count(*) INTO v_seed FROM public.domain_events
     WHERE event_type='TrustProfileSeeded' AND payload->>'person_id' = v_first::text;
    IF v_tp <> 1 OR v_reg <> 1 OR v_seed <> 1 THEN
        RAISE EXCEPTION '[7][FAIL] re-seed/re-emit on idempotent call (tp=% reg=% seed=%)',
            v_tp, v_reg, v_seed;
    END IF;

    RAISE NOTICE '[PASS][7] idempotent: same id, no dup Person/profile/event, no mutation';
END $$;

-- =====================================================================
-- [8] An authenticated-ROLE caller can invoke it end-to-end
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbb2222-2222-2222-2222-222222222222';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_id UUID;
BEGIN
    v_id := public.register_person('Second Org', true);
    IF v_id IS NULL THEN RAISE EXCEPTION '[8][FAIL] authenticated caller got NULL id'; END IF;
    RAISE NOTICE '[PASS][8] authenticated ROLE provisioned a Person (id %)', v_id;
END $$;
RESET ROLE;
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.person
                   WHERE auth_user_id = 'bbbb2222-2222-2222-2222-222222222222') THEN
        RAISE EXCEPTION '[8][FAIL] authenticated caller did not persist a Person';
    END IF;
    RAISE NOTICE '[PASS][8] authenticated caller Person persisted';
END $$;

-- =====================================================================
-- [9] Integration — create_gathering SUCCEEDS for a self-registered organiser
-- =====================================================================
SET LOCAL "request.jwt.claim.sub" TO 'aaaa1111-1111-1111-1111-111111111111';
DO $$
DECLARE
    v_person UUID;
    v_gath   UUID;
    v_status TEXT;
    v_org    UUID;
BEGIN
    SELECT id INTO v_person FROM _ids WHERE label = 'u1_person';
    v_gath := public.create_gathering(
        v_person,
        'dddd4444-4444-4444-4444-444444444444',
        'Integration Gathering F003',
        now() + interval '7 days',
        now() + interval '7 days' + interval '4 hours',
        ARRAY['concert'],
        'physical',
        gen_random_uuid()
    );
    IF v_gath IS NULL THEN RAISE EXCEPTION '[9][FAIL] create_gathering returned NULL'; END IF;
    SELECT status, organiser_id INTO v_status, v_org FROM public.gathering WHERE id = v_gath;
    IF v_status <> 'DRAFT' OR v_org <> v_person THEN
        RAISE EXCEPTION '[9][FAIL] gathering wrong (status=% organiser=%)', v_status, v_org;
    END IF;
    RAISE NOTICE '[PASS][9] F002 gap CLOSED: self-registered organiser created a gathering';
END $$;

-- =====================================================================
-- [10] Integration — create_gathering REJECTS a caller with no Person
-- =====================================================================
SET LOCAL "request.jwt.claim.sub" TO 'cccc3333-3333-3333-3333-333333333333';
DO $$
BEGIN
    PERFORM public.create_gathering(
        gen_random_uuid(),
        'dddd4444-4444-4444-4444-444444444444',
        'Should Not Exist',
        now() + interval '7 days',
        now() + interval '7 days' + interval '4 hours',
        ARRAY['concert'],
        'physical',
        gen_random_uuid()
    );
    RAISE EXCEPTION '[10][FAIL] create_gathering accepted a caller with no Person';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][10] no-Person caller still rejected (insufficient_privilege)';
    WHEN OTHERS THEN
        RAISE EXCEPTION '[10][FAIL] no-Person caller wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;

RESET ROLE;

DO $$ BEGIN RAISE NOTICE '===== s022_register_person: ALL ASSERTIONS PASSED ====='; END $$;

ROLLBACK;
