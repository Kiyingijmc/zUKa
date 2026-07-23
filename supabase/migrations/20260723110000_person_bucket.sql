-- Migration: person_bucket
-- Session: S079 (smart-bucket-credential-backend-sb-1) — smart_bucket_qr / schema_change.
-- Capability: SB-1 Phase A. The per-person Smart Bucket credential layer that sits ON TOP of
--   the existing per-ticket qr_token (which stays as the internal authority + redeemed_token_fp).
--   Vol 14 Ch 5: the bucket is per-person, persistent, and carries NO relationship to any user
--   identifier — bucket_id is a 122-bit opaque UUID. The presented QR (ZUKA:BKT:v1:...) and the
--   inverted matching engine are LATER tasks; this migration builds the identity + provisioning.
-- Design: docs/superpowers/specs/2026-07-23-smart-bucket-credential-design.md §3.1/§4.
-- DRL target: 0 (operational credential; no scoring, no intelligence).
--
-- ── DPPA POSTURE (Vol 23 / DPPA 2019) ───────────────────────────────────────────
--   * person_bucket holds NO PII: bucket_id is an opaque random UUID, person_id is an FK,
--     nonce is random bytes. It is never copied into domain_events or any pgmq payload.
--   * Erasure: ON DELETE CASCADE from person — a DPPA person-erasure takes the bucket with it.
--     No soft-delete / tombstone.
--
-- ── SECURITY POSTURE (guard gate — zuka-security leads) ──────────────────────────
--   * RLS ENABLE with an OWNER-ONLY SELECT policy (person.id resolved from auth.uid() via
--     auth_user_id — the ticket_select_own / person_device_token idiom).
--   * NO INSERT/UPDATE/DELETE policy for any client role: the only writer is the SECURITY
--     DEFINER RPC ensure_person_bucket(), which binds identity on auth.uid() (never current_user
--     — known trap #2) and is idempotent.
--   * REVOKE ALL then GRANT (trap #1: Supabase auto-grants on new objects). service_role holds
--     no direct grant. Effective ACL is proven in the s079 suite via has_*_privilege.
--   * nonce cadence is NOT set here (state-change rotation is a later task); the column exists so
--     the credential RPC can rotate it. Cadence stays constant/identical for every bucket (§8a).
--
-- Authority: rls_ticket.sql (owner-scoping) · person_device_token.sql (owner-only + definer-write
--   idiom) · ADR-016 (Supabase-first) · Vol 14 Ch 5 (Smart Bucket, per-person, id-independent).
-- Forward-only. No rollback migration.

CREATE TABLE public.person_bucket (
    -- The stable, opaque per-person bucket identity. Never rotates. No relationship to any user
    -- identifier (Vol 14 Ch 5). This is what the inverted matching engine resolves and what the
    -- offline manifest is keyed on (safe to hash into the manifest — PII-free).
    bucket_id        UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Owner. UNIQUE: exactly one lifelong bucket per Person. ON DELETE CASCADE for DPPA erasure.
    person_id        UUID NOT NULL UNIQUE REFERENCES public.person(id) ON DELETE CASCADE,

    -- The rotating presentation nonce (state-change rotation, constant cadence — later task rotates
    -- it). Underneath, bucket_id is stable, so rotation never breaks the offline door.
    nonce            TEXT NOT NULL DEFAULT encode(gen_random_bytes(16), 'hex'),
    nonce_rotated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ── RLS: owner-only SELECT; writes only through the definer RPC ───────────────────
ALTER TABLE public.person_bucket ENABLE ROW LEVEL SECURITY;

CREATE POLICY person_bucket_select_own
    ON public.person_bucket
    FOR SELECT
    TO authenticated
    USING (
        person_id IN (
            SELECT id FROM public.person WHERE auth_user_id = auth.uid()
        )
    );
-- anon: no policy → default-deny.
-- INSERT / UPDATE / DELETE: no policy → default-deny for all client roles.

-- Strip every default/auto grant (trap #1), then restore the single narrow grant the owner-only
-- SELECT policy needs. service_role gets NO direct grant.
REVOKE ALL ON TABLE public.person_bucket FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.person_bucket TO authenticated;

-- ── ensure_person_bucket(): idempotent, owner-scoped provisioning ─────────────────
-- Self-provisions the caller's lifelong bucket and returns its bucket_id. Idempotent: a second
-- call returns the SAME bucket_id and mutates nothing. Identity is bound on auth.uid(), never
-- current_user (SECURITY DEFINER owner = postgres).
CREATE OR REPLACE FUNCTION public.ensure_person_bucket()
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_person UUID;
    v_bucket UUID;
BEGIN
    SELECT id INTO v_person FROM public.person WHERE auth_user_id = auth.uid();
    IF v_person IS NULL THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    INSERT INTO public.person_bucket (person_id)
         VALUES (v_person)
    ON CONFLICT (person_id) DO UPDATE SET person_id = EXCLUDED.person_id
      RETURNING bucket_id INTO v_bucket;

    RETURN v_bucket;
END $$;

-- On this Supabase stack pg_default_acl grants EXECUTE to anon/authenticated/service_role
-- DIRECTLY (not via PUBLIC), so FROM PUBLIC alone leaks — revoke from the roles explicitly.
REVOKE ALL ON FUNCTION public.ensure_person_bucket() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.ensure_person_bucket() TO authenticated;

COMMENT ON TABLE public.person_bucket IS
    'SB-1 Phase A. Per-person Smart Bucket credential identity (Vol 14 Ch 5): opaque stable '
    'bucket_id, one per Person, id-independent, PII-free. Owner-only RLS; written only by the '
    'SECURITY DEFINER ensure_person_bucket().';
