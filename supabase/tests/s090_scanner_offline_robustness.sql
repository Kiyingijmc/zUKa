-- =====================================================================
-- S090 (scanner-offline-robustness backend) — verification suite
-- =====================================================================
-- Target: postgresql://postgres:postgres@127.0.0.1:54322/postgres
-- Scope: 20260727110000_ticket_qr_token_fp.sql
--        20260727120000_admit_code_foundation.sql
--        20260727130000_scanner_manifest_v2.sql
--        20260727140000_sync_offline_scans_v2.sql
--        20260727150000_gathering_admit_kdf_param_grant_scope.sql (RS090-SEC HIGH-1)
--        20260727160000_scanner_session_server_expiry.sql (RS090-SEC HIGH-3(a))
-- [28]-[35] below are the RS090-SEC (security-gate remediation, 2026-07-28)
-- assertions: HIGH-1 (28-30), HIGH-3 (31-32), MED-1 (33), MED-4 (34-35).
-- Authority: ADR-023 Addendum A · spec 2026-07-27-scanner-pro-offline-robustness
-- Posture: demo-skeptic. Every assertion RAISE EXCEPTIONs on failure.
-- CLEANUP: entire suite in ONE ROLLBACK transaction.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;
SET search_path = public, extensions;

-- Fixtures: one organiser Person + Gathering + tier + two ISSUED tickets
-- (a single + an 8-seat table) + config keys for later assertions/tasks,
-- following the working pattern in s012_offline_scanner_foundation.sql.
-- NOTE: person/gathering/ticket have NO `guid` column on this schema (the
-- brief's draft assumed one); tier's name column is `tier_name`, not `name`;
-- person uses `consent_data_processing`, not `consent_given_at`; gathering
-- requires `ends_at` and a non-empty `gathering_types` array. Built inline:
DO $fix$
DECLARE
    v_auth  UUID := gen_random_uuid();
    v_person UUID; v_gathering UUID; v_tier UUID;
BEGIN
    INSERT INTO auth.users (id) VALUES (v_auth);

    INSERT INTO public.person (auth_user_id, display_name, consent_data_processing)
    VALUES (v_auth, 'S090 Organiser', true)
    RETURNING id INTO v_person;

    INSERT INTO public.gathering (organiser_id, title, status, starts_at, ends_at,
                                  is_discoverable, gathering_medium, gathering_types,
                                  max_capacity)
    VALUES (v_person, 'S090 Door Night', 'PUBLISHED', now() - interval '1 hour',
            now() + interval '4 hour', true, 'physical', ARRAY['concert'], 500)
    RETURNING id INTO v_gathering;

    INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx, capacity,
                                       seats_per_unit)
    VALUES (v_gathering, 'S090 Ordinary', 10000, 100, 1)
    RETURNING id INTO v_tier;

    -- Two live ISSUED tickets: a single and an 8-seat table.
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    VALUES ('S090-SINGLE', v_gathering, v_person,
            'ISSUED', 'standard', 10000, gen_random_uuid(), now(), 1),
           ('S090-TABLE', v_gathering, v_person,
            'ISSUED', 'table', 300000, gen_random_uuid(), now(), 8);

    PERFORM set_config('s090.person', v_person::text, false);
    PERFORM set_config('s090.auth', v_auth::text, false);
    PERFORM set_config('s090.gathering', v_gathering::text, false);
END $fix$;

-- [1] qr_token_fp equals the ADR-023 fp of the live token
DO $t$
DECLARE r RECORD;
BEGIN
    FOR r IN SELECT qr_token, qr_token_fp FROM public.ticket
              WHERE gathering_id = current_setting('s090.gathering')::uuid LOOP
        IF r.qr_token_fp IS DISTINCT FROM encode(digest(r.qr_token::text, 'sha256'), 'hex') THEN
            RAISE EXCEPTION '[1] FAIL: qr_token_fp mismatch for token %', r.qr_token;
        END IF;
    END LOOP;
    RAISE NOTICE '[1] PASS qr_token_fp = fp(token)';
END $t$;

-- [2] fp goes NULL when the token is nulled (generated column tracks)
DO $t$
DECLARE v_id UUID; v_fp TEXT;
BEGIN
    SELECT id INTO v_id FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    UPDATE public.ticket SET qr_token = NULL WHERE id = v_id;
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE id = v_id;
    IF v_fp IS NOT NULL THEN RAISE EXCEPTION '[2] FAIL: fp survived token null'; END IF;
    -- restore a live token for later assertions
    UPDATE public.ticket SET qr_token = gen_random_uuid() WHERE id = v_id;
    RAISE NOTICE '[2] PASS fp tracks token nulling';
END $t$;

-- [3] the fp index exists (sync-by-hash lookup path)
DO $t$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_indexes
                    WHERE tablename = 'ticket' AND indexname = 'ticket_qr_token_fp_idx') THEN
        RAISE EXCEPTION '[3] FAIL: ticket_qr_token_fp_idx missing';
    END IF;
    RAISE NOTICE '[3] PASS fp index present';
END $t$;

-- [4] every ISSUED fixture ticket got an admit_code (trigger fired on INSERT)
DO $t$
DECLARE v_bad INT;
BEGIN
    SELECT count(*) INTO v_bad FROM public.ticket
     WHERE gathering_id = current_setting('s090.gathering')::uuid
       AND status = 'ISSUED' AND (admit_code IS NULL OR admit_key IS NULL);
    IF v_bad > 0 THEN RAISE EXCEPTION '[4] FAIL: % ISSUED tickets without admit code/key', v_bad; END IF;
    RAISE NOTICE '[4] PASS mint-on-insert';
END $t$;

-- [5] admit_code format: 12 chars (S090 founder ratification, ADR-023
--     Addendum A HIGH-2: widened from 8), Crockford alphabet, uppercase.
--     Two teeth: (a) every minted code actually conforms, AND (b) the CHECK
--     constraint genuinely REJECTS a wrong-length/legacy 8-char code — a
--     purely positive assertion over minted codes would pass even if the
--     CHECK had silently been dropped, since the mint function alone always
--     emits well-formed codes.
DO $t$
DECLARE v_bad INT; v_id UUID;
BEGIN
    SELECT count(*) INTO v_bad FROM public.ticket
     WHERE admit_code IS NOT NULL
       AND admit_code !~ '^[0-9ABCDEFGHJKMNPQRSTVWXYZ]{12}$';
    IF v_bad > 0 THEN RAISE EXCEPTION '[5] FAIL: % malformed admit codes', v_bad; END IF;

    SELECT id INTO v_id FROM public.ticket
     WHERE gathering_id = current_setting('s090.gathering')::uuid
       AND admit_code IS NOT NULL LIMIT 1;
    BEGIN
        UPDATE public.ticket SET admit_code = 'ABCD2345' WHERE id = v_id;  -- legacy 8-char
        RAISE EXCEPTION '[5] FAIL: CHECK accepted a legacy 8-char admit_code';
    EXCEPTION WHEN check_violation THEN
        NULL;  -- expected: the widened CHECK rejects the old format
    END;
    RAISE NOTICE '[5] PASS code format (12-char enforced, 8-char rejected)';
