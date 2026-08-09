-- =====================================================================
-- S021 (vendor-tier-read-surface-isolation) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S026 (vendor-tier-read-surface-isolation).
-- Suite number: s021 is the next free suite (s020 taken by S024).
--
-- Scope (migration under test):
--   20260709120000_fn_vendor_tier_read_surface_isolation.sql
--     _issue_pending_ticket        — the client-REVOKE'd purchase engine
--     initiate_ticket_purchase     — thin wrapper: reject vendor tiers, delegate
--     register_vendor_credential   — repointed to the engine
--     discovery_feed / _nearby     — vendor tiers excluded from MIN "from" price
--
-- WHY (RS024-F1 HIGH + RS024-F2 MED): S024 made vendor tiers a LIVE row in the
--   SHARED gathering_tier table, but no attendee-facing reader excluded them, so a
--   vendor tier leaked onto two sacred paths — the 3-tap purchase (bought as a
--   plain ticket, bypassing register_vendor_credential's vendor gate) and
--   zero-login discovery (a credential fee shown as a gathering's MIN price).
--
-- FIXTURE (teeth): the vendor fee is set LOWER than the attendee tier price
--   (500 < 5000). So if a reader ever LEAKS the vendor tier, the assertion visibly
--   breaks: the purchase would succeed, and discovery min_price would drop to 500.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
-- broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1]  3-tap UNREGRESSED: initiate_ticket_purchase against an ATTENDEE tier still
--        issues a PAYMENT_PENDING ticket at the attendee price and emits exactly one
--        PaymentIntentCreated (the sacred purchase path is untouched by the wrapper).
--   [2]  VENDOR TIER REJECTED (RS024-F1 core): initiate_ticket_purchase against a
--        VENDOR tier raises check_violation with the vendor-tier message — AND
--        leaks nothing: no ticket row, vendor-tier tickets_sold unchanged (the
--        wrapper rejects BEFORE the engine reserves capacity), no PaymentIntentCreated.
--   [3]  VENDOR PATH UNREGRESSED: register_vendor_credential (which now charges via
--        the engine directly) still issues the vendor credential ticket — vendor
--        type, PAYMENT_PENDING, priced at the vendor fee, team + category stamped.
--        Proves the engine-repoint didn't break the one legitimate vendor charge.
--   [4]  DISCOVERY (feed) excludes vendor tiers from MIN price (RS024-F1): the
--        gathering's discovery_feed min_price_ugx = 5000 (the attendee tier), NOT
--        the 500 vendor fee. Teeth: a leak would surface 500.
--   [5]  DISCOVERY (nearby) excludes vendor tiers from MIN price: same gathering via
--        discovery_feed_nearby min_price_ugx = 5000, not 500.
--   [6]  ENGINE is internal-only (the un-bypassable guarantee): neither anon NOR
--        authenticated may EXECUTE _issue_pending_ticket — only owner-context
--        SECURITY DEFINER callers reach it, so the wrapper's vendor guard cannot be
--        side-stepped by calling the engine directly.
--   [7]  WRAPPER ACL unchanged: anon has NO EXECUTE on initiate_ticket_purchase,
--        authenticated has EXECUTE (the public purchase RPC is still callable).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0021)
--   organiser:  owns G (PUBLISHED, discoverable, geo-located)
--   attendee:   the 3-tap buyer (assertions [1]/[2])
--   Owner Beta: owns vendor_company Beta + team (the acquirer for [3])
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('a21a0000-0000-0000-0000-00000000000a'),  -- organiser (G)
    ('b21b0000-0000-0000-0000-00000000000b'),  -- attendee buyer
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0021'),  -- owner beta (vendor)
    -- S093 fixture repair: GL and GD each need their OWN organiser, distinct
    -- from G's and from each other. G/GL/GD each get a paid (non-vendor)
    -- attendee tier so [5] can exercise all three discovery_feed_nearby
    -- sections; at L0 the FIRST such tier registers its gathering and consumes
    -- the platform's one-concurrent-paid-gathering slot, so three gatherings
    -- sharing one organiser would trip organiser_cap_exceeded on an
    -- organiser-sharing question this suite never intended to ask.
    ('a21a0000-0000-0000-0000-00000000000c'),  -- organiser (GL)
    ('a21a0000-0000-0000-0000-00000000000d');  -- organiser (GD)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a2100000-0000-0000-0000-0000000000aa','a21a0000-0000-0000-0000-00000000000a','Organiser S026',   '+256700000210',true),
    ('b2100000-0000-0000-0000-0000000000bb','b21b0000-0000-0000-0000-00000000000b','Attendee S026',    '+256700000211',true),
    ('22222222-2222-2222-2222-222222220021','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0021','Owner Beta S026',   '+256700000212',true),
    ('a2100000-0000-0000-0000-0000000000cc','a21a0000-0000-0000-0000-00000000000c','Organiser GL S026', '+256700000213',true),
    ('a2100000-0000-0000-0000-0000000000dd','a21a0000-0000-0000-0000-00000000000d','Organiser GD S026', '+256700000214',true);

