-- =====================================================================
-- S029 (purchase-ui-backend-prereqs) — verification suite  [s026]
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S029. Suite number: s026 (s025 taken by S028).
--
-- Scope (migrations under test):
--   20260711110000_schedule_expire_pending_tickets_ttl_90.sql  (TTL cron -> 90)
--   20260711110001_fn_gathering_detail.sql                     (anon read RPC)
--   20260711110002_fn_my_tickets.sql                           (caller-scoped list)
--   20260711110003_zk410_soldout_code.sql                      (ZK410 retrofit)
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so
--   a broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an
--   EXCEPTION. No NOTICE-only "tests" (trap #5).
--
-- Assertions:
--   [1]  gathering_detail HAPPY (anon): one row for a discoverable gathering,
--        venue name + lat/lng populated, tiers a JSONB array; vendor + inactive
--        tiers ABSENT (reader-sweep, law 9).
--   [2]  SOLD-OUT SHAPE (ruling ②, §6 rule 8): per tier is_sold_out always;
--        remaining shown ONLY for a true count in 1..10, else NULL —
--        cap8/sold5 -> rem 3; cap100/sold0 -> NULL (>10); cap NULL -> NULL
--        (unlimited); cap1/sold1 -> is_sold_out true, rem NULL.
--   [3]  gathering_detail VISIBILITY: a NON-discoverable gathering -> zero rows.
--   [4]  gathering_detail ACL: has_function_privilege anon=t/auth=t (real assert).
--   [5]  my_tickets CALLER-SCOPING: A claims -> A sees it; B (other Person) does
--        NOT see A's ticket.
--   [6]  my_tickets ACL: has_function_privilege anon=f/auth=t AND an anon call is
--        DENIED (insufficient_privilege).
--   [7]  ZK410 (claim path): a second claim on a capacity=1 FREE tier -> SQLSTATE
--        ZK410 (not check_violation), and the message carries NO count.
--   [8]  ZK410 (paid engine path): a second initiate on a capacity=1 PAID tier ->
--        SQLSTATE ZK410, message carries NO count.
--   [9]  PARTITION non-regression (post-ZK410): claim on a PAID tier still rejects
--        check_violation (price guard, NOT ZK410); initiate on a FREE tier still
--        rejects check_violation — ZK410 did not bleed into the price partition.
--   [10] TTL cron: the 'expire-pending-tickets' job command carries the 90.
--   [11] DRAFT FLOOR (RS029-F2): a forced-discoverable DRAFT is still invisible
--        to the anon reader (defense-in-depth); PUBLISHED discoverable unaffected.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXTURES (suffix ...0026)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('0260a000-0000-0000-0000-00000000000a'),  -- organiser (G1)
    ('0260b000-0000-0000-0000-00000000000b'),  -- attendee A
    ('0260c000-0000-0000-0000-00000000000c'),  -- attendee B
    ('0260d000-0000-0000-0000-00000000000d'),  -- attendee C
    ('0260e000-0000-0000-0000-00000000000e'),  -- attendee D
    -- S093 fixture repair: G2 needs its OWN organiser, distinct from G1's. G1's
    -- [99] paid tier registers G1's organiser and (at L0) consumes the platform's
    -- one-concurrent-paid-gathering slot; G2's paid race tier would otherwise
    -- trip organiser_cap_exceeded on the SAME organiser holding two live paid
    -- gatherings — a question these race fixtures never intended to ask.
    ('0260f000-0000-0000-0000-00000000000f');  -- organiser (G2)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('02600000-0000-0000-0000-0000000000a0','0260a000-0000-0000-0000-00000000000a','Organiser S029',    '+256700000260',true),
    ('02600000-0000-0000-0000-0000000000b0','0260b000-0000-0000-0000-00000000000b','Attendee A S029',   '+256700000261',true),
    ('02600000-0000-0000-0000-0000000000c0','0260c000-0000-0000-0000-00000000000c','Attendee B S029',   '+256700000262',true),
    ('02600000-0000-0000-0000-0000000000d0','0260d000-0000-0000-0000-00000000000d','Attendee C S029',   '+256700000263',true),
    ('02600000-0000-0000-0000-0000000000e0','0260e000-0000-0000-0000-00000000000e','Attendee D S029',   '+256700000264',true),
    ('02600000-0000-0000-0000-0000000000f1','0260f000-0000-0000-0000-00000000000f','Organiser G2 S029', '+256700000265',true);

-- Venue WITH geo (so venue_lat/lng populate) — a Kampala point.
INSERT INTO public.venue (id, name, slug, address_text, geo, is_active)
VALUES ('02600000-0000-0000-0000-0000000000f0','Kampala S029','kampala-s029','Kabalagala',
        ST_SetSRID(ST_MakePoint(32.58, 0.31), 4326)::geography, true);

-- Vendor category (for the excluded vendor tier).
INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES ('026ca000-0000-0000-0000-0000000000f0','Food S029','fully',true,1);

-- G1 discoverable (shape tiers) · G2 discoverable (race tiers) · G3 NOT discoverable.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, description, max_capacity)
VALUES
    ('02610000-0000-0000-0000-000000000001','02600000-0000-0000-0000-0000000000f0','02600000-0000-0000-0000-0000000000a0',
     'S029 G1 shape', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'physical',ARRAY['concert'],'Detail desc S029', NULL),
    ('02610000-0000-0000-0000-000000000002','02600000-0000-0000-0000-0000000000f0','02600000-0000-0000-0000-0000000000f1',
     -- S093 fixture repair: G2's organiser is 'f1', not 'a0' — see person-seed comment above.
     'S029 G2 race',  now()+interval '2h', now()+interval '6h','PUBLISHED',true,'physical',ARRAY['concert'],NULL, NULL),
    ('02610000-0000-0000-0000-000000000003','02600000-0000-0000-0000-0000000000f0','02600000-0000-0000-0000-0000000000a0',
     'S029 G3 hidden', now()+interval '2h', now()+interval '6h','PUBLISHED',false,'physical',ARRAY['concert'],NULL, NULL);

