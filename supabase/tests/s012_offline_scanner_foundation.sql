-- =====================================================================
-- S012 (offline-scanner-foundation) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260703100000_qr_token_rotation.sql       (Prerequisite C2)
--   20260703100001_scanner_manifest.sql        (tables + RLS)
--   20260703100002_fn_scanner_manifest.sql      (RPCs)
-- Design authority: docs/fable-analysis/08_scanner_pro_deep_analysis.md,
--                   docs/architecture/ADR-023.md (frozen hashing contract).
--
-- Posture: demo-skeptic (S010+ convention). Every assertion RAISE EXCEPTIONs
-- on failure so a broken invariant aborts the script with a non-zero exit.
-- RLS/grants tested by simulated caller identity, not by reading policy SQL.
--
-- Assertions:
--   [1]  confirm_ticket_payment() rotates qr_token on the ISSUED transition
--        (live before/after; new token present, differs from old)
--   [2]  check_in_ticket() nulls qr_token AND sets redeemed_token_fp =
--        sha256(old token), atomically (live before/after)
--   [3]  Bloom math: generate(n=1000,p=0.001) -> bloom_m=14378, bloom_k=10,
--        octet_length(bloom_filter)=1798 (doc 08 §7)
--   [4]  Bloom zero false-negatives: every real ISSUED token reports present
--   [5]  Bloom empirical false-positive rate over 5000 non-members < 0.01
--        (a correct filter gives ~0.001; a broken one gives far more)
--   [6]  FAIL-SECURE: a Bloom-positive non-member is REJECTED by the exact
--        ticket_hashes[] check (Bloom is a pre-filter, not the authority)
--   [7]  download_scanner_manifest(): valid PIN returns a cacheable manifest
--        (bloom bytes + m + k + hashes + capacity + validity); wrong PIN ->
--        EMPTY result (denied, S013 deny-by-return contract)
--   [8]  sync CONFIRMED — ISSUED token admitted, transitioned CHECKED_IN
--   [9]  sync DUPLICATE — same token twice in a batch (first wins)
--   [10] sync ALREADY_IN — token checked in ONLINE first, then synced
--   [11] sync INVALID_STATE — non-ISSUED ticket (still holding a token)
--   [12] sync TOKEN_NOT_FOUND — token resolves to no real ticket
--   [13] Capacity overrun TOLERATED + surfaced — admission beyond the cached
--        snapshot returns CONFIRMED and is flagged (not dropped, not blocked)
--   [14] Grants: generate anon=F/auth=T; download+sync anon=T/auth=T
--   [15] RLS: organiser SELECTs own manifest + scan log; anon and a
--        non-organiser cannot SELECT either table directly
--   [16] generate_scanner_manifest() by a non-organiser -> insufficient_privilege
--   [17] ABUSE CASE (S013 FLIPPED to hard-fail): PIN brute-force is throttled —
--        after 5 wrong PINs in the window even a correct PIN is locked out (ZK423).
--        Closes R006-F1 / R012-F2.
--   [18] N1 contextual-blind: cross-gathering live token -> TOKEN_NOT_FOUND,
--        foreign ticket untouched (R012 zuka-backend HIGH fix)
--   [19] malformed (non-UUID) token -> TOKEN_NOT_FOUND/malformed_token
--   [20] event trail (ADR-015): offline CONFIRMED emits TicketCheckedIn +
--        AttendanceSeedRecord; generate emits ScannerManifestGenerated
--   [21] cross-batch replay idempotency: re-sync same queue -> DUPLICATE, no
--        double check-in (version bumped once)
--   [22] NULL-capacity gathering never flags overrun (other half of [13])
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
-- digest()/crypt() live in the extensions schema.
--
-- CLEANUP POSTURE: entire suite runs inside ONE ROLLBACK transaction. Temp
-- helper functions (pg_temp.*) and all fixtures are disposed by ROLLBACK.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- ---------------------------------------------------------------------
-- Test-only helpers replicating the ADR-023 client contract (bloom membership
-- + two-stage fail-secure admission). These stand in for the Phase 2 Flutter
-- client so we can prove the manifest is usable exactly as specified.
-- ---------------------------------------------------------------------
CREATE FUNCTION pg_temp.bloom_contains(f bytea, m int, k int, token text)
RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE i int; pos bigint; d bytea; byte int;
BEGIN
    FOR i IN 0..k-1 LOOP
        d := extensions.digest(token || ':' || i::text, 'sha256');
        pos := ((get_byte(d,0)::bigint<<40)|(get_byte(d,1)::bigint<<32)
              |(get_byte(d,2)::bigint<<24)|(get_byte(d,3)::bigint<<16)
              |(get_byte(d,4)::bigint<<8) | get_byte(d,5)::bigint) % m;
        byte := (pos>>3)::int;
        IF (get_byte(f, byte) & (1 << (pos & 7)::int)) = 0 THEN
            RETURN false;
        END IF;
    END LOOP;
    RETURN true;