-- Venue with a geo point (Kampala) — required for the nearby feed [5].
INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES ('c2100000-0000-0000-0000-0000000000cc','Kampala S026','kampala-s026',true,
        ST_SetSRID(ST_MakePoint(32.5825, 0.3476), 4326)::geography);

-- G:  PUBLISHED + geo    -> nearby "ranked" section          (assertion [5a])
-- GL: LIVE + geo         -> nearby "live_now" section         (assertion [5b])
-- GD: PUBLISHED, NO venue -> nearby "digital_only" section    (assertion [5c])
-- All three carry an attendee tier @5000 + a vendor tier @500, so each of
-- discovery_feed_nearby's THREE MIN(price_ugx) subqueries is exercised for the
-- vendor-exclusion filter (DEFECT 2, zuka-tester).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('62100000-0000-0000-0000-000000000001','c2100000-0000-0000-0000-0000000000cc','a2100000-0000-0000-0000-0000000000aa',
     'S026 G', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'physical',ARRAY['concert'], NULL),
    ('62100000-0000-0000-0000-000000000002','c2100000-0000-0000-0000-0000000000cc','a2100000-0000-0000-0000-0000000000cc',
     -- S093 fixture repair: GL's organiser is 'cc', not 'aa' — see person-seed comment above.
     'S026 GL (live)', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL),
    ('62100000-0000-0000-0000-000000000003',NULL,'a2100000-0000-0000-0000-0000000000dd',
     -- S093 fixture repair: GD's organiser is 'dd', not 'aa' — see person-seed comment above.
     'S026 GD (digital)', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'digital',ARRAY['livestream'], NULL);

-- Platform reference data: FOOD, fully-trackable, fee 500 (DELIBERATELY LOWER than
-- the 5000 attendee price so a discovery leak would be visible).
INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES ('ca210000-0000-0000-0000-0000000000f0','Food S026','fully',true,1);

INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES ('ca210000-0000-0000-0000-0000000000f0','fully',500);

-- Vendor company + team via the S011 RPCs (fee_cleared DEFAULT true).
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0021';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID;
BEGIN
    v_company := public.create_vendor_company('Beta Vendor Co S026', NULL, NULL);
    PERFORM set_config('s021.company_beta', v_company::text, true);
    v_team := public.create_vendor_team(v_company, 'Beta Crew S026');
    PERFORM set_config('s021.team_beta', v_team::text, true);
END $$;

-- Organiser authors terms + the G tier pair (attendee via create_tier, vendor via
-- create_vendor_tier). The attendee tier is priced 5000; the vendor tier derives
-- 500 from the fee.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a21a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_attendee UUID; v_vendor UUID;
BEGIN
    SELECT template_id INTO v_tid
      FROM public.save_vendor_terms_template('S026 pitch terms; Zuka commission applies.');
    PERFORM set_config('s021.template', v_tid::text, true);

    v_attendee := public.create_tier('62100000-0000-0000-0000-000000000001','General S026', 5000, 100, gen_random_uuid());
    PERFORM set_config('s021.attendee_tier', v_attendee::text, true);

    v_vendor := public.create_vendor_tier(
        '62100000-0000-0000-0000-000000000001',
        'ca210000-0000-0000-0000-0000000000f0','Food Pitch S026', 4);
    PERFORM set_config('s021.vendor_tier', v_vendor::text, true);
END $$;

