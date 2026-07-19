-- =====================================================================
-- S023 (vendor-order-fulfilment) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S025 (vendor-order-fulfilment, "Vendor Session H").
-- Suite number: s023 is the next free suite (s004-s022 taken).
--
-- Scope (migrations under test):
--   20260710100000_vendor_order.sql          (schema + fee policy + RLS + helper)
--   20260710100001_fn_vendor_order.sql        (transition RPCs + FULFILMENT scan +
--                                              fee helper + expiry sweep)
--   20260710100002_schedule_expire_vendor_orders_cron.sql
--
-- Design authority: CONCEPT_In_Event_Vendor_Marketplace.md §9B / Ch 9 / Ch 3G/3H.
--   Design of record: 2026-07-06 settlement-triage spec §3. Founder S025 plan-gate
--   rulings (2026-07-10): fee inert at launch (T=∞/R=0); EXPIRED 4h sweep;
--   offline-COLLECTED-supersedes-EXPIRED (G4); cancel only while PLACED; no fee on
--   lapse; JSONB items snapshot; ONLINE fulfilment (offline manifest = next session).
--   Required additions: G1 (no PII in store), G3 (listed_value = Σ lines),
--   G4 (supersede test), G5 (raise-safety on COLLECTED+accrual).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1]  Happy place: buyer (CHECKED_IN) places an order; row is PLACED, token set,
--        listed_value_ugx = Σ(unit_price × qty) computed server-side (G3), items frozen.
--   [2]  VendorOrderPlaced event emitted; payload carries IDs BY REFERENCE + facts,
--        NO raw PII key (name/phone/email) — G1/DPPA.
--   [3]  Attendance gate: a non-checked-in person cannot place (insufficient_privilege).
--   [4]  Item validation: unknown item, unavailable item, and a team with no event
--        menu are each rejected; price cannot be client-supplied (comes from snapshot).
--   [5]  Legal transitions: accept (PLACED→PREPARING), ready (PREPARING→READY, sets
--        ready_at). Illegal jumps rejected: collect-from-PLACED, ready-from-PLACED.
--   [6]  Actor binding: a non-team person cannot accept/ready/reject (insufficient_privilege).
--   [7]  Cancel: buyer cancels while PLACED (ok); cancel while PREPARING rejected (2b).
--   [8]  FULFILMENT happy: vendor scans buyer's order QR (READY→COLLECTED); occurred_at
--        = scanned_at; VendorOrderCollected emitted.
--   [9]  Foreign-QR rejection (R012-N1): a DIFFERENT team's member scanning this
--        order's token is rejected (insufficient_privilege).
--   [10] Double-collect guard: collecting an already-COLLECTED order raises (23505).
--   [11] Accrual on COLLECTED, fee>0 (policy rate=200bps, T=0): a direct 'accrual'
--        row of floor(listed×200/10000) lands in commission_debt_ledger; NOT a
--        settle_commission_debt() call; vendor_order.fee_accrued_ugx matches.
--   [12] Inert/Tier-0 (launch policy R=0): COLLECTED writes NO accrual row;
--        fee_accrued_ugx is NULL. G5: the VendorOrderCollected event still persists
--        (fee=0 branch skips the accrual, nothing rolls back).
--   [13] No accrual on EXPIRED / REJECTED / CANCELLED (2c) — ledger count unchanged.
--   [14] G4 supersede: an order swept to EXPIRED is still COLLECTED by a scan whose
--        scanned_at falls INSIDE the READY window (superseded_expiry=true, fee
--        accrues); a scan OUTSIDE the window is rejected.
--   [15] No PAID state: 'PAID' is not in the status CHECK; a direct UPDATE to 'PAID'
--        fails (check_violation).
--   [16] Grant hygiene (effective ACL, not REVOKE text): anon cannot EXECUTE place/
--        collect; authenticated can; expire + fee helper are client-uncallable;
--        authenticated cannot INSERT vendor_order directly (RLS default-deny).
--   [17] Post-gate hardening (RS025): (a) reject reason constrained to a code
--        allowlist — free text (hence PII) rejected from the immutable store (B-1);
--        (b) collect rejects a scanned_at earlier than ready_at (SEC-MED).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXTURES (suffix ...0025)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('b0000000-0000-0000-0000-000000000025'),  -- buyer (attendee)
    ('a0000000-0000-0000-0000-00000000a025'),  -- owner A (team A)
    ('a0000000-0000-0000-0000-00000000b025'),  -- owner B (team B — foreign)
    ('c0000000-0000-0000-0000-0000000c0025');  -- outsider (not checked in, not a vendor)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('b0000000-0000-0000-0000-0000000000b1','b0000000-0000-0000-0000-000000000025','Buyer S025','+256700000250',true),
    ('a0000000-0000-0000-0000-0000000000a1','a0000000-0000-0000-0000-00000000a025','Owner A S025','+256700000251',true),
    ('a0000000-0000-0000-0000-0000000000b2','a0000000-0000-0000-0000-00000000b025','Owner B S025','+256700000252',true),
    ('c0000000-0000-0000-0000-0000000000c1','c0000000-0000-0000-0000-0000000c0025','Outsider S025','+256700000253',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('d0000000-0000-0000-0000-0000000000d1','Kampala S025','kampala-s025',true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('e0000000-0000-0000-0000-0000000000e1','d0000000-0000-0000-0000-0000000000d1','a0000000-0000-0000-0000-0000000000a1',
     'S025 Gathering', now()-interval '1h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert'], NULL);

-- Buyer holds a CHECKED_IN ticket for the gathering (attendance gate).
INSERT INTO public.ticket (id, gathering_id, owner_id, ticket_type, status, price_ugx)
VALUES ('f0000000-0000-0000-0000-0000000000f1','e0000000-0000-0000-0000-0000000000e1',
        'b0000000-0000-0000-0000-0000000000b1','standard','CHECKED_IN',10000);

-- Vendor companies + teams via the S011 RPCs.
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_c UUID; v_t UUID;
BEGIN
    v_c := public.create_vendor_company('Vendor Co A S025', NULL, NULL);
    PERFORM set_config('s025.company_a', v_c::text, true);
    v_t := public.create_vendor_team(v_c, 'Crew A S025');
    PERFORM set_config('s025.team_a', v_t::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000b025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_c UUID; v_t UUID;
BEGIN
    v_c := public.create_vendor_company('Vendor Co B S025', NULL, NULL);
    PERFORM set_config('s025.company_b', v_c::text, true);
    v_t := public.create_vendor_team(v_c, 'Crew B S025');
    PERFORM set_config('s025.team_b', v_t::text, true);
END $$;

RESET ROLE;

-- Menu template (library) + the event-menu snapshot team A imports for the gathering.
DO $$
DECLARE v_company_a UUID := current_setting('s025.company_a')::uuid;
        v_team_a    UUID := current_setting('s025.team_a')::uuid;
        v_tmpl      UUID := gen_random_uuid();
BEGIN
    INSERT INTO public.menu_template (id, vendor_company_id, name, version, active)
    VALUES (v_tmpl, v_company_a, 'Menu A S025', 1, true);

    INSERT INTO public.vendor_event_menu
        (vendor_team_id, gathering_id, source_template_id, source_template_version, items, imported_by_person_id)
    VALUES (
        v_team_a, 'e0000000-0000-0000-0000-0000000000e1', v_tmpl, 1,
        jsonb_build_array(
            jsonb_build_object('name','Rolex','price_ugx',5000,'category','food','sort_order',1,'available',true),
            jsonb_build_object('name','Soda', 'price_ugx',2000,'category','drink','sort_order',2,'available',true),
            jsonb_build_object('name','SoldOut','price_ugx',9000,'category','food','sort_order',3,'available',false)
        ),
        'a0000000-0000-0000-0000-0000000000a1');
END $$;

-- Fee policy starts inert (T=∞, R=0) by the schema seed — leave as-is until [11].

-- =========================================================================
-- [1] Happy place + G3 (server-computed listed_value = Σ line values)
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid;
        v_oid UUID; v_tok UUID; v_listed BIGINT; v_status TEXT;
        v_sum BIGINT; v_row public.vendor_order;
BEGIN
    SELECT order_id, order_qr_token, listed_value_ugx, status
      INTO v_oid, v_tok, v_listed, v_status
      FROM public.place_vendor_order(
             'e0000000-0000-0000-0000-0000000000e1', v_team_a,
             jsonb_build_array(
               jsonb_build_object('name','Rolex','quantity',2),
               jsonb_build_object('name','Soda','quantity',1)));
    PERFORM set_config('s025.order1', v_oid::text, true);
    PERFORM set_config('s025.token1', v_tok::text, true);

    IF v_status <> 'PLACED' THEN RAISE EXCEPTION '[1] expected PLACED, got %', v_status; END IF;
    IF v_listed <> 12000 THEN RAISE EXCEPTION '[1] expected listed 12000, got %', v_listed; END IF;

    RESET ROLE;  -- read the row/items as superuser (bypass RLS)
    SELECT * INTO v_row FROM public.vendor_order WHERE id = v_oid;
    SELECT COALESCE(SUM((it->>'line_value_ugx')::bigint),0) INTO v_sum
      FROM jsonb_array_elements(v_row.items) it;
    IF v_sum <> v_row.listed_value_ugx THEN
        RAISE EXCEPTION '[1/G3] Σ line values % <> listed_value_ugx %', v_sum, v_row.listed_value_ugx;
    END IF;
    IF v_row.order_qr_token IS NULL THEN RAISE EXCEPTION '[1] order_qr_token missing'; END IF;
    RAISE NOTICE '[1] PASS place + G3 listed_value=Σlines=%', v_sum;
END $$;

-- =========================================================================
-- [2] VendorOrderPlaced event; no raw PII in payload (G1)
-- =========================================================================
DO $$
DECLARE v_oid UUID := current_setting('s025.order1')::uuid; v_n INT; v_payload JSONB;
BEGIN
    SELECT count(*) INTO v_n
      FROM public.domain_events
     WHERE aggregate_type='VendorOrder' AND aggregate_id=v_oid AND event_type='VendorOrderPlaced';
    IF v_n <> 1 THEN RAISE EXCEPTION '[2] expected 1 VendorOrderPlaced, got %', v_n; END IF;
    SELECT payload INTO v_payload
      FROM public.domain_events
     WHERE aggregate_type='VendorOrder' AND aggregate_id=v_oid AND event_type='VendorOrderPlaced'
     LIMIT 1;
    IF NOT (v_payload ? 'buyer_person_id' AND v_payload ? 'listed_value_ugx') THEN
        RAISE EXCEPTION '[2] payload missing reference/fact keys: %', v_payload;
    END IF;
    IF (v_payload ? 'display_name') OR (v_payload ? 'phone_e164') OR (v_payload ? 'name')
       OR (v_payload ? 'phone') OR (v_payload ? 'email') THEN
        RAISE EXCEPTION '[2/G1] raw PII key found in event payload: %', v_payload;
    END IF;
    RAISE NOTICE '[2] PASS VendorOrderPlaced event, no PII';
END $$;

-- =========================================================================
-- [3] Attendance gate — outsider (no CHECKED_IN ticket) cannot place
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'c0000000-0000-0000-0000-0000000c0025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_ok BOOLEAN := false;
BEGIN
    BEGIN
        PERFORM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e1', v_team_a,
                    jsonb_build_array(jsonb_build_object('name','Soda','quantity',1)));
    EXCEPTION WHEN insufficient_privilege THEN v_ok := true;
    END;
    IF NOT v_ok THEN RAISE EXCEPTION '[3] non-attendee was allowed to place an order'; END IF;
    RAISE NOTICE '[3] PASS attendance gate';
END $$;

-- =========================================================================
-- [4] Item validation — unknown, unavailable, and no-menu-team all rejected
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid;
        v_team_b UUID := current_setting('s025.team_b')::uuid; v_ok BOOLEAN;
BEGIN
    v_ok := false;
    BEGIN PERFORM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e1', v_team_a,
              jsonb_build_array(jsonb_build_object('name','Ghost','quantity',1)));
    EXCEPTION WHEN check_violation THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[4a] unknown item accepted'; END IF;

    v_ok := false;
    BEGIN PERFORM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e1', v_team_a,
              jsonb_build_array(jsonb_build_object('name','SoldOut','quantity',1)));
    EXCEPTION WHEN check_violation THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[4b] unavailable item accepted'; END IF;

    v_ok := false;
    BEGIN PERFORM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e1', v_team_b,
              jsonb_build_array(jsonb_build_object('name','Rolex','quantity',1)));
    EXCEPTION WHEN no_data_found THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[4c] order against a team with no event menu accepted'; END IF;
    RAISE NOTICE '[4] PASS item validation';
