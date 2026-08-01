-- Migration: fn_remove_vendor_tier_slot_release
-- Session: S091 (organiser-remove-vendor-rpc) — REVIEW REPAIR, applying RS091's
--   CHANGES verdict (docs/session-reviews/RS091.md, finding RS091-F2 HIGH).
-- Parent: 20260731100000_fn_remove_vendor.sql (this session's own RPC).
--
-- BYTE-PRESERVATION PROOF (trap-9 corollary, _TEMPLATE §4a): this body was
-- generated programmatically from `prosrc` of the LIVE function and edited in
-- exactly four anchored places — NEVER retyped, NEVER rebuilt from the parent
-- migration file. Reproducible in one query:
--   SELECT md5(prosrc) FROM pg_proc
--    WHERE oid = 'public.remove_vendor'::regproc;
--   BEFORE (S091 live body) = b5fbfaa4104bd488c5c643681b532ff1
--   AFTER  (this body)      = 4cf7a4d4de9200bd9b0500ba00b1d9d5
-- The complete semantic diff is four hunks: (1) two new DECLARE locals; (2) the
-- locked authoritative read also selects attributes->>'tier_id'; (3) the new
-- never-paid slot release inside the existing `IF v_status <> 'REVOKED'` block;
-- (4) the payload's hard-coded 'tier_slot_released', false becomes the truthful
-- v_slot_released, and gains 'tier_id'. Every other byte is unchanged.
--
-- WHY (RS091-F2, HIGH — CONFIRMED): the shipped RPC deliberately released no
-- tier capacity, citing the PAID refund precedent. That precedent is INVERTED
-- for the state a removed no-show is overwhelmingly in. A vendor credential is
-- born PAYMENT_PENDING (minted through initiate_ticket_purchase,
-- 20260708110001:188-192) holding a reserved gathering_tier.tickets_sold slot,
-- and the only two decrementers in the codebase — expire_pending_tickets
-- (20260702100000:92-96) and confirm_ticket_payment's failed/refund branches
-- (20260714090000:473, :567) — BOTH require status = 'PAYMENT_PENDING', which
-- the revocation overwrites. Once REVOKED the slot was unreachable forever, and
-- amend_tier refuses vendor tiers outright (20260721110000:339), so the
-- organiser could not even raise capacity to compensate. Six removals on a
-- 20-slot Food Pitch tier left six phantom units and no path to reclaim them —
-- the feature's own headline use case ("remove the no-show so someone else can
-- take the pitch") could not complete. Pre-S091 the expiry sweep would have
-- released every unpaid one of them automatically.
--
-- WHAT CHANGES: a revocation that transitions a PAYMENT_PENDING credential with
-- NO PaymentIntentVerified event (positive proof of never-paid, the same
-- discriminator confirm_ticket_payment's HIGH-1 guard uses) now decrements the
-- tier by one, clamped at zero, and records 'tier_slot_released': true in
-- VendorCredentialRevoked. Everything else is byte-unchanged.
--
-- WHAT DELIBERATELY DOES NOT CHANGE:
--   * A PAID credential (ISSUED / CHECKED_IN, or a PAYMENT_PENDING one whose
--     payment verified out of band) still keeps its slot consumed — the PAID
--     refund precedent (20260713100003_fn_mark_ticket_refund_executed) applies
--     there, and that money case remains the counsel-adjacent settlement
--     follow-up's. prior_status + tier_slot_released are its hooks.
--   * The idempotent re-call still releases nothing: the release lives inside
--     the `v_status <> 'REVOKED'` block, so only the call that actually
--     transitions the credential can decrement. No double-release.
--   * Still no refund, still no hard DELETE (ADR-015), still terminal (ADR-014).
--
-- CROSS-FUNCTION INVARIANT (paired with 20260801100001, RS091-F1): the slot of a
-- never-paid revoked credential is released HERE, exactly once. The REVOKED
-- branch added to confirm_ticket_payment in that migration therefore touches
-- capacity on NO path — a release there would be the second decrement for one
-- reservation. The two migrations are a pair; read them together.
--
-- LOCK ORDER: gathering → ticket → tier → vendor_presence. RS091-F2 proposed
-- gathering → tier → ticket; taking the tier BEFORE the ticket would invert
-- confirm_ticket_payment's own ticket→tier order (20260714090000:253-257) and
-- open a genuine deadlock cycle on the money path, so the established order
-- wins. The release is a bare row-locked UPDATE with a GREATEST clamp — the
-- failed branch's exact shape, no read-modify-write.
--
-- Traps: #1 (4-role REVOKE), #2 (auth.uid()), #3 (events after every mutation,
-- no RAISE after). Forward-only. No rollback migration.
-- Authority: RS091-F2 · ADR-014 · ADR-015 · ADR-016 · Vol 14 Ch2/Ch3.

CREATE OR REPLACE FUNCTION public.remove_vendor(
    p_credential_ticket_id  UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$