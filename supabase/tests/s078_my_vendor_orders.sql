-- =====================================================================
-- S078 (vendor-my-orders-read-rpc) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S078. Suite number: s078 (s077 highest taken; s078 free).
--
-- Scope (migration under test):
--   20260723100000_fn_my_vendor_orders.sql
--     my_vendor_orders(p_gathering_id DEFAULT NULL) — SECURITY DEFINER, BUYER-scoped
--     list of the caller's OWN vendor orders (the mirror of S076's team-side RPC),
--     live-queue-first. OWN-ORDERS-ONLY (a caller never sees another buyer's orders,
--     even at the same gathering). Optional gathering filter; NULL = all gatherings.
--
-- WHY (screen 4's door): sub-project B2's "My order" status screen needs a shaped
--   order LIST. The only buyer-side read of `vendor_order` today is the base-table RLS
--   policy `vendor_order_select_buyer` — raw row, raw vendor_company_id, no ordering,
--   no filter. This RPC is that missing list. The load-bearing invariant is the
--   ACCESS-CONTROL BOUNDARY: a buyer lists ONLY their own orders, NEVER another buyer's,
--   even sharing one gathering and the same booth.
--
-- FIXTURE (teeth): ONE shared gathering G1 (LIVE) + a second G2 (PUBLISHED, for the
--   gathering-filter + NULL-all cases) + ONE vendor company Alpha (a team vending at
--   both) + TWO buyers (Buyer1, Buyer2) + one authed Person Z with NO orders.
--     * Buyer1 @ G1: 5 orders — PLACED(now-10m) PREPARING(now-8m) READY(now-5m)
--         COLLECTED(now-30m) REJECTED(now-40m).
--     * Buyer1 @ G2: 1 order  — PLACED(now-3m).
--     * Buyer2 @ G1: 1 order  — PLACED(now-9m)   (the cross-buyer teeth).
--   Callers: Buyer1, Buyer2, Z (authed, no orders).
--     * Buyer1(G1) -> exactly Buyer1's 5 G1 orders, live-first; NEVER Buyer2's.
--     * Buyer1(NULL) -> all 6 of Buyer1's orders across G1+G2.
--     * Buyer1(G2) -> exactly the 1 G2 order.
--     * Buyer2(G1) -> exactly Buyer2's 1 order; NEVER Buyer1's.
--     * Z -> zero rows.
--   If the own-buyer filter ever loosens, Buyer1 would see Buyer2's order and [1]/[3] break.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a broken
--   invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1] OWN-ORDERS ONLY (Buyer1): caller lists EXACTLY its own 5 G1 orders — never Buyer2's.
--   [2] LIVE-QUEUE ORDER (Buyer1): active (PLACED/PREPARING/READY) before terminal, soonest
--       placed_at first in each bucket -> o1,o2,o3 (active) then o5,o4 (terminal).
--   [3] OWN-ORDERS ONLY (Buyer2): caller lists EXACTLY its own 1 G1 order — never Buyer1's.
--   [4] ROW SHAPE (Buyer1): vendor_company_name is the booth's vendor_company.name (not the
--       raw id); status/listed_value_ugx echo the row; money-blind (no PAID state exists).
--   [5] GATHERING FILTER + NULL-ALL (Buyer1): p_gathering_id=NULL -> all 6; =G2 -> exactly {o6}.
--   [6] EMPTY, NOT ERROR: Buyer2 queries G2 (no orders there) -> 0 rows; Z (no orders) -> 0 rows.
--   [7] EFFECTIVE ACL (teeth): has_function_privilege anon=f, authenticated=t.
--   [8] ANON EXECUTE DENIED: calling as anon raises insufficient_privilege.
--   [9] UNAUTHENTICATED GUARD: authenticated role with NULL auth.uid() raises
--       insufficient_privilege (the in-function guard, not just the ACL).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0078)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('07800000-0000-0000-0000-0000000000a0'),  -- organiser
    ('07800000-0000-0000-0000-0000000000c0'),  -- Buyer1
    ('07800000-0000-0000-0000-0000000000d0'),  -- Buyer2
    ('07800000-0000-0000-0000-0000000000e0'),  -- Z (authed, no orders)
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0078');   -- Alpha owner (vendor)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('07800000-0000-0000-0000-0000000000aa','07800000-0000-0000-0000-0000000000a0','Organiser S078','+256700000780',true),
    ('07800000-0000-0000-0000-0000000000cc','07800000-0000-0000-0000-0000000000c0','Buyer1 Nakato S078','+256700000781',true),
    ('07800000-0000-0000-0000-0000000000dd','07800000-0000-0000-0000-0000000000d0','Buyer2 Okello S078','+256700000782',true),
    ('07800000-0000-0000-0000-0000000000ee','07800000-0000-0000-0000-0000000000e0','Person Z S078','+256700000783',true),
    ('a1111111-1111-1111-1111-111111110078','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0078','Owner Alpha S078','+256700000784',true);