-- Organiser authors the attendee tiers via the real RPC.
SET LOCAL "request.jwt.claim.sub" TO '0260a000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    -- G1 shape tiers.
    PERFORM set_config('s026.g1_free',    public.create_tier('02610000-0000-0000-0000-000000000001','Free GA',        0,   100, gen_random_uuid())::text, true);
    PERFORM set_config('s026.g1_lowrem',  public.create_tier('02610000-0000-0000-0000-000000000001','Low remaining',  3000, 8, gen_random_uuid())::text, true);
    PERFORM set_config('s026.g1_highrem', public.create_tier('02610000-0000-0000-0000-000000000001','High remaining', 4000, 100, gen_random_uuid())::text, true);
    -- 'Unlimited' (paid, NULL capacity) is created BELOW as a direct fixture
    -- INSERT, not through create_tier. S093 wired the exposure cap gate into
    -- create_tier, and a PAID tier with no capacity is now refused there
    -- (paid_tier_requires_capacity — unbounded exposure). The row itself is
    -- still worth having: gathering_detail's NULL-capacity branch ("unlimited,
    -- remaining hidden") must keep working for free tiers and for any legacy
    -- paid row, and [2] below is the only test that covers it.
    PERFORM set_config('s026.g1_sold',    public.create_tier('02610000-0000-0000-0000-000000000001','Sold out',       6000, 1, gen_random_uuid())::text, true);
    PERFORM set_config('s026.g1_inact',   public.create_tier('02610000-0000-0000-0000-000000000001','Inactive',       7000, 50, gen_random_uuid())::text, true);
END $$;
RESET ROLE;

-- G2 race tiers, authored by G2's OWN organiser 'f1' (S093 fixture repair — see
-- person-seed comment above).
SET LOCAL "request.jwt.claim.sub" TO '0260f000-0000-0000-0000-00000000000f';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM set_config('s026.g2_free1',   public.create_tier('02610000-0000-0000-0000-000000000002','Free cap1',      0,   1, gen_random_uuid())::text, true);
    PERFORM set_config('s026.g2_paid1',   public.create_tier('02610000-0000-0000-0000-000000000002','Paid cap1',      5000, 1, gen_random_uuid())::text, true);
