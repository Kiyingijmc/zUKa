-- =====================================================================
-- S019 (vendor-feed-and-console) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S023 (vendor-feed-and-console, "Vendor Session F").
-- Suite FILE number: s019 is the next free SQL suite (s004-s018 taken; note
--   s018_concurrency/ is a *bash* directory, not this numbering).
--
-- Scope (migrations under test):
--   20260708110000_vendor_feed_console_schema.sql
--     (vendor_presence.status += SOLD_OUT; ticket.vendor_category_id)
--   20260708110001_fn_register_vendor_credential_category.sql
--     (register_vendor_credential now stamps ticket.vendor_category_id — item 3a)
--   20260708110002_fn_vendor_feed_console.sql
--     (vendor_feed, vendor_status_toggle, reactivate_vendor_presence)
--
-- Design authority: DESIGN_Vendor_Marketplace.md §3 / §7 SESSION F.
--   CONCEPT_In_Event_Vendor_Marketplace.md Ch 3 (lifecycle + condition (e)),
--   Ch 3G (instant unlock, no appeal queue), Ch 5b, Ch 7 (VendorStatusChanged).
--   Vol 14 Ch15 (event registry). ADR-015 (append-only), ADR-014 (human
--   revocation; settlement unlocks). SOUL red line 5 (zero-login discovery
--   untouched — vendor_feed is a SEPARATE gated RPC). RS022-F1 (feed bounds the
--   uncapped snapshot on both axes).
--   Founder plan-gate rulings (2026-07-08): one status column + SOLD_OUT (item 1),
--   dedicated reactivation RPC (item 2), feed category via a tiny ticket link
--   (item 3a).
--
-- Method note: presence-state fixtures are direct-inserted as the superuser
--   (the RPC-only write barrier is REVOKEd from anon/authenticated, not the
--   owner). Scan-time activation itself is owned + proven by s016 (S019); this
--   suite's subject is the feed, the toggle, and reactivation — so it seeds the
--   presence states directly rather than re-drive check_in_ticket(). The blocked
--   credential is modelled as its S016-proven end state: a CHECKED_IN vendor
--   ticket with NO presence row.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so
-- a broken invariant aborts the run non-zero.
--
-- Assertions:
--   [1] register_vendor_credential stamps ticket.vendor_category_id (item 3a).
--   [2] vendor_feed to a CHECKED_IN attendee returns the VISIBLE set only:
--       LIVE + PAUSED + SOLD_OUT appear (visible-but-labelled); DORMANT, CLOSED,
--       and a blocked vendor (no presence) do NOT — matches the item-1 ruling,
--       not a hard-coded "LIVE only".
--   [3] vendor_feed carries category (item 3a) + the imported menu items.
--   [4] vendor_feed bounds BOTH axes (RS022-F1): a >50-item snapshot is
--       truncated to the item cap (total reported, menu_truncated=true), and
--       p_limit caps the vendor-row count.
--   [5] Attendance gate: a non-attendee (ISSUED-not-CHECKED_IN ticket) gets ZERO
--       rows; a checked-in attendee gets rows — proves it gates on CHECKED_IN,
--       not merely "holds a ticket".
--   [6] anon cannot EXECUTE vendor_feed / vendor_status_toggle /
--       reactivate_vendor_presence (REVOKE hygiene).
--   [7] vendor_status_toggle: PAUSE moves LIVE→PAUSED and emits EXACTLY ONE
--       VendorStatusChanged; DONE moves →CLOSED (terminal), sets closed_at.
--   [8] toggle membership guard: a non-member cannot toggle another company's
--       presence (insufficient_privilege).
--   [9] toggle refuses a terminal CLOSED presence (check_violation); an unknown
--       command is rejected (check_violation) — the mapping has teeth.
--   [10] reactivation vs the lock: while locked -> refused (check_violation), no
--        presence created; after settlement -> creates the LIVE presence + EXACTLY
--        ONE VendorPresenceActivated, and writes NO commission_debt_ledger row.
--   [11] reactivation membership guard: a non-member is refused
--        (insufficient_privilege).
--   [12] Direct-write denial: authenticated INSERT into vendor_presence is denied
--        (42501) — writes only via the RPCs.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0019)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('019a0000-0000-0000-0000-0000000000a0'),  -- organiser
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0019'),  -- owner alpha (multi-team vendor)
    ('cccccccc-cccc-cccc-cccc-cccccccc0019'),  -- owner gamma (locked vendor)
    ('dddddddd-dddd-dddd-dddd-dddddddd0019'),  -- unrelated x (guards)
    ('019a0000-0000-0000-0000-0000000000a1'),  -- attendee ann (CHECKED_IN)
    ('019a0000-0000-0000-0000-0000000000a2');  -- visitor vic (NOT checked in)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('019a0000-0000-0000-0000-0000000000b0','019a0000-0000-0000-0000-0000000000a0','Organiser S019','+256700000190',true),
    ('11111111-1111-1111-1111-111111110019','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0019','Owner Alpha S019','+256700000191',true),
    ('33333333-3333-3333-3333-333333330019','cccccccc-cccc-cccc-cccc-cccccccc0019','Owner Gamma S019','+256700000193',true),
    ('44444444-4444-4444-4444-444444440019','dddddddd-dddd-dddd-dddd-dddddddd0019','Unrelated X S019','+256700000194',true),
    ('019a0000-0000-0000-0000-0000000000b1','019a0000-0000-0000-0000-0000000000a1','Attendee Ann S019','+256700000195',true),
    ('019a0000-0000-0000-0000-0000000000b2','019a0000-0000-0000-0000-0000000000a2','Visitor Vic S019','+256700000196',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c1900000-0000-0000-0000-0000000000cc','Kampala S019','kampala-s019',true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('61900000-0000-0000-0000-000000000001','c1900000-0000-0000-0000-0000000000cc','019a0000-0000-0000-0000-0000000000b0',
     'S019 G1', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL);

