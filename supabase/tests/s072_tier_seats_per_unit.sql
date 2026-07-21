-- =====================================================================
-- S072 (tier-admits-count) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S072. Suite file: s072 (one file per feature session).
--
-- Scope (migration under test):
--   20260721110000_gathering_tier_seats_per_unit.sql
--     * gathering_tier.seats_per_unit INT NOT NULL DEFAULT 1 CHECK (1..50)
--       ("Capacity" = seats per unit/table; the existing capacity column
--        ("Units" = number-of-tables) is NOT renamed and NOT touched).
--     * create_tier gains a trailing p_seats_per_unit integer DEFAULT 1
--       (DROP+recreate; range-guarded; additive GatheringTierCreated payload).
--     * amend_tier gains a trailing p_seats_per_unit integer DEFAULT NULL
--       (sentinel: NULL = unchanged; range-guarded; in the changes payload and
--        the RETURNS TABLE).
--
-- WHY: today every purchase unit seats exactly one person. seats_per_unit lets a
--   Couple/Family/Table tier mean what it says. This suite proves the TIER
--   AUTHORING half only — ticket inheritance + scanner party-admission are later
--   slices and are NOT in this migration.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1]  COLUMN: seats_per_unit is NOT NULL, DEFAULT 1, and has a CHECK (1..50).
--   [2]  BACKFILL: a direct INSERT omitting seats_per_unit reads 1 (byte-identical
--        single-admission for pre-existing rows).
--   [3]  TABLE CHECK: a direct INSERT of 0 and of 51 is rejected (check_violation).
--   [4]  create_tier valid (8): row stores 8; GatheringTierCreated payload carries
--        seats_per_unit = 8 (additive field, ADR-015).
--   [5]  create_tier OMITTED: defaults to 1.
--   [6]  create_tier 0 rejected (check_violation).
--   [7]  create_tier 51 rejected (check_violation).
--   [8]  amend_tier: NULL leaves seats_per_unit unchanged; a real change persists,
--        is echoed in the RETURNS TABLE, and appended to TierAmended before/after.
--   [9]  amend_tier 0 and 51 rejected (check_violation); seats_per_unit unchanged.
--   [10] amend_tier all-NULL (incl. the new field) still rejected (check_violation).
--   [11] EFFECTIVE ACL (teeth): both functions REVOKEd FROM PUBLIC, anon=f,
--        authenticated=t on the NEW signatures (verified via has_function_privilege).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0072)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('07200000-0000-0000-0000-0000000000a0');  -- organiser A

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('07200000-0000-0000-0000-0000000000aa','07200000-0000-0000-0000-0000000000a0','Organiser A S072','+256700000720',true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('67200000-0000-0000-0000-000000000001', NULL,
     '07200000-0000-0000-0000-0000000000aa','A gathering S072', now()-interval '1h', now()+interval '4h',
     'LIVE', true,'physical',ARRAY['concert'], NULL);

-- =========================================================================
-- [1] COLUMN: NOT NULL, DEFAULT 1, CHECK (1..50).
-- =========================================================================
DO $$
DECLARE v_nullable TEXT; v_default TEXT; v_has_chk BOOLEAN;
BEGIN
    SELECT is_nullable, column_default
      INTO v_nullable, v_default
      FROM information_schema.columns
     WHERE table_schema='public' AND table_name='gathering_tier' AND column_name='seats_per_unit';

    SELECT EXISTS (
        SELECT 1 FROM pg_constraint
         WHERE conname = 'gathering_tier_seats_per_unit_chk'
           AND conrelid = 'public.gathering_tier'::regclass
           AND contype = 'c'
    ) INTO v_has_chk;

    IF v_nullable = 'NO' AND v_default LIKE '1%' AND v_has_chk THEN
        RAISE NOTICE '[PASS][1] seats_per_unit NOT NULL, DEFAULT 1, CHECK constraint present';
    ELSE
        RAISE EXCEPTION '[FAIL][1] nullable=% default=% has_chk=%', v_nullable, v_default, v_has_chk;
    END IF;
END $$;

-- =========================================================================
-- [2] BACKFILL: direct INSERT omitting seats_per_unit reads 1.
-- =========================================================================
DO $$
DECLARE v_seats INT;
BEGIN
    INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity)
    VALUES ('77200000-0000-0000-0000-0000000000b1','67200000-0000-0000-0000-000000000001','Backfill probe', 1000, 10);

    SELECT seats_per_unit INTO v_seats
      FROM public.gathering_tier WHERE id='77200000-0000-0000-0000-0000000000b1';

    IF v_seats = 1 THEN
        RAISE NOTICE '[PASS][2] omitted seats_per_unit defaults to 1 (single-admission preserved)';
    ELSE
        RAISE EXCEPTION '[FAIL][2] expected 1, got %', v_seats;
    END IF;