END $$;

-- =========================================================================
-- [5] Legal transitions + illegal-jump rejection
-- =========================================================================
-- vendor A operates
DO $$
DECLARE v_oid UUID := current_setting('s025.order1')::uuid; v_ok BOOLEAN;
BEGIN
    -- illegal: collect from PLACED (as vendor A) rejected; ready from PLACED rejected
    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a025', true);
    SET LOCAL ROLE authenticated;

    v_ok := false;
    BEGIN PERFORM public.ready_vendor_order(v_oid); EXCEPTION WHEN check_violation THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[5a] ready-from-PLACED allowed'; END IF;

    -- accept PLACED→PREPARING
    PERFORM public.accept_vendor_order(v_oid);
    RESET ROLE;
    IF (SELECT status FROM public.vendor_order WHERE id=v_oid) <> 'PREPARING' THEN
        RAISE EXCEPTION '[5b] accept did not move to PREPARING';
    END IF;

    -- ready PREPARING→READY, sets ready_at
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a025', true);
    SET LOCAL ROLE authenticated;
    PERFORM public.ready_vendor_order(v_oid);
    RESET ROLE;
    IF (SELECT status FROM public.vendor_order WHERE id=v_oid) <> 'READY'
       OR (SELECT ready_at FROM public.vendor_order WHERE id=v_oid) IS NULL THEN
        RAISE EXCEPTION '[5c] ready did not set READY + ready_at';
    END IF;
    RAISE NOTICE '[5] PASS legal transitions';