-- Platform reference data + a vendor tier (for the register-stamp test, item 3a).
INSERT INTO public.vendor_category (id, name, trackability_level, sort_order)
VALUES ('ca190000-0000-0000-0000-0000000000f0','Food S019','fully',1);

INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES ('ca190000-0000-0000-0000-0000000000f0','fully',100000);

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active, vendor_category_id)
VALUES
    ('7e190000-0000-0000-0000-0000000000d1','61900000-0000-0000-0000-000000000001','Food Pitch S019',100000,4,true,'ca190000-0000-0000-0000-0000000000f0');

-- Alpha company + its many teams (a multi-team vendor at one gathering).
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0019';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID;
BEGIN
    v_company := public.create_vendor_company('Alpha Vendor Co S019', 'https://logo/alpha.png', NULL);
    PERFORM set_config('s019.company_alpha', v_company::text, true);
    PERFORM set_config('s019.team_live',    public.create_vendor_team(v_company, 'Alpha Live Crew')::text,    true);
    PERFORM set_config('s019.team_big',     public.create_vendor_team(v_company, 'Alpha Big Menu Crew')::text, true);
    PERFORM set_config('s019.team_paused',  public.create_vendor_team(v_company, 'Alpha Paused Crew')::text,  true);
    PERFORM set_config('s019.team_soldout', public.create_vendor_team(v_company, 'Alpha SoldOut Crew')::text, true);
    PERFORM set_config('s019.team_closed',  public.create_vendor_team(v_company, 'Alpha Closed Crew')::text,  true);
    PERFORM set_config('s019.team_dormant', public.create_vendor_team(v_company, 'Alpha Dormant Crew')::text, true);
    PERFORM set_config('s019.team_reg',     public.create_vendor_team(v_company, 'Alpha Register Crew')::text, true);
END $$;

-- Gamma company (will be locked) + its team for the reactivation test.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0019';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID;
BEGIN
    v_company := public.create_vendor_company('Gamma Vendor Co S019', NULL, NULL);
    PERFORM set_config('s019.company_gamma', v_company::text, true);
    PERFORM set_config('s019.team_gamma', public.create_vendor_team(v_company, 'Gamma Crew')::text, true);
END $$;
RESET ROLE;

