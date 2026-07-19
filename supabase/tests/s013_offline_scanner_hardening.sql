-- =====================================================================
-- S013 (offline-scanner-security-hardening) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260704100000_pin_throttle_primitive.sql   (table + shared throttle)
--   20260704100001_offline_scan_log_fp.sql        (fp column)
--   20260704100002_pin_hardening_functions.sql    (throttle + clamp + fp + bcrypt)
-- Design authority: ADR-023 (frozen fp), ADR-014 (throttle != revocation),
--   R012 findings F1/F2/F3/F4, S013 plan-gate (2026-07-04).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
-- broken invariant aborts the run non-zero.
--
-- Assertions:
--   [1]  check_in PIN throttle (key=gathering, 10/10min, CRYPT-FIRST): 10 wrong
--        PINs return EMPTY; an 11th WRONG attempt raises ZK423; a CORRECT PIN
--        STILL checks in during lockout (anti-DoS — public key, low prize).
--   [2]  ADR-014 auto-clear: age the attempt rows past the window -> attempts are
--        admitted again with NO human action (throttle, not revocation).
--   [3]  download throttle (key=session, 5/10min, ASSERT-BEFORE-CRYPT): after 5
--        wrong, even the CORRECT PIN is refused (ZK423) — brute-force bounded.
--   [4]  sync throttle (key=session, 5/10min, ASSERT-BEFORE-CRYPT): same as [3].
--   [5]  real-key-only: wrong PIN against a NON-existent session_id returns EMPTY
--        and writes NO scanner_pin_attempt row (no random-key telemetry flood).
--   [6]  scanned_at clamp (R012-F1): a wildly back-dated scanned_at on a CONFIRMED
--        admit is clamped to >= gathering.starts_at (redeemed_at not year-2000).
--   [7]  scanned_at clamp blocks expiry back-dating: expires_at < starts_at, a
--        back-dated scan -> clamp raises it above expiry -> INVALID_STATE (expired),
--        not admitted.
--   [8]  offline_scan_log stores fp not raw token; a casing-variant re-scan
--        resolves to DUPLICATE (fp-based disambiguation, R012-F4).
--   [9]  ADR-023 3-site fp agreement: generate / check_in / sync produce the
--        IDENTICAL fp for one token (ticket_hashes[] == redeemed_token_fp ==
--        offline_scan_log.qr_token_fp).
--   [10] bcrypt cost bump: a session created now stores a cost-10 bcrypt hash
--        ($2a$10$ / $2b$10$), still verifying correctly.
--   [11] non-regression: a correct-PIN check_in still works end-to-end (the
--        throttle never touches the happy path).
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
-- digest()/crypt() live in the extensions schema.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures + attempt rows disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =====================================================================
-- FIXTURES
-- =====================================================================
INSERT INTO auth.users (id) VALUES
    ('a13a0000-0000-0000-0000-00000000000a');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES ('a1300000-0000-0000-0000-0000000000aa','a13a0000-0000-0000-0000-00000000000a','Org S013','+256700000131',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c1300000-0000-0000-0000-0000000000cc','Kampala S013','kampala-s013',true);

-- G1: general (throttle + fp + ADR-023 agreement). starts_at 1h ago.
-- G2: clamp-expired case (expires_at < starts_at).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('61300000-0000-0000-0000-000000000001','c1300000-0000-0000-0000-0000000000cc','a1300000-0000-0000-0000-0000000000aa',
     'S013 G1', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL),
    ('62300000-0000-0000-0000-000000000002','c1300000-0000-0000-0000-0000000000cc','a1300000-0000-0000-0000-0000000000aa',
     'S013 G2', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL);

-- =====================================================================
-- [1] check_in PIN throttle — 10 wrong PINs empty, 11th (correct) -> ZK423
-- =====================================================================
-- Live token on G1; organiser session PIN 135790.
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c130000-0000-0000-0000-000000000101','61300000-0000-0000-0000-000000000001',
     'a1300000-0000-0000-0000-0000000000aa','a1300000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'a1c10000-0000-0000-0000-000000000101');

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a13a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT public.create_scanner_session('61300000-0000-0000-0000-000000000001','135790');
RESET ROLE;

SET LOCAL ROLE anon;
DO $$
DECLARE i INT; v_rows INT; v_tid UUID;
BEGIN
    -- 10 wrong PINs: each denied by EMPTY result, NO raise (under threshold).
    FOR i IN 1..10 LOOP
        SELECT count(*) INTO v_rows
          FROM public.check_in_ticket('a1c10000-0000-0000-0000-000000000101','000000');
        IF v_rows <> 0 THEN
            RAISE EXCEPTION '[FAIL][1] wrong PIN attempt % returned % rows (want 0/empty)', i, v_rows;
        END IF;
    END LOOP;

    -- 11th WRONG attempt -> the wrong-guess rate is now locked out (ZK423).
    BEGIN
        PERFORM public.check_in_ticket('a1c10000-0000-0000-0000-000000000101','000000');
        RAISE EXCEPTION '[FAIL][1] 11th wrong attempt was NOT locked out (no ZK423)';
    EXCEPTION
        WHEN sqlstate 'ZK423' THEN NULL;  -- expected: wrong-guess lockout
    END;

    -- ANTI-DoS (zuka-security HIGH): a CORRECT PIN still checks in DESPITE the
    -- wrong-burst lockout — a wrong-PIN flood can never deny entry to a
    -- legitimate operator. PIN-first guarantees this.
    SELECT ticket_id INTO v_tid
      FROM public.check_in_ticket('a1c10000-0000-0000-0000-000000000101','135790');
    IF v_tid <> '7c130000-0000-0000-0000-000000000101' THEN
        RAISE EXCEPTION '[FAIL][1] correct PIN DENIED during wrong-burst lockout (got %) — denial-of-entry!', v_tid;
    END IF;
    RAISE NOTICE '[PASS][1] check_in: wrong guesses locked (ZK423), correct-PIN entry never blocked (anti-DoS)';
END $$;
RESET ROLE;

-- =====================================================================
-- [2] ADR-014 auto-clear — age the window, wrong attempts are allowed again
-- =====================================================================
-- (as postgres) simulate the 10-min window rolling off, then a fresh live token.
UPDATE public.scanner_pin_attempt
   SET attempted_at = now() - interval '20 minutes'
 WHERE throttle_key = '61300000-0000-0000-0000-000000000001';

INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c130000-0000-0000-0000-000000000102','61300000-0000-0000-0000-000000000001',
     'a1300000-0000-0000-0000-0000000000aa','a1300000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'a1c10000-0000-0000-0000-000000000102');

SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    -- window cleared: a wrong attempt is admitted-to-try again (EMPTY, not ZK423).
    SELECT count(*) INTO v_rows
      FROM public.check_in_ticket('a1c10000-0000-0000-0000-000000000102','000000');
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][2] post-clear wrong attempt returned % rows', v_rows;
    END IF;
    RAISE NOTICE '[PASS][2] ADR-014 auto-clear: aged window re-admits attempts, no human action';
