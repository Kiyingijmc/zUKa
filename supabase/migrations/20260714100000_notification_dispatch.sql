-- Migration: notification_dispatch
-- Session: S033 (refund-queued-buyer-sms-notification) — payment_rails-adjacent.
-- Capability: ZUKA's first async-notification pipeline — the dispatch ledger +
--             dedupe grain for the REFUND_QUEUED → buyer SMS loop.
-- Bible/design: docs/concepts/CONCEPT_NotificationPipeline.md §2/§7/§9.
-- DRL target: 0 (operational notice; no scoring, no intelligence).
--
-- WHAT THIS IS: a MUTABLE delivery ledger (NOT the append-only event store).
-- It records, per coalescing grain, that a refund-notice SMS is owed/attempted/
-- sent. It carries ZERO PII — no phone column ever. The reachable phone is
-- resolved just-in-time by the Edge consumer from the Flutterwave transaction
-- and discarded (CONCEPT §3; legal HIGH — PII-by-reference, never copy-and-hold).
--
-- GRAIN (founder ruling 2026-07-14): one dispatch per (owner_id, gathering_id,
-- event_type) — coalesce all refunds for one buyer × one dead Gathering into a
-- SINGLE SMS aggregating {count} + {total_amount_ugx}. The UNIQUE constraint IS
-- the dedupe key: the cron drain claims via INSERT ... ON CONFLICT DO NOTHING,
-- so a re-scan of the same events enqueues nothing (at-least-once + strong
-- dedupe; AT exposes no idempotency key, CONCEPT §2).
--
-- SECURITY POSTURE (zuka-security plan fold-ins, all HARD):
--   * ENABLE + FORCE row-level security, and NO policy for any client role →
--     default-deny: anon/authenticated see 0 rows on every PostgREST/pg_graphql/
--     Realtime path (they all honour RLS). Raw dispatch state is NOT a client
--     surface.
--   * REVOKE ALL from PUBLIC, anon, authenticated, service_role (trap 1 —
--     Supabase auto-grants on new objects). Even service_role (which has
--     BYPASSRLS) holds NO table grant: every read/write goes through the
--     SECURITY DEFINER pipeline functions (next migration), owned by postgres.
--   * NO human-readable view over this table (a view would re-expose the ledger
--     PostgREST-side and defeat the deny-all).
--   * NO phone column, NO raw-provider-body column, NO free-text error column —
--     only a SCRUBBED numeric status code (last_status_code) may be recorded
--     (zuka-security C1/C2 — zero PII in columns/logs/Sentry).
--
-- Authority: CONCEPT_NotificationPipeline.md · ADR-014 (notice only; human
--   executes the refund) · ADR-015 (this is the mutable ledger; the event store
--   is untouched) · DPPA 2019 §9/§10 (minimise; do-not-store the phone).
-- Forward-only. No rollback migration.

CREATE TABLE public.notification_dispatch (
    id                       UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Coalescing grain (buyer × gathering × event) — the dedupe key.
    owner_id                 UUID NOT NULL,
    gathering_id             UUID NOT NULL,
    event_type               TEXT NOT NULL,

    -- Reuse seam (CONCEPT §8): the consumer switches on template_key; today it
    -- has exactly one value. channel is 'sms' for the MVP pipe.
    template_key             TEXT NOT NULL DEFAULT 'refund_queued_sms_v1',
    channel                  TEXT NOT NULL DEFAULT 'sms',

    -- Delivery state machine: PENDING → SENDING → {SENT | NO_PHONE | DEAD};
    -- SENDING → PENDING on a transient AT failure below the attempt cap.
    state                    TEXT NOT NULL DEFAULT 'PENDING'
                                 CHECK (state IN ('PENDING','SENDING','SENT','NO_PHONE','DEAD')),

    -- Coalesced aggregates (read back into the one SMS). amount is INTEGER
    -- MINOR UGX units (SOUL.md/NPS-Act invariant) — the renderer ÷100 for display.
    ticket_count             INTEGER NOT NULL DEFAULT 1 CHECK (ticket_count > 0),
    total_amount_ugx         BIGINT  NOT NULL CHECK (total_amount_ugx >= 0),

    -- Ops traceability only (non-PII correlator; a representative ticket in the
    -- coalesced group). Not used to address the SMS.
    representative_ticket_id UUID,

    -- Attempt accounting + non-PII correlators.
    attempt_count            INTEGER NOT NULL DEFAULT 0,
    at_message_id            TEXT,      -- Africa's Talking messageId (non-PII), set on SENT
    last_status_code         SMALLINT,  -- SCRUBBED status code ONLY (no body, no free text)
    last_attempt_at          TIMESTAMPTZ,
    created_at               TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT notification_dispatch_grain_uniq
        UNIQUE (owner_id, gathering_id, event_type)
);

-- Index the state for the (rare) ops backlog scan; the grain UNIQUE already
-- covers the drain's NOT EXISTS lookup.
CREATE INDEX notification_dispatch_state_idx
    ON public.notification_dispatch (state)
    WHERE state IN ('PENDING','SENDING','DEAD');

-- ── RLS: deny-all for every client role (no policy) ──────────────────────────
ALTER TABLE public.notification_dispatch ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_dispatch FORCE  ROW LEVEL SECURITY;

-- Strip every default/auto grant. No client role — and not even service_role —
-- touches this table directly; the SECURITY DEFINER pipeline functions (owned
-- by postgres) are the only writers/readers. Effective ACL is proven in the
-- s028 suite via has_table_privilege, never inferred from this text (trap 1).
REVOKE ALL ON TABLE public.notification_dispatch FROM PUBLIC, anon, authenticated, service_role;
