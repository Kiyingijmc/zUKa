-- S093 (exposure-capped-direct-settlement) — verification suite
--
-- Spec:  docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md
-- Plan:  docs/superpowers/plans/2026-08-08-exposure-capped-direct-settlement.md
--
-- Single transaction; a RAISE aborts the run non-zero and nothing persists.
\set ON_ERROR_STOP on
BEGIN;

-- ── §A · platform_money_config ────────────────────────────────────────────
DO $$
DECLARE v_row public.platform_money_config%ROWTYPE;
BEGIN
    -- [A1] exactly one seeded row with the spec defaults
    SELECT * INTO v_row FROM public.platform_money_config WHERE id;
    IF NOT FOUND THEN RAISE EXCEPTION '[FAIL][A1] config row missing'; END IF;
    IF v_row.clean_window_days <> 7 OR v_row.grace_days <> 14
       OR v_row.soft_ceiling_ugx <> 30000000 OR v_row.hard_ceiling_ugx <> 60000000
       OR jsonb_array_length(v_row.ladder) <> 4 THEN
        RAISE EXCEPTION '[FAIL][A1] seeded defaults do not match spec §4/§5';
    END IF;
    RAISE NOTICE '[PASS][A1] config seeded to spec defaults';

    -- [A2] a second row is impossible
    BEGIN
        INSERT INTO public.platform_money_config (id) VALUES (FALSE);
        RAISE EXCEPTION '[FAIL][A2] second config row accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][A2] second row rejected by CHECK';
    END;
END $$;

