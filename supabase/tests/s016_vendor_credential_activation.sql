-- =====================================================================
-- S016 (vendor-credential-activation) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S019 (vendor-credential-activation, "Vendor Session B").
-- Suite number: s016 is the next free suite number (S011-S018 only touched
-- suites s004-s015).
--
-- Scope (migrations under test):
--   20260705110000_vendor_credential_presence.sql
--     (ticket_type='vendor' + provenance_origin='vendor_listing_fee' CHECKs,
--      ticket.vendor_team_id link, vendor_presence table + RLS)
--   20260705110001_fn_check_in_ticket_vendor_branch.sql
--     (check_in_ticket() vendor branch: activate/block in the same tx as
--      check-in; RETURNS TABLE gains vendor_lock_message)
--
-- Design authority: DESIGN_Vendor_Marketplace.md §1/§2/§5/§7 SESSION B.
--   Vol 14 Ch1/Ch3/Ch6/Ch7/Ch15. ADR-015, ADR-021 (no-cache), ADR-022.
--   docs/session-reviews/S018_review.md (R018 deadlock-hygiene note).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on
-- failure so a broken invariant aborts the run non-zero.
--
-- Assertions:
--   [1] Fee-cleared vendor credential scanned -> vendor_presence LIVE,
--       exactly one VendorPresenceActivated, vendor_lock_message NULL.
--   [2] Locked vendor (fee_cleared flipped false by a DIRECT ledger accrual,
--       same pattern S018 used) scanned -> no LIVE presence row, exactly one
--       VendorPresenceBlocked, vendor_lock_message NON-NULL, and the Person
--       is still CHECKED_IN (a blocked listing is NOT a check-in failure).
--   [3] Non-vendor ticket scanned -> zero vendor_presence rows, zero
--       vendor events referencing it, vendor_lock_message NULL (regression:
--       the 99% attendee path is untouched).
--   [4] S013-F0 throttle preserved: 10 wrong PINs -> empty; 11th wrong ->
--       ZK423; a CORRECT PIN still checks in during the wrong-guess lockout
--       (mirrors s013 [1] verbatim against the S019-extended function).
--   [5] vendor_presence RLS: Alpha's owner sees Alpha's presence row, never
--       Beta's; Alpha's non-owner TEAM MEMBER also sees Alpha's row (unlike
--       the S018 debt ledger — team-visible is correct here, Design §1);
--       an unrelated caller sees zero; no client role can INSERT directly.
--   [6] RETURNS TABLE shape: check_in_ticket() has exactly 5 OUT columns,
--       the 5th named vendor_lock_message of type text.
--   [7] (bonus coverage) A vendor ticket with NO linked team (malformed
--       vendor_team_id) is blocked, not raised — the Person still checks in.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0016)
--   auth_a / person_a: Organiser (creates gathering + scanner session)
--   Owner Alpha (person_alpha): owns vendor_company Alpha + vendor_team Alpha
--   Owner Beta  (person_beta):  owns vendor_company Beta  + vendor_team Beta
--   Team Member C (person_c): member of Alpha's team, NOT owner
--   Unrelated X (person_x):   no vendor relationship at all
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('a16a0000-0000-0000-0000-00000000000a'), -- organiser
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0016'),  -- owner alpha
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0016'),  -- owner beta
    ('cccccccc-cccc-cccc-cccc-cccccccc0016'),  -- team member c (alpha)
    ('dddddddd-dddd-dddd-dddd-dddddddd0016');  -- unrelated x

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a1600000-0000-0000-0000-0000000000aa','a16a0000-0000-0000-0000-00000000000a','Organiser S016','+256700000160',true),
    ('11111111-1111-1111-1111-111111110016','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0016','Owner Alpha S016','+256700000161',true),
    ('22222222-2222-2222-2222-222222220016','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0016','Owner Beta S016','+256700000162',true),
    ('33333333-3333-3333-3333-333333330016','cccccccc-cccc-cccc-cccc-cccccccc0016','Team Member C S016','+256700000163',true),
    ('44444444-4444-4444-4444-444444440016','dddddddd-dddd-dddd-dddd-dddddddd0016','Unrelated X S016','+256700000164',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c1600000-0000-0000-0000-0000000000cc','Kampala S016','kampala-s016',true);

-- G1: the gathering everything scans against.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('61600000-0000-0000-0000-000000000001','c1600000-0000-0000-0000-0000000000cc','a1600000-0000-0000-0000-0000000000aa',
     'S016 G1', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL);

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a16a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
SELECT public.create_scanner_session('61600000-0000-0000-0000-000000000001','160160');
RESET ROLE;

-- vendor_company Alpha (owner=alpha) + vendor_company Beta (owner=beta), via
-- the S011 RPCs so ownership + fee_cleared DEFAULT true are set exactly as
-- production code sets them.
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0016';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID; v_team2 UUID;
BEGIN
    v_company := public.create_vendor_company('Alpha Vendor Co S016', NULL, NULL);
    PERFORM set_config('s016.company_alpha', v_company::text, true);
    v_team := public.create_vendor_team(v_company, 'Alpha Crew S016');
    PERFORM set_config('s016.team_alpha', v_team::text, true);
    -- S021 reconcile (S020 Finding B): a SECOND team of the SAME Alpha company.
    -- The [2] blocked-vendor scenario below uses this team, not team_alpha, so
    -- the two credentials no longer share (team, gathering) — the partial UNIQUE
    -- index (20260706120000) is satisfied while the block path (a company-level
    -- lock) is modelled faithfully: locking company Alpha locks ALL its teams.
    v_team2 := public.create_vendor_team(v_company, 'Alpha Crew 2 S016');
    PERFORM set_config('s016.team_alpha2', v_team2::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0016';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID;
BEGIN
    v_company := public.create_vendor_company('Beta Vendor Co S016', NULL, NULL);
    PERFORM set_config('s016.company_beta', v_company::text, true);
    v_team := public.create_vendor_team(v_company, 'Beta Crew S016');
    PERFORM set_config('s016.team_beta', v_team::text, true);
END $$;

RESET ROLE;
INSERT INTO public.vendor_team_member (vendor_team_id, person_id)
VALUES (current_setting('s016.team_alpha')::uuid, '33333333-3333-3333-3333-333333330016');

DO $$
BEGIN
    RAISE NOTICE '[SETUP] Alpha company=% team=%  Beta company=% team=%',
        current_setting('s016.company_alpha'), current_setting('s016.team_alpha'),
        current_setting('s016.company_beta'), current_setting('s016.team_beta');
END $$;

-- =========================================================================
-- [1] Fee-cleared vendor credential -> LIVE, one VendorPresenceActivated,
--     vendor_lock_message NULL.
-- =========================================================================
RESET ROLE;
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token, vendor_team_id)
VALUES
    ('7c160000-0000-0000-0000-000000000201','61600000-0000-0000-0000-000000000001',
     '11111111-1111-1111-1111-111111110016','11111111-1111-1111-1111-111111110016',
     'vendor','ISSUED','vendor_listing_fee',0,'a1c60000-0000-0000-0000-000000000201',
     current_setting('s016.team_alpha')::uuid);

SET LOCAL ROLE anon;
DO $$
DECLARE v_ticket_id UUID; v_msg TEXT;
BEGIN
    SELECT ticket_id, vendor_lock_message
      INTO v_ticket_id, v_msg
      FROM public.check_in_ticket('a1c60000-0000-0000-0000-000000000201','160160');

    PERFORM set_config('s016.t1_ticket_id', v_ticket_id::text, true);
    PERFORM set_config('s016.t1_msg', COALESCE(v_msg, ''), true);
    PERFORM set_config('s016.t1_msg_null', (v_msg IS NULL)::text, true);
END $$;

-- Table reads (vendor_presence/domain_events) need postgres/service privilege
-- — anon has no direct SELECT grant on either (by design); check_in_ticket()
-- itself is SECURITY DEFINER so the RPC call above worked as anon, but
-- inspecting its side effects afterward is done as the superuser, same
-- posture as s013/s015's own table-level assertions.
RESET ROLE;
DO $$
DECLARE
    v_ticket_id UUID := current_setting('s016.t1_ticket_id')::uuid;
    v_msg_null BOOLEAN := current_setting('s016.t1_msg_null')::boolean;
    v_presence_status TEXT; v_activated_count INT;
BEGIN
    SELECT status INTO v_presence_status
      FROM public.vendor_presence WHERE credential_id = '7c160000-0000-0000-0000-000000000201';

    SELECT count(*) INTO v_activated_count FROM public.domain_events
     WHERE event_type = 'VendorPresenceActivated'
       AND payload->>'credential_id' = '7c160000-0000-0000-0000-000000000201';

    IF v_ticket_id = '7c160000-0000-0000-0000-000000000201'
       AND v_msg_null
       AND v_presence_status = 'LIVE'
       AND v_activated_count = 1
    THEN
        RAISE NOTICE '[PASS][1] fee-cleared vendor scan: presence LIVE, 1 VendorPresenceActivated, message NULL';
    ELSE
        RAISE EXCEPTION '[FAIL][1] ticket_id=% msg_null=% presence_status=% activated_count=% (want ticket match, true, LIVE, 1)',
            v_ticket_id, v_msg_null, v_presence_status, v_activated_count;
    END IF;
END $$;

-- =========================================================================
-- [2] Locked vendor: flip Alpha's fee_cleared false via a DIRECT ledger
--     accrual (S018 test pattern — this session does not wire the accrual
--     write path, Session B-vs-D open question). A credential for a SECOND
--     TEAM of the (still-locked) Alpha company must be BLOCKED, not raised; the
--     Person still checks in. (S021 reconcile: was "a second credential for the
--     same team" — which the new partial UNIQUE index correctly forbids; the
--     faithful model of a company-level lock is a different team of that
--     company, so the block-path assertion below is unchanged in intent.)
-- =========================================================================
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES (current_setting('s016.company_alpha')::uuid, 'accrual', 50000);
-- AFTER INSERT trigger (S018) flips vendor_company Alpha's fee_cleared -> false
-- for EVERY team of Alpha, including team_alpha2 below.

INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token, vendor_team_id)
VALUES
    ('7c160000-0000-0000-0000-000000000202','61600000-0000-0000-0000-000000000001',
     '11111111-1111-1111-1111-111111110016','11111111-1111-1111-1111-111111110016',
     'vendor','ISSUED','vendor_listing_fee',0,'a1c60000-0000-0000-0000-000000000202',
     current_setting('s016.team_alpha2')::uuid);