END $$;

-- =========================================================================
-- [3] TABLE CHECK: direct INSERT of 0 and 51 rejected.
-- =========================================================================
DO $$
DECLARE v_lo BOOLEAN := false; v_hi BOOLEAN := false;
BEGIN
    BEGIN
        INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, seats_per_unit)
        VALUES ('77200000-0000-0000-0000-0000000000b2','67200000-0000-0000-0000-000000000001','Zero seats', 1000, 10, 0);
    EXCEPTION WHEN check_violation THEN v_lo := true;
    END;

    BEGIN
        INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, seats_per_unit)
        VALUES ('77200000-0000-0000-0000-0000000000b3','67200000-0000-0000-0000-000000000001','Fifty-one seats', 1000, 10, 51);
    EXCEPTION WHEN check_violation THEN v_hi := true;
    END;

    IF v_lo AND v_hi THEN
        RAISE NOTICE '[PASS][3] table CHECK rejects 0 and 51 (check_violation)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] reject(0)=% reject(51)=%', v_lo, v_hi;
    END IF;
END $$;

-- =========================================================================
-- [4] create_tier valid (8): row stores 8; event payload carries seats_per_unit=8.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07200000-0000-0000-0000-0000000000a0';
DO $$
DECLARE v_tier UUID; v_seats INT; v_payload_seats INT;
BEGIN
    v_tier := public.create_tier(
        '67200000-0000-0000-0000-000000000001'::uuid, 'Table of 8', 100000, 20,
        gen_random_uuid(), 8);

    SELECT seats_per_unit INTO v_seats FROM public.gathering_tier WHERE id = v_tier;

    SELECT (payload->>'seats_per_unit')::int INTO v_payload_seats
      FROM public.domain_events
     WHERE aggregate_id = v_tier AND event_type = 'GatheringTierCreated';

    IF v_seats = 8 AND v_payload_seats = 8 THEN
        RAISE NOTICE '[PASS][4] create_tier stored seats_per_unit=8 and emitted it in GatheringTierCreated';
    ELSE
        RAISE EXCEPTION '[FAIL][4] row=% payload=%', v_seats, v_payload_seats;
    END IF;
END $$;

-- =========================================================================
-- [5] create_tier OMITTED: defaults to 1.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07200000-0000-0000-0000-0000000000a0';
DO $$
DECLARE v_tier UUID; v_seats INT;
BEGIN
    -- 5-arg positional call — the new trailing param is omitted (DEFAULT 1).
    v_tier := public.create_tier(
        '67200000-0000-0000-0000-000000000001'::uuid, 'Single GA', 5000, 100, gen_random_uuid());

    SELECT seats_per_unit INTO v_seats FROM public.gathering_tier WHERE id = v_tier;

    IF v_seats = 1 THEN
        RAISE NOTICE '[PASS][5] create_tier omitting seats_per_unit defaults to 1';
    ELSE
        RAISE EXCEPTION '[FAIL][5] expected 1, got %', v_seats;
    END IF;
END $$;

-- =========================================================================
-- [6] create_tier 0 rejected. [7] create_tier 51 rejected.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07200000-0000-0000-0000-0000000000a0';
DO $$
DECLARE v_lo BOOLEAN := false; v_hi BOOLEAN := false;
BEGIN
    BEGIN
        PERFORM public.create_tier('67200000-0000-0000-0000-000000000001'::uuid, 'Bad0', 5000, 10, gen_random_uuid(), 0);
    EXCEPTION WHEN check_violation THEN v_lo := true;
    END;
    BEGIN
        PERFORM public.create_tier('67200000-0000-0000-0000-000000000001'::uuid, 'Bad51', 5000, 10, gen_random_uuid(), 51);
    EXCEPTION WHEN check_violation THEN v_hi := true;
    END;

    IF v_lo AND v_hi THEN
        RAISE NOTICE '[PASS][6/7] create_tier rejects seats_per_unit 0 and 51 (check_violation)';
    ELSE
        RAISE EXCEPTION '[FAIL][6/7] reject(0)=% reject(51)=%', v_lo, v_hi;
    END IF;
END $$;

-- =========================================================================
-- [8] amend_tier: NULL unchanged; real change persists + echoes + appends.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07200000-0000-0000-0000-0000000000a0';
DO $$
DECLARE
    v_tier UUID;
    v_ret_seats INT;
    v_row_seats INT;
    v_ev JSONB;
