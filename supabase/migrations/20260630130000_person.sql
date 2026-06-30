-- Migration: person
-- Session: S003 (canonical-schema-v1)
-- Parent: S002 (supabase-extensions-eventstore)
--
-- Authority: Vol 04 Ch5 (Person entity, Tier 0 Identity)
--            Vol 08 Ch2 (Eight-stage identity lifecycle, 0=VISITOR → 7=LEGACY)
--            Vol 08 Ch5 (Verification levels, L0=Anonymous → L4=Trusted Identity)
--            Vol 08 Ch10 (One account per verified phone number)
--            Vol 23 / DPPA 2019 §12 (consent fields mandatory before data processing)
-- ADR-010: canonical entity is Person, not User
-- DRL impact: DRL-0 — schema only; no trust, no predictions, no scoring
--
-- Discovered work deferred to S005+:
--   embedding VECTOR(1536)    pgvector + DRL 1+ (Vol 04 Ch4)
--   legacy_settings_id        FK → legacy_settings (not yet defined; Vol 08 Ch9)
--   persona table             persona_ids relationship lives there (Vol 08 Ch6)
--   trust_profile_id          Trust OS (explicitly excluded; S005+; Vol 11)
--   temporal envelope         valid_from/valid_to/observed_at (Vol 05 architecture)
--
-- Forward-only. No rollback migration — corrections append per ADR-015.

-- ---------------------------------------------------------------------------
-- Shared trigger function: set_updated_at()
-- Reused by all S003 tables (venue, gathering, ticket).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- person
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.person (
    -- Primary key (Vol 04 Ch3: global identifier doctrine)
    id                      UUID        NOT NULL DEFAULT gen_random_uuid(),

    -- Auth bridge: nullable because zero-login discovery is an MVP proof (SOUL.md)
    -- Unique because one Supabase auth account maps to one Person (Vol 08 Ch10)
    auth_user_id            UUID        UNIQUE,

    -- Core identity (Vol 04 Ch5 + Vol 08)
    display_name            TEXT        NOT NULL,
    -- Primary identifier; one account per verified phone (Vol 08 Ch10)
    -- NULL allowed: Stage 0 VISITOR has no phone (zero-login discovery)
    phone_e164              TEXT        UNIQUE,
    email                   TEXT,                       -- optional (Vol 04 Ch5)

    -- Identity lifecycle stage (Vol 08 Ch2: 0=VISITOR … 7=LEGACY)
    identity_level          SMALLINT    NOT NULL DEFAULT 0
                            CHECK (identity_level BETWEEN 0 AND 7),

    -- Verification level (Vol 08 Ch5: 0=Anonymous … 4=Trusted Identity)
    verification_level      SMALLINT    NOT NULL DEFAULT 0
                            CHECK (verification_level BETWEEN 0 AND 4),

    -- Location & locale (session prompt + Vol 04)
    locale                  TEXT,
    city                    TEXT,
    country_code            CHAR(2),
    avatar_url              TEXT,

    -- DPPA 2019 §12: consent fields required before any data processing
    consent_marketing       BOOLEAN     NOT NULL DEFAULT false,
    consent_data_processing BOOLEAN     NOT NULL DEFAULT false,

    -- CanonicalEntity metadata (Vol 04 Ch4: attributes + version mandatory)
    attributes              JSONB       NOT NULL DEFAULT '{}',
    version                 INT         NOT NULL DEFAULT 1,

    -- Temporal (CanonicalEntity)
    created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT person_pkey PRIMARY KEY (id)
);

-- FK to Supabase auth: ON DELETE SET NULL so deleting an auth account does not
-- destroy the Person record and its history (ADR-015 continuity principle).
ALTER TABLE public.person
    ADD CONSTRAINT person_auth_user_id_fkey
    FOREIGN KEY (auth_user_id) REFERENCES auth.users(id)
    ON DELETE SET NULL;

-- updated_at auto-update
CREATE TRIGGER person_set_updated_at
    BEFORE UPDATE ON public.person
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Auth lookup index (nullable column — partial index avoids index bloat on NULLs)
CREATE INDEX IF NOT EXISTS person_auth_user_id_idx
    ON public.person (auth_user_id)
    WHERE auth_user_id IS NOT NULL;

-- Phone lookup index (partial for same reason)
CREATE INDEX IF NOT EXISTS person_phone_e164_idx
    ON public.person (phone_e164)
    WHERE phone_e164 IS NOT NULL;

-- ---------------------------------------------------------------------------
-- Backfill deferred FK from S002: domain_events.recorded_by → person.id
-- domain_events.recorded_by is already nullable (S002 schema), so this is
-- additive and safe. FK was intentionally deferred until Person table existed.
-- ---------------------------------------------------------------------------
ALTER TABLE public.domain_events
    ADD CONSTRAINT domain_events_recorded_by_fkey
    FOREIGN KEY (recorded_by) REFERENCES public.person(id);
