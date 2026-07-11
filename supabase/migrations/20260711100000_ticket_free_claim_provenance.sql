-- Migration: ticket_free_claim_provenance
-- Session: S028 (attendee-free-ticket-path)
--
-- Forward-only schema prep for claim_free_ticket (the M0 free-first unblock —
-- ADR-026). Two changes, both forward-only:
--
--   1. Extend ticket.provenance_origin with 'free_claim' — the attendee
--      free-claim origin. comp_issue was REJECTED as a reuse target: it is an
--      ORGANISER comp (different actor + semantics), and reusing it would
--      violate Vol 14 Ch1's accurate-origin doctrine (every ticket carries a
--      truthful origin). The event name (TicketClaimed) and this provenance
--      value agree.
--      The DROP+ADD recreates the CHECK from the CURRENT LIVE 9-value
--      constraint — which already includes 'vendor_listing_fee' (added by
--      20260705110000_vendor_credential_presence.sql). Recreating from the
--      original 8-value list would silently drop vendor_listing_fee; this list
--      is 9 + free_claim = 10. Same DROP+ADD shape as that migration
--      (constraint name = Postgres default <table>_<column>_check).
--
--   2. Per-Person-per-Gathering dedupe backstop: a partial UNIQUE index. Keyed
--      on original_purchaser_id (the IMMUTABLE claimer identity), NOT owner_id
--      (mutated by the gift lifecycle — ticket.sql:48, ACCEPTED -> new owner —
--      so keying on it would let a claimer gift the ticket away then re-claim,
--      and would wrongly bar a gift recipient). Restricted to LIVE statuses
--      ('ISSUED','CHECKED_IN') so a REVOKED/REFUNDED/EXPIRED prior claim never
--      permanently bars re-entry. This is the S021 double-issue race backstop;
--      claim_free_ticket's pre-check is the friendly path. A NULL
--      original_purchaser_id (DPPA erasure) never collides — NULLs do not
--      conflict in a UNIQUE index.
--
-- Authority: Vol 14 Ch1 (provenance doctrine) · Ch2 (free entry) · ADR-026
--            (free-first launch posture) · S021 double-issue backstop pattern.
-- Forward-only. No rollback migration.

ALTER TABLE public.ticket
  DROP CONSTRAINT ticket_provenance_origin_check,
  ADD CONSTRAINT ticket_provenance_origin_check
    CHECK (provenance_origin IN (
      'purchase','gift_transfer','promotion','points_redemption',
      'comp_issue','group_split','refund_reissue','migration',
      'vendor_listing_fee','free_claim'
    ));

CREATE UNIQUE INDEX IF NOT EXISTS ticket_free_claim_one_per_gathering_idx
  ON public.ticket (original_purchaser_id, gathering_id)
  WHERE provenance_origin = 'free_claim'
    AND status IN ('ISSUED','CHECKED_IN');

COMMENT ON INDEX public.ticket_free_claim_one_per_gathering_idx IS
  'S028: one LIVE free-claim ticket per (Person, Gathering). Keyed on '
  'original_purchaser_id (immutable claimer identity, not the gift-mutable '
  'owner_id). The race backstop behind claim_free_ticket''s friendly pre-check; '
  'a violation surfaces as ZK409 (already-claimed).';
