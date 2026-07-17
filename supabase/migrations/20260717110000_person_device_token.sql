-- Migration: person_device_token
-- Session: S049 (outbox-fcm-notification-worker-pgmq-consumer) — schema_change.
-- Capability: the device-token registry for the FCM push channel — the second
--   notification channel on the S033 dispatch-ledger seam. A Person may have
--   several devices; each carries one FCM registration token. The send-fcm Edge
--   consumer resolves a person's live tokens JUST-IN-TIME at send (mirroring how
--   send-sms resolves the MoMo phone), so this table is the address book, never a
--   part of any queue/event payload.
-- Bible/design: docs/concepts/CONCEPT_NotificationPipeline.md §2/§3/§8 (the reuse
--   seam — a second channel is a config addition, not a new pipe) · Infrastructure
--   Guide (FCM is the locked push native).
-- DRL target: 0 (operational addressing; no scoring, no intelligence).
--
-- ── DPPA POSTURE (Vol 23 / DPPA 2019 §9/§10/§12 — device token is personal data) ─
--   * The FCM token is a device identifier tied to a Person → personal data. It is
--     stored ONLY here, on an erasable row, and is NEVER copied into domain_events
--     (append-only; cannot honour DPPA erasure by deletion) or any pgmq payload
--     (the queue carries a dispatch_id handle ONLY — see 20260717110002).
--   * Erasure is HARD-DELETE: unregister_device_token deletes the row outright, the
--     per-person cap evicts oldest rows outright, and ON DELETE CASCADE from person
--     removes every token when a Person is erased. No soft-delete / tombstone that
--     would retain the identifier.
--   * Consent: push is opt-in at the OS permission prompt (client side); a token
--     only reaches register_device_token after the Person granted push. The
--     notification-preferences/opt-out surface is a FUTURE session (out of S049
--     scope) — this migration builds the registry, not the preference UI.
--
-- ── SECURITY POSTURE (schema_change gate — zuka-security review) ─────────────────
--   * RLS ENABLE with an OWNER-ONLY SELECT policy (person.id resolved from
--     auth.uid() via auth_user_id — the ticket_select_own idiom, rls_ticket.sql).
--     A second authenticated Person and anon read ZERO rows.
--   * NO INSERT/UPDATE/DELETE policy for any client role: every write goes through
--     the SECURITY DEFINER RPCs (next migration), which enforce the auth binding,
--     the platform allowlist, and the per-person cap. service_role holds no direct
--     grant — the pipeline's fcm_dispatch_claim reads tokens as the definer-owner.
--   * REVOKE ALL then GRANT SELECT to authenticated only (trap 1: Supabase auto-
--     grants on new objects). Effective ACL is proven in the s049 suite via
--     has_table_privilege, never inferred from this text.
--
-- Authority: rls_ticket.sql (owner-scoping idiom) · person.sql (auth_user_id FK) ·
--   ADR-016 (Supabase-first; RLS + definer RPCs) · trap 1 (auto-grant).
-- Forward-only. No rollback migration.

CREATE TABLE public.person_device_token (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Owner. ON DELETE CASCADE: a token is worthless without its Person, and a
    -- DPPA person-erasure must take the device identifier with it.
    person_id     UUID NOT NULL REFERENCES public.person(id) ON DELETE CASCADE,

    -- The FCM registration token (personal data — device identifier). UNIQUE: a
    -- token addresses exactly one device; re-registering the same token (even
    -- after a device changes hands) re-points it via the upsert, never duplicates.
    fcm_token     TEXT NOT NULL,

    platform      TEXT NOT NULL CHECK (platform IN ('android','ios','web')),

    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- Touched on every re-registration; the per-person cap evicts by this (LRU).
    last_seen_at  TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT person_device_token_token_uniq UNIQUE (fcm_token)
);

-- Fan-out lookup: the send-fcm claim resolves all of a person's live tokens.
CREATE INDEX person_device_token_person_idx
    ON public.person_device_token (person_id);

-- ── RLS: owner-only SELECT; writes only through the definer RPCs ─────────────────
ALTER TABLE public.person_device_token ENABLE ROW LEVEL SECURITY;

-- authenticated: read own device rows (person.id resolved from auth.uid()).
CREATE POLICY person_device_token_select_own
    ON public.person_device_token
    FOR SELECT
    TO authenticated
    USING (
        person_id IN (
            SELECT id FROM public.person
             WHERE auth_user_id = auth.uid()
        )
    );

-- anon: no policy → default-deny.
-- INSERT / UPDATE / DELETE: no policy → default-deny for all client roles; the
-- SECURITY DEFINER RPCs (register/unregister_device_token) are the only writers.

-- Strip every default/auto grant (trap 1), then restore the single narrow grant
-- the owner-only SELECT policy needs. service_role gets NO direct grant — the
-- pipeline reads tokens through the postgres-owned definer functions.
REVOKE ALL ON TABLE public.person_device_token FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.person_device_token TO authenticated;