-- Two gatherings: G1 LIVE (Buyer1 + Buyer2 order here), G2 PUBLISHED (Buyer1's 2nd order).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('67800000-0000-0000-0000-000000000001',NULL,'07800000-0000-0000-0000-0000000000aa',
     'S078 G1 live', now()-interval '1h', now()+interval '3h','LIVE',true,'physical',ARRAY['festival'],NULL),
    ('67800000-0000-0000-0000-000000000002',NULL,'07800000-0000-0000-0000-0000000000aa',
     'S078 G2 upcoming', now()+interval '2d', now()+interval '2d 3h','PUBLISHED',true,'physical',ARRAY['festival'],NULL);

-- One vendor company Alpha + a team, via the S011 RPCs (creator becomes owner). The buyer
-- sees vendor_company.name; the booth's identity is what "My orders" surfaces.
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0078';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_co UUID; v_team UUID;
BEGIN
    v_co   := public.create_vendor_company('Alpha Co S078', NULL, NULL);
    v_team := public.create_vendor_team(v_co, 'Alpha Team');
    PERFORM set_config('s078.alpha_co',   v_co::text,   true);
    PERFORM set_config('s078.alpha_team', v_team::text, true);
END $$;

-- Superuser fixture: a menu_template + an event-menu snapshot per gathering (vendor_order
-- FK-requires source_event_menu_id), then the orders themselves. vendor_order has NO client
-- write path (all writes flow through the SECURITY DEFINER RPCs), so a direct insert as
-- owner mirrors s076's superuser fixture pattern.
RESET ROLE;
INSERT INTO public.menu_template (id, vendor_company_id, name, version)
VALUES
    ('e1a78000-0000-0000-0000-000000000001', current_setting('s078.alpha_co')::uuid, 'Alpha Menu', 1);

INSERT INTO public.vendor_event_menu
    (id, vendor_team_id, gathering_id, source_template_id, source_template_version, items, imported_by_person_id)