-- -------------------------------------------------------------------------
-- Attendee tickets: Ann is CHECKED_IN on G1 (can read the feed); Vic holds an
-- ISSUED ticket but is NOT checked in (attendance-gate negative).
-- -------------------------------------------------------------------------
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status, provenance_origin, price_ugx)
VALUES
    ('7c190000-0000-0000-0000-000000000001','61900000-0000-0000-0000-000000000001',
     '019a0000-0000-0000-0000-0000000000b1','019a0000-0000-0000-0000-0000000000b1','standard','CHECKED_IN','purchase',5000),
    ('7c190000-0000-0000-0000-000000000002','61900000-0000-0000-0000-000000000001',
     '019a0000-0000-0000-0000-0000000000b2','019a0000-0000-0000-0000-0000000000b2','standard','ISSUED','purchase',5000);

-- -------------------------------------------------------------------------
-- Vendor credentials + presences (direct-insert as superuser). Each on a
-- DISTINCT team (satisfies the no-double-issue partial UNIQUE index). The
-- ticket carries vendor_category_id = Food so the feed's category join resolves.
-- -------------------------------------------------------------------------
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, vendor_team_id, vendor_category_id)
VALUES
    ('7c190000-0000-0000-0000-000000000101','61900000-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111110019','11111111-1111-1111-1111-111111110019','vendor','CHECKED_IN','purchase',0,current_setting('s019.team_live')::uuid,   'ca190000-0000-0000-0000-0000000000f0'),
    ('7c190000-0000-0000-0000-000000000102','61900000-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111110019','11111111-1111-1111-1111-111111110019','vendor','CHECKED_IN','purchase',0,current_setting('s019.team_big')::uuid,    'ca190000-0000-0000-0000-0000000000f0'),
    ('7c190000-0000-0000-0000-000000000103','61900000-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111110019','11111111-1111-1111-1111-111111110019','vendor','CHECKED_IN','purchase',0,current_setting('s019.team_paused')::uuid, 'ca190000-0000-0000-0000-0000000000f0'),
    ('7c190000-0000-0000-0000-000000000104','61900000-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111110019','11111111-1111-1111-1111-111111110019','vendor','CHECKED_IN','purchase',0,current_setting('s019.team_soldout')::uuid,'ca190000-0000-0000-0000-0000000000f0'),
    ('7c190000-0000-0000-0000-000000000105','61900000-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111110019','11111111-1111-1111-1111-111111110019','vendor','CHECKED_IN','purchase',0,current_setting('s019.team_closed')::uuid, 'ca190000-0000-0000-0000-0000000000f0'),
    ('7c190000-0000-0000-0000-000000000106','61900000-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111110019','11111111-1111-1111-1111-111111110019','vendor','CHECKED_IN','purchase',0,current_setting('s019.team_dormant')::uuid,'ca190000-0000-0000-0000-0000000000f0'),
    -- Gamma's blocked-at-the-gate credential: CHECKED_IN, but NO presence row.
    ('7c190000-0000-0000-0000-000000000107','61900000-0000-0000-0000-000000000001','33333333-3333-3333-3333-333333330019','33333333-3333-3333-3333-333333330019','vendor','CHECKED_IN','purchase',0,current_setting('s019.team_gamma')::uuid,  'ca190000-0000-0000-0000-0000000000f0');

INSERT INTO public.vendor_presence
    (id, vendor_team_id, gathering_id, credential_id, status, activated_at)
VALUES
    ('9e190000-0000-0000-0000-000000000101',current_setting('s019.team_live')::uuid,   '61900000-0000-0000-0000-000000000001','7c190000-0000-0000-0000-000000000101','LIVE',    now()),
    ('9e190000-0000-0000-0000-000000000102',current_setting('s019.team_big')::uuid,    '61900000-0000-0000-0000-000000000001','7c190000-0000-0000-0000-000000000102','LIVE',    now()),
    ('9e190000-0000-0000-0000-000000000103',current_setting('s019.team_paused')::uuid, '61900000-0000-0000-0000-000000000001','7c190000-0000-0000-0000-000000000103','PAUSED',  now()),
    ('9e190000-0000-0000-0000-000000000104',current_setting('s019.team_soldout')::uuid,'61900000-0000-0000-0000-000000000001','7c190000-0000-0000-0000-000000000104','SOLD_OUT',now()),
    ('9e190000-0000-0000-0000-000000000105',current_setting('s019.team_closed')::uuid, '61900000-0000-0000-0000-000000000001','7c190000-0000-0000-0000-000000000105','CLOSED',  now()),
    ('9e190000-0000-0000-0000-000000000106',current_setting('s019.team_dormant')::uuid,'61900000-0000-0000-0000-000000000001','7c190000-0000-0000-0000-000000000106','DORMANT', now());