END $$;

CREATE FUNCTION pg_temp.offline_admit(f bytea, m int, k int, hashes text[], token text)
RETURNS boolean LANGUAGE sql AS $$
    SELECT pg_temp.bloom_contains(f,m,k,token)
       AND (encode(extensions.digest(token,'sha256'),'hex') = ANY(hashes));
$$;

-- =====================================================================
-- FIXTURES
-- =====================================================================
--   auth_a / person_a : organiser A (owns most gatherings)
--   auth_b / person_b : person B (non-organiser, for RLS/authz negatives)
INSERT INTO auth.users (id) VALUES
    ('aaaa0000-0000-0000-0000-00000000000a'),
    ('bbbb0000-0000-0000-0000-00000000000b');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a0000000-0000-0000-0000-0000000000aa','aaaa0000-0000-0000-0000-00000000000a','Org A','+256700000101',true),
    ('b0000000-0000-0000-0000-0000000000bb','bbbb0000-0000-0000-0000-00000000000b','Person B','+256700000102',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c0000000-0000-0000-0000-0000000000cc','Kampala Grounds S012','kampala-s012',true);

-- Gatherings: confirm, checkin/sync, bloom(1000), overrun(cap=1), fail-secure
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('11110000-0000-0000-0000-000000000001','c0000000-0000-0000-0000-0000000000cc','a0000000-0000-0000-0000-0000000000aa',
     'Confirm S012', now()+interval '1h', now()+interval '5h','LIVE',true,'physical',ARRAY['concert'], NULL),
    ('22220000-0000-0000-0000-000000000002','c0000000-0000-0000-0000-0000000000cc','a0000000-0000-0000-0000-0000000000aa',
     'Checkin/Sync S012', now()+interval '1h', now()+interval '5h','LIVE',true,'physical',ARRAY['concert'], NULL),
    ('33330000-0000-0000-0000-000000000003','c0000000-0000-0000-0000-0000000000cc','a0000000-0000-0000-0000-0000000000aa',
     'Bloom S012', now()+interval '1h', now()+interval '5h','LIVE',true,'physical',ARRAY['concert'], NULL),
    ('44440000-0000-0000-0000-000000000004','c0000000-0000-0000-0000-0000000000cc','a0000000-0000-0000-0000-0000000000aa',
     'Overrun S012', now()+interval '1h', now()+interval '5h','LIVE',true,'physical',ARRAY['concert'], 1),
    ('55550000-0000-0000-0000-000000000005','c0000000-0000-0000-0000-0000000000cc','a0000000-0000-0000-0000-0000000000aa',
     'FailSecure S012', now()+interval '1h', now()+interval '5h','LIVE',true,'physical',ARRAY['concert'], NULL);

-- A tier for the confirm gathering (tier_id referenced from ticket attributes)
INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, tickets_sold, is_active)
VALUES ('7ce70000-0000-0000-0000-000000000071', '11110000-0000-0000-0000-000000000001','GA',5000,100,1,true);

-- =====================================================================
-- [1] confirm_ticket_payment rotates qr_token on ISSUED
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token, attributes)
VALUES
    ('7c010000-0000-0000-0000-000000000001','11110000-0000-0000-0000-000000000001',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','PAYMENT_PENDING','purchase',5000,
     'aaaa1111-0000-0000-0000-000000000001',
     jsonb_build_object('tx_ref','S012-TX-1','tier_id','7ce70000-0000-0000-0000-000000000071'));

DO $$
DECLARE v_old UUID; v_new UUID; v_status TEXT;
BEGIN
    SELECT qr_token INTO v_old FROM public.ticket WHERE id='7c010000-0000-0000-0000-000000000001';

    PERFORM public.confirm_ticket_payment('S012-TX-1','flw-1','successful',5000,'UGX');

    SELECT qr_token, status INTO v_new, v_status FROM public.ticket WHERE id='7c010000-0000-0000-0000-000000000001';

    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][1] expected ISSUED, got %', v_status;
    END IF;
    IF v_new IS NULL THEN
        RAISE EXCEPTION '[FAIL][1] qr_token is NULL after ISSUED (should be rotated, not nulled)';
    END IF;
    IF v_new = v_old THEN
        RAISE EXCEPTION '[FAIL][1] qr_token NOT rotated on ISSUED (still %)', v_old;
    END IF;
    RAISE NOTICE '[PASS][1] confirm_ticket_payment rotates qr_token % -> %', v_old, v_new;
END $$;

-- =====================================================================
-- [2] check_in_ticket nulls qr_token + sets redeemed_token_fp = sha256(old)
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c020000-0000-0000-0000-000000000002','22220000-0000-0000-0000-000000000002',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'aaaa2222-0000-0000-0000-000000000002');

-- organiser opens a scanner session (PIN 111111) on the checkin/sync gathering
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaa0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s012.sid',
    public.create_scanner_session('22220000-0000-0000-0000-000000000002','111111')::text, true);
