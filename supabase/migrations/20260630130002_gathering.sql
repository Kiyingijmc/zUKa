-- Migration: gathering
-- Session: S003 (canonical-schema-v1)
--
-- Authority: Vol 04 Ch5 (Gathering entity, Tier 1 Operational)
--            Vol 13 Ch2 (Gathering medium: physical|digital|hybrid)
--            Vol 13 Ch4 (40+ gathering types)
--            Vol 13 Ch5 (Gathering lifecycle: DRAFT→PUBLISHED→ACTIVE→LIVE→ENDED→CLOSED; ‖ CANCELLED)
-- ADR-011: The canonical entity is Gathering, not Event. UI may label "Events";
--          semantics and table name use Gathering.
-- ADR-010: organiser_id FK → person (Persona table is S005+; this FK via person at MVP)
--
-- Discovered work deferred to S004+:
--   primary_community_id    FK → community (not yet defined; Vol 04 Ch5)
--   tradition_id            FK → tradition (not yet defined; Vol 04 Ch5 / Vol 13 Ch10)
--   gathering_tier table    Per-tier pricing model (Vol 14 Ch2)
--
-- Forward-only. No rollback migration.

CREATE TABLE IF NOT EXISTS public.gathering (
    -- Primary key (Vol 04 Ch3)
    id              UUID        NOT NULL DEFAULT gen_random_uuid(),

    -- Venue: nullable for online-only gatherings (Vol 04 Ch5: venue_id: string | null)
    venue_id        UUID        REFERENCES public.venue(id) ON DELETE SET NULL,

    -- Organiser: NOT NULL; resolves to person.id at MVP
    -- Vol 04 Ch5 names this host_persona_id; mapped to person until Persona table exists
    organiser_id    UUID        NOT NULL REFERENCES public.person(id) ON DELETE RESTRICT,

    title           TEXT        NOT NULL,
    description     TEXT,

    starts_at       TIMESTAMPTZ NOT NULL,
    ends_at         TIMESTAMPTZ,

    -- Lifecycle state machine (Vol 13 Ch5)
    -- DRAFT      organiser is configuring, not visible
    -- PUBLISHED  visible and ticketable, not yet active
    -- ACTIVE     within 24h of start; heightened discovery ranking
    -- LIVE       Go Live tapped / check-in open (MVP Proof 1)
    -- ENDED      gathering has concluded
    -- CLOSED     post-event report generated
    -- CANCELLED  organisers cancelled at any point before ENDED
    status          TEXT        NOT NULL DEFAULT 'DRAFT'
                    CHECK (status IN (
                        'DRAFT','PUBLISHED','ACTIVE','LIVE','ENDED','CLOSED','CANCELLED'
                    )),

    -- Discovery flag: controls zero-login feed inclusion (MVP Proof 2)
    is_discoverable BOOLEAN     NOT NULL DEFAULT false,

    max_capacity    INT,

    -- Medium (Vol 13 Ch2 + Vol 04 Ch5: gathering_medium)
    gathering_medium TEXT       CHECK (gathering_medium IN ('physical','digital','hybrid')),

    -- Type (Vol 13 Ch4: 40+ types — not constrained as closed enum; new types emerge)
    -- Examples: nightclub|bar|live_music|concert|comedy|sports_screening|festival|wedding|...
    gathering_type  TEXT,

    -- CanonicalEntity metadata (Vol 04 Ch4)
    attributes      JSONB       NOT NULL DEFAULT '{}',
    version         INT         NOT NULL DEFAULT 1,

    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT gathering_pkey PRIMARY KEY (id)
);

-- updated_at auto-update
CREATE TRIGGER gathering_set_updated_at
    BEFORE UPDATE ON public.gathering
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Discovery feed: discoverable gatherings ordered by start time (Vol 15)
CREATE INDEX IF NOT EXISTS gathering_discoverable_starts_at_idx
    ON public.gathering (starts_at)
    WHERE is_discoverable = true;

-- Live gatherings: powers City Pulse and Go Live feed (Vol 13 Ch6-7)
CREATE INDEX IF NOT EXISTS gathering_status_idx
    ON public.gathering (status);

-- Organiser's own gatherings
CREATE INDEX IF NOT EXISTS gathering_organiser_idx
    ON public.gathering (organiser_id);

-- Venue timeline
CREATE INDEX IF NOT EXISTS gathering_venue_idx
    ON public.gathering (venue_id)
    WHERE venue_id IS NOT NULL;