EXCEPTION WHEN sqlstate 'ZK423' THEN
    RAISE EXCEPTION '[FAIL][2] still locked after window roll-off (auto-clear failed — looks like revocation)';
END $$;
RESET ROLE;

-- =====================================================================
-- [3] download PIN throttle — 6th attempt -> ZK423 (fresh session, 5/10min)
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a13a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s013.dsid',
    public.create_scanner_session('61300000-0000-0000-0000-000000000001','246800')::text, true);
RESET ROLE;

SET LOCAL ROLE anon;
DO $$
DECLARE i INT; v_rows INT; v_locked BOOLEAN := false;
BEGIN
    -- 5 wrong PINs -> EMPTY (under threshold)
    FOR i IN 1..5 LOOP
        SELECT count(*) INTO v_rows
          FROM public.download_scanner_manifest(current_setting('s013.dsid')::uuid, '999999');
        IF v_rows <> 0 THEN
            RAISE EXCEPTION '[FAIL][3] download wrong PIN attempt % returned rows', i;
        END IF;
    END LOOP;
    -- 6th attempt with the CORRECT PIN must ALSO be refused (ZK423): a locked
    -- session halts evaluation of EVERY guess, incl. the winning one — THIS is
    -- the brute-force bound on the authority set (R006-F1/R012-F2). If the
    -- correct PIN downloaded here, the guard would be cosmetic (S013-F0).
    BEGIN
        PERFORM public.download_scanner_manifest(current_setting('s013.dsid')::uuid, '246800');
        RAISE EXCEPTION '[FAIL][3] correct PIN EVALUATED during lockout — brute-force guard defeated (R006-F1 open)';
    EXCEPTION WHEN sqlstate 'ZK423' THEN v_locked := true;
    END;
    IF NOT v_locked THEN
        RAISE EXCEPTION '[FAIL][3] no ZK423 on locked download';
    END IF;
    RAISE NOTICE '[PASS][3] download assert-before-crypt: locked session refuses even the correct PIN (evaluation halted)';
