-- =====================================================================
-- S081 — person_device_key registration verification suite
-- =====================================================================
-- Migration under test: 20260723130000_person_device_key.sql
-- Target: postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Invariants (PASS = NOTICE; FAIL RAISEs → non-zero exit):
--   [1]  ACL real: register_device_key / revoke_device_key — anon=f, authenticated=t.
--   [2]  anon ROLE denied register (insufficient_privilege).
--   [3]  no-auth caller (auth.uid() NULL) rejected.
--   [4]  Table ACL (trap 1): authenticated SELECT-only, no client writes; anon none.
--   [5]  RLS enabled.
--   [6]  CONDITION 1 — NO secret/private column; device_public_key is bytea.
--   [7]  Happy path: register a valid key → exactly one owner-bound row, pubkey stored.
--   [8]  Idempotent (same person): re-register same key → same id, still one row.
--   [9]  Cross-person reject: a DIFFERENT person registering the same key → unique_violation;
--        the original owner keeps it.
--   [10] Invalid pubkey (not 64 hex) → check_violation, no row.
--   [11] Per-person cap: registering 6 keys leaves exactly 5 (oldest evicted).
--   [12] revoke: owner deletes own key (true, then false); a non-owner cannot delete it.
--   [13] RLS owner-scoping: authenticated ROLE sub=U1 sees only P1's keys.
--   [14] DPPA erasure: person_id FK is ON DELETE CASCADE.
--
-- auth.uid() = current_setting('request.jwt.claim.sub', true)::uuid. Functional cases run as
-- postgres (BYPASSRLS) with the sub GUC set; ACL/RLS behaviour asserted under SET LOCAL ROLE.
-- One transaction, ROLLED BACK.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

INSERT INTO auth.users (id) VALUES
    ('c0000081-0001-0001-0001-000000000001'),
    ('c0000081-0002-0002-0002-000000000002');
INSERT INTO public.person (id, display_name, auth_user_id) VALUES
    ('d0000081-0001-0001-0001-000000000001', 'Device Tester 1', 'c0000081-0001-0001-0001-000000000001'),
    ('d0000081-0002-0002-0002-000000000002', 'Device Tester 2', 'c0000081-0002-0002-0002-000000000002');

-- A valid Ed25519 public key (RFC 8032 §7.1 Test 2). K-cap-* below need only pass the 64-hex/32-byte
-- format checks (curve validity is enforced at verify time, not registration).
\set K1 '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c'

-- [1] ACL real
DO $$
BEGIN
    IF has_function_privilege('anon','public.register_device_key(text,text)','EXECUTE')
       OR has_function_privilege('anon','public.revoke_device_key(uuid)','EXECUTE') THEN
        RAISE EXCEPTION '[1][FAIL] anon has EXECUTE on a device-key RPC';
    END IF;
    IF NOT has_function_privilege('authenticated','public.register_device_key(text,text)','EXECUTE')
       OR NOT has_function_privilege('authenticated','public.revoke_device_key(uuid)','EXECUTE') THEN
        RAISE EXCEPTION '[1][FAIL] authenticated lacks EXECUTE on a device-key RPC';
    END IF;
    RAISE NOTICE '[PASS][1] RPC ACL: anon=false, authenticated=true';
END $$;

-- [2] anon ROLE denied
RESET ROLE; SELECT set_config('request.jwt.claim.sub', NULL, true); SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.register_device_key(repeat('a1',32), 'android');
    RAISE EXCEPTION '[2][FAIL] anon called register_device_key';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE '[PASS][2] anon denied EXECUTE';
          WHEN OTHERS THEN RAISE EXCEPTION '[2][FAIL] wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;
RESET ROLE;

-- [3] no-auth caller rejected
SELECT set_config('request.jwt.claim.sub', NULL, true);
DO $$
BEGIN
    PERFORM public.register_device_key(repeat('a1',32), 'android');
    RAISE EXCEPTION '[3][FAIL] no-auth caller not rejected';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE '[PASS][3] no-auth rejected';
          WHEN OTHERS THEN RAISE EXCEPTION '[3][FAIL] wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;

-- [4] table ACL
DO $$
BEGIN
    IF has_table_privilege('anon','public.person_device_key','SELECT') THEN
        RAISE EXCEPTION '[4][FAIL] anon can SELECT person_device_key';
    END IF;
    IF has_table_privilege('authenticated','public.person_device_key','INSERT')
       OR has_table_privilege('authenticated','public.person_device_key','UPDATE')
       OR has_table_privilege('authenticated','public.person_device_key','DELETE') THEN
        RAISE EXCEPTION '[4][FAIL] authenticated holds a direct write grant';
    END IF;
    IF NOT has_table_privilege('authenticated','public.person_device_key','SELECT') THEN
        RAISE EXCEPTION '[4][FAIL] authenticated lacks SELECT';
    END IF;
    RAISE NOTICE '[PASS][4] table ACL: authenticated SELECT-only, no client writes';
