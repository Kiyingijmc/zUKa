-- Migration: ticket_seats_admits
-- Session: S079 (smart-bucket-credential-backend-sb-1) — smart_bucket_qr / schema_change.
-- Capability: SB-1 Phase A (schema-prep only). Structured-group admission needs two facts on the
--   ticket: how many bodies a single ticket admits (seats_per_unit, inherited from the tier) and
--   how many it actually admitted at the door (admits_count, written at check-in).
--
--   SCOPE (deliberately narrowed — design §3.3 + S079 checkpoint 2026-07-23): this migration adds
--   the COLUMNS ONLY. It does NOT wire the tier→ticket inheritance into the issue paths, and does
--   NOT set admits_count. Both are consumed only by Phase B's check_in_bucket (SB-1 Task 8) — so
--   the inheritance wiring is bundled THERE, keeping the live money/purchase issue functions
--   (initiate_ticket_purchase / claim_free_ticket / issue_pending_ticket) untouched in Phase A.
--   Until Phase B, every ticket carries the default seats_per_unit = 1 (single admission) — exactly
--   today's behaviour, so this migration changes no runtime path.
--
-- Design: docs/superpowers/specs/2026-07-23-smart-bucket-credential-design.md §3.3/§4.
-- Grounding: gathering_tier.seats_per_unit ("Capacity", authoring-only) landed in
--   20260721110000_gathering_tier_seats_per_unit.sql — the source the Phase-B inheritance copies.
-- DRL target: 0. Forward-only. No rollback migration.

-- seats_per_unit: bodies admitted by ONE ticket. Default 1 = single admission (backfills existing
-- rows). CHECK >= 1 mirrors the tier column's invariant (a ticket admits at least its holder).
ALTER TABLE public.ticket
    ADD COLUMN IF NOT EXISTS seats_per_unit INT NOT NULL DEFAULT 1;

ALTER TABLE public.ticket
    ADD CONSTRAINT ticket_seats_per_unit_positive CHECK (seats_per_unit >= 1);

-- admits_count: bodies ACTUALLY admitted at check-in. NULL until the door consumes the ticket
-- (Phase B). When set it is 1..seats_per_unit; the full bound is enforced by check_in_bucket, here
-- we only forbid a non-positive count.
ALTER TABLE public.ticket
    ADD COLUMN IF NOT EXISTS admits_count INT;

ALTER TABLE public.ticket
    ADD CONSTRAINT ticket_admits_count_positive CHECK (admits_count IS NULL OR admits_count >= 1);

COMMENT ON COLUMN public.ticket.seats_per_unit IS
    'SB-1 Phase A. Bodies admitted by one ticket, inherited from gathering_tier.seats_per_unit at '
    'issue (inheritance wired in Phase B / check_in_bucket). Default 1 = single admission.';
COMMENT ON COLUMN public.ticket.admits_count IS
    'SB-1 Phase A. Bodies actually admitted at check-in (1..seats_per_unit); NULL until consumed. '
    'Written by check_in_bucket (Phase B).';
