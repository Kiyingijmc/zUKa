-- Migration: vendor_feed_console_schema
-- Session: S023 (vendor-feed-and-console) — VENDOR SESSION F (Route A, Phase 1)
-- Parent: 20260708100002_menu_template_size_caps.sql
--
-- Two schema changes that Session F's RPCs (next migrations) depend on.
-- Founder plan-gate rulings (2026-07-08, "go as per your recommendations"):
--
--   Item 1 (status-model reconciliation): the vendor live-status toggle command
--     vocabulary (OPEN/PAUSE/SOLD_OUT/DONE) drives the EXISTING single lifecycle
--     column vendor_presence.status — NOT a second display-status column. The
--     only genuinely new state is SOLD_OUT (LIVE/PAUSED already exist; DONE maps
--     to the terminal CLOSED). So this migration adds ONE value to the existing
--     TEXT+CHECK constraint. The column stays TEXT+CHECK (never became a hard PG
--     enum — S019), so this is a plain CHECK swap; every existing row's value is
--     in the old set, which is a strict subset of the new set, so the re-add is
--     safe with no data migration. The toggle mapping is:
--        OPEN → LIVE   PAUSE → PAUSED   SOLD_OUT → SOLD_OUT   DONE → CLOSED
--     Feed-visible set = {LIVE, PAUSED, SOLD_OUT} (non-terminal serving states);
--     hidden = {DORMANT, ACTIVATING, CLOSED} + blocked (no row). CLOSED stays
--     terminal (set by a vendor's DONE, or — separately, not built here — at
--     event close).
--
--   Item 3a (feed category source): a vendor's per-event category is designated
--     on the vendor TIER (gathering_tier.vendor_category_id, S020), but the
--     ticket row carries no tier link (tier_id lives only in the PaymentIntent
--     event payload) — so presence → credential → ??? → category has no
--     authoritative row-level path today. Rather than read the event store for a
--     projection value (an anti-pattern) or touch the throttle-critical
--     check_in_ticket(), this adds a nullable ticket.vendor_category_id, stamped
--     at issuance by register_vendor_credential() (next migration — it ALREADY
--     resolves gt.vendor_category_id, so this is one extra assignment, zero new
--     query). vendor_feed() then joins presence.credential_id → ticket →
--     vendor_category. Mirrors S019's own nullable ticket.vendor_team_id link
--     pattern exactly. NULL for every non-vendor ticket (99% path untouched).
--
-- Authority: DESIGN_Vendor_Marketplace.md §3 (attendee discovery) / §7 SESSION F.
--   CONCEPT_In_Event_Vendor_Marketplace.md Ch 3 (lifecycle + condition (e)),
--   Ch 7 (VendorStatusChanged, VendorPresence lifecycle). Vol 14 Ch15 (registry).
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. vendor_presence.status — add 'SOLD_OUT' (item 1). Drop + re-add the named
--    CHECK (Postgres's default inline name, confirmed against the live schema:
--    vendor_presence_status_chk). Terminal CLOSED and the pre-live DORMANT/
--    ACTIVATING keep their exact meaning; SOLD_OUT joins LIVE/PAUSED as a
--    non-terminal, attendee-visible serving state.
-- ---------------------------------------------------------------------------
ALTER TABLE public.vendor_presence
  DROP CONSTRAINT vendor_presence_status_chk,
  ADD CONSTRAINT vendor_presence_status_chk
    CHECK (status IN ('DORMANT','ACTIVATING','LIVE','PAUSED','SOLD_OUT','CLOSED'));

-- ---------------------------------------------------------------------------
-- 2. ticket.vendor_category_id — nullable per-event category link (item 3a).
--    ON DELETE RESTRICT matches this codebase's vendor-FK convention (a category
--    cannot be deleted out from under an issued credential — same as S019's
--    ticket.vendor_team_id). NULL for every non-vendor ticket.
-- ---------------------------------------------------------------------------
ALTER TABLE public.ticket
  ADD COLUMN vendor_category_id UUID REFERENCES public.vendor_category(id) ON DELETE RESTRICT;

-- No index: vendor_feed() reaches the category by looking up the ticket on its
-- PRIMARY KEY (vendor_presence.credential_id = ticket.id) and reading this
-- column off that row — there is no reverse (category → tickets) lookup on any
-- hot path, so an index here would be dead weight (Africa-first: pay only for
-- indexes a real query uses).