-- (team_gamma: intentionally NO presence — the blocked state.)

-- Menus: team_live gets a 3-item menu; team_big gets a 60-item menu (cap test).
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0019';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_big JSONB;
BEGIN
    -- Small, exactly-known menu on team_live.
    SELECT template_id INTO v_tid FROM public.save_menu_template(
        current_setting('s019.company_alpha')::uuid, 'Live Menu S019',
        '[{"name":"Skewers","price_ugx":8000,"sort_order":1},
          {"name":"Soda","price_ugx":2000,"sort_order":2},
          {"name":"Water","price_ugx":1500,"sort_order":3}]'::jsonb);
    PERFORM public.import_menu_template(v_tid, '61900000-0000-0000-0000-000000000001',
        current_setting('s019.team_live')::uuid);

    -- 60-item menu on team_big (> the feed's default 50 item cap → truncated).
    SELECT jsonb_agg(jsonb_build_object('name','Item '||g,'price_ugx',1000,'sort_order',g))
      INTO v_big FROM generate_series(1,60) g;
    SELECT template_id INTO v_tid FROM public.save_menu_template(
        current_setting('s019.company_alpha')::uuid, 'Big Menu S019', v_big);
    PERFORM public.import_menu_template(v_tid, '61900000-0000-0000-0000-000000000001',
        current_setting('s019.team_big')::uuid);
END $$;
RESET ROLE;

-- =========================================================================
-- [1] register_vendor_credential stamps ticket.vendor_category_id (item 3a).
-- =========================================================================
-- Organiser authors the terms (organiser role).
SET LOCAL "request.jwt.claim.sub" TO '019a0000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT template_id INTO v_tid
      FROM public.save_vendor_terms_template('Bring your own power; pitch fee non-refundable. S019');
    PERFORM set_config('s019.terms', v_tid::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0019';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ticket UUID; v_cat UUID;
BEGIN
    PERFORM public.accept_vendor_terms(
        current_setting('s019.company_alpha')::uuid,
        '61900000-0000-0000-0000-000000000001',
        current_setting('s019.terms')::uuid);

    SELECT ticket_id INTO v_ticket FROM public.register_vendor_credential(
        '61900000-0000-0000-0000-000000000001',
        '7e190000-0000-0000-0000-0000000000d1',
        current_setting('s019.team_reg')::uuid,
        current_setting('s019.terms')::uuid);
    PERFORM set_config('s019.reg_ticket', v_ticket::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_cat UUID;
BEGIN
    SELECT vendor_category_id INTO v_cat FROM public.ticket
     WHERE id = current_setting('s019.reg_ticket')::uuid;
    IF v_cat = 'ca190000-0000-0000-0000-0000000000f0' THEN
        RAISE NOTICE '[PASS][1] register_vendor_credential stamped ticket.vendor_category_id = the tier''s category (item 3a wiring live)';
    ELSE
        RAISE EXCEPTION '[FAIL][1] register stamp: vendor_category_id=% (want ca19...f0)', v_cat;
    END IF;
END $$;

-- =========================================================================
-- [2] vendor_feed to a CHECKED_IN attendee: the visible set is exactly
--     {LIVE, LIVE, PAUSED, SOLD_OUT}; DORMANT/CLOSED/blocked are hidden.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '019a0000-0000-0000-0000-0000000000a1';  -- Ann
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_total INT; v_live INT; v_paused INT; v_soldout INT; v_hidden INT;
BEGIN
    SELECT count(*),
           count(*) FILTER (WHERE display_status='LIVE'),
           count(*) FILTER (WHERE display_status='PAUSED'),
           count(*) FILTER (WHERE display_status='SOLD_OUT'),
           count(*) FILTER (WHERE display_status IN ('DORMANT','CLOSED'))
      INTO v_total, v_live, v_paused, v_soldout, v_hidden
      FROM public.vendor_feed('61900000-0000-0000-0000-000000000001');

    IF v_total = 4 AND v_live = 2 AND v_paused = 1 AND v_soldout = 1 AND v_hidden = 0 THEN
        RAISE NOTICE '[PASS][2] feed visible set = 2 LIVE + 1 PAUSED + 1 SOLD_OUT; DORMANT/CLOSED/blocked hidden (matches item-1 ruling, not "LIVE only")';
    ELSE
        RAISE EXCEPTION '[FAIL][2] total=% live=% paused=% soldout=% hidden=% (want 4,2,1,1,0)',
            v_total, v_live, v_paused, v_soldout, v_hidden;
    END IF;
END $$;

-- =========================================================================
-- [3] Category (item 3a) + imported menu items come through for team_live.
-- =========================================================================
DO $$
DECLARE v_cat TEXT; v_total INT; v_len INT; v_trunc BOOLEAN; v_label TEXT;
BEGIN
    SELECT category_name, team_label, menu_item_total, jsonb_array_length(menu_items), menu_truncated
      INTO v_cat, v_label, v_total, v_len, v_trunc
      FROM public.vendor_feed('61900000-0000-0000-0000-000000000001')
     WHERE vendor_team_id = current_setting('s019.team_live')::uuid;

    IF v_cat = 'Food S019' AND v_label = 'Alpha Live Crew'
       AND v_total = 3 AND v_len = 3 AND v_trunc = false THEN
        RAISE NOTICE '[PASS][3] team_live row carries category=Food S019, team label, 3 menu items (not truncated)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] cat=% label=% total=% len=% trunc=% (want Food S019, Alpha Live Crew, 3, 3, false)',
            v_cat, v_label, v_total, v_len, v_trunc;
    END IF;
END $$;

-- =========================================================================
-- [4] Bounds on BOTH axes (RS022-F1): the 60-item snapshot is truncated to the
--     item cap; p_limit caps the vendor-row count.
-- =========================================================================
DO $$
DECLARE v_total INT; v_len INT; v_trunc BOOLEAN; v_rows INT;
BEGIN
    -- item-axis: team_big has 60 items; default cap 50.
    SELECT menu_item_total, jsonb_array_length(menu_items), menu_truncated
      INTO v_total, v_len, v_trunc
      FROM public.vendor_feed('61900000-0000-0000-0000-000000000001')
     WHERE vendor_team_id = current_setting('s019.team_big')::uuid;

    -- row-axis: 4 vendors are visible; ask for 1.
    SELECT count(*) INTO v_rows
      FROM public.vendor_feed('61900000-0000-0000-0000-000000000001', 1);

    IF v_total = 60 AND v_len = 50 AND v_trunc = true AND v_rows = 1 THEN
        RAISE NOTICE '[PASS][4] feed bounds both axes: 60-item snapshot -> 50 returned (total 60, truncated); p_limit=1 -> 1 vendor row';
    ELSE
        RAISE EXCEPTION '[FAIL][4] menu_total=% menu_len=% trunc=% rows_at_limit1=% (want 60,50,true,1)',
            v_total, v_len, v_trunc, v_rows;
    END IF;
END $$;

-- =========================================================================
-- [5] Attendance gate: Vic (ISSUED, not CHECKED_IN) sees ZERO; Ann (CHECKED_IN)
--     sees rows. Proves gate is on CHECKED_IN, not "holds a ticket".
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '019a0000-0000-0000-0000-0000000000a2';  -- Vic
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.vendor_feed('61900000-0000-0000-0000-000000000001');
    IF v_rows = 0 THEN
        RAISE NOTICE '[PASS][5] non-attendee (ISSUED, not CHECKED_IN) sees ZERO vendors (attendance gate holds, non-leaky)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] non-attendee saw % vendor rows (want 0 — attendance gate leak)', v_rows;
    END IF;
END $$;

-- =========================================================================
-- [6] anon cannot EXECUTE any of the three RPCs.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.vendor_feed('61900000-0000-0000-0000-000000000001');
    RAISE EXCEPTION '[FAIL][6a] anon EXECUTEd vendor_feed';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6a] anon cannot EXECUTE vendor_feed';
END $$;

DO $$
BEGIN
    PERFORM public.vendor_status_toggle('9e190000-0000-0000-0000-000000000101','PAUSE');
    RAISE EXCEPTION '[FAIL][6b] anon EXECUTEd vendor_status_toggle';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6b] anon cannot EXECUTE vendor_status_toggle';
END $$;

DO $$
BEGIN
    PERFORM public.reactivate_vendor_presence(current_setting('s019.team_gamma')::uuid,
        '61900000-0000-0000-0000-000000000001');
    RAISE EXCEPTION '[FAIL][6c] anon EXECUTEd reactivate_vendor_presence';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6c] anon cannot EXECUTE reactivate_vendor_presence';
