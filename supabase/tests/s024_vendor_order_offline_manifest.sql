-- =====================================================================
-- s024 — Vendor-Order OFFLINE Fulfilment (manifest + sync)  [S027]
-- ---------------------------------------------------------------------
-- Proves the OFFLINE leg built on the S013 spine (ADR-023 hashing) that
-- wraps the S025 online core `collect_vendor_order`.
--
-- Migrations under test:
--   20260710120000_vendor_order_offline.sql
--     - vendor_fulfilment_manifest (team-scoped, RPC-only, client-unreadable)
--     - vendor_order_offline_scan_log (team-scoped read, append-only, fps only)
--     - download_vendor_fulfilment_manifest / sync_vendor_order_collections
--   (+ the S025 core it wraps: 20260710100001_fn_vendor_order.sql)
--
-- Posture: demo-skeptic (S010+). EVERY assertion RAISE EXCEPTIONs on failure
-- (trap #5 — a NOTICE-only test cannot fail). Deliberately break any invariant
-- and this file exits non-zero. One BEGIN…ROLLBACK; all fixtures disposed.
--
-- Reader sweep (trap #8 / RS024-F1): the ONLY readers of the two new tables are
--   (a) the SECURITY DEFINER RPCs (owner=postgres, bypass RLS) and
--   (b) authenticated vendors via the team-scoped SELECT policy on the log.
--   There is NO organiser read path and NO client read of the manifest table.
--   [10]/[11] enforce this live.
--
-- Groups:
--   [1]  Fixtures → an order driven to READY (team A).
--   [2]  download manifest (team A): order_hashes carries the READY order's fp
--        (ADR-023), a foreign order's fp is absent; actual_n correct.
--   [3]  Happy path: sync a buffered scan → CONFIRMED; order COLLECTED;
--        collected_at = the asserted scanned_at (backdated, NOT rewritten).
--   [4]  Idempotency PRIMARY: re-sync → DUPLICATE via the log fp pre-dedup
--        (reason 'already_synced'), collect NOT re-entered.
--   [5]  Idempotency SECONDARY (23505 net): an order collected ONLINE then synced
--        with no prior log row → DUPLICATE via the caught 23505
--        (reason 'already_collected_race').
--   [6]  Forge/foreign (R012-N1): phantom token → TOKEN_NOT_FOUND; a foreign
--        team's order via my manifest → TOKEN_NOT_FOUND (not_your_order).
--   [7]  Cross-team manifest abuse: syncing against another team's manifest_id
--        → whole-batch insufficient_privilege.
--   [8]  scanned_at REJECT-not-clamp (Item 1c): precedes-READY, future, and
--        malformed each → INVALID_STATE; the log stores the ASSERTED time, never
--        a rewritten one; the order is NOT collected.
--   [9]  Batch cap (RS025 §4a): >200 scans → check_violation. Manifest not found
--        → no_data_found.
--   [10] Grant hygiene (effective ACL): anon cannot EXECUTE either RPC; auth can;
--        anon/auth cannot write the log; manifest is client-unreadable.
--   [11] RLS read isolation: a foreign vendor cannot read team A's scan log.
--   [12] No double accrual: with fee active, CONFIRMED accrues exactly one row;
--        a replayed sync accrues NONE more.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- [1] FIXTURES (suffix ...0027) → an order at READY for team A
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('b0000000-0000-0000-0000-000000000027'),  -- buyer (attendee)
    ('a0000000-0000-0000-0000-00000000a027'),  -- owner A (team A)
    ('a0000000-0000-0000-0000-00000000b027');  -- owner B (team B — foreign)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('b0000000-0000-0000-0000-0000000000b7','b0000000-0000-0000-0000-000000000027','Buyer S027','+256700000270',true),
    ('a0000000-0000-0000-0000-0000000000a7','a0000000-0000-0000-0000-00000000a027','Owner A S027','+256700000271',true),
    ('a0000000-0000-0000-0000-0000000000b7','a0000000-0000-0000-0000-00000000b027','Owner B S027','+256700000272',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('d0000000-0000-0000-0000-0000000000d7','Kampala S027','kampala-s027',true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('e0000000-0000-0000-0000-0000000000e7','d0000000-0000-0000-0000-0000000000d7','a0000000-0000-0000-0000-0000000000a7',
     'S027 Gathering', now()-interval '1h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert'], NULL);

INSERT INTO public.ticket (id, gathering_id, owner_id, ticket_type, status, price_ugx)
VALUES ('f0000000-0000-0000-0000-0000000000f7','e0000000-0000-0000-0000-0000000000e7',
        'b0000000-0000-0000-0000-0000000000b7','standard','CHECKED_IN',10000);

-- Vendor companies + teams (S011 RPCs).
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_c UUID; v_t UUID;
BEGIN
    v_c := public.create_vendor_company('Vendor Co A S027', NULL, NULL);
    PERFORM set_config('s027.company_a', v_c::text, true);
    v_t := public.create_vendor_team(v_c, 'Crew A S027');
    PERFORM set_config('s027.team_a', v_t::text, true);
END $$;
RESET ROLE;

SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000b027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_c UUID; v_t UUID;
BEGIN
    v_c := public.create_vendor_company('Vendor Co B S027', NULL, NULL);
    PERFORM set_config('s027.company_b', v_c::text, true);
    v_t := public.create_vendor_team(v_c, 'Crew B S027');
    PERFORM set_config('s027.team_b', v_t::text, true);
END $$;
RESET ROLE;

-- Menu (team A).
DO $$
DECLARE v_company_a UUID := current_setting('s027.company_a')::uuid;
        v_team_a    UUID := current_setting('s027.team_a')::uuid;
        v_tmpl      UUID := gen_random_uuid();
BEGIN
    INSERT INTO public.menu_template (id, vendor_company_id, name, version, active)
    VALUES (v_tmpl, v_company_a, 'Menu A S027', 1, true);
    INSERT INTO public.vendor_event_menu
        (vendor_team_id, gathering_id, source_template_id, source_template_version, items, imported_by_person_id)
    VALUES (
        v_team_a, 'e0000000-0000-0000-0000-0000000000e7', v_tmpl, 1,
        jsonb_build_array(
            jsonb_build_object('name','Rolex','price_ugx',5000,'category','food','sort_order',1,'available',true),
            jsonb_build_object('name','Soda', 'price_ugx',2000,'category','drink','sort_order',2,'available',true)
        ),
        'a0000000-0000-0000-0000-0000000000a7');
END $$;

-- Helper: place (buyer) → accept + ready (owner A). Returns via set_config keys
-- <slot>.order / <slot>.token / <slot>.ready_at.
CREATE OR REPLACE FUNCTION pg_temp.s027_make_ready_order(p_slot TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE v_team_a UUID := current_setting('s027.team_a')::uuid;
        v_oid UUID; v_tok UUID; v_ready TIMESTAMPTZ;
BEGIN
    PERFORM set_config('request.jwt.claim.sub','b0000000-0000-0000-0000-000000000027', true);
    SELECT order_id, order_qr_token INTO v_oid, v_tok
      FROM public.place_vendor_order(
             'e0000000-0000-0000-0000-0000000000e7', v_team_a,
             jsonb_build_array(jsonb_build_object('name','Rolex','quantity',2)));  -- listed 10000
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    PERFORM public.accept_vendor_order(v_oid);
    PERFORM public.ready_vendor_order(v_oid);
    SELECT ready_at INTO v_ready FROM public.vendor_order WHERE id = v_oid;
    PERFORM set_config('s027.'||p_slot||'.order',   v_oid::text,  true);
    PERFORM set_config('s027.'||p_slot||'.token',   v_tok::text,  true);
    PERFORM set_config('s027.'||p_slot||'.ready_at',v_ready::text, true);
END $$;

DO $$ BEGIN PERFORM pg_temp.s027_make_ready_order('o1'); END $$;

DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.vendor_order WHERE id = current_setting('s027.o1.order')::uuid;
    IF v_status <> 'READY' THEN RAISE EXCEPTION '[1] order o1 not READY, got %', v_status; END IF;
    RAISE NOTICE '[1] PASS fixtures + order o1 READY';
END $$;

-- =========================================================================
-- [2] download manifest (team A): fp of the READY order present; foreign fp
--     absent; actual_n = 1. ADR-023 fp derivation reproduced here.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000a027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s027.team_a')::uuid;
        v_tok    UUID := current_setting('s027.o1.token')::uuid;
        v_mid    UUID; v_hashes TEXT[]; v_n INT;
        v_fp     TEXT := encode(digest(v_tok::text,'sha256'),'hex');
        v_foreign_fp TEXT := encode(digest(gen_random_uuid()::text,'sha256'),'hex');
BEGIN
    SELECT manifest_id, order_hashes, actual_n INTO v_mid, v_hashes, v_n
      FROM public.download_vendor_fulfilment_manifest(
             'e0000000-0000-0000-0000-0000000000e7', v_team_a);
    PERFORM set_config('s027.manifest_a', v_mid::text, true);
    IF v_n <> 1 THEN RAISE EXCEPTION '[2] actual_n expected 1, got %', v_n; END IF;
    IF NOT (v_hashes @> ARRAY[v_fp]) THEN RAISE EXCEPTION '[2] READY order fp missing from order_hashes'; END IF;
    IF v_hashes @> ARRAY[v_foreign_fp] THEN RAISE EXCEPTION '[2] a foreign fp is present in order_hashes'; END IF;
    RAISE NOTICE '[2] PASS manifest packs the READY order fp (ADR-023), foreign absent';
END $$;
RESET ROLE;

-- =========================================================================
-- [3] Happy path: sync a buffered scan → CONFIRMED; order COLLECTED;
--     collected_at = the ASSERTED scanned_at (backdated, not rewritten).
-- =========================================================================
DO $$
DECLARE v_mid   UUID := current_setting('s027.manifest_a')::uuid;
        v_tok   UUID := current_setting('s027.o1.token')::uuid;
        v_ready TIMESTAMPTZ := current_setting('s027.o1.ready_at')::timestamptz;
        v_scan  TIMESTAMPTZ := current_setting('s027.o1.ready_at')::timestamptz + interval '2 minutes';
        v_res public.sync_result; v_det JSONB;
        v_status TEXT; v_collected TIMESTAMPTZ;
BEGIN
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    PERFORM set_config('s027.o1.scan', v_scan::text, true);
    SELECT result, details INTO v_res, v_det
      FROM public.sync_vendor_order_collections(
             v_mid,
             jsonb_build_array(jsonb_build_object(
                'order_qr_token', v_tok::text, 'scanned_at', v_scan, 'local_result','ADMITTED')));
    IF v_res <> 'CONFIRMED' THEN RAISE EXCEPTION '[3] expected CONFIRMED, got % (%)', v_res, v_det; END IF;

    SELECT status, collected_at INTO v_status, v_collected
      FROM public.vendor_order WHERE id = current_setting('s027.o1.order')::uuid;
    IF v_status <> 'COLLECTED' THEN RAISE EXCEPTION '[3] order not COLLECTED, got %', v_status; END IF;
    IF v_collected <> v_scan THEN
        RAISE EXCEPTION '[3] collected_at (%) <> asserted scanned_at (%) — was it clamped?', v_collected, v_scan;
    END IF;
    RAISE NOTICE '[3] PASS CONFIRMED → COLLECTED, collected_at = asserted scan time';
END $$;

-- =========================================================================
-- [4] Idempotency PRIMARY: re-sync the same scan → DUPLICATE via log fp
--     pre-dedup (reason 'already_synced' — proves collect was NOT re-entered).
-- =========================================================================
DO $$
DECLARE v_mid  UUID := current_setting('s027.manifest_a')::uuid;
        v_tok  UUID := current_setting('s027.o1.token')::uuid;
        v_scan TIMESTAMPTZ := current_setting('s027.o1.scan')::timestamptz;
        v_res public.sync_result; v_det JSONB;
BEGIN
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    SELECT result, details INTO v_res, v_det
      FROM public.sync_vendor_order_collections(
             v_mid,
             jsonb_build_array(jsonb_build_object(
                'order_qr_token', v_tok::text, 'scanned_at', v_scan, 'local_result','ADMITTED')));
    IF v_res <> 'DUPLICATE' THEN RAISE EXCEPTION '[4] expected DUPLICATE, got %', v_res; END IF;
    IF v_det->>'reason' <> 'already_synced' THEN
        RAISE EXCEPTION '[4] expected PRIMARY dedup (already_synced), got reason %', v_det->>'reason';
    END IF;
    RAISE NOTICE '[4] PASS replay → DUPLICATE via PRIMARY log fp dedup';
END $$;

-- =========================================================================
-- [5] Idempotency SECONDARY (23505 net): collect an order ONLINE, then sync it
--     with NO prior log row → DUPLICATE via the caught 23505
--     (reason 'already_collected_race').
-- =========================================================================
DO $$ BEGIN PERFORM pg_temp.s027_make_ready_order('o2'); END $$;
DO $$
DECLARE v_mid  UUID := current_setting('s027.manifest_a')::uuid;
        v_tok  UUID := current_setting('s027.o2.token')::uuid;
        v_scan TIMESTAMPTZ := current_setting('s027.o2.ready_at')::timestamptz + interval '1 minute';
        v_res public.sync_result; v_det JSONB;
BEGIN
    -- Collect ONLINE first (no offline log row is written by this path).
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    PERFORM public.collect_vendor_order(v_tok, v_scan);
    -- Now sync the same order: PRIMARY dedup finds no log row → collect → 23505.
    SELECT result, details INTO v_res, v_det
      FROM public.sync_vendor_order_collections(
             v_mid,
             jsonb_build_array(jsonb_build_object(
                'order_qr_token', v_tok::text, 'scanned_at', v_scan, 'local_result','ADMITTED')));
    IF v_res <> 'DUPLICATE' THEN RAISE EXCEPTION '[5] expected DUPLICATE, got % (%)', v_res, v_det; END IF;
    IF v_det->>'reason' <> 'already_collected_race' THEN
        RAISE EXCEPTION '[5] expected SECONDARY 23505 net (already_collected_race), got %', v_det->>'reason';
    END IF;
    RAISE NOTICE '[5] PASS online-collected order → DUPLICATE via caught 23505';
END $$;

-- =========================================================================
-- [6] Forge/foreign (R012-N1): phantom token → TOKEN_NOT_FOUND; a foreign
--     team's order synced via MY (team A) manifest → TOKEN_NOT_FOUND.
-- =========================================================================
-- Build a READY order for team B (foreign) to attempt.
DO $$
DECLARE v_company_b UUID := current_setting('s027.company_b')::uuid;
        v_team_b UUID := current_setting('s027.team_b')::uuid;
        v_tmpl UUID := gen_random_uuid(); v_oid UUID; v_tok UUID;
BEGIN
    -- Team B needs an event menu + a CHECKED_IN buyer to place. Reuse the buyer.
    INSERT INTO public.menu_template (id, vendor_company_id, name, version, active)
    VALUES (v_tmpl, v_company_b, 'Menu B S027', 1, true);
    INSERT INTO public.vendor_event_menu
        (vendor_team_id, gathering_id, source_template_id, source_template_version, items, imported_by_person_id)
    VALUES (v_team_b, 'e0000000-0000-0000-0000-0000000000e7', v_tmpl, 1,
        jsonb_build_array(jsonb_build_object('name','Chips','price_ugx',3000,'category','food','sort_order',1,'available',true)),
        'a0000000-0000-0000-0000-0000000000b7');
    PERFORM set_config('request.jwt.claim.sub','b0000000-0000-0000-0000-000000000027', true);
    SELECT order_id, order_qr_token INTO v_oid, v_tok
      FROM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e7', v_team_b,
             jsonb_build_array(jsonb_build_object('name','Chips','quantity',1)));
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000b027', true);
    PERFORM public.accept_vendor_order(v_oid);
    PERFORM public.ready_vendor_order(v_oid);
    PERFORM set_config('s027.teamb.token', v_tok::text, true);
END $$;

DO $$
DECLARE v_mid    UUID := current_setting('s027.manifest_a')::uuid;
        v_teamb  UUID := current_setting('s027.teamb.token')::uuid;
        v_res public.sync_result; v_det JSONB;
        v_res2 public.sync_result; v_det2 JSONB;
BEGIN
    -- Owner A (team A) syncs against team A's manifest.
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    -- Phantom (never existed):
    SELECT result, details INTO v_res, v_det
      FROM public.sync_vendor_order_collections(
             v_mid,
             jsonb_build_array(jsonb_build_object(
                'order_qr_token', gen_random_uuid()::text, 'scanned_at', now(), 'local_result','DENIED')));
    IF v_res <> 'TOKEN_NOT_FOUND' THEN RAISE EXCEPTION '[6a] phantom expected TOKEN_NOT_FOUND, got %', v_res; END IF;
    IF v_det->>'reason' <> 'no_matching_order' THEN RAISE EXCEPTION '[6a] reason %', v_det->>'reason'; END IF;

    -- Foreign: team B's real order token, presented by team A → not your order.
    SELECT result, details INTO v_res2, v_det2
      FROM public.sync_vendor_order_collections(
             v_mid,
             jsonb_build_array(jsonb_build_object(
                'order_qr_token', v_teamb::text, 'scanned_at', now(), 'local_result','ADMITTED')));
    IF v_res2 <> 'TOKEN_NOT_FOUND' THEN RAISE EXCEPTION '[6b] foreign expected TOKEN_NOT_FOUND, got % (%)', v_res2, v_det2; END IF;
    -- SEC-LOW oracle-close: a foreign REAL order is INDISTINGUISHABLE from a phantom —
    -- same result AND same reason (no 'not_your_order' oracle). Vol 14 Ch7 wrong ≡ not-found.
    IF v_det2->>'reason' <> 'no_matching_order' THEN RAISE EXCEPTION '[6b] foreign reason leaked an oracle: %', v_det2->>'reason'; END IF;
    IF v_det->>'reason' IS DISTINCT FROM v_det2->>'reason' THEN
        RAISE EXCEPTION '[6] phantom vs foreign reasons differ (oracle): % vs %', v_det->>'reason', v_det2->>'reason';
    END IF;

    -- The foreign order must remain uncollected (no cross-team burn).
    IF (SELECT status FROM public.vendor_order WHERE order_qr_token = v_teamb) <> 'READY' THEN
        RAISE EXCEPTION '[6b] foreign order was mutated by a foreign sync';
    END IF;
    RAISE NOTICE '[6] PASS phantom + foreign indistinguishable (TOKEN_NOT_FOUND, same reason); foreign order untouched';
END $$;

-- =========================================================================
-- [7] Cross-team manifest abuse: owner B syncing against team A's manifest_id
--     → whole-batch insufficient_privilege.
-- =========================================================================
DO $$
DECLARE v_mid UUID := current_setting('s027.manifest_a')::uuid; v_ok BOOLEAN := false;
BEGIN
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000b027', true);  -- owner B
    BEGIN
        PERFORM public.sync_vendor_order_collections(
             v_mid, jsonb_build_array(jsonb_build_object(
                'order_qr_token', gen_random_uuid()::text, 'scanned_at', now(), 'local_result','X')));
    EXCEPTION WHEN insufficient_privilege THEN v_ok := true;
    END;
    IF NOT v_ok THEN RAISE EXCEPTION '[7] owner B synced against team A manifest (cross-team leak)'; END IF;
    RAISE NOTICE '[7] PASS cross-team manifest_id rejected (insufficient_privilege)';
END $$;

-- =========================================================================
-- [8] scanned_at REJECT-not-clamp (Item 1c): precedes-READY / future / malformed
--     each → INVALID_STATE; the log stores the ASSERTED time; order NOT collected.
-- =========================================================================
DO $$ BEGIN PERFORM pg_temp.s027_make_ready_order('o3'); END $$;
DO $$
DECLARE v_mid   UUID := current_setting('s027.manifest_a')::uuid;
        v_tok   UUID := current_setting('s027.o3.token')::uuid;
        v_ready TIMESTAMPTZ := current_setting('s027.o3.ready_at')::timestamptz;
        v_pre   TIMESTAMPTZ := current_setting('s027.o3.ready_at')::timestamptz - interval '1 hour';
        v_res public.sync_result; v_det JSONB; v_logged TIMESTAMPTZ;
BEGIN
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);

    -- (a) precedes READY → INVALID_STATE, order not collected, log time == asserted (NOT clamped up to ready_at).
    SELECT result, details INTO v_res, v_det
      FROM public.sync_vendor_order_collections(
             v_mid, jsonb_build_array(jsonb_build_object(
                'order_qr_token', v_tok::text, 'scanned_at', v_pre, 'local_result','ADMITTED')));
    IF v_res <> 'INVALID_STATE' THEN RAISE EXCEPTION '[8a] precedes-READY expected INVALID_STATE, got % (%)', v_res, v_det; END IF;
    IF (SELECT status FROM public.vendor_order WHERE id = current_setting('s027.o3.order')::uuid) <> 'READY' THEN
        RAISE EXCEPTION '[8a] order collected despite out-of-window scan';
    END IF;
    SELECT scanned_at INTO v_logged FROM public.vendor_order_offline_scan_log
     WHERE order_qr_token_fp = encode(digest(v_tok::text,'sha256'),'hex')
     ORDER BY synced_at DESC LIMIT 1;
    IF v_logged <> v_pre THEN
        RAISE EXCEPTION '[8a] log scanned_at (%) was rewritten from asserted (%) — clamp leak', v_logged, v_pre;
    END IF;

    -- (b) future (> now()+2min) → INVALID_STATE.
    SELECT result INTO v_res
      FROM public.sync_vendor_order_collections(
             v_mid, jsonb_build_array(jsonb_build_object(
                'order_qr_token', v_tok::text, 'scanned_at', now()+interval '10 minutes', 'local_result','ADMITTED')));
    IF v_res <> 'INVALID_STATE' THEN RAISE EXCEPTION '[8b] future expected INVALID_STATE, got %', v_res; END IF;

    -- (c) malformed scanned_at → INVALID_STATE (malformed_scanned_at), NOT degrade-to-now.
    SELECT result, details INTO v_res, v_det
      FROM public.sync_vendor_order_collections(
             v_mid, jsonb_build_array(jsonb_build_object(
                'order_qr_token', v_tok::text, 'scanned_at', 'not-a-timestamp', 'local_result','ADMITTED')));
    IF v_res <> 'INVALID_STATE' THEN RAISE EXCEPTION '[8c] malformed expected INVALID_STATE, got %', v_res; END IF;
    IF v_det->>'reason' <> 'malformed_scanned_at' THEN RAISE EXCEPTION '[8c] reason %', v_det->>'reason'; END IF;

    RAISE NOTICE '[8] PASS out-of-window/future/malformed rejected (not clamped); order intact';
END $$;

-- =========================================================================
-- [9] Batch cap (RS025 §4a) + manifest-not-found.
-- =========================================================================
DO $$
DECLARE v_mid UUID := current_setting('s027.manifest_a')::uuid; v_ok BOOLEAN := false;
        v_big JSONB;
BEGIN
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    SELECT jsonb_agg(jsonb_build_object('order_qr_token', gen_random_uuid()::text,
                                        'scanned_at', now(), 'local_result','X'))
      INTO v_big FROM generate_series(1,201);
    BEGIN PERFORM public.sync_vendor_order_collections(v_mid, v_big);
    EXCEPTION WHEN check_violation THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[9a] 201-scan batch not rejected'; END IF;

    v_ok := false;
    BEGIN PERFORM public.sync_vendor_order_collections(gen_random_uuid(),
            jsonb_build_array(jsonb_build_object('order_qr_token', gen_random_uuid()::text,'scanned_at',now(),'local_result','X')));
    EXCEPTION WHEN no_data_found THEN v_ok := true; END;
    IF NOT v_ok THEN RAISE EXCEPTION '[9b] unknown manifest_id not rejected'; END IF;
    RAISE NOTICE '[9] PASS batch cap + manifest-not-found';
END $$;

-- =========================================================================
-- [10] Grant hygiene (effective ACL, not REVOKE text).
-- =========================================================================
DO $$
BEGIN
    IF has_function_privilege('anon','public.download_vendor_fulfilment_manifest(uuid,uuid,int,numeric,int)','EXECUTE')
       THEN RAISE EXCEPTION '[10] anon can EXECUTE download'; END IF;
    IF has_function_privilege('anon','public.sync_vendor_order_collections(uuid,jsonb)','EXECUTE')
       THEN RAISE EXCEPTION '[10] anon can EXECUTE sync'; END IF;
    IF NOT has_function_privilege('authenticated','public.sync_vendor_order_collections(uuid,jsonb)','EXECUTE')
       THEN RAISE EXCEPTION '[10] authenticated cannot EXECUTE sync'; END IF;
    IF has_table_privilege('authenticated','public.vendor_order_offline_scan_log','INSERT')
       THEN RAISE EXCEPTION '[10] authenticated can INSERT the log directly'; END IF;
    IF has_table_privilege('anon','public.vendor_order_offline_scan_log','SELECT')
       THEN RAISE EXCEPTION '[10] anon can SELECT the log'; END IF;
    IF has_table_privilege('authenticated','public.vendor_fulfilment_manifest','SELECT')
       THEN RAISE EXCEPTION '[10] manifest table is client-readable (should be RPC-only)'; END IF;
    RAISE NOTICE '[10] PASS grant hygiene (effective ACL)';
END $$;

-- =========================================================================
-- [11] RLS read isolation: a foreign vendor (team B) cannot read team A's log.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000000-0000-0000-0000-00000000b027';  -- owner B
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_a UUID := current_setting('s027.team_a')::uuid; v_seen INT;
BEGIN
    SELECT count(*) INTO v_seen FROM public.vendor_order_offline_scan_log WHERE vendor_team_id = v_team_a;
    IF v_seen <> 0 THEN RAISE EXCEPTION '[11] owner B can see % team-A scan-log rows', v_seen; END IF;
    RAISE NOTICE '[11] PASS team-scoped log read isolation (owner B sees 0 of team A)';
END $$;
RESET ROLE;

-- =========================================================================
-- [12] No double accrual: activate the fee, CONFIRM a fresh order → exactly one
--      'accrual' row; a replayed sync accrues NONE more.
-- =========================================================================
UPDATE public.vendor_order_fee_policy SET rate_bps = 200, tier0_threshold_ugx = 0 WHERE id = true;

DO $$ BEGIN PERFORM pg_temp.s027_make_ready_order('o4'); END $$;
DO $$
DECLARE v_company_a UUID := current_setting('s027.company_a')::uuid;
        v_tok   UUID := current_setting('s027.o4.token')::uuid;
        v_scan  TIMESTAMPTZ := current_setting('s027.o4.ready_at')::timestamptz + interval '1 minute';
        v_mid   UUID; v_res public.sync_result; v_n_before INT; v_n_after INT; v_n_replay INT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    -- Refresh the manifest so o4 (READY) is in it (stable manifest_id).
    SELECT manifest_id INTO v_mid
      FROM public.download_vendor_fulfilment_manifest('e0000000-0000-0000-0000-0000000000e7', current_setting('s027.team_a')::uuid);

    SELECT count(*) INTO v_n_before FROM public.commission_debt_ledger
     WHERE vendor_company_id = v_company_a AND entry_type = 'accrual';

    SELECT result INTO v_res FROM public.sync_vendor_order_collections(
             v_mid, jsonb_build_array(jsonb_build_object(
                'order_qr_token', v_tok::text, 'scanned_at', v_scan, 'local_result','ADMITTED')));
    IF v_res <> 'CONFIRMED' THEN RAISE EXCEPTION '[12] o4 expected CONFIRMED, got %', v_res; END IF;

    SELECT count(*) INTO v_n_after FROM public.commission_debt_ledger
     WHERE vendor_company_id = v_company_a AND entry_type = 'accrual';
    IF v_n_after <> v_n_before + 1 THEN
        RAISE EXCEPTION '[12] expected exactly one new accrual, before=% after=%', v_n_before, v_n_after;
    END IF;

    -- Replay the same scan → DUPLICATE, no new accrual.
    PERFORM public.sync_vendor_order_collections(
             v_mid, jsonb_build_array(jsonb_build_object(
                'order_qr_token', v_tok::text, 'scanned_at', v_scan, 'local_result','ADMITTED')));
    SELECT count(*) INTO v_n_replay FROM public.commission_debt_ledger
     WHERE vendor_company_id = v_company_a AND entry_type = 'accrual';
    IF v_n_replay <> v_n_after THEN
        RAISE EXCEPTION '[12] replay double-accrued: after=% replay=%', v_n_after, v_n_replay;
    END IF;
    RAISE NOTICE '[12] PASS accrual fires once on CONFIRMED, never on replay';
END $$;

-- =========================================================================
-- [13] RS027-F1: cross-gathering same-team sync stamps the log with the ORDER's
--      gathering (matches the event store), NOT the manifest's. A team-A order at
--      a SECOND gathering (G2), synced via team-A's G1 manifest → CONFIRMED; the
--      log row's gathering_id = G2 (the order's), and matches VendorOrderCollected.
-- =========================================================================
-- G2 fixtures: second gathering, team-A menu there, buyer CHECKED_IN, an order → READY.
INSERT INTO public.gathering (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types, max_capacity)
VALUES ('e0000000-0000-0000-0000-0000000000e8','d0000000-0000-0000-0000-0000000000d7','a0000000-0000-0000-0000-0000000000a7',
        'S027 Gathering 2', now()-interval '1h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert'], NULL);
