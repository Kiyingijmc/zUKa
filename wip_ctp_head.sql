-- Migration: fn_confirm_ticket_payment_revoked_credential
-- Session: S091 (organiser-remove-vendor-rpc) — REVIEW REPAIR, applying RS091's
--   CHANGES verdict (docs/session-reviews/RS091.md, finding RS091-F1 HIGH).
-- Parent: 20260714090000_fn_confirm_ticket_payment_inflight_gathering_terminal_guard.sql (S032).
--
-- BYTE-PRESERVATION PROOF (trap-9 corollary, _TEMPLATE §4a): this body was
-- generated programmatically from `prosrc` of the LIVE function and edited in
-- exactly ONE anchored place — NEVER retyped, NEVER rebuilt from a historical
-- migration file. Reproducible in one query:
--   SELECT md5(prosrc) FROM pg_proc
--    WHERE oid = 'public.confirm_ticket_payment'::regproc;
--   BEFORE (S032 live body) = 125d5c04cd27bc3a695e848397c713da
--   AFTER  (this body)      = 4f2a1e3e2e00a5cbbc3cba30c9ba6f4a
-- The complete semantic diff is ONE hunk: a new `IF v_status = 'REVOKED'` branch
-- inserted between the end of the S030 EXPIRED-recovery branch and the
-- `v_status <> 'PAYMENT_PENDING'` RAISE. Not one byte of any existing branch
-- changed — the signature, the RETURNS TABLE shape, the idempotent no-op set,
-- the MISMATCH posture, the EXPIRED recovery and the in-flight gathering-terminal
-- guard are all untouched (CREATE OR REPLACE, so grants and the exact-signature
-- teeth in s027/s018 survive).
--
-- WHY (RS091-F1, HIGH — CONFIRMED): S091 shipped remove_vendor
-- (20260731100000), the first and only writer of ticket.status = 'REVOKED' in
-- the codebase, and did not sweep the readers of that column. This function is
-- the load-bearing one. A vendor credential is minted THROUGH
-- initiate_ticket_purchase (20260708110001:188-192): it is born PAYMENT_PENDING
-- carrying a real Flutterwave tx_ref and a PaymentIntentCreated event, and it
-- stays that way for the whole MoMo confirm + 3x30min retry window — which is
-- exactly when an organiser removes a no-show. Pre-repair, a verified-successful
-- delivery for a credential revoked mid-flight fell to
--   RAISE 'Ticket % is in status % — confirm_ticket_payment only accepts
--          PAYMENT_PENDING'  (check_violation)
-- flutterwave-webhook 500'd on it (functions/flutterwave-webhook/index.ts:150-153),
-- Flutterwave retried and 500'd each time, and the vendor's UGX 100,000 sat at
-- the PSP against a dead credential with NO PaymentIntentVerified, NO
-- PaidTicketRefundQueued and NOTHING in the human refund queue: the exact
-- "paid ticket lost" class S030/S031/S032 spent three sessions closing,
-- re-opened on a new path.
--
-- WHAT CHANGES (RS091-F1 fix (b), the review's preferred option because it
-- matches this codebase's own posture), on the REVOKED status ONLY:
--   * p_status = 'failed'      → idempotent no-op, already_processed = true.
--                                Nothing was collected; nothing is owed.
--   * already-paid replay      → idempotent no-op. remove_vendor also accepts
--     (PaymentIntentVerified     ISSUED/CHECKED_IN credentials; those were paid
--      already exists)           once and keep their slot. A late/duplicate
--                                delivery for that old tx_ref must not queue a
--                                second refund. NO-OP rather than the EXPIRED
--                                branch's RAISE — raising is what re-creates the
--                                webhook 500-loop this repair exists to kill.
--   * amount/currency mismatch → PaymentIntentFailed + 'MISMATCH', no
--                                transition (S007/S031 posture: never queue a
--                                refund for a sum we do not trust).
--   * genuine verified payment → REFUND_QUEUED + PaymentIntentVerified +
--                                PaidTicketRefundQueued with
--                                reason = 'credential_revoked_before_confirmation'.
-- Every other status routes exactly as before.
--
-- EVENTS (ADR-015): no new event type, no Vol 14 Ch15 edit — a FIFTH `reason`
-- payload value on the existing PaidTicketRefundQueued, exactly the precedent
-- the parent's header sets for the fourth (20260714090000:60-62). Events LAST;
-- no RAISE after any INSERT (trap 3).
--
-- CAPACITY / CROSS-FUNCTION INVARIANT (paired with 20260801100000, RS091-F2):
-- the never-paid credential's tier slot is released ONCE, by remove_vendor, at
-- revocation. This branch therefore touches gathering_tier on NO path — a
-- release here would be the second decrement for one reservation. The paired
-- migration is the other half of this repair; read them together.
--
-- MONEY POSTURE (ADR-014, ADR-026, NPS Act 2020): the refund is queued for a
-- HUMAN to execute against Flutterwave. No auto-refund, wallet frozen, funds
-- stay at the PSP. ZUKA is not an aggregator and this changes nothing about
-- that. (RS091-F4: the S091 spec front-matter stamped touches_money: false and
-- routed this diff around the money gates — the flag was wrong; a diff that
-- writes ticket.status is money-touching by construction.)
--
-- OUT OF SCOPE: refunding an ALREADY-PAID revoked credential (ISSUED /
-- CHECKED_IN — the settlement follow-up's, counsel-adjacent) · Flutterwave
-- refund API · Edge Function changes (REFUND_QUEUED and REVOKED both already
-- return 200 — index.ts only 409s on MISMATCH) · client changes.
--
-- Authority: RS091-F1 · ADR-014 · ADR-015 · ADR-026 · Vol 14 Ch3/Ch10/Ch15 ·
--            S007 MISMATCH posture · S030/S031/S032 paid-ticket-lost lineage.
-- Posture unchanged: SECURITY DEFINER, service_role-only. Grants re-stated
-- (trap 1). Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.confirm_ticket_payment(
    p_tx_ref        TEXT,
    p_flw_tx_id     TEXT,
    p_status        TEXT,      -- 'successful' | 'failed' (Flutterwave v3 data.status values)
    p_amount_ugx    BIGINT,
    p_currency      TEXT
)
RETURNS TABLE (
    ticket_id           UUID,
    status              TEXT,
    already_processed   BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$