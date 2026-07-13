-- Migration: fn_settle_commission_debt_psp_assert
-- Session: S030 (settlement-webhook-expired-recovery) — plan-gate ruling ③.
-- Parent: 20260705100001_fn_commission_debt_ledger.sql (S018)
--
-- WHY (R018-F1, MED, CONFIRMED — RS018): settle_commission_debt(UUID) clears a
-- vendor's entire outstanding commission debt ON BEING CALLED — it verifies no
-- payment reference and no amount. A spoofed/misrouted/replayed webhook (or one
-- confirming a SMALLER payment) would clear the whole balance: a vendor goes
-- fee_cleared = true without having paid. The assert lives INSIDE the function
-- (founder-ruled) so it is tamper-proof against every future caller, not just
-- the first webhook that gets wired.
--
-- WHAT THIS DOES (forward-only):
--   1. commission_debt_ledger gains a nullable payment_ref TEXT — the PSP
--      (Flutterwave) transaction reference that PROVES the settlement payment.
--      Reconciliation evidence is legal, not just technical (zuka-legal S030
--      F7): the ledger row now cites the real PSP payment of ZUKA's own B2B
--      receivable. Accrual rows never set it.
--   2. A GLOBAL single-column partial UNIQUE index on payment_ref
--      (zuka-security S030 HIGH-2: composite with company would let ONE PSP
--      payment clear TWO companies' debts). The index — not the pre-check —
--      is the race backstop.
--   3. settle_commission_debt(UUID, TEXT, BIGINT): asserts the confirmed PSP
--      amount covers the outstanding balance before anything clears.
--      · under-payment  → REJECTED fail-loud (the old function would have
--        cleared it — that is s027's teeth test).
--      · over-payment   → allowed: settles the FULL outstanding (Ch3G
--        no-partial design preserved), records the ref; the excess is
--        PSP-side human reconciliation, deliberately NOT ledgered (founder-
--        ruled; the ledger records ZUKA's receivable, not PSP cash movements).
--      · same ref, same company     → idempotent no-op (PSP retry).
--      · same ref, DIFFERENT company → fail-loud integrity signal, never
--        swallowed (one PSP payment maps to exactly one company).
--      · A3 (founder-ruled race-loss semantics): two same-ref calls racing →
--        the loser's INSERT hits unique_violation. Catch it, re-read the
--        winning row: same company → idempotent no-op; different company →
--        re-raise. Same-company callers cannot actually race (both serialize
--        on the vendor_company FOR UPDATE) — the catch is the cross-company
--        window + belt-and-suspenders.
--   4. The old 1-arg signature becomes a hard-fail deprecation stub (API law
--      13; the issue_ticket pattern, 20260630180003): kept, REVOKE'd + GRANTed
--      identically, points to the successor. A legacy caller gets a loud
--      diagnostic, never a silent no-proof settlement.
--
-- Posture: both signatures SECURITY DEFINER, REVOKE PUBLIC/anon/authenticated
--   + GRANT service_role only — the NEW signature is a fresh Supabase
--   auto-grant surface (trap 1); both effective ACLs asserted in s027.
--   No auth.uid() check: no client-role caller exists; the GRANT boundary IS
--   the identity binding (S018/S007 reasoning; trap 2 avoided by construction).
--   Events: none emitted here directly — the AFTER INSERT derivation trigger
--   (20260705100001) emits VendorCompanyUnlocked as before; no RAISE follows a
--   successful INSERT (trap 3).
--
-- Authority: S030 plan-gate rulings (founder 2026-07-13) · RS018 §R018-F1 ·
--   DESIGN_Vendor_Marketplace §2 Q6 / Ch3G (full settlement) · ADR-015 ·
--   API laws 1, 7, 13.
-- Forward-only. No rollback migration.

-- ── 1+2. Ledger: the PSP proof column + global uniqueness ────────────────────
ALTER TABLE public.commission_debt_ledger
    ADD COLUMN payment_ref TEXT;

COMMENT ON COLUMN public.commission_debt_ledger.payment_ref IS
    'PSP (Flutterwave) transaction reference proving a settlement payment. '
    'NULL on accrual rows. Globally unique where present — one PSP payment '
    'clears exactly one company''s debt, exactly once (R018-F1, S030).';

CREATE UNIQUE INDEX commission_debt_ledger_payment_ref_uq
    ON public.commission_debt_ledger (payment_ref)
    WHERE payment_ref IS NOT NULL;

-- ── 4. Deprecation stub: the no-proof signature can never settle again ───────
CREATE OR REPLACE FUNCTION public.settle_commission_debt(
    p_vendor_company_id UUID
)
RETURNS TABLE (
    vendor_company_id   UUID,
    fee_cleared         BOOLEAN,
    settled_amount_ugx  BIGINT,
    already_cleared     BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    -- R018-F1 (S030): clearing a debt without proof of payment is no longer
    -- reachable under any argument combination. Not deleted (API law 13 —
    -- the issue_ticket deprecation pattern): a stale caller fails loudly and
    -- diagnostically, never silently succeeds.
    RAISE EXCEPTION 'settle_commission_debt(vendor_company_id) is deprecated (R018-F1): '
        'a settlement requires proof of payment. Use settle_commission_debt('
        'p_vendor_company_id, p_payment_ref, p_amount_ugx) with the verified PSP '
        'transaction reference and confirmed amount.'
        USING ERRCODE = 'feature_not_supported';
END;
$$;

REVOKE EXECUTE ON FUNCTION public.settle_commission_debt(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.settle_commission_debt(UUID)
    TO service_role;

-- ── 3. The proof-bearing settlement ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.settle_commission_debt(
    p_vendor_company_id UUID,
    p_payment_ref       TEXT,
    p_amount_ugx        BIGINT
)
RETURNS TABLE (
    vendor_company_id   UUID,
    fee_cleared         BOOLEAN,
    settled_amount_ugx  BIGINT,
    already_cleared     BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_outstanding_ugx   BIGINT;
    v_ref_company_id    UUID;
BEGIN
    IF p_payment_ref IS NULL OR btrim(p_payment_ref) = '' THEN
        RAISE EXCEPTION 'A settlement requires a non-empty PSP payment reference (R018-F1)'
            USING ERRCODE = 'check_violation';
    END IF;

    IF p_amount_ugx IS NULL OR p_amount_ugx <= 0 THEN
        RAISE EXCEPTION 'A settlement requires a positive confirmed PSP amount, got % (R018-F1)',
            p_amount_ugx
            USING ERRCODE = 'check_violation';
    END IF;

    -- Lock first (S018 fold-in #2, unchanged): before deciding how much to
    -- settle, so two concurrent settle calls for the same company cannot both
    -- read the same stale balance and each insert a settlement.
    PERFORM 1
      FROM public.vendor_company vc
     WHERE vc.id = p_vendor_company_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'vendor_company % not found', p_vendor_company_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Replay / ref-integrity pre-check (all table refs alias-qualified — the
    -- OUT-param collision trap #4 applies to vendor_company_id here).
    SELECT cdl.vendor_company_id
      INTO v_ref_company_id
      FROM public.commission_debt_ledger cdl
     WHERE cdl.payment_ref = p_payment_ref;

    IF FOUND THEN
        IF v_ref_company_id = p_vendor_company_id THEN
            -- PSP retry of an already-recorded settlement: idempotent no-op.
            RETURN QUERY SELECT p_vendor_company_id, true, 0::BIGINT, true;
            RETURN;
        END IF;
        -- One PSP payment maps to exactly one company. Never swallowed.
        RAISE EXCEPTION 'payment_ref % already settled a different vendor company — integrity signal, refusing',
            p_payment_ref
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT COALESCE(
               SUM(CASE WHEN cdl.entry_type = 'accrual'
                        THEN cdl.amount_ugx
                        ELSE -cdl.amount_ugx
                   END),
               0
           )
      INTO v_outstanding_ugx
      FROM public.commission_debt_ledger cdl
     WHERE cdl.vendor_company_id = p_vendor_company_id;

    IF v_outstanding_ugx <= 0 THEN
        -- Idempotent no-op: already cleared, nothing to settle.
        RETURN QUERY
        SELECT p_vendor_company_id, true, 0::BIGINT, true;
        RETURN;
    END IF;

    -- R018-F1: the assert. Under-payment can NEVER clear debt.
    IF p_amount_ugx < v_outstanding_ugx THEN
        RAISE EXCEPTION 'Confirmed PSP amount % UGX is below the outstanding balance % UGX for vendor company % — refusing to clear debt (R018-F1)',
            p_amount_ugx, v_outstanding_ugx, p_vendor_company_id
            USING ERRCODE = 'check_violation';
    END IF;

    BEGIN
        INSERT INTO public.commission_debt_ledger (
            vendor_company_id, entry_type, amount_ugx, source_gathering_id, payment_ref
        )
        VALUES (
            p_vendor_company_id, 'settlement', v_outstanding_ugx, NULL, p_payment_ref
        );
        -- AFTER INSERT trigger (20260705100001) recomputes and flips
        -- fee_cleared -> true, emitting VendorCompanyUnlocked, same tx.
    EXCEPTION WHEN unique_violation THEN
        -- A3 (founder-ruled): same-ref race loser. Re-read the winning row.
        SELECT cdl.vendor_company_id
          INTO v_ref_company_id
          FROM public.commission_debt_ledger cdl
         WHERE cdl.payment_ref = p_payment_ref;

        IF v_ref_company_id = p_vendor_company_id THEN
            -- Normal PSP-retry race: the winner already recorded this exact
            -- settlement. Idempotent no-op, not a false 5xx alert.
            RETURN QUERY SELECT p_vendor_company_id, true, 0::BIGINT, true;
            RETURN;
        END IF;
        -- Cross-company ref collision: integrity signal — re-raise.
        RAISE;
    END;

    RETURN QUERY
    SELECT p_vendor_company_id, true, v_outstanding_ugx, false;
END;
$$;

-- Trap 1: the 3-arg signature is a FRESH auto-grant surface — Supabase grants
-- EXECUTE to PUBLIC (covers anon/authenticated) on every new public function.
-- A vendor must not self-settle a debt they haven't paid.
REVOKE EXECUTE ON FUNCTION public.settle_commission_debt(UUID, TEXT, BIGINT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.settle_commission_debt(UUID, TEXT, BIGINT)
    TO service_role;