-- GL (live): attendee @5000 + vendor @500, under ITS OWN organiser 'cc' (S093
-- fixture repair — see person-seed comment above), so nearby's live_now MIN
-- subquery also sees a vendor tier to exclude.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a21a0000-0000-0000-0000-00000000000c';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_tier('62100000-0000-0000-0000-000000000002','General GL', 5000, 100, gen_random_uuid());
    PERFORM public.create_vendor_tier('62100000-0000-0000-0000-000000000002','ca210000-0000-0000-0000-0000000000f0','Food Pitch GL', 4);
END $$;

-- GD (digital): attendee @5000 + vendor @500, under ITS OWN organiser 'dd' (S093
-- fixture repair), so nearby's digital_only MIN subquery also sees a vendor tier
-- to exclude.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a21a0000-0000-0000-0000-00000000000d';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_tier('62100000-0000-0000-0000-000000000003','General GD', 5000, 100, gen_random_uuid());
    PERFORM public.create_vendor_tier('62100000-0000-0000-0000-000000000003','ca210000-0000-0000-0000-0000000000f0','Food Pitch GD', 4);
END $$;

-- =========================================================================
-- [1] 3-tap UNREGRESSED — attendee purchase still works through the wrapper.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b21b0000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ticket UUID; v_amt BIGINT; v_status TEXT; v_price BIGINT; v_evt INT;
BEGIN
    SELECT ticket_id, amount_ugx INTO v_ticket, v_amt
      FROM public.initiate_ticket_purchase(
             '62100000-0000-0000-0000-000000000001',
             current_setting('s021.attendee_tier')::uuid);
    PERFORM set_config('s021.attendee_ticket', v_ticket::text, true);

    RESET ROLE;
    SELECT status, price_ugx INTO v_status, v_price FROM public.ticket WHERE id = v_ticket;
    SELECT count(*) INTO v_evt FROM public.domain_events
     WHERE event_type = 'PaymentIntentCreated' AND aggregate_id = v_ticket;

    IF v_amt = 5000 AND v_status = 'PAYMENT_PENDING' AND v_price = 5000 AND v_evt = 1 THEN
        RAISE NOTICE '[PASS][1] 3-tap unregressed: attendee ticket PAYMENT_PENDING @5000, one PaymentIntentCreated';
    ELSE
        RAISE EXCEPTION '[FAIL][1] amt=% status=% price=% evt=% (want 5000,PAYMENT_PENDING,5000,1)', v_amt, v_status, v_price, v_evt;
    END IF;
END $$;

-- =========================================================================
-- [2] VENDOR TIER REJECTED on the attendee path — and leaks nothing.
--     Two blocks: (A) attempt the purchase AS the buyer, capturing the outcome in a
--     txn-local GUC; (B) verify the vendor tier's state AS superuser, because the
--     §6 RLS policy now (correctly) HIDES the vendor tier from the buyer — a
--     buyer-role read of tickets_sold would return NULL, not the true 0.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b21b0000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_vendor_tier UUID := current_setting('s021.vendor_tier')::uuid;
BEGIN
    BEGIN
        PERFORM public.initiate_ticket_purchase(
            '62100000-0000-0000-0000-000000000001', v_vendor_tier);
        PERFORM set_config('s021.buy2_msg', 'PURCHASE SUCCEEDED (LEAK)', true);  -- should never happen
    EXCEPTION WHEN check_violation THEN
        PERFORM set_config('s021.buy2_msg', SQLERRM, true);   -- expected; pin the guard
    END;
END $$;

RESET ROLE;   -- superuser: RLS-exempt, so we can inspect the (buyer-hidden) vendor tier
DO $$
DECLARE
    v_vendor_tier UUID := current_setting('s021.vendor_tier')::uuid;
    v_msg TEXT := current_setting('s021.buy2_msg');
    v_sold INT; v_tickets INT; v_evt INT;
BEGIN
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier WHERE id = v_vendor_tier;
    SELECT count(*) INTO v_tickets FROM public.ticket
     WHERE (attributes->>'tier_id') = v_vendor_tier::text;
    SELECT count(*) INTO v_evt FROM public.domain_events
     WHERE event_type = 'PaymentIntentCreated' AND (payload->>'tier_id') = v_vendor_tier::text;

    IF v_msg LIKE '%vendor tier%'
       AND v_sold = 0                                 -- no capacity reserved
       AND v_tickets = 0                              -- no ticket row created
       AND v_evt = 0                                  -- no payment intent leaked
    THEN
        RAISE NOTICE '[PASS][2] vendor tier rejected on the attendee path (check_violation); no ticket, no capacity reserved, no PaymentIntentCreated — RS024-F1 closed';
    ELSE
        RAISE EXCEPTION '[FAIL][2] msg=% sold=% tickets=% evt=% (want vendor-msg,0,0,0)', v_msg, v_sold, v_tickets, v_evt;
    END IF;
