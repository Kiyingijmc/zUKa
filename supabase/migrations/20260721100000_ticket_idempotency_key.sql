-- Migration: ticket_idempotency_key
-- Session: S074 (purchase-idempotency-key-idempotency-key-on)
--
-- Capability: A client-supplied idempotency key on the paid ticket-purchase path
--             (protects the 3-tap ticket proof). Today initiate_ticket_purchase →
--             _issue_pending_ticket takes only (gathering_id, tier_id). The
--             per-Person pg_advisory_xact_lock serialises concurrent same-Person
--             calls (it fixes the S010 rate-limit COUNT TOCTOU) but does NOT dedupe
--             intents: a double-tapped / retried 3-tap runs as two SERIALISED calls,
--             each minting a separate PAYMENT_PENDING ticket + a separate
--             tickets_sold += 1 reservation + a fresh tx_ref / PaymentIntentCreated
--             — double-mint + double-charge exposure, well under the 5/10-min cap.
--
--             This migration adds the STORAGE: a nullable idempotency_key column on
--             ticket + a partial UNIQUE(owner_id, idempotency_key) index. The fn
--             convergence logic lives in the two migrations that follow.
--
-- Idempotency scope (why UNIQUE(owner_id, idempotency_key)):
--   The key is per-Person, per-attempt (the buyer mints one UUID per 3-tap attempt,
--   stable across the double-tap / timeout retry). Scoping by owner makes two
--   DIFFERENT persons who happen to mint the same random UUID a non-collision by
--   construction, not by luck — mirrors S048's create_gathering key scope.
--
-- Why NULLABLE + PARTIAL (WHERE idempotency_key IS NOT NULL):
--   Forward-only (no rollback). Every ticket created BEFORE this migration has no
--   natural key; a NOT NULL column would need a meaningless backfill + a table
--   rewrite. NULL = "pre-S074 / untracked", and the PARTIAL index excludes NULLs so
--   they never collide. Crucially the key is OPTIONAL, not required (unlike S048):
--   the Flutter client that sends the key is a follow-up (F-item). Until it ships,
--   the live client keeps calling with no key → idempotency_key NULL → today's exact
--   behaviour, so the 3-tap proof never regresses. The double-mint protection engages
--   only once the client cooperates by sending a stable key (documented honestly in
--   the session record — this seam is inert until then).
--
-- Authority:  Vol 14 (Ticketing & Commerce) · ADR-015 (append-only — a converged
--             replay emits no 2nd event; the event logic lives in the fn migration)
--             The three MVP proofs (3-tap ticket). S048 idempotency precedent.
--
-- Forward-only. No rollback migration.

ALTER TABLE public.ticket ADD COLUMN idempotency_key UUID;

CREATE UNIQUE INDEX ticket_owner_idempotency_key_uidx
    ON public.ticket (owner_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

COMMENT ON COLUMN public.ticket.idempotency_key IS
    'S074 idempotency: the buyer''s client mints one key per 3-tap purchase attempt '
    '(stable across the double-tap / timeout retry). UNIQUE(owner_id, idempotency_key) '
    'lets _issue_pending_ticket converge a replay to the existing PAYMENT_PENDING '
    'ticket — one ticket, one tickets_sold reserve, one tx_ref, one '
    'PaymentIntentCreated. NULL = a pre-S074 / no-key-supplied purchase (untracked; '
    'the partial index excludes it). Set only by the purchase engine.';