BEGIN
    -- Author a fresh tier via the RPC (seats_per_unit 4).
    v_tier := public.create_tier('67200000-0000-0000-0000-000000000001'::uuid, 'Family', 40000, 15, gen_random_uuid(), 4);

    -- Amend ONLY the name → seats_per_unit must stay 4 (NULL = unchanged).
    PERFORM public.amend_tier(v_tier, 'Family+', NULL, NULL, NULL);
    SELECT seats_per_unit INTO v_row_seats FROM public.gathering_tier WHERE id = v_tier;
    IF v_row_seats <> 4 THEN
        RAISE EXCEPTION '[FAIL][8] name-only amend changed seats_per_unit to %', v_row_seats;
    END IF;

    -- Amend ONLY seats_per_unit 4 → 6: returned row echoes 6, row is 6, event carries before/after.
    SELECT r.seats_per_unit INTO v_ret_seats
      FROM public.amend_tier(v_tier, NULL, NULL, NULL, 6) r;

    SELECT seats_per_unit INTO v_row_seats FROM public.gathering_tier WHERE id = v_tier;

    SELECT payload->'changes' INTO v_ev
      FROM public.domain_events
     WHERE aggregate_id = v_tier
       AND event_type = 'TierAmended'
       AND payload->'changes'->'seats_per_unit'->>'after' = '6';

    IF v_ret_seats = 6 AND v_row_seats = 6
       AND (v_ev->'seats_per_unit'->>'before')::int = 4
       AND (v_ev->'seats_per_unit'->>'after')::int  = 6 THEN
        RAISE NOTICE '[PASS][8] amend_tier: NULL kept seats_per_unit, a real change persisted, echoed in RETURNS TABLE, and appended before/after to TierAmended';
    ELSE
        RAISE EXCEPTION '[FAIL][8] ret=% row=% ev=%', v_ret_seats, v_row_seats, v_ev;
    END IF;
END $$;

-- =========================================================================
-- [9] amend_tier out-of-range rejected; seats_per_unit unchanged.
-- [10] amend_tier all-NULL rejected.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07200000-0000-0000-0000-0000000000a0';
DO $$
DECLARE
    v_tier UUID;
    v_lo BOOLEAN := false; v_hi BOOLEAN := false; v_empty BOOLEAN := false;
    v_seats INT;
BEGIN
    v_tier := public.create_tier('67200000-0000-0000-0000-000000000001'::uuid, 'Couple', 20000, 30, gen_random_uuid(), 2);

    BEGIN PERFORM public.amend_tier(v_tier, NULL, NULL, NULL, 0);
    EXCEPTION WHEN check_violation THEN v_lo := true; END;

    BEGIN PERFORM public.amend_tier(v_tier, NULL, NULL, NULL, 51);
    EXCEPTION WHEN check_violation THEN v_hi := true; END;

    BEGIN PERFORM public.amend_tier(v_tier, NULL, NULL, NULL, NULL);
    EXCEPTION WHEN check_violation THEN v_empty := true; END;

    SELECT seats_per_unit INTO v_seats FROM public.gathering_tier WHERE id = v_tier;

    IF v_lo AND v_hi AND v_empty AND v_seats = 2 THEN
        RAISE NOTICE '[PASS][9/10] amend_tier rejects 0/51 and all-NULL (check_violation); seats_per_unit unchanged at 2';
    ELSE
        RAISE EXCEPTION '[FAIL][9/10] reject0=% reject51=% empty=% seats=%', v_lo, v_hi, v_empty, v_seats;
    END IF;
END $$;

-- =========================================================================
-- [11] EFFECTIVE ACL (teeth): both fns REVOKEd FROM PUBLIC on the NEW signatures.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE
    v_ct_anon BOOLEAN; v_ct_auth BOOLEAN;
    v_at_anon BOOLEAN; v_at_auth BOOLEAN;
BEGIN
    v_ct_anon := has_function_privilege('anon',          'public.create_tier(uuid,text,bigint,integer,uuid,integer)','EXECUTE');
    v_ct_auth := has_function_privilege('authenticated', 'public.create_tier(uuid,text,bigint,integer,uuid,integer)','EXECUTE');
    v_at_anon := has_function_privilege('anon',          'public.amend_tier(uuid,text,bigint,integer,integer)','EXECUTE');
    v_at_auth := has_function_privilege('authenticated', 'public.amend_tier(uuid,text,bigint,integer,integer)','EXECUTE');

    IF v_ct_anon = false AND v_ct_auth = true
       AND v_at_anon = false AND v_at_auth = true THEN
        RAISE NOTICE '[PASS][11] new signatures locked: create_tier + amend_tier anon=f, authenticated=t';
    ELSE
        RAISE EXCEPTION '[FAIL][11] create_tier(anon=%,auth=%) amend_tier(anon=%,auth=%)',
            v_ct_anon, v_ct_auth, v_at_anon, v_at_auth;
    END IF;
END $$;

DO $$ BEGIN
    RAISE NOTICE '[S072] all assertions passed — seats_per_unit column + range guard, create_tier/amend_tier threaded (default/sentinel), additive event payload, and grants locked on the new signatures';
END $$;

ROLLBACK;
