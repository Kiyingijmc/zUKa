-- =====================================================================
-- S028 (attendee-free-ticket-path) — verification suite  [s025]
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S028 (attendee-free-ticket-path).
-- Suite number: s025 is the next free suite (s024 taken by S027).
--
-- Scope (migrations under test):
--   20260711100000_ticket_free_claim_provenance.sql
--     provenance_origin +'free_claim'; partial UNIQUE dedupe index
--   20260711100001_fn_claim_free_ticket.sql
--     claim_free_ticket(p_gathering_id,p_tier_id) -> (ticket_id, ticket_ref)
--
-- WHY (RFDES01-F3, M0): free-first launch (ADR-026) had no attendee free path —
--   initiate_ticket_purchase hard-rejects price_ugx<=0. claim_free_ticket is the
--   direct-issue path for a FREE tier. The heart of the session is the
--   PRICE-SPACE PARTITION: a tier is claimable (price=0) XOR purchasable
--   (price>0) — never both, never neither. Proven BOTH directions ([2a]/[2b]).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so
--   a broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an
--   EXCEPTION. No NOTICE-only "tests" (trap #5).
--
-- Assertions:
--   [1]  HAPPY: A claims a free tier -> ISSUED, qr_token NON-NULL, price 0,
--        provenance 'free_claim', owner=purchaser=A, tickets_sold=1, and
--        EXACTLY ONE TicketClaimed event carrying NO qr_token (trap #6).
--   [2a] PARTITION (claim rejects paid): A claims a PAID tier -> check_violation;
--        no ticket, tickets_sold unchanged, no event.
--   [2b] PARTITION (initiate rejects free, NON-REGRESSION): initiate_ticket_purchase
--        on a FREE tier still rejects check_violation; tickets_sold unchanged,
--        no PaymentIntentCreated. Together with [2a] the price space is partitioned.
--   [3]  VENDOR reject: A claims a vendor tier -> check_violation; no ticket.
--   [4]  DEDUPE pre-check: A claims the same gathering again -> ZK409; still
--        exactly one free_claim ticket for (A, G1).
--   [4b] DEDUPE index TEETH: a raw duplicate free_claim ISSUED ticket for
--        (A, G1) -> unique_violation (the backstop has teeth, function-independent).
--   [5]  CAPACITY: on a capacity=1 free tier, one claim ISSUED, a second (other
--        Person) -> ZK410 sold out (S029 code); tickets_sold=1, exactly one ticket.
--   [6]  UNLIMITED: on a capacity=NULL free tier, THREE distinct Persons all
--        claim successfully (NULL capacity is never sold out); tickets_sold=3.
--   [7]  GRANT hygiene: has_function_privilege anon=f / authenticated=t (real ACL
--        assert, not vacuous), AND an anon-role call is DENIED (insufficient_privilege).
--   [8]  NO SPURIOUS EVENT: total TicketClaimed events across the suite == the 5
--        successful claims (1+1+3) — every rejection emitted none (trap #3).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0025)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('0250a000-0000-0000-0000-00000000000a'),  -- organiser
    ('0250b000-0000-0000-0000-00000000000b'),  -- attendee A
    ('0250c000-0000-0000-0000-00000000000c'),  -- attendee B
    ('0250d000-0000-0000-0000-00000000000d'),  -- attendee C
    ('0250e000-0000-0000-0000-00000000000e');  -- vendor owner

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('02500000-0000-0000-0000-0000000000a0','0250a000-0000-0000-0000-00000000000a','Organiser S028','+256700000250',true),
    ('02500000-0000-0000-0000-0000000000b0','0250b000-0000-0000-0000-00000000000b','Attendee A S028','+256700000251',true),
    ('02500000-0000-0000-0000-0000000000c0','0250c000-0000-0000-0000-00000000000c','Attendee B S028','+256700000252',true),
    ('02500000-0000-0000-0000-0000000000d0','0250d000-0000-0000-0000-00000000000d','Attendee C S028','+256700000253',true),
    ('02500000-0000-0000-0000-0000000000e0','0250e000-0000-0000-0000-00000000000e','Owner V S028','+256700000254',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('02500000-0000-0000-0000-0000000000f0','Kampala S028','kampala-s028',true);

-- G1: mixed tiers (free/paid/vendor). G2: capacity=1 free. G3: unlimited free.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('02510000-0000-0000-0000-000000000001','02500000-0000-0000-0000-0000000000f0','02500000-0000-0000-0000-0000000000a0',
     'S028 G1 mixed', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'physical',ARRAY['concert'], NULL),
    ('02510000-0000-0000-0000-000000000002','02500000-0000-0000-0000-0000000000f0','02500000-0000-0000-0000-0000000000a0',
     'S028 G2 cap1',  now()+interval '2h', now()+interval '6h','PUBLISHED',true,'physical',ARRAY['concert'], NULL),
    ('02510000-0000-0000-0000-000000000003','02500000-0000-0000-0000-0000000000f0','02500000-0000-0000-0000-0000000000a0',
     'S028 G3 unlimited', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'physical',ARRAY['concert'], NULL);

-- Vendor reference data (for the [3] vendor tier).
INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES ('025ca000-0000-0000-0000-0000000000f0','Food S028','fully',true,1);
-- Fee = 0 DELIBERATELY: a free-priced vendor tier is the ONLY way a vendor tier
-- reaches guard 5 (the price partition, guard 4, rejects any priced vendor tier
-- first). This isolates the vendor-tier reject — a free vendor SLOT is still not
-- a free attendee TICKET.
INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES ('025ca000-0000-0000-0000-0000000000f0','fully',0);

-- Organiser authors the tiers.
SET LOCAL "request.jwt.claim.sub" TO '0250a000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tpl UUID;
BEGIN
    -- G1: free @0 (cap 100), paid @5000 (cap 100), vendor tier.
    PERFORM set_config('s025.g1_free', public.create_tier('02510000-0000-0000-0000-000000000001','Free GA S028', 0, 100, gen_random_uuid())::text, true);
    PERFORM set_config('s025.g1_paid', public.create_tier('02510000-0000-0000-0000-000000000001','Paid VIP S028', 5000, 100, gen_random_uuid())::text, true);
    SELECT template_id INTO v_tpl FROM public.save_vendor_terms_template('S028 pitch terms; Zuka commission applies.');
    PERFORM set_config('s025.g1_vendor',
        public.create_vendor_tier('02510000-0000-0000-0000-000000000001','025ca000-0000-0000-0000-0000000000f0','Food Pitch S028', 4)::text, true);
    -- G2: free @0 capacity 1.
    PERFORM set_config('s025.g2_cap1', public.create_tier('02510000-0000-0000-0000-000000000002','Free Cap1 S028', 0, 1, gen_random_uuid())::text, true);
    -- G3: free @0 capacity NULL (unlimited).
    PERFORM set_config('s025.g3_unl',  public.create_tier('02510000-0000-0000-0000-000000000003','Free Unlimited S028', 0, NULL, gen_random_uuid())::text, true);
END $$;
RESET ROLE;

-- =========================================================================
-- [1] HAPPY PATH — A claims the free tier.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0250b000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_ref TEXT;
BEGIN
    SELECT ticket_id, ticket_ref INTO v_tid, v_ref
      FROM public.claim_free_ticket('02510000-0000-0000-0000-000000000001', current_setting('s025.g1_free')::uuid);
    PERFORM set_config('s025.a_ticket', v_tid::text, true);
    PERFORM set_config('s025.a_ref', v_ref, true);
END $$;
RESET ROLE;
DO $$
DECLARE
    v_tid UUID := current_setting('s025.a_ticket')::uuid;
    v_status TEXT; v_qr UUID; v_price BIGINT; v_prov TEXT; v_owner UUID; v_purch UUID;
    v_sold INT; v_evt INT; v_has_qr BOOLEAN;
BEGIN
    SELECT status, qr_token, price_ugx, provenance_origin, owner_id, original_purchaser_id
      INTO v_status, v_qr, v_price, v_prov, v_owner, v_purch
      FROM public.ticket WHERE id = v_tid;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier WHERE id = current_setting('s025.g1_free')::uuid;
    SELECT count(*), bool_or(payload ? 'qr_token') INTO v_evt, v_has_qr
      FROM public.domain_events WHERE event_type = 'TicketClaimed' AND aggregate_id = v_tid;

    IF v_status = 'ISSUED' AND v_qr IS NOT NULL AND v_price = 0 AND v_prov = 'free_claim'
       AND v_owner = '02500000-0000-0000-0000-0000000000b0' AND v_purch = '02500000-0000-0000-0000-0000000000b0'
       AND v_sold = 1 AND v_evt = 1 AND COALESCE(v_has_qr,false) = false
    THEN
        RAISE NOTICE '[PASS][1] free claim ISSUED @0, qr_token set, prov=free_claim, owner=purchaser=A, tickets_sold=1, exactly one TicketClaimed (no qr_token in payload)';
    ELSE
        RAISE EXCEPTION '[FAIL][1] status=% qr_null=% price=% prov=% owner=% purch=% sold=% evt=% payload_has_qr=%',
            v_status, (v_qr IS NULL), v_price, v_prov, v_owner, v_purch, v_sold, v_evt, v_has_qr;
    END IF;
END $$;

-- =========================================================================
-- [2a] PARTITION — claim rejects a PAID tier.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0250b000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.claim_free_ticket('02510000-0000-0000-0000-000000000001', current_setting('s025.g1_paid')::uuid);
        PERFORM set_config('s025.paid_msg', 'CLAIM SUCCEEDED (LEAK)', true);
    EXCEPTION WHEN check_violation THEN
        PERFORM set_config('s025.paid_msg', SQLERRM, true);
    END;
END $$;
RESET ROLE;
DO $$
DECLARE v_msg TEXT := current_setting('s025.paid_msg'); v_sold INT; v_tk INT; v_evt INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier WHERE id = current_setting('s025.g1_paid')::uuid;
    SELECT count(*) INTO v_tk FROM public.ticket WHERE (attributes->>'tier_id') = current_setting('s025.g1_paid');
    SELECT count(*) INTO v_evt FROM public.domain_events
      WHERE event_type = 'TicketClaimed' AND (payload->>'tier_id') = current_setting('s025.g1_paid');
    IF v_msg LIKE '%paid tier%' AND v_sold = 0 AND v_tk = 0 AND v_evt = 0 THEN
        RAISE NOTICE '[PASS][2a] claim rejects paid tier (check_violation); no ticket, no capacity, no event';
    ELSE
        RAISE EXCEPTION '[FAIL][2a] msg=% sold=% tickets=% evt=% (want paid-msg,0,0,0)', v_msg, v_sold, v_tk, v_evt;
    END IF;
END $$;

-- =========================================================================
-- [2b] PARTITION — initiate_ticket_purchase STILL rejects a FREE tier (non-regression).
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0250c000-0000-0000-0000-00000000000c';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.initiate_ticket_purchase('02510000-0000-0000-0000-000000000001', current_setting('s025.g1_free')::uuid);
        PERFORM set_config('s025.init_msg', 'INITIATE SUCCEEDED (LEAK)', true);
    EXCEPTION WHEN check_violation THEN
        PERFORM set_config('s025.init_msg', SQLERRM, true);
    END;
END $$;
RESET ROLE;
DO $$
DECLARE v_msg TEXT := current_setting('s025.init_msg'); v_sold INT; v_evt INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier WHERE id = current_setting('s025.g1_free')::uuid;
    SELECT count(*) INTO v_evt FROM public.domain_events
      WHERE event_type = 'PaymentIntentCreated' AND (payload->>'tier_id') = current_setting('s025.g1_free');
    -- tickets_sold on the free tier must still be 1 (from [1] only), and no payment intent leaked.
    IF v_msg LIKE '%payable price%' AND v_sold = 1 AND v_evt = 0 THEN
        RAISE NOTICE '[PASS][2b] initiate STILL rejects the free tier (check_violation); tickets_sold unchanged (1), no PaymentIntentCreated — price space partitioned both ways';
    ELSE
        RAISE EXCEPTION '[FAIL][2b] msg=% sold=% evt=% (want payable-price-msg,1,0)', v_msg, v_sold, v_evt;
    END IF;
END $$;

-- =========================================================================
-- [3] VENDOR tier reject.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0250b000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.claim_free_ticket('02510000-0000-0000-0000-000000000001', current_setting('s025.g1_vendor')::uuid);
        PERFORM set_config('s025.vendor_msg', 'CLAIM SUCCEEDED (LEAK)', true);
    EXCEPTION WHEN check_violation THEN
        PERFORM set_config('s025.vendor_msg', SQLERRM, true);
    END;
END $$;
RESET ROLE;
DO $$
DECLARE v_msg TEXT := current_setting('s025.vendor_msg'); v_tk INT;
BEGIN
    SELECT count(*) INTO v_tk FROM public.ticket WHERE (attributes->>'tier_id') = current_setting('s025.g1_vendor');
    IF v_msg LIKE '%vendor tier%' AND v_tk = 0 THEN
        RAISE NOTICE '[PASS][3] vendor tier rejected as a free claim (check_violation); no ticket';
    ELSE
        RAISE EXCEPTION '[FAIL][3] msg=% tickets=% (want vendor-msg,0)', v_msg, v_tk;
    END IF;
END $$;

-- =========================================================================
-- [4] DEDUPE pre-check — A claims the same gathering (G1) again -> ZK409.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0250b000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.claim_free_ticket('02510000-0000-0000-0000-000000000001', current_setting('s025.g1_free')::uuid);
        PERFORM set_config('s025.dupe_state', 'CLAIM SUCCEEDED (LEAK)', true);
    EXCEPTION WHEN SQLSTATE 'ZK409' THEN
        PERFORM set_config('s025.dupe_state', 'ZK409', true);
    END;
END $$;
RESET ROLE;
DO $$
DECLARE v_state TEXT := current_setting('s025.dupe_state'); v_n INT;
BEGIN
    SELECT count(*) INTO v_n FROM public.ticket
     WHERE original_purchaser_id = '02500000-0000-0000-0000-0000000000b0'
       AND gathering_id = '02510000-0000-0000-0000-000000000001'
       AND provenance_origin = 'free_claim';
    IF v_state = 'ZK409' AND v_n = 1 THEN
        RAISE NOTICE '[PASS][4] second claim rejected ZK409; still exactly one free_claim ticket for (A,G1)';
    ELSE
        RAISE EXCEPTION '[FAIL][4] state=% count=% (want ZK409,1)', v_state, v_n;
    END IF;
END $$;

-- =========================================================================
-- [4b] DEDUPE INDEX TEETH — a raw duplicate LIVE free_claim ticket for (A,G1)
--      must violate the partial UNIQUE index (function-independent proof).
-- =========================================================================
DO $$
BEGIN
    BEGIN
        INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id, ticket_type,
                                   status, provenance_origin, price_ugx, qr_token)
        VALUES ('02510000-0000-0000-0000-000000000001','02500000-0000-0000-0000-0000000000b0',
                '02500000-0000-0000-0000-0000000000b0','standard','ISSUED','free_claim',0, gen_random_uuid());
        PERFORM set_config('s025.idx_teeth', 'INSERT SUCCEEDED (INDEX MISSING TEETH)', true);
    EXCEPTION WHEN unique_violation THEN
        PERFORM set_config('s025.idx_teeth', 'unique_violation', true);
    END;
    IF current_setting('s025.idx_teeth') = 'unique_violation' THEN
        RAISE NOTICE '[PASS][4b] dedupe UNIQUE index has teeth: a raw duplicate LIVE free_claim ticket for (A,G1) aborts unique_violation';
    ELSE
        RAISE EXCEPTION '[FAIL][4b] %', current_setting('s025.idx_teeth');
    END IF;
END $$;

-- =========================================================================
-- [5] CAPACITY exhaustion — capacity=1 free tier (G2): A claims, B sold out.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0250b000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.claim_free_ticket('02510000-0000-0000-0000-000000000002', current_setting('s025.g2_cap1')::uuid);  -- A: succeeds
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '0250c000-0000-0000-0000-00000000000c';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.claim_free_ticket('02510000-0000-0000-0000-000000000002', current_setting('s025.g2_cap1')::uuid);  -- B: sold out
        PERFORM set_config('s025.cap_msg', 'CLAIM SUCCEEDED (OVERSOLD)', true);
    EXCEPTION WHEN SQLSTATE 'ZK410' THEN   -- S029: sold-out code changed check_violation -> ZK410
        PERFORM set_config('s025.cap_msg', SQLERRM, true);
    END;
END $$;
RESET ROLE;
DO $$
DECLARE v_msg TEXT := current_setting('s025.cap_msg'); v_sold INT; v_tk INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier WHERE id = current_setting('s025.g2_cap1')::uuid;
    SELECT count(*) INTO v_tk FROM public.ticket WHERE (attributes->>'tier_id') = current_setting('s025.g2_cap1');
    IF v_msg LIKE '%sold out%' AND v_sold = 1 AND v_tk = 1 THEN
        RAISE NOTICE '[PASS][5] capacity=1 free tier: one ISSUED, second claim sold out (ZK410, S029); tickets_sold=1, exactly one ticket';
    ELSE
        RAISE EXCEPTION '[FAIL][5] msg=% sold=% tickets=% (want sold-out,1,1)', v_msg, v_sold, v_tk;
    END IF;
END $$;

-- =========================================================================
-- [6] UNLIMITED — capacity=NULL free tier (G3): A, B, C all claim.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0250b000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$ BEGIN PERFORM public.claim_free_ticket('02510000-0000-0000-0000-000000000003', current_setting('s025.g3_unl')::uuid); END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '0250c000-0000-0000-0000-00000000000c';
SET LOCAL ROLE authenticated;
DO $$ BEGIN PERFORM public.claim_free_ticket('02510000-0000-0000-0000-000000000003', current_setting('s025.g3_unl')::uuid); END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '0250d000-0000-0000-0000-00000000000d';
SET LOCAL ROLE authenticated;
DO $$ BEGIN PERFORM public.claim_free_ticket('02510000-0000-0000-0000-000000000003', current_setting('s025.g3_unl')::uuid); END $$;
RESET ROLE;
DO $$
DECLARE v_sold INT; v_tk INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier WHERE id = current_setting('s025.g3_unl')::uuid;
    SELECT count(*) INTO v_tk FROM public.ticket WHERE (attributes->>'tier_id') = current_setting('s025.g3_unl');
    IF v_sold = 3 AND v_tk = 3 THEN
        RAISE NOTICE '[PASS][6] NULL-capacity tier is unlimited: 3 distinct Persons all claimed; tickets_sold=3, 3 tickets';
    ELSE
        RAISE EXCEPTION '[FAIL][6] sold=% tickets=% (want 3,3)', v_sold, v_tk;
    END IF;
END $$;

-- =========================================================================
-- [7] GRANT hygiene — effective ACL + an anon call is DENIED.
-- =========================================================================
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN; v_denied TEXT;
BEGIN
    v_anon := has_function_privilege('anon','public.claim_free_ticket(uuid,uuid)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.claim_free_ticket(uuid,uuid)','EXECUTE');

    SET LOCAL ROLE anon;
    PERFORM set_config('request.jwt.claim.sub', '0250b000-0000-0000-0000-00000000000b', true);
    BEGIN
        PERFORM public.claim_free_ticket('02510000-0000-0000-0000-000000000003', current_setting('s025.g3_unl')::uuid);
        v_denied := 'ANON CALL SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := 'DENIED';
    END;
    RESET ROLE;

    IF v_anon = false AND v_auth = true AND v_denied = 'DENIED' THEN
        RAISE NOTICE '[PASS][7] ACL anon=f/auth=t (effective) and an anon call is DENIED (insufficient_privilege)';
    ELSE
        RAISE EXCEPTION '[FAIL][7] anon=% auth=% anon_call=% (want f,t,DENIED)', v_anon, v_auth, v_denied;
    END IF;
END $$;

-- =========================================================================
-- [8] NO SPURIOUS EVENT — total TicketClaimed == the 5 successful claims.
-- =========================================================================
DO $$
DECLARE v_evt INT;
BEGIN
    SELECT count(*) INTO v_evt FROM public.domain_events
     WHERE event_type = 'TicketClaimed'
       AND (payload->>'gathering_id') IN (
            '02510000-0000-0000-0000-000000000001',
            '02510000-0000-0000-0000-000000000002',
            '02510000-0000-0000-0000-000000000003');
    -- successes: [1] A/G1 · [5] A/G2 · [6] A,B,C/G3  = 5. Every rejection emitted none.
    IF v_evt = 5 THEN
        RAISE NOTICE '[PASS][8] exactly 5 TicketClaimed events = the 5 successful claims; every rejection emitted none (trap #3)';
    ELSE
        RAISE EXCEPTION '[FAIL][8] TicketClaimed=% (want 5)', v_evt;
    END IF;
END $$;

DO $$ BEGIN RAISE NOTICE '===== S028 s025 suite PASSED ====='; END $$;

ROLLBACK;
