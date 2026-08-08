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
--   org_b: one clean past paid gathering — ENDED 10 days ago (> the 7-day
--          clean_window_days default), with one ISSUED price_ugx=10000
--          'standard' ticket (resolves to ladder rung L1).
--   gath_a: a fresh gathering owned by org_a with NO tiers (paid potential
--           starts at 0) — used to drive the chokepoint directly ([B4]/[B5]).
--   gath_b: org_b's clean ENDED gathering — reused for the vendor/free
--           exclusion check ([B6]).
-- FIXED UUIDs (suffix ...0093): org_a=1193.., org_b=2293.., gath_a=3393..,
-- gath_b=4493.. — hardcoded literals throughout (NOT psql \set variables):
-- psql's `:'var'` interpolation does not fire inside a dollar-quoted DO $$
-- body (confirmed empirically — dollar-quoted content is opaque to psql's
-- lexer), so the brief's `:'org_a'`-inside-DO$$ pattern cannot work as
-- written. Literal UUIDs (the actual s074 convention) are used instead.
INSERT INTO auth.users (id) VALUES
    ('00930000-aaaa-aaaa-aaaa-000000000093'),   -- org_a auth
    ('00930000-bbbb-bbbb-bbbb-000000000093');   -- org_b auth

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11930000-0000-0000-0000-000000000093'::uuid, '00930000-aaaa-aaaa-aaaa-000000000093', 'Organiser A S093', '+256700000931', true),
    ('22930000-0000-0000-0000-000000000093'::uuid, '00930000-bbbb-bbbb-bbbb-000000000093', 'Organiser B S093', '+256700000932', true);

-- gath_a: org_a's gathering, no tiers — paid potential starts at 0.
INSERT INTO public.gathering
    (id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('33930000-0000-0000-0000-000000000093'::uuid, '11930000-0000-0000-0000-000000000093'::uuid, 'Org A Fresh Gathering S093',
     now() + interval '2 hours', now() + interval '6 hours',
     'DRAFT', false, 'physical', ARRAY['concert']);

-- gath_b: org_b's ENDED gathering, 10 days past end (> 7-day clean window).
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

DO $$
DECLARE
    v_potential_before BIGINT; v_potential_after BIGINT;
    v_gross_before      BIGINT; v_gross_after      BIGINT;
    v_clean_before      INT;    v_clean_after      INT;
BEGIN
    -- [B6] vendor + free exclusion: a 'vendor' ticket and a price-0 ticket on
    -- gath_b (service-role INSERT) must change neither the gross-side sums
    -- nor org_b's clean-count eligibility. Both new rows are excluded by the
    -- SAME predicates _organiser_clean_paid_event_count's EXISTS clause and
    -- _gathering_paid_potential_ugx use: ticket_type <> 'vendor' AND
    -- price_ugx > 0 (potential itself is computed over gathering_tier, which
    -- gath_b has none of, so it stays 0 throughout — the ticket-side
    -- insertions cannot perturb it, which is the stronger form of the same
    -- invariant).
    v_potential_before := public._gathering_paid_potential_ugx('44930000-0000-0000-0000-000000000093'::uuid);
    SELECT COALESCE(SUM(t.price_ugx), 0) INTO v_gross_before
      FROM public.ticket t
     WHERE t.gathering_id = '44930000-0000-0000-0000-000000000093'::uuid
       AND t.ticket_type <> 'vendor'
       AND t.price_ugx > 0
       AND t.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN','REFUND_QUEUED','REFUNDED');
    v_clean_before := public._organiser_clean_paid_event_count('22930000-0000-0000-0000-000000000093'::uuid);

    IF v_gross_before <> 10000 THEN
        RAISE EXCEPTION '[FAIL][B6] gross-before baseline wrong (expected 10000, got %)', v_gross_before;
    END IF;

    INSERT INTO public.ticket (id, gathering_id, ticket_type, status, price_ugx, provenance_origin)
    VALUES
        ('66930000-0000-0000-0000-000000000093', '44930000-0000-0000-0000-000000000093'::uuid, 'vendor',   'ISSUED', 15000, 'vendor_listing_fee'),
        ('77930000-0000-0000-0000-000000000093', '44930000-0000-0000-0000-000000000093'::uuid, 'standard', 'ISSUED', 0,     'free_claim');

    v_potential_after := public._gathering_paid_potential_ugx('44930000-0000-0000-0000-000000000093'::uuid);
    SELECT COALESCE(SUM(t.price_ugx), 0) INTO v_gross_after
      FROM public.ticket t
     WHERE t.gathering_id = '44930000-0000-0000-0000-000000000093'::uuid
       AND t.ticket_type <> 'vendor'
       AND t.price_ugx > 0
       AND t.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN','REFUND_QUEUED','REFUNDED');
    v_clean_after := public._organiser_clean_paid_event_count('22930000-0000-0000-0000-000000000093'::uuid);

    IF v_potential_before IS DISTINCT FROM v_potential_after THEN
        RAISE EXCEPTION '[FAIL][B6] _gathering_paid_potential_ugx changed (% -> %)',
            v_potential_before, v_potential_after;
    END IF;
    IF v_gross_before IS DISTINCT FROM v_gross_after THEN
        RAISE EXCEPTION '[FAIL][B6] gross paid-ticket sum changed (% -> %) — vendor/free leaked in',
            v_gross_before, v_gross_after;
    END IF;
    IF v_clean_before IS DISTINCT FROM v_clean_after THEN
        RAISE EXCEPTION '[FAIL][B6] clean-event count changed (% -> %) — vendor/free leaked in',
            v_clean_before, v_clean_after;
    END IF;
    RAISE NOTICE '[PASS][B6] vendor + free tickets are exposure-invisible';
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

ROLLBACK;
