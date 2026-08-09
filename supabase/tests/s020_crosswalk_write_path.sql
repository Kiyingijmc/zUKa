-- =====================================================================
-- S020 (crosswalk-write-path) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S024 (crosswalk-write-path, "Vendor Session G").
-- Suite number: s020 is the next free suite (s004-s019 taken through S023).
--
-- Scope (migration under test):
--   20260709100000_fn_create_vendor_tier.sql
--     create_vendor_tier(p_gathering_id, p_vendor_category_id, p_tier_name,
--                        p_capacity) — the organiser crosswalk write-path.
--
-- Design authority: DESIGN_Vendor_Marketplace.md §4/§5. CONCEPT_In_Event_Vendor_
--   Marketplace.md Ch 3F/3H/9. RS020.md F1 (price authority). Vol 14 Ch2/Ch15.
--   Founder S024 plan-gate rulings D1 (derive price, fail loud), D2 (separate fn,
--   shared 8-cap), F-2 (event ordering), F-3 (money posture), F-4 (in-DRL scope).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
-- broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1]  Organiser designates a vendor tier: create_vendor_tier sets
--        vendor_category_id (crosswalk) + a PLATFORM-DERIVED price_ugx equal to the
--        active vendor_credential_fee for (category, trackability_level) — NOT an
--        organiser-supplied number (there is no price arg). is_active defaults true.
--   [1b] Price is DERIVED, not a constant: a second category with a DIFFERENT fee
--        yields a tier priced at that different fee. Proves the derivation.
--   [1c] Event: exactly one GatheringTierCreated for the tier, carrying
--        vendor_category_id + trackability_tier + the derived price, source
--        rpc:create_vendor_tier (F-2 append-only, reused event type).
--   [2]  END-TO-END (the point of the session, closes R020-F3): a vendor company
--        accepts the organiser's terms and register_vendor_credential() succeeds
--        against the tier created by [1] with NO seeded row — the in-app tier is
--        indistinguishable to the downstream from yesterday's hand-seed.
--   [3]  Non-organiser denied: a Person who is not the gathering's organiser cannot
--        designate a vendor tier on it (insufficient_privilege); no tier created.
--   [4]  anon denied: anon cannot EXECUTE create_vendor_tier (REVOKE FROM anon).
--   [5]  Inactive category rejected (check_violation); no tier created.
--   [6]  Absent category rejected (no_data_found); no tier created.
--   [7]  Missing fee rejected — D1 fail-loud: an active category with no active fee
--        row cannot be priced, so no tier is created (check_violation). No default,
--        no zero-priced tier.
--   [8]  create_tier() attendee path UNREGRESSED: still creates an attendee tier
--        with the organiser-supplied price and vendor_category_id NULL (byte-for-
--        byte preserved; the 3-tap path is untouched).
--   [9]  Direct-write denial on gathering_tier: authenticated cannot INSERT a tier
--        directly (RLS default-deny) — writes only through the RPCs.
--   [10] Shared 8-tier cap (D2): a fresh gathering filled to 8 tiers (mixed
--        attendee + vendor) rejects the 9th create_vendor_tier (check_violation) —
--        proving vendor tiers COUNT toward the same ceiling as attendee tiers.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0020)
--   organiser:  owns G1 + G2, authors the terms template
--   Owner Alpha: owns vendor_company Alpha + team (the acquirer for [2]);
--                also the non-organiser actor for [3]
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('a20a0000-0000-0000-0000-00000000000a'),  -- organiser (G1)
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0020'),   -- owner alpha (vendor + non-organiser)
    -- S093 fixture repair: G2 needs its OWN organiser, distinct from G1's. [8]
    -- gives G1's organiser a paid tier, which registers G1 and (at L0) consumes
    -- the platform's one-concurrent-paid-gathering slot; [10]'s 4 paid attendee
    -- tiers on G2 would otherwise trip organiser_cap_exceeded on the SAME
    -- organiser holding two live paid gatherings — a question [10] (the shared
    -- 8-tier cap) never intended to ask.
    ('a20a0000-0000-0000-0000-00000000000b');  -- organiser (G2)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a2000000-0000-0000-0000-0000000000aa','a20a0000-0000-0000-0000-00000000000a','Organiser S024',    '+256700000200',true),
    ('11111111-1111-1111-1111-111111110020','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0020','Owner Alpha S024',  '+256700000201',true),
    ('a2000000-0000-0000-0000-0000000000bb','a20a0000-0000-0000-0000-00000000000b','Organiser G2 S024', '+256700000202',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c2000000-0000-0000-0000-0000000000cc','Kampala S024','kampala-s024',true);

-- G1: LIVE, discoverable — the main designation + end-to-end gathering.
-- G2: LIVE, discoverable — the 8-cap gathering (isolated from G1 state).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('62000000-0000-0000-0000-000000000001','c2000000-0000-0000-0000-0000000000cc','a2000000-0000-0000-0000-0000000000aa',
     'S024 G1', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL),
    ('62000000-0000-0000-0000-000000000002','c2000000-0000-0000-0000-0000000000cc','a2000000-0000-0000-0000-0000000000bb',
     -- S093 fixture repair: G2's organiser is 'bb', not 'aa' — see person-seed
     -- comment above. G2 was already "isolated from G1 state" by design; this
     -- just extends that isolation to the new exposure-cap axis.
     'S024 G2 (cap)', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL);

-- Platform reference data (direct INSERT as superuser — no client write path).
--   FOOD:     fully-trackable, fee 100000
--   HENNA:    untrackable,     fee 250000  (higher upfront, Ch 3H) — proves [1b]
--   NOFEE:    fully-trackable, active, but NO fee row               — proves [7]
--   INACTIVE: fully-trackable, active=false (has a fee)             — proves [5]
INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES
    ('ca200000-0000-0000-0000-0000000000f0','Food S024','fully',true,1),
    ('ca200000-0000-0000-0000-0000000000f1','Henna S024','untrackable',true,2),
    ('ca200000-0000-0000-0000-0000000000f2','NoFee S024','fully',true,3),
    ('ca200000-0000-0000-0000-0000000000f3','Inactive S024','fully',false,4);

INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES
    ('ca200000-0000-0000-0000-0000000000f0','fully',100000),
    ('ca200000-0000-0000-0000-0000000000f1','untrackable',250000),
    ('ca200000-0000-0000-0000-0000000000f3','fully',999999);  -- inactive category's fee (unreachable via [5])

-- Vendor company + team via the S011 RPCs (fee_cleared DEFAULT true).
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0020';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID;
BEGIN
    v_company := public.create_vendor_company('Alpha Vendor Co S024', NULL, NULL);
    PERFORM set_config('s020.company_alpha', v_company::text, true);
    v_team := public.create_vendor_team(v_company, 'Alpha Crew S024');
    PERFORM set_config('s020.team_alpha', v_team::text, true);
END $$;

-- Organiser authors a reusable terms template (for [2]).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a20a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_ver INT;
BEGIN
    SELECT template_id, version INTO v_tid, v_ver
      FROM public.save_vendor_terms_template('S024 pitch terms; Zuka commission applies.');
    PERFORM set_config('s020.template', v_tid::text, true);
END $$;

-- =========================================================================
-- [1] Organiser designates a vendor tier — crosswalk + platform-derived price.
-- =========================================================================
DO $$
DECLARE v_tier UUID;
BEGIN
    v_tier := public.create_vendor_tier(
        '62000000-0000-0000-0000-000000000001',
        'ca200000-0000-0000-0000-0000000000f0',   -- FOOD (fee 100000)
        'Food Pitch S024', 4);
    PERFORM set_config('s020.food_tier', v_tier::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE
    v_tier UUID := current_setting('s020.food_tier')::uuid;
    v_cat UUID; v_price BIGINT; v_cap INT; v_active BOOLEAN;
BEGIN
    SELECT vendor_category_id, price_ugx, capacity, is_active
      INTO v_cat, v_price, v_cap, v_active
      FROM public.gathering_tier WHERE id = v_tier;
    IF v_cat = 'ca200000-0000-0000-0000-0000000000f0'
       AND v_price = 100000              -- fee-derived, NOT organiser-supplied
       AND v_cap = 4 AND v_active = true
    THEN
        RAISE NOTICE '[PASS][1] vendor tier designated: crosswalk=FOOD, price=100000 (platform fee), capacity=4, active';
    ELSE
        RAISE EXCEPTION '[FAIL][1] cat=% price=% cap=% active=% (want FOOD,100000,4,true)', v_cat, v_price, v_cap, v_active;
    END IF;
END $$;

-- =========================================================================
-- [1b] Price is DERIVED, not a constant — HENNA (fee 250000) prices differently.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO 'a20a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tier UUID;
BEGIN
    v_tier := public.create_vendor_tier(
        '62000000-0000-0000-0000-000000000001',
        'ca200000-0000-0000-0000-0000000000f1',   -- HENNA (fee 250000)
        'Henna Station S024', NULL);
    PERFORM set_config('s020.henna_tier', v_tier::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_price BIGINT;
BEGIN
    SELECT price_ugx INTO v_price FROM public.gathering_tier
     WHERE id = current_setting('s020.henna_tier')::uuid;
    IF v_price = 250000 THEN
        RAISE NOTICE '[PASS][1b] price derivation proven: HENNA tier priced 250000 (its own fee), not FOOD''s 100000';
    ELSE
        RAISE EXCEPTION '[FAIL][1b] HENNA tier price=% (want 250000 — derivation is wrong/constant)', v_price;
    END IF;
END $$;

-- =========================================================================
-- [1c] Event: exactly one GatheringTierCreated carrying the vendor crosswalk.
-- =========================================================================
DO $$
DECLARE v_cnt INT; v_evt_cat TEXT; v_evt_tier TEXT; v_evt_price TEXT; v_src TEXT;
BEGIN
    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE event_type = 'GatheringTierCreated'
       AND aggregate_id = current_setting('s020.food_tier')::uuid;
    SELECT payload->>'vendor_category_id', payload->>'trackability_tier',
           payload->>'price_ugx', metadata->>'source'
      INTO v_evt_cat, v_evt_tier, v_evt_price, v_src
      FROM public.domain_events
     WHERE event_type = 'GatheringTierCreated'
       AND aggregate_id = current_setting('s020.food_tier')::uuid;
    IF v_cnt = 1
       AND v_evt_cat = 'ca200000-0000-0000-0000-0000000000f0'
       AND v_evt_tier = 'fully'
       AND v_evt_price = '100000'
       AND v_src = 'rpc:create_vendor_tier'
    THEN
        RAISE NOTICE '[PASS][1c] GatheringTierCreated emitted once with vendor_category_id + trackability_tier=fully + price 100000 (source rpc:create_vendor_tier)';
    ELSE
        RAISE EXCEPTION '[FAIL][1c] cnt=% cat=% tier=% price=% src=%', v_cnt, v_evt_cat, v_evt_tier, v_evt_price, v_src;
    END IF;
END $$;

-- =========================================================================
-- [2] END-TO-END: register_vendor_credential succeeds against the [1] tier with
--     NO seeded row. Closes R020-F3 (SEEDED-tier backlog item).
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0020';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ticket UUID; v_type TEXT; v_status TEXT; v_price BIGINT; v_vteam UUID;
BEGIN
    -- accept the organiser's terms, then register against the in-app-created tier.
    PERFORM public.accept_vendor_terms(
        current_setting('s020.company_alpha')::uuid,
        '62000000-0000-0000-0000-000000000001',
        current_setting('s020.template')::uuid);

    SELECT ticket_id INTO v_ticket
      FROM public.register_vendor_credential(
             '62000000-0000-0000-0000-000000000001',
             current_setting('s020.food_tier')::uuid,     -- the tier [1] created
             current_setting('s020.team_alpha')::uuid,
             current_setting('s020.template')::uuid);

    RESET ROLE;
    SELECT ticket_type, status, price_ugx, vendor_team_id
      INTO v_type, v_status, v_price, v_vteam
      FROM public.ticket WHERE id = v_ticket;
    IF v_type = 'vendor' AND v_status = 'PAYMENT_PENDING' AND v_price = 100000
       AND v_vteam = current_setting('s020.team_alpha')::uuid
    THEN
        RAISE NOTICE '[PASS][2] register_vendor_credential SUCCEEDED end-to-end against an ORGANISER-CREATED tier (no seed): vendor ticket PAYMENT_PENDING, price 100000, team stamped — closes R020-F3';
    ELSE
        RAISE EXCEPTION '[FAIL][2] type=% status=% price=% vteam=%', v_type, v_status, v_price, v_vteam;
    END IF;
END $$;

-- =========================================================================
-- [3] Non-organiser denied. Owner Alpha (a vendor, NOT G1's organiser) tries to
--     designate a vendor tier on G1 -> insufficient_privilege; no tier created.
-- =========================================================================
-- NOTE (S026): tier counts are read as SUPERUSER (ground truth). Since S026's §6,
-- the gathering_tier SELECT RLS hides vendor tiers from a non-organiser, so a
-- non-organiser-role count would (a) return 0 here and (b) fail to detect a leaked
-- vendor tier — the superuser read keeps the teeth. The DENIAL is still exercised as
-- the real authenticated non-organiser (create_vendor_tier's SECURITY DEFINER
-- ownership guard, keyed on auth.uid()).
RESET ROLE;   -- superuser baseline (ground truth)
DO $$ BEGIN
    PERFORM set_config('s020.f3_before',
        (SELECT count(*)::text FROM public.gathering_tier
          WHERE gathering_id = '62000000-0000-0000-0000-000000000001'), true);
END $$;

SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0020';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.create_vendor_tier(
            '62000000-0000-0000-0000-000000000001',
            'ca200000-0000-0000-0000-0000000000f0','Sneaky Pitch', 1);
        PERFORM set_config('s020.f3_denied', 'NO', true);   -- leak: created!
    EXCEPTION WHEN insufficient_privilege THEN
        PERFORM set_config('s020.f3_denied', 'YES', true);  -- expected
    END;
END $$;

RESET ROLE;   -- superuser: ground-truth after-count + verdict
DO $$
DECLARE
    v_before INT := current_setting('s020.f3_before')::int;
    v_after  INT;
    v_denied TEXT := current_setting('s020.f3_denied');
BEGIN
    SELECT count(*) INTO v_after FROM public.gathering_tier
     WHERE gathering_id = '62000000-0000-0000-0000-000000000001';
    IF v_denied = 'YES' AND v_before = v_after THEN
        RAISE NOTICE '[PASS][3] non-organiser denied (insufficient_privilege); no tier created';
    ELSE
        RAISE EXCEPTION '[FAIL][3] denied=% tier count %->% (want YES, no change)', v_denied, v_before, v_after;
    END IF;
END $$;

-- =========================================================================
-- [4] anon denied — TEETH via effective ACL (has_function_privilege). A runtime
--     anon PERFORM cannot attribute its failure to the EXECUTE revoke: the
--     auth.uid() guard raises the SAME insufficient_privilege, and a leftover jwt
--     `sub` would let the function enter and fail on the ownership guard instead —
--     so a runtime attempt passes even if EXECUTE were re-granted to anon. The ACL
--     query is the only check that catches a re-grant-to-anon regression, and is
--     the verification the migration footer promises. (Catalog query — role-agnostic.)
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public.create_vendor_tier(uuid,uuid,text,integer)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.create_vendor_tier(uuid,uuid,text,integer)','EXECUTE');
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][4] effective ACL: anon has NO EXECUTE, authenticated has EXECUTE (REVOKE FROM anon holds; catches a re-grant-to-anon regression)';
    ELSE
        RAISE EXCEPTION '[FAIL][4] anon_exec=% auth_exec=% (want false,true)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [5] Inactive category rejected (check_violation); no tier created.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a20a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_before INT; v_after INT; v_msg TEXT := '';
BEGIN
    SELECT count(*) INTO v_before FROM public.gathering_tier
     WHERE gathering_id = '62000000-0000-0000-0000-000000000001';
    BEGIN
        PERFORM public.create_vendor_tier(
            '62000000-0000-0000-0000-000000000001',
            'ca200000-0000-0000-0000-0000000000f3','Inactive Pitch', 1);  -- INACTIVE cat
        RAISE EXCEPTION '[FAIL][5] create SUCCEEDED for an inactive category';
    EXCEPTION WHEN check_violation THEN v_msg := SQLERRM;  -- expected; pin the guard
    END;
    RESET ROLE;
    SELECT count(*) INTO v_after FROM public.gathering_tier
     WHERE gathering_id = '62000000-0000-0000-0000-000000000001';
    IF v_before = v_after AND v_msg LIKE '%is inactive%' THEN
        RAISE NOTICE '[PASS][5] inactive category rejected by the INACTIVE guard; no tier created';
    ELSE
        RAISE EXCEPTION '[FAIL][5] before=% after=% msg=% (want unchanged + inactive-guard message)', v_before, v_after, v_msg;
    END IF;
END $$;

-- =========================================================================
-- [6] Absent category rejected (no_data_found); no tier created.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO 'a20a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_before INT; v_after INT;
BEGIN
    SELECT count(*) INTO v_before FROM public.gathering_tier
     WHERE gathering_id = '62000000-0000-0000-0000-000000000001';
    BEGIN
        PERFORM public.create_vendor_tier(
            '62000000-0000-0000-0000-000000000001',
            'ca200000-0000-0000-0000-00000000dead','Ghost Pitch', 1);  -- no such category
        RAISE EXCEPTION '[FAIL][6] create SUCCEEDED for a non-existent category';
    EXCEPTION WHEN no_data_found THEN NULL;  -- expected
    END;
    RESET ROLE;
    SELECT count(*) INTO v_after FROM public.gathering_tier
     WHERE gathering_id = '62000000-0000-0000-0000-000000000001';
    IF v_before = v_after THEN
        RAISE NOTICE '[PASS][6] absent category rejected (no_data_found); no tier created';
    ELSE
        RAISE EXCEPTION '[FAIL][6] tier count moved %->%', v_before, v_after;
    END IF;
END $$;

-- =========================================================================
-- [7] Missing fee rejected — D1 fail-loud. NOFEE is active but has no fee row.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO 'a20a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_before INT; v_after INT; v_msg TEXT := '';
BEGIN
    SELECT count(*) INTO v_before FROM public.gathering_tier
     WHERE gathering_id = '62000000-0000-0000-0000-000000000001';
    BEGIN
        PERFORM public.create_vendor_tier(
            '62000000-0000-0000-0000-000000000001',
            'ca200000-0000-0000-0000-0000000000f2','NoFee Pitch', 1);  -- active, no fee
        RAISE EXCEPTION '[FAIL][7] create SUCCEEDED for a category with no active platform fee (silent mispricing!)';
    EXCEPTION WHEN check_violation THEN v_msg := SQLERRM;  -- expected (D1 fail-loud); pin the guard
    END;
    RESET ROLE;
    SELECT count(*) INTO v_after FROM public.gathering_tier
     WHERE gathering_id = '62000000-0000-0000-0000-000000000001';
    IF v_before = v_after AND v_msg LIKE '%No active platform fee%' THEN
        RAISE NOTICE '[PASS][7] missing fee rejected by the FAIL-LOUD fee guard (D1); no default/zero-priced tier created';
    ELSE
        RAISE EXCEPTION '[FAIL][7] before=% after=% msg=% (want unchanged + fail-loud-fee message)', v_before, v_after, v_msg;
    END IF;
END $$;

-- =========================================================================
-- [8] create_tier() attendee path UNREGRESSED — organiser sets the price,
--     vendor_category_id stays NULL.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO 'a20a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tier UUID; v_price BIGINT; v_cat UUID;
BEGIN
    v_tier := public.create_tier('62000000-0000-0000-0000-000000000001','General S024',5000,100, gen_random_uuid());
    RESET ROLE;
    SELECT price_ugx, vendor_category_id INTO v_price, v_cat
      FROM public.gathering_tier WHERE id = v_tier;
    IF v_price = 5000 AND v_cat IS NULL THEN
        RAISE NOTICE '[PASS][8] create_tier unregressed: attendee tier price=5000 (organiser-set), vendor_category_id NULL';
    ELSE
        RAISE EXCEPTION '[FAIL][8] price=% vendor_category_id=% (want 5000, NULL)', v_price, v_cat;
    END IF;
END $$;

-- =========================================================================
-- [9] Direct-write denial on gathering_tier (authenticated INSERT denied).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a20a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx, capacity, vendor_category_id)
    VALUES ('62000000-0000-0000-0000-000000000001','Direct Hack',1,1,'ca200000-0000-0000-0000-0000000000f0');
    RAISE EXCEPTION '[FAIL][9] authenticated INSERT into gathering_tier SUCCEEDED (must use the RPC)';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][9] direct gathering_tier write denied (RLS default-deny; writes only via RPC)';
