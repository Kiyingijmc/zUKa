-- ============================================================================
-- S048 hosting-idempotency-client-key — create_gathering + create_tier gain an
-- idempotency client_key (Hosting robustness A1). This suite proves, hard-fail:
--
--   Gathering:
--     [1] same-key convergence: two calls, same p_client_key → ONE row, SAME id
--     [2] exactly ONE GatheringCreated event after a converged replay (ADR-015)
--     [3] distinct keys → distinct rows (+ a second event)
--     [4] cross-organiser same-key ISOLATION: organiser B may reuse A's key,
--         no collision, no leak (partial unique index is organiser-scoped)
--     [5] NULL client_key → rejected (check_violation)
--   Tier:
--     [6] same-key convergence: two calls, same p_client_key → ONE tier, SAME id
--     [7] exactly ONE GatheringTierCreated event after a converged replay
--     [8] distinct keys → distinct tiers
--     [9] cross-gathering same-key ISOLATION (tier key is gathering-scoped)
--    [10] 8th-tier replay CONVERGES (does not trip the 8-cap); a 9th DISTINCT
--         key still trips the cap (existing guard preserved)
--    [11] NULL client_key → rejected
--   Grants / anon:
--    [12] has_function_privilege live: anon=false, authenticated=true on BOTH
--         recreated signatures (post-DROP+recreate ACL, not the migration text)
--    [13] anon role is DENIED calling either function (42501)
--
-- Run:
--   PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
--     -v ON_ERROR_STOP=1 -f supabase/tests/s048_hosting_idempotency.sql
--
-- HARD-FAIL: every assertion RAISEs EXCEPTION on defect (aborts non-zero).
-- CLEANUP: entire suite runs in ONE ROLLBACK txn — that IS the cleanup. The
--   append-only domain_events rows created here roll back with everything else
--   (append-only forbids DELETE, so ROLLBACK is the only path — mirrors s004).
-- ============================================================================

\set ON_ERROR_STOP on

BEGIN;

-- Fixed UUIDs — S048 only; chosen not to overlap production/other-suite data.
INSERT INTO auth.users (id) VALUES
    ('a0480000-0480-0480-0480-000000000001'),   -- organiser A
    ('a0480000-0480-0480-0480-000000000002');   -- organiser B

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('b0480000-0480-0480-0480-000000000001',
     'a0480000-0480-0480-0480-000000000001', 'S048 Organiser A', '+256700004801', true),
    ('b0480000-0480-0480-0480-000000000002',
     'a0480000-0480-0480-0480-000000000002', 'S048 Organiser B', '+256700004802', true);

INSERT INTO public.venue (id, name, slug, city, country_code, is_active)
VALUES ('c0480000-0480-0480-0480-000000000001', 'S048 Venue',
        'zzz-s048-idem-venue', 'Kampala', 'UG', true);

DO $$
DECLARE
    c_org_a      UUID := 'b0480000-0480-0480-0480-000000000001';
    c_org_b      UUID := 'b0480000-0480-0480-0480-000000000002';
    c_auth_a     UUID := 'a0480000-0480-0480-0480-000000000001';
    c_auth_b     UUID := 'a0480000-0480-0480-0480-000000000002';
    c_venue      UUID := 'c0480000-0480-0480-0480-000000000001';

    k1           UUID := '11110480-0000-0000-0000-000000000001';  -- gathering key (reused A & B)
    k2           UUID := '11110480-0000-0000-0000-000000000002';  -- distinct gathering key
    tk1          UUID := '22220480-0000-0000-0000-000000000001';  -- tier key (reused across gatherings)
    tk2          UUID := '22220480-0000-0000-0000-000000000002';  -- distinct tier key

    v_g1a        UUID;  -- A's gathering via k1 (first call)
    v_g1a_rep    UUID;  -- A's gathering via k1 (replay)
    v_g2a        UUID;  -- A's gathering via k2
    v_g1b        UUID;  -- B's gathering via k1 (cross-organiser)
    v_g_for_tier UUID;  -- a second A gathering to host the cross-gathering tier
    v_g_cap      UUID;  -- gathering used for the 8-cap replay test

    v_t1         UUID;
    v_t1_rep     UUID;
    v_t2         UUID;
    v_t_cross    UUID;
    v_t8         UUID;
    v_t8_rep     UUID;

    v_cnt        BIGINT;
    v_anon       BOOLEAN;
    v_auth       BOOLEAN;
    v_denied     BOOLEAN;
    v_start      TIMESTAMPTZ := now() + interval '7 days';
    v_end        TIMESTAMPTZ := now() + interval '7 days' + interval '4 hours';
    i            INT;
    v_key        UUID;