END $$;

-- =========================================================================
-- [7] toggle: PAUSE (LIVE->PAUSED) emits exactly one VendorStatusChanged;
--     DONE (->CLOSED) sets closed_at.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0019';  -- Owner Alpha
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_old TEXT; v_new TEXT;
BEGIN
    SELECT old_status, new_status INTO v_old, v_new
      FROM public.vendor_status_toggle('9e190000-0000-0000-0000-000000000101','PAUSE');
    IF v_old <> 'LIVE' OR v_new <> 'PAUSED' THEN
        RAISE EXCEPTION '[FAIL][7] PAUSE returned old=% new=% (want LIVE, PAUSED)', v_old, v_new;
    END IF;
    -- DONE on team_soldout -> CLOSED.
    PERFORM public.vendor_status_toggle('9e190000-0000-0000-0000-000000000104','DONE');
END $$;

RESET ROLE;
DO $$
DECLARE v_status TEXT; v_events INT; v_closed_status TEXT; v_closed_at TIMESTAMPTZ;
BEGIN
    SELECT status INTO v_status FROM public.vendor_presence WHERE id='9e190000-0000-0000-0000-000000000101';
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type='VendorStatusChanged' AND aggregate_id='9e190000-0000-0000-0000-000000000101';
    SELECT status, closed_at INTO v_closed_status, v_closed_at
      FROM public.vendor_presence WHERE id='9e190000-0000-0000-0000-000000000104';

    IF v_status='PAUSED' AND v_events=1 AND v_closed_status='CLOSED' AND v_closed_at IS NOT NULL THEN
        RAISE NOTICE '[PASS][7] toggle: LIVE->PAUSED (exactly 1 VendorStatusChanged); DONE->CLOSED sets closed_at';
    ELSE
        RAISE EXCEPTION '[FAIL][7] paused_status=% events=% closed_status=% closed_at_set=% (want PAUSED,1,CLOSED,true)',
            v_status, v_events, v_closed_status, (v_closed_at IS NOT NULL);
    END IF;
