-- =====================================================================
-- S012 · Main scope (Findings O1 + O2, CRITICAL) — Offline foundation tables
-- =====================================================================
-- Authority: Vol 14 Ch 8 (Offline Capability). Design: ADR-023.
-- Offline manifest hashing contract: see ADR-023 (frozen).
--
-- Two tables + one enum:
--   scanner_manifest  — the cached offline manifest for one scanner session:
--                       Bloom pre-filter (bytea) + exact ticket_hashes[]
--                       authority + capacity snapshot + validity window.
--   offline_scan_log  — audit/reconciliation trail: what the scanner admitted
--                       offline and how sync_offline_scans() resolved each.
--   sync_result       — the five reconciliation outcomes (doc 08 §8).
--
-- RLS posture: both tables carry sensitive data (a manifest is a compact index
-- of every valid ticket for an event). Writes happen ONLY through SECURITY
-- DEFINER RPCs (owned by postgres, which bypasses RLS). Direct client access is
-- locked to organiser-SELECT for their own gatherings (dashboard visibility of
-- overruns/conflicts). anon gets nothing here — the scanner reads the manifest
-- via the PIN-validated download RPC, never by direct table SELECT.
--
-- ADR-022 check: these SELECT policies read gathering -> person one-directionally.
-- Neither gathering's nor person's RLS reads scanner_manifest/offline_scan_log
-- back, so there is no mutual recursion. The ADR-022 helper pattern is NOT
-- needed here. (Checked before writing the first policy, per ADR-022.)
-- =====================================================================

-- ---------------------------------------------------------------------
-- Reconciliation outcome enum (doc 08 §8)
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'sync_result') THEN
        CREATE TYPE public.sync_result AS ENUM (
            'CONFIRMED',       -- offline scan confirmed, ticket transitioned ISSUED -> CHECKED_IN
            'ALREADY_IN',      -- ticket was already checked in (online or another session)
            'DUPLICATE',       -- same token synced twice (this batch or an earlier one)
            'INVALID_STATE',   -- ticket not in ISSUED state at sync time (EXPIRED/REFUNDED/etc.)
            'TOKEN_NOT_FOUND'  -- token does not resolve to any real ticket (fraud / Bloom false positive)
        );
    END IF;
END $$;

-- ---------------------------------------------------------------------
-- scanner_manifest
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.scanner_manifest (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    gathering_id       UUID NOT NULL REFERENCES public.gathering(id) ON DELETE RESTRICT,
    scanner_session_id UUID NOT NULL REFERENCES public.scanner_session(id) ON DELETE CASCADE,

    -- Bloom pre-filter (ADR-023 §3). bloom_filter is the byte-addressed bit
    -- array; the client needs bloom_m and bloom_k to recompute bit positions.
    bloom_filter       BYTEA   NOT NULL,
    bloom_n            INT     NOT NULL,   -- expected element count used to size the filter
    bloom_p            NUMERIC(8,6) NOT NULL,  -- target false-positive rate (e.g. 0.001000)
    bloom_m            INT     NOT NULL,   -- bit-array size in bits
    bloom_k            INT     NOT NULL,   -- number of hash functions
    actual_n           INT     NOT NULL,   -- real number of tokens added to the filter

    -- Exact admission authority (ADR-023 §1): SHA-256 hex of every valid token.
    -- A Bloom hit MUST be confirmed against this array before offline admission.
    ticket_hashes      TEXT[]  NOT NULL DEFAULT '{}',

    -- Capacity snapshot (Vol 14 Ch 8). capacity_snapshot may be NULL when the
    -- gathering declares no max_capacity (treated as unbounded — no overrun).
    capacity_snapshot  INT,
    admitted_count     INT     NOT NULL DEFAULT 0,

    generated_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    valid_until        TIMESTAMPTZ,

    CONSTRAINT scanner_manifest_gathering_session_unique
        UNIQUE (gathering_id, scanner_session_id)
);

CREATE INDEX IF NOT EXISTS scanner_manifest_session_idx
    ON public.scanner_manifest (scanner_session_id);

-- ---------------------------------------------------------------------
-- offline_scan_log
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.offline_scan_log (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    scanner_session_id UUID NOT NULL REFERENCES public.scanner_session(id) ON DELETE CASCADE,
    gathering_id       UUID NOT NULL REFERENCES public.gathering(id) ON DELETE RESTRICT,
    qr_token           TEXT NOT NULL,          -- the token the scanner read offline (as text)
    scanned_at         TIMESTAMPTZ NOT NULL,   -- when it was admitted offline (client clock)
    local_result       TEXT NOT NULL,          -- client's offline decision: ADMITTED / DENIED / UNKNOWN
    synced_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    server_result      public.sync_result,     -- reconciliation outcome
    conflict_details   JSONB,                  -- e.g. {"capacity_overrun": true, ...}
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS offline_scan_log_session_synced_idx
    ON public.offline_scan_log (scanner_session_id, synced_at);

CREATE INDEX IF NOT EXISTS offline_scan_log_gathering_idx
    ON public.offline_scan_log (gathering_id);

-- ---------------------------------------------------------------------
-- RLS — lock to organiser-of-gathering SELECT; no client writes
-- ---------------------------------------------------------------------
ALTER TABLE public.scanner_manifest ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scanner_manifest FORCE  ROW LEVEL SECURITY;
ALTER TABLE public.offline_scan_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.offline_scan_log FORCE  ROW LEVEL SECURITY;

-- Remove any auto-granted client DML; SELECT for organiser dashboard only.
REVOKE ALL ON public.scanner_manifest FROM anon, authenticated;
REVOKE ALL ON public.offline_scan_log FROM anon, authenticated;
GRANT  SELECT ON public.scanner_manifest TO authenticated;
GRANT  SELECT ON public.offline_scan_log TO authenticated;

CREATE POLICY scanner_manifest_select_organiser
    ON public.scanner_manifest FOR SELECT TO authenticated
    USING (
        gathering_id IN (
            SELECT g.id
              FROM public.gathering g
              JOIN public.person p ON p.id = g.organiser_id
             WHERE p.auth_user_id = auth.uid()
        )
    );

CREATE POLICY offline_scan_log_select_organiser
    ON public.offline_scan_log FOR SELECT TO authenticated
    USING (
        gathering_id IN (
            SELECT g.id
              FROM public.gathering g
              JOIN public.person p ON p.id = g.organiser_id
             WHERE p.auth_user_id = auth.uid()
        )
    );

COMMENT ON TABLE public.scanner_manifest IS
    'Offline scanner manifest (Vol 14 Ch 8, ADR-023): Bloom pre-filter + exact '
    'ticket_hashes[] authority + capacity snapshot for one scanner session.';
COMMENT ON TABLE public.offline_scan_log IS
    'Audit/reconciliation trail for offline scans (Vol 14 Ch 8). One row per '
    'offline admission, resolved by sync_offline_scans() on reconnect.';