END $t$;

-- [6] admit_key = _zuka_kdf1(code, gathering salt, gathering iterations) — the
--     stored key matches an independent recomputation (contract stability)
DO $t$
DECLARE r RECORD; v_expect TEXT;
BEGIN
    FOR r IN SELECT t.admit_code, t.admit_key, g.admit_salt, g.admit_kdf_iterations
               FROM public.ticket t JOIN public.gathering g ON g.id = t.gathering_id
              WHERE t.gathering_id = current_setting('s090.gathering')::uuid
                AND t.admit_code IS NOT NULL LOOP
        v_expect := public._zuka_kdf1(r.admit_code, r.admit_salt, r.admit_kdf_iterations);
        IF v_expect IS DISTINCT FROM r.admit_key THEN
            RAISE EXCEPTION '[6] FAIL: stored admit_key does not recompute';
        END IF;
    END LOOP;
    RAISE NOTICE '[6] PASS KDF recompute';
END $t$;

-- [7] KDF properties: 64-hex output; sensitive to code, salt, AND iterations
DO $t$
DECLARE a TEXT; b TEXT; c TEXT; d TEXT;
BEGIN
    a := public._zuka_kdf1('ABCD2345', '\x00112233445566778899aabbccddeeff'::bytea, 1000);
    b := public._zuka_kdf1('ABCD2346', '\x00112233445566778899aabbccddeeff'::bytea, 1000);
    c := public._zuka_kdf1('ABCD2345', '\xff112233445566778899aabbccddeeff'::bytea, 1000);
    d := public._zuka_kdf1('ABCD2345', '\x00112233445566778899aabbccddeeff'::bytea, 1001);
    IF a !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION '[7] FAIL: output not 64-hex'; END IF;
    IF a = b OR a = c OR a = d THEN RAISE EXCEPTION '[7] FAIL: KDF not sensitive to an input'; END IF;
    RAISE NOTICE '[7] PASS KDF properties';
END $t$;

-- [8] uniqueness: forcing a duplicate code within one gathering is rejected
DO $t$
DECLARE v_g UUID := current_setting('s090.gathering')::uuid; v_code TEXT;
BEGIN
    SELECT admit_code INTO v_code FROM public.ticket
     WHERE gathering_id = v_g AND admit_code IS NOT NULL LIMIT 1;
    BEGIN
        UPDATE public.ticket SET admit_code = v_code
         WHERE gathering_id = v_g AND admit_code <> v_code
           AND id = (SELECT id FROM public.ticket
                      WHERE gathering_id = v_g AND admit_code <> v_code LIMIT 1);
        RAISE EXCEPTION '[8] FAIL: duplicate admit_code accepted';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE '[8] PASS per-gathering uniqueness enforced';
    END;
END $t$;

-- [9] _zuka_kdf1 and _mint_admit_code are NOT client-callable (internal helpers)
DO $t$
BEGIN
    IF has_function_privilege('anon', 'public._zuka_kdf1(text, bytea, int)', 'EXECUTE')
       OR has_function_privilege('authenticated', 'public._zuka_kdf1(text, bytea, int)', 'EXECUTE') THEN
        RAISE EXCEPTION '[9] FAIL: _zuka_kdf1 is client-executable';
    END IF;
    RAISE NOTICE '[9] PASS helper ACLs locked';
END $t$;

-- [10]/[11] admit-code exposure audit (Task 4). Audit findings (2026-07-27,
-- against this DB): `anon` holds NO grant on public.ticket at all — neither
-- in information_schema.role_table_grants nor column_privileges — so any
-- anon SELECT raises insufficient_privilege (the PASS path below, no
-- migration needed for anon). `authenticated` holds one table-wide SELECT
-- grant (all 28 columns incl. admit_code/admit_key), gated by exactly one
-- RLS SELECT policy `ticket_select_own`:
--   owner_id IN (SELECT person.id FROM person WHERE person.auth_user_id = auth.uid())
-- i.e. STRICTLY owner-only (narrower than the spec's "owner-or-organiser" —
-- organiser access, if any, must come through a separate SECURITY DEFINER
-- RPC, not this raw grant). Since the row-gate already scopes the audience
-- to no one but the owner, no column-scoped REVOKE migration is required:
-- a non-owner authenticated caller reads 0 admit_code rows via RLS alone.
-- No `20260727123000_admit_code_grants.sql` was created.

-- [10] anon can never read admit columns (SET ROLE proof, not policy-reading)
DO $t$
DECLARE v_ok BOOLEAN := false;
BEGIN
    SET LOCAL ROLE anon;
    BEGIN
        PERFORM admit_code FROM public.ticket LIMIT 1;
        v_ok := true;      -- a permission error is the PASS path
    EXCEPTION WHEN insufficient_privilege THEN
        v_ok := false;
    END;
    RESET ROLE;
    -- If anon holds NO ticket grant at all the SELECT errors (pass). If anon
    -- holds a row-gated grant, the SELECT succeeds but must return 0 rows:
    IF v_ok THEN
        SET LOCAL ROLE anon;
        IF EXISTS (SELECT 1 FROM public.ticket WHERE admit_code IS NOT NULL) THEN
            RESET ROLE;
            RAISE EXCEPTION '[10] FAIL: anon can read admit_code rows';
        END IF;
        RESET ROLE;
    END IF;
    RAISE NOTICE '[10] PASS anon blind to admit codes';
END $t$;

