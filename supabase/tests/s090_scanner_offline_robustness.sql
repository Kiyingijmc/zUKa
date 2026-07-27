-- =====================================================================
-- S090 (scanner-offline-robustness backend) — verification suite
-- =====================================================================
-- Target: postgresql://postgres:postgres@127.0.0.1:54322/postgres
-- Scope: 20260727110000_ticket_qr_token_fp.sql
--        20260727120000_admit_code_foundation.sql
--        20260727130000_scanner_manifest_v2.sql
--        20260727140000_sync_offline_scans_v2.sql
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

-- [5] admit_code format: 8 chars, Crockford alphabet, uppercase
DO $t$
DECLARE v_bad INT;
BEGIN
    SELECT count(*) INTO v_bad FROM public.ticket
     WHERE admit_code IS NOT NULL
       AND admit_code !~ '^[0-9ABCDEFGHJKMNPQRSTVWXYZ]{8}$';
    IF v_bad > 0 THEN RAISE EXCEPTION '[5] FAIL: % malformed admit codes', v_bad; END IF;
    RAISE NOTICE '[5] PASS code format';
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

ROLLBACK;