RESET ROLE;

DO $$
DECLARE v_old UUID; v_new UUID; v_fp TEXT; v_expect TEXT;
BEGIN
    SELECT qr_token INTO v_old FROM public.ticket WHERE id='7c020000-0000-0000-0000-000000000002';
    v_expect := encode(extensions.digest(v_old::text,'sha256'),'hex');

    PERFORM public.check_in_ticket(v_old, '111111');

    SELECT qr_token, redeemed_token_fp INTO v_new, v_fp
      FROM public.ticket WHERE id='7c020000-0000-0000-0000-000000000002';

    IF v_new IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][2] qr_token not nulled on check-in (got %)', v_new;
    END IF;
    IF v_fp IS DISTINCT FROM v_expect THEN
        RAISE EXCEPTION '[FAIL][2] redeemed_token_fp mismatch: got %, expected %', v_fp, v_expect;
    END IF;
    RAISE NOTICE '[PASS][2] check_in nulls qr_token and records fp %', v_fp;
END $$;

-- =====================================================================
-- [3][4][5] Bloom math, zero false-negatives, empirical FP rate
-- =====================================================================
-- 1000 ISSUED tickets on the bloom gathering
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
SELECT gen_random_uuid(), '33330000-0000-0000-0000-000000000003',
       'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
       'standard','ISSUED','purchase',5000, gen_random_uuid()
FROM generate_series(1,1000);

-- organiser session + manifest (n=1000, p=0.001)
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaa0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s012.bsid',
    public.create_scanner_session('33330000-0000-0000-0000-000000000003','222222')::text, true);
SELECT public.generate_scanner_manifest(
    '33330000-0000-0000-0000-000000000003', current_setting('s012.bsid')::uuid, 1000, 0.001);
RESET ROLE;

DO $$
DECLARE
    v_m INT; v_k INT; v_bytes INT; v_filter BYTEA; v_hashes TEXT[];
    r RECORD; v_miss INT := 0; v_fp_hits INT := 0; v_trials INT := 5000; v_rate NUMERIC;
    v_tok TEXT;
BEGIN
    SELECT bloom_m, bloom_k, octet_length(bloom_filter), bloom_filter, ticket_hashes
      INTO v_m, v_k, v_bytes, v_filter, v_hashes
      FROM public.scanner_manifest WHERE scanner_session_id = current_setting('s012.bsid')::uuid;

    -- [3] size/params match doc 08 §7 math
    IF v_m <> 14378 OR v_k <> 10 OR v_bytes <> 1798 THEN
        RAISE EXCEPTION '[FAIL][3] bloom params: m=% (exp 14378) k=% (exp 10) bytes=% (exp 1798)', v_m, v_k, v_bytes;
    END IF;
    RAISE NOTICE '[PASS][3] bloom m=% k=% bytes=%', v_m, v_k, v_bytes;

    -- [4] zero false-negatives: every real token is present
    FOR r IN SELECT qr_token::text AS tok FROM public.ticket
              WHERE gathering_id='33330000-0000-0000-0000-000000000003' AND status='ISSUED'
    LOOP
        IF NOT pg_temp.bloom_contains(v_filter, v_m, v_k, r.tok) THEN
            v_miss := v_miss + 1;
        END IF;
    END LOOP;
    IF v_miss <> 0 THEN
        RAISE EXCEPTION '[FAIL][4] Bloom false negatives: % of 1000 real tokens missing', v_miss;
    END IF;
    RAISE NOTICE '[PASS][4] zero false-negatives across 1000 real tokens';

    -- [5] empirical FP rate over random non-members
    FOR i IN 1..v_trials LOOP
        v_tok := gen_random_uuid()::text;  -- overwhelmingly not a member
        IF pg_temp.bloom_contains(v_filter, v_m, v_k, v_tok) THEN
            v_fp_hits := v_fp_hits + 1;
        END IF;
    END LOOP;
    v_rate := v_fp_hits::numeric / v_trials;
    IF v_rate >= 0.01 THEN
        RAISE EXCEPTION '[FAIL][5] empirical FP rate % too high (target ~0.001)', v_rate;
    END IF;
    RAISE NOTICE '[PASS][5] empirical FP rate % over % trials', v_rate, v_trials;
END $$;

-- =====================================================================
-- [6] FAIL-SECURE — Bloom-positive non-member rejected by exact ticket_hashes[]
-- =====================================================================
-- High-FP manifest (p=0.5) so a random non-member is frequently a Bloom hit.
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
SELECT gen_random_uuid(), '55550000-0000-0000-0000-000000000005',
       'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
       'standard','ISSUED','purchase',5000, gen_random_uuid()
FROM generate_series(1,4);

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaa0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s012.fsid',
    public.create_scanner_session('55550000-0000-0000-0000-000000000005','333333')::text, true);