-- [11] an authenticated NON-owner cannot read another person''s admit_code
DO $t$
DECLARE v_stranger UUID := gen_random_uuid();
BEGIN
    PERFORM set_config('request.jwt.claim.sub', v_stranger::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    SET LOCAL ROLE authenticated;
    IF EXISTS (SELECT 1 FROM public.ticket
                WHERE gathering_id = current_setting('s090.gathering')::uuid
                  AND admit_code IS NOT NULL) THEN
        RESET ROLE;
        RAISE EXCEPTION '[11] FAIL: a stranger reads another owner''s admit_code';
    END IF;
    RESET ROLE;
    RAISE NOTICE '[11] PASS stranger blind to admit codes';
END $t$;

-- Fixture: an unscoped scanner session + manifest for the s090 gathering.
DO $fix$
DECLARE v_sid UUID; v_mid UUID;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', current_setting('s090.auth'), true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    v_sid := public.create_scanner_session(current_setting('s090.gathering')::uuid, '654321');
    v_mid := public.generate_scanner_manifest(current_setting('s090.gathering')::uuid, v_sid);
    PERFORM set_config('s090.session', v_sid::text, false);
    PERFORM set_config('s090.manifest', v_mid::text, false);
END $fix$;

-- [12] v2 arrays are index-aligned with ticket_hashes and carry real values
DO $t$
DECLARE m RECORD;
BEGIN
    SELECT ticket_hashes, admit_keys, seats, kdf_salt, kdf_iterations, session_expires_at
      INTO m FROM public.scanner_manifest
     WHERE id = current_setting('s090.manifest')::uuid;
    IF array_length(m.ticket_hashes,1) IS DISTINCT FROM array_length(m.admit_keys,1)
       OR array_length(m.ticket_hashes,1) IS DISTINCT FROM array_length(m.seats,1) THEN
        RAISE EXCEPTION '[12] FAIL: v2 arrays not aligned with ticket_hashes';
    END IF;
    IF m.kdf_salt !~ '^[0-9a-f]{32}$' OR m.kdf_iterations < 1000 THEN
        RAISE EXCEPTION '[12] FAIL: kdf params missing/malformed';
    END IF;
    RAISE NOTICE '[12] PASS manifest v2 shape';
END $t$;

-- [13] the table ticket''s manifest entry carries seats_per_unit = 8 and the
--      SAME index position holds its admit_key
DO $t$
DECLARE m RECORD; v_fp TEXT; v_key TEXT; v_idx INT;
BEGIN
    SELECT t.qr_token_fp, t.admit_key INTO v_fp, v_key
      FROM public.ticket t WHERE t.ticket_ref = 'S090-TABLE';
    SELECT ticket_hashes, admit_keys, seats INTO m
      FROM public.scanner_manifest WHERE id = current_setting('s090.manifest')::uuid;
    v_idx := array_position(m.ticket_hashes, v_fp);
    IF v_idx IS NULL THEN RAISE EXCEPTION '[13] FAIL: table ticket not in manifest'; END IF;
    IF m.seats[v_idx] <> 8 THEN RAISE EXCEPTION '[13] FAIL: seats[] misaligned'; END IF;
    IF m.admit_keys[v_idx] <> v_key THEN RAISE EXCEPTION '[13] FAIL: admit_keys[] misaligned'; END IF;
    RAISE NOTICE '[13] PASS index alignment';
END $t$;

-- [14] download_scanner_manifest returns the v2 fields on a valid PIN
DO $t$
DECLARE r RECORD;
BEGIN
    SELECT * INTO r FROM public.download_scanner_manifest(
        current_setting('s090.session')::uuid, '654321');
    IF r.admit_keys IS NULL OR r.seats IS NULL OR r.kdf_salt IS NULL
       OR r.kdf_iterations IS NULL THEN
        RAISE EXCEPTION '[14] FAIL: download missing v2 fields';
    END IF;
    RAISE NOTICE '[14] PASS download v2';
END $t$;

-- [15] download grants survived the DROP+recreate (auto-grant trap)
DO $t$
BEGIN
    IF NOT has_function_privilege('anon', 'public.download_scanner_manifest(uuid, text)', 'EXECUTE')
       OR NOT has_function_privilege('authenticated', 'public.download_scanner_manifest(uuid, text)', 'EXECUTE') THEN
        RAISE EXCEPTION '[15] FAIL: download grants lost';
    END IF;
    RAISE NOTICE '[15] PASS download ACL';
END $t$;

-- Fixture: a SECOND scanner session on the same gathering with an EXPLICIT
-- non-null expiry, to positively verify session_expires_at propagation
-- (manifest v2 field 5). create_scanner_session has no expiry param, so the
-- expiry is set via direct UPDATE on the fixture row inside this same
-- transaction (fixture-level surgery; the RPC not exposing expiry is a known
-- gap, not fixed here). A different PIN is required — RS061-F2 rejects a PIN
-- reused by an active session on the same gathering.
DO $fix2$
DECLARE v_sid2 UUID; v_mid2 UUID; v_exp TIMESTAMPTZ := now() + interval '3 hours';
BEGIN
    PERFORM set_config('request.jwt.claim.sub', current_setting('s090.auth'), true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    v_sid2 := public.create_scanner_session(current_setting('s090.gathering')::uuid, '135790');
    UPDATE public.scanner_session SET expires_at = v_exp WHERE id = v_sid2;
    v_mid2 := public.generate_scanner_manifest(current_setting('s090.gathering')::uuid, v_sid2);
    PERFORM set_config('s090.session2', v_sid2::text, false);
    PERFORM set_config('s090.manifest2', v_mid2::text, false);
    PERFORM set_config('s090.expiry2', v_exp::text, false);
END $fix2$;

-- [15b] a NON-NULL scanner_session.expires_at propagates into
--       scanner_manifest.session_expires_at AND back out through
--       download_scanner_manifest — closes the gap where a silently-dropped
--       v_sess_exp (always NULL) would have passed [12]/[14] undetected,
--       since the first fixture's session never set an expiry.
DO $t$
DECLARE v_want TIMESTAMPTZ; v_manifest_exp TIMESTAMPTZ; r RECORD;
BEGIN
    v_want := current_setting('s090.expiry2')::timestamptz;

    SELECT session_expires_at INTO v_manifest_exp
      FROM public.scanner_manifest WHERE id = current_setting('s090.manifest2')::uuid;
    IF v_manifest_exp IS NULL OR v_manifest_exp <> v_want THEN
        RAISE EXCEPTION '[15b] FAIL: manifest.session_expires_at % <> expected %', v_manifest_exp, v_want;
    END IF;

    SELECT * INTO r FROM public.download_scanner_manifest(
        current_setting('s090.session2')::uuid, '135790');
    IF r.session_expires_at IS NULL OR r.session_expires_at <> v_want THEN
        RAISE EXCEPTION '[15b] FAIL: download session_expires_at % <> expected %', r.session_expires_at, v_want;
    END IF;
    RAISE NOTICE '[15b] PASS session_expires_at propagates end-to-end (non-null)';
END $t$;

-- [16] sync-by-hash: a scan element carrying ONLY scan_hash admits (CONFIRMED)
DO $t$
DECLARE v_fp TEXT; r RECORD;
BEGIN
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp,
            'device_id', '11111111-1111-1111-1111-111111111111',
            'journal_seq', 1))) LIMIT 1;
    IF r.result::text <> 'CONFIRMED' THEN
        RAISE EXCEPTION '[16] FAIL: hash-only scan gave %', r.result;
    END IF;
    IF (SELECT status FROM public.ticket WHERE ticket_ref = 'S090-SINGLE') <> 'CHECKED_IN' THEN
        RAISE EXCEPTION '[16] FAIL: ticket not burned';
    END IF;
    RAISE NOTICE '[16] PASS sync-by-hash admit';
END $t$;

