-- Migration: venue_created_by
-- Session: S051 (map-lens-feed-geo-venue-rpcs) — Map lens slice 1, venue self-service.
-- Parent: 20260630130001_venue.sql (S003). Authority: map-lens design spec §5.2.
--
-- WHY: Venue self-service (spec §5, variant A) plugs a real go-live gap — an
--   organiser at an unseeded venue cannot go live (a physical gathering requires a
--   venue and today's picker is seed-only). create_venue (20260717120002) records
--   ownership here so deactivate_venue can enforce creator-only writes. Ownership is
--   the sole authority model at MVP: disputes are human (ADR-014), duplicates are
--   tolerated.
--
-- NULLABLE by design: the column DEFAULTs to NULL, so every existing seeded venue
--   stays ownerless (founder-managed) with no backfill. Only self-service venues
--   minted by create_venue carry a creator.
--
-- READ-SURFACE NOTE (§4a shared-table sweep): venue is anon+authenticated readable
--   (rls_venue: USING is_active = true) via PostgREST/pg_graphql, and joined by
--   discovery_feed / discovery_feed_nearby / gathering_detail (which select geo/name,
--   NOT created_by_person_id). Adding this column widens the direct-table read to
--   expose created_by_person_id to anon — but person.id is NOT anon-readable
--   (rls_person; has_table_privilege('anon','person','select') = false), so the value
--   is an opaque surrogate with no join target for an unauthenticated client. No
--   deanonymisation path; no PII exposure (Vol 04 Ch2 holds — venues are public
--   listings). zuka-security reviews the grant surface for this session.
--
-- Forward-only. No rollback migration.

ALTER TABLE public.venue
    ADD COLUMN IF NOT EXISTS created_by_person_id UUID NULL REFERENCES public.person(id);

-- Owner lookup for deactivate_venue's creator-only guard (and any "my venues" read).
CREATE INDEX IF NOT EXISTS venue_created_by_idx
    ON public.venue (created_by_person_id)
    WHERE created_by_person_id IS NOT NULL;

COMMENT ON COLUMN public.venue.created_by_person_id IS
    'Person who created this venue via create_venue (map-lens self-service, S051). '
    'NULL for founder-seeded venues. Ownership authority for deactivate_venue; '
    'disputes are human (ADR-014).';