SELECT public.generate_scanner_manifest(
    '55550000-0000-0000-0000-000000000005', current_setting('s012.fsid')::uuid, 4, 0.5);
RESET ROLE;

DO $$
DECLARE
    v_m INT; v_k INT; v_filter BYTEA; v_hashes TEXT[];
    v_tok TEXT; v_found_fp BOOLEAN := false; i INT;
BEGIN
    SELECT bloom_m, bloom_k, bloom_filter, ticket_hashes
      INTO v_m, v_k, v_filter, v_hashes
      FROM public.scanner_manifest WHERE scanner_session_id = current_setting('s012.fsid')::uuid;

    FOR i IN 1..2000 LOOP
        v_tok := gen_random_uuid()::text;
        -- a Bloom-positive non-member (not in the exact authority set)
        IF pg_temp.bloom_contains(v_filter, v_m, v_k, v_tok)
           AND NOT (encode(extensions.digest(v_tok,'sha256'),'hex') = ANY(v_hashes)) THEN
            v_found_fp := true;
            -- the whole point: fail-secure admission must REJECT it
            IF pg_temp.offline_admit(v_filter, v_m, v_k, v_hashes, v_tok) THEN
                RAISE EXCEPTION '[FAIL][6] Bloom-positive non-member ADMITTED offline (token %) — not fail-secure', v_tok;
            END IF;
            EXIT;
        END IF;
    END LOOP;

    IF NOT v_found_fp THEN
        RAISE EXCEPTION '[FAIL][6] inconclusive: no Bloom false positive found in 2000 tries (raise p or trials)';
    END IF;
    RAISE NOTICE '[PASS][6] fail-secure: a Bloom-positive non-member is rejected by ticket_hashes[]';
END $$;

-- =====================================================================
-- [7] download_scanner_manifest: valid PIN returns cacheable shape; wrong PIN denied
-- =====================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE v_m INT; v_k INT; v_bytes INT; v_hashes INT; v_cap INT; v_valid TIMESTAMPTZ;
BEGIN
    SELECT bloom_m, bloom_k, octet_length(bloom_filter), array_length(ticket_hashes,1),
           capacity_snapshot, valid_until
      INTO v_m, v_k, v_bytes, v_hashes, v_cap, v_valid
      FROM public.download_scanner_manifest(current_setting('s012.bsid')::uuid, '222222');

    IF v_m <> 14378 OR v_k <> 10 OR v_bytes <> 1798 OR v_hashes <> 1000 OR v_valid IS NULL THEN
        RAISE EXCEPTION '[FAIL][7] download shape wrong: m=% k=% bytes=% hashes=% valid=%',
            v_m, v_k, v_bytes, v_hashes, v_valid;
    END IF;
    RAISE NOTICE '[PASS][7] download returns cacheable manifest (m=% k=% bytes=% hashes=%)', v_m, v_k, v_bytes, v_hashes;
END $$;

DO $$
DECLARE v_rows INT;
BEGIN
    -- S013 contract: wrong PIN denies by EMPTY result (the throttle needs the
    -- wrong-PIN path to commit a recorded failure — trap #3), not a raise.
    SELECT count(*) INTO v_rows
      FROM public.download_scanner_manifest(current_setting('s012.bsid')::uuid, '000000');
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][7] wrong PIN returned % rows (want 0/denied, S013 contract)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][7] wrong PIN -> empty result (denied, S013 deny-by-return)';
END $$;
RESET ROLE;

-- =====================================================================
-- [8][9][12] sync CONFIRMED / DUPLICATE / TOKEN_NOT_FOUND (one batch)
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c080000-0000-0000-0000-000000000008','22220000-0000-0000-0000-000000000002',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'aaaa8888-0000-0000-0000-000000000008');

SET LOCAL ROLE anon;
DO $$
DECLARE r RECORD; v_confirmed INT:=0; v_dup INT:=0; v_nf INT:=0;
BEGIN
    FOR r IN SELECT * FROM public.sync_offline_scans(
        current_setting('s012.sid')::uuid, '111111',
        '[{"qr_token":"aaaa8888-0000-0000-0000-000000000008","scanned_at":"2026-07-03T18:00:00Z","local_result":"ADMITTED"},
          {"qr_token":"aaaa8888-0000-0000-0000-000000000008","scanned_at":"2026-07-03T18:00:01Z","local_result":"ADMITTED"},
          {"qr_token":"deadbeef-0000-0000-0000-00000000dead","scanned_at":"2026-07-03T18:00:02Z","local_result":"ADMITTED"}]'::jsonb)
    LOOP
        IF r.result='CONFIRMED' THEN v_confirmed:=v_confirmed+1; END IF;
        IF r.result='DUPLICATE' THEN v_dup:=v_dup+1; END IF;
        IF r.result='TOKEN_NOT_FOUND' THEN v_nf:=v_nf+1; END IF;
    END LOOP;

    IF v_confirmed<>1 OR v_dup<>1 OR v_nf<>1 THEN
        RAISE EXCEPTION '[FAIL][8/9/12] confirmed=% dup=% not_found=% (want 1/1/1)', v_confirmed, v_dup, v_nf;
    END IF;
    RAISE NOTICE '[PASS][9][12] DUPLICATE + TOKEN_NOT_FOUND resolved (1 CONFIRMED)';