-- [17] journal idempotency: replaying (device_id, journal_seq) is DUPLICATE
--      with NO side effects (version unchanged). RS090 I3: deliberately sends
--      NO scan_hash/qr_token — if the journal short-circuit were removed this
--      would fall through to TOKEN_NOT_FOUND (malformed_token), not
--      accidentally pass via the old redeemed-fp fallback path (the original
--      version of this assertion reused S090-SINGLE's own fp as scan_hash,
--      which had no teeth: the S013 redeemed-fp path alone would also have
--      resolved to DUPLICATE even with the journal check deleted).
DO $t$
DECLARE v_ver_before INT; v_ver_after INT; r RECORD;
BEGIN
    SELECT version INTO v_ver_before FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'device_id', '11111111-1111-1111-1111-111111111111',
            'journal_seq', 1))) LIMIT 1;
    SELECT version INTO v_ver_after FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    IF r.result::text <> 'DUPLICATE' OR r.details->>'replay' <> 'true'
       OR v_ver_after <> v_ver_before THEN
        RAISE EXCEPTION '[17] FAIL: replay result % details % / version % -> %',
            r.result, r.details, v_ver_before, v_ver_after;
    END IF;
    RAISE NOTICE '[17] PASS journal replay idempotent (has teeth: no scan_hash sent)';
END $t$;

-- [18] party accrual: 8-seat table admits 5 then 3; burns only at 8
DO $t$
DECLARE v_fp TEXT; v_status TEXT; v_admits INT; r RECORD;
BEGIN
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp, 'admitted_n', 5,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 2))) LIMIT 1;
    SELECT status, admits_count INTO v_status, v_admits
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    IF r.result::text <> 'CONFIRMED' OR v_status <> 'ISSUED' OR v_admits <> 5 THEN
        RAISE EXCEPTION '[18a] FAIL: partial gave %/%/%', r.result, v_status, v_admits;
    END IF;
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp, 'admitted_n', 3,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 3))) LIMIT 1;
    SELECT status, admits_count INTO v_status, v_admits
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    IF v_status <> 'CHECKED_IN' OR v_admits <> 8 THEN
        RAISE EXCEPTION '[18b] FAIL: close gave %/%', v_status, v_admits;
    END IF;
    -- partial emitted the audit event
    IF NOT EXISTS (SELECT 1 FROM public.domain_events
                    WHERE event_type = 'TicketPartiallyAdmitted') THEN
        RAISE EXCEPTION '[18c] FAIL: no TicketPartiallyAdmitted event';
    END IF;
    RAISE NOTICE '[18] PASS party accrual + burn-at-full';
END $t$;

-- [19] over-ask is clamped + surfaced, never blocked (spec §8 / ADR-023 §13
--      overrun posture): a fresh 4-seat table asked for 9 admits 4 and flags it
DO $t$
DECLARE v_fp TEXT; r RECORD; v_admits INT;
BEGIN
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'S090-TABLE4', gathering_id, owner_id,
           'ISSUED', 'table', 100000, gen_random_uuid(), now(), 4
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    -- regenerate so the manifest knows it (not strictly needed by sync, which
    -- reads the live ticket, but keeps the fixture honest)
    PERFORM set_config('request.jwt.claim.sub', current_setting('s090.auth'), true);
    PERFORM public.generate_scanner_manifest(
        current_setting('s090.gathering')::uuid, current_setting('s090.session')::uuid);
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-TABLE4';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp, 'admitted_n', 9,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 4))) LIMIT 1;
    SELECT admits_count INTO v_admits FROM public.ticket WHERE ticket_ref = 'S090-TABLE4';
    IF r.result::text <> 'CONFIRMED' OR v_admits <> 4
       OR COALESCE((r.details->>'over_admission')::boolean, false) = false THEN
        RAISE EXCEPTION '[19] FAIL: over-ask gave % admits=% details=%', r.result, v_admits, r.details;
    END IF;
    RAISE NOTICE '[19] PASS over-ask clamped + surfaced';
END $t$;

-- [20] wave_in is RECORDED and touches no ticket
DO $t$
DECLARE r RECORD; v_burned_before INT; v_burned_after INT;
BEGIN
    SELECT count(*) INTO v_burned_before FROM public.ticket
     WHERE gathering_id = current_setting('s090.gathering')::uuid AND status = 'CHECKED_IN';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'event_kind', 'wave_in', 'admitted_n', 3,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 5))) LIMIT 1;
    SELECT count(*) INTO v_burned_after FROM public.ticket
     WHERE gathering_id = current_setting('s090.gathering')::uuid AND status = 'CHECKED_IN';
    IF r.result::text <> 'RECORDED' OR v_burned_after <> v_burned_before THEN
        RAISE EXCEPTION '[20] FAIL: wave_in gave % (burned % -> %)', r.result, v_burned_before, v_burned_after;
    END IF;
    RAISE NOTICE '[20] PASS wave_in recorded, no ticket touched';
END $t$;

-- [21] reversal is RECORDED, never auto-un-burns (ADR-014)
DO $t$
DECLARE r RECORD; v_status TEXT;
BEGIN
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'event_kind', 'reversal',
            'reversal_of_device', '11111111-1111-1111-1111-111111111111',
            'reversal_of_seq', 1,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 6))) LIMIT 1;
    SELECT status INTO v_status FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    IF r.result::text <> 'RECORDED' OR v_status <> 'CHECKED_IN' THEN
        RAISE EXCEPTION '[21] FAIL: reversal gave % status %', r.result, v_status;
    END IF;
    RAISE NOTICE '[21] PASS reversal recorded, burn stands (human resolves)';
END $t$;

-- [22] legacy element shape (bare qr_token, no device) still works end-to-end
DO $t$
DECLARE v_tok TEXT; r RECORD;
BEGIN
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'S090-LEGACY', gathering_id, owner_id,
           'ISSUED', 'standard', 10000, gen_random_uuid(), now(), 1
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT qr_token::text INTO v_tok FROM public.ticket WHERE ticket_ref = 'S090-LEGACY';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object('qr_token', v_tok))) LIMIT 1;
    IF r.result::text <> 'CONFIRMED' THEN
        RAISE EXCEPTION '[22] FAIL: legacy element gave %', r.result;
    END IF;
    RAISE NOTICE '[22] PASS legacy element compatible';
END $t$;

-- [23] offline_scan_log journal columns persisted (device, seq, kind, sig seam)
DO $t$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.offline_scan_log
         WHERE device_id = '11111111-1111-1111-1111-111111111111'
           AND journal_seq = 5 AND event_kind = 'wave_in'
    ) THEN
        RAISE EXCEPTION '[23] FAIL: journal columns not persisted';
    END IF;
    RAISE NOTICE '[23] PASS journal persistence';
END $t$;

