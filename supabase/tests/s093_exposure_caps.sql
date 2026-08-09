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

-- ── §C · gate wiring (Task 3) ──────────────────────────────────────────────
-- §C exercises the three PRODUCTION RPCs (create_tier / amend_tier / go_live)
-- end to end, not the helpers directly. It deliberately mints its OWN
-- organisers and gatherings rather than reusing §B's:
--
--   * §B leaves org_a holding a LIVE registration (gath_c, potential 0). With
--     L0's max_concurrent = 1, ANY §C go_live as org_a would trip the
--     concurrency gate for a reason §C is not testing, masking the assertion.
--   * §B's gath_a/gath_d carry hand-built exposure state written by direct
--     chokepoint calls; §C must observe state written by the RPCs themselves.
--
-- §C fixtures (all suffix ...0093, prefixes 71-7a are unused by §A/§B):
--   org_p  71.. — no history -> ladder L0 (cap 5,000,000, max_concurrent 1)
--   org_q  72.. — no history -> L0. Second organiser, so the platform ceiling
--                 can be tested without the organiser cap or the concurrency
--                 gate firing first.
--   org_r  79.. — no history -> L0. Third organiser, needed by [C9] because
--                 org_q is already at max_concurrent by then.
--   gp1    73.. — org_p, PUBLISHED, future. The main paid gathering: tiers in
--                 [C1]/[C2], registered in [C3], amended in [C6]/[C7].
--   gp2    74.. — org_p, PUBLISHED, future. Second PAID gathering -> [C4]
--                 concurrency refusal.
--   gp3    75.. — org_p, PUBLISHED, future. FREE-only -> [C4] proves the free
--                 path still goes live and registers nothing.
--   gq1    76.. — org_q, PUBLISHED, future. [C5] ceiling refusal + control.
--   gr1    7a.. — org_r, PUBLISHED, future. [C9] go-live-path ceiling proof.
--
-- The RPCs are auth-bound (auth.uid() = request.jwt.claim.sub on this stack —
-- see s004/s070) and 1-arg for go_live; the actor is derived, never passed.
-- client_contract_policy.min_contract is 0 on this DB, so
-- _assert_client_contract() passes without an x-zuka-contract header.

INSERT INTO auth.users (id) VALUES
    ('00930000-7171-7171-7171-000000000093'),   -- org_p auth
    ('00930000-7272-7272-7272-000000000093'),   -- org_q auth
    ('00930000-7979-7979-7979-000000000093');   -- org_r auth

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('71930000-0000-0000-0000-000000000093'::uuid, '00930000-7171-7171-7171-000000000093', 'Organiser P S093', '+256700000941', true),
    ('72930000-0000-0000-0000-000000000093'::uuid, '00930000-7272-7272-7272-000000000093', 'Organiser Q S093', '+256700000942', true),
    ('79930000-0000-0000-0000-000000000093'::uuid, '00930000-7979-7979-7979-000000000093', 'Organiser R S093', '+256700000943', true);