INSERT INTO public.ticket (id, gathering_id, owner_id, ticket_type, status, price_ugx)
VALUES ('f0000000-0000-0000-0000-0000000000f8','e0000000-0000-0000-0000-0000000000e8','b0000000-0000-0000-0000-0000000000b7','standard','CHECKED_IN',10000);
DO $$
DECLARE v_company_a UUID := current_setting('s027.company_a')::uuid;
        v_team_a UUID := current_setting('s027.team_a')::uuid; v_tmpl UUID := gen_random_uuid();
BEGIN
    INSERT INTO public.menu_template (id, vendor_company_id, name, version, active) VALUES (v_tmpl, v_company_a, 'Menu A G2 S027', 1, true);
    INSERT INTO public.vendor_event_menu (vendor_team_id, gathering_id, source_template_id, source_template_version, items, imported_by_person_id)
    VALUES (v_team_a, 'e0000000-0000-0000-0000-0000000000e8', v_tmpl, 1,
        jsonb_build_array(jsonb_build_object('name','Rolex','price_ugx',5000,'category','food','sort_order',1,'available',true)),
        'a0000000-0000-0000-0000-0000000000a7');
END $$;
DO $$
DECLARE v_team_a UUID := current_setting('s027.team_a')::uuid;
        v_mid_g1 UUID := current_setting('s027.manifest_a')::uuid;   -- team A's G1 manifest
        v_oid UUID; v_tok UUID; v_ready TIMESTAMPTZ; v_res public.sync_result;
        v_log_g UUID; v_evt_g UUID;