END $$;
RESET ROLE;

-- =====================================================================
-- [4] sync PIN throttle — 6th attempt -> ZK423 (fresh session, 5/10min)
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a13a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s013.ssid',
    public.create_scanner_session('61300000-0000-0000-0000-000000000001','864200')::text, true);
RESET ROLE;

SET LOCAL ROLE anon;
DO $$
DECLARE i INT; v_rows INT; v_locked BOOLEAN := false;
    c_batch CONSTANT JSONB := '[{"qr_token":"a1c10000-0000-0000-0000-000000000999","scanned_at":"2026-07-04T12:00:00Z","local_result":"ADMITTED"}]'::jsonb;
BEGIN
    FOR i IN 1..5 LOOP
        SELECT count(*) INTO v_rows
          FROM public.sync_offline_scans(current_setting('s013.ssid')::uuid, '999999', c_batch);
        IF v_rows <> 0 THEN
            RAISE EXCEPTION '[FAIL][4] sync wrong PIN attempt % returned rows', i;
        END IF;
    END LOOP;
    -- 6th attempt with the CORRECT PIN must ALSO be refused (ZK423): a locked
    -- session halts evaluation, bounding sync-injection brute-force (S013-F0).
    BEGIN
        PERFORM public.sync_offline_scans(current_setting('s013.ssid')::uuid, '864200', c_batch);
        RAISE EXCEPTION '[FAIL][4] correct PIN EVALUATED during lockout — brute-force guard defeated';
    EXCEPTION WHEN sqlstate 'ZK423' THEN v_locked := true;
    END;
    IF NOT v_locked THEN
        RAISE EXCEPTION '[FAIL][4] no ZK423 on locked sync';
    END IF;
    RAISE NOTICE '[PASS][4] sync assert-before-crypt: locked session refuses even the correct PIN';
END $$;
RESET ROLE;

-- =====================================================================
-- [5] real-key-only — wrong PIN on a NON-existent session writes NO telemetry
-- =====================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    -- Random (non-existent) session-id + arbitrary PIN -> deny by empty result.
    SELECT count(*) INTO v_rows
      FROM public.download_scanner_manifest('deadbeef-0000-0000-0000-00000000dead'::uuid, '111111');
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][5] random session-id returned % rows (want 0)', v_rows;
    END IF;
END $$;
RESET ROLE;
DO $$
DECLARE v_cnt INT;
BEGIN
    -- No throttle row should exist for the bogus key.
    SELECT count(*) INTO v_cnt FROM public.scanner_pin_attempt
     WHERE throttle_key = 'deadbeef-0000-0000-0000-00000000dead';
    IF v_cnt <> 0 THEN
        RAISE EXCEPTION '[FAIL][5] random session-id wrote % telemetry rows (want 0)', v_cnt;
    END IF;
    RAISE NOTICE '[PASS][5] real-key-only: random session-id spray writes no telemetry';
END $$;