INSERT INTO public.gathering
    (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('73930000-0000-0000-0000-000000000093'::uuid, '71930000-0000-0000-0000-000000000093'::uuid, 'Org P Paid Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', false, 'physical', ARRAY['concert']),
    ('74930000-0000-0000-0000-000000000093'::uuid, '71930000-0000-0000-0000-000000000093'::uuid, 'Org P Second Paid Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', false, 'physical', ARRAY['concert']),
    ('75930000-0000-0000-0000-000000000093'::uuid, '71930000-0000-0000-0000-000000000093'::uuid, 'Org P Free Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', false, 'physical', ARRAY['concert']),
    ('76930000-0000-0000-0000-000000000093'::uuid, '72930000-0000-0000-0000-000000000093'::uuid, 'Org Q Paid Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', false, 'physical', ARRAY['concert']),
    ('7a930000-0000-0000-0000-000000000093'::uuid, '79930000-0000-0000-0000-000000000093'::uuid, 'Org R Paid Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', false, 'physical', ARRAY['concert']);

-- [C0] ADDITION 1, behavioural half — the CHOKEPOINT path really takes the
-- platform-exposure advisory lock.
--
-- Why this assertion lives here, before §C does anything: the lock is an XACT
-- lock, held to COMMIT and never released by subtransaction abort, so within
-- this one-transaction suite it can be observed transitioning from not-held to
-- held exactly once. §B already drove that transition — [B4] and [B12b] call
-- `_apply_paid_exposure_delta` with positive deltas.
--
-- That is what makes this a real proof rather than a coincidence: §A and §B
-- call the chokepoint directly and NEVER call go_live or
-- `_register_gathering_exposure`, and nothing else in the schema uses the key
-- `hashtextextended('platform_exposure', 0)`. So the only thing that can have
-- taken it by now is the chokepoint — the exact path Task 2 left unserialised
-- against the platform hard ceiling. Strip the lock from
-- `_apply_paid_exposure_delta` and this block fails.
--
-- (The go-live half of the same contract is asserted structurally in [C9a];
-- see the honesty note above [C9] for what one transaction cannot prove.)
DO $$
DECLARE v_key BIGINT; v_held INT;
BEGIN
    v_key := hashtextextended('platform_exposure', 0);
    SELECT count(*) INTO v_held FROM pg_locks l
     WHERE l.locktype = 'advisory' AND l.objsubid = 1
       AND (l.classid::bigint & 4294967295) = ((v_key >> 32) & 4294967295)
       AND (l.objid::bigint   & 4294967295) = (v_key & 4294967295);
    IF v_held = 0 THEN
        RAISE EXCEPTION '[FAIL][C0] §B''s positive-delta chokepoint calls did NOT take the platform-exposure advisory lock — the post-go-live increase path can still race the hard ceiling';
    END IF;
    RAISE NOTICE '[PASS][C0] the chokepoint path takes the platform-exposure advisory lock';
END $$;

DO $$
DECLARE
    v_tier UUID;
    v_potential BIGINT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', '00930000-7171-7171-7171-000000000093', true);

    -- [C1] create_tier is gated on the organiser cap ladder. org_p is L0
    -- (cap 5,000,000). A tier whose price x capacity is 5,000,001 busts it by
    -- exactly one shilling; 20,000 x 100 = 2,000,000 sits well under it.
    BEGIN
        v_tier := public.create_tier('73930000-0000-0000-0000-000000000093'::uuid,
            'Over Cap Tier S093', 5000001, 1, '77930000-0000-0000-0000-000000000001'::uuid);
        RAISE EXCEPTION '[FAIL][C1] create_tier accepted a paid tier of 5,000,001 against an L0 cap of 5,000,000 (tier %)', v_tier;
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_cap_exceeded%' THEN
            RAISE EXCEPTION '[FAIL][C1] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][C1] create_tier refuses an over-cap paid tier (organiser_cap_exceeded)';
    END;

    -- the over-cap attempt must have persisted NOTHING
    IF EXISTS (SELECT 1 FROM public.gathering_tier gt
                WHERE gt.gathering_id = '73930000-0000-0000-0000-000000000093'::uuid) THEN
        RAISE EXCEPTION '[FAIL][C1] the refused over-cap tier was still inserted';
    END IF;

    v_tier := public.create_tier('73930000-0000-0000-0000-000000000093'::uuid,
        'Regular S093', 20000, 100, '77930000-0000-0000-0000-000000000002'::uuid);
    IF v_tier IS NULL THEN
        RAISE EXCEPTION '[FAIL][C1] under-cap create_tier returned NULL';
    END IF;
    v_potential := public._gathering_paid_potential_ugx('73930000-0000-0000-0000-000000000093'::uuid);
    IF v_potential <> 2000000 THEN
        RAISE EXCEPTION '[FAIL][C1] potential after the under-cap tier is % (expected 2000000)', v_potential;
    END IF;
    RAISE NOTICE '[PASS][C1] create_tier accepts an under-cap paid tier (potential 2000000)';

    -- [C2] the FREE path is never routed through the chokepoint. Two teeth:
    --   (a) the gathering is driven to EXACTLY its cap first, and one more
    --       1-shilling paid tier is proven to be refused — so "at cap" is a
    --       fact, not an assumption;
    --   (b) the free tier is created with capacity NULL. If create_tier ever
    --       routed a price-0 tier through _apply_paid_exposure_delta, the
    --       delta would be 0 * NULL = NULL and the chokepoint's
    --       exposure_delta_required guard would RAISE. A capacity-bearing
    --       free tier would pass either way and prove nothing.
    v_tier := public.create_tier('73930000-0000-0000-0000-000000000093'::uuid,
        'Premium S093', 30000, 100, '77930000-0000-0000-0000-000000000003'::uuid);
    v_potential := public._gathering_paid_potential_ugx('73930000-0000-0000-0000-000000000093'::uuid);
    IF v_potential <> 5000000 THEN
        RAISE EXCEPTION '[FAIL][C2] potential is % (expected exactly 5000000 = the L0 cap)', v_potential;
    END IF;

    BEGIN
        v_tier := public.create_tier('73930000-0000-0000-0000-000000000093'::uuid,
            'One Shilling Over S093', 1, 1, '77930000-0000-0000-0000-000000000004'::uuid);
        RAISE EXCEPTION '[FAIL][C2] gathering is NOT actually at its cap — a further 1 UGX paid tier was accepted';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_cap_exceeded%' THEN
            RAISE EXCEPTION '[FAIL][C2] wrong error proving at-cap: %', SQLERRM;
        END IF;
    END;

    v_tier := public.create_tier('73930000-0000-0000-0000-000000000093'::uuid,
        'Free Unlimited S093', 0, NULL, '77930000-0000-0000-0000-000000000005'::uuid);
    IF v_tier IS NULL THEN
        RAISE EXCEPTION '[FAIL][C2] free NULL-capacity tier returned NULL';
    END IF;
    v_potential := public._gathering_paid_potential_ugx('73930000-0000-0000-0000-000000000093'::uuid);
    IF v_potential <> 5000000 THEN
        RAISE EXCEPTION '[FAIL][C2] the free tier changed paid potential (% <> 5000000)', v_potential;
    END IF;
    RAISE NOTICE '[PASS][C2] a price-0 NULL-capacity tier is accepted on an at-cap gathering (free path never gated)';
END $$;

DO $$
DECLARE
    v_reg public.gathering_exposure_registration%ROWTYPE;
    v_status TEXT;
    v_events INT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', '00930000-7171-7171-7171-000000000093', true);

    -- [C3] go_live registers the exposure: the ladder cap is FROZEN into the
    -- row and the potential is snapshotted, with exactly one domain event.
    IF EXISTS (SELECT 1 FROM public.gathering_exposure_registration r
                WHERE r.gathering_id = '73930000-0000-0000-0000-000000000093'::uuid) THEN
        RAISE EXCEPTION '[FAIL][C3] gp1 was already registered before go_live';
    END IF;

    PERFORM public.go_live('73930000-0000-0000-0000-000000000093'::uuid);

    SELECT status INTO v_status FROM public.gathering
     WHERE id = '73930000-0000-0000-0000-000000000093'::uuid;
    IF v_status <> 'LIVE' THEN
        RAISE EXCEPTION '[FAIL][C3] gp1 status is % (expected LIVE)', v_status;
    END IF;

    SELECT * INTO v_reg FROM public.gathering_exposure_registration
     WHERE gathering_id = '73930000-0000-0000-0000-000000000093'::uuid;
    IF NOT FOUND THEN
        RAISE EXCEPTION '[FAIL][C3] go_live did not register the gathering exposure';
    END IF;
    IF v_reg.cap_ugx_at_golive <> 5000000 THEN
        RAISE EXCEPTION '[FAIL][C3] cap_ugx_at_golive is % (expected the L0 cap 5000000)', v_reg.cap_ugx_at_golive;
    END IF;
    IF v_reg.potential_ugx <> 5000000 THEN
        RAISE EXCEPTION '[FAIL][C3] potential_ugx is % (expected 5000000)', v_reg.potential_ugx;
    END IF;
    IF v_reg.organiser_id <> '71930000-0000-0000-0000-000000000093'::uuid THEN
        RAISE EXCEPTION '[FAIL][C3] registration organiser_id is %', v_reg.organiser_id;
    END IF;

    SELECT count(*) INTO v_events FROM public.domain_events de
     WHERE de.aggregate_id = '73930000-0000-0000-0000-000000000093'::uuid
       AND de.event_type   = 'GatheringExposureRegistered';
    IF v_events <> 1 THEN
        RAISE EXCEPTION '[FAIL][C3] % GatheringExposureRegistered events for gp1 (expected exactly 1)', v_events;
    END IF;
    RAISE NOTICE '[PASS][C3] go_live registers exposure (cap 5000000 frozen, potential 5000000) + exactly one event';
END $$;

DO $$
DECLARE
    v_tier UUID;
    v_status TEXT;
    v_events INT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', '00930000-7171-7171-7171-000000000093', true);

    -- [C4] concurrency: L0 allows ONE concurrent live PAID gathering. gp1 is
    -- already live and registered, so gp2 must be refused — and gp3, which is
    -- free-only, must still go live untouched.
    v_tier := public.create_tier('74930000-0000-0000-0000-000000000093'::uuid,
        'Small Paid S093', 1000, 10, '77930000-0000-0000-0000-000000000006'::uuid);
    IF v_tier IS NULL THEN
        RAISE EXCEPTION '[FAIL][C4] fixture tier on gp2 was not created';
    END IF;

    BEGIN
        PERFORM public.go_live('74930000-0000-0000-0000-000000000093'::uuid);
        RAISE EXCEPTION '[FAIL][C4] a SECOND concurrent live paid gathering was accepted at max_concurrent = 1';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_cap_exceeded%' THEN
            RAISE EXCEPTION '[FAIL][C4] wrong error: %', SQLERRM;
        END IF;
        IF SQLERRM NOT LIKE '%concurrent live paid gathering%' THEN
            RAISE EXCEPTION '[FAIL][C4] the refusal does not name the concurrency limit (organiser would not know what to fix): %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][C4] second concurrent live PAID gathering refused, naming the concurrency limit';
    END;

    -- the refusal must have left gp2 untouched
    SELECT status INTO v_status FROM public.gathering
     WHERE id = '74930000-0000-0000-0000-000000000093'::uuid;
    IF v_status <> 'PUBLISHED' THEN
        RAISE EXCEPTION '[FAIL][C4] gp2 status is % after a refused go_live (expected PUBLISHED)', v_status;
    END IF;
    IF EXISTS (SELECT 1 FROM public.gathering_exposure_registration r
                WHERE r.gathering_id = '74930000-0000-0000-0000-000000000093'::uuid) THEN
        RAISE EXCEPTION '[FAIL][C4] a refused go_live still left a registration row for gp2';
    END IF;

    -- FREE-only gathering: goes live, registers nothing, emits no exposure event
    v_tier := public.create_tier('75930000-0000-0000-0000-000000000093'::uuid,
        'Free RSVP S093', 0, 500, '77930000-0000-0000-0000-000000000007'::uuid);
    PERFORM public.go_live('75930000-0000-0000-0000-000000000093'::uuid);

    SELECT status INTO v_status FROM public.gathering
     WHERE id = '75930000-0000-0000-0000-000000000093'::uuid;
    IF v_status <> 'LIVE' THEN
        RAISE EXCEPTION '[FAIL][C4] free-only gp3 did not go live (status %)', v_status;
    END IF;
    IF EXISTS (SELECT 1 FROM public.gathering_exposure_registration r
                WHERE r.gathering_id = '75930000-0000-0000-0000-000000000093'::uuid) THEN
        RAISE EXCEPTION '[FAIL][C4] a FREE gathering was given an exposure registration';
    END IF;
    SELECT count(*) INTO v_events FROM public.domain_events de
     WHERE de.aggregate_id = '75930000-0000-0000-0000-000000000093'::uuid
       AND de.event_type   = 'GatheringExposureRegistered';
    IF v_events <> 0 THEN
        RAISE EXCEPTION '[FAIL][C4] a FREE gathering emitted % GatheringExposureRegistered events', v_events;
    END IF;
    RAISE NOTICE '[PASS][C4] a FREE-only gathering still goes live, with no registration and no exposure event';
END $$;

DO $$
DECLARE
    v_tier UUID;
    v_reg public.gathering_exposure_registration%ROWTYPE;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', '00930000-7272-7272-7272-000000000093', true);

    -- [C5] platform hard ceiling at the GO-LIVE boundary. org_q is a fresh L0
    -- organiser with no live registrations, so neither the organiser cap
    -- (5,000,000 vs a 50,000 potential) nor the concurrency gate (0 of 1) can
    -- fire — only the ceiling can.
    v_tier := public.create_tier('76930000-0000-0000-0000-000000000093'::uuid,
        'Q Tier S093', 500, 100, '77930000-0000-0000-0000-000000000008'::uuid);
    IF public._gathering_paid_potential_ugx('76930000-0000-0000-0000-000000000093'::uuid) <> 50000 THEN
        RAISE EXCEPTION '[FAIL][C5] gq1 fixture potential wrong';
    END IF;

    PERFORM public.set_platform_money_config(
        '71930000-0000-0000-0000-000000000093'::uuid, NULL, NULL, NULL, NULL, 1000000);

    BEGIN
        PERFORM public.go_live('76930000-0000-0000-0000-000000000093'::uuid);
        RAISE EXCEPTION '[FAIL][C5] go_live accepted a registration that busts the platform hard ceiling';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%platform_ceiling_reached%' THEN
            RAISE EXCEPTION '[FAIL][C5] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][C5] go_live refuses on platform_ceiling_reached';
    END;

    -- restore, then the SAME call must succeed — proving [C5] failed on the
    -- ceiling specifically and not on some unrelated precondition.
    PERFORM public.set_platform_money_config(
        '71930000-0000-0000-0000-000000000093'::uuid, NULL, NULL, NULL, NULL, 60000000);
    PERFORM public.go_live('76930000-0000-0000-0000-000000000093'::uuid);
    SELECT * INTO v_reg FROM public.gathering_exposure_registration
     WHERE gathering_id = '76930000-0000-0000-0000-000000000093'::uuid;
    IF NOT FOUND OR v_reg.potential_ugx <> 50000 THEN
        RAISE EXCEPTION '[FAIL][C5] control: gq1 did not register after the ceiling was restored';
    END IF;
    RAISE NOTICE '[PASS][C5] control: the same go_live succeeds once the ceiling is restored';
END $$;

DO $$
DECLARE
    v_tier UUID;
    v_reg_potential BIGINT;
    v_derived BIGINT;
    v_events INT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', '00930000-7171-7171-7171-000000000093', true);

    SELECT gt.id INTO v_tier FROM public.gathering_tier gt
     WHERE gt.gathering_id = '73930000-0000-0000-0000-000000000093'::uuid
       AND gt.tier_name = 'Regular S093';
    IF v_tier IS NULL THEN
        RAISE EXCEPTION '[FAIL][C6] fixture tier "Regular S093" not found';
    END IF;

    -- [C6] amend_tier gates INCREASES against the frozen cap. gp1's potential
    -- is 5,000,000 (= its frozen cap). Raising Regular from 100 to 251 units
    -- is a +3,020,000 delta, which busts it.
    BEGIN
        PERFORM * FROM public.amend_tier(v_tier, NULL, NULL, 251, NULL);
        RAISE EXCEPTION '[FAIL][C6] amend_tier accepted a capacity rise that busts the cap';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_cap_exceeded%' THEN
            RAISE EXCEPTION '[FAIL][C6] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][C6] amend_tier refuses a capacity rise that busts the frozen cap';
    END;

    -- the refusal must not have written the capacity
    IF (SELECT gt.capacity FROM public.gathering_tier gt WHERE gt.id = v_tier) <> 100 THEN
        RAISE EXCEPTION '[FAIL][C6] the refused amendment still changed the tier capacity';
    END IF;

    -- a REDUCTION on the same tier: 100 -> 50 units = -1,000,000 delta.
    PERFORM * FROM public.amend_tier(v_tier, NULL, NULL, 50, NULL);

    SELECT r.potential_ugx INTO v_reg_potential
      FROM public.gathering_exposure_registration r
     WHERE r.gathering_id = '73930000-0000-0000-0000-000000000093'::uuid;
    IF v_reg_potential <> 4000000 THEN
        RAISE EXCEPTION '[FAIL][C6] registration potential_ugx is % after the reduction (expected 4000000)', v_reg_potential;
    END IF;

    SELECT count(*) INTO v_events FROM public.domain_events de
     WHERE de.aggregate_id = '73930000-0000-0000-0000-000000000093'::uuid
       AND de.event_type   = 'GatheringExposureAmended'
       AND (de.payload ->> 'delta_ugx')::BIGINT = -1000000;
    IF v_events <> 1 THEN
        RAISE EXCEPTION '[FAIL][C6] % GatheringExposureAmended events with delta -1000000 (expected 1)', v_events;
    END IF;
    RAISE NOTICE '[PASS][C6] a capacity reduction succeeds, lowers potential_ugx to 4000000, and appends GatheringExposureAmended';

    -- [C8a] ADDITION 2 — the registration's accumulated potential_ugx must not
    -- have drifted from the tier-derived potential the CAP gate reads. These
    -- are two independently maintained quantities (one accumulated by deltas
    -- through the chokepoint, one recomputed from gathering_tier), and
    -- GREATEST(0, ...) in the chokepoint can silently absorb the evidence of a
    -- divergence. Assert they are still equal, on the DECREASE direction.
    v_derived := public._gathering_paid_potential_ugx('73930000-0000-0000-0000-000000000093'::uuid);
    IF v_reg_potential <> v_derived THEN
        RAISE EXCEPTION '[FAIL][C8a] exposure drift after a reduction: registration potential_ugx = %, tier-derived potential = %',
            v_reg_potential, v_derived;
    END IF;
    RAISE NOTICE '[PASS][C8a] no drift after a reduction (registration % = tier-derived %)', v_reg_potential, v_derived;
END $$;

DO $$
DECLARE
    v_tier UUID;
    v_cap BIGINT;
    v_reg_potential BIGINT;
    v_derived BIGINT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', '00930000-7171-7171-7171-000000000093', true);

    SELECT gt.id INTO v_tier FROM public.gathering_tier gt
     WHERE gt.gathering_id = '73930000-0000-0000-0000-000000000093'::uuid
       AND gt.tier_name = 'Regular S093';

    -- [C7] a config change must NOT retro-bind an already-registered
    -- gathering. Shrink L0's cap to 1,000,000 and prove (a) the shrink is
    -- really in force for a fresh ladder resolution, and (b) an amendment on
    -- gp1 that fits under the FROZEN 5,000,000 but busts the new live
    -- 1,000,000 still succeeds.
    PERFORM public.set_platform_money_config(
        '71930000-0000-0000-0000-000000000093'::uuid,
        '[
            {"clean_events": 0, "cap_ugx": 1000000,   "max_concurrent": 1},
            {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
            {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
            {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
        ]'::jsonb, NULL, NULL, NULL, NULL);

    SELECT o_cap_ugx INTO v_cap FROM public._organiser_cap('71930000-0000-0000-0000-000000000093'::uuid);
    IF v_cap <> 1000000 THEN
        RAISE EXCEPTION '[FAIL][C7] the ladder shrink did not take (live cap is %, expected 1000000) — the retro-bind test would be vacuous', v_cap;
    END IF;

    -- 50 -> 100 units on Regular = +1,000,000; gp1 potential goes 4,000,000 ->
    -- 5,000,000. Under the frozen cap (5,000,000): allowed. Under the new live
    -- cap (1,000,000): would be refused.
    PERFORM * FROM public.amend_tier(v_tier, NULL, NULL, 100, NULL);

    SELECT r.potential_ugx INTO v_reg_potential
      FROM public.gathering_exposure_registration r
     WHERE r.gathering_id = '73930000-0000-0000-0000-000000000093'::uuid;
    IF v_reg_potential <> 5000000 THEN
        RAISE EXCEPTION '[FAIL][C7] registration potential_ugx is % after the rise (expected 5000000)', v_reg_potential;
    END IF;
    RAISE NOTICE '[PASS][C7] a live-ladder shrink does not retro-bind a registered gathering (frozen cap 5000000 still governs)';

    -- [C8b] ADDITION 2 — same drift invariant, INCREASE direction.
    v_derived := public._gathering_paid_potential_ugx('73930000-0000-0000-0000-000000000093'::uuid);
    IF v_reg_potential <> v_derived THEN
        RAISE EXCEPTION '[FAIL][C8b] exposure drift after an increase: registration potential_ugx = %, tier-derived potential = %',
            v_reg_potential, v_derived;
    END IF;
    RAISE NOTICE '[PASS][C8b] no drift after an increase (registration % = tier-derived %)', v_reg_potential, v_derived;

    -- restore the real ladder
    PERFORM public.set_platform_money_config(
        '71930000-0000-0000-0000-000000000093'::uuid,
        '[
            {"clean_events": 0, "cap_ugx": 5000000,   "max_concurrent": 1},
            {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
            {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
            {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
        ]'::jsonb, NULL, NULL, NULL, NULL);
END $$;

-- [C9] ADDITION 1 — ONE ceiling, ONE lock, TWO paths.
--
-- What this proves: the go-live registration path and the post-go-live
-- increase path bound the SAME quantity at the SAME threshold, and both reach
-- it through the SAME single lock-taking helper.
--
-- What it CANNOT prove: that the lock actually prevents the interleaving.
-- Everything here runs in one transaction on one connection, so the two paths
-- are serialised by construction, not by the lock. A genuine two-connection
-- race harness (the s018_concurrency pattern: hold the first transaction open
-- past its ceiling read, drive the second from a separate psql, assert the
-- second blocks) is Task 4's job and is deliberately NOT built here.
DO $$
DECLARE
    v_src_reg  TEXT;
    v_src_delta TEXT;
    v_src_lock TEXT;
BEGIN
    -- [C9a] both ceiling-checking paths take the lock through the ONE helper.
    -- A hand-rolled pg_advisory_xact_lock in either body would mean two places
    -- own the key, which is exactly how the orders drift apart again.
    SELECT p.prosrc INTO v_src_reg FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = '_register_gathering_exposure';
    SELECT p.prosrc INTO v_src_delta FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = '_apply_paid_exposure_delta';
    SELECT p.prosrc INTO v_src_lock FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = '_lock_platform_exposure';

    IF v_src_lock IS NULL THEN
        RAISE EXCEPTION '[FAIL][C9a] public._lock_platform_exposure() does not exist — the lock key has no single owner';
    END IF;
    IF v_src_lock NOT LIKE '%pg_advisory_xact_lock%'
       OR v_src_lock NOT LIKE '%platform_exposure%' THEN
        RAISE EXCEPTION '[FAIL][C9a] _lock_platform_exposure does not take the platform_exposure advisory xact lock';
    END IF;
    IF v_src_reg NOT LIKE '%_lock_platform_exposure()%' THEN
        RAISE EXCEPTION '[FAIL][C9a] _register_gathering_exposure does not go through _lock_platform_exposure()';
    END IF;
    IF v_src_delta NOT LIKE '%_lock_platform_exposure()%' THEN
        RAISE EXCEPTION '[FAIL][C9a] _apply_paid_exposure_delta does not go through _lock_platform_exposure()';
    END IF;
    IF v_src_reg LIKE '%pg_advisory_xact_lock%' OR v_src_delta LIKE '%pg_advisory_xact_lock%' THEN
        RAISE EXCEPTION '[FAIL][C9a] a ceiling path hand-rolls pg_advisory_xact_lock instead of using the single helper';
    END IF;
    RAISE NOTICE '[PASS][C9a] both ceiling paths take the platform-exposure lock through the one helper';
END $$;

DO $$
DECLARE
    v_live BIGINT;
    v_tier UUID;
BEGIN
    -- [C9b] with the ceiling pinned to EXACTLY the current live exposure, ANY
    -- positive increase must be refused — from either path, with the same
    -- error. org_r is a third organiser precisely because org_q is now at
    -- max_concurrent and would trip the concurrency gate first.
    v_live := public._platform_live_exposure_ugx();
    IF v_live <= 0 THEN
        RAISE EXCEPTION '[FAIL][C9b] live exposure is % — the pinned-ceiling test would be vacuous', v_live;
    END IF;

    PERFORM set_config('request.jwt.claim.sub', '00930000-7979-7979-7979-000000000093', true);
    v_tier := public.create_tier('7a930000-0000-0000-0000-000000000093'::uuid,
        'R Tier S093', 1000, 10, '77930000-0000-0000-0000-000000000009'::uuid);

    PERFORM public.set_platform_money_config(
        '71930000-0000-0000-0000-000000000093'::uuid, NULL, NULL, NULL, NULL, v_live);

    -- path B: go-live registration
    BEGIN
        PERFORM public.go_live('7a930000-0000-0000-0000-000000000093'::uuid);
        RAISE EXCEPTION '[FAIL][C9b] go-live path crossed a ceiling pinned at the current live exposure (%)', v_live;
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%platform_ceiling_reached%' THEN
            RAISE EXCEPTION '[FAIL][C9b] go-live path raised the wrong error: %', SQLERRM;
        END IF;
    END;

    -- path A: post-go-live increase through the chokepoint, on org_q's already
    -- registered gq1. Its frozen cap is 5,000,000 and its potential is 50,000,
    -- so a +50,000 rise is nowhere near the organiser cap — only the ceiling
    -- can refuse it.
    PERFORM set_config('request.jwt.claim.sub', '00930000-7272-7272-7272-000000000093', true);
    SELECT gt.id INTO v_tier FROM public.gathering_tier gt
     WHERE gt.gathering_id = '76930000-0000-0000-0000-000000000093'::uuid
       AND gt.tier_name = 'Q Tier S093';
    BEGIN
        PERFORM * FROM public.amend_tier(v_tier, NULL, NULL, 200, NULL);
        RAISE EXCEPTION '[FAIL][C9b] chokepoint path crossed the SAME ceiling the go-live path respected — two paths, two thresholds';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%platform_ceiling_reached%' THEN
            RAISE EXCEPTION '[FAIL][C9b] chokepoint path raised the wrong error: %', SQLERRM;
        END IF;
    END;
    RAISE NOTICE '[PASS][C9b] both the go-live path and the chokepoint path refuse at the SAME pinned ceiling (%)', v_live;

    -- control: restore the real ceiling and prove the chokepoint rise was only
    -- ever blocked by the ceiling.
    PERFORM public.set_platform_money_config(
        '71930000-0000-0000-0000-000000000093'::uuid, NULL, NULL, NULL, NULL, 60000000);
    PERFORM * FROM public.amend_tier(v_tier, NULL, NULL, 200, NULL);
    IF (SELECT r.potential_ugx FROM public.gathering_exposure_registration r
         WHERE r.gathering_id = '76930000-0000-0000-0000-000000000093'::uuid) <> 100000 THEN
        RAISE EXCEPTION '[FAIL][C9b] control: gq1 potential did not rise to 100000 after the ceiling was restored';
    END IF;
    RAISE NOTICE '[PASS][C9b] control: the same rise succeeds once the ceiling is restored';

    PERFORM set_config('request.jwt.claim.sub', NULL, true);
END $$;

-- ── §D · fix round 1 (I1 re-registration, I2 converge compensation) ────────
-- State inherited from §C:
--   gp1 73.. org_p  LIVE, registered, potential 5,000,000, frozen cap 5,000,000
--   gq1 76.. org_q  LIVE, registered, potential   100,000, frozen cap 5,000,000
--   gr1 7a.. org_r  PUBLISHED, one paid tier 1000 x 10 = 10,000, NOT registered
--                   ([C9b] refused its go_live on the pinned ceiling, which was
--                   then restored to 60,000,000)
--   ladder = the real 4 rungs; hard_ceiling = 60,000,000

DO $$
DECLARE
    v_reg      public.gathering_exposure_registration%ROWTYPE;
    v_reg_after public.gathering_exposure_registration%ROWTYPE;
BEGIN
    -- [D1] I1 — a gathering registers ONCE. The upsert this replaces silently
    -- re-froze nothing (it never refreshed cap_ugx_at_golive) while the gate
    -- above it enforced the freshly resolved LIVE ladder cap, and it
    -- double-counted its own potential against the platform ceiling.
    --
    -- (a) POSITIVE CONTROL FIRST, on the very gathering [D1b] then re-registers.
    -- Without this, [D1b]'s raise could be any precondition failing — cap,
    -- concurrency, ceiling, receivable. Proving the same call SUCCEEDS one
    -- statement earlier pins the refusal to the conflict branch and nothing
    -- else.
    PERFORM public._register_gathering_exposure(
        '7a930000-0000-0000-0000-000000000093'::uuid,
        '79930000-0000-0000-0000-000000000093'::uuid);

    SELECT * INTO v_reg FROM public.gathering_exposure_registration
     WHERE gathering_id = '7a930000-0000-0000-0000-000000000093'::uuid;
    IF NOT FOUND THEN
        RAISE EXCEPTION '[FAIL][D1a] first registration of gr1 wrote no row';
    END IF;
    IF v_reg.cap_ugx_at_golive <> 5000000 OR v_reg.potential_ugx <> 10000 THEN
        RAISE EXCEPTION '[FAIL][D1a] gr1 registered with cap=% potential=% (expected 5000000 / 10000)',
            v_reg.cap_ugx_at_golive, v_reg.potential_ugx;
    END IF;
    RAISE NOTICE '[PASS][D1a] control: an UNregistered paid gathering registers cleanly (cap 5000000, potential 10000)';

    -- (b) the same call again must be REFUSED, not silently upserted.
    BEGIN
        PERFORM public._register_gathering_exposure(
            '7a930000-0000-0000-0000-000000000093'::uuid,
            '79930000-0000-0000-0000-000000000093'::uuid);
        RAISE EXCEPTION '[FAIL][D1b] re-registration was accepted — the silently-wrong upsert branch is still reachable';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%gathering_already_registered%' THEN
            RAISE EXCEPTION '[FAIL][D1b] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][D1b] re-registration refused (gathering_already_registered)';
    END;

    -- (c) the refusal wrote NOTHING. Under the old ON CONFLICT DO UPDATE this
    -- call would have succeeded and bumped updated_at while leaving
    -- cap_ugx_at_golive stale — the exact divergence I1 names.
    SELECT * INTO v_reg_after FROM public.gathering_exposure_registration
     WHERE gathering_id = '7a930000-0000-0000-0000-000000000093'::uuid;
    IF v_reg_after.cap_ugx_at_golive <> v_reg.cap_ugx_at_golive
       OR v_reg_after.potential_ugx <> v_reg.potential_ugx
       OR v_reg_after.updated_at IS DISTINCT FROM v_reg.updated_at THEN
        RAISE EXCEPTION '[FAIL][D1c] the refused re-registration still mutated the row (cap % -> %, potential % -> %, updated_at % -> %)',
            v_reg.cap_ugx_at_golive, v_reg_after.cap_ugx_at_golive,
            v_reg.potential_ugx,     v_reg_after.potential_ugx,
            v_reg.updated_at,        v_reg_after.updated_at;
    END IF;
    RAISE NOTICE '[PASS][D1c] the refused re-registration left the row byte-identical';
END $$;

DO $$
DECLARE v_cap BIGINT; v_frozen BIGINT;
BEGIN
    -- [D2] I1's actual harm: a ladder shrink must not retro-bind through the
    -- REGISTRATION path either. [C7] proved this for the amend path only.
    --
    -- Under the old upsert this call would have SUCCEEDED (potential 10,000
    -- clears the shrunk live cap of 1,000,000, and the ceiling had headroom),
    -- leaving cap_ugx_at_golive frozen at 5,000,000 while the gate had just
    -- enforced 1,000,000 — stored cap and enforced cap diverged, permanently.
    PERFORM public.set_platform_money_config(
        '71930000-0000-0000-0000-000000000093'::uuid,
        '[
            {"clean_events": 0, "cap_ugx": 1000000,   "max_concurrent": 1},
            {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
            {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
            {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
        ]'::jsonb, NULL, NULL, NULL, NULL);

    SELECT o_cap_ugx INTO v_cap FROM public._organiser_cap('79930000-0000-0000-0000-000000000093'::uuid);
    IF v_cap <> 1000000 THEN
        RAISE EXCEPTION '[FAIL][D2] the ladder shrink did not take (live cap %) — this test would be vacuous', v_cap;
    END IF;

    BEGIN
        PERFORM public._register_gathering_exposure(
            '7a930000-0000-0000-0000-000000000093'::uuid,
            '79930000-0000-0000-0000-000000000093'::uuid);
        RAISE EXCEPTION '[FAIL][D2] a re-registration under a SHRUNK ladder was accepted — the retro-bind path is open';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%gathering_already_registered%' THEN
            RAISE EXCEPTION '[FAIL][D2] wrong error: %', SQLERRM;
        END IF;
    END;

    SELECT cap_ugx_at_golive INTO v_frozen FROM public.gathering_exposure_registration
     WHERE gathering_id = '7a930000-0000-0000-0000-000000000093'::uuid;
    IF v_frozen <> 5000000 THEN
        RAISE EXCEPTION '[FAIL][D2] frozen cap is now % (expected 5000000) — the shrink retro-bound the registration', v_frozen;
    END IF;
    RAISE NOTICE '[PASS][D2] a ladder shrink cannot retro-bind through the registration path (frozen cap still 5000000)';

    PERFORM public.set_platform_money_config(
        '71930000-0000-0000-0000-000000000093'::uuid,
        '[
            {"clean_events": 0, "cap_ugx": 5000000,   "max_concurrent": 1},
            {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
            {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
            {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
        ]'::jsonb, NULL, NULL, NULL, NULL);
END $$;

DO $$
BEGIN
    -- [D3] the branch is unreachable through the PRODUCTION path today, and
    -- this records why behaviourally rather than by assertion in a comment.
    -- gp1 is already LIVE; go_live's own status guard refuses before
    -- _register_gathering_exposure is ever called, so an organiser can never
    -- see gathering_already_registered. (Confirmed statically too: on live
    -- pg_proc, publish_gathering is DRAFT -> PUBLISHED only and nothing in
    -- public writes a gathering back to PUBLISHED or ACTIVE.)
    PERFORM set_config('request.jwt.claim.sub', '00930000-7171-7171-7171-000000000093', true);
    BEGIN
        PERFORM public.go_live('73930000-0000-0000-0000-000000000093'::uuid);
        RAISE EXCEPTION '[FAIL][D3] a second go_live on a LIVE gathering was accepted';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM LIKE '%gathering_already_registered%' THEN
            RAISE EXCEPTION '[FAIL][D3] go_live reached the registration branch — it should be stopped by the status guard first: %', SQLERRM;
        END IF;
        IF SQLERRM NOT LIKE '%cannot go live from status LIVE%' THEN
            RAISE EXCEPTION '[FAIL][D3] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][D3] go_live''s status guard stops a second go_live before registration — the refused branch is unreachable in production';
    END;
    PERFORM set_config('request.jwt.claim.sub', NULL, true);
END $$;

DO $$
DECLARE
    v_before BIGINT;
    v_mid    BIGINT;
    v_after  BIGINT;
    v_derived BIGINT;
BEGIN
    -- [D4] I2, behavioural half — the create_tier converge backstop
    -- compensates its charge with an EXACT negation. The backstop itself
    -- cannot be reached from one connection (the level-3 FOR UPDATE plus the
    -- idempotency pre-SELECT make ON CONFLICT DO NOTHING unreachable in a
    -- single transaction — which is the whole reason the defect was latent),
    -- so what is proven here is the mechanism it depends on: a +X then -X pair
    -- through the chokepoint returns the registration to EXACTLY its prior
    -- value, with no GREATEST(0, ...) clamp and no drift from the tier-derived
    -- potential.
    SELECT potential_ugx INTO v_before FROM public.gathering_exposure_registration
     WHERE gathering_id = '76930000-0000-0000-0000-000000000093'::uuid;
    IF v_before <> 100000 THEN
        RAISE EXCEPTION '[FAIL][D4] gq1 baseline potential is % (expected 100000)', v_before;
    END IF;

    PERFORM public._apply_paid_exposure_delta(
        '76930000-0000-0000-0000-000000000093'::uuid,
        '72930000-0000-0000-0000-000000000093'::uuid, 37000);
    SELECT potential_ugx INTO v_mid FROM public.gathering_exposure_registration
     WHERE gathering_id = '76930000-0000-0000-0000-000000000093'::uuid;
    IF v_mid <> v_before + 37000 THEN
        RAISE EXCEPTION '[FAIL][D4] the charge did not land (% -> %, expected +37000)', v_before, v_mid;
    END IF;

    PERFORM public._apply_paid_exposure_delta(
        '76930000-0000-0000-0000-000000000093'::uuid,
        '72930000-0000-0000-0000-000000000093'::uuid, -37000);
    SELECT potential_ugx INTO v_after FROM public.gathering_exposure_registration
     WHERE gathering_id = '76930000-0000-0000-0000-000000000093'::uuid;
    IF v_after <> v_before THEN
        RAISE EXCEPTION '[FAIL][D4] compensation is not exact (% -> % -> %, expected back to %)',
            v_before, v_mid, v_after, v_before;
    END IF;

    -- and the compensated round trip left no (a)/(c) drift behind
    v_derived := public._gathering_paid_potential_ugx('76930000-0000-0000-0000-000000000093'::uuid);
    IF v_after <> v_derived THEN
        RAISE EXCEPTION '[FAIL][D4] drift after a compensated round trip: registration %, tier-derived %',
            v_after, v_derived;
    END IF;
    RAISE NOTICE '[PASS][D4] a charge and its compensation cancel exactly (% -> % -> %), no drift', v_before, v_mid, v_after;
END $$;

DO $$
DECLARE
    v_src   TEXT;
    v_calls INT;
BEGIN
    -- [D5] I2, structural half — create_tier's converge branch actually
    -- carries the compensation. This is a source assertion, not a behavioural
    -- one, precisely because the branch is unreachable from one connection
    -- (see [D4]). It is still worth having: it fails if a future edit deletes
    -- the compensating call while leaving the charge, which is the realistic
    -- regression.
    SELECT p.prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = 'create_tier';

    IF v_src NOT LIKE '%S093-I2 converge compensation%' THEN
        RAISE EXCEPTION '[FAIL][D5] create_tier''s converge branch has lost the I2 compensation marker';
    END IF;

    -- exactly two call sites: the charge before the INSERT and the
    -- compensation in the converge branch. The literal `PERFORM
    -- public._apply_paid_exposure_delta(` appears only as a call, never in a
    -- comment in this body.
    v_calls := (length(v_src) - length(replace(v_src, 'PERFORM public._apply_paid_exposure_delta(', '')))
               / length('PERFORM public._apply_paid_exposure_delta(');
    IF v_calls <> 2 THEN
        RAISE EXCEPTION '[FAIL][D5] create_tier has % chokepoint call sites (expected exactly 2: charge + compensation)', v_calls;
    END IF;

    -- and the second one is NEGATED, not a second charge
    IF v_src NOT LIKE '%-(p_price_ugx * p_capacity::BIGINT)%' THEN
        RAISE EXCEPTION '[FAIL][D5] the converge branch does not pass a NEGATED delta — it would charge twice, not compensate';
    END IF;
    RAISE NOTICE '[PASS][D5] create_tier carries exactly 2 chokepoint calls: one charge, one negated compensation';
END $$;

-- ── §E · purchase-time backstop (Task 4) ──────────────────────────────────
-- §C/§D proved the ORGANISER-facing gates (create_tier / amend_tier /
-- go_live). Those all bound POTENTIAL — price x capacity, what could be sold.
-- They are the whole of the design only for as long as potential is the only
-- way exposure can grow. It is not:
--
--   * the frozen `cap_ugx_at_golive` can be lowered administratively after a
--     gathering is already selling (risk decision, dispute, chargeback),
--   * a future tier-mutating path could bypass the chokepoint and move (a)
--     without moving (c) (the drift the 20260809100000 header names),
--   * a gathering can be selling before it is registered at all (PUBLISHED is
--     a ticketable status; go_live is a separate act).
--
-- In every one of those the tier gate has already been passed and cannot be
-- consulted again. So the LAST thing before money is committed to a purchase
-- re-checks the one number the organiser gates never look at: TICKET GROSS —
-- quantity (b) in the 20260809100000 header. That is this section.
--
-- Placement note (why the check reads gross INCLUDING the new ticket): the
-- production wrapper delegates to `_issue_pending_ticket`, which owns lock
-- levels 1 (per-Person advisory) and 2 (tier row FOR UPDATE). The backstop
-- therefore runs AFTER the engine returns, taking lock level 3 (the gathering
-- row) — the only placement that does not INVERT the lock-order contract. The
-- pending ticket already exists at that point, so the comparison is
-- `gross_including_this_ticket > cap`, and a refusal unwinds the insert, the
-- capacity reserve and the PaymentIntentCreated event with it. [E1c] asserts
-- exactly that unwind rather than taking it on trust.
--
-- §E fixtures (suffix ...0093, prefixes 81-8a are unused by §A-§D):
--   org_s   81.. — no history -> ladder L0. Owns ge1.
--   buyer_u 82.. — first buyer (takes the last headroom in [E1]).
--   buyer_v 83.. — second buyer (refused in [E1], accepted in [E2]).
--   org_t   84.. — no history -> L0. Owns ge2 (never goes live).
--   buyer_w 85.. — buyer on the UNREGISTERED gathering ([E3]).
--   ge1     88.. — org_s, PUBLISHED, future. Registered via go_live.
--   ge2     89.. — org_t, PUBLISHED, future. Deliberately NEVER registered.
--
-- The hard ceiling is raised for §E only. §E is not testing the platform
-- ceiling (that race is proven under real contention by
-- s018_concurrency/s018_19_platform_ceiling_race.sh); leaving it at
-- 60,000,000 would let §B/§C's accumulated registrations decide whether §E's
-- go_live succeeds, which would make these assertions depend on unrelated
-- sections.

INSERT INTO auth.users (id) VALUES
    ('00930000-8181-8181-8181-000000000093'),   -- org_s auth
    ('00930000-8282-8282-8282-000000000093'),   -- buyer_u auth
    ('00930000-8383-8383-8383-000000000093'),   -- buyer_v auth
    ('00930000-8484-8484-8484-000000000093'),   -- org_t auth
    ('00930000-8585-8585-8585-000000000093');   -- buyer_w auth

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('81930000-0000-0000-0000-000000000093'::uuid, '00930000-8181-8181-8181-000000000093', 'Organiser S S093', '+256700000951', true),
    ('82930000-0000-0000-0000-000000000093'::uuid, '00930000-8282-8282-8282-000000000093', 'Buyer U S093',     '+256700000952', true),
    ('83930000-0000-0000-0000-000000000093'::uuid, '00930000-8383-8383-8383-000000000093', 'Buyer V S093',     '+256700000953', true),
    ('84930000-0000-0000-0000-000000000093'::uuid, '00930000-8484-8484-8484-000000000093', 'Organiser T S093', '+256700000954', true),
    ('85930000-0000-0000-0000-000000000093'::uuid, '00930000-8585-8585-8585-000000000093', 'Buyer W S093',     '+256700000955', true);

INSERT INTO public.gathering
    (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('88930000-0000-0000-0000-000000000093'::uuid, '81930000-0000-0000-0000-000000000093'::uuid, 'Org S Registered Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', false, 'physical', ARRAY['concert']),
    ('89930000-0000-0000-0000-000000000093'::uuid, '84930000-0000-0000-0000-000000000093'::uuid, 'Org T Unregistered Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', false, 'physical', ARRAY['concert']);

-- Deterministic config for §E (see the fixture note above for the ceiling).
SELECT public.set_platform_money_config(
    '81930000-0000-0000-0000-000000000093'::uuid,
    '[
        {"clean_events": 0, "cap_ugx": 5000000,   "max_concurrent": 1},
        {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
        {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
        {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
    ]'::jsonb, 7, 14, 30000000, 900000000);

DO $$
DECLARE v_src TEXT; v_calls INT;
BEGIN
    -- [E0] structural — the backstop is IN `initiate_ticket_purchase`, and it
    -- takes the level-3 gathering row lock. The behavioural half of the lock
    -- claim cannot be shown from one connection (a lock is only observable
    -- against a second session); that is proven under real contention by
    -- s018_concurrency/s018_17_gathering_cap_race.sh. What this asserts is the
    -- realistic regression: a future body-only CREATE OR REPLACE that keeps
    -- the arithmetic and drops the lock, leaving the gate readable-but-racy.
    SELECT p.prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = 'initiate_ticket_purchase';

    IF v_src NOT LIKE '%S093 exposure-cap purchase backstop%' THEN
        RAISE EXCEPTION '[FAIL][E0] initiate_ticket_purchase carries no exposure-cap backstop';
    END IF;
    IF v_src NOT LIKE '%FROM public.gathering g%FOR UPDATE%' THEN
        RAISE EXCEPTION '[FAIL][E0] the backstop does not take the level-3 gathering row lock — the gross read is unserialised';
    END IF;
    -- vendor + zero-price exclusions are part of the gate's definition, not an
    -- optimisation: a vendor listing fee is vendor-direct money that never
    -- passes through the organiser's settlement, so counting it would refuse
    -- attendee sales for exposure ZUKA does not carry.
    IF v_src NOT LIKE '%t.ticket_type <> ''vendor''%' THEN
        RAISE EXCEPTION '[FAIL][E0] the gross sum does not exclude vendor tickets';
    END IF;
    -- the engine must still be the only thing that mints the ticket — exactly
    -- one delegation, not a re-implemented purchase path.
    v_calls := (length(v_src) - length(replace(v_src, 'public._issue_pending_ticket(', '')))
               / length('public._issue_pending_ticket(');
    IF v_calls <> 1 THEN
        RAISE EXCEPTION '[FAIL][E0] initiate_ticket_purchase has % engine call sites (expected exactly 1)', v_calls;
    END IF;
    RAISE NOTICE '[PASS][E0] initiate_ticket_purchase carries the backstop, the level-3 lock and the vendor exclusion, over exactly one engine call';
END $$;

DO $$
DECLARE
    v_tier   UUID;
    v_reg    public.gathering_exposure_registration%ROWTYPE;
    v_tid    UUID;
    v_amount BIGINT;
    v_n      INT;
    v_sold   INT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', '00930000-8181-8181-8181-000000000093', true);

    -- 20,000 x 100 = 2,000,000 potential, comfortably under org_s's L0 cap of
    -- 5,000,000 — the ORGANISER gates all pass. Everything §E refuses below is
    -- refused by the purchase backstop alone.
    v_tier := public.create_tier('88930000-0000-0000-0000-000000000093'::uuid,
        'Backstop Tier S093', 20000, 100, '8a930000-0000-0000-0000-000000000001'::uuid);
    IF v_tier IS NULL THEN
        RAISE EXCEPTION '[FAIL][E1] fixture tier was not created';
    END IF;

    PERFORM public.go_live('88930000-0000-0000-0000-000000000093'::uuid);

    SELECT * INTO v_reg FROM public.gathering_exposure_registration
     WHERE gathering_id = '88930000-0000-0000-0000-000000000093'::uuid;
    IF v_reg.gathering_id IS NULL OR v_reg.cap_ugx_at_golive <> 5000000 THEN
        RAISE EXCEPTION '[FAIL][E1] ge1 did not register with the L0 cap (row %, cap %)',
            v_reg.gathering_id, v_reg.cap_ugx_at_golive;
    END IF;

    -- Administrative shrink of the FROZEN cap — the exact situation no
    -- organiser gate can see, because they all already ran. 30,000 leaves room
    -- for exactly ONE 20,000 ticket.
    UPDATE public.gathering_exposure_registration
       SET cap_ugx_at_golive = 30000
     WHERE gathering_id = '88930000-0000-0000-0000-000000000093'::uuid;

    -- [E1a] first purchase: gross 0 + 20,000 = 20,000 <= 30,000 — accepted.
    PERFORM set_config('request.jwt.claim.sub', '00930000-8282-8282-8282-000000000093', true);
    SELECT p.ticket_id, p.amount_ugx INTO v_tid, v_amount
      FROM public.initiate_ticket_purchase(
            '88930000-0000-0000-0000-000000000093'::uuid, v_tier,
            '8b930000-0000-0000-0000-000000000001'::uuid) p;
    IF v_tid IS NULL OR v_amount <> 20000 THEN
        RAISE EXCEPTION '[FAIL][E1a] the first (within-cap) purchase did not succeed (ticket %, amount %)', v_tid, v_amount;
    END IF;
    RAISE NOTICE '[PASS][E1a] a purchase that keeps gross within the frozen cap is accepted (20000 <= 30000)';

    -- [E1b] second purchase, DIFFERENT person: gross 20,000 + 20,000 = 40,000
    -- > 30,000 — refused by the backstop. Every organiser gate passed; only
    -- the purchase-time gross check can stop this.
    PERFORM set_config('request.jwt.claim.sub', '00930000-8383-8383-8383-000000000093', true);
    BEGIN
        SELECT p.ticket_id INTO v_tid
          FROM public.initiate_ticket_purchase(
                '88930000-0000-0000-0000-000000000093'::uuid, v_tier,
                '8b930000-0000-0000-0000-000000000002'::uuid) p;
        RAISE EXCEPTION '[FAIL][E1b] a purchase taking gross to 40000 against a 30000 cap was ACCEPTED (ticket %) — no purchase backstop', v_tid;
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_cap_exceeded%' THEN
            RAISE EXCEPTION '[FAIL][E1b] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][E1b] the over-cap purchase is refused (organiser_cap_exceeded)';
    END;

    -- [E1c] the refusal unwound EVERYTHING the engine had already done. The
    -- backstop fires after the pending ticket exists, so "it raised" is not
    -- the same claim as "it wrote nothing" — assert the second one.
    SELECT count(*) INTO v_n FROM public.ticket
     WHERE gathering_id = '88930000-0000-0000-0000-000000000093'::uuid;
    IF v_n <> 1 THEN
        RAISE EXCEPTION '[FAIL][E1c] % ticket rows on ge1 (expected exactly 1 — the refused purchase persisted a ticket)', v_n;
    END IF;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier WHERE id = v_tier;
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][E1c] tickets_sold is % (expected 1 — the refused purchase kept its capacity reserve)', v_sold;
    END IF;
    IF EXISTS (SELECT 1 FROM public.domain_events
                WHERE event_type = 'PaymentIntentCreated'
                  AND recorded_by = '83930000-0000-0000-0000-000000000093'::uuid) THEN
        RAISE EXCEPTION '[FAIL][E1c] the refused purchase left a PaymentIntentCreated event behind';
    END IF;
    RAISE NOTICE '[PASS][E1c] the refused purchase unwound completely: 1 ticket, tickets_sold=1, no PaymentIntentCreated from the loser';
END $$;

DO $$
DECLARE
    v_tier   UUID;
    v_tid    UUID;
    v_vend   BIGINT;
    v_all    BIGINT;
BEGIN
    SELECT id INTO v_tier FROM public.gathering_tier
     WHERE gathering_id = '88930000-0000-0000-0000-000000000093'::uuid
       AND client_key = '8a930000-0000-0000-0000-000000000001'::uuid;

    -- [E2] vendor money is VENDOR-DIRECT (ADR / money posture): it never
    -- passes through the organiser's settlement, so it must be invisible to
    -- the gross sum. Raise the cap to 50,000 — room for a second 20,000
    -- attendee ticket (20,000 + 20,000 = 40,000) but NOT if the 25,000 vendor
    -- listing fee were counted (20,000 + 25,000 + 20,000 = 65,000 > 50,000).
    -- The test is therefore non-vacuous: it fails if the exclusion is dropped.
    UPDATE public.gathering_exposure_registration
       SET cap_ugx_at_golive = 50000
     WHERE gathering_id = '88930000-0000-0000-0000-000000000093'::uuid;

    INSERT INTO public.ticket (gathering_id, ticket_type, status, price_ugx, provenance_origin)
    VALUES ('88930000-0000-0000-0000-000000000093'::uuid, 'vendor', 'ISSUED', 25000, 'vendor_listing_fee');
    -- a price-0 comp ticket rides along; its exclusion is arithmetic (it adds
    -- zero either way), so this is a regression guard on the predicate, not an
    -- independent proof.
    INSERT INTO public.ticket (gathering_id, ticket_type, status, price_ugx, provenance_origin)
    VALUES ('88930000-0000-0000-0000-000000000093'::uuid, 'comp', 'ISSUED', 0, 'comp_issue');

    -- non-vacuity: the vendor row really is there, really is 25,000, and
    -- really would bust the 50,000 cap if counted.
    SELECT COALESCE(SUM(t.price_ugx), 0) INTO v_vend FROM public.ticket t
     WHERE t.gathering_id = '88930000-0000-0000-0000-000000000093'::uuid AND t.ticket_type = 'vendor';
    SELECT COALESCE(SUM(t.price_ugx), 0) INTO v_all FROM public.ticket t
     WHERE t.gathering_id = '88930000-0000-0000-0000-000000000093'::uuid;
    IF v_vend <> 25000 OR v_all + 20000 <= 50000 THEN
        RAISE EXCEPTION '[FAIL][E2] fixture is vacuous (vendor gross %, all-ticket gross %, cap 50000)', v_vend, v_all;
    END IF;

    PERFORM set_config('request.jwt.claim.sub', '00930000-8383-8383-8383-000000000093', true);
    SELECT p.ticket_id INTO v_tid
      FROM public.initiate_ticket_purchase(
            '88930000-0000-0000-0000-000000000093'::uuid, v_tier,
            '8b930000-0000-0000-0000-000000000003'::uuid) p;
    IF v_tid IS NULL THEN
        RAISE EXCEPTION '[FAIL][E2] the purchase was refused — a vendor listing fee is being counted as organiser gross';
    END IF;
    RAISE NOTICE '[PASS][E2] vendor (25000) and price-0 tickets are invisible to the gross sum — the attendee purchase is accepted (40000 <= 50000)';
END $$;

DO $$
DECLARE
    v_tier UUID;
    v_tid  UUID;
    v_cap  BIGINT;
BEGIN
    -- [E3] a gathering can sell BEFORE it goes live (PUBLISHED is ticketable),
    -- so there is no frozen cap to read. The backstop must then resolve the
    -- organiser's cap LIVE from the ladder — otherwise a pre-go-live
    -- gathering is ungated at purchase time.
    IF EXISTS (SELECT 1 FROM public.gathering_exposure_registration r
                WHERE r.gathering_id = '89930000-0000-0000-0000-000000000093'::uuid) THEN
        RAISE EXCEPTION '[FAIL][E3] ge2 is registered — this test needs the UNregistered branch';
    END IF;

    PERFORM set_config('request.jwt.claim.sub', '00930000-8484-8484-8484-000000000093', true);
    v_tier := public.create_tier('89930000-0000-0000-0000-000000000093'::uuid,
        'Unregistered Tier S093', 20000, 100, '8a930000-0000-0000-0000-000000000002'::uuid);

    -- shrink the L0 rung under the ticket price. org_t has no clean history,
    -- so this is the rung it resolves to.
    PERFORM public.set_platform_money_config(
        '81930000-0000-0000-0000-000000000093'::uuid,
        '[
            {"clean_events": 0, "cap_ugx": 10000,     "max_concurrent": 1},
            {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
            {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
            {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
        ]'::jsonb, NULL, NULL, NULL, NULL);
    SELECT o_cap_ugx INTO v_cap FROM public._organiser_cap('84930000-0000-0000-0000-000000000093'::uuid);
    IF v_cap <> 10000 THEN
        RAISE EXCEPTION '[FAIL][E3] the ladder shrink did not take (live cap %) — this test would be vacuous', v_cap;
    END IF;

    -- [E3a] gross 0 + 20,000 > the live cap of 10,000 -> refused.
    PERFORM set_config('request.jwt.claim.sub', '00930000-8585-8585-8585-000000000093', true);
    BEGIN
        SELECT p.ticket_id INTO v_tid
          FROM public.initiate_ticket_purchase(
                '89930000-0000-0000-0000-000000000093'::uuid, v_tier,
                '8b930000-0000-0000-0000-000000000004'::uuid) p;
        RAISE EXCEPTION '[FAIL][E3a] an UNregistered gathering accepted a 20000 purchase against a live cap of 10000 (ticket %)', v_tid;
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_cap_exceeded%' THEN
            RAISE EXCEPTION '[FAIL][E3a] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][E3a] an unregistered gathering gates against the LIVE-resolved ladder cap (organiser_cap_exceeded)';
    END;

    IF EXISTS (SELECT 1 FROM public.ticket t
                WHERE t.gathering_id = '89930000-0000-0000-0000-000000000093'::uuid) THEN
        RAISE EXCEPTION '[FAIL][E3a] the refused pre-go-live purchase persisted a ticket';
    END IF;

    -- [E3b] control: restore the rung and the SAME purchase succeeds. Without
    -- this, [E3a] could be passing for any unrelated reason.
    PERFORM public.set_platform_money_config(
        '81930000-0000-0000-0000-000000000093'::uuid,
        '[
            {"clean_events": 0, "cap_ugx": 5000000,   "max_concurrent": 1},
            {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
            {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
            {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
        ]'::jsonb, NULL, NULL, NULL, NULL);

    PERFORM set_config('request.jwt.claim.sub', '00930000-8585-8585-8585-000000000093', true);
    SELECT p.ticket_id INTO v_tid
      FROM public.initiate_ticket_purchase(
            '89930000-0000-0000-0000-000000000093'::uuid, v_tier,
            '8b930000-0000-0000-0000-000000000005'::uuid) p;
    IF v_tid IS NULL THEN
        RAISE EXCEPTION '[FAIL][E3b] the same purchase failed after the cap was restored — [E3a] proves nothing';
    END IF;
    RAISE NOTICE '[PASS][E3b] with the rung restored the same purchase succeeds — [E3a] refused on the cap, not on an artefact';

    PERFORM set_config('request.jwt.claim.sub', NULL, true);
END $$;

-- ── §F · soft-line sweep (Task 5, circuit-breaker ALERT) ────────────────────
-- ADR-014 posture under test: the sweep FLAGS (appends a domain event), it
-- never ACTS — no config mutation, no refusal, nothing disabled. The hard
-- ceiling needs no sweep (it is enforced synchronously elsewhere); this is
-- purely the founder-facing early-warning line.
--
-- §F builds its OWN registration fixture rather than depending on whatever
-- §A-§E happened to leave "live" (several of their gatherings are still
-- inside their now()+2h/+6h window and so still count toward
-- _platform_live_exposure_ugx()). Every threshold below is computed relative
-- to the TOTAL live exposure measured after the fixture lands, so §F proves
-- the sweep's own logic regardless of what earlier sections contributed.
--
-- §F fixtures (suffix ...0093, prefix 91/98 unused by §A-§E):
--   org_f  91.. — organiser of the fixture gathering (no purchases; the
--                 registration's potential is inserted directly, not earned
--                 through the chokepoint — §F is not re-testing Tasks 1-4).
--   gf     98.. — PUBLISHED, future (now+2h..+6h), so it is unconditionally
--                 "live" per _platform_live_exposure_ugx()'s own predicate.

INSERT INTO auth.users (id) VALUES
    ('00930000-9191-9191-9191-000000000093');   -- org_f auth

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('91930000-0000-0000-0000-000000000093'::uuid, '00930000-9191-9191-9191-000000000093', 'Organiser F S093', '+256700000961', true);

INSERT INTO public.gathering
    (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('98930000-0000-0000-0000-000000000093'::uuid, '91930000-0000-0000-0000-000000000093'::uuid, 'Org F Soft-Line Fixture Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', false, 'physical', ARRAY['concert']);

DO $$
DECLARE
    v_base       BIGINT;   -- whatever §A-§E left "live" before §F's own fixture
    v_fixture    CONSTANT BIGINT := 10000000;
    v_total      BIGINT;   -- v_base + v_fixture, the number the sweep must react to
    v_cnt_before INT;
    v_cnt_after  INT;
    v_cfg_before RECORD;
    v_cfg_after  RECORD;
    v_payload    JSONB;
BEGIN
    v_base := public._platform_live_exposure_ugx();

    INSERT INTO public.gathering_exposure_registration
        (gathering_id, organiser_id, cap_ugx_at_golive, potential_ugx)
    VALUES
        ('98930000-0000-0000-0000-000000000093'::uuid, '91930000-0000-0000-0000-000000000093'::uuid,
         v_fixture, v_fixture);

    v_total := public._platform_live_exposure_ugx();
    IF v_total <> v_base + v_fixture THEN
        RAISE EXCEPTION '[FAIL][F0] fixture registration did not land in live exposure as expected (base % + fixture % <> total %) — this section would be vacuous',
            v_base, v_fixture, v_total;
    END IF;
    RAISE NOTICE '[PASS][F0] §F fixture landed: live exposure now % (base % + fixture %)', v_total, v_base, v_fixture;

    -- [F1] soft line comfortably ABOVE total live exposure -> sweep appends
    -- nothing. A genuine RAISE-worthy failure here is an event appearing
    -- when nothing has crossed anything.
    PERFORM public.set_platform_money_config(
        '91930000-0000-0000-0000-000000000093'::uuid,
        NULL, NULL, NULL, v_total + 1000000, NULL);

    SELECT count(*) INTO v_cnt_before FROM public.domain_events
     WHERE event_type = 'PlatformExposureSoftLineCrossed';
    PERFORM public._exposure_soft_line_sweep();
    SELECT count(*) INTO v_cnt_after FROM public.domain_events
     WHERE event_type = 'PlatformExposureSoftLineCrossed';

    IF v_cnt_after <> v_cnt_before THEN
        RAISE EXCEPTION '[FAIL][F1] sweep appended an event (% -> %) while live exposure % was BELOW the soft line %',
            v_cnt_before, v_cnt_after, v_total, v_total + 1000000;
    END IF;
    RAISE NOTICE '[PASS][F1] live exposure % below soft line % -> sweep appended nothing', v_total, v_total + 1000000;

    -- [F2] shrink the soft line below total live exposure -> sweep appends
    -- EXACTLY ONE PlatformExposureSoftLineCrossed, whose payload carries
    -- both live_exposure_ugx and soft_ceiling_ugx. Also proves the sweep
    -- never mutates platform_money_config itself (ADR-014: flag, don't act).
    PERFORM public.set_platform_money_config(
        '91930000-0000-0000-0000-000000000093'::uuid,
        NULL, NULL, NULL, v_total - 1, NULL);

    SELECT id, ladder, clean_window_days, grace_days, soft_ceiling_ugx, hard_ceiling_ugx
      INTO v_cfg_before FROM public.platform_money_config WHERE id;
    SELECT count(*) INTO v_cnt_before FROM public.domain_events
     WHERE event_type = 'PlatformExposureSoftLineCrossed';

    PERFORM public._exposure_soft_line_sweep();

    SELECT id, ladder, clean_window_days, grace_days, soft_ceiling_ugx, hard_ceiling_ugx
      INTO v_cfg_after FROM public.platform_money_config WHERE id;
    SELECT count(*) INTO v_cnt_after FROM public.domain_events
     WHERE event_type = 'PlatformExposureSoftLineCrossed';

    IF v_cnt_after <> v_cnt_before + 1 THEN
        RAISE EXCEPTION '[FAIL][F2] shrinking the soft line under live exposure % (soft %) did not append exactly one event (% -> %)',
            v_total, v_total - 1, v_cnt_before, v_cnt_after;
    END IF;

    SELECT payload INTO v_payload FROM public.domain_events
     WHERE event_type = 'PlatformExposureSoftLineCrossed'
     ORDER BY recorded_at DESC LIMIT 1;
    IF (v_payload->>'live_exposure_ugx')::BIGINT <> v_total THEN
        RAISE EXCEPTION '[FAIL][F2] event payload live_exposure_ugx (%) does not match actual live exposure (%)',
            v_payload->>'live_exposure_ugx', v_total;
    END IF;
    IF (v_payload->>'soft_ceiling_ugx')::BIGINT <> v_total - 1 THEN
        RAISE EXCEPTION '[FAIL][F2] event payload soft_ceiling_ugx (%) does not match the configured soft line (%)',
            v_payload->>'soft_ceiling_ugx', v_total - 1;
    END IF;

    IF v_cfg_before.ladder             IS DISTINCT FROM v_cfg_after.ladder
    OR v_cfg_before.clean_window_days  IS DISTINCT FROM v_cfg_after.clean_window_days
    OR v_cfg_before.grace_days         IS DISTINCT FROM v_cfg_after.grace_days
    OR v_cfg_before.soft_ceiling_ugx   IS DISTINCT FROM v_cfg_after.soft_ceiling_ugx
    OR v_cfg_before.hard_ceiling_ugx   IS DISTINCT FROM v_cfg_after.hard_ceiling_ugx THEN
        RAISE EXCEPTION '[FAIL][F2] platform_money_config changed across a sweep that fired — the sweep must never ACT, only flag';
    END IF;
    RAISE NOTICE '[PASS][F2] soft line % crossed by live exposure % -> exactly one event, payload correct, config UNCHANGED', v_total - 1, v_total;

    -- [F3] a second sweep inside the same 24h window appends NO second
    -- event, even though the soft line is still crossed (v_total > v_total-1
    -- unchanged since [F2]). A genuine failure here is a duplicate alert.
    SELECT count(*) INTO v_cnt_before FROM public.domain_events
     WHERE event_type = 'PlatformExposureSoftLineCrossed';
    PERFORM public._exposure_soft_line_sweep();
    SELECT count(*) INTO v_cnt_after FROM public.domain_events
     WHERE event_type = 'PlatformExposureSoftLineCrossed';

    IF v_cnt_after <> v_cnt_before THEN
        RAISE EXCEPTION '[FAIL][F3] a second sweep inside the 24h dedupe window appended another event (% -> %)',
            v_cnt_before, v_cnt_after;
    END IF;
    RAISE NOTICE '[PASS][F3] a second sweep within the 24h window appended NO second event — dedupe holds';

    -- restore the soft line so §F leaves no artefact behind that could
    -- confuse a later section (there is none after §F today, but this keeps
    -- the section self-contained if one is ever appended).
    PERFORM public.set_platform_money_config(
        '91930000-0000-0000-0000-000000000093'::uuid,
        NULL, NULL, NULL, 30000000, NULL);
END $$;

-- [F4] the cron job exists, named per this project's hyphenated convention,
-- on an HOURLY schedule (fixed minute, every hour, every day, every month,
-- every day-of-week — a 5-field cron expression of the shape "M * * * *").
DO $$
DECLARE
    v_schedule TEXT;
    v_active   BOOLEAN;
BEGIN
    SELECT schedule, active INTO v_schedule, v_active
      FROM cron.job WHERE jobname = 'exposure-soft-line-sweep';

    IF v_schedule IS NULL THEN
        RAISE EXCEPTION '[FAIL][F4] no cron.job row named ''exposure-soft-line-sweep''';
    END IF;
    IF v_active IS DISTINCT FROM true THEN
        RAISE EXCEPTION '[FAIL][F4] exposure-soft-line-sweep cron job exists but is not active';
    END IF;
    IF v_schedule !~ '^[0-9]+\s+\*\s+\*\s+\*\s+\*$' THEN
        RAISE EXCEPTION '[FAIL][F4] exposure-soft-line-sweep schedule ''%'' is not hourly (expected "<minute> * * * *")', v_schedule;
    END IF;
    RAISE NOTICE '[PASS][F4] cron job exposure-soft-line-sweep exists, active, hourly (schedule ''%'')', v_schedule;
END $$;

ROLLBACK;