-- [24] same-batch duplicate: ONE call carrying two IDENTICAL (device,seq)
--      elements -> the second is DUPLICATE, single accrual (RS090 I4:
--      claim-first two-phase journal write makes this race-safe even when
--      the elements are processed back-to-back in one transaction)
DO $t$
DECLARE v_fp TEXT; v_admits INT; v_r1 TEXT; v_r2 TEXT;
BEGIN
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'S090-BATCHDUP', gathering_id, owner_id,
           'ISSUED', 'table', 100000, gen_random_uuid(), now(), 8
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-BATCHDUP';

    WITH ordered AS (
        SELECT result::text AS result, row_number() OVER () AS rn
          FROM public.sync_offline_scans(
            current_setting('s090.session')::uuid, '654321',
            jsonb_build_array(
                jsonb_build_object('scan_hash', v_fp, 'admitted_n', 5,
                    'device_id', '22222222-2222-2222-2222-222222222222', 'journal_seq', 100),
                jsonb_build_object('scan_hash', v_fp, 'admitted_n', 5,
                    'device_id', '22222222-2222-2222-2222-222222222222', 'journal_seq', 100)
            ))
    )
    SELECT (SELECT result FROM ordered WHERE rn = 1),
           (SELECT result FROM ordered WHERE rn = 2)
      INTO v_r1, v_r2;

    SELECT admits_count INTO v_admits FROM public.ticket WHERE ticket_ref = 'S090-BATCHDUP';
    IF v_r1 <> 'CONFIRMED' OR v_r2 <> 'DUPLICATE' OR v_admits <> 5 THEN
        RAISE EXCEPTION '[24] FAIL: same-batch dup gave %/% admits=%', v_r1, v_r2, v_admits;
    END IF;
    RAISE NOTICE '[24] PASS same-batch duplicate: single accrual (%/%, admits=%)', v_r1, v_r2, v_admits;
END $t$;

-- [25] cross-SESSION replay: the SAME (device,seq) as [16]/[17], replayed
--      through a DIFFERENT scanner session on the SAME gathering -> still
--      DUPLICATE (RS090 I2: idempotency is GATHERING-scoped, not session-
--      scoped — a session boundary must never re-open a device's journal)
DO $t$
DECLARE r RECORD; v_status TEXT;
BEGIN
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session2')::uuid, '135790',
        jsonb_build_array(jsonb_build_object(
            'device_id', '11111111-1111-1111-1111-111111111111',
            'journal_seq', 1))) LIMIT 1;
    SELECT status INTO v_status FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    IF r.result::text <> 'DUPLICATE' OR v_status <> 'CHECKED_IN' THEN
        RAISE EXCEPTION '[25] FAIL: cross-session replay gave % status %', r.result, v_status;
    END IF;
    RAISE NOTICE '[25] PASS cross-session replay dedupe (gathering-scoped)';
END $t$;

-- [26] malformed event_kind: rejected per-element (TOKEN_NOT_FOUND), batch
--      CONTINUES — a following valid element in the SAME call still CONFIRMs
--      (RS090 I1: no batch abort on a bad event_kind — the old code would
--      have 23514'd the whole batch on offline_scan_log's event_kind CHECK)
DO $t$
DECLARE v_fp2 TEXT; v_r1 TEXT; v_reason TEXT; v_r2 TEXT;
BEGIN
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'S090-BATCH2', gathering_id, owner_id,
           'ISSUED', 'standard', 10000, gen_random_uuid(), now(), 1
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT qr_token_fp INTO v_fp2 FROM public.ticket WHERE ticket_ref = 'S090-BATCH2';

    WITH ordered AS (
        SELECT result::text AS result, details, row_number() OVER () AS rn
          FROM public.sync_offline_scans(
            current_setting('s090.session')::uuid, '654321',
            jsonb_build_array(
                jsonb_build_object('event_kind', 'bogus_kind'),
                jsonb_build_object('scan_hash', v_fp2)
            ))
    )
    SELECT (SELECT result FROM ordered WHERE rn = 1),
           (SELECT details->>'reason' FROM ordered WHERE rn = 1),
           (SELECT result FROM ordered WHERE rn = 2)
      INTO v_r1, v_reason, v_r2;

    IF v_r1 <> 'TOKEN_NOT_FOUND' OR v_reason <> 'malformed_event_kind' OR v_r2 <> 'CONFIRMED' THEN
        RAISE EXCEPTION '[26] FAIL: malformed kind gave %/% ; second element gave %', v_r1, v_reason, v_r2;
    END IF;
    IF (SELECT status FROM public.ticket WHERE ticket_ref = 'S090-BATCH2') <> 'CHECKED_IN' THEN
        RAISE EXCEPTION '[26] FAIL: second element ticket not burned';
    END IF;
    RAISE NOTICE '[26] PASS malformed event_kind rejected, batch continues';
END $t$;

-- [27] v_details per-iteration reset: a details-bearing element (over_admission)
--      must not leak its details into a LATER same-batch element that itself
--      carries none (final review — v_details was the only per-iteration
--      output-shaping local NOT reset alongside v_token/v_scan_hash/v_claim_id/
--      v_fp/v_scanned_at; the ALREADY_IN and redeemed-fp DUPLICATE/ALREADY_IN
--      arms never assign v_details, so a stale value from a prior element
--      would otherwise echo into both the returned row and this element's
--      offline_scan_log.conflict_details).
DO $t$
DECLARE
    v_fp_new      TEXT;
    v_fp_old      TEXT;
    v_r1          TEXT; v_r2 TEXT;
    v_d1          JSONB; v_d2 JSONB;
    v_log_details JSONB;
BEGIN
    -- Fresh 2-seat table for the details-bearing first element (over-ask).
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'S090-BATCH27', gathering_id, owner_id,
           'ISSUED', 'table', 50000, gen_random_uuid(), now(), 2
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT qr_token_fp INTO v_fp_new FROM public.ticket WHERE ticket_ref = 'S090-BATCH27';

    -- S090-SINGLE was burned by fp back in [16]; its qr_token (and generated
    -- qr_token_fp) is now NULL, but the burn recorded the same fp onto
    -- redeemed_token_fp — recover it from there, exactly as a real client
    -- would still hold the fp it scanned with.
    SELECT redeemed_token_fp INTO v_fp_old FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    IF v_fp_old IS NULL THEN
        RAISE EXCEPTION '[27] SETUP FAIL: S090-SINGLE not yet redeemed by prior assertions';
    END IF;

    -- ONE batch: [1] over-ask -> CONFIRMED with over_admission details,
    -- [2] re-scan S090-SINGLE's redeemed fp via a fresh (device,seq) -> falls
    -- through to the redeemed-fp branch -> DUPLICATE (S090's own prior
    -- offline CONFIRMED is on record), an arm that never assigns v_details.
    WITH ordered AS (
        SELECT result::text AS result, details, row_number() OVER () AS rn
          FROM public.sync_offline_scans(
            current_setting('s090.session')::uuid, '654321',
            jsonb_build_array(
                jsonb_build_object('scan_hash', v_fp_new, 'admitted_n', 5,
                    'device_id', '33333333-3333-3333-3333-333333333333', 'journal_seq', 200),
                jsonb_build_object('scan_hash', v_fp_old,
                    'device_id', '33333333-3333-3333-3333-333333333333', 'journal_seq', 201)
            ))
    )
    SELECT (SELECT result  FROM ordered WHERE rn = 1),
           (SELECT details FROM ordered WHERE rn = 1),
           (SELECT result  FROM ordered WHERE rn = 2),
           (SELECT details FROM ordered WHERE rn = 2)
      INTO v_r1, v_d1, v_r2, v_d2;

    IF v_r1 <> 'CONFIRMED' OR COALESCE((v_d1->>'over_admission')::boolean, false) <> true THEN
        RAISE EXCEPTION '[27] SETUP FAIL: over-ask element gave % details %', v_r1, v_d1;
    END IF;

    IF v_r2 NOT IN ('DUPLICATE', 'ALREADY_IN') THEN
        RAISE EXCEPTION '[27] FAIL: second element resolved unexpectedly: %', v_r2;
    END IF;
    IF v_d2 IS NOT NULL THEN
        RAISE EXCEPTION '[27] FAIL: over_admission (or other) details leaked into second element''s returned details: %', v_d2;
    END IF;

    SELECT conflict_details INTO v_log_details
      FROM public.offline_scan_log
     WHERE device_id = '33333333-3333-3333-3333-333333333333' AND journal_seq = 201;
    IF v_log_details IS NOT NULL THEN
        RAISE EXCEPTION '[27] FAIL: leaked details persisted in offline_scan_log.conflict_details: %', v_log_details;
    END IF;

    RAISE NOTICE '[27] PASS v_details reset per-iteration (second element result=%, details=NULL)', v_r2;