BEGIN
    -- Authenticate as organiser A.
    PERFORM set_config('request.jwt.claim.sub', c_auth_a::text, true);

    -- =====================================================================
    -- [1] Gathering same-key convergence
    -- =====================================================================
    v_g1a := public.create_gathering(
        c_org_a, c_venue, 'S048 Idem Gathering', v_start, v_end, ARRAY['concert'], 'physical', k1);
    v_g1a_rep := public.create_gathering(
        c_org_a, c_venue, 'S048 Idem Gathering (replay)', v_start, v_end, ARRAY['concert'], 'physical', k1);

    IF v_g1a = v_g1a_rep THEN RAISE NOTICE '[PASS][1.1] same key → same gathering id returned';
    ELSE RAISE EXCEPTION '[FAIL][1.1] same key returned different ids (% vs %)', v_g1a, v_g1a_rep; END IF;

    SELECT count(*) INTO v_cnt FROM public.gathering
      WHERE organiser_id = c_org_a AND client_key = k1;
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][1.2] exactly ONE gathering row for the reused key';
    ELSE RAISE EXCEPTION '[FAIL][1.2] % gathering rows for the reused key (expected 1)', v_cnt; END IF;

    -- =====================================================================
    -- [2] Exactly ONE GatheringCreated event after the converged replay
    -- =====================================================================
    SELECT count(*) INTO v_cnt FROM public.domain_events
      WHERE aggregate_id = v_g1a AND event_type = 'GatheringCreated';
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][2] converged replay emitted NO second GatheringCreated event (=1)';
    ELSE RAISE EXCEPTION '[FAIL][2] GatheringCreated events=% after replay (expected 1)', v_cnt; END IF;

    -- =====================================================================
    -- [3] Distinct key → distinct gathering (+ its own event)
    -- =====================================================================
    v_g2a := public.create_gathering(
        c_org_a, c_venue, 'S048 Distinct Gathering', v_start, v_end, ARRAY['comedy'], 'physical', k2);
    IF v_g2a <> v_g1a THEN RAISE NOTICE '[PASS][3.1] distinct key → distinct gathering id';
    ELSE RAISE EXCEPTION '[FAIL][3.1] distinct key returned the same gathering id'; END IF;

    SELECT count(*) INTO v_cnt FROM public.domain_events
      WHERE aggregate_id = v_g2a AND event_type = 'GatheringCreated';
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][3.2] distinct-key gathering has its own GatheringCreated event';
    ELSE RAISE EXCEPTION '[FAIL][3.2] distinct-key gathering events=% (expected 1)', v_cnt; END IF;

    -- =====================================================================
    -- [4] Cross-organiser same-key ISOLATION — B reuses A's k1, no collision
    -- =====================================================================
    PERFORM set_config('request.jwt.claim.sub', c_auth_b::text, true);
    v_g1b := public.create_gathering(
        c_org_b, c_venue, 'S048 Org-B Same Key', v_start, v_end, ARRAY['arts'], 'physical', k1);
    IF v_g1b <> v_g1a THEN RAISE NOTICE '[PASS][4.1] organiser B reusing A''s key → a DISTINCT gathering (index is organiser-scoped)';
    ELSE RAISE EXCEPTION '[FAIL][4.1] organiser B''s same-key call collided onto A''s gathering (cross-organiser leak!)'; END IF;

    SELECT count(*) INTO v_cnt FROM public.gathering WHERE client_key = k1;
    IF v_cnt = 2 THEN RAISE NOTICE '[PASS][4.2] two gatherings share key k1 across two organisers, no conflict';
    ELSE RAISE EXCEPTION '[FAIL][4.2] % rows carry k1 (expected 2: one per organiser)', v_cnt; END IF;
    PERFORM set_config('request.jwt.claim.sub', c_auth_a::text, true);  -- back to A

    -- =====================================================================
    -- [5] NULL client_key rejected on create_gathering
    -- =====================================================================
    BEGIN
        PERFORM public.create_gathering(
            c_org_a, c_venue, 'S048 No Key', v_start, v_end, ARRAY['concert'], 'physical', NULL);
        RAISE EXCEPTION '[FAIL][5] create_gathering accepted a NULL client_key';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][5] create_gathering rejects a NULL client_key (check_violation)';
    END;

    -- =====================================================================
    -- [6] Tier same-key convergence (on A's gathering v_g1a)
    -- =====================================================================
    -- S093: capacities lowered (200 -> 20 here, 50 -> 10 at [8]) so this
    -- gathering's paid potential (2,000,000 + 2,500,000 = 4,500,000) stays
    -- under the L0 exposure cap of 5,000,000. Nothing in §§6-9 reads price or
    -- capacity — they assert idempotency-key convergence — so the numbers are
    -- free to move. At the ORIGINAL 100,000 x 200 = 20,000,000 the new
    -- create_tier gate correctly refuses the fixture.
    v_t1     := public.create_tier(v_g1a, 'Ordinary', 100000, 20, tk1);
    v_t1_rep := public.create_tier(v_g1a, 'Ordinary (replay)', 100000, 20, tk1);
    IF v_t1 = v_t1_rep THEN RAISE NOTICE '[PASS][6.1] same key → same tier id returned';
    ELSE RAISE EXCEPTION '[FAIL][6.1] same tier key returned different ids (% vs %)', v_t1, v_t1_rep; END IF;

    SELECT count(*) INTO v_cnt FROM public.gathering_tier
      WHERE gathering_id = v_g1a AND client_key = tk1;
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][6.2] exactly ONE tier row for the reused key';
    ELSE RAISE EXCEPTION '[FAIL][6.2] % tier rows for the reused key (expected 1)', v_cnt; END IF;

    -- =====================================================================
    -- [7] Exactly ONE GatheringTierCreated event after the converged replay
    -- =====================================================================
    SELECT count(*) INTO v_cnt FROM public.domain_events
      WHERE aggregate_id = v_t1 AND event_type = 'GatheringTierCreated';
    IF v_cnt = 1 THEN RAISE NOTICE '[PASS][7] converged tier replay emitted NO second event (=1)';
    ELSE RAISE EXCEPTION '[FAIL][7] GatheringTierCreated events=% after replay (expected 1)', v_cnt; END IF;

    -- =====================================================================
    -- [8] Distinct key → distinct tier
    -- =====================================================================
    v_t2 := public.create_tier(v_g1a, 'VIP', 250000, 10, tk2);   -- S093: 50 -> 10, see [6]
    IF v_t2 <> v_t1 THEN RAISE NOTICE '[PASS][8] distinct tier key → distinct tier id';
    ELSE RAISE EXCEPTION '[FAIL][8] distinct tier key returned the same tier id'; END IF;

    -- S093 fixture repair: [6]'s first paid tier registered v_g1a and (at L0)
    -- consumed organiser A's one-concurrent-paid-gathering slot. [9] and [10]
    -- deliberately reuse the SAME organiser A on fresh gatherings — that shared
    -- organiser is the very thing [9] is proving isolation for (tier keys are
    -- gathering-scoped, not organiser-scoped), so we do not split the organiser
    -- the way the other S093 fixture repairs do. Instead, retire v_g1a: push it
    -- into the past so it no longer satisfies the live predicate
    -- (`_platform_live_exposure_ugx` / the concurrency count both require
    -- `now() < COALESCE(ends_at, starts_at + 24h)`), which frees the slot for
    -- the next gathering to register. v_g1a is not read again after this point
    -- (its remaining uses, [11]/[13], both fail before the exposure gate runs —
    -- a NULL client_key and an anon EXECUTE denial, respectively).
    UPDATE public.gathering
       SET starts_at = now() - interval '2 hours',
           ends_at   = now() - interval '1 hour'
     WHERE id = v_g1a;

    -- =====================================================================
    -- [9] Cross-gathering same-key ISOLATION — reuse tk1 on a second gathering
    -- =====================================================================
    v_g_for_tier := public.create_gathering(
        c_org_a, c_venue, 'S048 Second Gathering', v_start, v_end, ARRAY['music'], 'physical',
        '11110480-0000-0000-0000-0000000000f2');
    v_t_cross := public.create_tier(v_g_for_tier, 'Ordinary', 100000, 20, tk1);   -- S093: 200 -> 20, see [6]
    IF v_t_cross <> v_t1 THEN RAISE NOTICE '[PASS][9.1] same tier key on a DIFFERENT gathering → a distinct tier (index is gathering-scoped)';
    ELSE RAISE EXCEPTION '[FAIL][9.1] same tier key across gatherings collided (cross-gathering leak!)'; END IF;

    SELECT count(*) INTO v_cnt FROM public.gathering_tier WHERE client_key = tk1;
    IF v_cnt = 2 THEN RAISE NOTICE '[PASS][9.2] two tiers share key tk1 across two gatherings, no conflict';
    ELSE RAISE EXCEPTION '[FAIL][9.2] % tiers carry tk1 (expected 2)', v_cnt; END IF;

    -- S093 fixture repair: [9]'s tier registered v_g_for_tier, again consuming
    -- organiser A's one concurrent slot (v_g1a was already retired above). [10]
    -- registers yet another fresh gathering for the same organiser A — retire
    -- v_g_for_tier the same way. It is not read again after this point.
    UPDATE public.gathering
       SET starts_at = now() - interval '2 hours',
           ends_at   = now() - interval '1 hour'
     WHERE id = v_g_for_tier;

    -- =====================================================================
    -- [10] 8th-tier replay CONVERGES (does not trip the cap); 9th distinct trips
    -- =====================================================================
    v_g_cap := public.create_gathering(
        c_org_a, c_venue, 'S048 Cap Gathering', v_start, v_end, ARRAY['concert'], 'physical',
        '11110480-0000-0000-0000-0000000000ca');
    -- Fill exactly 8 tiers with distinct keys; remember the 8th key + id.
    FOR i IN 1..8 LOOP
        v_key := ('22220480-0000-0000-0000-0000000000' || lpad(i::text, 2, '0'))::uuid;
        v_t8 := public.create_tier(v_g_cap, 'Cap tier ' || i, 1000 * i, 10, v_key);
    END LOOP;  -- v_key / v_t8 now hold the 8th tier's key + id

    -- Replay the 8th tier's key: must converge (return same id), NOT hit the cap.
    v_t8_rep := public.create_tier(v_g_cap, 'Cap tier 8 (replay)', 8000, 10, v_key);
    IF v_t8_rep = v_t8 THEN RAISE NOTICE '[PASS][10.1] replaying the 8th tier CONVERGES (same id), does not trip the 8-cap';
    ELSE RAISE EXCEPTION '[FAIL][10.1] 8th-tier replay id=% (expected %)', v_t8_rep, v_t8; END IF;

    SELECT count(*) INTO v_cnt FROM public.gathering_tier WHERE gathering_id = v_g_cap;
    IF v_cnt = 8 THEN RAISE NOTICE '[PASS][10.2] still exactly 8 tiers after the replay';
    ELSE RAISE EXCEPTION '[FAIL][10.2] % tiers after replay (expected 8)', v_cnt; END IF;

    -- A 9th tier with a DISTINCT key must still trip the cap (guard preserved).
    BEGIN
        PERFORM public.create_tier(v_g_cap, 'Cap tier 9', 9000, 10,
            '22220480-0000-0000-0000-000000000009');
        RAISE EXCEPTION '[FAIL][10.3] a 9th distinct-key tier was accepted (cap breached!)';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][10.3] a 9th distinct-key tier still trips the 8-cap (existing guard intact)';
    END;

    -- =====================================================================
    -- [11] NULL client_key rejected on create_tier
    -- =====================================================================
    BEGIN
        PERFORM public.create_tier(v_g1a, 'No Key Tier', 5000, 10, NULL);
        RAISE EXCEPTION '[FAIL][11] create_tier accepted a NULL client_key';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][11] create_tier rejects a NULL client_key (check_violation)';
    END;

    -- =====================================================================
    -- [12] Grants live (post-DROP+recreate ACL) — anon=false, authenticated=true
    -- =====================================================================
    SELECT has_function_privilege('anon',
        'public.create_gathering(uuid,uuid,text,timestamptz,timestamptz,text[],text,uuid)', 'EXECUTE'),
           has_function_privilege('authenticated',
        'public.create_gathering(uuid,uuid,text,timestamptz,timestamptz,text[],text,uuid)', 'EXECUTE')
      INTO v_anon, v_auth;
    IF v_anon = false AND v_auth = true THEN RAISE NOTICE '[PASS][12.1] create_gathering ACL: anon=f, authenticated=t';
    ELSE RAISE EXCEPTION '[FAIL][12.1] create_gathering ACL anon=% auth=% (expected f,t)', v_anon, v_auth; END IF;

    SELECT has_function_privilege('anon',
        'public.create_tier(uuid,text,bigint,integer,uuid,integer)', 'EXECUTE'),
           has_function_privilege('authenticated',
        'public.create_tier(uuid,text,bigint,integer,uuid,integer)', 'EXECUTE')
      INTO v_anon, v_auth;
    IF v_anon = false AND v_auth = true THEN RAISE NOTICE '[PASS][12.2] create_tier ACL: anon=f, authenticated=t';
    ELSE RAISE EXCEPTION '[FAIL][12.2] create_tier ACL anon=% auth=% (expected f,t)', v_anon, v_auth; END IF;

    -- =====================================================================
    -- [13] anon ROLE is denied calling either function (42501)
    -- =====================================================================
    PERFORM set_config('request.jwt.claim.sub', NULL, true);
    EXECUTE 'SET ROLE anon';
    v_denied := false;
    BEGIN
        EXECUTE 'SELECT public.create_gathering($1,$2,$3,$4,$5,$6,$7,$8)'
            USING c_org_a, c_venue, 'anon breach', v_start, v_end, ARRAY['concert'], 'physical',
                  '11110480-0000-0000-0000-0000000000ab'::uuid;
    EXCEPTION WHEN insufficient_privilege THEN v_denied := true;
    END;
    IF v_denied THEN RAISE NOTICE '[PASS][13.1] anon role DENIED create_gathering (42501)';
    ELSE EXECUTE 'RESET ROLE'; RAISE EXCEPTION '[FAIL][13.1] anon called create_gathering (grant leak!)'; END IF;

    v_denied := false;
    BEGIN
        EXECUTE 'SELECT public.create_tier($1,$2,$3,$4,$5)'
            USING v_g1a, 'anon tier', 5000, 10, '22220480-0000-0000-0000-0000000000ab'::uuid;
    EXCEPTION WHEN insufficient_privilege THEN v_denied := true;
    END;
    EXECUTE 'RESET ROLE';
    IF v_denied THEN RAISE NOTICE '[PASS][13.2] anon role DENIED create_tier (42501)';
    ELSE RAISE EXCEPTION '[FAIL][13.2] anon called create_tier (grant leak!)'; END IF;

    RAISE NOTICE '[S048] all assertions passed — idempotency client keys hold on both organiser writes';
END;
$$;

RESET ROLE;
ROLLBACK;

\echo '--- s048 suite complete (transaction rolled back; no test data persisted) ---'