END $$;

-- =========================================================================
-- [8] toggle membership guard: Unrelated X cannot toggle Alpha's presence.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0019';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.vendor_status_toggle('9e190000-0000-0000-0000-000000000103','OPEN');
    RAISE EXCEPTION '[FAIL][8] a non-member toggled another company''s presence';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][8] toggle membership guard holds (insufficient_privilege)';
END $$;

-- =========================================================================
-- [9] toggle refuses a CLOSED (terminal) presence; unknown command rejected.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0019';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    -- team_closed presence is CLOSED (seeded).
    PERFORM public.vendor_status_toggle('9e190000-0000-0000-0000-000000000105','OPEN');
    RAISE EXCEPTION '[FAIL][9a] re-toggled a CLOSED (terminal) presence';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE '[PASS][9a] CLOSED presence cannot be re-toggled (check_violation)';
END $$;

DO $$
BEGIN
    PERFORM public.vendor_status_toggle('9e190000-0000-0000-0000-000000000103','BOGUS');
    RAISE EXCEPTION '[FAIL][9b] unknown toggle command accepted';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE '[PASS][9b] unknown command rejected (check_violation)';
END $$;

-- =========================================================================
-- [10] reactivation vs the lock. Gamma starts locked (direct accrual, S016/S018
--      pattern). Locked -> refused, no presence. Settle -> reactivates + exactly
--      one VendorPresenceActivated, and writes NO ledger row.
-- =========================================================================
-- Lock Gamma.
RESET ROLE;
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES (current_setting('s019.company_gamma')::uuid, 'accrual', 50000);