END $$;
RESET ROLE;

-- Pre-set sold counts + inactive + a directly-inserted vendor tier (as superuser,
-- bypassing RLS — a test fixture, not a client write path).
UPDATE public.gathering_tier SET tickets_sold = 5 WHERE id = current_setting('s026.g1_lowrem')::uuid;  -- 8-5 = 3 left
UPDATE public.gathering_tier SET tickets_sold = 1 WHERE id = current_setting('s026.g1_sold')::uuid;     -- 1/1 sold out
UPDATE public.gathering_tier SET is_active = false WHERE id = current_setting('s026.g1_inact')::uuid;   -- excluded
INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, tickets_sold, is_active, vendor_category_id)
VALUES ('026a1000-0000-0000-0000-0000000000a1','02610000-0000-0000-0000-000000000001','Vendor pitch',4000,50,0,true,
        '026ca000-0000-0000-0000-0000000000f0');   -- vendor tier -> must be ABSENT

-- 'Unlimited': paid, capacity NULL. See the note at the create_tier block above
-- — S093's gate refuses this shape through the RPC, so it is inserted directly
-- (same "fixture, not a client write path" posture as the vendor tier).
INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, tickets_sold, is_active)
VALUES ('026a1000-0000-0000-0000-0000000000b1'::uuid,'02610000-0000-0000-0000-000000000001','Unlimited',5000,NULL,0,true);
SELECT set_config('s026.g1_unl', '026a1000-0000-0000-0000-0000000000b1', true);

-- =========================================================================
-- [1] gathering_detail HAPPY (as anon) — one row, venue + tiers, vendor/inactive absent.
-- =========================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE
    v_rows INT; v_vname TEXT; v_lat DOUBLE PRECISION; v_lng DOUBLE PRECISION;
    v_tiers JSONB; v_n INT; v_vendor INT; v_inact INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.gathering_detail('02610000-0000-0000-0000-000000000001');

    SELECT venue_name, venue_lat, venue_lng, tiers
      INTO v_vname, v_lat, v_lng, v_tiers
      FROM public.gathering_detail('02610000-0000-0000-0000-000000000001');

    v_n := jsonb_array_length(v_tiers);
    SELECT count(*) INTO v_vendor FROM jsonb_array_elements(v_tiers) e
     WHERE (e->>'tier_id')::uuid = '026a1000-0000-0000-0000-0000000000a1';
    SELECT count(*) INTO v_inact FROM jsonb_array_elements(v_tiers) e
     WHERE (e->>'tier_id')::uuid = current_setting('s026.g1_inact')::uuid;

    IF v_rows = 1 AND v_vname = 'Kampala S029'
       AND round(v_lat::numeric,2) = 0.31 AND round(v_lng::numeric,2) = 32.58
       AND jsonb_typeof(v_tiers) = 'array' AND v_n = 5
       AND v_vendor = 0 AND v_inact = 0 THEN
        RAISE NOTICE '[PASS][1] gathering_detail (anon): 1 row, venue+geo set, % attendee tiers, vendor+inactive absent', v_n;
    ELSE
        RAISE EXCEPTION '[FAIL][1] rows=% venue=% lat=% lng=% n=% vendor=% inactive=% (want 1,Kampala S029,0.31,32.58,5,0,0)',
            v_rows, v_vname, v_lat, v_lng, v_n, v_vendor, v_inact;
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [2] SOLD-OUT SHAPE — per-tier is_sold_out + clamped remaining (ruling ②).
-- =========================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE
    v_tiers JSONB;
    v_lr_so BOOLEAN; v_lr_rem INT;
    v_hr_so BOOLEAN; v_hr_rem INT;
    v_un_so BOOLEAN; v_un_rem INT;
    v_so_so BOOLEAN; v_so_rem INT;