END $$;

-- =========================================================================
-- [3] VENDOR PATH UNREGRESSED — register_vendor_credential still works via engine.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0021';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ticket UUID; v_type TEXT; v_status TEXT; v_price BIGINT; v_vteam UUID; v_vcat UUID;
    v_evt INT; v_sold INT;
BEGIN
    PERFORM public.accept_vendor_terms(
        current_setting('s021.company_beta')::uuid,
        '62100000-0000-0000-0000-000000000001',
        current_setting('s021.template')::uuid);

    SELECT ticket_id INTO v_ticket
      FROM public.register_vendor_credential(
             '62100000-0000-0000-0000-000000000001',
             current_setting('s021.vendor_tier')::uuid,
             current_setting('s021.team_beta')::uuid,
             current_setting('s021.template')::uuid);

    RESET ROLE;
    SELECT ticket_type, status, price_ugx, vendor_team_id, vendor_category_id
      INTO v_type, v_status, v_price, v_vteam, v_vcat
      FROM public.ticket WHERE id = v_ticket;
    -- DEFECT 3 (zuka-tester): also pin the engine's side effects, so a repoint that
    -- silently dropped the event or the capacity reservation cannot pass as "unregressed".
    SELECT count(*) INTO v_evt FROM public.domain_events
     WHERE event_type = 'PaymentIntentCreated' AND aggregate_id = v_ticket;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
     WHERE id = current_setting('s021.vendor_tier')::uuid;
    IF v_type = 'vendor' AND v_status = 'PAYMENT_PENDING' AND v_price = 500
       AND v_vteam = current_setting('s021.team_beta')::uuid
       AND v_vcat = 'ca210000-0000-0000-0000-0000000000f0'
       AND v_evt = 1                                  -- engine emitted exactly one intent
       AND v_sold = 1                                 -- engine reserved the vendor-tier slot
    THEN
        RAISE NOTICE '[PASS][3] vendor path unregressed: register_vendor_credential issued a vendor ticket @500 via the engine (team+category stamped, one PaymentIntentCreated, capacity reserved)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] type=% status=% price=% vteam=% vcat=% evt=% sold=% (want vendor,PAYMENT_PENDING,500,team,cat,1,1)', v_type, v_status, v_price, v_vteam, v_vcat, v_evt, v_sold;
    END IF;
END $$;

-- =========================================================================
-- [4] DISCOVERY (feed) excludes vendor tiers from MIN price. anon reader.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_min BIGINT;
BEGIN
    SELECT min_price_ugx INTO v_min
      FROM public.discovery_feed(50, 0)
     WHERE id = '62100000-0000-0000-0000-000000000001';
    RESET ROLE;
    IF v_min = 5000 THEN
        RAISE NOTICE '[PASS][4] discovery_feed min_price = 5000 (attendee tier); the 500 vendor fee is excluded from the "from" price';
    ELSE
        RAISE EXCEPTION '[FAIL][4] discovery_feed min_price=% (want 5000; 500 => vendor tier LEAKED into the price)', v_min;
    END IF;
END $$;

-- =========================================================================
-- [5] DISCOVERY (nearby) excludes vendor tiers from MIN price — across ALL THREE
--     sections (ranked / live_now / digital_only), so every MIN(price_ugx)
--     subquery's vendor filter is exercised (DEFECT 2, zuka-tester). anon reader.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_ranked BIGINT; v_live BIGINT; v_digital BIGINT; v_sec_r TEXT; v_sec_l TEXT; v_sec_d TEXT;
BEGIN
    SELECT min_price_ugx, section INTO v_ranked, v_sec_r
      FROM public.discovery_feed_nearby(0.3476, 32.5825, 20)
     WHERE id = '62100000-0000-0000-0000-000000000001';
    SELECT min_price_ugx, section INTO v_live, v_sec_l
      FROM public.discovery_feed_nearby(0.3476, 32.5825, 20)
     WHERE id = '62100000-0000-0000-0000-000000000002';
    SELECT min_price_ugx, section INTO v_digital, v_sec_d
      FROM public.discovery_feed_nearby(0.3476, 32.5825, 20)
     WHERE id = '62100000-0000-0000-0000-000000000003';
    RESET ROLE;
    IF v_ranked = 5000 AND v_sec_r = 'ranked'
       AND v_live = 5000 AND v_sec_l = 'live_now'
       AND v_digital = 5000 AND v_sec_d = 'digital_only'
    THEN
        RAISE NOTICE '[PASS][5] discovery_feed_nearby min_price = 5000 in ALL 3 sections (ranked/live_now/digital_only); the 500 vendor fee is excluded from every branch';
    ELSE
        RAISE EXCEPTION '[FAIL][5] ranked=%/% live=%/% digital=%/% (want 5000 in each of ranked/live_now/digital_only; 500 => vendor LEAK)', v_ranked, v_sec_r, v_live, v_sec_l, v_digital, v_sec_d;
    END IF;