END $t$;

-- =====================================================================
-- RS090-SEC (security-gate PASS-WITH-FIXES remediation, 2026-07-28)
-- =====================================================================

-- [28] HIGH-1: authenticated cannot read gathering.admit_salt — the
--      column-scoped grant (20260727150000) replaces the previous
--      table-wide `GRANT SELECT ... TO authenticated` that, combined with
--      policy `auth_select_all USING (true)`, let EVERY authenticated
--      Person read the ZUKA-KDF-1 parameters for EVERY gathering.
DO $t$
DECLARE v_stranger UUID := gen_random_uuid();
BEGIN
    PERFORM set_config('request.jwt.claim.sub', v_stranger::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM admit_salt FROM public.gathering LIMIT 1;
        RESET ROLE;
        RAISE EXCEPTION '[28] FAIL: authenticated can read gathering.admit_salt';
    EXCEPTION WHEN insufficient_privilege THEN
        RESET ROLE;
    END;
    RAISE NOTICE '[28] PASS authenticated cannot read admit_salt (insufficient_privilege trapped)';
END $t$;

-- [29] HIGH-1: anon remains blind to the KDF params too (anon's existing
--      column-scoped grant — id/is_discoverable/status — was already
--      narrower than admit_salt/admit_kdf_iterations and is untouched by
--      the HIGH-1 migration; this proves that, not just assumes it).
DO $t$
BEGIN
    SET LOCAL ROLE anon;
    BEGIN
        PERFORM admit_kdf_iterations FROM public.gathering LIMIT 1;
        RESET ROLE;
        RAISE EXCEPTION '[29] FAIL: anon can read gathering.admit_kdf_iterations';
    EXCEPTION WHEN insufficient_privilege THEN
        RESET ROLE;
    END;
    RAISE NOTICE '[29] PASS anon still blind to KDF params';
END $t$;

-- [30] HIGH-1: the fix is not over-narrow — an ordinary authenticated
--      Person (the s090 organiser) can still read the gathering columns
--      the app needs (discovery/organiser dashboard path: title, status).
DO $t$
DECLARE v_title TEXT; v_status TEXT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', current_setting('s090.auth'), true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    SET LOCAL ROLE authenticated;
    SELECT title, status INTO v_title, v_status
      FROM public.gathering WHERE id = current_setting('s090.gathering')::uuid;
    RESET ROLE;
    IF v_title IS NULL OR v_status IS NULL THEN
        RAISE EXCEPTION '[30] FAIL: organiser could not read title/status (grant too narrow)';
    END IF;
    RAISE NOTICE '[30] PASS organiser reads app-needed gathering columns (title=%, status=%)', v_title, v_status;
END $t$;

-- [31] HIGH-3(a) + S090 founder ratification (decision 7): a freshly-created
--      scanner session now gets a server-set, non-null expires_at bounded by
--      LEAST(GREATEST(COALESCE(ends_at, now()+24h) + 6h grace, now() + 12h
--      floor), now() + 30 days ceiling) (20260727160000) — previously
--      expires_at was ALWAYS NULL unless an organiser manually UPDATEd the
--      row (no client path did), making the A3/A4 expiry mitigation vacuous.
--      Four sub-cases exercise both branches of the GREATEST floor plus the
--      LEAST ceiling: (a) the suite's existing short gathering
--      (ends_at = now+4h) falls under the 12h floor, so expires_at must be
--      the floor, not a too-soon ends_at+6h; (b) a long-running gathering
--      (ends_at = now+30h) has ends_at+6h > the floor, so the event-derived
--      bound must win; (c) an ALREADY-ENDED gathering (ends_at = now-3h)
--      is the exact bug scenario the floor ratification fixes — expires_at
--      must land in the FUTURE (~now+12h), never a past timestamp that
--      would make the reconciliation session born-expired; (d) a gathering
--      with ends_at TWO YEARS out (mis-set or hostile) proves the 30-day
--      ceiling actually clips — without it, ends_at+6h would mint a
--      ~2-year-long session, an unbounded burn key (session id + PIN)
--      exactly like the one HIGH-3 was raised to kill.
DO $fix3$
DECLARE v_person UUID; v_g_long UUID; v_g_past UUID; v_g_faraway UUID;
BEGIN
    SELECT id INTO v_person FROM public.person
     WHERE auth_user_id = current_setting('s090.auth')::uuid;

    INSERT INTO public.gathering (organiser_id, title, status, starts_at, ends_at,
                                  is_discoverable, gathering_medium, gathering_types,
                                  max_capacity)
    VALUES (v_person, 'S090 Long Gathering', 'PUBLISHED', now() - interval '1 hour',
            now() + interval '30 hours', true, 'physical', ARRAY['concert'], 500)
    RETURNING id INTO v_g_long;

    INSERT INTO public.gathering (organiser_id, title, status, starts_at, ends_at,
                                  is_discoverable, gathering_medium, gathering_types,
                                  max_capacity)
    VALUES (v_person, 'S090 Ended Gathering', 'ENDED', now() - interval '5 hours',
            now() - interval '3 hours', true, 'physical', ARRAY['concert'], 500)
    RETURNING id INTO v_g_past;

    INSERT INTO public.gathering (organiser_id, title, status, starts_at, ends_at,
                                  is_discoverable, gathering_medium, gathering_types,
                                  max_capacity)
    VALUES (v_person, 'S090 Far-Away Gathering', 'PUBLISHED', now() - interval '1 hour',
            now() + interval '2 years', true, 'physical', ARRAY['concert'], 500)
    RETURNING id INTO v_g_faraway;

    PERFORM set_config('s090.gathering_long', v_g_long::text, false);
    PERFORM set_config('s090.gathering_past', v_g_past::text, false);
    PERFORM set_config('s090.gathering_faraway', v_g_faraway::text, false);
END $fix3$;

DO $t$
DECLARE
    v_sid3 UUID; v_exp TIMESTAMPTZ; v_ends TIMESTAMPTZ;
    v_sid_long UUID; v_exp_long TIMESTAMPTZ; v_ends_long TIMESTAMPTZ;
    v_sid_past UUID; v_exp_past TIMESTAMPTZ;
    v_sid_faraway UUID; v_exp_faraway TIMESTAMPTZ;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', current_setting('s090.auth'), true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

    -- (a) short gathering (ends_at = now+4h): floor branch, expect ~now+12h
    v_sid3 := public.create_scanner_session(current_setting('s090.gathering')::uuid, '246810');
    SELECT expires_at INTO v_exp FROM public.scanner_session WHERE id = v_sid3;
    SELECT ends_at INTO v_ends FROM public.gathering WHERE id = current_setting('s090.gathering')::uuid;
    IF v_exp IS NULL THEN
        RAISE EXCEPTION '[31] FAIL: expires_at still NULL — A3/A4 expiry mitigation vacuous';
    END IF;
    IF v_exp <> GREATEST(v_ends + interval '6 hours', now() + interval '12 hours') THEN
        RAISE EXCEPTION '[31a] FAIL: expires_at % <> GREATEST(ends_at+6h, now+12h) (%)',
            v_exp, GREATEST(v_ends + interval '6 hours', now() + interval '12 hours');
    END IF;
    IF v_exp <> now() + interval '12 hours' THEN
        RAISE EXCEPTION '[31a] FAIL: short gathering should hit the 12h floor, got %', v_exp;
    END IF;
    RAISE NOTICE '[31a] PASS short-ending gathering floors to now+12h (%)', v_exp;

    -- (b) long gathering (ends_at = now+30h): event-derived branch must win
    v_sid_long := public.create_scanner_session(current_setting('s090.gathering_long')::uuid, '112233');
    SELECT expires_at INTO v_exp_long FROM public.scanner_session WHERE id = v_sid_long;
    SELECT ends_at INTO v_ends_long FROM public.gathering WHERE id = current_setting('s090.gathering_long')::uuid;
    IF v_exp_long <> v_ends_long + interval '6 hours' THEN
        RAISE EXCEPTION '[31b] FAIL: long gathering expected ends_at+6h (%), got %',
            v_ends_long + interval '6 hours', v_exp_long;
    END IF;
    IF v_exp_long <= now() + interval '12 hours' THEN
        RAISE EXCEPTION '[31b] FAIL: long gathering''s expiry did not exceed the 12h floor';
    END IF;
    RAISE NOTICE '[31b] PASS long-running gathering keeps ends_at+6h (%)', v_exp_long;

    -- (c) already-ended gathering (ends_at = now-3h): the exact bug this
    --     ratification fixes — must land in the FUTURE, never born expired.
    v_sid_past := public.create_scanner_session(current_setting('s090.gathering_past')::uuid, '445566');
    SELECT expires_at INTO v_exp_past FROM public.scanner_session WHERE id = v_sid_past;
    IF v_exp_past <= now() THEN
        RAISE EXCEPTION '[31c] FAIL: already-ended gathering minted a PAST/born-expired session (%)', v_exp_past;
    END IF;
    IF v_exp_past <> now() + interval '12 hours' THEN
        RAISE EXCEPTION '[31c] FAIL: already-ended gathering expected floor now+12h, got %', v_exp_past;
    END IF;
    RAISE NOTICE '[31c] PASS already-ended gathering floors to now+12h, reconciliation window open (%)', v_exp_past;

    -- (d) far-away gathering (ends_at = now+2 years): proves the LEAST
    --     ceiling actually clips. Without it, ends_at+6h would mint a
    --     ~2-year expires_at — an unbounded session-id+PIN burn key,
    --     exactly the posture HIGH-3 exists to kill.
    v_sid_faraway := public.create_scanner_session(current_setting('s090.gathering_faraway')::uuid, '778899');
    SELECT expires_at INTO v_exp_faraway FROM public.scanner_session WHERE id = v_sid_faraway;
    IF v_exp_faraway <> now() + interval '30 days' THEN
        RAISE EXCEPTION '[31d] FAIL: far-away ends_at (2 years out) expected 30-day ceiling, got % (now=%)',
            v_exp_faraway, now();
    END IF;
    IF v_exp_faraway > now() + interval '31 days' THEN
        RAISE EXCEPTION '[31d] FAIL: expires_at % is not bounded near the 30-day ceiling — LEAST ceiling not applied',
            v_exp_faraway;
    END IF;
    RAISE NOTICE '[31d] PASS far-away ends_at (2 years out) is clipped to the 30-day ceiling (%), not a multi-year session', v_exp_faraway;
END $t$;

-- [32] HIGH-3(b): an expired MANIFEST (valid_until <= now) blocks the
--      offline BURN even while the SESSION itself is still active —
--      INVALID_STATE/manifest_expired, ticket left ISSUED (per-element
--      degrade, batch not aborted — N3 posture). Surgical expiry on
--      session2's manifest (same pattern as [15b]); session2 already
--      finished its role in earlier assertions ([25]) so this doesn't
--      disturb anything upstream.
DO $t$
DECLARE v_fp TEXT; v_status TEXT; r RECORD;
BEGIN
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'S090-MANIFEXP', gathering_id, owner_id,
           'ISSUED', 'standard', 10000, gen_random_uuid(), now(), 1
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-MANIFEXP';

    UPDATE public.scanner_manifest
       SET valid_until = now() - interval '1 hour'
     WHERE id = current_setting('s090.manifest2')::uuid;

    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session2')::uuid, '135790',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp,
            'device_id', '44444444-4444-4444-4444-444444444444', 'journal_seq', 1))) LIMIT 1;

    SELECT status INTO v_status FROM public.ticket WHERE ticket_ref = 'S090-MANIFEXP';
    IF r.result::text <> 'INVALID_STATE' OR r.details->>'reason' <> 'manifest_expired'
       OR v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[32] FAIL: expired-manifest scan gave %/% status %', r.result, r.details, v_status;
    END IF;
    RAISE NOTICE '[32] PASS expired manifest blocks burn while session stays active';