END $$;

-- =========================================================================
-- [10] Shared 8-tier cap (D2). Fill G2 to 8 (mixed attendee + vendor), then the
--      9th create_vendor_tier is rejected — vendor tiers count toward the ceiling.
--      G2's organiser is 'b' (S093 fixture repair — see person-seed comment).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a20a0000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE i INT; v_cnt INT; v_msg TEXT := '';
BEGIN
    -- 4 attendee tiers (create_tier) + 4 vendor tiers (create_vendor_tier) = 8.
    FOR i IN 1..4 LOOP
        PERFORM public.create_tier('62000000-0000-0000-0000-000000000002','Attendee '||i, 1000*i, 50, gen_random_uuid());
    END LOOP;
    FOR i IN 1..4 LOOP
        PERFORM public.create_vendor_tier(
            '62000000-0000-0000-0000-000000000002',
            'ca200000-0000-0000-0000-0000000000f0','Vendor Pitch '||i, 2);
    END LOOP;

    SELECT count(*) INTO v_cnt FROM public.gathering_tier
     WHERE gathering_id = '62000000-0000-0000-0000-000000000002';
    IF v_cnt <> 8 THEN
        RAISE EXCEPTION '[FAIL][10] setup expected 8 tiers, got %', v_cnt;
    END IF;

    -- the 9th (a vendor tier) must be rejected by the shared cap.
    BEGIN
        PERFORM public.create_vendor_tier(
            '62000000-0000-0000-0000-000000000002',
            'ca200000-0000-0000-0000-0000000000f0','Vendor Pitch 9', 2);
        RAISE EXCEPTION '[FAIL][10] 9th tier CREATED past the shared 8-cap';
    EXCEPTION WHEN check_violation THEN v_msg := SQLERRM;  -- expected; pin the CAP guard
    END;
    IF v_msg LIKE '%max 8%' THEN
        RAISE NOTICE '[PASS][10] shared 8-cap holds: 4 attendee + 4 vendor tiers fill it, 9th vendor tier rejected by the CAP guard (vendor tiers count toward the ceiling)';
    ELSE
        RAISE EXCEPTION '[FAIL][10] 9th rejected but not by the cap guard (msg=%)', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [11] No spurious events on the rejected paths (append-only discipline, F-2).
--      G1 saw exactly 3 SUCCESSFUL tier creates: [1] food (vendor) + [1b] henna
--      (vendor) + [8] general (attendee). The rejected paths [3]/[5]/[6]/[7] and
--      the direct-write [9] must have emitted ZERO GatheringTierCreated for G1 —
--      no half-failed create leaks an event into the immutable store.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_cnt INT;
BEGIN
    SELECT count(*) INTO v_cnt FROM public.domain_events
     WHERE event_type = 'GatheringTierCreated'
       AND payload->>'gathering_id' = '62000000-0000-0000-0000-000000000001';
    IF v_cnt = 3 THEN
        RAISE NOTICE '[PASS][11] exactly 3 GatheringTierCreated for G1 (food+henna+general); the rejected paths emitted none (append-only, no spurious events)';
    ELSE
        RAISE EXCEPTION '[FAIL][11] G1 GatheringTierCreated=% (want 3 — a rejected path leaked a spurious event?)', v_cnt;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S024] all assertions passed — organiser crosswalk write-path (create_vendor_tier) verified';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S024 suite complete (transaction rolled back; no test data persisted) ---'