-- =====================================================================
-- [6] scanned_at clamp on admit — back-dated -> redeemed_at >= starts_at
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c130000-0000-0000-0000-000000000106','61300000-0000-0000-0000-000000000001',
     'a1300000-0000-0000-0000-0000000000aa','a1300000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'a1c10000-0000-0000-0000-000000000106');

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a13a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s013.clampsid',
    public.create_scanner_session('61300000-0000-0000-0000-000000000001','112233')::text, true);
RESET ROLE;

SET LOCAL ROLE anon;
DO $$
DECLARE v_res public.sync_result;
BEGIN
    SELECT result INTO v_res FROM public.sync_offline_scans(
        current_setting('s013.clampsid')::uuid, '112233',
        '[{"qr_token":"a1c10000-0000-0000-0000-000000000106","scanned_at":"2000-01-01T00:00:00Z","local_result":"ADMITTED"}]'::jsonb);
    IF v_res <> 'CONFIRMED' THEN
        RAISE EXCEPTION '[FAIL][6] expected CONFIRMED, got %', v_res;
    END IF;
END $$;
RESET ROLE;
DO $$
DECLARE v_redeemed TIMESTAMPTZ; v_starts TIMESTAMPTZ;
BEGIN
    SELECT redeemed_at INTO v_redeemed FROM public.ticket WHERE id='7c130000-0000-0000-0000-000000000106';
    SELECT starts_at   INTO v_starts   FROM public.gathering WHERE id='61300000-0000-0000-0000-000000000001';
    IF v_redeemed < v_starts OR v_redeemed > now() THEN
        RAISE EXCEPTION '[FAIL][6] redeemed_at % not clamped to [starts=%, now] (year-2000 leaked)', v_redeemed, v_starts;
    END IF;
    RAISE NOTICE '[PASS][6] back-dated scanned_at clamped to >= starts_at (redeemed_at=%)', v_redeemed;
END $$;

-- =====================================================================
-- [7] clamp feeds the expiry decision — back-dated cannot admit an expired token
-- =====================================================================
-- G2 ticket: expires_at BEFORE starts_at, so any in-window (clamped) scan is
-- past expiry. A back-dated scanned_at must NOT sneak it in.
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token, expires_at)
VALUES
    ('7c230000-0000-0000-0000-000000000207','62300000-0000-0000-0000-000000000002',
     'a1300000-0000-0000-0000-0000000000aa','a1300000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'a2c30000-0000-0000-0000-000000000207',
     now() - interval '90 minutes');   -- expired before starts_at (now-1h)

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a13a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s013.expsid',
    public.create_scanner_session('62300000-0000-0000-0000-000000000002','445566')::text, true);
RESET ROLE;

SET LOCAL ROLE anon;
DO $$
DECLARE v_res public.sync_result; v_det JSONB;
BEGIN
    SELECT result, details INTO v_res, v_det FROM public.sync_offline_scans(
        current_setting('s013.expsid')::uuid, '445566',
        '[{"qr_token":"a2c30000-0000-0000-0000-000000000207","scanned_at":"2000-01-01T00:00:00Z","local_result":"ADMITTED"}]'::jsonb);
    IF v_res <> 'INVALID_STATE' OR v_det->>'reason' <> 'expired' THEN
        RAISE EXCEPTION '[FAIL][7] back-dated expired token got %/% (want INVALID_STATE/expired)', v_res, v_det;
    END IF;
    RAISE NOTICE '[PASS][7] clamp feeds expiry: back-dated scan cannot admit an expired token';
END $$;
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.ticket WHERE id='7c230000-0000-0000-0000-000000000207';
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][7] expired token was admitted (status %)', v_status;
    END IF;
END $$;

-- =====================================================================
-- [8] offline_scan_log stores fp; casing-variant re-scan -> DUPLICATE
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c130000-0000-0000-0000-000000000108','61300000-0000-0000-0000-000000000001',
     'a1300000-0000-0000-0000-0000000000aa','a1300000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'a1c10000-0000-0000-0000-000000000108');

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a13a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s013.fpsid',
    public.create_scanner_session('61300000-0000-0000-0000-000000000001','778899')::text, true);