SET LOCAL ROLE anon;
DO $$
DECLARE v_ticket_id UUID; v_msg TEXT;
BEGIN
    SELECT ticket_id, vendor_lock_message
      INTO v_ticket_id, v_msg
      FROM public.check_in_ticket('a1c60000-0000-0000-0000-000000000202','160160');

    PERFORM set_config('s016.t2_ticket_id', v_ticket_id::text, true);
    PERFORM set_config('s016.t2_msg_notnull', (v_msg IS NOT NULL)::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE
    v_ticket_id UUID := current_setting('s016.t2_ticket_id')::uuid;
    v_msg_notnull BOOLEAN := current_setting('s016.t2_msg_notnull')::boolean;
    v_presence_count INT; v_blocked_count INT; v_ticket_status TEXT;
BEGIN
    SELECT count(*) INTO v_presence_count
      FROM public.vendor_presence WHERE credential_id = '7c160000-0000-0000-0000-000000000202';

    SELECT count(*) INTO v_blocked_count FROM public.domain_events
     WHERE event_type = 'VendorPresenceBlocked'
       AND payload->>'credential_id' = '7c160000-0000-0000-0000-000000000202';

    SELECT status INTO v_ticket_status FROM public.ticket
     WHERE id = '7c160000-0000-0000-0000-000000000202';

    IF v_ticket_id = '7c160000-0000-0000-0000-000000000202'
       AND v_msg_notnull
       AND v_presence_count = 0
       AND v_blocked_count = 1
       AND v_ticket_status = 'CHECKED_IN'
    THEN
        RAISE NOTICE '[PASS][2] locked vendor scan: no LIVE presence, 1 VendorPresenceBlocked, message set, Person still CHECKED_IN';
    ELSE
        RAISE EXCEPTION '[FAIL][2] ticket_id=% msg_notnull=% presence_count=% blocked_count=% ticket_status=% (want match,true,0,1,CHECKED_IN)',
            v_ticket_id, v_msg_notnull, v_presence_count, v_blocked_count, v_ticket_status;
    END IF;
END $$;

-- =========================================================================
-- [3] Non-vendor ticket: zero vendor_presence rows, zero vendor events,
--     vendor_lock_message NULL. Regression: the attendee path is untouched.
-- =========================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c160000-0000-0000-0000-000000000203','61600000-0000-0000-0000-000000000001',
     'a1600000-0000-0000-0000-0000000000aa','a1600000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'a1c60000-0000-0000-0000-000000000203');

SET LOCAL ROLE anon;
DO $$
DECLARE v_ticket_id UUID; v_msg TEXT;
BEGIN
    SELECT ticket_id, vendor_lock_message
      INTO v_ticket_id, v_msg
      FROM public.check_in_ticket('a1c60000-0000-0000-0000-000000000203','160160');

    PERFORM set_config('s016.t3_ticket_id', v_ticket_id::text, true);
    PERFORM set_config('s016.t3_msg_null', (v_msg IS NULL)::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE
    v_ticket_id UUID := current_setting('s016.t3_ticket_id')::uuid;
    v_msg_null BOOLEAN := current_setting('s016.t3_msg_null')::boolean;
    v_presence_count INT; v_vendor_event_count INT;
BEGIN
    SELECT count(*) INTO v_presence_count
      FROM public.vendor_presence WHERE credential_id = '7c160000-0000-0000-0000-000000000203';

    SELECT count(*) INTO v_vendor_event_count FROM public.domain_events
     WHERE event_type IN ('VendorPresenceActivated','VendorPresenceBlocked')
       AND payload->>'credential_id' = '7c160000-0000-0000-0000-000000000203';

    IF v_ticket_id = '7c160000-0000-0000-0000-000000000203'
       AND v_msg_null
       AND v_presence_count = 0
       AND v_vendor_event_count = 0
    THEN
        RAISE NOTICE '[PASS][3] non-vendor ticket: no presence row, no vendor events, message NULL (attendee path untouched)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] ticket_id=% msg_null=% presence_count=% vendor_event_count=% (want match,true,0,0)',
            v_ticket_id, v_msg_null, v_presence_count, v_vendor_event_count;
    END IF;
END $$;

-- =========================================================================
-- [4] S013-F0 throttle preserved (mirrors s013 [1] verbatim against the
--     S019-extended function): 10 wrong PINs -> empty; 11th wrong -> ZK423;
--     a CORRECT PIN still checks in during the wrong-guess lockout.
-- =========================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    ('7c160000-0000-0000-0000-000000000204','61600000-0000-0000-0000-000000000001',
     'a1600000-0000-0000-0000-0000000000aa','a1600000-0000-0000-0000-0000000000aa',
     'standard','ISSUED','purchase',5000,'a1c60000-0000-0000-0000-000000000204');

SET LOCAL ROLE anon;
DO $$
DECLARE i INT; v_rows INT; v_tid UUID;
BEGIN
    FOR i IN 1..10 LOOP
        SELECT count(*) INTO v_rows
          FROM public.check_in_ticket('a1c60000-0000-0000-0000-000000000204','000000');
        IF v_rows <> 0 THEN
            RAISE EXCEPTION '[FAIL][4] wrong PIN attempt % returned % rows (want 0/empty)', i, v_rows;
        END IF;
    END LOOP;

    BEGIN
        PERFORM public.check_in_ticket('a1c60000-0000-0000-0000-000000000204','000000');
        RAISE EXCEPTION '[FAIL][4] 11th wrong attempt was NOT locked out (no ZK423)';
    EXCEPTION
        WHEN sqlstate 'ZK423' THEN NULL;
    END;

    SELECT ticket_id INTO v_tid
      FROM public.check_in_ticket('a1c60000-0000-0000-0000-000000000204','160160');
    IF v_tid <> '7c160000-0000-0000-0000-000000000204' THEN
        RAISE EXCEPTION '[FAIL][4] correct PIN DENIED during wrong-burst lockout (got %) — S013-F0 regression!', v_tid;
    END IF;
    RAISE NOTICE '[PASS][4] S013-F0 throttle preserved: wrong guesses locked (ZK423), correct-PIN entry never blocked';
END $$;
RESET ROLE;

-- =========================================================================
-- [5] vendor_presence RLS: owner-or-team-member (unlike the S018 ledger).
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0016';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.vendor_presence
     WHERE vendor_team_id = current_setting('s016.team_alpha')::uuid;
    IF v_rows = 1 THEN
        RAISE NOTICE '[PASS][5a] Alpha owner sees Alpha''s 1 presence row (the LIVE one from [1]; [2] never inserted a row)';
    ELSE
        RAISE EXCEPTION '[FAIL][5a] Alpha owner saw % presence rows (want 1)', v_rows;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0016';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.vendor_presence
     WHERE vendor_team_id = current_setting('s016.team_alpha')::uuid;
    IF v_rows = 1 THEN
        RAISE NOTICE '[PASS][5b] Alpha''s non-owner TEAM MEMBER also sees Alpha''s presence row (team-visible, unlike the S018 ledger)';
    ELSE
        RAISE EXCEPTION '[FAIL][5b] team member saw % rows (want 1 — team-visible RLS broken)', v_rows;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0016';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.vendor_presence
     WHERE vendor_team_id = current_setting('s016.team_alpha')::uuid;
    IF v_rows = 0 THEN
        RAISE NOTICE '[PASS][5c] Beta''s owner sees ZERO of Alpha''s presence rows (cross-company non-exposure)';
    ELSE
        RAISE EXCEPTION '[FAIL][5c] Beta owner saw % of Alpha''s rows (want 0)', v_rows;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0016';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.vendor_presence;
    IF v_rows = 0 THEN
        RAISE NOTICE '[PASS][5d] unrelated caller sees ZERO vendor_presence rows';
    ELSE
        RAISE EXCEPTION '[FAIL][5d] unrelated caller saw % rows (want 0)', v_rows;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0016';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    INSERT INTO public.vendor_presence (vendor_team_id, gathering_id, credential_id, status)
    VALUES (current_setting('s016.team_alpha')::uuid, '61600000-0000-0000-0000-000000000001',
            '7c160000-0000-0000-0000-000000000203', 'LIVE');
    RAISE EXCEPTION '[FAIL][5e] authenticated direct INSERT into vendor_presence SUCCEEDED (must be RPC-only)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][5e] authenticated denied on direct INSERT into vendor_presence (default-deny)';
END $$;

-- =========================================================================
-- [6] RETURNS TABLE shape: check_in_ticket() has exactly 5 OUT columns,
--     the 5th named vendor_lock_message of type text.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_col_count INT; v_last_name TEXT; v_last_type TEXT;
BEGIN
    -- RETURNS TABLE columns carry proargmode = 't' (distinct from plain OUT
    -- params, mode 'o'), confirmed against this function's live pg_proc row.
    SELECT count(*) INTO v_col_count
      FROM pg_proc p,
           unnest(p.proargnames, p.proargmodes) AS a(name, mode)
     WHERE p.oid = 'public.check_in_ticket(uuid,text)'::regprocedure
       AND a.mode = 't';

    SELECT a.name, format_type(a.typid, NULL) INTO v_last_name, v_last_type
      FROM pg_proc p,
           LATERAL unnest(p.proargnames, p.proargmodes, p.proallargtypes)
               WITH ORDINALITY AS a(name, mode, typid, ord)
     WHERE p.oid = 'public.check_in_ticket(uuid,text)'::regprocedure
       AND a.mode = 't'
     ORDER BY a.ord DESC
     LIMIT 1;

    IF v_col_count = 5 AND v_last_name = 'vendor_lock_message' AND v_last_type = 'text' THEN
        RAISE NOTICE '[PASS][6] check_in_ticket() RETURNS TABLE has 5 OUT columns, 5th = vendor_lock_message text';
    ELSE
        RAISE EXCEPTION '[FAIL][6] col_count=% last_name=% last_type=% (want 5, vendor_lock_message, text)',
            v_col_count, v_last_name, v_last_type;
    END IF;
END $$;

-- =========================================================================
-- [7] (bonus coverage) vendor ticket with NO linked team -> blocked, not
--     raised; the Person still checks in.
-- =========================================================================
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token, vendor_team_id)
VALUES
    ('7c160000-0000-0000-0000-000000000205','61600000-0000-0000-0000-000000000001',
     'a1600000-0000-0000-0000-0000000000aa','a1600000-0000-0000-0000-0000000000aa',
     'vendor','ISSUED','vendor_listing_fee',0,'a1c60000-0000-0000-0000-000000000205',
     NULL);

SET LOCAL ROLE anon;
DO $$
DECLARE v_ticket_id UUID; v_msg TEXT;
BEGIN
    SELECT ticket_id, vendor_lock_message
      INTO v_ticket_id, v_msg
      FROM public.check_in_ticket('a1c60000-0000-0000-0000-000000000205','160160');

    PERFORM set_config('s016.t7_ticket_id', v_ticket_id::text, true);
    PERFORM set_config('s016.t7_msg_notnull', (v_msg IS NOT NULL)::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE
    v_ticket_id UUID := current_setting('s016.t7_ticket_id')::uuid;
    v_msg_notnull BOOLEAN := current_setting('s016.t7_msg_notnull')::boolean;
    v_ticket_status TEXT;
BEGIN
    SELECT status INTO v_ticket_status FROM public.ticket
     WHERE id = '7c160000-0000-0000-0000-000000000205';

    IF v_ticket_id = '7c160000-0000-0000-0000-000000000205'
       AND v_msg_notnull
       AND v_ticket_status = 'CHECKED_IN'
    THEN
        RAISE NOTICE '[PASS][7] unlinked vendor credential: blocked (message set), Person still CHECKED_IN, no raise';
    ELSE
        RAISE EXCEPTION '[FAIL][7] ticket_id=% msg_notnull=% ticket_status=% (want match, true, CHECKED_IN)',
            v_ticket_id, v_msg_notnull, v_ticket_status;
    END IF;
END $$;

DO $$
BEGIN
    RAISE NOTICE '[S016] all assertions passed — vendor credential + scan-time activation (Route A) verified';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S016 suite complete (transaction rolled back; no test data persisted) ---'