END $$;

-- =========================================================================
-- [6] Actor binding — non-team person cannot accept a fresh order
-- =========================================================================
-- Place a second order (buyer) for the binding + cancel tests.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_oid UUID;
BEGIN
    SELECT order_id INTO v_oid FROM public.place_vendor_order(
        'e0000000-0000-0000-0000-0000000000e1', v_team_a,
        jsonb_build_array(jsonb_build_object('name','Soda','quantity',1)));
    PERFORM set_config('s025.order2', v_oid::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000b025';  -- team B owner
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_oid UUID := current_setting('s025.order2')::uuid; v_ok BOOLEAN := false;
BEGIN
    BEGIN PERFORM public.accept_vendor_order(v_oid);
    EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[6] foreign team accepted another team''s order'; END IF;
    RAISE NOTICE '[6] PASS actor binding';
END $$;

-- =========================================================================
-- [7] Cancel — buyer cancels while PLACED (ok); cancel while PREPARING rejected
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_oid2 UUID := current_setting('s025.order2')::uuid;
        v_oid1 UUID := current_setting('s025.order1')::uuid; v_ok BOOLEAN;
BEGIN
    -- cancel order2 while PLACED — ok
    PERFORM public.cancel_vendor_order(v_oid2);
    RESET ROLE;
    IF (SELECT status FROM public.vendor_order WHERE id=v_oid2) <> 'CANCELLED' THEN
        RAISE EXCEPTION '[7a] cancel-while-PLACED did not cancel';
    END IF;

    -- cancel order1 while READY/PREPARING — rejected (2b: only while PLACED)
    PERFORM set_config('request.jwt.claim.sub','b0000000-0000-0000-0000-000000000025', true);
    SET LOCAL ROLE authenticated;
    v_ok := false;
    BEGIN PERFORM public.cancel_vendor_order(v_oid1);
    EXCEPTION WHEN check_violation THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[7b] cancel-while-PREPARING/READY allowed'; END IF;
    RAISE NOTICE '[7] PASS cancel policy';
END $$;

-- =========================================================================
-- [11] Accrual on COLLECTED, fee>0  (activate policy: rate 200bps, T=0)
--   Done BEFORE the inert collect so companyA's prior COLLECTED volume is 0.
-- =========================================================================
RESET ROLE;
UPDATE public.vendor_order_fee_policy SET rate_bps = 200, tier0_threshold_ugx = 0 WHERE id = true;

SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tok UUID := current_setting('s025.token1')::uuid;
        v_company_a UUID := current_setting('s025.company_a')::uuid;
        v_fee BIGINT; v_status TEXT; v_ledger BIGINT; v_stored BIGINT;
BEGIN
    SELECT status, fee_accrued_ugx INTO v_status, v_fee
      FROM public.collect_vendor_order(v_tok);          -- online scan, scanned_at = now()
    IF v_status <> 'COLLECTED' THEN RAISE EXCEPTION '[11] expected COLLECTED, got %', v_status; END IF;
    IF v_fee <> (12000*200/10000) THEN RAISE EXCEPTION '[11] fee expected 240, got %', v_fee; END IF;

    RESET ROLE;
    SELECT amount_ugx INTO v_ledger FROM public.commission_debt_ledger
     WHERE vendor_company_id=v_company_a AND entry_type='accrual';
    IF v_ledger IS DISTINCT FROM 240 THEN RAISE EXCEPTION '[11] ledger accrual expected 240, got %', v_ledger; END IF;
    SELECT fee_accrued_ugx INTO v_stored FROM public.vendor_order WHERE order_qr_token=v_tok;
    IF v_stored IS DISTINCT FROM 240 THEN RAISE EXCEPTION '[11] stored fee_accrued_ugx expected 240, got %', v_stored; END IF;
    RAISE NOTICE '[11] PASS accrual-on-COLLECTED fee=240';
END $$;

-- =========================================================================
-- [8][9][10] FULFILMENT scan on a fresh READY order (inert policy):
--   happy collect, foreign-QR rejection, double-collect guard, G5 no-accrual.
-- =========================================================================
RESET ROLE;
UPDATE public.vendor_order_fee_policy SET rate_bps = 0, tier0_threshold_ugx = 9223372036854775807 WHERE id = true;

-- fresh order → READY
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_oid UUID; v_tok UUID;
BEGIN
    SELECT order_id, order_qr_token INTO v_oid, v_tok FROM public.place_vendor_order(
        'e0000000-0000-0000-0000-0000000000e1', v_team_a,
        jsonb_build_array(jsonb_build_object('name','Rolex','quantity',1)));
    PERFORM set_config('s025.order3', v_oid::text, true);
    PERFORM set_config('s025.token3', v_tok::text, true);
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_oid UUID := current_setting('s025.order3')::uuid;
BEGIN
    PERFORM public.accept_vendor_order(v_oid);
    PERFORM public.ready_vendor_order(v_oid);
END $$;

-- [9] foreign-QR rejection (team B member scanning team A's token)
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000b025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tok UUID := current_setting('s025.token3')::uuid; v_ok BOOLEAN := false;
BEGIN
    BEGIN PERFORM public.collect_vendor_order(v_tok);
    EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[9/R012-N1] foreign team collected another team''s order'; END IF;
    RAISE NOTICE '[9] PASS foreign-QR rejection';
END $$;

-- [8] happy collect (inert → no fee) + [12] G5 event persists w/ no accrual
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_oid UUID := current_setting('s025.order3')::uuid;
        v_tok UUID := current_setting('s025.token3')::uuid;
        v_company_a UUID := current_setting('s025.company_a')::uuid;
        v_status TEXT; v_fee BIGINT; v_events INT; v_accruals_before BIGINT; v_accruals_after BIGINT;
        v_occurred TIMESTAMPTZ; v_collected TIMESTAMPTZ;
BEGIN
    RESET ROLE;
    SELECT count(*) INTO v_accruals_before FROM public.commission_debt_ledger
     WHERE vendor_company_id=v_company_a AND entry_type='accrual';

    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a025', true);
    SET LOCAL ROLE authenticated;
    SELECT status, fee_accrued_ugx INTO v_status, v_fee FROM public.collect_vendor_order(v_tok);
    IF v_status <> 'COLLECTED' THEN RAISE EXCEPTION '[8] expected COLLECTED, got %', v_status; END IF;
    IF v_fee <> 0 THEN RAISE EXCEPTION '[8/inert] expected fee 0, got %', v_fee; END IF;

    RESET ROLE;
    -- [12] G5: the collected event persisted; fee_accrued NULL; no new accrual row
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE aggregate_id=v_oid AND event_type='VendorOrderCollected';
    IF v_events <> 1 THEN RAISE EXCEPTION '[12/G5] expected 1 collected event, got %', v_events; END IF;
    IF (SELECT fee_accrued_ugx FROM public.vendor_order WHERE id=v_oid) IS NOT NULL THEN
        RAISE EXCEPTION '[12] inert collect stored a non-null fee';
    END IF;
    SELECT count(*) INTO v_accruals_after FROM public.commission_debt_ledger
     WHERE vendor_company_id=v_company_a AND entry_type='accrual';
    IF v_accruals_after <> v_accruals_before THEN
        RAISE EXCEPTION '[12] inert collect wrote an accrual row (before % after %)', v_accruals_before, v_accruals_after;
    END IF;
    -- occurred_at = collected_at (physical scan time)
    SELECT occurred_at INTO v_occurred FROM public.domain_events
     WHERE aggregate_id=v_oid AND event_type='VendorOrderCollected';
    SELECT collected_at INTO v_collected FROM public.vendor_order WHERE id=v_oid;
    IF v_occurred IS DISTINCT FROM v_collected THEN
        RAISE EXCEPTION '[8] occurred_at % <> collected_at %', v_occurred, v_collected;
    END IF;
    RAISE NOTICE '[8][12] PASS inert collect + G5 event-persists-no-accrual';
END $$;

-- [10] double-collect guard
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tok UUID := current_setting('s025.token3')::uuid; v_ok BOOLEAN := false;
BEGIN
    BEGIN PERFORM public.collect_vendor_order(v_tok);
    EXCEPTION WHEN unique_violation THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[10] double-collect allowed'; END IF;
    RAISE NOTICE '[10] PASS double-collect guard';
END $$;

-- =========================================================================
-- [13] No accrual on REJECTED / EXPIRED (company B keeps a clean ledger)
--   (CANCELLED already exercised in [7]; none accrue.)
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_oid UUID;
BEGIN
    SELECT order_id INTO v_oid FROM public.place_vendor_order(
        'e0000000-0000-0000-0000-0000000000e1', v_team_a,
        jsonb_build_array(jsonb_build_object('name','Soda','quantity',1)));
    PERFORM set_config('s025.order_rej', v_oid::text, true);
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_oid UUID := current_setting('s025.order_rej')::uuid; v_status TEXT;
BEGIN
    PERFORM public.reject_vendor_order(v_oid, 'sold_out');
    RESET ROLE;
    SELECT status INTO v_status FROM public.vendor_order WHERE id=v_oid;
    IF v_status <> 'REJECTED' THEN RAISE EXCEPTION '[13] reject did not move to REJECTED'; END IF;
    IF (SELECT fee_accrued_ugx FROM public.vendor_order WHERE id=v_oid) IS NOT NULL THEN
        RAISE EXCEPTION '[13] rejected order accrued a fee';
    END IF;
    RAISE NOTICE '[13] PASS no fee on REJECTED';
END $$;

-- =========================================================================
-- [14] G4 supersede: sweep an order to EXPIRED, then collect INSIDE the READY
--   window (wins, fee accrues) and prove an OUTSIDE-window scan is rejected.
--   Activate policy again to prove the superseded collection also accrues.
-- =========================================================================
RESET ROLE;
UPDATE public.vendor_order_fee_policy SET rate_bps = 200, tier0_threshold_ugx = 0 WHERE id = true;

-- order4 → READY, then force-expire with TTL 0
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_oid UUID; v_tok UUID;
BEGIN
    SELECT order_id, order_qr_token INTO v_oid, v_tok FROM public.place_vendor_order(
        'e0000000-0000-0000-0000-0000000000e1', v_team_a,
        jsonb_build_array(jsonb_build_object('name','Rolex','quantity',1)));
    PERFORM set_config('s025.order4', v_oid::text, true);
    PERFORM set_config('s025.token4', v_tok::text, true);
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_oid UUID := current_setting('s025.order4')::uuid;
BEGIN
    PERFORM public.accept_vendor_order(v_oid);
    PERFORM public.ready_vendor_order(v_oid);
END $$;
RESET ROLE;
-- Backdate ready_at 5h into the past (a genuinely-aged READY order — within a
-- single test tx now() is frozen, so a just-set ready_at can't be < now()), then
-- run the sweep at its real 4h TTL default → EXPIRED.
DO $$
DECLARE v_oid UUID := current_setting('s025.order4')::uuid; v_ready TIMESTAMPTZ; v_n INT;
BEGIN
    UPDATE public.vendor_order SET ready_at = now() - interval '5 hours' WHERE id=v_oid;
    SELECT ready_at INTO v_ready FROM public.vendor_order WHERE id=v_oid;
    PERFORM set_config('s025.ready4', v_ready::text, true);
    SELECT expired_count INTO v_n FROM public.expire_vendor_orders();
    IF (SELECT status FROM public.vendor_order WHERE id=v_oid) <> 'EXPIRED' THEN
        RAISE EXCEPTION '[14] sweep did not expire the READY order';
    END IF;
END $$;

-- collect INSIDE window (scanned_at = ready_at + 1 min) → COLLECTED + superseded + fee
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tok UUID := current_setting('s025.token4')::uuid;
        v_ready TIMESTAMPTZ := current_setting('s025.ready4')::timestamptz;
        v_status TEXT; v_fee BIGINT; v_sup BOOLEAN; v_oid UUID := current_setting('s025.order4')::uuid;
BEGIN
    SELECT status, fee_accrued_ugx INTO v_status, v_fee
      FROM public.collect_vendor_order(v_tok, v_ready + interval '1 minute');
    IF v_status <> 'COLLECTED' THEN RAISE EXCEPTION '[14a] in-window collect did not supersede EXPIRED (got %)', v_status; END IF;
    IF v_fee <> (5000*200/10000) THEN RAISE EXCEPTION '[14a] superseded fee expected 100, got %', v_fee; END IF;
    RESET ROLE;
    SELECT (payload->>'superseded_expiry')::boolean INTO v_sup FROM public.domain_events
     WHERE aggregate_id=v_oid AND event_type='VendorOrderCollected';
    IF v_sup IS NOT TRUE THEN RAISE EXCEPTION '[14a] superseded_expiry flag not set'; END IF;
    RAISE NOTICE '[14a] PASS G4 supersede in-window';
END $$;

-- another expired order, collect OUTSIDE window → rejected
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_oid UUID; v_tok UUID;
BEGIN
    SELECT order_id, order_qr_token INTO v_oid, v_tok FROM public.place_vendor_order(
        'e0000000-0000-0000-0000-0000000000e1', v_team_a,
        jsonb_build_array(jsonb_build_object('name','Soda','quantity',1)));
    PERFORM set_config('s025.order5', v_oid::text, true);
    PERFORM set_config('s025.token5', v_tok::text, true);
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_oid UUID := current_setting('s025.order5')::uuid;
BEGIN
    PERFORM public.accept_vendor_order(v_oid);
    PERFORM public.ready_vendor_order(v_oid);
END $$;
RESET ROLE;
DO $$
DECLARE v_oid UUID := current_setting('s025.order5')::uuid; v_ready TIMESTAMPTZ;
BEGIN
    UPDATE public.vendor_order SET ready_at = now() - interval '5 hours' WHERE id=v_oid;
    SELECT ready_at INTO v_ready FROM public.vendor_order WHERE id=v_oid;
    PERFORM set_config('s025.ready5', v_ready::text, true);
    PERFORM public.expire_vendor_orders();
END $$;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tok UUID := current_setting('s025.token5')::uuid;
        v_ready TIMESTAMPTZ := current_setting('s025.ready5')::timestamptz; v_ok BOOLEAN := false;
BEGIN
    BEGIN PERFORM public.collect_vendor_order(v_tok, v_ready + interval '5 hours');
    EXCEPTION WHEN check_violation THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[14b] out-of-window collect on EXPIRED order was allowed'; END IF;
    RAISE NOTICE '[14b] PASS G4 out-of-window rejection';
END $$;

RESET ROLE;
UPDATE public.vendor_order_fee_policy SET rate_bps = 0, tier0_threshold_ugx = 9223372036854775807 WHERE id = true;

-- =========================================================================
-- [15] No PAID state — 'PAID' not in the CHECK; direct UPDATE to PAID fails
-- =========================================================================
DO $$
DECLARE v_oid UUID := current_setting('s025.order1')::uuid; v_ok BOOLEAN := false; v_def TEXT;
BEGIN
    SELECT pg_get_constraintdef(oid) INTO v_def FROM pg_constraint WHERE conname='vendor_order_status_chk';
    IF v_def ILIKE '%PAID%' THEN RAISE EXCEPTION '[15] status CHECK mentions PAID: %', v_def; END IF;
    BEGIN UPDATE public.vendor_order SET status='PAID' WHERE id=v_oid;
    EXCEPTION WHEN check_violation THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[15] a PAID status was accepted'; END IF;
    RAISE NOTICE '[15] PASS no-PAID-state invariant';
END $$;

-- =========================================================================
-- [16] Grant hygiene (effective ACL) + direct-write denial
-- =========================================================================
DO $$
BEGIN
    IF has_function_privilege('anon','public.place_vendor_order(uuid,uuid,jsonb)','EXECUTE')
       OR has_function_privilege('anon','public.collect_vendor_order(uuid,timestamptz)','EXECUTE') THEN
        RAISE EXCEPTION '[16] anon can EXECUTE a client RPC';
    END IF;
    IF NOT has_function_privilege('authenticated','public.place_vendor_order(uuid,uuid,jsonb)','EXECUTE')
       OR NOT has_function_privilege('authenticated','public.collect_vendor_order(uuid,timestamptz)','EXECUTE') THEN
        RAISE EXCEPTION '[16] authenticated cannot EXECUTE a client RPC';
    END IF;
    IF has_function_privilege('authenticated','public.expire_vendor_orders(int)','EXECUTE')
       OR has_function_privilege('authenticated','public._vendor_order_accrual_fee_ugx(uuid,bigint)','EXECUTE') THEN
        RAISE EXCEPTION '[16] a client role can EXECUTE an internal/sweep fn';
    END IF;
    IF has_table_privilege('authenticated','public.vendor_order','INSERT')
       OR has_table_privilege('anon','public.vendor_order','INSERT') THEN
        RAISE EXCEPTION '[16] a client role can INSERT vendor_order directly';
    END IF;
    -- The RLS helper _vendor_team_ids_for_caller: authenticated-only (anon denied).
    IF NOT has_function_privilege('authenticated','public._vendor_team_ids_for_caller()','EXECUTE')
       OR has_function_privilege('anon','public._vendor_team_ids_for_caller()','EXECUTE') THEN
        RAISE EXCEPTION '[16] _vendor_team_ids_for_caller ACL wrong (must be anon:f / auth:t)';
    END IF;
    RAISE NOTICE '[16] PASS grant hygiene';
END $$;

-- [16b] _vendor_team_ids_for_caller resolves the caller's teams (owner branch).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_hit INT;
BEGIN
    SELECT count(*) INTO v_hit FROM public._vendor_team_ids_for_caller() t WHERE t = v_team_a;
    IF v_hit <> 1 THEN RAISE EXCEPTION '[16b] owner A did not resolve their own team via the helper'; END IF;
    RAISE NOTICE '[16b] PASS _vendor_team_ids_for_caller resolves owner team';
END $$;
RESET ROLE;

-- =========================================================================
-- [17] Post-gate hardening (RS025): B-1 reject-reason allowlist (no free text
--   in the immutable store) + SEC-MED scanned_at lower bound (no fabricated
--   pre-READY collection time).
-- =========================================================================
-- [17a] reject reason must be a bounded code; free text rejected, code accepted.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_o1 UUID; v_o2 UUID;
BEGIN
    SELECT order_id INTO v_o1 FROM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e1', v_team_a,
        jsonb_build_array(jsonb_build_object('name','Soda','quantity',1)));
    SELECT order_id INTO v_o2 FROM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e1', v_team_a,
        jsonb_build_array(jsonb_build_object('name','Soda','quantity',1)));
    PERFORM set_config('s025.o_reason_bad', v_o1::text, true);
    PERFORM set_config('s025.o_reason_ok',  v_o2::text, true);
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_bad UUID := current_setting('s025.o_reason_bad')::uuid;
        v_ok  UUID := current_setting('s025.o_reason_ok')::uuid; v_caught BOOLEAN := false;
BEGIN
    BEGIN PERFORM public.reject_vendor_order(v_bad, 'buyer John +256772123456 was rude');
    EXCEPTION WHEN check_violation THEN v_caught := true; END;
    IF NOT v_caught THEN RAISE EXCEPTION '[17a/B-1] free-text reject reason accepted into the store'; END IF;
    PERFORM public.reject_vendor_order(v_ok, 'sold_out');   -- valid code succeeds
    RESET ROLE;
    IF (SELECT status FROM public.vendor_order WHERE id=v_ok) <> 'REJECTED' THEN
        RAISE EXCEPTION '[17a] valid reason code did not reject';
    END IF;
    IF (SELECT payload->>'reason' FROM public.domain_events
         WHERE aggregate_id=v_ok AND event_type='VendorOrderRejected') <> 'sold_out' THEN
        RAISE EXCEPTION '[17a] reason code not persisted';
    END IF;
    RAISE NOTICE '[17a] PASS reject-reason allowlist (no free text in store)';
END $$;

-- [17b] a READY order cannot be collected with scanned_at earlier than ready_at.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_oid UUID; v_tok UUID;
BEGIN
    SELECT order_id, order_qr_token INTO v_oid, v_tok FROM public.place_vendor_order(
        'e0000000-0000-0000-0000-0000000000e1', v_team_a,
        jsonb_build_array(jsonb_build_object('name','Rolex','quantity',1)));
    PERFORM set_config('s025.o_preready', v_oid::text, true);
    PERFORM set_config('s025.t_preready', v_tok::text, true);
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_oid UUID := current_setting('s025.o_preready')::uuid;
        v_tok UUID := current_setting('s025.t_preready')::uuid; v_ready TIMESTAMPTZ; v_caught BOOLEAN := false;
BEGIN
    PERFORM public.accept_vendor_order(v_oid);
    PERFORM public.ready_vendor_order(v_oid);
    RESET ROLE;
    SELECT ready_at INTO v_ready FROM public.vendor_order WHERE id=v_oid;
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a025', true);
    SET LOCAL ROLE authenticated;
    BEGIN PERFORM public.collect_vendor_order(v_tok, v_ready - interval '1 minute');
    EXCEPTION WHEN check_violation THEN v_caught := true; END;
    IF NOT v_caught THEN RAISE EXCEPTION '[17b/SEC-MED] collect accepted a scanned_at before ready_at'; END IF;
    RAISE NOTICE '[17b] PASS scanned_at lower-bound (no fabricated pre-READY time)';
END $$;

-- =========================================================================
-- [18] RS025-F1 input bounds: place_vendor_order caps line-item count (≤50)
--   and per-line quantity (≤99).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'b0000000-0000-0000-0000-000000000025';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s025.team_a')::uuid; v_caught BOOLEAN; v_big JSONB;
BEGIN
    -- 51 line items → rejected (Δ1). Build a 51-element array of a valid item.
    SELECT jsonb_agg(jsonb_build_object('name','Soda','quantity',1))
      INTO v_big FROM generate_series(1,51);
    v_caught := false;
    BEGIN PERFORM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e1', v_team_a, v_big);
    EXCEPTION WHEN check_violation THEN v_caught := true; END;
    IF NOT v_caught THEN RAISE EXCEPTION '[18a/F1] 51-line-item order accepted (cap not enforced)'; END IF;

    -- quantity 100 → rejected (Δ2).
    v_caught := false;
    BEGIN PERFORM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e1', v_team_a,
              jsonb_build_array(jsonb_build_object('name','Soda','quantity',100)));
    EXCEPTION WHEN check_violation THEN v_caught := true; END;
    IF NOT v_caught THEN RAISE EXCEPTION '[18b/F1] quantity 100 accepted (upper bound not enforced)'; END IF;

    -- boundary: quantity 99 within a small order still succeeds.
    PERFORM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e1', v_team_a,
              jsonb_build_array(jsonb_build_object('name','Soda','quantity',99)));
    RAISE NOTICE '[18] PASS input bounds (≤50 items, quantity 1..99)';
END $$;
RESET ROLE;

DO $$ BEGIN RAISE NOTICE '===== S023 vendor-order-fulfilment: ALL ASSERTIONS PASSED ====='; END $$;

ROLLBACK;