END $$;

-- =========================================================================
-- [6] ENGINE internal-only — no client role may EXECUTE _issue_pending_ticket.
--     This is what makes the wrapper's vendor guard un-bypassable.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public._issue_pending_ticket(uuid,uuid,uuid)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public._issue_pending_ticket(uuid,uuid,uuid)','EXECUTE');
    IF v_anon = false AND v_auth = false THEN
        RAISE NOTICE '[PASS][6] purchase engine is internal-only: neither anon nor authenticated may EXECUTE _issue_pending_ticket (guard un-bypassable)';
    ELSE
        RAISE EXCEPTION '[FAIL][6] anon_exec=% auth_exec=% (want false,false — the engine must not be client-callable)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [7] WRAPPER ACL unchanged — anon denied, authenticated granted.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public.initiate_ticket_purchase(uuid,uuid,uuid)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.initiate_ticket_purchase(uuid,uuid,uuid)','EXECUTE');
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][7] initiate_ticket_purchase ACL intact: anon NO EXECUTE, authenticated EXECUTE';
    ELSE
        RAISE EXCEPTION '[FAIL][7] anon_exec=% auth_exec=% (want false,true)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [8] DIRECT-TABLE READ (anon) excludes vendor tiers — the THIRD leak surface.
--     The tier-picker reads gathering_tier directly via PostgREST; the RLS SELECT
--     policy must hide vendor tiers from anon. Attendee tier still visible.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_attendee_seen INT; v_vendor_seen INT;
BEGIN
    SELECT
        count(*) FILTER (WHERE vendor_category_id IS NULL),
        count(*) FILTER (WHERE vendor_category_id IS NOT NULL)
      INTO v_attendee_seen, v_vendor_seen
      FROM public.gathering_tier
     WHERE gathering_id = '62100000-0000-0000-0000-000000000001';
    RESET ROLE;
    IF v_attendee_seen = 1 AND v_vendor_seen = 0 THEN
        RAISE NOTICE '[PASS][8] anon direct-select on gathering_tier: attendee tier visible, vendor tier HIDDEN (RLS policy excludes vendor tiers from the tier-picker)';
    ELSE
        RAISE EXCEPTION '[FAIL][8] anon saw attendee=% vendor=% (want 1,0; vendor>0 => tier-picker LEAK)', v_attendee_seen, v_vendor_seen;
    END IF;
END $$;

-- =========================================================================
-- [9] DIRECT-TABLE READ (organiser) STILL sees own vendor tier — no over-correction.
--     The organiser branch of the authenticated policy is unchanged; the organiser
--     must keep managing their vendor tiers.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a21a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_vendor_seen INT;
BEGIN
    SELECT count(*) INTO v_vendor_seen FROM public.gathering_tier
     WHERE gathering_id = '62100000-0000-0000-0000-000000000001'
       AND vendor_category_id IS NOT NULL;
    RESET ROLE;
    IF v_vendor_seen = 1 THEN
        RAISE NOTICE '[PASS][9] organiser direct-select STILL sees own vendor tier (management access preserved; the fix hides vendor tiers from attendees, not organisers)';
    ELSE
        RAISE EXCEPTION '[FAIL][9] organiser saw % vendor tiers (want 1 — the fix over-corrected and hid the organiser''s own vendor tier)', v_vendor_seen;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S026] all assertions passed — vendor-tier read-surface isolation verified (purchase + discovery + direct-table read)';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S026 suite complete (transaction rolled back; no test data persisted) ---'