VALUES
    -- @ G1
    ('d1a78000-0000-0000-0000-000000000001', current_setting('s078.alpha_team')::uuid,
     '67800000-0000-0000-0000-000000000001', 'e1a78000-0000-0000-0000-000000000001', 1,
     '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     'a1111111-1111-1111-1111-111111110078'),
    -- @ G2
    ('d1a78000-0000-0000-0000-000000000002', current_setting('s078.alpha_team')::uuid,
     '67800000-0000-0000-0000-000000000002', 'e1a78000-0000-0000-0000-000000000001', 1,
     '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     'a1111111-1111-1111-1111-111111110078');

-- Buyer1 @ G1: five orders across live + terminal states, distinct placed_at.
INSERT INTO public.vendor_order
    (id, gathering_id, vendor_team_id, vendor_company_id, buyer_person_id, source_event_menu_id,
     status, items, listed_value_ugx, placed_at, ready_at, collected_at, terminal_at)
VALUES
    -- o1 PLACED
    ('0a780001-0000-0000-0000-000000000001','67800000-0000-0000-0000-000000000001',
     current_setting('s078.alpha_team')::uuid, current_setting('s078.alpha_co')::uuid,
     '07800000-0000-0000-0000-0000000000cc','d1a78000-0000-0000-0000-000000000001',
     'PLACED', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '10m', NULL, NULL, NULL),
    -- o2 PREPARING (value 6000 — the row-shape probe)
    ('0a780001-0000-0000-0000-000000000002','67800000-0000-0000-0000-000000000001',
     current_setting('s078.alpha_team')::uuid, current_setting('s078.alpha_co')::uuid,
     '07800000-0000-0000-0000-0000000000cc','d1a78000-0000-0000-0000-000000000001',
     'PREPARING', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":2,"line_value_ugx":6000}]'::jsonb,
     6000, now()-interval '8m', NULL, NULL, NULL),
    -- o3 READY
    ('0a780001-0000-0000-0000-000000000003','67800000-0000-0000-0000-000000000001',
     current_setting('s078.alpha_team')::uuid, current_setting('s078.alpha_co')::uuid,
     '07800000-0000-0000-0000-0000000000cc','d1a78000-0000-0000-0000-000000000001',
     'READY', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '5m', now()-interval '2m', NULL, NULL),
    -- o4 COLLECTED (terminal, placed now-30m)
    ('0a780001-0000-0000-0000-000000000004','67800000-0000-0000-0000-000000000001',
     current_setting('s078.alpha_team')::uuid, current_setting('s078.alpha_co')::uuid,
     '07800000-0000-0000-0000-0000000000cc','d1a78000-0000-0000-0000-000000000001',
     'COLLECTED', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '30m', now()-interval '25m', now()-interval '20m', now()-interval '20m'),
    -- o5 REJECTED (terminal, placed now-40m — oldest)
    ('0a780001-0000-0000-0000-000000000005','67800000-0000-0000-0000-000000000001',
     current_setting('s078.alpha_team')::uuid, current_setting('s078.alpha_co')::uuid,
     '07800000-0000-0000-0000-0000000000cc','d1a78000-0000-0000-0000-000000000001',
     'REJECTED', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '40m', NULL, NULL, now()-interval '35m');

-- Buyer1 @ G2: one PLACED order (the gathering-filter + NULL-all teeth).
INSERT INTO public.vendor_order
    (id, gathering_id, vendor_team_id, vendor_company_id, buyer_person_id, source_event_menu_id,
     status, items, listed_value_ugx, placed_at)
VALUES
    ('0a780002-0000-0000-0000-000000000006','67800000-0000-0000-0000-000000000002',
     current_setting('s078.alpha_team')::uuid, current_setting('s078.alpha_co')::uuid,
     '07800000-0000-0000-0000-0000000000cc','d1a78000-0000-0000-0000-000000000002',
     'PLACED', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '3m');

-- Buyer2 @ G1: one PLACED order (the cross-buyer teeth — same booth, same gathering).
INSERT INTO public.vendor_order
    (id, gathering_id, vendor_team_id, vendor_company_id, buyer_person_id, source_event_menu_id,
     status, items, listed_value_ugx, placed_at)
VALUES
    ('0b780001-0000-0000-0000-000000000001','67800000-0000-0000-0000-000000000001',
     current_setting('s078.alpha_team')::uuid, current_setting('s078.alpha_co')::uuid,
     '07800000-0000-0000-0000-0000000000dd','d1a78000-0000-0000-0000-000000000001',
     'PLACED', '[{"name":"Rolex","unit_price_ugx":3000,"quantity":1,"line_value_ugx":3000}]'::jsonb,
     3000, now()-interval '9m');

-- =========================================================================
-- [1] OWN-ORDERS ONLY (Buyer1): exactly Buyer1's 5 G1 orders — never Buyer2's.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07800000-0000-0000-0000-0000000000c0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_has_buyer2 BOOLEAN;
BEGIN
    SELECT count(*),
           bool_or(r.id = '0b780001-0000-0000-0000-000000000001')
      INTO v_ct, v_has_buyer2
      FROM public.my_vendor_orders('67800000-0000-0000-0000-000000000001') r;

    IF v_ct = 5 AND v_has_buyer2 IS NOT TRUE THEN
        RAISE NOTICE '[PASS][1] Buyer1 lists EXACTLY its 5 G1 orders — Buyer2''s order never appears';
    ELSE
        RAISE EXCEPTION '[FAIL][1] ct=% has_buyer2=% (want 5, false)', v_ct, v_has_buyer2;
    END IF;
END $$;

-- =========================================================================
-- [2] LIVE-QUEUE ORDER (Buyer1): active before terminal, soonest placed_at first ->
--     o1(PLACED,-10m) o2(PREPARING,-8m) o3(READY,-5m) | o5(REJECTED,-40m) o4(COLLECTED,-30m).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07800000-0000-0000-0000-0000000000c0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ids UUID[];
BEGIN
    SELECT array_agg(r.id ORDER BY o) INTO v_ids
      FROM (
        SELECT id, row_number() OVER () AS o
          FROM public.my_vendor_orders('67800000-0000-0000-0000-000000000001')
      ) r;

    IF v_ids = ARRAY['0a780001-0000-0000-0000-000000000001'::uuid,  -- PLACED -10m
                     '0a780001-0000-0000-0000-000000000002'::uuid,  -- PREPARING -8m
                     '0a780001-0000-0000-0000-000000000003'::uuid,  -- READY -5m
                     '0a780001-0000-0000-0000-000000000005'::uuid,  -- REJECTED -40m (terminal, oldest)
                     '0a780001-0000-0000-0000-000000000004'::uuid]  -- COLLECTED -30m (terminal)
    THEN
        RAISE NOTICE '[PASS][2] live queue before terminal; soonest placed_at first in each bucket';
    ELSE
        RAISE EXCEPTION '[FAIL][2] order was % (want o1,o2,o3,o5,o4)', v_ids;
    END IF;
END $$;

-- =========================================================================
-- [3] OWN-ORDERS ONLY (Buyer2): exactly Buyer2's 1 G1 order — never Buyer1's.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07800000-0000-0000-0000-0000000000d0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_id UUID;
BEGIN
    SELECT count(*), max(r.id::text)::uuid INTO v_ct, v_id
      FROM public.my_vendor_orders('67800000-0000-0000-0000-000000000001') r;

    IF v_ct = 1 AND v_id = '0b780001-0000-0000-0000-000000000001' THEN
        RAISE NOTICE '[PASS][3] Buyer2 lists ONLY its own order — list is buyer-scoped, not "all orders at G1"';
    ELSE
        RAISE EXCEPTION '[FAIL][3] ct=% id=% (want 1, Buyer2''s order)', v_ct, v_id;
    END IF;
END $$;

-- =========================================================================
-- [4] ROW SHAPE (Buyer1): vendor_company_name = the booth's vendor_company.name (not the
--     raw id); status/listed_value echo the row. Money-blind: no PAID state exists.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07800000-0000-0000-0000-0000000000c0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_name TEXT; v_status TEXT; v_val BIGINT;
BEGIN
    SELECT r.vendor_company_name, r.status, r.listed_value_ugx
      INTO v_name, v_status, v_val
      FROM public.my_vendor_orders('67800000-0000-0000-0000-000000000001') r
     WHERE r.id = '0a780001-0000-0000-0000-000000000002';  -- o2 PREPARING, value 6000

    IF v_name = 'Alpha Co S078' AND v_status = 'PREPARING' AND v_val = 6000 THEN
        RAISE NOTICE '[PASS][4] vendor_company_name is the booth name (not the raw vendor_company_id); status/value echo the row';
    ELSE
        RAISE EXCEPTION '[FAIL][4] name=% status=% val=% (want Alpha Co S078, PREPARING, 6000)',
            v_name, v_status, v_val;
    END IF;
END $$;

-- =========================================================================
-- [5] GATHERING FILTER + NULL-ALL (Buyer1): p_gathering_id=NULL -> all 6 (5 G1 + 1 G2);
--     p_gathering_id=G2 -> exactly {o6}.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07800000-0000-0000-0000-0000000000c0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_all INT; v_has_g2 BOOLEAN; v_g2 UUID[];
BEGIN
    SELECT count(*), bool_or(r.id = '0a780002-0000-0000-0000-000000000006')
      INTO v_all, v_has_g2
      FROM public.my_vendor_orders(NULL) r;                         -- all gatherings

    SELECT array_agg(id) INTO v_g2
      FROM public.my_vendor_orders('67800000-0000-0000-0000-000000000002');  -- G2 only

    IF v_all = 6 AND v_has_g2 IS TRUE
       AND v_g2 = ARRAY['0a780002-0000-0000-0000-000000000006'::uuid]
    THEN
        RAISE NOTICE '[PASS][5] NULL returns all 6 of Buyer1''s orders across G1+G2; the G2 filter narrows to exactly {o6}';
    ELSE
        RAISE EXCEPTION '[FAIL][5] all=% has_g2=% g2=% (want 6, true, {o6})', v_all, v_has_g2, v_g2;
    END IF;
END $$;

-- =========================================================================
-- [6] EMPTY, NOT ERROR: Buyer2 @ G2 (no orders there) -> 0 rows; Z (no orders at all) -> 0.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07800000-0000-0000-0000-0000000000d0';  -- Buyer2
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct
      FROM public.my_vendor_orders('67800000-0000-0000-0000-000000000002');  -- G2, Buyer2 has none
    IF v_ct <> 0 THEN
        RAISE EXCEPTION '[FAIL][6a] Buyer2 listed % orders in G2 (want 0 — clean empty)', v_ct;
    END IF;
    RAISE NOTICE '[PASS][6a] a gathering with no orders for the caller returns 0 rows, not an error';
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07800000-0000-0000-0000-0000000000e0';  -- Person Z, no orders
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct
      FROM public.my_vendor_orders(NULL);
    IF v_ct <> 0 THEN
        RAISE EXCEPTION '[FAIL][6b] a caller with zero orders listed % (want 0)', v_ct;
    END IF;
    RAISE NOTICE '[PASS][6b] a caller with zero orders lists zero rows — honest empty, not an error';
END $$;

-- =========================================================================
-- [7] EFFECTIVE ACL (teeth) — anon NO EXECUTE, authenticated EXECUTE.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public.my_vendor_orders(uuid)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.my_vendor_orders(uuid)','EXECUTE');
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][7] effective ACL: anon NO EXECUTE, authenticated EXECUTE (lock verified, not inferred)';
    ELSE
        RAISE EXCEPTION '[FAIL][7] anon_exec=% auth_exec=% (want false,true)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [8] ANON EXECUTE DENIED — calling as the anon role raises insufficient_privilege.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.my_vendor_orders('67800000-0000-0000-0000-000000000001');
        v_msg := 'ANON EXECUTE SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][8] anon EXECUTE denied (insufficient_privilege) — the buyer order list is closed to anon';
    ELSE
        RAISE EXCEPTION '[FAIL][8] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [9] UNAUTHENTICATED GUARD — authenticated role with NULL auth.uid() raises
--     insufficient_privilege (the in-function guard, defence-in-depth past the ACL).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '';  -- auth.uid() -> NULL
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.my_vendor_orders('67800000-0000-0000-0000-000000000001');
        v_msg := 'NULL-UID CALL SUCCEEDED (guard missing)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][9] authenticated-but-unauthenticated (NULL uid) raises insufficient_privilege';
    ELSE
        RAISE EXCEPTION '[FAIL][9] %', v_msg;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S078] all assertions passed — my_vendor_orders lists the caller''s OWN vendor orders, live-queue-first, own-buyer-only, optional gathering filter';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S078 (s078) suite complete (transaction rolled back; no test data persisted) ---'