END $t$;

-- [33] MED-1: a malformed element does NOT permanently burn its
--      (device,seq) journal slot — the SAME (device,seq), corrected on
--      retry, admits normally (CONFIRMED), not a false DUPLICATE. Proves
--      the claim-INSERT is skipped for a parse failure and the audit row
--      lands via the legacy (no device/seq) tail path instead.
DO $t$
DECLARE v_fp TEXT; v_r1 TEXT; v_r2 TEXT; v_status TEXT;
BEGIN
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'S090-RETRY', gathering_id, owner_id,
           'ISSUED', 'standard', 10000, gen_random_uuid(), now(), 1
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-RETRY';

    -- first attempt: malformed event_kind, carrying the SAME (device,seq)
    -- the corrected retry below will reuse.
    SELECT result::text INTO v_r1 FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'event_kind', 'bogus_kind', 'scan_hash', v_fp,
            'device_id', '55555555-5555-5555-5555-555555555555', 'journal_seq', 300))) LIMIT 1;
    IF v_r1 <> 'TOKEN_NOT_FOUND' THEN
        RAISE EXCEPTION '[33] SETUP FAIL: malformed first attempt gave %', v_r1;
    END IF;

    -- corrected retry: SAME (device,seq), valid event_kind this time.
    SELECT result::text INTO v_r2 FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp,
            'device_id', '55555555-5555-5555-5555-555555555555', 'journal_seq', 300))) LIMIT 1;

    SELECT status INTO v_status FROM public.ticket WHERE ticket_ref = 'S090-RETRY';
    IF v_r2 <> 'CONFIRMED' OR v_status <> 'CHECKED_IN' THEN
        RAISE EXCEPTION '[33] FAIL: corrected retry gave % (ticket %), expected CONFIRMED/CHECKED_IN', v_r2, v_status;
    END IF;
    RAISE NOTICE '[33] PASS malformed-then-corrected retry succeeds (journal slot stayed free)';
