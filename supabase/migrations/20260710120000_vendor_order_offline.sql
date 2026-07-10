-- ============================================================================
-- S027 — Vendor-Order OFFLINE Fulfilment (manifest + sync)
-- ----------------------------------------------------------------------------
-- The deferred OFFLINE leg of the S025 fulfilment scan. A vendor at a 3G venue
-- caches a team-scoped manifest of their READY orders, validates a buyer's order
-- QR offline against it, buffers the collection, and syncs later — confirming
-- COLLECTED via the EXISTING online core `collect_vendor_order` (wrap, never
-- duplicate). Africa-first: the collection scan works with no signal.
--
-- Offline hashing contract: see ADR-023 (frozen). The token fingerprint is
-- `encode(digest(<canonical lowercase uuid text>,'sha256'),'hex')`, identical to
-- the entry spine, reproducible byte-for-byte in a Dart client. Bloom is a UX
-- pre-filter ONLY; exact membership in `order_hashes[]` is the offline admit
-- authority; and the TRUE trust boundary is the server RE-VERIFYING every
-- security fact on sync (fp + team ownership + status + window) via
-- `collect_vendor_order`. The scanner asserts; the server is the matching engine
-- (Vol 14 Ch 7). No raw tokens ever land at rest — fps/hashes only (DPPA §4a).
--
-- ── FOUNDER PLAN-GATE RULING (S027) folded in ──
-- Item 1 (trust model): the "signed, window-bounded attestation" RS025 asked for
--   is satisfied WITHOUT client crypto. `manifest_id` is an unguessable, expiring,
--   issue-time TEAM-BINDING handle — the batch's authorization context — and is
--   NEVER a security substitute for re-derivation. Tamper-evidence + window-binding
--   + non-replay are provided by: (server re-derives fp+team+status+window on sync)
--   ∪ (manifest_id binds the batch to a team the caller controls) ∪ (fp dedup on the
--   append-only log). The only client-asserted value, `scanned_at`, is REJECTED when
--   out of `collect_vendor_order`'s (ready_at, ready_at+4h] window — never clamped
--   or rewritten (silently masking a forged/skewed client clock is worse than a
--   loud reject). See RS025 offline-session carry reframe in the S027 record.
-- Item 3 (DELIBERATE deviation from the prompt letter): the prompt said "reuse
--   offline_scan_log". That table is FK-bound to the ENTRY scanner_session and has
--   an ORGANISER-readable SELECT policy — reusing it would re-introduce exactly the
--   RS024-F1 / RS026 vendor-fp-into-an-organiser-surface leak just closed. So this
--   session reuses the S013 SPINE (ADR-023 hashing + manifest/download/sync PATTERN)
--   but on SEPARATE, vendor-team-scoped tables. This is an isolation boundary, NOT
--   a second scanner: no new scanner_session, no new QR rotation, no entry-scan byte
--   touched (ADR-021 — the entry manifest/check_in path is unchanged → zero added
--   entry-scan latency).
--
-- Traps observed: #1 (explicit REVOKE + minimal GRANT, effective-ACL verified in
-- s024) · #2 (auth.uid(), never current_user) · #3 (no event emitted here that a
-- later RAISE could roll back — collect emits its own event last) · #8 (separate
-- table per trust domain; reader sweep in the s024 header) · RS025 §4a (batch +
-- element input-bound sweep). Forward-only (ADR-015). digest() lives in the
-- `extensions` schema → every function SET search_path = public, extensions.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1 · vendor_fulfilment_manifest — the team-scoped cached manifest (mirror of
--     scanner_manifest, but keyed to a VENDOR TEAM, never a scanner_session, and
--     never organiser-readable). `manifest_id` is stable per (gathering, team)
--     across re-downloads (ON CONFLICT keeps the row id), so a buffered scan's
--     manifest_id stays valid when the snapshot refreshes.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_fulfilment_manifest (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    gathering_id      UUID NOT NULL REFERENCES public.gathering(id)      ON DELETE RESTRICT,
    vendor_team_id    UUID NOT NULL REFERENCES public.vendor_team(id)    ON DELETE CASCADE,
    vendor_company_id UUID NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,
    bloom_filter      BYTEA  NOT NULL,
    bloom_m           INT    NOT NULL,
    bloom_k           INT    NOT NULL,
    order_hashes      TEXT[] NOT NULL DEFAULT '{}',   -- ADR-023 fps of READY orders; NO raw tokens
    actual_n          INT    NOT NULL DEFAULT 0,
    generated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    valid_until       TIMESTAMPTZ NOT NULL,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT vendor_fulfilment_manifest_team_gathering_unique
        UNIQUE (gathering_id, vendor_team_id)
);

