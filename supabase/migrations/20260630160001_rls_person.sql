-- Migration: rls_person
-- Session: S005 (rls-identity-layer)
-- Parent: S004 (go-live-slice) — REVOKE ALL on person already in force
--
-- Capability: Row-level security on person table — authenticated reads/updates
--             their own row; anon denied; no client INSERT/DELETE.
-- Authority:  Vol 08 Ch2 (Person identity lifecycle, auth_user_id FK to auth.users)
--             Vol 08 Ch6 (Multi-persona — one Person record per auth account)
--             ADR-016 (PostgREST RLS pattern; client roles access rows through policies)
--             DPPA 2019 §12 (consent fields: only the owner may update them)
--
-- Posture:
--   RLS + narrow GRANT restores controlled access after S004 REVOKE ALL.
--   Authenticated users read and update only their own person row.
--   Column-level UPDATE grant enforces field restriction without an RPC:
--     identity_level and verification_level are not in the update grant —
--     those advance through SECURITY DEFINER functions in future sessions.
--   service_role bypasses RLS (BYPASSRLS attribute) — no policy needed.
--   INSERT/DELETE remain closed (no grant, no policy) — person creation
--     goes through register_person RPC (future session).
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. Enable RLS
-- ---------------------------------------------------------------------------
ALTER TABLE public.person ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------
-- 2. Row-level policies
-- ---------------------------------------------------------------------------

-- authenticated: read own row
CREATE POLICY person_select_own
    ON public.person
    FOR SELECT
    TO authenticated
    USING (auth_user_id = auth.uid());

-- authenticated: update own row
-- WITH CHECK prevents re-assigning a row to a different auth_user_id.
-- Postgres defaults WITH CHECK to USING for UPDATE, but explicit is self-documenting
-- (zuka-reviewer advisory + zuka-security LOW finding S005).
CREATE POLICY person_update_own
    ON public.person
    FOR UPDATE
    TO authenticated
    USING (auth_user_id = auth.uid())
    WITH CHECK (auth_user_id = auth.uid());

-- anon: no policies → default-deny (zero-login discovery goes through
--       SECURITY DEFINER RPCs, not direct table reads)

-- ---------------------------------------------------------------------------
-- 3. Restore narrow grants (REVOKE ALL was issued in S004 addendum)
-- ---------------------------------------------------------------------------

-- Full row read for own row (policy limits to own row)
GRANT SELECT ON TABLE public.person TO authenticated;

-- Column-restricted update: profile fields only.
-- identity_level, verification_level, auth_user_id, phone_e164 are excluded:
--   they advance through SECURITY DEFINER RPCs with appropriate verification gates.
GRANT UPDATE (
    display_name,
    locale,
    avatar_url,
    city,
    country_code,
    consent_marketing,
    consent_data_processing,
    attributes
) ON TABLE public.person TO authenticated;