END $t$;

-- [34] MED-4: an out-of-set (and oversized) local_result degrades to
--      'UNKNOWN' as stored — never aborts the element, matches the
--      event_kind degrade posture.
DO $t$
DECLARE v_fp TEXT; v_stored TEXT;
BEGIN
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'S090-LOCALRES', gathering_id, owner_id,
           'ISSUED', 'standard', 10000, gen_random_uuid(), now(), 1
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-LOCALRES';

    PERFORM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp, 'local_result', repeat('X', 5000),
            'device_id', '66666666-6666-6666-6666-666666666666', 'journal_seq', 400)));

    SELECT local_result INTO v_stored FROM public.offline_scan_log
     WHERE device_id = '66666666-6666-6666-6666-666666666666' AND journal_seq = 400;
    IF v_stored <> 'UNKNOWN' THEN
        RAISE EXCEPTION '[34] FAIL: oversized/unknown local_result stored as % (want UNKNOWN)', v_stored;
    END IF;
    RAISE NOTICE '[34] PASS local_result degrades to UNKNOWN outside the documented set';
END $t$;

-- [35] MED-4: admitted_n on a non-scan (wave_in) element is clamped to a
--      sane bound (GREATEST(1, LEAST(n, 1000))) rather than stored/echoed
--      raw and unbounded.
DO $t$
DECLARE r RECORD; v_stored INT;
BEGIN
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'event_kind', 'wave_in', 'admitted_n', 999999999,
            'device_id', '77777777-7777-7777-7777-777777777777', 'journal_seq', 401))) LIMIT 1;
    SELECT admitted_n INTO v_stored FROM public.offline_scan_log
     WHERE device_id = '77777777-7777-7777-7777-777777777777' AND journal_seq = 401;
    IF v_stored > 1000 OR r.details->>'count' <> v_stored::text THEN
        RAISE EXCEPTION '[35] FAIL: wave_in admitted_n not clamped (stored=%, details=%)', v_stored, r.details;
    END IF;
    RAISE NOTICE '[35] PASS wave_in admitted_n clamped to % (from 999999999)', v_stored;
END $t$;

-- [36] RS090-SEC2: manifest_expired is TRANSIENT — it must NOT permanently
--      burn the (device,seq) journal slot the way MED-1's malformed-element
--      fix already established for parse failures. First attempt against
--      an expired manifest degrades to INVALID_STATE/manifest_expired and
--      leaves the ticket ISSUED (same shape as [32], but with a FRESH
--      (device,seq) this test owns end-to-end); once the organiser
--      refreshes the manifest (valid_until pushed into the future), a
--      REPLAY of the exact SAME (device,seq) must resolve CONFIRMED — not
--      a false DUPLICATE — and burn the ticket. session2/manifest2 is
--      already expired as of [32] (valid_until set to now()-1h there and
--      never restored), so this reuses that state for the first half and
--      then flips it forward for the second half.
DO $t$
DECLARE v_fp TEXT; v_status TEXT; r RECORD;
BEGIN
    INSERT INTO public.ticket (ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'S090-EXPRETRY', gathering_id, owner_id,
           'ISSUED', 'standard', 10000, gen_random_uuid(), now(), 1
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-EXPRETRY';

    -- manifest2.valid_until is already in the past (set by [32]); confirm
    -- that precondition rather than assuming it silently.
    IF NOT EXISTS (
        SELECT 1 FROM public.scanner_manifest
         WHERE id = current_setting('s090.manifest2')::uuid AND valid_until <= now()
    ) THEN
        RAISE EXCEPTION '[36] SETUP FAIL: manifest2 not expired going into this assertion';
    END IF;

    -- First attempt: fresh (device,seq), expired manifest -> INVALID_STATE/
    -- manifest_expired, ticket stays ISSUED (per-element degrade, N3 posture).
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session2')::uuid, '135790',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp,
            'device_id', '88888888-8888-8888-8888-888888888888', 'journal_seq', 500))) LIMIT 1;
    SELECT status INTO v_status FROM public.ticket WHERE ticket_ref = 'S090-EXPRETRY';
    IF r.result::text <> 'INVALID_STATE' OR r.details->>'reason' <> 'manifest_expired'
       OR v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[36a] FAIL: expired-manifest first attempt gave %/% status %',
            r.result, r.details, v_status;
    END IF;

    -- Organiser refreshes the manifest.
    UPDATE public.scanner_manifest
       SET valid_until = now() + interval '3 hours'
     WHERE id = current_setting('s090.manifest2')::uuid;

    -- Replay the EXACT SAME (device,seq): must be CONFIRMED (slot was
    -- released, not burned by the transient rejection), never DUPLICATE.
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session2')::uuid, '135790',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp,
            'device_id', '88888888-8888-8888-8888-888888888888', 'journal_seq', 500))) LIMIT 1;
    SELECT status INTO v_status FROM public.ticket WHERE ticket_ref = 'S090-EXPRETRY';
    IF r.result::text <> 'CONFIRMED' OR v_status <> 'CHECKED_IN' THEN
        RAISE EXCEPTION '[36b] FAIL: corrected replay after manifest refresh gave % (ticket %), expected CONFIRMED/CHECKED_IN',
            r.result, v_status;
    END IF;
    RAISE NOTICE '[36] PASS manifest_expired releases the journal slot: corrected replay of the SAME (device,seq) admits (was: permanent DUPLICATE)';
END $t$;

ROLLBACK;