BEGIN
    SELECT tiers INTO v_tiers FROM public.gathering_detail('02610000-0000-0000-0000-000000000001');

    SELECT (e->>'is_sold_out')::boolean, (e->>'remaining')::int INTO v_lr_so, v_lr_rem
      FROM jsonb_array_elements(v_tiers) e WHERE (e->>'tier_id')::uuid = current_setting('s026.g1_lowrem')::uuid;
    SELECT (e->>'is_sold_out')::boolean, (e->>'remaining')::int INTO v_hr_so, v_hr_rem
      FROM jsonb_array_elements(v_tiers) e WHERE (e->>'tier_id')::uuid = current_setting('s026.g1_highrem')::uuid;
    SELECT (e->>'is_sold_out')::boolean, (e->>'remaining')::int INTO v_un_so, v_un_rem
      FROM jsonb_array_elements(v_tiers) e WHERE (e->>'tier_id')::uuid = current_setting('s026.g1_unl')::uuid;
    SELECT (e->>'is_sold_out')::boolean, (e->>'remaining')::int INTO v_so_so, v_so_rem
      FROM jsonb_array_elements(v_tiers) e WHERE (e->>'tier_id')::uuid = current_setting('s026.g1_sold')::uuid;

    IF v_lr_so = false AND v_lr_rem = 3            -- cap8/sold5 -> 3 (1..10 shown)
       AND v_hr_so = false AND v_hr_rem IS NULL    -- cap100/sold0 -> hidden (>10)
       AND v_un_so = false AND v_un_rem IS NULL    -- NULL cap -> unlimited, hidden
       AND v_so_so = true  AND v_so_rem IS NULL    -- cap1/sold1 -> sold out, no count
    THEN
        RAISE NOTICE '[PASS][2] sold-out shape: lowrem(rem=3) highrem(NULL) unlimited(NULL) soldout(true,NULL) — no raw count leaks';
    ELSE
        RAISE EXCEPTION '[FAIL][2] lr(%,%) hr(%,%) un(%,%) so(%,%)',
            v_lr_so,v_lr_rem, v_hr_so,v_hr_rem, v_un_so,v_un_rem, v_so_so,v_so_rem;
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [3] gathering_detail VISIBILITY — a non-discoverable gathering returns nothing.
-- =========================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.gathering_detail('02610000-0000-0000-0000-000000000003');
    IF v_rows = 0 THEN
        RAISE NOTICE '[PASS][3] non-discoverable gathering -> 0 rows (private, not leaked)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] non-discoverable returned % rows (want 0)', v_rows;
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [4] gathering_detail ACL — anon=t / auth=t (effective).
-- =========================================================================
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public.gathering_detail(uuid)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.gathering_detail(uuid)','EXECUTE');
    IF v_anon = true AND v_auth = true THEN
        RAISE NOTICE '[PASS][4] gathering_detail ACL anon=t/auth=t (zero-login read)';
    ELSE
        RAISE EXCEPTION '[FAIL][4] anon=% auth=% (want t,t)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [5] my_tickets CALLER-SCOPING — A sees own claim, B does not.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0260b000-0000-0000-0000-00000000000b';   -- A
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_a_cnt INT;
BEGIN
    SELECT ticket_id INTO v_tid
      FROM public.claim_free_ticket('02610000-0000-0000-0000-000000000001', current_setting('s026.g1_free')::uuid);
    PERFORM set_config('s026.a_ticket', v_tid::text, true);
    SELECT count(*) INTO v_a_cnt FROM public.my_tickets() WHERE ticket_id = v_tid;
    IF v_a_cnt <> 1 THEN
        RAISE EXCEPTION '[FAIL][5] A does not see own ticket (count=%)', v_a_cnt;
    END IF;
END $$;
RESET ROLE;