END $$;

-- [5] RLS enabled
DO $$
BEGIN
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.person_device_key'::regclass) THEN
        RAISE EXCEPTION '[5][FAIL] RLS not enabled';
    END IF;
    RAISE NOTICE '[PASS][5] RLS enabled';
END $$;

-- [6] CONDITION 1 — no secret column; device_public_key is bytea
DO $$
DECLARE v_secret INT; v_type TEXT;
BEGIN
    SELECT count(*) INTO v_secret FROM information_schema.columns
     WHERE table_schema='public' AND table_name='person_device_key'
       AND (column_name ~* 'secret' OR column_name ~* 'private' OR column_name ~* '(^|_)priv');
    IF v_secret <> 0 THEN RAISE EXCEPTION '[6][FAIL] a secret/private column exists (%)', v_secret; END IF;
    SELECT data_type INTO v_type FROM information_schema.columns
     WHERE table_schema='public' AND table_name='person_device_key' AND column_name='device_public_key';
    IF v_type <> 'bytea' THEN RAISE EXCEPTION '[6][FAIL] device_public_key is % not bytea', v_type; END IF;
    RAISE NOTICE '[PASS][6] no secret column; device_public_key is bytea (public keys only)';
END $$;

-- [7] happy path (as P1)
SET LOCAL "request.jwt.claim.sub" TO 'c0000081-0001-0001-0001-000000000001';
DO $$
DECLARE v_id UUID; v_cnt INT; v_stored BYTEA;
BEGIN
    v_id := public.register_device_key('3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c','ios');
    IF v_id IS NULL THEN RAISE EXCEPTION '[7][FAIL] register returned NULL'; END IF;
    SELECT count(*) INTO v_cnt FROM public.person_device_key
     WHERE person_id='d0000081-0001-0001-0001-000000000001';
    IF v_cnt <> 1 THEN RAISE EXCEPTION '[7][FAIL] expected 1 key for P1, got %', v_cnt; END IF;
    SELECT device_public_key INTO v_stored FROM public.person_device_key WHERE id = v_id;
    IF v_stored <> decode('3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c','hex') THEN
        RAISE EXCEPTION '[7][FAIL] stored pubkey mismatch';
    END IF;
    RAISE NOTICE '[PASS][7] registered one owner-bound key, pubkey stored';
END $$;

-- [8] idempotent same-person
SET LOCAL "request.jwt.claim.sub" TO 'c0000081-0001-0001-0001-000000000001';
DO $$
DECLARE v_first UUID; v_second UUID; v_cnt INT;
BEGIN
    SELECT id INTO v_first FROM public.person_device_key WHERE person_id='d0000081-0001-0001-0001-000000000001';
    v_second := public.register_device_key('3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c','ios');
    IF v_second <> v_first THEN RAISE EXCEPTION '[8][FAIL] re-register changed id'; END IF;
    SELECT count(*) INTO v_cnt FROM public.person_device_key WHERE person_id='d0000081-0001-0001-0001-000000000001';
    IF v_cnt <> 1 THEN RAISE EXCEPTION '[8][FAIL] idempotency broke — % rows', v_cnt; END IF;
    RAISE NOTICE '[PASS][8] idempotent: same id, one row';
END $$;

