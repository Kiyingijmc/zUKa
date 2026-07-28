-- Migration: sync_offline_scans_v2
-- Contract: ADR-023 Addendum A4 (sync-by-hash + journal events). Spec:
-- 2026-07-27 offline robustness §4/§8. Offline manifest hashing contract:
-- see ADR-023 (frozen) + Addendum A. SQL signature UNCHANGED (no grant /
-- drift blast radius); the JSONB element contract evolves compatibly.
-- Forward-only.
--
-- REVIEW ROUND 1 (RS090, 2026-07-28): this migration was NOT yet shipped
-- anywhere but this branch when the review landed, so it is edited IN PLACE
-- (no separate corrective migration) — the deltas below fold I1-I4/M1/M3/M4
-- directly into the same file:
--   I1 malformed event_kind no longer 23514-aborts the batch (CHECK
--      violation on offline_scan_log.event_kind) — validated per-element,
--      degrades to a TOKEN_NOT_FOUND row, batch continues (N3 posture).
--   I2 journal idempotency widened from SESSION scope to GATHERING scope
--      (unique index + replay lookup both keyed on gathering_id, matching
--      ADR-023 Addendum A4's actual key: (device_id, journal_seq) is a
--      property of the DEVICE across a gathering, not of one scanner
--      session — a session boundary must never re-open a device's window).
--   I3 (test-only, see the suite) — [17] gained real teeth.
--   I4 concurrent identical batches: CLAIM-FIRST two-phase journal write for
--      any element carrying (device_id, journal_seq) — claim the slot via
--      INSERT .. ON CONFLICT DO NOTHING before any ticket work, finalize
--      with an UPDATE once the element's outcome is known. A genuinely
--      concurrent duplicate batch now blocks on the unique index (cheap,
--      no partial ticket mutation to unwind) instead of racing a half-
--      applied UPDATE to the ticket row.
--   M1 the over-ask clamp floors at 1 (admitted_n>=1 CHECK safety against a
--      future co-writer's admits_count leaving `remaining <= 0`).
--   M3 non-scan local_result default unified to 'UNKNOWN' (matches scan).
--   M4 sig is length-capped (reject > 512 chars, not silently accepted) and
--      reversal_of_device/reversal_of_seq are cast to uuid/bigint with
--      degrade-to-NULL, never embedded as raw unvalidated client text.
--      FINAL REVIEW: an oversized sig is also NULLed before either journal
--      INSERT (claim or legacy tail) — malformed_sig rejects the element
--      AND the oversized blob is never persisted, not merely un-trusted.
--
-- REVIEW ROUND 2 (RS090-SEC, 2026-07-28 — security gate PASS-WITH-FIXES),
-- folded into this same in-place edit (still unshipped):
--   HIGH-3(b) the BURN path now also honours the session's MANIFEST expiry
--      (scanner_manifest.valid_until), not just the session's own expiry —
--      a session can outlive its manifest (S090-SEC HIGH-3(a) grace window
--      exists precisely so late reconciliation of an ALREADY-SYNCED batch
--      still works; it must not also let a STALE manifest keep admitting
--      NEW tickets). A 'scan' element resolving to a live ISSUED ticket
--      whose session's manifest has valid_until <= now() degrades to
--      INVALID_STATE/manifest_expired instead of CONFIRMED — per-element,
--      batch continues (N3 posture), no abort. wave_in/reversal RECORDED
--      is unaffected (touches no ticket either way).
--   MED-1 the claim INSERT no longer fires for a parse-invalid element
--      (malformed event_kind / oversized sig): v_device/v_seq are nulled
--      the moment v_parse_ok goes false, so the common tail's finalize
--      falls through to the LEGACY (no device/seq) INSERT path — the
--      (gathering_id, device_id, journal_seq) slot is never claimed by a
--      malformed element, so a corrected retry with the SAME (device,seq)
--      succeeds (CONFIRMED) instead of permanently reading back DUPLICATE.
--      The replay-echo `details` also drops `original_result` (a probe
--      that let a caller learn another element's server_result via replay
--      without re-earning it) — keeps `replay`/`race` only.
--   MED-4 `local_result` is validated against the documented set
--      (ADMITTED/DENIED/UNKNOWN, matching offline_scan_log's original
--      column comment) — anything else (including an oversized string)
--      degrades to 'UNKNOWN', same posture as event_kind (never abort).
--      `admitted_n` is clamped GREATEST(1, LEAST(n, 1000)) at parse time
--      (covers the wave_in/reversal path, where no downstream seats-based
--      bound exists) — applied uniformly, which also caps what a 'scan'
--      element's raw request can leave in the audit log before the
--      seats-based accrual logic independently re-derives the real amount.

ALTER TYPE public.sync_result ADD VALUE IF NOT EXISTS 'RECORDED';

ALTER TABLE public.offline_scan_log
    ADD COLUMN device_id     UUID,
    ADD COLUMN journal_seq   BIGINT,
    ADD COLUMN event_kind    TEXT NOT NULL DEFAULT 'scan'
        CHECK (event_kind IN ('scan', 'wave_in', 'reversal')),
    ADD COLUMN admitted_n    INT  NOT NULL DEFAULT 1 CHECK (admitted_n >= 1),
    ADD COLUMN sig           TEXT,
    ADD COLUMN device_key_id UUID;

COMMENT ON COLUMN public.offline_scan_log.device_id IS
    'Addendum A4 journal identity. With journal_seq: the idempotency key, '
    'scoped to the GATHERING (not the scanner session — RS090 I2): a device''s '
    'journal window spans every session ever opened on that gathering.';
COMMENT ON COLUMN public.offline_scan_log.sig IS
    'S081 SEAM: Ed25519 signature over the journal line, stored UNVERIFIED '
    'until device-key registration lands (spec §6 — gossip stays advisory).';

-- RS090 I2: gathering-scoped, not session-scoped — a session boundary must
-- never re-open a device's idempotency window on the same gathering.
CREATE UNIQUE INDEX offline_scan_log_journal_idx
    ON public.offline_scan_log (gathering_id, device_id, journal_seq)
    WHERE device_id IS NOT NULL AND journal_seq IS NOT NULL;

COMMENT ON COLUMN public.ticket.admits_count IS
    'Bodies actually admitted (1..seats_per_unit); NULL until any admission. '
    'Writers: sync_offline_scans v2 (offline accrual, 20260727140000) and '
    'check_in_bucket (SB-1 Phase B, online path — interlock, keep semantics aligned).';

-- ---------------------------------------------------------------------------
-- sync_offline_scans — same signature, CREATE OR REPLACE. LIVE body from
-- 20260719160000_scanner_authorized_kinds.sql:756-1005 (confirmed via \sf
-- against this DB before editing), with EXACTLY these additions:
--   1. new DECLARE locals for the A4 journal/party fields + RS090 validation/
--      claim locals
--   2. per-element: parse event_kind/device_id/journal_seq/admitted_n/sig/
--      device_key_id/reversal_of_device/reversal_of_seq; validate event_kind
--      + sig length (RS090 I1/M4 — never abort the batch on bad input);
--      claim-first (device,seq) idempotency (RS090 I2/I4 — gathering-scoped,
--      race-safe); a non-scan kind (wave_in/reversal) records RECORDED, no
--      ticket touched (ADR-014 — a reversal after a server burn is a human
--      matter, surfaced not applied)
--   3. dual-input token resolver: scan_hash (A4 sync-by-hash) preferred,
--      legacy qr_token still accepted
--   4. the live-ticket lookup switches to qr_token_fp (Task 2) and also
--      fetches seats_per_unit/admits_count for party accrual
--   5. the ISSUED/CONFIRMED branch becomes party-aware accrual: partial
--      admission accrues admits_count and emits TicketPartiallyAdmitted;
--      full admission burns exactly as before (unchanged TicketCheckedIn +
--      AttendanceSeedRecord inserts); over-ask is clamped (floored at 1,
--      RS090 M1) + surfaced, never blocked (spec §8 / ADR-023 §13)
--   6. the journal row is finalized via an UPDATE of the claimed row (device+
--      seq elements) or the original tail INSERT (legacy, no device/seq)
--   7. the output echo prefers the raw token, falls back to the scan_hash
-- The PIN gate, session-keyed throttle (assert BEFORE crypt), scanned_at
-- clamp, kind-scope predicates, capacity-overrun semantics, and the two
-- original event inserts in the full-burn arm are byte-identical.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.sync_offline_scans(
    p_session_id   UUID,
    p_operator_pin TEXT,
    p_scans        JSONB
)
RETURNS TABLE (
    qr_token TEXT,
    result   public.sync_result,
    details  JSONB
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_gathering  UUID;
    v_pin_hash   TEXT;
    v_session_kinds TEXT[];
    v_starts_at  TIMESTAMPTZ;
    v_capacity   INT;
    v_manifest_valid_until TIMESTAMPTZ;  -- RS090-SEC HIGH-3(b)
    v_admitted   INT;
    v_scan       JSONB;
    v_token      TEXT;
    v_scanned_at TIMESTAMPTZ;
    v_local      TEXT;
    v_fp         TEXT;
    v_uuid       UUID;
    v_ticket_id  UUID;
    v_status     TEXT;
    v_owner      UUID;
    v_ref        TEXT;
    v_expires    TIMESTAMPTZ;
    v_result     public.sync_result;
    v_details    JSONB;
    v_now        TIMESTAMPTZ := now();
    c_uuid_re CONSTANT TEXT :=
        '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$';
    -- A4 (Addendum A4 / ADR-023): sync-by-hash + journal-event locals.
    v_scan_hash  TEXT;
    v_kind       TEXT;
    v_device     UUID;
    v_seq        BIGINT;
    v_adm_n      INT;
    v_sig        TEXT;
    v_dkey       UUID;
    v_seats      INT;
    v_admits     INT;
    v_remaining  INT;
    v_new_admits INT;
    v_existing   public.sync_result;
    c_hash_re CONSTANT TEXT := '^[0-9a-f]{64}$';
    -- RS090 review round 1: input validation + claim-first race safety.
    v_parse_ok     BOOLEAN;
    v_parse_reason TEXT;
    v_claim_id     UUID;
    v_rev_device   UUID;
    v_rev_seq      BIGINT;
    c_sig_maxlen CONSTANT INT := 512;
    -- RS090-SEC2: manifest_expired is a TRANSIENT/recoverable rejection
    -- (organiser refreshes the manifest) — it must not permanently poison
    -- a claimed (device,seq) journal slot the way a real ticket-state
    -- verdict does.
    v_release_claim BOOLEAN;
BEGIN
    -- Real-key-only PIN gate (mirrors download): resolve session sans PIN; deny
    -- empty + no telemetry if it does not exist / is inactive.
    -- S061: pull the session's kind scope alongside (NULL = unscoped).
    SELECT s.gathering_id, s.pin_hash, s.authorized_kinds
      INTO v_gathering, v_pin_hash, v_session_kinds
      FROM public.scanner_session s
     WHERE s.id = p_session_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > v_now);

    IF NOT FOUND THEN
        RETURN;   -- no such/active session -> empty (denied), no telemetry
    END IF;

    -- ASSERT-BEFORE-CRYPT (S013-F0, see download): session-keyed, so the lockout
    -- bounds brute-force of the sync-injection surface with negligible anon DoS
    -- surface. Assert before evaluating the PIN — a locked session refuses every
    -- guess, incl. the winning one.
    PERFORM public._pin_throttle_assert(p_session_id, 5, interval '10 minutes');

    IF crypt(p_operator_pin, v_pin_hash) <> v_pin_hash THEN
        PERFORM public._pin_throttle_note_failure(p_session_id);
        RETURN;   -- wrong PIN -> empty (denied), failure recorded (commits)
    END IF;

    IF p_scans IS NULL OR jsonb_typeof(p_scans) <> 'array' THEN
        RAISE EXCEPTION 'p_scans must be a JSON array of scans' USING ERRCODE = 'check_violation';
    END IF;

    -- S013 fix 2: the gathering's start bounds the offline scan time (clamp).
    SELECT g.starts_at INTO v_starts_at FROM public.gathering g WHERE g.id = v_gathering;

    -- Cached capacity from the manifest; true admitted count from live data
    -- (authoritative). Overrun is tolerated, never blocked (Vol 14 Ch 8).
    -- RS090-SEC HIGH-3(b): also cache the manifest's own valid_until — the
    -- BURN path gates on this in addition to the session's own expires_at
    -- (a session can legitimately outlive its manifest during the A3/A4
    -- grace window; that window is for reconciling ALREADY-scanned batches,
    -- not for admitting fresh tickets against a stale manifest).
    SELECT m.capacity_snapshot, m.valid_until INTO v_capacity, v_manifest_valid_until
      FROM public.scanner_manifest m WHERE m.scanner_session_id = p_session_id;
    SELECT count(*) INTO v_admitted
      FROM public.ticket WHERE gathering_id = v_gathering AND status = 'CHECKED_IN';

    FOR v_scan IN SELECT * FROM jsonb_array_elements(p_scans)
    LOOP
        -- === A4: parse journal-identity + event-kind fields first ===
        v_kind := COALESCE(v_scan->>'event_kind', 'scan');
        BEGIN v_device := NULLIF(v_scan->>'device_id','')::uuid;
        EXCEPTION WHEN data_exception THEN v_device := NULL; END;
        BEGIN v_seq := (v_scan->>'journal_seq')::bigint;
        EXCEPTION WHEN data_exception THEN v_seq := NULL; END;
        -- RS090-SEC MED-4: clamp admitted_n at parse time, GREATEST(1,
        -- LEAST(n, 1000)) — covers the wave_in/reversal path (no downstream
        -- seats-based bound exists there) and incidentally caps what a
        -- 'scan' element's raw request can leave in the audit log before
        -- the seats-based accrual logic below independently re-derives the
        -- real admitted amount.
        BEGIN v_adm_n := GREATEST(1, LEAST(COALESCE((v_scan->>'admitted_n')::int, 1), 1000));
        EXCEPTION WHEN data_exception THEN v_adm_n := 1; END;
        v_sig  := v_scan->>'sig';
        BEGIN v_dkey := NULLIF(v_scan->>'device_key_id','')::uuid;
        EXCEPTION WHEN data_exception THEN v_dkey := NULL; END;
        -- RS090 M4: reversal identity fields cast + degrade-to-NULL — never
        -- embed unvalidated client text verbatim into a stored jsonb detail.
        BEGIN v_rev_device := NULLIF(v_scan->>'reversal_of_device','')::uuid;
        EXCEPTION WHEN data_exception THEN v_rev_device := NULL; END;
        BEGIN v_rev_seq := (v_scan->>'reversal_of_seq')::bigint;
        EXCEPTION WHEN data_exception THEN v_rev_seq := NULL; END;

        -- RS090 M3: unify local_result default across every element kind.
        -- RS090-SEC MED-4: validate against the documented set (matches
        -- offline_scan_log's original column comment: "client's offline
        -- decision: ADMITTED / DENIED / UNKNOWN") — anything else,
        -- including an oversized string, degrades to 'UNKNOWN'. Same
        -- posture as event_kind: this is an advisory audit echo, degrade
        -- never abort.
        v_local := COALESCE(v_scan->>'local_result', 'UNKNOWN');
        IF v_local NOT IN ('ADMITTED', 'DENIED', 'UNKNOWN') THEN
            v_local := 'UNKNOWN';
        END IF;

        -- Reset per-iteration output-shaping locals (PL/pgSQL locals are NOT
        -- reset automatically between loop iterations — a stale v_token/
        -- v_scan_hash from a PRIOR element would otherwise leak into this
        -- element's echoed qr_token on the non-scan/malformed branches).
        -- RS090 final review: v_details is in this same boat — restored from
        -- the original S061 body. Without this reset, an ALREADY_IN (live
        -- CHECKED_IN branch) or a redeemed-fp DUPLICATE/ALREADY_IN arm (none
        -- of which assign v_details) would echo the PRIOR element's details
        -- (e.g. a leaked over_admission) into both the returned row and this
        -- element's offline_scan_log.conflict_details.
        v_token      := NULL;
        v_scan_hash  := NULL;
        v_claim_id   := NULL;
        v_fp         := NULL;
        v_details    := NULL;
        v_release_claim := false;
        v_scanned_at := v_now;   -- default for non-scan/malformed rows; the
                                  -- scan branch below overwrites with the
                                  -- clamped client time.

        -- RS090 I1/M4: validate BEFORE any side effect. An unknown event_kind
        -- would otherwise 23514 the whole batch on offline_scan_log's CHECK
        -- (contradicts N3's no-batch-abort posture); an oversized sig is
        -- rejected rather than silently accepted.
        v_parse_ok := true;
        v_parse_reason := NULL;
        IF v_kind NOT IN ('scan', 'wave_in', 'reversal') THEN
            v_parse_ok := false;
            v_parse_reason := 'malformed_event_kind';
        ELSIF v_sig IS NOT NULL AND length(v_sig) > c_sig_maxlen THEN
            v_parse_ok := false;
            v_parse_reason := 'malformed_sig';
            -- RS090 final review: the oversized value itself must not be
            -- persisted (both the claim INSERT and the legacy tail INSERT
            -- store v_sig verbatim) — reject the element AND null the local
            -- so no oversized blob lands in offline_scan_log.sig.
            v_sig := NULL;
        END IF;

        -- RS090-SEC MED-1: a parse-invalid element must NOT consume the
        -- (device_id, journal_seq) journal slot — a single malformed
        -- element (typo'd event_kind, an oversized sig on an otherwise-good
        -- scan) would otherwise permanently burn that slot in the unique
        -- index, and every future corrected retry with the SAME
        -- (device,seq) would read back a false DUPLICATE forever. Null the
        -- identity here so the claim block below is skipped entirely (its
        -- guard is `v_device IS NOT NULL AND v_seq IS NOT NULL`) and the
        -- common tail's finalize falls through to the LEGACY (no device/
        -- seq) INSERT path — the audit row still records THIS attempt, just
        -- untracked for idempotency, exactly like a client that never sent
        -- journal identity at all.
        IF NOT v_parse_ok THEN
            v_device := NULL;
            v_seq    := NULL;
        END IF;

        -- RS090 I2/I4: (device_id, journal_seq) idempotency is GATHERING-
        -- scoped (ADR-023 Addendum A4) — a session boundary must never
        -- re-open a device's journal window. Two-phase claim: (a) cheap
        -- SELECT for an already-committed replay; (b) CLAIM the slot via
        -- INSERT .. ON CONFLICT DO NOTHING before any ticket work, so a
        -- genuinely concurrent identical batch blocks on the unique index
        -- (not on a half-applied ticket UPDATE) and loses cleanly.
        IF v_device IS NOT NULL AND v_seq IS NOT NULL THEN
            SELECT l.server_result INTO v_existing
              FROM public.offline_scan_log l
             WHERE l.gathering_id = v_gathering
               AND l.device_id = v_device AND l.journal_seq = v_seq
               AND l.server_result IS NOT NULL;
            IF FOUND THEN
                -- RS090-SEC MED-1: do NOT echo the prior element's
                -- server_result back to the caller — a replay is a
                -- confirmation of duplication, not a channel for a caller
                -- to probe what a DIFFERENT (possibly different-device)
                -- submission of this (device,seq) actually resolved to.
                qr_token := NULL;
                result   := 'DUPLICATE';
                details  := jsonb_build_object('replay', true);
                RETURN NEXT;
                CONTINUE;
            END IF;

            INSERT INTO public.offline_scan_log (
                scanner_session_id, gathering_id, qr_token_fp, scanned_at,
                local_result, synced_at, server_result, conflict_details,
                device_id, journal_seq, event_kind, admitted_n, sig, device_key_id
            ) VALUES (
                p_session_id, v_gathering, NULL, v_now,
                v_local, v_now, NULL, NULL,
                v_device, v_seq,
                CASE WHEN v_parse_ok THEN v_kind ELSE 'scan' END,
                v_adm_n, v_sig, v_dkey
            )
            ON CONFLICT (gathering_id, device_id, journal_seq)
                WHERE device_id IS NOT NULL AND journal_seq IS NOT NULL
            DO NOTHING
            RETURNING id INTO v_claim_id;

            IF v_claim_id IS NULL THEN
                -- Lost the race: a concurrent identical batch's claim
                -- blocked us until it committed. Its row is authoritative.
                qr_token := NULL;
                result   := 'DUPLICATE';
                details  := jsonb_build_object('replay', true, 'race', true);
                RETURN NEXT;
                CONTINUE;
            END IF;
        END IF;

        -- === Branch on validity / kind. Each arm computes v_result/v_details
        --     (and, for a valid 'scan', does the ticket work). The common
        --     tail below finalizes the journal row — UPDATE the claim (device
        --     +seq elements) or INSERT the legacy tail row (no device/seq,
        --     RS090 I4d) — and emits the output row. ===
        IF NOT v_parse_ok THEN
            v_result  := 'TOKEN_NOT_FOUND';
            v_details := jsonb_build_object('reason', v_parse_reason);

        ELSIF v_kind <> 'scan' THEN
            -- A4 non-scan journal events: record, touch nothing (ADR-014 —
            -- a reversal after a server burn is a human matter, surfaced
            -- not applied).
            v_result := 'RECORDED';
            v_details := CASE v_kind
                WHEN 'wave_in' THEN jsonb_build_object('wave_in', true, 'count', v_adm_n)
                ELSE jsonb_build_object('reversal', true,
                        'reversal_of_device', v_rev_device,
                        'reversal_of_seq',    v_rev_seq)
            END;

        ELSE
            -- N3: a single malformed client timestamp must not abort the whole
            -- batch (which would lose every admission in it) — degrade to v_now.
            BEGIN
                v_scanned_at := COALESCE((v_scan->>'scanned_at')::timestamptz, v_now);
            EXCEPTION WHEN data_exception THEN
                v_scanned_at := v_now;
            END;
            -- S013 fix 2 (R012-F1): clamp the client's scanned_at into [starts_at, now]
            -- and use the clamped value for the expiry decision AND redeemed_at AND
            -- the attendance seed. This BOUNDS back-dating to the event window: it
            -- fully blocks admitting a token whose expiry precedes starts_at and kills
            -- the egregious "year-2000" fabrication. RESIDUAL (honest, per zuka-backend
            -- gate): when expires_at > starts_at, a late arrival can still be back-dated
            -- into [starts_at, expires_at]; separating that from a legitimate pre-expiry
            -- offline scan needs a trusted per-scan timestamp (Phase-4 signed scan time),
            -- out of scope. The now-cap is applied UNCONDITIONALLY so even a NULL
            -- starts_at (unreachable today — gathering.starts_at is NOT NULL) can never
            -- defeat the upper bound.
            v_scanned_at := LEAST(v_scanned_at, v_now);
            IF v_starts_at IS NOT NULL THEN
                v_scanned_at := GREATEST(v_scanned_at, v_starts_at);
            END IF;
            v_ticket_id  := NULL;

            -- A4: dual-input token resolver — scan_hash (sync-by-hash) preferred,
            -- legacy qr_token still accepted (backward compatibility, S090 [22]).
            v_token     := v_scan->>'qr_token';
            v_scan_hash := lower(COALESCE(v_scan->>'scan_hash', ''));

            IF v_scan_hash ~ c_hash_re THEN
                v_fp := v_scan_hash;                     -- A4 sync-by-hash
            ELSIF v_token IS NOT NULL AND v_token ~ c_uuid_re THEN
                v_uuid := v_token::uuid;
                v_fp   := encode(digest(v_uuid::text, 'sha256'), 'hex');
            ELSE
                v_fp := NULL;
            END IF;

            IF v_fp IS NULL THEN
                v_result  := 'TOKEN_NOT_FOUND';
                v_details := jsonb_build_object('reason', 'malformed_token');
            ELSE
                -- Contextual-blind (Vol 14 Ch 6): bind the lookup to THIS session's
                -- gathering (N1 fix). A live token from a DIFFERENT gathering must
                -- not be resolved/admitted/burned here.
                -- S061: also bind to the session's authorized_kinds — an out-of-scope
                -- kind must not be admissible via the offline path either.
                SELECT t.id, t.status, t.owner_id, t.ticket_ref, t.expires_at,
                       t.seats_per_unit, COALESCE(t.admits_count, 0)
                  INTO v_ticket_id, v_status, v_owner, v_ref, v_expires,
                       v_seats, v_admits
                  FROM public.ticket t
                 WHERE t.qr_token_fp = v_fp
                   AND t.gathering_id = v_gathering
                   AND (v_session_kinds IS NULL OR t.ticket_type = ANY(v_session_kinds))
                   FOR UPDATE;

                IF FOUND THEN
                    IF v_status = 'ISSUED' AND v_expires IS NOT NULL AND v_expires < v_scanned_at THEN
                        -- Expiry decision uses the CLAMPED scan time (R012-F1).
                        v_result  := 'INVALID_STATE';
                        v_details := jsonb_build_object(
                            'ticket_status', v_status, 'reason', 'expired', 'expires_at', v_expires);
                    ELSIF v_status = 'ISSUED' AND v_manifest_valid_until IS NOT NULL
                          AND v_manifest_valid_until <= v_now THEN
                        -- RS090-SEC HIGH-3(b): the session's MANIFEST has
                        -- expired. A session can legitimately outlive its
                        -- manifest during the A3/A4 grace window (HIGH-3(a):
                        -- expires_at = gathering.ends_at + 6h) — that window
                        -- exists to reconcile a batch the client ALREADY
                        -- scanned before the manifest went stale, not to
                        -- keep admitting fresh tickets against it. Per-
                        -- element degrade (N3 posture): the batch continues,
                        -- this ticket is simply not burned.
                        --
                        -- RS090-SEC2: this is a TRANSIENT rejection, unlike
                        -- a real ticket-state verdict (expired/ALREADY_IN/
                        -- etc.) — it is expected to be corrected in-band by
                        -- an organiser refreshing the manifest, not by a
                        -- human reversing a burn. Do NOT finalize the
                        -- journal claim with this verdict (MED-1 precedent:
                        -- a recoverable rejection must not consume the
                        -- (device,seq) slot) — the common tail below
                        -- releases it instead.
                        v_result  := 'INVALID_STATE';
                        v_details := jsonb_build_object(
                            'ticket_status', v_status, 'reason', 'manifest_expired');
                        v_release_claim := true;
                    ELSIF v_status = 'ISSUED' THEN
                        -- A4 party accrual: bodies admitted vs seats_per_unit. Overrun
                        -- tolerated + surfaced (Vol 14 Ch 8 / spec §8 / ADR-023 §13),
                        -- never blocked. Burns exactly at full occupancy.
                        v_remaining := v_seats - v_admits;
                        v_details   := NULL;
                        IF v_adm_n > v_remaining THEN
                            v_details := jsonb_build_object(
                                'over_admission', true,
                                'requested', v_adm_n, 'remaining', v_remaining,
                                'seats_per_unit', v_seats);
                            -- RS090 M1: floor at 1 — admitted_n>=1 CHECK safety
                            -- against a future co-writer (check_in_bucket)
                            -- leaving remaining <= 0.
                            v_adm_n := GREATEST(v_remaining, 1);
                        END IF;
                        v_new_admits := v_admits + v_adm_n;
                        v_result     := 'CONFIRMED';

                        IF v_new_admits >= v_seats THEN
                            -- full: burn exactly as before, admits_count closed
                            UPDATE public.ticket
                               SET status            = 'CHECKED_IN',
                                   qr_token          = NULL,
                                   redeemed_token_fp = v_fp,
                                   redeemed_at       = v_scanned_at,
                                   admits_count      = v_new_admits,
                                   version           = version + 1
                             WHERE id = v_ticket_id;

                            INSERT INTO public.domain_events (
                                aggregate_type, aggregate_id, event_type, event_version,
                                payload, metadata, recorded_by
                            ) VALUES (
                                'Ticket', v_ticket_id, 'TicketCheckedIn', 1,
                                jsonb_build_object(
                                    'ticket_id', v_ticket_id, 'ticket_ref', v_ref,
                                    'gathering_id', v_gathering, 'person_id', v_owner,
                                    'checked_in_at', v_scanned_at, 'operator_session_id', p_session_id
                                ),
                                jsonb_build_object(
                                    'source', 'rpc:sync_offline_scans', 'version', 1,
                                    'offline', true, 'synced_at', v_now
                                ),
                                NULL
                            );
                            INSERT INTO public.domain_events (
                                aggregate_type, aggregate_id, event_type, event_version,
                                payload, metadata, recorded_by
                            ) VALUES (
                                'Ticket', v_ticket_id, 'AttendanceSeedRecord', 1,
                                jsonb_build_object(
                                    'ticket_id', v_ticket_id, 'person_id', v_owner,
                                    'gathering_id', v_gathering, 'checked_in_at', v_scanned_at,
                                    'operator_session_id', p_session_id
                                ),
                                jsonb_build_object(
                                    'source', 'rpc:sync_offline_scans', 'version', 1,
                                    'offline', true,
                                    'note', 'Vol 10 Ch11 seed — Memory OS realises to Memory entity at DRL-1'
                                ),
                                NULL
                            );
                        ELSE
                            -- partial: accrue, token stays live for the trickle-in
                            UPDATE public.ticket
                               SET admits_count = v_new_admits,
                                   version      = version + 1
                             WHERE id = v_ticket_id;
                            v_details := COALESCE(v_details, '{}'::jsonb) || jsonb_build_object(
                                'party', true, 'admits_count', v_new_admits,
                                'seats_per_unit', v_seats);
                            INSERT INTO public.domain_events (
                                aggregate_type, aggregate_id, event_type, event_version,
                                payload, metadata, recorded_by
                            ) VALUES (
                                'Ticket', v_ticket_id, 'TicketPartiallyAdmitted', 1,
                                jsonb_build_object(
                                    'ticket_id', v_ticket_id, 'ticket_ref', v_ref,
                                    'gathering_id', v_gathering, 'person_id', v_owner,
                                    'admitted_n', v_adm_n, 'admits_count', v_new_admits,
                                    'seats_per_unit', v_seats,
                                    'checked_in_at', v_scanned_at,
                                    'operator_session_id', p_session_id
                                ),
                                jsonb_build_object('source', 'rpc:sync_offline_scans',
                                                   'version', 1, 'offline', true,
                                                   'synced_at', v_now),
                                NULL
                            );
                        END IF;

                        IF v_new_admits >= v_seats THEN
                            v_admitted := v_admitted + 1;   -- ticket-count semantics unchanged
                            IF v_capacity IS NOT NULL AND v_admitted > v_capacity THEN
                                v_details := COALESCE(v_details, '{}'::jsonb) || jsonb_build_object(
                                    'capacity_overrun', true,
                                    'capacity_snapshot', v_capacity,
                                    'admitted_count', v_admitted);
                            END IF;
                        END IF;

                    ELSIF v_status = 'CHECKED_IN' THEN
                        v_result := 'ALREADY_IN';
                    ELSE
                        v_result  := 'INVALID_STATE';
                        v_details := jsonb_build_object('ticket_status', v_status);
                    END IF;
                ELSE
                    -- Token not live: redeemed (fp match) or never existed. Same
                    -- kind scope applies (S061) so an out-of-scope redeemed ticket
                    -- stays TOKEN_NOT_FOUND rather than leaking ALREADY_IN/DUPLICATE.
                    SELECT t.id INTO v_ticket_id
                      FROM public.ticket t
                     WHERE t.redeemed_token_fp = v_fp
                       AND t.gathering_id = v_gathering
                       AND (v_session_kinds IS NULL OR t.ticket_type = ANY(v_session_kinds))
                     LIMIT 1;

                    IF FOUND THEN
                        -- Redeemed. Our own prior offline confirm => DUPLICATE;
                        -- an online/other-session check-in => ALREADY_IN.
                        -- S013 fix 4: match on the fp (casing-normalised) so a
                        -- casing-variant re-scan resolves to DUPLICATE, not ALREADY_IN.
                        IF EXISTS (
                            SELECT 1 FROM public.offline_scan_log l
                             WHERE l.qr_token_fp = v_fp AND l.server_result = 'CONFIRMED'
                        ) THEN
                            v_result := 'DUPLICATE';
                        ELSE
                            v_result := 'ALREADY_IN';
                        END IF;
                    ELSE
                        v_result  := 'TOKEN_NOT_FOUND';
                        v_details := jsonb_build_object('reason', 'no_matching_ticket');
                    END IF;
                END IF;
            END IF;
        END IF;

        -- RS090-SEC2: manifest_expired released its claim above (v_release_
        -- claim) because that verdict is TRANSIENT — an organiser refreshing
        -- the manifest must let a corrected retry of the SAME (device,seq)
        -- succeed, not read back a permanent DUPLICATE. Mirrors MED-1: null
        -- device/seq and DELETE the claimed row so the unique-index slot is
        -- free again, then fall through to the common tail's legacy (no
        -- device/seq) INSERT below — THIS attempt is still recorded as an
        -- audit row, just untracked for idempotency, exactly like a client
        -- that never sent journal identity at all.
        IF v_claim_id IS NOT NULL AND v_release_claim THEN
            DELETE FROM public.offline_scan_log WHERE id = v_claim_id;
            v_claim_id := NULL;
            v_device   := NULL;
            v_seq      := NULL;
        END IF;

        -- Common tail: finalize the journal row. A claimed row (device+seq
        -- present, RS090 I4) gets UPDATEd with the resolved outcome; a
        -- legacy element (no device/seq, RS090 I4d) gets the original tail
        -- INSERT, unchanged shape. S013 fix 4: store the fp, never the raw
        -- token (§4a). scanned_at is the clamped value for a real scan.
        IF v_claim_id IS NOT NULL THEN
            UPDATE public.offline_scan_log
               SET qr_token_fp      = v_fp,
                   scanned_at       = v_scanned_at,
                   local_result     = v_local,
                   synced_at        = v_now,
                   server_result    = v_result,
                   conflict_details = v_details
             WHERE id = v_claim_id;
        ELSE
            INSERT INTO public.offline_scan_log (
                scanner_session_id, gathering_id, qr_token_fp, scanned_at,
                local_result, synced_at, server_result, conflict_details,
                device_id, journal_seq, event_kind, admitted_n, sig, device_key_id
            ) VALUES (
                p_session_id, v_gathering, v_fp, v_scanned_at,
                v_local, v_now, v_result, v_details,
                v_device, v_seq,
                CASE WHEN v_parse_ok THEN v_kind ELSE 'scan' END,
                v_adm_n, v_sig, v_dkey
            );
        END IF;

        qr_token := COALESCE(v_token, v_scan_hash);
        result   := v_result;
        details  := v_details;
        RETURN NEXT;
    END LOOP;

    -- Persist the reconciled admitted count for organiser dashboard visibility.
    UPDATE public.scanner_manifest
       SET admitted_count = v_admitted
     WHERE scanner_session_id = p_session_id;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.sync_offline_scans(UUID, TEXT, JSONB) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.sync_offline_scans(UUID, TEXT, JSONB) TO anon, authenticated;