END $$;
RESET ROLE;

-- Verify the CONFIRMED ticket actually transitioned (checked as owner, not anon)
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.ticket WHERE id='7c080000-0000-0000-0000-000000000008';
    IF v_status<>'CHECKED_IN' THEN
        RAISE EXCEPTION '[FAIL][8] confirmed ticket not CHECKED_IN (got %)', v_status;
    END IF;
    RAISE NOTICE '[PASS][8] offline CONFIRMED ticket transitioned to CHECKED_IN';
END $$;

-- =====================================================================
-- [10] sync ALREADY_IN — ticket checked in ONLINE first, then synced offline
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c100000-0000-0000-0000-000000000010','22220000-0000-0000-0000-000000000002',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'aaaa1010-0000-0000-0000-000000000010');

DO $$
DECLARE v_old UUID; v_res public.sync_result;
BEGIN
    SELECT qr_token INTO v_old FROM public.ticket WHERE id='7c100000-0000-0000-0000-000000000010';
    -- online check-in (nulls token, sets fp)
    PERFORM public.check_in_ticket(v_old, '111111');
    -- now an offline scan of the SAME (old) token arrives at sync
    SELECT result INTO v_res FROM public.sync_offline_scans(
        current_setting('s012.sid')::uuid, '111111',
        jsonb_build_array(jsonb_build_object('qr_token', v_old::text,
            'scanned_at','2026-07-03T18:05:00Z','local_result','ADMITTED')));
    IF v_res <> 'ALREADY_IN' THEN
        RAISE EXCEPTION '[FAIL][10] expected ALREADY_IN, got %', v_res;
    END IF;
    RAISE NOTICE '[PASS][10] online-checked-in token synced -> ALREADY_IN';
END $$;

-- =====================================================================
-- [11] sync INVALID_STATE — non-ISSUED ticket that still holds a token
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c110000-0000-0000-0000-000000000011','22220000-0000-0000-0000-000000000002',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','REFUNDED','purchase',5000,'aaaa1111-0000-0000-0000-000000000011');

DO $$
DECLARE v_res public.sync_result; v_det JSONB;
BEGIN
    SELECT result, details INTO v_res, v_det FROM public.sync_offline_scans(
        current_setting('s012.sid')::uuid, '111111',
        '[{"qr_token":"aaaa1111-0000-0000-0000-000000000011","scanned_at":"2026-07-03T18:06:00Z","local_result":"ADMITTED"}]'::jsonb);
    IF v_res <> 'INVALID_STATE' OR v_det->>'ticket_status' <> 'REFUNDED' THEN
        RAISE EXCEPTION '[FAIL][11] expected INVALID_STATE/REFUNDED, got %/%', v_res, v_det;
    END IF;
    RAISE NOTICE '[PASS][11] non-ISSUED token synced -> INVALID_STATE (%)', v_det->>'ticket_status';
END $$;

-- =====================================================================
-- [13] Capacity overrun TOLERATED + surfaced
-- =====================================================================
-- overrun gathering has max_capacity=1; give it 2 ISSUED tickets + manifest
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c130000-0000-0000-0000-000000000131','44440000-0000-0000-0000-000000000004',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'aaaa1313-0000-0000-0000-000000000131'),
    ('7c130000-0000-0000-0000-000000000132','44440000-0000-0000-0000-000000000004',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'aaaa1313-0000-0000-0000-000000000132');

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaa0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s012.osid',
    public.create_scanner_session('44440000-0000-0000-0000-000000000004','444444')::text, true);
SELECT public.generate_scanner_manifest(
    '44440000-0000-0000-0000-000000000004', current_setting('s012.osid')::uuid, 100, 0.001);
RESET ROLE;

SET LOCAL ROLE anon;
DO $$
DECLARE r RECORD; v_confirmed INT:=0; v_overrun INT:=0;
BEGIN
    FOR r IN SELECT * FROM public.sync_offline_scans(
        current_setting('s012.osid')::uuid, '444444',
        '[{"qr_token":"aaaa1313-0000-0000-0000-000000000131","scanned_at":"2026-07-03T18:10:00Z","local_result":"ADMITTED"},
          {"qr_token":"aaaa1313-0000-0000-0000-000000000132","scanned_at":"2026-07-03T18:10:01Z","local_result":"ADMITTED"}]'::jsonb)
    LOOP
        IF r.result='CONFIRMED' THEN v_confirmed:=v_confirmed+1; END IF;
        IF (r.details->>'capacity_overrun')::boolean THEN v_overrun:=v_overrun+1; END IF;
    END LOOP;

    -- BOTH admitted despite capacity=1 (tolerated), and the 2nd is surfaced
    IF v_confirmed <> 2 THEN
        RAISE EXCEPTION '[FAIL][13] overrun blocked admission: confirmed=% (want 2)', v_confirmed;
    END IF;
    IF v_overrun < 1 THEN
        RAISE EXCEPTION '[FAIL][13] capacity overrun not surfaced (overrun flags=%)', v_overrun;
    END IF;
    RAISE NOTICE '[PASS][13] overrun tolerated (2 admitted, cap=1) and surfaced';
