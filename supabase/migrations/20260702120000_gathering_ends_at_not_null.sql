-- Migration: gathering_ends_at_not_null
-- Session: S011 (vendor-marketplace-foundation) — PREREQUISITE
-- Parent: S010 (rate-limiting-purchase-initiation)
--
-- Capability: Make gathering.ends_at a required, authoritative boundary, and add
--             a grace-window field the whole live-system lifecycle relies on.
-- Authority:  DESIGN_Vendor_Marketplace.md §0 (schema gap) and §7 item 0
--             (Prerequisite, blocks every downstream vendor session)
--             CONCEPT_In_Event_Vendor_Marketplace.md Ch 3C (Event Duration —
--             "the boundary the whole live-system relies on, not just vendors")
--             docs/fable-analysis/07_patches_and_improvements.md Finding C3
--
-- What and why:
--
--   This is general gathering-lifecycle hardening, not vendor-specific — it
--   just happens to be a hard blocker for every downstream vendor session
--   (Ch 3C). Per NEXT.md S011 scope: this migration adds the *field(s)* only.
--   It does NOT build the dynamic-disabling/auto-close *behavior* (features
--   winding down at ends_at + grace, organiser "we're done"/"extend"
--   overrides) — that is runtime logic for a later session to wire.
--
--   Backfill strategy for the one pre-existing NULL row (found in S011
--   preflight 1d — `Afrobeats Night`, DRAFT, ends_at NULL, committed outside
--   any test transaction): backfill to starts_at + 4 hours. Chosen because
--   (a) the row is still DRAFT — never published, never discoverable, no
--   ticket sold against it — so a placeholder duration carries no real-world
--   consequence and the organiser can revise it before publishing once an
--   update path exists; (b) 4 hours is a reasonable default evening-event
--   length for ZUKA's Kampala nightlife-heavy MVP context, consistent with
--   Ch 3C's own example framing of gathering durations. This is a one-time
--   backfill for existing data, not a general "assume 4h" policy — every
--   future gathering must supply ends_at explicitly (enforced by the
--   NOT NULL constraint added below; no RPC in this codebase currently
--   allows creating a gathering without one once this migration lands,
--   since create_gathering()'s INSERT will fail without a value — a future
--   session must add p_ends_at to create_gathering()'s signature, tracked as
--   discovered follow-up work, not silently done here).
--
--   grace_window_minutes: DEFAULT 120 (2 hours), matching Ch 3C's own
--   example ("e.g. 2h") explicitly flagged there as an example, not a
--   ratified number. Stated here as a business-tunable default (per-row,
--   overridable later by an organiser-facing setting), not a hardcoded
--   assumption embedded in application logic.
--
--   gathering_ends_after_starts_chk: a straightforward data-integrity
--   invariant that naturally accompanies making ends_at required — every
--   existing row (including the backfilled one) already satisfies it.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. Add the grace-window field (nullable-safe default; no existing row breaks)
-- ---------------------------------------------------------------------------
ALTER TABLE public.gathering
    ADD COLUMN grace_window_minutes INT NOT NULL DEFAULT 120;

-- ---------------------------------------------------------------------------
-- 2. Backfill the one known pre-existing NULL row (see rationale above)
-- ---------------------------------------------------------------------------
UPDATE public.gathering
   SET ends_at = starts_at + INTERVAL '4 hours'
 WHERE ends_at IS NULL;

-- ---------------------------------------------------------------------------
-- 3. Enforce NOT NULL going forward
-- ---------------------------------------------------------------------------
ALTER TABLE public.gathering
    ALTER COLUMN ends_at SET NOT NULL;

-- ---------------------------------------------------------------------------
-- 4. Data-integrity invariant: a gathering cannot end before it starts
-- ---------------------------------------------------------------------------
ALTER TABLE public.gathering
    ADD CONSTRAINT gathering_ends_after_starts_chk CHECK (ends_at > starts_at);