BEGIN
    -- place+ready a team-A order at G2
    PERFORM set_config('request.jwt.claim.sub','b0000000-0000-0000-0000-000000000027', true);
    SELECT order_id, order_qr_token INTO v_oid, v_tok
      FROM public.place_vendor_order('e0000000-0000-0000-0000-0000000000e8', v_team_a, jsonb_build_array(jsonb_build_object('name','Rolex','quantity',1)));
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    PERFORM public.accept_vendor_order(v_oid); PERFORM public.ready_vendor_order(v_oid);
    SELECT ready_at INTO v_ready FROM public.vendor_order WHERE id = v_oid;
    -- sync the G2 order through the G1 manifest (same team) → CONFIRMED
    SELECT result INTO v_res FROM public.sync_vendor_order_collections(
             v_mid_g1, jsonb_build_array(jsonb_build_object('order_qr_token', v_tok::text, 'scanned_at', v_ready+interval '1 min', 'local_result','ADMITTED')));
    IF v_res <> 'CONFIRMED' THEN RAISE EXCEPTION '[13] cross-gathering same-team sync expected CONFIRMED, got %', v_res; END IF;
    SELECT gathering_id INTO v_log_g FROM public.vendor_order_offline_scan_log
     WHERE order_qr_token_fp = encode(digest(v_tok::text,'sha256'),'hex') AND server_result='CONFIRMED' ORDER BY synced_at DESC LIMIT 1;
    SELECT (payload->>'gathering_id')::uuid INTO v_evt_g FROM public.domain_events
     WHERE aggregate_type='VendorOrder' AND aggregate_id=v_oid AND event_type='VendorOrderCollected' LIMIT 1;
    IF v_log_g <> 'e0000000-0000-0000-0000-0000000000e8' THEN
        RAISE EXCEPTION '[13] log gathering = % (expected the ORDER''s G2, not the manifest''s G1)', v_log_g; END IF;
    IF v_log_g IS DISTINCT FROM v_evt_g THEN
        RAISE EXCEPTION '[13] scan-log gathering (%) disagrees with event store (%)', v_log_g, v_evt_g; END IF;
    RAISE NOTICE '[13] PASS cross-gathering sync: log gathering = order gathering = event store (RS027-F1)';