END $$;
RESET ROLE;

-- =====================================================================
-- [14] Grants
-- =====================================================================
DO $$
DECLARE g_anon BOOL; g_auth BOOL; d_anon BOOL; d_auth BOOL; s_anon BOOL; s_auth BOOL;
BEGIN
    g_anon := has_function_privilege('anon',
        'public.generate_scanner_manifest(uuid,uuid,integer,numeric,integer)','EXECUTE');
    g_auth := has_function_privilege('authenticated',
        'public.generate_scanner_manifest(uuid,uuid,integer,numeric,integer)','EXECUTE');
    d_anon := has_function_privilege('anon','public.download_scanner_manifest(uuid,text)','EXECUTE');
    d_auth := has_function_privilege('authenticated','public.download_scanner_manifest(uuid,text)','EXECUTE');
    s_anon := has_function_privilege('anon','public.sync_offline_scans(uuid,text,jsonb)','EXECUTE');
    s_auth := has_function_privilege('authenticated','public.sync_offline_scans(uuid,text,jsonb)','EXECUTE');

    IF g_anon OR NOT g_auth THEN
        RAISE EXCEPTION '[FAIL][14] generate grants wrong: anon=% auth=%', g_anon, g_auth;
    END IF;
    IF NOT (d_anon AND d_auth AND s_anon AND s_auth) THEN
        RAISE EXCEPTION '[FAIL][14] download/sync grants wrong: d(%,%) s(%,%)', d_anon,d_auth,s_anon,s_auth;
    END IF;
    RAISE NOTICE '[PASS][14] grants correct (generate=organiser-only; download/sync=anon+auth)';
END $$;

-- =====================================================================
-- [15] RLS — organiser sees own; anon + non-organiser cannot
-- =====================================================================
-- organiser A
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaa0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_m INT; v_l INT;
BEGIN
    SELECT count(*) INTO v_m FROM public.scanner_manifest;
    SELECT count(*) INTO v_l FROM public.offline_scan_log;
    IF v_m < 1 OR v_l < 1 THEN
        RAISE EXCEPTION '[FAIL][15] organiser sees manifests=% logs=% (expected >=1 each)', v_m, v_l;
    END IF;
    RAISE NOTICE '[PASS][15a] organiser sees own manifests=% logs=%', v_m, v_l;
END $$;
RESET ROLE;

-- non-organiser B
SET LOCAL "request.jwt.claim.sub" TO 'bbbb0000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_m INT; v_l INT;
BEGIN
    SELECT count(*) INTO v_m FROM public.scanner_manifest;
    SELECT count(*) INTO v_l FROM public.offline_scan_log;
    IF v_m <> 0 OR v_l <> 0 THEN
        RAISE EXCEPTION '[FAIL][15] non-organiser B sees manifests=% logs=% (must be 0)', v_m, v_l;
    END IF;
    RAISE NOTICE '[PASS][15b] non-organiser sees zero manifests/logs';
END $$;
RESET ROLE;

-- anon: has no SELECT privilege on either table at all (REVOKE ALL) — a direct
-- read is denied before RLS is even consulted.
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM 1 FROM public.scanner_manifest;
    RAISE EXCEPTION '[FAIL][15c] anon could read scanner_manifest';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][15c-manifest] anon read denied (no privilege)';
END $$;
DO $$
BEGIN
    PERFORM 1 FROM public.offline_scan_log;
    RAISE EXCEPTION '[FAIL][15c] anon could read offline_scan_log';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][15c-log] anon read denied (no privilege)';
END $$;
RESET ROLE;

-- =====================================================================
-- [16] generate by non-organiser -> insufficient_privilege
-- =====================================================================
SET LOCAL "request.jwt.claim.sub" TO 'bbbb0000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.generate_scanner_manifest(
        '33330000-0000-0000-0000-000000000003', current_setting('s012.bsid')::uuid, 1000, 0.001);
    RAISE EXCEPTION '[FAIL][16] non-organiser generate did NOT raise';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][16] non-organiser generate -> insufficient_privilege';
END $$;
RESET ROLE;

