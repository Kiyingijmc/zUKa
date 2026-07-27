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

ROLLBACK;