COMMENT ON TABLE public.vendor_fulfilment_manifest IS
    'S027: team-scoped offline fulfilment manifest (ADR-023 hashing). order_hashes '
    'are fps only — never raw tokens. Client-unreadable (RPC-only); manifest_id is '
    'the expiring, team-binding batch handle for sync, never a security substitute '
    'for server re-derivation. The bloom/order_hashes snapshot is persisted (not read '
    'back by sync — which needs only team+gathering+valid_until) as an issue-time audit '
    'record of what the vendor cache asserted, mirroring scanner_manifest (S013 pattern).';

-- RPC-only: no client reads the manifest table directly (download RPC returns it).
ALTER TABLE public.vendor_fulfilment_manifest ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_fulfilment_manifest FORCE  ROW LEVEL SECURITY;
REVOKE ALL ON public.vendor_fulfilment_manifest FROM anon, authenticated;
-- (No SELECT policy: with FORCE RLS + no permissive policy, every client role sees
--  zero rows on a direct read. All access is via the SECURITY DEFINER RPCs below.)

-- ----------------------------------------------------------------------------
-- 2 · vendor_order_offline_scan_log — the append-only vendor-side reconciliation
--     trail (mirror of offline_scan_log, but vendor-team-scoped and NOT
--     organiser-readable). Stores the fp, never the raw token (DPPA §4a). The
--     append-only fp record is the PRIMARY idempotency anchor (RS025): a re-synced
--     already-CONFIRMED order dedups to DUPLICATE here BEFORE `collect_vendor_order`
--     is ever called — the 23505 catch in the sync RPC is only a concurrency net.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_order_offline_scan_log (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_team_id     UUID NOT NULL REFERENCES public.vendor_team(id) ON DELETE CASCADE,
    gathering_id       UUID NOT NULL REFERENCES public.gathering(id)   ON DELETE RESTRICT,
    manifest_id        UUID REFERENCES public.vendor_fulfilment_manifest(id) ON DELETE SET NULL,
    order_qr_token_fp  TEXT,               -- ADR-023 fp; NULL only for a malformed token row
    scanned_at         TIMESTAMPTZ,        -- client-asserted physical scan time; NOT clamped (Item 1c); NULL if malformed
    local_result       TEXT NOT NULL,      -- client's advisory decision; never trusted for the outcome
    server_result      public.sync_result, -- the server-derived reconciliation outcome (authoritative)
    conflict_details   JSONB,
    synced_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS vendor_order_offline_scan_log_fp_idx
    ON public.vendor_order_offline_scan_log (order_qr_token_fp);
CREATE INDEX IF NOT EXISTS vendor_order_offline_scan_log_team_synced_idx
    ON public.vendor_order_offline_scan_log (vendor_team_id, synced_at);
CREATE INDEX IF NOT EXISTS vendor_order_offline_scan_log_gathering_idx
    ON public.vendor_order_offline_scan_log (gathering_id);

COMMENT ON TABLE public.vendor_order_offline_scan_log IS
    'S027: append-only vendor-side offline fulfilment reconciliation trail. Stores '
    'ADR-023 fps only. Vendor-team-scoped read (NO organiser path — the RS024-F1 / '
    'RS026 lesson). Writes only via sync_vendor_order_collections (SECURITY DEFINER).';

ALTER TABLE public.vendor_order_offline_scan_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_order_offline_scan_log FORCE  ROW LEVEL SECURITY;
REVOKE ALL ON public.vendor_order_offline_scan_log FROM anon, authenticated;
-- Vendors read ONLY their own team's scan trail. No organiser branch (Item 3c).
GRANT SELECT ON public.vendor_order_offline_scan_log TO authenticated;
CREATE POLICY vendor_order_offline_scan_log_select_team
    ON public.vendor_order_offline_scan_log
    FOR SELECT TO authenticated
    USING (vendor_team_id IN (SELECT public._vendor_team_ids_for_caller()));
-- No INSERT/UPDATE/DELETE policy → clients cannot write (FORCE RLS); the SECURITY
-- DEFINER sync RPC (owned by postgres) is the sole writer.

-- ----------------------------------------------------------------------------
-- 3 · download_vendor_fulfilment_manifest — build + cache + return the team's
--     READY-order manifest. Authorised by VENDOR TEAM MEMBERSHIP
--     (_vendor_team_ids_for_caller), NOT a scanner_session/PIN, NOT authorized_kinds.
--     Reuses the ADR-023 §3 Bloom/fp math verbatim from generate_scanner_manifest.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.download_vendor_fulfilment_manifest(
    p_gathering_id   UUID,
    p_vendor_team_id UUID,
    p_expected_n     INT     DEFAULT 1000,
    p_false_positive NUMERIC DEFAULT 0.001,
    p_valid_hours    INT     DEFAULT 24
)
RETURNS TABLE (
    manifest_id    UUID,
    gathering_id   UUID,
    vendor_team_id UUID,
    bloom_filter   BYTEA,
    bloom_m        INT,
    bloom_k        INT,
    order_hashes   TEXT[],
    actual_n       INT,
    generated_at   TIMESTAMPTZ,
    valid_until    TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
-- trap #4: the RETURNS TABLE OUT-params (gathering_id, vendor_team_id, …) share
-- names with vendor_fulfilment_manifest columns used in the INSERT/ON CONFLICT
-- below. Resolve any such ambiguity to the COLUMN (the DML target); every OUT
-- value is returned positionally via v_/p_-prefixed names, so none is shadowed.
#variable_conflict use_column
DECLARE
    v_uid         UUID := auth.uid();
    v_company     UUID;
    v_n           INT := p_expected_n;
    v_m           INT;
    v_k           INT;
    v_nbytes      INT;
    v_filter      BYTEA;
    v_hashes      TEXT[] := '{}';
    v_actual_n    INT := 0;
    v_manifest_id UUID;
    v_valid_until TIMESTAMPTZ;
    v_tok         TEXT;
    v_i           INT;
    v_pos         BIGINT;
    v_byte        INT;
    v_d           BYTEA;
    r             RECORD;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to download a fulfilment manifest'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Team-membership authorisation (ADR-022; trap #2 — auth.uid(), not current_user).
    IF p_vendor_team_id NOT IN (SELECT public._vendor_team_ids_for_caller()) THEN
        RAISE EXCEPTION 'You are not a member of vendor team %', p_vendor_team_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT vt.vendor_company_id INTO v_company
      FROM public.vendor_team vt WHERE vt.id = p_vendor_team_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor team % not found', p_vendor_team_id USING ERRCODE = 'no_data_found';
    END IF;

    IF p_false_positive <= 0 OR p_false_positive >= 1 THEN
        RAISE EXCEPTION 'false_positive must be in (0,1), got %', p_false_positive
            USING ERRCODE = 'check_violation';
    END IF;
    IF v_n < 1 THEN v_n := 1; END IF;

    -- Bloom parameters (ADR-023 §3, verbatim).
    v_m := CEIL(-v_n * LN(p_false_positive) / (LN(2) ^ 2));
    IF v_m < 1 THEN v_m := 1; END IF;
    v_k := GREATEST(1, ROUND((v_m::numeric / v_n) * LN(2)));
    v_nbytes := CEIL(v_m / 8.0);
    v_filter := decode(repeat('00', v_nbytes), 'hex');

    -- Build filter + exact authority set from this team's READY orders at this
    -- gathering. fp over the canonical lowercase UUID text (ADR-023 §3).
    FOR r IN
        SELECT vo.order_qr_token::text AS tok
          FROM public.vendor_order vo
         WHERE vo.gathering_id   = p_gathering_id
           AND vo.vendor_team_id = p_vendor_team_id
           AND vo.status         = 'READY'
    LOOP
        v_tok := r.tok;
        v_hashes := array_append(v_hashes, encode(digest(v_tok, 'sha256'), 'hex'));
        FOR v_i IN 0..v_k - 1 LOOP
            v_d := digest(v_tok || ':' || v_i::text, 'sha256');
            v_pos := ((get_byte(v_d,0)::bigint << 40) | (get_byte(v_d,1)::bigint << 32)
                    | (get_byte(v_d,2)::bigint << 24) | (get_byte(v_d,3)::bigint << 16)
                    | (get_byte(v_d,4)::bigint << 8)  |  get_byte(v_d,5)::bigint) % v_m;
            v_byte := (v_pos >> 3)::int;
            v_filter := set_byte(v_filter, v_byte, get_byte(v_filter, v_byte) | (1 << (v_pos & 7)::int));
        END LOOP;
        v_actual_n := v_actual_n + 1;
    END LOOP;

    v_valid_until := now() + make_interval(hours => p_valid_hours);

    INSERT INTO public.vendor_fulfilment_manifest (
        gathering_id, vendor_team_id, vendor_company_id, bloom_filter,
        bloom_m, bloom_k, order_hashes, actual_n, generated_at, valid_until
    )
    VALUES (
        p_gathering_id, p_vendor_team_id, v_company, v_filter,
        v_m, v_k, v_hashes, v_actual_n, now(), v_valid_until
    )
    ON CONFLICT (gathering_id, vendor_team_id) DO UPDATE
        SET bloom_filter      = EXCLUDED.bloom_filter,
            bloom_m           = EXCLUDED.bloom_m,
            bloom_k           = EXCLUDED.bloom_k,
            order_hashes      = EXCLUDED.order_hashes,
            actual_n          = EXCLUDED.actual_n,
            vendor_company_id = EXCLUDED.vendor_company_id,
            generated_at      = EXCLUDED.generated_at,
            valid_until       = EXCLUDED.valid_until
    RETURNING id INTO v_manifest_id;

    -- No domain event: manifest generation is a cache build, not a domain fact.
    -- The only domain fact (a collection) is emitted by collect_vendor_order on
    -- sync — so S027 introduces NO new event type (clean ADR-015 posture).

    RETURN QUERY
        SELECT v_manifest_id, p_gathering_id, p_vendor_team_id, v_filter,
               v_m, v_k, v_hashes, v_actual_n, now()::timestamptz, v_valid_until;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.download_vendor_fulfilment_manifest(UUID, UUID, INT, NUMERIC, INT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.download_vendor_fulfilment_manifest(UUID, UUID, INT, NUMERIC, INT) TO authenticated;

-- ----------------------------------------------------------------------------
-- 4 · sync_vendor_order_collections — reconcile a batch of buffered offline
--     collection scans. WRAPS the existing collect_vendor_order (never duplicates
--     the state machine or the accrual). `p_manifest_id` is the batch's team-binding
--     authorization handle; the server re-derives every security fact per scan.
--
--     RETURN CONTRACT (for the future Flutter client):
--       rows -> per-scan advisory reconciliation results (server_result is
--               authoritative; the client's local_result is never trusted back).
--       RAISE insufficient_privilege / no_data_found -> whole-batch auth failure
--               (not authenticated / manifest unknown / manifest not your team).
--       RAISE check_violation -> malformed batch (not an array / over the cap).
--
--     Idempotency (RS025): PRIMARY = fp pre-dedup on the append-only log (a re-synced
--     already-CONFIRMED order returns DUPLICATE without calling collect). SECONDARY =
--     catching collect's 23505 (a genuine concurrency race where two syncs interleave
--     before either logs). Neither leaks a double accrual.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sync_vendor_order_collections(
    p_manifest_id UUID,
    p_scans       JSONB
)
RETURNS TABLE (
    order_qr_token TEXT,
    result         public.sync_result,
    details        JSONB
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    v_uid          UUID := auth.uid();
    v_team         UUID;
    v_gathering    UUID;
    v_valid_until  TIMESTAMPTZ;
    v_expired      BOOLEAN;
    v_scan         JSONB;
    v_token        TEXT;
    v_scanned_at   TIMESTAMPTZ;
    v_local        TEXT;
    v_fp           TEXT;
    v_uuid         UUID;
    v_result       public.sync_result;
    v_details      JSONB;
    v_log_team     UUID;   -- team/gathering the log row is attributed to (see RS027-F1 below)
    v_log_gathering UUID;
    v_now          TIMESTAMPTZ := now();
    c_max_batch CONSTANT INT := 200;   -- RS025 §4a input-bound sweep
    c_uuid_re   CONSTANT TEXT :=
        '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$';
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to sync offline collections'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- The manifest_id is the batch's team-binding authorization context (Item 1b):
    -- it ties this batch to a team the caller controls. It is NOT a security
    -- substitute for re-derivation — collect_vendor_order re-checks each order below.
    SELECT m.vendor_team_id, m.gathering_id, m.valid_until
      INTO v_team, v_gathering, v_valid_until
      FROM public.vendor_fulfilment_manifest m
     WHERE m.id = p_manifest_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Fulfilment manifest % not found', p_manifest_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_team NOT IN (SELECT public._vendor_team_ids_for_caller()) THEN
        RAISE EXCEPTION 'Manifest % does not belong to your team', p_manifest_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    -- Expiry is recorded as window-binding EVIDENCE (Item 1b), NOT a hard reject:
    -- the authoritative staleness bound is collect_vendor_order's (ready_at,
    -- ready_at+4h] re-check, applied per scan below.
    v_expired := (v_valid_until < v_now);

    IF p_scans IS NULL OR jsonb_typeof(p_scans) <> 'array' THEN
        RAISE EXCEPTION 'p_scans must be a JSON array of scans' USING ERRCODE = 'check_violation';
    END IF;
    IF jsonb_array_length(p_scans) > c_max_batch THEN
        RAISE EXCEPTION 'p_scans exceeds the max batch size of % (got %)',
            c_max_batch, jsonb_array_length(p_scans) USING ERRCODE = 'check_violation';
    END IF;

    FOR v_scan IN SELECT * FROM jsonb_array_elements(p_scans)
    LOOP
        v_token   := v_scan->>'order_qr_token';
        v_local   := COALESCE(v_scan->>'local_result', 'UNKNOWN');
        v_details := NULL;
        v_fp      := NULL;
        v_result  := NULL;
        v_log_team      := v_team;        -- default: the manifest's batch context …
        v_log_gathering := v_gathering;   -- … overridden to the order's own on CONFIRMED (RS027-F1)

        -- scanned_at: parse WITHOUT degrade-to-now. A security-relevant client time
        -- is never silently rewritten (Item 1c) — a malformed one is rejected loudly.
        BEGIN
            v_scanned_at := (v_scan->>'scanned_at')::timestamptz;
        EXCEPTION WHEN data_exception THEN
            v_scanned_at := NULL;
        END;

        IF v_token IS NULL OR v_token !~ c_uuid_re THEN
            v_result  := 'TOKEN_NOT_FOUND';
            v_details := jsonb_build_object('reason', 'malformed_token');
        ELSIF v_scanned_at IS NULL THEN
            v_result  := 'INVALID_STATE';
            v_details := jsonb_build_object('reason', 'malformed_scanned_at');
        ELSE
            v_uuid := v_token::uuid;
            v_fp   := encode(digest(v_uuid::text, 'sha256'), 'hex');   -- ADR-023 §3

            -- PRIMARY idempotency (RS025): a prior CONFIRMED offline scan of this
            -- order for this team => DUPLICATE, WITHOUT calling collect. Proven in s024.
            IF EXISTS (
                SELECT 1 FROM public.vendor_order_offline_scan_log l
                 WHERE l.order_qr_token_fp = v_fp
                   AND l.vendor_team_id    = v_team
                   AND l.server_result     = 'CONFIRMED'
            ) THEN
                v_result  := 'DUPLICATE';
                v_details := jsonb_build_object('reason', 'already_synced');
            ELSE
                -- Wrap the ONLINE core: it re-derives team ownership, status, and
                -- the (ready_at, ready_at+4h] window, backdates occurred_at to the
                -- physical scan time, and drives the (inert) accrual. We never
                -- duplicate any of it. Its RAISEs (all pre-write, G5) map to results.
                BEGIN
                    PERFORM 1 FROM public.collect_vendor_order(v_uuid, v_scanned_at);
                    v_result := 'CONFIRMED';
                EXCEPTION
                    WHEN unique_violation THEN            -- 23505 already collected (race net)
                        v_result  := 'DUPLICATE';
                        v_details := jsonb_build_object('reason', 'already_collected_race');
                    WHEN insufficient_privilege THEN      -- foreign team / no person
                        -- SEC-LOW oracle-close (inline security pass): a foreign REAL
                        -- order and a phantom token return the SAME result AND the SAME
                        -- reason, so a caller holding a token cannot distinguish "a real
                        -- order for another team" from "no such order" (Vol 14 Ch7
                        -- wrong ≡ not-found; contextual-blind). The foreign order is
                        -- never mutated (collect raised pre-write, G5).
                        v_result  := 'TOKEN_NOT_FOUND';
                        v_details := jsonb_build_object('reason', 'no_matching_order');
                    WHEN no_data_found THEN               -- no order for the token
                        v_result  := 'TOKEN_NOT_FOUND';
                        v_details := jsonb_build_object('reason', 'no_matching_order');
                    WHEN check_violation THEN             -- window / state / future — REJECT, not clamp
                        v_result  := 'INVALID_STATE';
                        v_details := jsonb_build_object('reason', 'window_or_state');
                END;
            END IF;
        END IF;

        -- RS027-F1 (independent zuka-tester/zuka-security): a CONFIRMED collection stamps
        -- the log with the ORDER's true team+gathering, not the manifest's, so the vendor
        -- reconciliation trail agrees with the authoritative event store even on a
        -- cross-gathering same-team sync (a G1 manifest collecting a same-team G2 order).
        -- Leak-safe: CONFIRMED ⇒ collect_vendor_order authorised the order to a team the
        -- caller owns, so the row can never land under a foreign team. Non-collected
        -- results keep the manifest's batch context (a foreign/phantom row must NOT be
        -- attributed to a foreign team — that would leak the attempt to that team).
        IF v_result = 'CONFIRMED' THEN
            SELECT vo.vendor_team_id, vo.gathering_id INTO v_log_team, v_log_gathering
              FROM public.vendor_order vo WHERE vo.order_qr_token = v_uuid;
        END IF;

        IF v_expired THEN
            v_details := COALESCE(v_details, '{}'::jsonb) || jsonb_build_object('manifest_expired', true);
        END IF;

        INSERT INTO public.vendor_order_offline_scan_log (
            vendor_team_id, gathering_id, manifest_id, order_qr_token_fp,
            scanned_at, local_result, server_result, conflict_details, synced_at
        ) VALUES (
            v_log_team, v_log_gathering, p_manifest_id, v_fp,
            v_scanned_at, v_local, v_result, v_details, v_now
        );

        order_qr_token := v_token;
        result         := v_result;
        details        := v_details;
        RETURN NEXT;
    END LOOP;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.sync_vendor_order_collections(UUID, JSONB) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.sync_vendor_order_collections(UUID, JSONB) TO authenticated;