-- [9] cross-person reject (P2 registers P1's key)
SET LOCAL "request.jwt.claim.sub" TO 'c0000081-0002-0002-0002-000000000002';
DO $$
DECLARE v_owner UUID;
BEGIN
    PERFORM public.register_device_key('3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c','android');
    RAISE EXCEPTION '[9][FAIL] cross-person registration succeeded';
EXCEPTION
    WHEN unique_violation THEN
        SELECT person_id INTO v_owner FROM public.person_device_key
         WHERE device_public_key=decode('3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c','hex');
        IF v_owner <> 'd0000081-0001-0001-0001-000000000001' THEN
            RAISE EXCEPTION '[9][FAIL] key changed owner';
        END IF;
        RAISE NOTICE '[PASS][9] cross-person registration rejected; original owner keeps the key';
    WHEN OTHERS THEN RAISE EXCEPTION '[9][FAIL] wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;

-- [10] invalid pubkey
SET LOCAL "request.jwt.claim.sub" TO 'c0000081-0001-0001-0001-000000000001';
DO $$
BEGIN
    PERFORM public.register_device_key('deadbeef','android');  -- not 64 hex
    RAISE EXCEPTION '[10][FAIL] short pubkey accepted';
EXCEPTION WHEN check_violation THEN RAISE NOTICE '[PASS][10] invalid pubkey rejected';
          WHEN OTHERS THEN RAISE EXCEPTION '[10][FAIL] wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;

-- [11] per-person cap (register 6 → 5 remain). P1 already holds K1; add 5 more distinct.
SET LOCAL "request.jwt.claim.sub" TO 'c0000081-0001-0001-0001-000000000001';
DO $$
DECLARE v_cnt INT; v_k1_present INT;
BEGIN
    PERFORM public.register_device_key(repeat('a1',32),'android');
    PERFORM public.register_device_key(repeat('a2',32),'android');
    PERFORM public.register_device_key(repeat('a3',32),'android');
    PERFORM public.register_device_key(repeat('a4',32),'android');
    PERFORM public.register_device_key(repeat('a5',32),'android');  -- 6th → evict oldest (K1)
    SELECT count(*) INTO v_cnt FROM public.person_device_key WHERE person_id='d0000081-0001-0001-0001-000000000001';
    IF v_cnt <> 5 THEN RAISE EXCEPTION '[11][FAIL] cap not enforced — % rows', v_cnt; END IF;
    SELECT count(*) INTO v_k1_present FROM public.person_device_key
     WHERE person_id='d0000081-0001-0001-0001-000000000001'
       AND device_public_key=decode('3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c','hex');
    IF v_k1_present <> 0 THEN RAISE EXCEPTION '[11][FAIL] oldest key not evicted'; END IF;
    RAISE NOTICE '[PASS][11] per-person cap = 5, oldest evicted';
END $$;

-- [12] revoke: owner deletes own (true→false); non-owner cannot
SET LOCAL "request.jwt.claim.sub" TO 'c0000081-0001-0001-0001-000000000001';
DO $$
DECLARE v_id UUID; v_r1 BOOLEAN; v_r2 BOOLEAN; v_rnon BOOLEAN; v_still INT;
BEGIN
    SELECT id INTO v_id FROM public.person_device_key
     WHERE person_id='d0000081-0001-0001-0001-000000000001' ORDER BY last_seen_at DESC LIMIT 1;
    -- non-owner P2 attempts first
    PERFORM set_config('request.jwt.claim.sub','c0000081-0002-0002-0002-000000000002', true);
    v_rnon := public.revoke_device_key(v_id);
    SELECT count(*) INTO v_still FROM public.person_device_key WHERE id=v_id;
    IF v_rnon <> false OR v_still <> 1 THEN RAISE EXCEPTION '[12][FAIL] non-owner revoked another''s key'; END IF;
    -- owner P1 revokes
    PERFORM set_config('request.jwt.claim.sub','c0000081-0001-0001-0001-000000000001', true);
    v_r1 := public.revoke_device_key(v_id);
    v_r2 := public.revoke_device_key(v_id);
    IF v_r1 <> true OR v_r2 <> false THEN RAISE EXCEPTION '[12][FAIL] owner revoke not idempotent-true-then-false'; END IF;
    RAISE NOTICE '[PASS][12] revoke: owner-only, true then false';
END $$;

-- [13] RLS owner-scoping (register a key for P2, then read as authenticated ROLE sub=U1)
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'c0000081-0002-0002-0002-000000000002';
SELECT public.register_device_key(repeat('b9',32),'ios');
SET LOCAL "request.jwt.claim.sub" TO 'c0000081-0001-0001-0001-000000000001';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_vis INT; v_foreign INT;
BEGIN
    SELECT count(*) INTO v_vis FROM public.person_device_key;
    SELECT count(*) INTO v_foreign FROM public.person_device_key WHERE person_id='d0000081-0002-0002-0002-000000000002';
    IF v_foreign <> 0 THEN RAISE EXCEPTION '[13][FAIL] RLS leak — U1 sees P2''s keys'; END IF;
    IF v_vis = 0 THEN RAISE EXCEPTION '[13][FAIL] U1 sees none of its own keys'; END IF;
    RAISE NOTICE '[PASS][13] RLS owner-scoping: U1 sees only its own keys (% rows)', v_vis;
END $$;
RESET ROLE;

-- [14] DPPA cascade
DO $$
DECLARE v_del "char";
BEGIN
    SELECT confdeltype INTO v_del FROM pg_constraint
     WHERE conrelid='public.person_device_key'::regclass AND contype='f'
       AND confrelid='public.person'::regclass;
    IF v_del IS DISTINCT FROM 'c' THEN RAISE EXCEPTION '[14][FAIL] person_id FK not ON DELETE CASCADE (%)', v_del; END IF;
    RAISE NOTICE '[PASS][14] person_id FK ON DELETE CASCADE';
END $$;

ROLLBACK;
\echo 'S081 person_device_key suite: all assertions passed (rolled back).'