END $$;

-- =========================================================================
-- [14] Casing-variant token dedups (fp over canonical lowercase uuid::text):
--      an UPPER-case replay of a CONFIRMED token → DUPLICATE, not a re-collect.
-- =========================================================================
DO $$ BEGIN PERFORM pg_temp.s027_make_ready_order('o5'); END $$;
DO $$
DECLARE v_mid UUID := current_setting('s027.manifest_a')::uuid;
        v_tok UUID := current_setting('s027.o5.token')::uuid;
        v_scan TIMESTAMPTZ := current_setting('s027.o5.ready_at')::timestamptz + interval '1 min';
        v_r1 public.sync_result; v_r2 public.sync_result;
BEGIN
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    SELECT result INTO v_r1 FROM public.sync_vendor_order_collections(v_mid, jsonb_build_array(jsonb_build_object('order_qr_token', lower(v_tok::text), 'scanned_at', v_scan, 'local_result','X')));
    SELECT result INTO v_r2 FROM public.sync_vendor_order_collections(v_mid, jsonb_build_array(jsonb_build_object('order_qr_token', upper(v_tok::text), 'scanned_at', v_scan, 'local_result','X')));
    IF v_r1 <> 'CONFIRMED' THEN RAISE EXCEPTION '[14] lower expected CONFIRMED, got %', v_r1; END IF;
    IF v_r2 <> 'DUPLICATE' THEN RAISE EXCEPTION '[14] uppercase re-scan expected DUPLICATE (fp not casing-normalised!), got %', v_r2; END IF;
    RAISE NOTICE '[14] PASS uppercase-variant re-scan dedups to DUPLICATE (fp casing-normalised)';