-- [10a] locked -> refused, no presence created.
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0019';  -- Owner Gamma
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.reactivate_vendor_presence(current_setting('s019.team_gamma')::uuid,
        '61900000-0000-0000-0000-000000000001');
    RAISE EXCEPTION '[FAIL][10a] reactivated a LOCKED vendor';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE '[PASS][10a] reactivation refused while locked (check_violation)';
END $$;

RESET ROLE;
DO $$
DECLARE v_p INT;
BEGIN
    SELECT count(*) INTO v_p FROM public.vendor_presence WHERE credential_id='7c190000-0000-0000-0000-000000000107';
    IF v_p <> 0 THEN RAISE EXCEPTION '[FAIL][10a] a presence was created for the locked reactivation attempt (% rows)', v_p; END IF;
END $$;

-- Settle Gamma (settlement ledger entry flips fee_cleared true — trigger). Record
-- the ledger row count so we can prove reactivate itself writes none.
RESET ROLE;
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES (current_setting('s019.company_gamma')::uuid, 'settlement', 50000);
DO $$
BEGIN
    PERFORM set_config('s019.gamma_ledger_before',
        (SELECT count(*)::text FROM public.commission_debt_ledger
          WHERE vendor_company_id=current_setting('s019.company_gamma')::uuid), true);
END $$;

-- [10b] settled -> reactivates.
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0019';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_pid UUID;
BEGIN
    v_pid := public.reactivate_vendor_presence(current_setting('s019.team_gamma')::uuid,
        '61900000-0000-0000-0000-000000000001');
    PERFORM set_config('s019.gamma_presence', v_pid::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE
    v_status TEXT; v_events INT; v_ledger_after INT; v_ledger_before INT;
BEGIN
    SELECT status INTO v_status FROM public.vendor_presence
     WHERE id = current_setting('s019.gamma_presence')::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type='VendorPresenceActivated'
       AND aggregate_id = current_setting('s019.gamma_presence')::uuid
       AND (payload->>'reactivated')::boolean IS TRUE;
    v_ledger_before := current_setting('s019.gamma_ledger_before')::int;
    SELECT count(*) INTO v_ledger_after FROM public.commission_debt_ledger
     WHERE vendor_company_id = current_setting('s019.company_gamma')::uuid;

    IF v_status='LIVE' AND v_events=1 AND v_ledger_after = v_ledger_before THEN
        RAISE NOTICE '[PASS][10b] settle -> reactivate: presence LIVE, exactly 1 VendorPresenceActivated(reactivated), NO ledger row written (%=%);', v_ledger_after, v_ledger_before;
    ELSE
        RAISE EXCEPTION '[FAIL][10b] status=% events=% ledger_after=% ledger_before=% (want LIVE,1,equal)',
            v_status, v_events, v_ledger_after, v_ledger_before;
    END IF;
END $$;

-- =========================================================================
-- [11] reactivation membership guard: Unrelated X cannot reactivate Gamma.
--      (Use a fresh un-presenced credential is unnecessary — the guard fires
--      before the credential lookup.)
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0019';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.reactivate_vendor_presence(current_setting('s019.team_gamma')::uuid,
        '61900000-0000-0000-0000-000000000001');
    RAISE EXCEPTION '[FAIL][11] a non-member reactivated another company''s listing';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][11] reactivation membership guard holds (insufficient_privilege)';
END $$;

-- =========================================================================
-- [12] Direct-write denial: authenticated INSERT into vendor_presence denied.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0019';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    INSERT INTO public.vendor_presence (vendor_team_id, gathering_id, credential_id, status)
    VALUES (current_setting('s019.team_dormant')::uuid, '61900000-0000-0000-0000-000000000001',
            '7c190000-0000-0000-0000-000000000106', 'LIVE');
    RAISE EXCEPTION '[FAIL][12] authenticated direct INSERT into vendor_presence SUCCEEDED (must be RPC-only)';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][12] vendor_presence direct write denied (RPC-only)';
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S019] all assertions passed — vendor_feed + vendor_status_toggle + reactivation (Route A, Phase 1) verified';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S019 suite complete (transaction rolled back; no test data persisted) ---'
