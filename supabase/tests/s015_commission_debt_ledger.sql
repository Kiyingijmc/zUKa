-- =====================================================================
-- S015 (commission-debt-ledger) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S018 (vendor-commission-lock, "Vendor Session C").
-- Suite number: s015 is the next free suite number in this codebase's
-- numbering (S011 through S017 only touched suites s004-s014; s015 was
-- never taken — see docs/sessions/NEXT.md §1). Fixture UUIDs below are
-- suffixed ...0015 to match THIS SUITE's number, not the S018 session
-- number, keeping the established "suffix = suite number" convention
-- intact for any future cross-suite tooling.
--
-- Scope (migrations under test):
--   20260705100000_commission_debt_ledger.sql
--     (append-only table + CHECKs + owner-only RLS via new
--      _vendor_company_ids_owned_by_caller() helper)
--   20260705100001_fn_commission_debt_ledger.sql
--     (fee_cleared derivation trigger + settle_commission_debt() RPC)
--
-- Design authority: DESIGN_Vendor_Marketplace.md §2 Q6 / §4 / §7 step 4.
--   ADR-015 (append-only), ADR-022 (circular-RLS SECURITY DEFINER helper
--   pattern, reused narrower here). Vol 14 Ch10/Ch15. Vol 23 Ch6/Ch9.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on
-- failure so a broken invariant aborts the run non-zero.
--
-- Assertions:
--   [1]  Append-only: UPDATE on commission_debt_ledger is rejected.
--   [2]  Append-only: DELETE on commission_debt_ledger is rejected.
--   [3]  CHECK: amount_ugx = 0 rejected; amount_ugx < 0 rejected.
--   [4]  CHECK: entry_type outside ('accrual','settlement') rejected.
--   [5]  A single accrual flips fee_cleared true -> false; exactly one
--        VendorCompanyLocked event fires.
--   [6]  A second accrual while already false does NOT fire a duplicate
--        VendorCompanyLocked (no-op on the flag = no-op on the event).
--   [7]  A partial DIRECT settlement (less than the outstanding balance)
--        leaves fee_cleared FALSE — "other unsettled accrual remains ->
--        stays false" (DoD-mandated case), no premature Unlocked event.
--   S030 RECONCILE (2026-07-13, same pattern as S021's s016 reconcile):
--   settle_commission_debt(UUID) became a hard-fail deprecation stub — the
--   live surface is settle_commission_debt(UUID, payment_ref, amount) with
--   the R018-F1 proof assert. [8]/[9] now settle via the 3-arg form (same
--   scenario intent: full settlement of the remaining balance, then
--   idempotent replay); [10] denies on the LIVE 3-arg surface and checks
--   both signatures' effective ACLs. The proof-assert semantics themselves
--   (under-payment, cross-company ref, replay) are s027's job.
--
--   [8]  settle_commission_debt() on the remaining balance flips
--        fee_cleared true, returns the correct settled_amount_ugx, fires
--        exactly one VendorCompanyUnlocked.
--   [9]  settle_commission_debt() is idempotent: calling it again on an
--        already-cleared company is a no-op (already_cleared=true,
--        settled_amount_ugx=0, no new ledger row, no duplicate event).
--   [10] settle_commission_debt(): anon and authenticated are BOTH denied
--        (insufficient_privilege); service_role retains EXECUTE.
--   [11] RLS: Company Alpha's owner sees only Alpha's ledger rows, never
--        Company Beta's (cross-company non-exposure).
--   [12] RLS: a non-owner TEAM MEMBER of Alpha (judgment call #2 — the new
--        owner-only helper is deliberately narrower than S011's
--        owner-or-member helper) sees ZERO rows on Alpha's own ledger.
--   [13] RLS: anon sees zero rows (no anon SELECT policy at all).
--   [14] No client role can INSERT directly (authenticated denied;
--        default-deny, no INSERT policy + no table GRANT).
--
-- Concurrency note (honest, not fabricated): the FOR-UPDATE row-lock
-- discipline in both the trigger and settle_commission_debt() is verified
-- by code inspection (the lock statement executes first, before any
-- balance read) and functionally by [5]-[9]'s sequential-write chain
-- proving the aggregate stays correct across repeated writes to the same
-- company. A true two-session concurrent-write harness is NOT built here
-- — this mirrors the codebase's own standing, previously-logged gap
-- (R010-F2: "two-session concurrency test harness... currently only
-- inferred correct by static review, never exercised by a real concurrent
-- test"), not a new omission specific to this suite. Logged again in
-- docs/sessions/_INDEX.md backlog rather than silently accepted.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0015)
--   auth_a / person_a: Owner Alpha    (owns vendor_company Alpha)
--   auth_b / person_b: Owner Beta     (owns vendor_company Beta, RLS control)
--   auth_c / person_c: Team Member C  (member of Alpha's team, NOT owner)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0015'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0015'),
    ('cccccccc-cccc-cccc-cccc-cccccccc0015');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111110015',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0015', 'Owner Alpha S015', '+256700000151', true),
    ('22222222-2222-2222-2222-222222220015',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0015', 'Owner Beta S015', '+256700000152', true),
    ('33333333-3333-3333-3333-333333330015',
     'cccccccc-cccc-cccc-cccc-cccccccc0015', 'Team Member C S015', '+256700000153', true);

-- vendor_company Alpha (owner A) + Beta (owner B) — via the S011 RPC so
-- ownership + defaults (fee_cleared DEFAULT true) are set exactly as
-- production code sets them, not hand-inserted.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0015';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_id UUID;
BEGIN
    v_id := public.create_vendor_company('Alpha Vendor Co S015', NULL, NULL);
    PERFORM set_config('s015.company_alpha', v_id::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0015';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_id UUID;
BEGIN
    v_id := public.create_vendor_company('Beta Vendor Co S015', NULL, NULL);
    PERFORM set_config('s015.company_beta', v_id::text, true);
END $$;

-- A team under Alpha, with Team Member C added — to prove [12] (owner-only
-- RLS excludes even a legitimate team member).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0015';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID;
BEGIN
    v_company := current_setting('s015.company_alpha')::uuid;
    v_team := public.create_vendor_team(v_company, 'Alpha Crew S015');
    PERFORM set_config('s015.team_alpha', v_team::text, true);
END $$;

RESET ROLE;
INSERT INTO public.vendor_team_member (vendor_team_id, person_id)
VALUES (current_setting('s015.team_alpha')::uuid, '33333333-3333-3333-3333-333333330015');

DO $$
BEGIN
    RAISE NOTICE '[SETUP] Alpha=% Beta=%', current_setting('s015.company_alpha'), current_setting('s015.company_beta');
END $$;

-- =========================================================================
-- [1] Append-only: UPDATE rejected
-- =========================================================================
RESET ROLE;
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES (current_setting('s015.company_alpha')::uuid, 'accrual', 10000);

DO $$
DECLARE v_denied BOOLEAN := false;
BEGIN
    BEGIN
        UPDATE public.commission_debt_ledger
           SET amount_ugx = 99999
         WHERE vendor_company_id = current_setting('s015.company_alpha')::uuid;
    EXCEPTION WHEN raise_exception THEN
        -- P0001, the specific errcode commission_debt_ledger_append_only() raises.
        -- Narrow on purpose (S016/S017 discipline): any OTHER error propagates
        -- and hard-fails the suite (wrong rejection mechanism is a regression).
        v_denied := true;
    END;
    IF v_denied THEN
        RAISE NOTICE '[PASS][1] UPDATE on commission_debt_ledger is rejected (append-only)';
    ELSE
        RAISE EXCEPTION '[FAIL][1] UPDATE on commission_debt_ledger SUCCEEDED (ledger mutated!)';
    END IF;
END $$;

-- =========================================================================
-- [2] Append-only: DELETE rejected
-- =========================================================================
DO $$
DECLARE v_denied BOOLEAN := false;
BEGIN
    BEGIN
        DELETE FROM public.commission_debt_ledger
         WHERE vendor_company_id = current_setting('s015.company_alpha')::uuid;
    EXCEPTION WHEN raise_exception THEN
        -- P0001 — same narrow-errcode discipline as [1].
        v_denied := true;
    END;
    IF v_denied THEN
        RAISE NOTICE '[PASS][2] DELETE on commission_debt_ledger is rejected (append-only)';
    ELSE
        RAISE EXCEPTION '[FAIL][2] DELETE on commission_debt_ledger SUCCEEDED (row deleted!)';
    END IF;
END $$;

-- =========================================================================
-- [3] CHECK: amount_ugx > 0
-- =========================================================================
DO $$
DECLARE v_sqlstate TEXT;
BEGIN
    BEGIN
        INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
        VALUES (current_setting('s015.company_alpha')::uuid, 'accrual', 0);
        RAISE EXCEPTION '[FAIL][3a] amount_ugx=0 insert SUCCEEDED (should raise check_violation)';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE '[PASS][3a] amount_ugx=0 rejected with check_violation';
    END;

    BEGIN
        INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
        VALUES (current_setting('s015.company_alpha')::uuid, 'accrual', -500);
        RAISE EXCEPTION '[FAIL][3b] amount_ugx=-500 insert SUCCEEDED (should raise check_violation)';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE '[PASS][3b] negative amount_ugx rejected with check_violation';
    END;
END $$;

-- =========================================================================
-- [4] CHECK: entry_type IN ('accrual','settlement')
-- =========================================================================
DO $$
BEGIN
    BEGIN
        INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
        VALUES (current_setting('s015.company_alpha')::uuid, 'bogus_type', 1000);
        RAISE EXCEPTION '[FAIL][4] invalid entry_type SUCCEEDED (should raise check_violation)';
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE '[PASS][4] invalid entry_type rejected with check_violation';
    END;
END $$;

-- =========================================================================
-- [5] Single accrual flips fee_cleared true -> false; exactly one
--     VendorCompanyLocked event (the [1] setup accrual of 10000 already
--     did this — assert its effect here).
-- =========================================================================
DO $$
DECLARE v_fee_cleared BOOLEAN; v_locked_count INT;
BEGIN
    SELECT fee_cleared INTO v_fee_cleared FROM public.vendor_company
     WHERE id = current_setting('s015.company_alpha')::uuid;

    SELECT count(*) INTO v_locked_count FROM public.domain_events
     WHERE aggregate_id = current_setting('s015.company_alpha')::uuid
       AND event_type = 'VendorCompanyLocked';

    IF v_fee_cleared = false AND v_locked_count = 1 THEN
        RAISE NOTICE '[PASS][5] first accrual flipped fee_cleared to false; exactly 1 VendorCompanyLocked';
    ELSE
        RAISE EXCEPTION '[FAIL][5] fee_cleared=% locked_events=% (want false, 1)', v_fee_cleared, v_locked_count;
    END IF;
END $$;

-- =========================================================================
-- [6] Second accrual while already false: no duplicate VendorCompanyLocked
-- =========================================================================
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES (current_setting('s015.company_alpha')::uuid, 'accrual', 20000);
-- Alpha's outstanding balance is now 30000 (10000 + 20000).

DO $$
DECLARE v_fee_cleared BOOLEAN; v_locked_count INT;
BEGIN
    SELECT fee_cleared INTO v_fee_cleared FROM public.vendor_company
     WHERE id = current_setting('s015.company_alpha')::uuid;

    SELECT count(*) INTO v_locked_count FROM public.domain_events
     WHERE aggregate_id = current_setting('s015.company_alpha')::uuid
       AND event_type = 'VendorCompanyLocked';

    IF v_fee_cleared = false AND v_locked_count = 1 THEN
        RAISE NOTICE '[PASS][6] second accrual: still false, still exactly 1 VendorCompanyLocked (no duplicate)';
    ELSE
        RAISE EXCEPTION '[FAIL][6] fee_cleared=% locked_events=% (want false, still 1)', v_fee_cleared, v_locked_count;
    END IF;
END $$;

-- =========================================================================
-- [7] Partial DIRECT settlement leaves fee_cleared FALSE — "other unsettled
--     accrual remains -> stays false" (DoD-mandated case). Alpha's balance:
--     30000 - 20000 = 10000, still > 0.
-- =========================================================================
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES (current_setting('s015.company_alpha')::uuid, 'settlement', 20000);

DO $$
DECLARE v_fee_cleared BOOLEAN; v_unlocked_count INT;
BEGIN
    SELECT fee_cleared INTO v_fee_cleared FROM public.vendor_company
     WHERE id = current_setting('s015.company_alpha')::uuid;

    SELECT count(*) INTO v_unlocked_count FROM public.domain_events
     WHERE aggregate_id = current_setting('s015.company_alpha')::uuid
       AND event_type = 'VendorCompanyUnlocked';

    IF v_fee_cleared = false AND v_unlocked_count = 0 THEN
        RAISE NOTICE '[PASS][7] partial settlement (20000 of 30000): fee_cleared stays false, no premature Unlocked';
    ELSE
        RAISE EXCEPTION '[FAIL][7] fee_cleared=% unlocked_events=% (want false, 0)', v_fee_cleared, v_unlocked_count;
    END IF;
END $$;

-- =========================================================================
-- [8] settle_commission_debt() on the remaining 10000 balance -> true,
--     exactly one VendorCompanyUnlocked, correct settled_amount_ugx.
-- =========================================================================
DO $$
DECLARE v_fee_cleared BOOLEAN; v_settled BIGINT; v_already BOOLEAN; v_unlocked_count INT;
BEGIN
    SELECT fee_cleared, settled_amount_ugx, already_cleared
      INTO v_fee_cleared, v_settled, v_already
      FROM public.settle_commission_debt(current_setting('s015.company_alpha')::uuid,
                                          'FLW-S015-RECON-8', 10000);

    SELECT count(*) INTO v_unlocked_count FROM public.domain_events
     WHERE aggregate_id = current_setting('s015.company_alpha')::uuid
       AND event_type = 'VendorCompanyUnlocked';

    IF v_fee_cleared = true AND v_settled = 10000 AND v_already = false AND v_unlocked_count = 1 THEN
        RAISE NOTICE '[PASS][8] settle_commission_debt() settled remaining 10000; fee_cleared=true; 1 VendorCompanyUnlocked';
    ELSE
        RAISE EXCEPTION '[FAIL][8] fee_cleared=% settled=% already=% unlocked_events=% (want true,10000,false,1)',
            v_fee_cleared, v_settled, v_already, v_unlocked_count;
    END IF;
END $$;

-- =========================================================================
-- [9] Idempotent double-settle: no-op, no new ledger row, no duplicate event
-- =========================================================================
DO $$
DECLARE
    v_fee_cleared BOOLEAN; v_settled BIGINT; v_already BOOLEAN;
    v_unlocked_count INT; v_ledger_rows INT;
BEGIN
    SELECT fee_cleared, settled_amount_ugx, already_cleared
      INTO v_fee_cleared, v_settled, v_already
      FROM public.settle_commission_debt(current_setting('s015.company_alpha')::uuid,
                                          'FLW-S015-RECON-8', 10000);

    SELECT count(*) INTO v_unlocked_count FROM public.domain_events
     WHERE aggregate_id = current_setting('s015.company_alpha')::uuid
       AND event_type = 'VendorCompanyUnlocked';

    SELECT count(*) INTO v_ledger_rows FROM public.commission_debt_ledger
     WHERE vendor_company_id = current_setting('s015.company_alpha')::uuid;

    -- ledger so far: accrual 10000, accrual 20000, settlement 20000,
    -- settlement 10000 = 4 rows. A second settle call must add none.
    IF v_fee_cleared = true AND v_settled = 0 AND v_already = true
       AND v_unlocked_count = 1 AND v_ledger_rows = 4 THEN
        RAISE NOTICE '[PASS][9] double-settle is idempotent: no-op, no new row, no duplicate event';
    ELSE
        RAISE EXCEPTION '[FAIL][9] fee_cleared=% settled=% already=% unlocked=% ledger_rows=% (want true,0,true,1,4)',
            v_fee_cleared, v_settled, v_already, v_unlocked_count, v_ledger_rows;
    END IF;
END $$;

-- =========================================================================
-- [10] settle_commission_debt() grant hygiene
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0015';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.settle_commission_debt(current_setting('s015.company_alpha')::uuid,
                                          'FLW-S015-10A', 10000);
    RAISE EXCEPTION '[FAIL][10a] authenticated called settle_commission_debt SUCCESSFULLY (must be service_role-only)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][10a] authenticated (even the company owner) denied on settle_commission_debt';
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.settle_commission_debt(current_setting('s015.company_alpha')::uuid,
                                          'FLW-S015-10B', 10000);
    RAISE EXCEPTION '[FAIL][10b] anon called settle_commission_debt SUCCESSFULLY (must be service_role-only)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][10b] anon denied on settle_commission_debt';
END $$;

RESET ROLE;
DO $$
DECLARE v_has_priv BOOLEAN;
BEGIN
    SELECT has_function_privilege('service_role',
        'public.settle_commission_debt(uuid)', 'EXECUTE')
       AND has_function_privilege('service_role',
        'public.settle_commission_debt(uuid,text,bigint)', 'EXECUTE')
      INTO v_has_priv;
    IF v_has_priv THEN
        RAISE NOTICE '[PASS][10c] service_role retains EXECUTE on both settle_commission_debt signatures';
    ELSE
        RAISE EXCEPTION '[FAIL][10c] service_role does NOT have EXECUTE on both settle_commission_debt signatures';
    END IF;
END $$;

-- =========================================================================
-- [11] RLS: Alpha's owner sees only Alpha's ledger, never Beta's
-- =========================================================================
-- Give Beta its own accrual so there is something to wrongly leak.
RESET ROLE;
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES (current_setting('s015.company_beta')::uuid, 'accrual', 7500);

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0015';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_alpha_rows INT; v_beta_rows INT;
BEGIN
    SELECT count(*) INTO v_alpha_rows FROM public.commission_debt_ledger
     WHERE vendor_company_id = current_setting('s015.company_alpha')::uuid;
    SELECT count(*) INTO v_beta_rows FROM public.commission_debt_ledger
     WHERE vendor_company_id = current_setting('s015.company_beta')::uuid;

    IF v_alpha_rows = 4 AND v_beta_rows = 0 THEN
        RAISE NOTICE '[PASS][11] Alpha owner sees own 4 ledger rows, 0 of Beta''s';
    ELSE
        RAISE EXCEPTION '[FAIL][11] alpha_rows=% beta_rows=% (want 4, 0 — cross-company leak)', v_alpha_rows, v_beta_rows;
    END IF;
END $$;

-- =========================================================================
-- [12] RLS: a non-owner TEAM MEMBER of Alpha sees ZERO rows on Alpha's own
--      ledger (judgment call #2 — owner-only, narrower than vendor_company's
--      own owner-or-member visibility).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0015';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.commission_debt_ledger
     WHERE vendor_company_id = current_setting('s015.company_alpha')::uuid;

    IF v_rows = 0 THEN
        RAISE NOTICE '[PASS][12] Alpha''s non-owner team member sees 0 ledger rows (owner-only RLS holds)';
    ELSE
        RAISE EXCEPTION '[FAIL][12] team member saw % ledger rows (want 0 — owner-only RLS breached)', v_rows;
    END IF;
END $$;

-- =========================================================================
-- [13] RLS: anon sees zero rows (no anon SELECT policy at all)
-- =========================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.commission_debt_ledger;
    IF v_rows = 0 THEN
        RAISE NOTICE '[PASS][13] anon sees 0 commission_debt_ledger rows (RLS backstop)';
    ELSE
        RAISE EXCEPTION '[FAIL][13] anon saw % rows (want 0)', v_rows;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    -- Clean-apply truth: no migration grants anon SELECT on this money table
    -- (the Supabase auto-grant trap is EXECUTE-on-functions, not SELECT-on-
    -- tables). Denied at the privilege level is STRONGER than RLS-returns-0.
    RAISE NOTICE '[PASS][13] anon denied on commission_debt_ledger at the privilege level (no SELECT grant)';
END $$;

-- =========================================================================
-- [14] No client role can INSERT directly (default-deny)
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0015';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
    VALUES (current_setting('s015.company_alpha')::uuid, 'accrual', 1);
    RAISE EXCEPTION '[FAIL][14] authenticated direct INSERT SUCCEEDED (must be RPC/trigger-only)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][14] authenticated denied on direct INSERT into commission_debt_ledger';
END $$;

DO $$
BEGIN
    RAISE NOTICE '[S015] all assertions passed — commission lock (ledger + derivation + settle RPC) verified';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S015 suite complete (transaction rolled back; no test data persisted) ---'