END $$;

-- =========================================================================
-- [15] SECONDARY (23505) path is money-safe with a LIVE fee: an order collected
--      ONLINE, then synced (no prior log row) → 23505 net → DUPLICATE, NO 2nd accrual.
-- =========================================================================
DO $$ BEGIN PERFORM pg_temp.s027_make_ready_order('o6'); END $$;
DO $$
DECLARE v_company_a UUID := current_setting('s027.company_a')::uuid;
        v_mid UUID := current_setting('s027.manifest_a')::uuid;
        v_tok UUID := current_setting('s027.o6.token')::uuid;
        v_scan TIMESTAMPTZ := current_setting('s027.o6.ready_at')::timestamptz + interval '1 min';
        v_n0 INT; v_n1 INT; v_res public.sync_result; v_det JSONB;
BEGIN
    PERFORM set_config('request.jwt.claim.sub','a0000000-0000-0000-0000-00000000a027', true);
    PERFORM public.collect_vendor_order(v_tok, v_scan);   -- ONLINE collect → 1 accrual (fee active from [12])
    SELECT count(*) INTO v_n0 FROM public.commission_debt_ledger WHERE vendor_company_id=v_company_a AND entry_type='accrual';
    SELECT result, details INTO v_res, v_det FROM public.sync_vendor_order_collections(
             v_mid, jsonb_build_array(jsonb_build_object('order_qr_token', v_tok::text, 'scanned_at', v_scan, 'local_result','X')));
    SELECT count(*) INTO v_n1 FROM public.commission_debt_ledger WHERE vendor_company_id=v_company_a AND entry_type='accrual';
    IF v_res <> 'DUPLICATE' OR v_det->>'reason' <> 'already_collected_race' THEN
        RAISE EXCEPTION '[15] expected DUPLICATE/already_collected_race, got %/%', v_res, v_det->>'reason'; END IF;
    IF v_n1 <> v_n0 THEN RAISE EXCEPTION '[15] SECONDARY 23505 path DOUBLE-ACCRUED with live fee: n0=% n1=%', v_n0, v_n1; END IF;
    RAISE NOTICE '[15] PASS 23505 secondary path is DUPLICATE with NO second accrual (live fee)';
END $$;

DO $$ BEGIN RAISE NOTICE '=== s024 ALL GROUPS PASSED ==='; END $$;

ROLLBACK;