SET LOCAL "request.jwt.claim.sub" TO '0260c000-0000-0000-0000-00000000000c';   -- B
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_b_sees_a INT; v_b_total INT;
BEGIN
    SELECT count(*) INTO v_b_sees_a FROM public.my_tickets() WHERE ticket_id = current_setting('s026.a_ticket')::uuid;
    SELECT count(*) INTO v_b_total  FROM public.my_tickets();
    IF v_b_sees_a = 0 AND v_b_total = 0 THEN
        RAISE NOTICE '[PASS][5] my_tickets caller-scoped: A sees own ticket, B sees 0 (A''s ticket invisible)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] B sees A''s ticket=% B total=% (want 0,0)', v_b_sees_a, v_b_total;
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [6] my_tickets ACL — anon=f/auth=t AND an anon call is DENIED.
-- =========================================================================
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN; v_denied TEXT;
BEGIN
    v_anon := has_function_privilege('anon','public.my_tickets()','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.my_tickets()','EXECUTE');

    SET LOCAL ROLE anon;
    BEGIN
        PERFORM public.my_tickets();
        v_denied := 'ANON CALL SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := 'DENIED';
    END;
    RESET ROLE;

    IF v_anon = false AND v_auth = true AND v_denied = 'DENIED' THEN
        RAISE NOTICE '[PASS][6] my_tickets ACL anon=f/auth=t and an anon call is DENIED';
    ELSE
        RAISE EXCEPTION '[FAIL][6] anon=% auth=% anon_call=% (want f,t,DENIED)', v_anon, v_auth, v_denied;
    END IF;
END $$;

-- =========================================================================
-- [7] ZK410 (claim path) — second claim on a capacity=1 FREE tier -> ZK410,
--     message carries NO count.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0260d000-0000-0000-0000-00000000000d';   -- C wins
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.claim_free_ticket('02610000-0000-0000-0000-000000000002', current_setting('s026.g2_free1')::uuid);
END $$;
RESET ROLE;

SET LOCAL "request.jwt.claim.sub" TO '0260e000-0000-0000-0000-00000000000e';   -- D loses
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT; v_msg TEXT; v_countfree BOOLEAN;
BEGIN
    BEGIN
        PERFORM public.claim_free_ticket('02610000-0000-0000-0000-000000000002', current_setting('s026.g2_free1')::uuid);
        v_state := 'NO_ERROR';
    EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE; v_msg := SQLERRM;
    END;
    -- count-free: the old message leaked '% / % claimed'. A UUID has no '/'.
    v_countfree := (v_msg NOT LIKE '%/%' AND v_msg NOT ILIKE '%reserved%' AND v_msg NOT ILIKE '%claimed%');
    IF v_state = 'ZK410' AND v_countfree THEN
        RAISE NOTICE '[PASS][7] second free claim -> ZK410, count-free message (%)', v_msg;
    ELSE
        RAISE EXCEPTION '[FAIL][7] state=% msg=% countfree=% (want ZK410, true)', v_state, v_msg, v_countfree;
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [8] ZK410 (paid engine path) — second initiate on a capacity=1 PAID tier ->
--     ZK410, message carries NO count.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0260d000-0000-0000-0000-00000000000d';   -- C wins
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.initiate_ticket_purchase('02610000-0000-0000-0000-000000000002', current_setting('s026.g2_paid1')::uuid);
END $$;
RESET ROLE;