RESET ROLE;

SET LOCAL ROLE anon;
DO $$
DECLARE v1 public.sync_result; v2 public.sync_result;
BEGIN
    -- first scan: lowercase -> CONFIRMED
    SELECT result INTO v1 FROM public.sync_offline_scans(
        current_setting('s013.fpsid')::uuid, '778899',
        '[{"qr_token":"a1c10000-0000-0000-0000-000000000108","scanned_at":"2026-07-04T12:00:00Z","local_result":"ADMITTED"}]'::jsonb);
    -- second scan: SAME token UPPER-CASED -> must be DUPLICATE (fp-normalised)
    SELECT result INTO v2 FROM public.sync_offline_scans(
        current_setting('s013.fpsid')::uuid, '778899',
        '[{"qr_token":"A1C10000-0000-0000-0000-000000000108","scanned_at":"2026-07-04T12:00:05Z","local_result":"ADMITTED"}]'::jsonb);
    IF v1 <> 'CONFIRMED' OR v2 <> 'DUPLICATE' THEN
        RAISE EXCEPTION '[FAIL][8] first=% second=% (want CONFIRMED/DUPLICATE via fp)', v1, v2;
    END IF;
    RAISE NOTICE '[PASS][8] casing-variant re-scan -> DUPLICATE (fp-based disambiguation)';
END $$;
RESET ROLE;
DO $$
DECLARE v_raw INT; v_fp TEXT; v_expect TEXT;
BEGIN
    -- no raw token column exists anymore; fp is stored + matches ADR-023 formula
    SELECT count(*) INTO v_raw FROM information_schema.columns
     WHERE table_schema='public' AND table_name='offline_scan_log' AND column_name='qr_token';
    IF v_raw <> 0 THEN
        RAISE EXCEPTION '[FAIL][8] offline_scan_log still has a raw qr_token column';
    END IF;
    v_expect := encode(digest('a1c10000-0000-0000-0000-000000000108','sha256'),'hex');
    SELECT qr_token_fp INTO v_fp FROM public.offline_scan_log
     WHERE scanner_session_id = current_setting('s013.fpsid')::uuid AND server_result='CONFIRMED' LIMIT 1;
    IF v_fp IS DISTINCT FROM v_expect THEN
        RAISE EXCEPTION '[FAIL][8] stored fp % <> expected ADR-023 fp %', v_fp, v_expect;
    END IF;
    RAISE NOTICE '[PASS][8] raw token column gone; offline_scan_log stores the ADR-023 fp';
END $$;

-- =====================================================================
-- [9] ADR-023 3-site fp agreement — generate == check_in == sync
-- =====================================================================
-- One token flows ISSUED -> (generate: fp in ticket_hashes) -> (check_in: fp in
-- redeemed_token_fp) -> (sync of same token: fp in offline_scan_log). All three
-- must equal the reference fp.
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c130000-0000-0000-0000-000000000109','61300000-0000-0000-0000-000000000001',
     'a1300000-0000-0000-0000-0000000000aa','a1300000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'a1c10000-0000-0000-0000-000000000109');

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a13a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s013.agsid',
    public.create_scanner_session('61300000-0000-0000-0000-000000000001','101010')::text, true);
-- generate manifest from ISSUED tokens (fp lands in ticket_hashes[])
SELECT public.generate_scanner_manifest(
    '61300000-0000-0000-0000-000000000001', current_setting('s013.agsid')::uuid, 100, 0.001);
RESET ROLE;

DO $$
DECLARE
    v_ref     TEXT := encode(digest('a1c10000-0000-0000-0000-000000000109','sha256'),'hex');
    v_in_gen  BOOLEAN;
    v_ci_fp   TEXT;
    v_sync_fp TEXT;
