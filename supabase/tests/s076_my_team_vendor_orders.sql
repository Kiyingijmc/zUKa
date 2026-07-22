-- =====================================================================
-- S076 (vendor-team-orders-read-rpc) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S076. Suite number: s076 (s075 highest taken; s076 free).
--
-- Scope (migration under test):
--   20260722130000_fn_my_team_vendor_orders.sql
--     my_team_vendor_orders(p_gathering_id, p_status DEFAULT NULL) — SECURITY DEFINER,
--     own-team-scoped list of the caller's vendor team(s) orders at ONE gathering,
--     live-queue-first. OWN-TEAM-ONLY (a caller never sees another team's/company's
--     orders, even when both vend at the same gathering). Optional single-status filter.
--
-- WHY (C3's door): sub-project C's Orders tab needs a shaped order LIST. The only
--   vendor-side read of `vendor_order` today is the base-table RLS policy — raw row,
--   raw buyer_person_id, no ordering, no filter. This RPC is that missing list. The
--   load-bearing invariant is the ACCESS-CONTROL BOUNDARY: a team lists ONLY its own
--   orders, NEVER another team's, even sharing one gathering.
--
-- FIXTURE (teeth): ONE shared gathering G1 (LIVE) + a second G2 (for the empty case)
--   + TWO vendor companies (Alpha, Beta) each with a team, both vending at G1, + one
--   buyer + one non-vendor authed Person (caller C).
--     * Team Alpha @ G1: 5 orders — PLACED(now-10m) PREPARING(now-8m) READY(now-5m)
--         COLLECTED(now-30m) REJECTED(now-40m).
--     * Team Beta  @ G1: 1 order  — PLACED(now-9m).
--   Callers: A owns Alpha, B owns Beta, C is an authed Person in NO vendor company.
--     * A -> exactly Alpha's 5 orders at G1, live-first; NEVER Beta's.
--     * B -> exactly Beta's 1 order at G1; NEVER Alpha's.
--     * C -> zero rows.
--   If the own-team filter ever loosens, A would see Beta's order and [1]/[3] break.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1] OWN-TEAM ONLY (A): caller A lists EXACTLY Alpha's 5 orders at G1 — never Beta's.
--   [2] LIVE-QUEUE ORDER (A): active (PLACED/PREPARING/READY) before terminal, soonest
--       placed_at first in each bucket -> o1,o2,o3 (active) then o5,o4 (terminal).
--   [3] OWN-TEAM ONLY (B): caller B lists EXACTLY Beta's 1 order at G1 — never Alpha's.
--   [4] ROW SHAPE (A): buyer_display is the buyer's display_name (not the raw id);
--       status/listed_value_ugx echo the row; money-blind (no PAID state exists).
--   [5] STATUS FILTER (A): p_status='PLACED' -> exactly {o1}; p_status='COLLECTED' -> {o4}.
--   [6] INVALID STATUS: an unknown p_status raises invalid_parameter_value (22023).
--   [7] EMPTY, NOT ERROR: A queries G2 (no orders) -> 0 rows; non-vendor C -> 0 rows.
--   [8] EFFECTIVE ACL (teeth): has_function_privilege anon=f, authenticated=t.
--   [9] ANON EXECUTE DENIED: calling as anon raises insufficient_privilege.
--   [10] UNAUTHENTICATED GUARD: authenticated role with NULL auth.uid() raises
--        insufficient_privilege (the in-function guard, not just the ACL).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0076)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('07600000-0000-0000-0000-0000000000a0'),  -- organiser
    ('07600000-0000-0000-0000-0000000000b0'),  -- caller C (non-vendor)
    ('07600000-0000-0000-0000-0000000000c0'),  -- buyer
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0076'),   -- caller A (owns Alpha)
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0076');   -- caller B (owns Beta)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('07600000-0000-0000-0000-0000000000aa','07600000-0000-0000-0000-0000000000a0','Organiser S076','+256700000760',true),
    ('07600000-0000-0000-0000-0000000000bb','07600000-0000-0000-0000-0000000000b0','Caller C S076','+256700000761',true),
    ('07600000-0000-0000-0000-0000000000cc','07600000-0000-0000-0000-0000000000c0','Buyer Nakato S076','+256700000762',true),
    ('a1111111-1111-1111-1111-111111110076','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0076','Owner Alpha S076','+256700000763',true),
    ('b1111111-1111-1111-1111-111111110076','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0076','Owner Beta S076','+256700000764',true);

