-- Migration: venue
-- Session: S003 (canonical-schema-v1)
--
-- Authority: Vol 04 Ch2 (Venue — Tier 1 Operational entity)
--            Vol 13    (Gatherings reference Venue via venue_id)
-- PostGIS GEOGRAPHY(Point,4326): enabled in S002 (20260630120000_enable_extensions.sql)
--
-- Forward-only. No rollback migration.

CREATE TABLE IF NOT EXISTS public.venue (
    -- Primary key (Vol 04 Ch3: global identifier doctrine)
    id              UUID        NOT NULL DEFAULT gen_random_uuid(),

    name            TEXT        NOT NULL,
    -- URL-safe unique identifier (stable; used in deep links and QR contexts)
    slug            TEXT        NOT NULL UNIQUE,

    address_text    TEXT,
    -- PostGIS geographic point: SRID 4326 (WGS-84 — standard GPS coordinates)
    geo             GEOGRAPHY(Point, 4326),

    city            TEXT,
    country_code    CHAR(2),
    capacity        INT,
    is_active       BOOLEAN     NOT NULL DEFAULT true,

    -- CanonicalEntity metadata (Vol 04 Ch4)
    attributes      JSONB       NOT NULL DEFAULT '{}',
    version         INT         NOT NULL DEFAULT 1,

    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT venue_pkey PRIMARY KEY (id)
);

-- updated_at auto-update
CREATE TRIGGER venue_set_updated_at
    BEFORE UPDATE ON public.venue
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Geo index: powers City Pulse heat map and proximity queries (Vol 13 Ch7)
CREATE INDEX IF NOT EXISTS venue_geo_idx
    ON public.venue USING GIST (geo);

-- Slug lookup: deep links and organiser onboarding
CREATE INDEX IF NOT EXISTS venue_slug_idx
    ON public.venue (slug);

-- Active venue filter: used in discovery feed (Vol 15)
CREATE INDEX IF NOT EXISTS venue_is_active_idx
    ON public.venue (is_active)
    WHERE is_active = true;