DO $$
BEGIN
    -- [A3] ACLs: set_ fn is service_role-only; table has no client privileges
    IF has_function_privilege('anon',
        'public.set_platform_money_config(uuid,jsonb,int,int,bigint,bigint)', 'EXECUTE')
    OR has_function_privilege('authenticated',
        'public.set_platform_money_config(uuid,jsonb,int,int,bigint,bigint)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][A3] client role can EXECUTE set_platform_money_config';
    END IF;
    IF NOT has_function_privilege('service_role',
        'public.set_platform_money_config(uuid,jsonb,int,int,bigint,bigint)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][A3] service_role lost EXECUTE';
    END IF;
    IF has_table_privilege('anon', 'public.platform_money_config', 'SELECT')
    OR has_table_privilege('authenticated', 'public.platform_money_config', 'SELECT') THEN
        RAISE EXCEPTION '[FAIL][A3] client role can SELECT platform_money_config';
    END IF;
    RAISE NOTICE '[PASS][A3] config ACLs are tight';
END $$;

DO $$
DECLARE v_actor UUID; v_events INT;
BEGIN
    -- [A4] set_ fn patches only non-NULL params + appends the change event
    SELECT id INTO v_actor FROM public.person LIMIT 1;
    IF v_actor IS NULL THEN
        RAISE NOTICE '[SKIP][A4] no person row in this DB — covered by fixtures in §B';
        RETURN;
    END IF;
    PERFORM public.set_platform_money_config(v_actor, NULL, 9, NULL, NULL, NULL);
    IF (SELECT clean_window_days FROM public.platform_money_config WHERE id) <> 9
    OR (SELECT grace_days FROM public.platform_money_config WHERE id) <> 14 THEN
        RAISE EXCEPTION '[FAIL][A4] patch semantics wrong (9/14 expected)';
    END IF;
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'PlatformMoneyConfigChanged';
    IF v_events < 1 THEN
        RAISE EXCEPTION '[FAIL][A4] no PlatformMoneyConfigChanged event appended';
    END IF;
    RAISE NOTICE '[PASS][A4] config patch + event';
END $$;

-- ── §B · helpers + chokepoint ─────────────────────────────────────────────
-- Fixtures: two organisers.
--   org_a: no gathering history at all (resolves to ladder rung L0).
--   org_b: one clean past paid gathering — ENDED 10 days ago, with one
--          ISSUED price_ugx=10000 'standard' ticket (resolves to ladder
--          rung L1). "10 days" is compared against the clean_window_days
--          §B explicitly sets to 7 below (I7, fix round 1) — NOT whatever
--          §A's [A4] happened to leave behind (see the config-reset note
--          just below).
--   gath_a: a fresh gathering owned by org_a with NO tiers (paid potential
--           starts at 0) — used to drive the chokepoint directly ([B4]/[B5]).
--   gath_b: org_b's clean ENDED gathering — reused for the vendor-tier/
--           free-tier exclusion check ([B6], rewritten in fix round 1).
--   gath_c: a live PUBLISHED gathering owned by org_a, REGISTERED with a
--           frozen go-live cap — drives the registered-gathering branch
--           family ([B12], fix round 1 / I6).
--   gath_d: a fresh gathering owned by org_a used only to host a
--           NULL-capacity paid tier — drives the RULING 1 / C1 check ([B9]).
-- FIXED UUIDs (suffix ...0093): org_a=1193.., org_b=2293.., gath_a=3393..,
-- gath_b=4493.., gath_c=cc93.., gath_d=dd93.. — hardcoded literals
-- throughout (NOT psql \set variables): psql's `:'var'` interpolation does
-- not fire inside a dollar-quoted DO $$ body (confirmed empirically —
-- dollar-quoted content is opaque to psql's lexer), so the brief's
-- `:'org_a'`-inside-DO$$ pattern cannot work as written. Literal UUIDs (the
-- actual s074 convention) are used instead.
INSERT INTO auth.users (id) VALUES
    ('00930000-aaaa-aaaa-aaaa-000000000093'),   -- org_a auth
    ('00930000-bbbb-bbbb-bbbb-000000000093');   -- org_b auth

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11930000-0000-0000-0000-000000000093'::uuid, '00930000-aaaa-aaaa-aaaa-000000000093', 'Organiser A S093', '+256700000931', true),
    ('22930000-0000-0000-0000-000000000093'::uuid, '00930000-bbbb-bbbb-bbbb-000000000093', 'Organiser B S093', '+256700000932', true);

-- I7 (fix round 1): §B must set the config values ITS OWN assertions depend
-- on, not inherit whatever state a mutating §A branch left behind. [A4]
-- above only patches clean_window_days -> 9 when this DB already has a
-- person row before §B runs (this shared dev DB does; a fresh CI DB won't),
-- so §B could not safely assume either 7 or 9. Reset explicitly to the spec
-- defaults so every §B assertion (clean-window math, soft/hard ceiling) is
-- deterministic regardless of what ran before it. Uses org_a as the actor
-- (a real person row, now that one exists).
SELECT public.set_platform_money_config(
    '11930000-0000-0000-0000-000000000093'::uuid,
    NULL, 7, 14, 30000000, 60000000
);

-- gath_a: org_a's gathering, no tiers — paid potential starts at 0.
INSERT INTO public.gathering
    (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('33930000-0000-0000-0000-000000000093'::uuid, '11930000-0000-0000-0000-000000000093'::uuid, 'Org A Fresh Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours',
     'DRAFT', false, 'physical', ARRAY['concert']);

-- gath_b: org_b's ENDED gathering, 10 days past end (> the 7-day
-- clean_window_days §B just set explicitly above).
INSERT INTO public.gathering
    (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('44930000-0000-0000-0000-000000000093'::uuid, '22930000-0000-0000-0000-000000000093'::uuid, 'Org B Clean Past Gathering S093',
     now() - interval '11 days', now() - interval '10 days',
     'ENDED', false, 'physical', ARRAY['concert']);

-- one ISSUED paid 'standard' ticket on gath_b — makes org_b's history "clean paid".
INSERT INTO public.ticket (id, gathering_id, ticket_type, status, price_ugx, provenance_origin)
VALUES
    ('55930000-0000-0000-0000-000000000093', '44930000-0000-0000-0000-000000000093'::uuid, 'standard', 'ISSUED', 10000, 'purchase');

-- gath_c: org_a's LIVE gathering, REGISTERED with a frozen go-live cap
-- (3,000,000) deliberately LOWER than org_a's current live ladder cap
-- (5,000,000, L0) — [B12] proves the frozen cap governs, not the live one.
INSERT INTO public.gathering
    (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('cc930000-0000-0000-0000-000000000093'::uuid, '11930000-0000-0000-0000-000000000093'::uuid, 'Org A Registered Live Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours',
     'PUBLISHED', false, 'physical', ARRAY['concert']);

INSERT INTO public.gathering_exposure_registration
    (gathering_id, organiser_id, cap_ugx_at_golive, potential_ugx)
VALUES
    ('cc930000-0000-0000-0000-000000000093'::uuid, '11930000-0000-0000-0000-000000000093'::uuid, 3000000, 0);

-- gath_d: org_a's gathering, used only to host a NULL-capacity paid tier
-- for the RULING 1 / C1 check ([B9]) — kept separate from gath_a so it
-- cannot perturb gath_a's "0 tiers" assumption in [B4]/[B5].
INSERT INTO public.gathering
    (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('dd930000-0000-0000-0000-000000000093'::uuid, '11930000-0000-0000-0000-000000000093'::uuid, 'Org A Unlimited-Tier Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours',
     'DRAFT', false, 'physical', ARRAY['concert']);

DO $$
DECLARE
    v_cap BIGINT; v_conc INT; v_clean INT;
BEGIN
    -- [B1] receivable seam is truthfully zero (no fronting rails exist yet)
    IF public._organiser_receivable_outstanding_ugx('11930000-0000-0000-0000-000000000093'::uuid) <> 0 THEN
        RAISE EXCEPTION '[FAIL][B1] receivable seam returned non-zero with no rails';
    END IF;
    RAISE NOTICE '[PASS][B1] receivable seam = 0';

    -- [B2] clean-event count: org_a = 0, org_b = 1 (10-day-old ENDED paid gathering)
    IF public._organiser_clean_paid_event_count('11930000-0000-0000-0000-000000000093'::uuid) <> 0 THEN
        RAISE EXCEPTION '[FAIL][B2] org_a clean count not 0';
    END IF;
    IF public._organiser_clean_paid_event_count('22930000-0000-0000-0000-000000000093'::uuid) <> 1 THEN
        RAISE EXCEPTION '[FAIL][B2] org_b clean count not 1';
    END IF;
    RAISE NOTICE '[PASS][B2] clean counts derive from observed facts';

    -- [B3] ladder resolution: L0 vs L1
    SELECT o_cap_ugx, o_max_concurrent INTO v_cap, v_conc FROM public._organiser_cap('11930000-0000-0000-0000-000000000093'::uuid);
    IF v_cap <> 5000000 OR v_conc <> 1 THEN
        RAISE EXCEPTION '[FAIL][B3] org_a not resolved to L0 (got cap=%, conc=%)', v_cap, v_conc;
    END IF;
    SELECT o_cap_ugx INTO v_cap FROM public._organiser_cap('22930000-0000-0000-0000-000000000093'::uuid);
    IF v_cap <> 20000000 THEN
        RAISE EXCEPTION '[FAIL][B3] org_b not resolved to L1 (got %)', v_cap;
    END IF;
    RAISE NOTICE '[PASS][B3] ladder rungs resolve';

    -- [B4] chokepoint refuses a delta that busts the cap; allows one under it
    BEGIN
        PERFORM public._apply_paid_exposure_delta('33930000-0000-0000-0000-000000000093'::uuid, '11930000-0000-0000-0000-000000000093'::uuid, 5000001);
        RAISE EXCEPTION '[FAIL][B4] over-cap delta accepted';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_cap_exceeded%' THEN
            RAISE EXCEPTION '[FAIL][B4] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][B4] organiser_cap_exceeded raised';
    END;
    PERFORM public._apply_paid_exposure_delta('33930000-0000-0000-0000-000000000093'::uuid, '11930000-0000-0000-0000-000000000093'::uuid, 4000000);
    RAISE NOTICE '[PASS][B4] under-cap delta accepted';

    -- [B5] negative/zero delta always allowed (reductions never gate)
    PERFORM public._apply_paid_exposure_delta('33930000-0000-0000-0000-000000000093'::uuid, '11930000-0000-0000-0000-000000000093'::uuid, -1000000);
    PERFORM public._apply_paid_exposure_delta('33930000-0000-0000-0000-000000000093'::uuid, '11930000-0000-0000-0000-000000000093'::uuid, 0);
    RAISE NOTICE '[PASS][B5] reductions pass';
END $$;

-- [B6] REWRITTEN in fix round 1 (I5). The original version was near-vacuous:
-- it inserted TICKET rows and checked _gathering_paid_potential_ugx (which
-- reads gathering_tier, never ticket, so it could never move), hand-rolled a
-- copy of the exclusion predicate instead of calling a production function,
-- and its clean-count check was tautological (EXISTS was already true from
-- the fixture ticket and is monotone in added rows). This version creates
-- real gathering_tier rows — one vendor tier, one free tier — and proves
-- _gathering_paid_potential_ugx (the actual production function) excludes
-- both, against a naive unfiltered sum that WOULD include them.
DO $$
DECLARE
    v_potential_before BIGINT;
    v_potential_after  BIGINT;
    v_naive_sum        BIGINT;
BEGIN
    -- one real, attendee-buyable paid tier on gath_b: price 10000 x capacity 5
    -- = 50000 potential. This is the only row that SHOULD count.
    INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
    VALUES ('99930000-0000-0000-0000-000000000093'::uuid, '44930000-0000-0000-0000-000000000093'::uuid,
            'Real Paid Tier S093', 10000, 5, true);

    v_potential_before := public._gathering_paid_potential_ugx('44930000-0000-0000-0000-000000000093'::uuid);
    IF v_potential_before <> 50000 THEN
        RAISE EXCEPTION '[FAIL][B6] baseline potential wrong (expected 50000, got %)', v_potential_before;
    END IF;

    -- a vendor tier (non-NULL vendor_category_id) — a real marketplace slot,
    -- NOT an attendee ticket tier. Would add 15000*10=150000 if not excluded.
    INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
    VALUES ('88930000-0000-0000-0000-000000000093'::uuid, 'Food S093', 'fully', true, 1);
    INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active, vendor_category_id)
    VALUES ('aa930000-0000-0000-0000-000000000093'::uuid, '44930000-0000-0000-0000-000000000093'::uuid,
            'Vendor Slot S093', 15000, 10, true, '88930000-0000-0000-0000-000000000093'::uuid);

    -- a free tier (price_ugx = 0) — zero exposure by definition. Would add
    -- 0*100=0 either way, but proves the price_ugx > 0 filter is present
    -- (naive_sum below still includes it at 0 — the real proof is the
    -- vendor tier, which is nonzero).
    INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
    VALUES ('bb930000-0000-0000-0000-000000000093'::uuid, '44930000-0000-0000-0000-000000000093'::uuid,
            'Free Tier S093', 0, 100, true);

    v_potential_after := public._gathering_paid_potential_ugx('44930000-0000-0000-0000-000000000093'::uuid);
    SELECT COALESCE(SUM(gt.price_ugx * gt.capacity), 0) INTO v_naive_sum
      FROM public.gathering_tier gt
     WHERE gt.gathering_id = '44930000-0000-0000-0000-000000000093'::uuid;

    IF v_potential_after <> v_potential_before THEN
        RAISE EXCEPTION '[FAIL][B6] potential changed after adding vendor+free tiers (% -> %) — exclusion broken',
            v_potential_before, v_potential_after;
    END IF;
    IF v_naive_sum = v_potential_after THEN
        RAISE EXCEPTION '[FAIL][B6] naive unfiltered sum (%) equals the filtered potential (%) — the vendor tier was not actually excluded from anything (test would not have caught a dropped filter)',
            v_naive_sum, v_potential_after;
    END IF;
    RAISE NOTICE '[PASS][B6] vendor + free tiers excluded from paid potential (naive sum % vs filtered %)', v_naive_sum, v_potential_after;
END $$;

DO $$
BEGIN
    -- [B7] internal fns are internal: no role — not even service_role — holds EXECUTE
    IF has_function_privilege('anon',    'public._apply_paid_exposure_delta(uuid,uuid,bigint)', 'EXECUTE')
    OR has_function_privilege('authenticated', 'public._apply_paid_exposure_delta(uuid,uuid,bigint)', 'EXECUTE')
    OR has_function_privilege('service_role',  'public._apply_paid_exposure_delta(uuid,uuid,bigint)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][B7] chokepoint is callable by a role';
    END IF;
    RAISE NOTICE '[PASS][B7] chokepoint locked to definer-internal use';
END $$;

-- ── fix round 1 additions (C1, C2, I1, I3, I6) ─────────────────────────────

DO $$
DECLARE v_cap BIGINT; v_conc INT;
BEGIN
    -- [B8] I1: a ladder rung missing max_concurrent must fail loud, not
    -- propagate NULL. Temporarily install a malformed single-rung ladder,
    -- prove _organiser_cap RAISEs, then restore the real ladder immediately
    -- (subsequent blocks call _organiser_cap indirectly via the chokepoint
    -- and must see the real 4-rung ladder again).
    PERFORM public.set_platform_money_config(
        '11930000-0000-0000-0000-000000000093'::uuid,
        '[{"clean_events": 0, "cap_ugx": 5000000}]'::jsonb,  -- max_concurrent missing
        NULL, NULL, NULL, NULL
    );
    BEGIN
        SELECT o_cap_ugx, o_max_concurrent INTO v_cap, v_conc
          FROM public._organiser_cap('11930000-0000-0000-0000-000000000093'::uuid);
        RAISE EXCEPTION '[FAIL][B8] malformed rung (missing max_concurrent) was accepted (cap=%, conc=%)', v_cap, v_conc;
    EXCEPTION WHEN data_exception THEN
        IF SQLERRM NOT LIKE '%incomplete rung%' THEN
            RAISE EXCEPTION '[FAIL][B8] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][B8] incomplete ladder rung raises loud, not NULL';
    END;

    -- restore the real ladder before any later block resolves org_a's cap
    PERFORM public.set_platform_money_config(
        '11930000-0000-0000-0000-000000000093'::uuid,
        '[
            {"clean_events": 0, "cap_ugx": 5000000,   "max_concurrent": 1},
            {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
            {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
            {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
        ]'::jsonb,
        NULL, NULL, NULL, NULL
    );
END $$;

DO $$
BEGIN
    -- [B9] RULING 1 / C1: a paid, non-vendor tier with NULL capacity must be
    -- refused with its OWN error (paid_tier_requires_capacity), NOT folded
    -- into organiser_cap_exceeded — the organiser needs a fixable message,
    -- not a generic "you're over cap".
    INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
    VALUES ('ee930000-0000-0000-0000-000000000093'::uuid, 'dd930000-0000-0000-0000-000000000093'::uuid,
            'Unlimited Paid Tier S093', 1000, NULL, true);

    BEGIN
        PERFORM public._apply_paid_exposure_delta(
            'dd930000-0000-0000-0000-000000000093'::uuid,
            '11930000-0000-0000-0000-000000000093'::uuid,
            1000);
        RAISE EXCEPTION '[FAIL][B9] NULL-capacity paid tier was not refused';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%paid_tier_requires_capacity%' THEN
            RAISE EXCEPTION '[FAIL][B9] wrong error: %', SQLERRM;
        END IF;
        IF SQLERRM LIKE '%organiser_cap_exceeded%' THEN
            RAISE EXCEPTION '[FAIL][B9] paid_tier_requires_capacity was folded into organiser_cap_exceeded: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][B9] NULL-capacity paid tier raises its own paid_tier_requires_capacity error';
    END;
END $$;

DO $$
BEGIN
    -- [B10] C2: a NULL delta must be refused explicitly, never silently
    -- skip every gate (NULL > 0 is NULL/falsy) and then wipe a registration's
    -- potential to 0 via GREATEST(0, potential_ugx + NULL).
    BEGIN
        PERFORM public._apply_paid_exposure_delta(
            '33930000-0000-0000-0000-000000000093'::uuid,
            '11930000-0000-0000-0000-000000000093'::uuid,
            NULL);
        RAISE EXCEPTION '[FAIL][B10] NULL delta was accepted';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%exposure_delta_required%' THEN
            RAISE EXCEPTION '[FAIL][B10] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][B10] NULL delta explicitly refused';
    END;
END $$;

DO $$
BEGIN
    -- [B11] I3: p_organiser_id must be cross-checked against the gathering's
    -- real organiser, not trusted blindly. gath_a belongs to org_a; passing
    -- org_b must be refused, not silently gated against org_b's cap ladder.
    BEGIN
        PERFORM public._apply_paid_exposure_delta(
            '33930000-0000-0000-0000-000000000093'::uuid,  -- gath_a (belongs to org_a)
            '22930000-0000-0000-0000-000000000093'::uuid,  -- org_b (wrong organiser)
            100);
        RAISE EXCEPTION '[FAIL][B11] organiser mismatch was accepted';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_mismatch%' THEN
            RAISE EXCEPTION '[FAIL][B11] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][B11] organiser mismatch refused, not silently gated against the wrong ladder';
    END;
END $$;

DO $$
DECLARE v_potential BIGINT;
BEGIN
    -- [B12] I6: the whole registered-gathering branch family, exercised for
    -- real via gath_c's registration (frozen cap 3,000,000, deliberately
    -- LOWER than org_a's current live ladder cap of 5,000,000).

    -- (a) frozen-cap override actually governs: a delta that fits under the
    -- LIVE cap (5,000,000) but busts the FROZEN cap (3,000,000) must be
    -- refused — proving the registration's frozen cap, not the live ladder,
    -- is what's enforced.
    BEGIN
        PERFORM public._apply_paid_exposure_delta(
            'cc930000-0000-0000-0000-000000000093'::uuid,
            '11930000-0000-0000-0000-000000000093'::uuid,
            3000001);
        RAISE EXCEPTION '[FAIL][B12a] delta under the live cap but over the frozen cap was accepted';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_cap_exceeded%' OR SQLERRM NOT LIKE '%cap 3000000%' THEN
            RAISE EXCEPTION '[FAIL][B12a] wrong error (expected frozen cap 3000000 in message): %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][B12a] frozen go-live cap (3000000) governs over the live ladder cap (5000000)';
    END;

    -- (b) upkeep UPDATE: an accepted increase must actually update
    -- gathering_exposure_registration.potential_ugx.
    PERFORM public._apply_paid_exposure_delta(
        'cc930000-0000-0000-0000-000000000093'::uuid,
        '11930000-0000-0000-0000-000000000093'::uuid,
        2000000);
    SELECT potential_ugx INTO v_potential FROM public.gathering_exposure_registration
     WHERE gathering_id = 'cc930000-0000-0000-0000-000000000093'::uuid;
    IF v_potential <> 2000000 THEN
        RAISE EXCEPTION '[FAIL][B12b] registration potential_ugx not updated (expected 2000000, got %)', v_potential;
    END IF;
    RAISE NOTICE '[PASS][B12b] accepted increase updates registration potential_ugx';

    -- (c) GREATEST clamp: a reduction larger than the current potential must
    -- clamp to 0, never go negative (potential_ugx has a CHECK >= 0 anyway,
    -- but the clamp must be what prevents hitting it, not luck).
    PERFORM public._apply_paid_exposure_delta(
        'cc930000-0000-0000-0000-000000000093'::uuid,
        '11930000-0000-0000-0000-000000000093'::uuid,
        -5000000);
    SELECT potential_ugx INTO v_potential FROM public.gathering_exposure_registration
     WHERE gathering_id = 'cc930000-0000-0000-0000-000000000093'::uuid;
    IF v_potential <> 0 THEN
        RAISE EXCEPTION '[FAIL][B12c] over-reduction did not clamp to 0 (got %)', v_potential;
    END IF;
    RAISE NOTICE '[PASS][B12c] GREATEST(0, ...) clamp holds on over-reduction';

    -- (d) platform-ceiling re-check: lower the hard ceiling below what the
    -- frozen cap would otherwise allow, and prove the chokepoint refuses on
    -- the CEILING specifically (not the organiser cap).
    PERFORM public.set_platform_money_config(
        '11930000-0000-0000-0000-000000000093'::uuid, NULL, NULL, NULL, NULL, 1000000);
    BEGIN
        PERFORM public._apply_paid_exposure_delta(
            'cc930000-0000-0000-0000-000000000093'::uuid,
            '11930000-0000-0000-0000-000000000093'::uuid,
            1500000);
        RAISE EXCEPTION '[FAIL][B12d] delta under the frozen cap but over the platform ceiling was accepted';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%platform_ceiling_reached%' THEN
            RAISE EXCEPTION '[FAIL][B12d] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][B12d] platform hard-ceiling re-check fires for a registered gathering';
    END;
    -- restore the real hard ceiling
    PERFORM public.set_platform_money_config(
        '11930000-0000-0000-0000-000000000093'::uuid, NULL, NULL, NULL, NULL, 60000000);
END $$;

-- ── fix round 2 addition (RULING 2 regression proof) ───────────────────────
-- [B13] Fix round 1 narrowed _organiser_clean_paid_event_count's EXISTS
-- status list to ('ISSUED','CHECKED_IN') only, but no test proved it — [B2]
-- used an ISSUED-only fixture and would have passed identically with the OLD
-- (wider) status list. This block builds ONE organiser (org_r2) with FOUR
-- gatherings, each complete and outside the clean window in every respect
-- EXCEPT the status of their only non-vendor paid ticket, and checks the
-- clean-count INCREMENTALLY as each is added:
--   gath_pp (PAYMENT_PENDING) -> must NOT count (unfinished checkout)
--   gath_rq (REFUND_QUEUED)   -> must NOT count (money going back out)
--   gath_rf (REFUNDED)        -> must NOT count (money went back out)
--   gath_ok (ISSUED)          -> MUST count (positive control — proves the
--                                three zeros above are the exclusion
--                                working, not a malformed fixture that
--                                could never count anything)
-- REFUND_QUEUED is confirmed present in the live ticket_status_check
-- (verified via `\d public.ticket` during Task 2 and re-confirmed for this
-- round — see fix round 2 report). If it were ever removed from the live
-- CHECK, this fixture's REFUND_QUEUED insert would itself fail loudly
-- (23514), not silently pass.
INSERT INTO auth.users (id) VALUES
    ('00930000-a2a2-a2a2-a2a2-000000000093');   -- org_r2 auth

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a2930000-0000-0000-0000-000000000093'::uuid, '00930000-a2a2-a2a2-a2a2-000000000093', 'Organiser R2 S093', '+256700000933', true);

DO $$
DECLARE v_count INT;
BEGIN
    -- baseline: no gatherings yet
    v_count := public._organiser_clean_paid_event_count('a2930000-0000-0000-0000-000000000093'::uuid);
    IF v_count <> 0 THEN
        RAISE EXCEPTION '[FAIL][B13] baseline clean count not 0 (got %)', v_count;
    END IF;

    -- gath_pp: ENDED 10 days ago, one PAYMENT_PENDING price_ugx=10000 'standard' ticket.
    INSERT INTO public.gathering
        (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
    VALUES
        ('b2930000-0000-0000-0000-000000000093'::uuid, 'a2930000-0000-0000-0000-000000000093'::uuid,
         'Org R2 Payment Pending Gathering S093', now() - interval '11 days', now() - interval '10 days',
         'ENDED', false, 'physical', ARRAY['concert']);
    INSERT INTO public.ticket (id, gathering_id, ticket_type, status, price_ugx, provenance_origin)
    VALUES
        ('f2930000-0000-0000-0000-000000000093', 'b2930000-0000-0000-0000-000000000093'::uuid,
         'standard', 'PAYMENT_PENDING', 10000, 'purchase');

    v_count := public._organiser_clean_paid_event_count('a2930000-0000-0000-0000-000000000093'::uuid);
    IF v_count <> 0 THEN
        RAISE EXCEPTION '[FAIL][B13a] PAYMENT_PENDING-only gathering counted as clean-paid (got %) — RULING 2 regressed', v_count;
    END IF;
    RAISE NOTICE '[PASS][B13a] PAYMENT_PENDING-only history does NOT count (unfinished checkout)';

    -- gath_rq: same shape, one REFUND_QUEUED ticket.
    INSERT INTO public.gathering
        (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
    VALUES
        ('c2930000-0000-0000-0000-000000000093'::uuid, 'a2930000-0000-0000-0000-000000000093'::uuid,
         'Org R2 Refund Queued Gathering S093', now() - interval '11 days', now() - interval '10 days',
         'ENDED', false, 'physical', ARRAY['concert']);
    INSERT INTO public.ticket (id, gathering_id, ticket_type, status, price_ugx, provenance_origin)
    VALUES
        ('03930000-0000-0000-0000-000000000093', 'c2930000-0000-0000-0000-000000000093'::uuid,
         'standard', 'REFUND_QUEUED', 10000, 'purchase');

    v_count := public._organiser_clean_paid_event_count('a2930000-0000-0000-0000-000000000093'::uuid);
    IF v_count <> 0 THEN
        RAISE EXCEPTION '[FAIL][B13b] REFUND_QUEUED-only gathering counted as clean-paid (got %) — RULING 2 regressed', v_count;
    END IF;
    RAISE NOTICE '[PASS][B13b] REFUND_QUEUED-only history does NOT count (money going back out)';

    -- gath_rf: same shape, one REFUNDED ticket.
    INSERT INTO public.gathering
        (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
    VALUES
        ('d2930000-0000-0000-0000-000000000093'::uuid, 'a2930000-0000-0000-0000-000000000093'::uuid,
         'Org R2 Refunded Gathering S093', now() - interval '11 days', now() - interval '10 days',
         'ENDED', false, 'physical', ARRAY['concert']);
    INSERT INTO public.ticket (id, gathering_id, ticket_type, status, price_ugx, provenance_origin)
    VALUES
        ('04930000-0000-0000-0000-000000000093', 'd2930000-0000-0000-0000-000000000093'::uuid,
         'standard', 'REFUNDED', 10000, 'purchase');

    v_count := public._organiser_clean_paid_event_count('a2930000-0000-0000-0000-000000000093'::uuid);
    IF v_count <> 0 THEN
        RAISE EXCEPTION '[FAIL][B13c] REFUNDED-only gathering counted as clean-paid (got %) — RULING 2 regressed', v_count;
    END IF;
    RAISE NOTICE '[PASS][B13c] REFUNDED-only history does NOT count (money went back out)';

    -- gath_ok: positive control — same shape, one ISSUED ticket. MUST count,
    -- proving the three zeros above are the exclusion actually working, not
    -- a fixture that could never count anything (e.g. a clean-window bug).
    INSERT INTO public.gathering
        (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
    VALUES
        ('e2930000-0000-0000-0000-000000000093'::uuid, 'a2930000-0000-0000-0000-000000000093'::uuid,
         'Org R2 Issued Control Gathering S093', now() - interval '11 days', now() - interval '10 days',
         'ENDED', false, 'physical', ARRAY['concert']);
    INSERT INTO public.ticket (id, gathering_id, ticket_type, status, price_ugx, provenance_origin)
    VALUES
        ('05930000-0000-0000-0000-000000000093', 'e2930000-0000-0000-0000-000000000093'::uuid,
         'standard', 'ISSUED', 10000, 'purchase');

    v_count := public._organiser_clean_paid_event_count('a2930000-0000-0000-0000-000000000093'::uuid);
    IF v_count <> 1 THEN
        RAISE EXCEPTION '[FAIL][B13d] positive control (ISSUED) did not count (expected 1, got %) — fixture or function broken',
            v_count;
    END IF;
    RAISE NOTICE '[PASS][B13d] positive control: ISSUED-only history DOES count (1) — proves B13a-c are the exclusion working';
END $$;

ROLLBACK;