SET LOCAL "request.jwt.claim.sub" TO '0260e000-0000-0000-0000-00000000000e';   -- D loses
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT; v_msg TEXT; v_countfree BOOLEAN;
BEGIN
    BEGIN
        PERFORM public.initiate_ticket_purchase('02610000-0000-0000-0000-000000000002', current_setting('s026.g2_paid1')::uuid);
        v_state := 'NO_ERROR';
    EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE; v_msg := SQLERRM;
    END;
    v_countfree := (v_msg NOT LIKE '%/%' AND v_msg NOT ILIKE '%reserved%' AND v_msg NOT ILIKE '%claimed%');
    IF v_state = 'ZK410' AND v_countfree THEN
        RAISE NOTICE '[PASS][8] second paid initiate -> ZK410, count-free message (%)', v_msg;
    ELSE
        RAISE EXCEPTION '[FAIL][8] state=% msg=% countfree=% (want ZK410, true)', v_state, v_msg, v_countfree;
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [9] PARTITION non-regression — ZK410 did not bleed into the price guards.
--     claim on a PAID tier -> check_violation (price); initiate on a FREE tier
--     -> check_violation (price). Neither is ZK410.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '0260c000-0000-0000-0000-00000000000c';   -- B
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_claim_state TEXT; v_init_state TEXT;
BEGIN
    BEGIN
        PERFORM public.claim_free_ticket('02610000-0000-0000-0000-000000000001', current_setting('s026.g1_highrem')::uuid);  -- PAID
        v_claim_state := 'NO_ERROR';
    EXCEPTION WHEN OTHERS THEN v_claim_state := SQLSTATE;
    END;
    BEGIN
        PERFORM public.initiate_ticket_purchase('02610000-0000-0000-0000-000000000001', current_setting('s026.g1_free')::uuid);  -- FREE
        v_init_state := 'NO_ERROR';
    EXCEPTION WHEN OTHERS THEN v_init_state := SQLSTATE;
    END;
    IF v_claim_state = '23514' AND v_init_state = '23514' THEN
        RAISE NOTICE '[PASS][9] partition holds post-ZK410: claim(paid)=check_violation, initiate(free)=check_violation (neither ZK410)';
    ELSE
        RAISE EXCEPTION '[FAIL][9] claim(paid)=% initiate(free)=% (want 23514,23514)', v_claim_state, v_init_state;
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [10] TTL cron — the sweep job command carries the 90-minute override.
-- =========================================================================
DO $$
DECLARE v_cmd TEXT;
BEGIN
    SELECT command INTO v_cmd FROM cron.job WHERE jobname = 'expire-pending-tickets';
    IF v_cmd = 'SELECT public.expire_pending_tickets(90);' THEN
        RAISE NOTICE '[PASS][10] expire-pending-tickets cron carries the 90-minute TTL (R009-F2)';
    ELSE
        RAISE EXCEPTION '[FAIL][10] cron command = % (want SELECT public.expire_pending_tickets(90);)', v_cmd;
    END IF;
END $$;

-- =========================================================================
-- [11] DRAFT FLOOR (RS029-F2) — a DRAFT gathering that is PATHOLOGICALLY
--      discoverable (is_discoverable forced true out-of-band, bypassing the
--      atomic publish that would also set status=PUBLISHED) must STILL be
--      invisible to the anon reader. Pins the defense-in-depth floor added by
--      20260712100000; without it the row would leak (is_discoverable alone
--      would pass). Also asserts a PUBLISHED discoverable row is unaffected.
-- =========================================================================
-- G4: a DRAFT, forced-discoverable (superuser fixture — never a client path).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('02610000-0000-0000-0000-000000000004','02600000-0000-0000-0000-0000000000f0','02600000-0000-0000-0000-0000000000a0',
     'S029 G4 draft-discoverable', now()+interval '2h', now()+interval '6h','DRAFT',true,'physical',ARRAY['concert'], NULL);

SET LOCAL ROLE anon;
DO $$
DECLARE v_draft_rows INT; v_pub_rows INT;
BEGIN
    SELECT count(*) INTO v_draft_rows FROM public.gathering_detail('02610000-0000-0000-0000-000000000004');  -- DRAFT+discoverable
    SELECT count(*) INTO v_pub_rows   FROM public.gathering_detail('02610000-0000-0000-0000-000000000001');  -- PUBLISHED+discoverable
    IF v_draft_rows = 0 AND v_pub_rows = 1 THEN
        RAISE NOTICE '[PASS][11] DRAFT floor: a forced-discoverable DRAFT -> 0 rows (unpublished never leaks); PUBLISHED discoverable still visible';
    ELSE
        RAISE EXCEPTION '[FAIL][11] draft_rows=% pub_rows=% (want 0,1) — DRAFT leaked or PUBLISHED regressed', v_draft_rows, v_pub_rows;
    END IF;
END $$;
RESET ROLE;

ROLLBACK;