BEGIN
    -- generate site
    SELECT v_ref = ANY(ticket_hashes) INTO v_in_gen
      FROM public.scanner_manifest WHERE scanner_session_id = current_setting('s013.agsid')::uuid;
    IF NOT v_in_gen THEN
        RAISE EXCEPTION '[FAIL][9] generate fp not in ticket_hashes[] (ADR-023 drift)';
    END IF;

    -- check_in site (online)
    PERFORM public.check_in_ticket('a1c10000-0000-0000-0000-000000000109','101010');
    SELECT redeemed_token_fp INTO v_ci_fp FROM public.ticket WHERE id='7c130000-0000-0000-0000-000000000109';
    IF v_ci_fp IS DISTINCT FROM v_ref THEN
        RAISE EXCEPTION '[FAIL][9] check_in fp % <> reference % (ADR-023 drift)', v_ci_fp, v_ref;
    END IF;
END $$;

-- sync site: the same (now redeemed) token synced -> ALREADY_IN; log fp == ref
SET LOCAL ROLE anon;
DO $$
DECLARE v_res public.sync_result;
BEGIN
    SELECT result INTO v_res FROM public.sync_offline_scans(
        current_setting('s013.agsid')::uuid, '101010',
        '[{"qr_token":"a1c10000-0000-0000-0000-000000000109","scanned_at":"2026-07-04T12:00:00Z","local_result":"ADMITTED"}]'::jsonb);
    IF v_res <> 'ALREADY_IN' THEN
        RAISE EXCEPTION '[FAIL][9] sync of redeemed token got % (want ALREADY_IN)', v_res;
    END IF;
END $$;
RESET ROLE;
DO $$
DECLARE v_ref TEXT := encode(digest('a1c10000-0000-0000-0000-000000000109','sha256'),'hex'); v_sync_fp TEXT;
BEGIN
    SELECT qr_token_fp INTO v_sync_fp FROM public.offline_scan_log
     WHERE scanner_session_id = current_setting('s013.agsid')::uuid
       AND server_result='ALREADY_IN' LIMIT 1;
    IF v_sync_fp IS DISTINCT FROM v_ref THEN
        RAISE EXCEPTION '[FAIL][9] sync fp % <> reference % (ADR-023 drift)', v_sync_fp, v_ref;
    END IF;
    RAISE NOTICE '[PASS][9] ADR-023 fp identical across generate / check_in / sync';
END $$;

-- =====================================================================
-- [10] bcrypt cost bump — new session hash is cost-10
-- =====================================================================
DO $$
DECLARE v_hash TEXT;
BEGIN
    SELECT pin_hash INTO v_hash FROM public.scanner_session
     WHERE id = current_setting('s013.agsid')::uuid;
    IF v_hash !~ '^\$2[aby]\$10\$' THEN
        RAISE EXCEPTION '[FAIL][10] pin_hash not cost-10 bcrypt: %', left(v_hash, 7);
    END IF;
    RAISE NOTICE '[PASS][10] operator PIN stored at bcrypt cost 10 (%)', left(v_hash, 7);
END $$;

-- =====================================================================
-- [11] non-regression — correct-PIN check_in still works (happy path untouched)
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c130000-0000-0000-0000-000000000111','61300000-0000-0000-0000-000000000001',
     'a1300000-0000-0000-0000-0000000000aa','a1300000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'a1c10000-0000-0000-0000-000000000111');

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a13a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT public.create_scanner_session('61300000-0000-0000-0000-000000000001','131313');
RESET ROLE;

SET LOCAL ROLE anon;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT ticket_id INTO v_tid
      FROM public.check_in_ticket('a1c10000-0000-0000-0000-000000000111','131313');
    IF v_tid <> '7c130000-0000-0000-0000-000000000111' THEN
        RAISE EXCEPTION '[FAIL][11] correct-PIN check_in did not admit (got %)', v_tid;
    END IF;
    RAISE NOTICE '[PASS][11] correct-PIN check_in unaffected by the throttle';
END $$;
RESET ROLE;

DO $$ BEGIN RAISE NOTICE '===== S013 SUITE PASSED (11 hard-fail assertions) ====='; END $$;

ROLLBACK;