-- =====================================================================
-- [17] ABUSE CASE — PIN brute-force lockout (S013 FLIPPED from founder-waived).
--      R006-F1 / R012-F2: the un-metered 6-digit PIN over the manifest authority
--      set is now throttled (shared velocity/lockout primitive, S010 pattern).
--      This test HARD-FAILS: after N wrong PINs in the window the endpoint DENIES
--      even a CORRECT PIN (SQLSTATE ZK423) — the brute-force gap is closed.
--
--      Fresh session (not s012.bsid, which [7] already logged a failure against)
--      for a deterministic 5/10min threshold. Under-threshold wrong PINs deny by
--      empty result; the 6th (correct) attempt is locked out.
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaa0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT set_config('s012.locksid',
    public.create_scanner_session('33330000-0000-0000-0000-000000000003','272727')::text, true);
RESET ROLE;

SET LOCAL ROLE anon;
DO $$
DECLARE i INT; v_rows INT; v_locked BOOLEAN := false;
BEGIN
    -- 5 wrong PINs: each denied by EMPTY result (no raise, under threshold).
    FOR i IN 1..5 LOOP
        SELECT count(*) INTO v_rows
          FROM public.download_scanner_manifest(current_setting('s012.locksid')::uuid, '999999');
        IF v_rows <> 0 THEN
            RAISE EXCEPTION '[FAIL][17] wrong PIN attempt % returned % rows (want 0)', i, v_rows;
        END IF;
    END LOOP;

    -- 6th attempt with the CORRECT PIN must be REFUSED (ZK423): download is
    -- assert-before-crypt, so a locked session halts evaluation of every guess —
    -- incl. the winning one. THIS is the brute-force bound on the authority set.
    -- If the correct PIN returned the manifest here, the guard would be cosmetic
    -- (S013-F0).
    BEGIN
        PERFORM public.download_scanner_manifest(current_setting('s012.locksid')::uuid, '272727');
        RAISE EXCEPTION '[FAIL][17] correct PIN EVALUATED after 5 wrong — brute-force NOT bounded (R006-F1 open)';
    EXCEPTION WHEN sqlstate 'ZK423' THEN v_locked := true;
    END;
    IF NOT v_locked THEN
        RAISE EXCEPTION '[FAIL][17] no lockout on download';
    END IF;
    RAISE NOTICE '[PASS][17] download brute-force LOCKED — ZK423 halts evaluation incl. correct PIN — R006-F1/R012-F2 closed';
END $$;
RESET ROLE;

-- =====================================================================
-- [18] N1 (contextual-blind): a live ISSUED token from ANOTHER gathering,
--      synced against this session, must NOT be admitted — TOKEN_NOT_FOUND,
--      and the foreign ticket is left untouched (not burned/mis-attributed).
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c180000-0000-0000-0000-000000000018','11110000-0000-0000-0000-000000000001',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'aaaa1818-0000-0000-0000-000000000018');

SET LOCAL ROLE anon;
DO $$
DECLARE v_res public.sync_result;
BEGIN
    -- s012.sid is a session for gathering 22220000; token belongs to 11110000
    SELECT result INTO v_res FROM public.sync_offline_scans(
        current_setting('s012.sid')::uuid, '111111',
        jsonb_build_array(jsonb_build_object('qr_token','aaaa1818-0000-0000-0000-000000000018',
            'scanned_at','2026-07-03T18:20:00Z','local_result','ADMITTED')));
    IF v_res <> 'TOKEN_NOT_FOUND' THEN
        RAISE EXCEPTION '[FAIL][18] cross-gathering token got % (want TOKEN_NOT_FOUND)', v_res;
    END IF;
END $$;
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.ticket WHERE id='7c180000-0000-0000-0000-000000000018';
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][18] foreign ticket was burned by cross-gathering sync (status %)', v_status;
    END IF;
    RAISE NOTICE '[PASS][18] cross-gathering token -> TOKEN_NOT_FOUND; foreign ticket untouched (contextual-blind)';
END $$;

-- =====================================================================
-- [19] Malformed (non-UUID) token -> TOKEN_NOT_FOUND / malformed_token
-- =====================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE v_res public.sync_result; v_det JSONB;
BEGIN
    SELECT result, details INTO v_res, v_det FROM public.sync_offline_scans(
        current_setting('s012.sid')::uuid, '111111',
        '[{"qr_token":"not-a-uuid","scanned_at":"2026-07-03T18:21:00Z","local_result":"ADMITTED"}]'::jsonb);
    IF v_res <> 'TOKEN_NOT_FOUND' OR v_det->>'reason' <> 'malformed_token' THEN
        RAISE EXCEPTION '[FAIL][19] malformed token got %/%', v_res, v_det;
    END IF;
    RAISE NOTICE '[PASS][19] malformed token -> TOKEN_NOT_FOUND (malformed_token)';
END $$;
RESET ROLE;

-- =====================================================================
-- [20] Event trail (ADR-015): offline CONFIRMED emits TicketCheckedIn +
--      AttendanceSeedRecord (rpc:sync_offline_scans); generate emits
--      ScannerManifestGenerated.
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c200000-0000-0000-0000-000000000020','22220000-0000-0000-0000-000000000002',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'aaaa2020-0000-0000-0000-000000000020');

SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM 1 FROM public.sync_offline_scans(
        current_setting('s012.sid')::uuid, '111111',
        jsonb_build_array(jsonb_build_object('qr_token','aaaa2020-0000-0000-0000-000000000020',
            'scanned_at','2026-07-03T18:22:00Z','local_result','ADMITTED')));
END $$;
RESET ROLE;
DO $$
DECLARE v_ci INT; v_seed INT; v_mani INT;
BEGIN
    SELECT count(*) INTO v_ci FROM public.domain_events
     WHERE aggregate_id='7c200000-0000-0000-0000-000000000020'
       AND event_type='TicketCheckedIn' AND metadata->>'source'='rpc:sync_offline_scans';
    SELECT count(*) INTO v_seed FROM public.domain_events
     WHERE aggregate_id='7c200000-0000-0000-0000-000000000020'
       AND event_type='AttendanceSeedRecord' AND metadata->>'source'='rpc:sync_offline_scans';
    SELECT count(*) INTO v_mani FROM public.domain_events WHERE event_type='ScannerManifestGenerated';
    IF v_ci <> 1 OR v_seed <> 1 OR v_mani < 1 THEN
        RAISE EXCEPTION '[FAIL][20] events checkedin=% seed=% manifest=% (want 1/1/>=1)', v_ci, v_seed, v_mani;
    END IF;
    RAISE NOTICE '[PASS][20] offline CONFIRMED emits TicketCheckedIn+AttendanceSeedRecord; generate emits ScannerManifestGenerated';
END $$;

-- =====================================================================
-- [21] Cross-batch replay idempotency — re-syncing the SAME queue in a second
--      call -> DUPLICATE, and NO double check-in (version bumped exactly once).
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c210000-0000-0000-0000-000000000021','22220000-0000-0000-0000-000000000002',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'aaaa2121-0000-0000-0000-000000000021');

SET LOCAL ROLE anon;
DO $$
DECLARE v1 public.sync_result; v2 public.sync_result; v_batch JSONB;
BEGIN
    v_batch := jsonb_build_array(jsonb_build_object('qr_token','aaaa2121-0000-0000-0000-000000000021',
        'scanned_at','2026-07-03T18:23:00Z','local_result','ADMITTED'));
    SELECT result INTO v1 FROM public.sync_offline_scans(current_setting('s012.sid')::uuid, '111111', v_batch);
    SELECT result INTO v2 FROM public.sync_offline_scans(current_setting('s012.sid')::uuid, '111111', v_batch);
    IF v1 <> 'CONFIRMED' OR v2 <> 'DUPLICATE' THEN
        RAISE EXCEPTION '[FAIL][21] first=% second=% (want CONFIRMED/DUPLICATE)', v1, v2;
    END IF;
END $$;
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_ver INT;
BEGIN
    SELECT status, version INTO v_status, v_ver FROM public.ticket WHERE id='7c210000-0000-0000-0000-000000000021';
    IF v_status <> 'CHECKED_IN' OR v_ver <> 2 THEN
        RAISE EXCEPTION '[FAIL][21] status=% version=% (want CHECKED_IN / 2 — no double check-in)', v_status, v_ver;
    END IF;
    RAISE NOTICE '[PASS][21] cross-batch replay -> DUPLICATE, no double check-in (version=2)';
END $$;

-- =====================================================================
-- [22] NULL-capacity gathering never flags overrun (the other half of [13])
-- =====================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c220000-0000-0000-0000-000000000022','22220000-0000-0000-0000-000000000002',
     'a0000000-0000-0000-0000-0000000000aa','a0000000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'aaaa2323-0000-0000-0000-000000000023');

SET LOCAL ROLE anon;
DO $$
DECLARE v_res public.sync_result; v_det JSONB;
BEGIN
    -- gathering 22220000 has max_capacity NULL and no manifest for this session
    -- => capacity_snapshot NULL => overrun guard must never fire.
    SELECT result, details INTO v_res, v_det FROM public.sync_offline_scans(
        current_setting('s012.sid')::uuid, '111111',
        jsonb_build_array(jsonb_build_object('qr_token','aaaa2323-0000-0000-0000-000000000023',
            'scanned_at','2026-07-03T18:24:00Z','local_result','ADMITTED')));
    IF v_res <> 'CONFIRMED' THEN
        RAISE EXCEPTION '[FAIL][22] want CONFIRMED got %', v_res;
    END IF;
    IF v_det IS NOT NULL AND (v_det->>'capacity_overrun') IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][22] NULL-capacity wrongly flagged overrun: %', v_det;
    END IF;
    RAISE NOTICE '[PASS][22] NULL-capacity gathering admits with no overrun flag';
END $$;
RESET ROLE;

DO $$ BEGIN RAISE NOTICE '===== S012 SUITE PASSED (22 hard-fail asserts; [17] flipped to lockout) ====='; END $$;

ROLLBACK;
