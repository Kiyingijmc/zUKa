-- Migration: trust_profile
-- Session: S005 (rls-identity-layer)
--
-- Capability: Seed the trust_profile table and the seed_trust_profile RPC so the
--             Trust OS (Vol 11) has a schema home for future data events (S006+).
--             Also adds the service_role SELECT policy on domain_events so the
--             Supabase admin dashboard can inspect the event store.
--
-- Authority:  Vol 11 Ch3 (Six trust dimensions — the constitutional core)
--             Vol 11 Ch4 (Trust Pyramid, levels 1-5)
--             Vol 11 Ch5 (Trust OS components — Trust Ledger)
--             Vol 04 Ch5 (TrustProfile canonical schema — subject_id, dimensions, pyramid_level)
--             SOUL.md red line 1 (Trust is never a number to the world)
--             ADR-015 (append-only Event Store — TrustProfileSeeded must be emitted)
--             ADR-016 (Supabase-first; SECURITY DEFINER RPC for privileged writes)
--
-- Trust-state non-exposure invariant (constitutional — SOUL.md red line 1):
--   The six dimension columns (reliability, authenticity, professionalism, safety,
--   consistency, community_standing) are readable by NO client role. This is
--   enforced by three co-operating mechanisms:
--     1. REVOKE ALL on the table from anon + authenticated (no table grant)
--     2. RLS enabled with zero client policies (default-deny for all rows)
--     3. service_role is the only role that reads dimensions (BYPASSRLS privilege)
--   The public surface for clients is a future computed trust_state label (Vol 11 Ch4).
--   Violating this invariant requires an explicit ADR and zuka-security sign-off.
--
-- DRL impact: DRL-0 — schema only; no scoring, no predictions, no trust labels yet.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. trust_profile table
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.trust_profile (
    id                  UUID         NOT NULL DEFAULT gen_random_uuid(),
    subject_id          UUID         NOT NULL,           -- FK → person(id)
    pyramid_level       SMALLINT     NOT NULL DEFAULT 1
                        CHECK (pyramid_level BETWEEN 1 AND 5),

    -- Six trust dimensions (Vol 11 Ch3).
    -- NUMERIC(4,3): 0.000 – 1.000 (4 digits total, 3 decimal places).
    -- NOT readable by client roles (see invariant note above).
    reliability         NUMERIC(4,3) NOT NULL DEFAULT 0,
    authenticity        NUMERIC(4,3) NOT NULL DEFAULT 0,
    professionalism     NUMERIC(4,3) NOT NULL DEFAULT 0,
    safety              NUMERIC(4,3) NOT NULL DEFAULT 0,
    consistency         NUMERIC(4,3) NOT NULL DEFAULT 0,
    community_standing  NUMERIC(4,3) NOT NULL DEFAULT 0,

    version             INT          NOT NULL DEFAULT 1,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ  NOT NULL DEFAULT now(),

    CONSTRAINT trust_profile_pkey PRIMARY KEY (id),
    -- One trust profile per person
    CONSTRAINT trust_profile_subject_unique UNIQUE (subject_id)
);

-- FK: each trust_profile belongs to exactly one person
ALTER TABLE public.trust_profile
    ADD CONSTRAINT trust_profile_subject_id_fkey
    FOREIGN KEY (subject_id) REFERENCES public.person(id)
    ON DELETE CASCADE;

-- updated_at auto-update
CREATE TRIGGER trust_profile_set_updated_at
    BEFORE UPDATE ON public.trust_profile
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- ---------------------------------------------------------------------------
-- 2. Enforce the trust-state non-exposure invariant
-- ---------------------------------------------------------------------------

-- No client role should ever read trust_profile directly.
-- (These tables had no prior grant, but explicit REVOKE documents the intent.)
REVOKE ALL ON TABLE public.trust_profile FROM anon, authenticated;

-- Default-deny RLS: zero policies for client roles means zero rows returned.
-- service_role bypasses RLS via BYPASSRLS attribute — no policy needed for it.
ALTER TABLE public.trust_profile ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------
-- 3. Nullable FK from person to trust_profile
--    Populated after seed_trust_profile is called; NULL until then.
-- ---------------------------------------------------------------------------
ALTER TABLE public.person
    ADD COLUMN IF NOT EXISTS trust_profile_id UUID
    REFERENCES public.trust_profile(id);

-- ---------------------------------------------------------------------------
-- 4. seed_trust_profile RPC
--    Creates a trust_profile row for a person and emits TrustProfileSeeded.
--    Idempotent: returns existing profile_id if already seeded.
--    Not granted to client roles: this is an internal/admin operation called
--    by service_role during person onboarding (future register_person RPC).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.seed_trust_profile(p_person_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_profile_id UUID;
BEGIN
    -- Idempotent: return existing profile id if present
    SELECT id INTO v_profile_id
      FROM public.trust_profile
     WHERE subject_id = p_person_id;

    IF FOUND THEN
        RETURN v_profile_id;
    END IF;

    -- Create the profile (all six dimensions default to 0, pyramid_level to 1)
    INSERT INTO public.trust_profile (subject_id)
    VALUES (p_person_id)
    RETURNING id INTO v_profile_id;

    -- Back-link person to their trust profile
    UPDATE public.person
       SET trust_profile_id = v_profile_id,
           version          = version + 1,
           updated_at       = now()
     WHERE id = p_person_id;

    -- Emit TrustProfileSeeded domain event (ADR-015 — append-only, co-committed)
    INSERT INTO public.domain_events (
        aggregate_type,
        aggregate_id,
        event_type,
        event_version,
        payload,
        metadata,
        recorded_by
    )
    VALUES (
        'TrustProfile',
        v_profile_id,
        'TrustProfileSeeded',
        1,
        jsonb_build_object(
            'trust_profile_id', v_profile_id,
            'person_id',        p_person_id,
            'pyramid_level',    1
        ),
        jsonb_build_object(
            'source',  'rpc:seed_trust_profile',
            'version', 1
        ),
        p_person_id
    );

    RETURN v_profile_id;
END;
$$;

-- Supabase init scripts set default privileges that grant EXECUTE on all public-schema
-- functions to anon, authenticated, and service_role automatically.
-- zuka-security finding [HIGH S005]: without explicit revoke, anon and authenticated can
-- call seed_trust_profile to forge trust graph rows and Event Store entries.
-- Revoke explicitly from the two client roles; service_role retains access (internal calls).
REVOKE EXECUTE ON FUNCTION public.seed_trust_profile(UUID) FROM anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. domain_events: service_role SELECT policy
--    domain_events has RLS enabled (S004 addendum) with default-deny for all.
--    service_role bypasses RLS (BYPASSRLS) so this policy is not evaluated at
--    runtime, but it documents the explicit intent: the Supabase admin dashboard
--    and internal services may inspect events via service_role.
-- ---------------------------------------------------------------------------
CREATE POLICY domain_events_service_role_select
    ON public.domain_events
    FOR SELECT
    TO service_role
    USING (true);
