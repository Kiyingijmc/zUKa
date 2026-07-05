-- Migration: fn_commission_debt_ledger
-- Session: S018 (vendor-commission-lock) — VENDOR SESSION C
-- Parent: 20260705100000_commission_debt_ledger.sql
--
-- Capability: (1) the fee_cleared derivation trigger — recomputes
--             vendor_company.fee_cleared from the ledger balance on every
--             ledger write, race-safe via FOR UPDATE; (2) settle_commission_debt()
--             — the only RPC that writes a 'settlement' row, service_role-only.
-- Authority:  DESIGN_Vendor_Marketplace.md §2 Q6 / §4 / §7 step 4.
--             ADR-015 (append-only), ADR-014 (no automated punitive action —
--             this trigger only maintains a mechanical cache; it does not
--             revoke or ban anything). Vol 20 Ch2 (state changes emit
--             DomainEvents). Vol 14 Ch15 (event registry, updated same-commit
--             — see docs/architecture/bible-v4/14_Ticketing_Commerce.md).
--
-- Derivation model — balance, not per-entry matching: outstanding debt is
-- SUM(accrual amounts) - SUM(settlement amounts) over the whole ledger for a
-- company; fee_cleared := (outstanding <= 0). The design doc's prose
-- ("a settlement... sets it true only if no other unsettled entries remain")
-- describes per-entry matching; this is the equivalent, simpler condition for
-- a full-settlement design (settle_commission_debt() always pays the entire
-- outstanding balance in one entry, so "no unsettled entries remain" and
-- "balance <= 0" coincide). Logged explicitly (S018 plan-gate fold-in #4) so
-- this isn't read as unreviewed drift from the design doc.
--
-- Race safety: the trigger locks the vendor_company row (SELECT ... FOR
-- UPDATE) before reading the old flag or recomputing the balance. Two
-- concurrent ledger inserts for the same company therefore serialize on that
-- row lock — the second trigger's balance read only proceeds once the first
-- has committed its own insert, so it always sees a consistent, complete
-- ledger. Same discipline as S009 (expire_pending_tickets) / S013 (PIN
-- throttle). settle_commission_debt() additionally takes this same lock
-- itself, first, before deciding the settlement amount (S018 plan-gate
-- fold-in #2) — without that, two concurrent settle calls could both read
-- the same stale outstanding balance and each insert a settlement, overpaying
-- a debt that was only owed once.
--
-- PL/pgSQL RETURNS TABLE ambiguous-column trap (project memory; found S008):
-- output columns are also implicit OUT-parameters. settle_commission_debt()'s
-- OUT columns include "vendor_company_id" and "fee_cleared", both of which
-- are real column names on tables this function queries. Every table
-- reference below is alias-qualified (vc., cdl.) and every computed value is
-- assigned to a v_-prefixed local before the final RETURN QUERY — the same
-- discipline confirm_ticket_payment (S007) already uses for its own
-- OUT-column/table-column collision (its "status" output vs ticket.status).
--
-- Events: VendorCompanyLocked (flag flips true→false) / VendorCompanyUnlocked
-- (false→true) emitted from the trigger, only when the flag actually
-- changes (no duplicate events from repeated accruals while already locked).
-- Inserted strictly after the vendor_company UPDATE and with no possible
-- raise afterward — avoids the INSERT-then-RAISE-eats-the-event trap (trap
-- #3 / project memory, found S007).
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. Derivation trigger — fires on every ledger insert (this session's
--    settlements AND a future session's accruals alike; the mechanism does
--    not care which wrote the row).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._commission_debt_ledger_recompute_fee_cleared()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_old_fee_cleared BOOLEAN;
    v_outstanding_ugx BIGINT;
    v_new_fee_cleared BOOLEAN;
BEGIN
    -- Lock first: serializes any concurrent ledger write for this company.
    SELECT vc.fee_cleared INTO v_old_fee_cleared
      FROM public.vendor_company vc
     WHERE vc.id = NEW.vendor_company_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'vendor_company % not found for ledger entry %',
            NEW.vendor_company_id, NEW.id
            USING ERRCODE = 'foreign_key_violation';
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
     WHERE cdl.vendor_company_id = NEW.vendor_company_id;

    v_new_fee_cleared := (v_outstanding_ugx <= 0);

    IF v_new_fee_cleared IS DISTINCT FROM v_old_fee_cleared THEN
        UPDATE public.vendor_company
           SET fee_cleared = v_new_fee_cleared
         WHERE id = NEW.vendor_company_id;

        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'VendorCompany', NEW.vendor_company_id,
            CASE WHEN v_new_fee_cleared THEN 'VendorCompanyUnlocked' ELSE 'VendorCompanyLocked' END,
            1,
            jsonb_build_object(
                'vendor_company_id', NEW.vendor_company_id,
                'outstanding_ugx', v_outstanding_ugx,
                'triggering_ledger_entry_id', NEW.id,
                'triggering_entry_type', NEW.entry_type
            ),
            jsonb_build_object('source', 'trigger:commission_debt_ledger_recompute_fee_cleared', 'version', 1),
            NULL
        );
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER commission_debt_ledger_recompute_fee_cleared
    AFTER INSERT ON public.commission_debt_ledger
    FOR EACH ROW EXECUTE FUNCTION public._commission_debt_ledger_recompute_fee_cleared();

-- Hygiene (zuka-security LOW, S018 gate): not exploitable as an RPC — a
-- RETURNS trigger function cannot be invoked outside trigger context and
-- PostgREST doesn't expose it — but every other SECURITY DEFINER function in
-- this codebase carries an explicit REVOKE, closing the Supabase
-- auto-EXECUTE-grant trap by convention rather than by relying on this
-- function's shape to save it.
REVOKE EXECUTE ON FUNCTION public._commission_debt_ledger_recompute_fee_cleared()
    FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. settle_commission_debt() — writes the settlement entry.
--    service_role-only, mirrors confirm_ticket_payment()'s exact posture
--    (S007): the only legitimate caller is a backend fee-payment confirmation
--    path (Session D's future Flutterwave vendor-fee webhook), never a
--    logged-in vendor directly — "a vendor must not self-settle a debt they
--    haven't paid" (NEXT.md §2 item 3). No auth.uid() check inside: there is
--    no client-role caller at all, so the GRANT boundary IS the identity
--    binding (same reasoning as confirm_ticket_payment; trap #2 avoided by
--    construction — current_user is never referenced).
--
--    Idempotent: settling an already-cleared company (outstanding <= 0) is a
--    no-op — no zero/negative-amount row is ever inserted (which would also
--    violate commission_debt_ledger_amount_ugx_chk), matching
--    confirm_ticket_payment's "second delivery for an already-terminal state
--    is a no-op" idempotency shape. Always settles the FULL outstanding
--    balance in a single entry — matches Ch3G "instant unlock, no appeal
--    queue, no partial-payment grace queue" simplicity.
-- ---------------------------------------------------------------------------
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
DECLARE
    v_outstanding_ugx BIGINT;
BEGIN
    -- Lock first (fold-in #2): before deciding how much to settle, so two
    -- concurrent settle calls for the same company cannot both read the same
    -- stale balance and each insert a settlement.
    PERFORM 1
      FROM public.vendor_company vc
     WHERE vc.id = p_vendor_company_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'vendor_company % not found', p_vendor_company_id
            USING ERRCODE = 'no_data_found';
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

    INSERT INTO public.commission_debt_ledger (
        vendor_company_id, entry_type, amount_ugx, source_gathering_id
    )
    VALUES (
        p_vendor_company_id, 'settlement', v_outstanding_ugx, NULL
    );
    -- AFTER INSERT trigger above recomputes and flips fee_cleared -> true,
    -- emitting VendorCompanyUnlocked, in the same transaction.

    RETURN QUERY
    SELECT p_vendor_company_id, true, v_outstanding_ugx, false;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.settle_commission_debt(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.settle_commission_debt(UUID)
    TO service_role;