-- Two gatherings: G1 LIVE (both teams vend here), G2 PUBLISHED (empty-set case).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('67600000-0000-0000-0000-000000000001',NULL,'07600000-0000-0000-0000-0000000000aa',
     'S076 G1 live', now()-interval '1h', now()+interval '3h','LIVE',true,'physical',ARRAY['festival'],NULL),
    ('67600000-0000-0000-0000-000000000002',NULL,'07600000-0000-0000-0000-0000000000aa',
     'S076 G2 upcoming', now()+interval '2d', now()+interval '2d 3h','PUBLISHED',true,'physical',ARRAY['festival'],NULL);

-- Two vendor companies + a team each, via the S011 RPCs (creator becomes owner, so
-- _vendor_team_ids_for_caller() resolves the team for that caller).
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0076';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_co UUID; v_team UUID;
BEGIN
    v_co   := public.create_vendor_company('Alpha Co S076', NULL, NULL);
    v_team := public.create_vendor_team(v_co, 'Alpha Team');
    PERFORM set_config('s076.alpha_co',   v_co::text,   true);
    PERFORM set_config('s076.alpha_team', v_team::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0076';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_co UUID; v_team UUID;
BEGIN
    v_co   := public.create_vendor_company('Beta Co S076', NULL, NULL);
    v_team := public.create_vendor_team(v_co, 'Beta Team');
    PERFORM set_config('s076.beta_co',   v_co::text,   true);
    PERFORM set_config('s076.beta_team', v_team::text, true);
END $$;

-- Superuser fixture: a menu_template + event-menu snapshot per team (vendor_order
-- FK-requires source_event_menu_id), then the orders themselves. vendor_order has NO
-- client write path (all writes flow through the SECURITY DEFINER RPCs), so a direct
-- insert as owner mirrors s075's superuser fixture pattern.
RESET ROLE;
INSERT INTO public.menu_template (id, vendor_company_id, name, version)
VALUES
    ('e1a76000-0000-0000-0000-000000000001', current_setting('s076.alpha_co')::uuid, 'Alpha Menu', 1),
    ('e1b76000-0000-0000-0000-000000000001', current_setting('s076.beta_co')::uuid,  'Beta Menu',  1);

INSERT INTO public.vendor_event_menu
    (id, vendor_team_id, gathering_id, source_template_id, source_template_version, items, imported_by_person_id)
VALUES
    ('d1a76000-0000-0000-0000-000000000001', current_setting('s076.alpha_team')::uuid,
     '67600000-0000-0000-0000-000000000001', 'e1a76000-0000-0000-0000-000000000001', 1,
     '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     'a1111111-1111-1111-1111-111111110076'),
    ('d1b76000-0000-0000-0000-000000000001', current_setting('s076.beta_team')::uuid,
     '67600000-0000-0000-0000-000000000001', 'e1b76000-0000-0000-0000-000000000001', 1,
     '[{"name":"Chapati","unit_price_ugx":1000,"quantity":1,"line_value_ugx":1000}]'::jsonb,
     'b1111111-1111-1111-1111-111111110076');

-- Team Alpha @ G1: five orders across live + terminal states, distinct placed_at.
INSERT INTO public.vendor_order
    (id, gathering_id, vendor_team_id, vendor_company_id, buyer_person_id, source_event_menu_id,
     status, items, listed_value_ugx, placed_at, ready_at, collected_at, terminal_at)
VALUES
    -- o1 PLACED (newest-ish live)
    ('0a760001-0000-0000-0000-000000000001','67600000-0000-0000-0000-000000000001',
     current_setting('s076.alpha_team')::uuid, current_setting('s076.alpha_co')::uuid,
     '07600000-0000-0000-0000-0000000000cc','d1a76000-0000-0000-0000-000000000001',
     'PLACED', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '10m', NULL, NULL, NULL),
    -- o2 PREPARING
    ('0a760001-0000-0000-0000-000000000002','67600000-0000-0000-0000-000000000001',
     current_setting('s076.alpha_team')::uuid, current_setting('s076.alpha_co')::uuid,
     '07600000-0000-0000-0000-0000000000cc','d1a76000-0000-0000-0000-000000000001',
     'PREPARING', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":2,"line_value_ugx":6000}]'::jsonb,
     6000, now()-interval '8m', NULL, NULL, NULL),
    -- o3 READY
    ('0a760001-0000-0000-0000-000000000003','67600000-0000-0000-0000-000000000001',
     current_setting('s076.alpha_team')::uuid, current_setting('s076.alpha_co')::uuid,
     '07600000-0000-0000-0000-0000000000cc','d1a76000-0000-0000-0000-000000000001',
     'READY', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '5m', now()-interval '2m', NULL, NULL),
    -- o4 COLLECTED (terminal, placed now-30m)
    ('0a760001-0000-0000-0000-000000000004','67600000-0000-0000-0000-000000000001',
     current_setting('s076.alpha_team')::uuid, current_setting('s076.alpha_co')::uuid,
     '07600000-0000-0000-0000-0000000000cc','d1a76000-0000-0000-0000-000000000001',
     'COLLECTED', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '30m', now()-interval '25m', now()-interval '20m', now()-interval '20m'),
    -- o5 REJECTED (terminal, placed now-40m — oldest)
    ('0a760001-0000-0000-0000-000000000005','67600000-0000-0000-0000-000000000001',
     current_setting('s076.alpha_team')::uuid, current_setting('s076.alpha_co')::uuid,
     '07600000-0000-0000-0000-0000000000cc','d1a76000-0000-0000-0000-000000000001',
     'REJECTED', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '40m', NULL, NULL, now()-interval '35m');

-- Team Beta @ G1: one PLACED order (the cross-team teeth).
INSERT INTO public.vendor_order
    (id, gathering_id, vendor_team_id, vendor_company_id, buyer_person_id, source_event_menu_id,
     status, items, listed_value_ugx, placed_at)
VALUES
    ('0b760001-0000-0000-0000-000000000001','67600000-0000-0000-0000-000000000001',
     current_setting('s076.beta_team')::uuid, current_setting('s076.beta_co')::uuid,
     '07600000-0000-0000-0000-0000000000cc','d1b76000-0000-0000-0000-000000000001',
     'PLACED', '[{"name":"Chapati","unit_price_ugx":1000,"quantity":1,"line_value_ugx":1000}]'::jsonb,
     1000, now()-interval '9m');

-- =========================================================================
-- [1] OWN-TEAM ONLY (A): exactly Alpha's 5 orders at G1 — never Beta's.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0076';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_has_beta BOOLEAN;
BEGIN
    SELECT count(*),
           bool_or(r.id = '0b760001-0000-0000-0000-000000000001')
      INTO v_ct, v_has_beta
      FROM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001') r;

    IF v_ct = 5 AND v_has_beta IS NOT TRUE THEN
        RAISE NOTICE '[PASS][1] caller A lists EXACTLY its 5 orders — Beta''s order never appears';
    ELSE
        RAISE EXCEPTION '[FAIL][1] ct=% has_beta=% (want 5, false)', v_ct, v_has_beta;
    END IF;
END $$;

-- =========================================================================
-- [2] LIVE-QUEUE ORDER (A): active before terminal, soonest placed_at first ->
--     o1(PLACED,-10m) o2(PREPARING,-8m) o3(READY,-5m) | o5(REJECTED,-40m) o4(COLLECTED,-30m).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0076';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ids UUID[];
BEGIN
    SELECT array_agg(r.id ORDER BY o) INTO v_ids
      FROM (
        SELECT id, row_number() OVER () AS o
          FROM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001')
      ) r;

    IF v_ids = ARRAY['0a760001-0000-0000-0000-000000000001'::uuid,  -- PLACED -10m
                     '0a760001-0000-0000-0000-000000000002'::uuid,  -- PREPARING -8m
                     '0a760001-0000-0000-0000-000000000003'::uuid,  -- READY -5m
                     '0a760001-0000-0000-0000-000000000005'::uuid,  -- REJECTED -40m (terminal, oldest)
                     '0a760001-0000-0000-0000-000000000004'::uuid]  -- COLLECTED -30m (terminal)
    THEN
        RAISE NOTICE '[PASS][2] live queue before terminal; soonest placed_at first in each bucket';
    ELSE
        RAISE EXCEPTION '[FAIL][2] order was % (want o1,o2,o3,o5,o4)', v_ids;
    END IF;
END $$;

-- =========================================================================
-- [3] OWN-TEAM ONLY (B): exactly Beta's 1 order at G1 — never Alpha's.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0076';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_id UUID;
BEGIN
    SELECT count(*), max(r.id::text)::uuid INTO v_ct, v_id
      FROM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001') r;

    IF v_ct = 1 AND v_id = '0b760001-0000-0000-0000-000000000001' THEN
        RAISE NOTICE '[PASS][3] caller B lists ONLY its own order — list is team-scoped, not "all orders at G1"';
    ELSE
        RAISE EXCEPTION '[FAIL][3] ct=% id=% (want 1, Beta''s order)', v_ct, v_id;
    END IF;
END $$;

-- =========================================================================
-- [4] ROW SHAPE (A): buyer_display = the buyer's display_name (not the raw id);
--     status/listed_value echo the row. Money-blind: no PAID state exists on the wire.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0076';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_disp TEXT; v_status TEXT; v_val BIGINT;
BEGIN
    SELECT r.buyer_display, r.status, r.listed_value_ugx
      INTO v_disp, v_status, v_val
      FROM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001') r
     WHERE r.id = '0a760001-0000-0000-0000-000000000002';  -- o2 PREPARING, value 6000

    IF v_disp = 'Buyer Nakato S076' AND v_status = 'PREPARING' AND v_val = 6000 THEN
        RAISE NOTICE '[PASS][4] buyer_display is the display_name (not the raw buyer_person_id); status/value echo the row';
    ELSE
        RAISE EXCEPTION '[FAIL][4] disp=% status=% val=% (want Buyer Nakato S076, PREPARING, 6000)',
            v_disp, v_status, v_val;
    END IF;
END $$;

-- =========================================================================
-- [5] STATUS FILTER (A): p_status='PLACED' -> {o1}; p_status='COLLECTED' -> {o4}.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0076';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_placed UUID[]; v_collected UUID[];
BEGIN
    SELECT array_agg(id) INTO v_placed
      FROM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001','PLACED');
    SELECT array_agg(id) INTO v_collected
      FROM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001','COLLECTED');

    IF v_placed = ARRAY['0a760001-0000-0000-0000-000000000001'::uuid]
       AND v_collected = ARRAY['0a760001-0000-0000-0000-000000000004'::uuid]
    THEN
        RAISE NOTICE '[PASS][5] p_status filter narrows to exactly that status';
    ELSE
        RAISE EXCEPTION '[FAIL][5] placed=% collected=% (want {o1}, {o4})', v_placed, v_collected;
    END IF;
END $$;

-- =========================================================================
-- [6] INVALID STATUS: an unknown p_status raises invalid_parameter_value (22023).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0076';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001','PAID');
        v_msg := 'ACCEPTED INVALID STATUS (should have raised)';
    EXCEPTION WHEN invalid_parameter_value THEN
        v_msg := 'rejected';
    END;
    IF v_msg = 'rejected' THEN
        RAISE NOTICE '[PASS][6] unknown p_status (e.g. PAID) raises invalid_parameter_value — not a silent empty';
    ELSE
        RAISE EXCEPTION '[FAIL][6] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [7] EMPTY, NOT ERROR: A queries G2 (no orders) -> 0 rows; non-vendor C -> 0 rows.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0076';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_g2 INT;
BEGIN
    SELECT count(*) INTO v_g2
      FROM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000002');
    IF v_g2 <> 0 THEN
        RAISE EXCEPTION '[FAIL][7a] A listed % orders in G2 (want 0 — clean empty)', v_g2;
    END IF;
    RAISE NOTICE '[PASS][7a] a gathering with no orders for the caller''s team returns 0 rows, not an error';
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07600000-0000-0000-0000-0000000000b0';  -- caller C, non-vendor
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct
      FROM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001');
    IF v_ct <> 0 THEN
        RAISE EXCEPTION '[FAIL][7b] non-vendor caller listed % orders (want 0)', v_ct;
    END IF;
    RAISE NOTICE '[PASS][7b] non-vendor caller lists zero rows — honest empty, not a leak/error';
END $$;

-- =========================================================================
-- [8] EFFECTIVE ACL (teeth) — anon NO EXECUTE, authenticated EXECUTE.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public.my_team_vendor_orders(uuid,text)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.my_team_vendor_orders(uuid,text)','EXECUTE');
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][8] effective ACL: anon NO EXECUTE, authenticated EXECUTE (lock verified, not inferred)';
    ELSE
        RAISE EXCEPTION '[FAIL][8] anon_exec=% auth_exec=% (want false,true)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [9] ANON EXECUTE DENIED — calling as the anon role raises insufficient_privilege.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001');
        v_msg := 'ANON EXECUTE SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][9] anon EXECUTE denied (insufficient_privilege) — the team order list is closed to anon';
    ELSE
        RAISE EXCEPTION '[FAIL][9] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [10] UNAUTHENTICATED GUARD — authenticated role with NULL auth.uid() raises
--      insufficient_privilege (the in-function guard, defence-in-depth past the ACL).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '';  -- auth.uid() -> NULL
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.my_team_vendor_orders('67600000-0000-0000-0000-000000000001');
        v_msg := 'NULL-UID CALL SUCCEEDED (guard missing)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][10] authenticated-but-unauthenticated (NULL uid) raises insufficient_privilege';
    ELSE
        RAISE EXCEPTION '[FAIL][10] %', v_msg;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S076] all assertions passed — my_team_vendor_orders lists the caller''s OWN team orders for one gathering, live-queue-first, own-team-only';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S076 (s076) suite complete (transaction rolled back; no test data persisted) ---'
