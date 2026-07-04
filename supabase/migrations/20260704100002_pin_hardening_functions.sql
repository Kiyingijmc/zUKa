-- =====================================================================
-- S013 · Fixes 1 + 2 (+ bcrypt hardening) — apply the shared PIN throttle to all
--        three PIN-gated RPCs, clamp offline scanned_at, and raise the PIN
--        bcrypt cost. Forward-only CREATE OR REPLACE (bodies reproduced in full;
--        only the marked lines change vs S012).
-- =====================================================================
-- Authority: Vol 14 Ch 4/6/8 · ADR-023 (frozen fp — UNCHANGED here) · ADR-014
--            (throttle auto-clears, not revocation) · ADR-015 (append-only) ·
--            ADR-021 (check-in path NO-CACHE — unchanged). Throttle primitive:
--            20260704100000_pin_throttle_primitive.sql.
-- Offline manifest hashing contract: see ADR-023 (frozen).
--
-- THE WRONG-PIN CONTRACT (all three RPCs, founder-confirmed S013 plan-gate):
--   correct PIN  -> normal result rows, and is NEVER gated by the throttle
--                  (PIN-first; see below)
--   wrong PIN    -> EMPTY result (denied) + a recorded failure attempt (commits;
--                  it MUST NOT raise, or the append rolls back — trap #3)
--   locked out   -> the (N+1)th WRONG attempt RAISEs ZK423 (distinct SQLSTATE,
--                  auto-clears — ADR-014)
--   Non-PIN errors (bad token, ticket state, expiry, malformed input) keep
--   raising their existing SQLSTATEs — only the PIN-mismatch path changed.
--   Real-key-only: a failure is recorded ONLY against a protected resource that
--   actually exists (a real active session / a gathering resolved from a live
--   token). Random-session-id spray gets an empty result and writes nothing.
--
-- ORDERING IS PER-RPC (S013-F0 — the throttle's placement is load-bearing):
--   A PIN throttle bounds brute-force ONLY by refusing to EVALUATE a guess while
--   locked. So "assert-before-crypt" (a locked session refuses every guess,
--   including the winning one) is the real guard; "crypt-first" (a correct PIN
--   bypasses the lock) makes the throttle cosmetic — the winning guess always
--   evaluates, so time-to-crack is unchanged. You cannot have both a real
--   brute-force bound AND "a correct PIN always works": they are one knob.
--
--   * download_scanner_manifest + sync_offline_scans -> ASSERT-BEFORE-CRYPT.
--     These return the ticket_hashes[] authority set / accept scan injection, so
--     bounding brute-force IS the objective (R006-F1/R012-F2). Keyed on
--     session_id — a 122-bit secret never exposed to anon (real-key-only returns
--     empty for unknown sessions) — so an anon caller cannot lock a session it
--     does not already possess: the DoS surface does not exist here. Locked =>
--     every guess, correct or wrong, gets ZK423 for the window.
--   * check_in_ticket -> CRYPT-FIRST (correct PIN never gated). Its key is the
--     PUBLIC gathering_id (shared across a venue's gates), so assert-before-crypt
--     would let one live ticket + N wrong PINs lock out every gate — a real
--     denial-of-entry into a Crown Jewel (zuka-security HIGH). The brute-force
--     prize here is low (a correct guess only checks in one already-held token,
--     and a live 122-bit token is needed to even reach the PIN), so trading the
--     brute-force bound for availability is right ON THIS endpoint only.
--
-- Thresholds (S013 plan-gate): download/sync = 5 / 10 min (isolated per session,
--   tight is free); check_in = 10 / 10 min (keyed on gathering_id, shared across
--   a venue's gates + already gated by needing a live 122-bit token to reach the
--   PIN, so loose protects multi-gate availability — Africa-first mistype guard).
-- =====================================================================

-- ---------------------------------------------------------------------
-- create_scanner_session — raise the operator-PIN bcrypt cost to 10.
--   Complements the online throttle: if a pin_hash ever leaks, cost-6 (64
--   rounds) is offline-crackable in seconds for a 6-digit PIN. gen_salt('bf',10)
--   makes each guess ~16x dearer. Applies to sessions created from here forward
--   (existing hashes keep verifying — bcrypt cost is embedded in the hash).
--   Body identical to 20260630170000_scanner_session.sql except the gen_salt arg.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_scanner_session(
    p_gathering_id  UUID,
    p_pin           TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    v_caller_uid          UUID;
    v_person_id           UUID;
    v_gathering_organiser UUID;
    v_session_id          UUID;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a scanner session'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_pin IS NULL OR p_pin !~ '^[0-9]{6}$' THEN
        RAISE EXCEPTION 'Operator PIN must be exactly 6 digits (0–9)'
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT organiser_id INTO v_gathering_organiser
      FROM public.gathering
     WHERE id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_gathering_organiser <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering % — cannot create scanner session',
            v_person_id, p_gathering_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    INSERT INTO public.scanner_session (
        gathering_id,
        operator_person_id,
        pin_hash,
        is_active
    )
    VALUES (
        p_gathering_id,
        v_person_id,
        crypt(p_pin, gen_salt('bf', 10)),   -- S013: cost 6 -> 10
        true
    )
    RETURNING id INTO v_session_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'ScannerSession',
        v_session_id,
        'ScannerSessionCreated',
        1,
        jsonb_build_object(
            'session_id',         v_session_id,
            'gathering_id',       p_gathering_id,
            'operator_person_id', v_person_id,
            'is_active',          true
        ),
        jsonb_build_object('source', 'rpc:create_scanner_session', 'version', 1),
        v_person_id
    );

    RETURN v_session_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.create_scanner_session(UUID, TEXT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_scanner_session(UUID, TEXT) TO authenticated;

-- ---------------------------------------------------------------------
-- check_in_ticket — add the PIN throttle (key = gathering_id, 10 / 10 min).
--   Body identical to 20260703100000_qr_token_rotation.sql except: the throttle
--   assert before the PIN lookup, and the wrong-PIN path now records a failure
--   and returns EMPTY instead of raising insufficient_privilege.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.check_in_ticket(
    p_qr_token UUID,
    p_operator_pin TEXT
)
RETURNS TABLE(ticket_id UUID, person_id UUID, gathering_id UUID, checked_in_at TIMESTAMPTZ)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_ticket_id    UUID;
    v_ticket_ref   TEXT;
    v_gathering_id UUID;
    v_owner_id     UUID;
    v_status       TEXT;
    v_expires_at   TIMESTAMPTZ;
    v_session_id   UUID;
    v_now          TIMESTAMPTZ := now();
BEGIN
    SELECT t.id, t.ticket_ref, t.gathering_id, t.owner_id, t.status, t.expires_at
      INTO v_ticket_id, v_ticket_ref, v_gathering_id, v_owner_id, v_status, v_expires_at
      FROM public.ticket t
     WHERE t.qr_token = p_qr_token
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No ticket found for the provided QR token'
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_status = 'CHECKED_IN' THEN
        RAISE EXCEPTION 'Ticket % has already been checked in', v_ticket_id
            USING ERRCODE = '23505';
    END IF;

    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION 'Ticket % cannot be checked in from status % (must be ISSUED)',
            v_ticket_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_expires_at IS NOT NULL AND v_expires_at < v_now THEN
        RAISE EXCEPTION 'QR token for ticket % expired at %', v_ticket_id, v_expires_at
            USING ERRCODE = 'check_violation';
    END IF;

    -- S013 fix 1: verify the PIN FIRST. A CORRECT PIN is NEVER gated by the
    -- throttle, so a wrong-PIN burst can never lock out a legitimate operator —
    -- closing the denial-of-entry the zuka-security gate flagged (HIGH): the key
    -- here is gathering_id, shared across a venue's gates, so throttling BEFORE
    -- the PIN check would let one live ticket + 10 wrong PINs block the whole
    -- gate. The throttle now applies ONLY to the wrong-PIN path; correct-PIN
    -- entry never touches the advisory lock either (dissolves the hot-key smell).
    SELECT s.id INTO v_session_id
      FROM public.scanner_session s
     WHERE s.gathering_id = v_gathering_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > v_now)
       AND crypt(p_operator_pin, s.pin_hash) = s.pin_hash
     LIMIT 1;

    IF NOT FOUND THEN
        -- Wrong PIN. Throttle the WRONG-guess rate only: assert first (RAISE
        -- ZK423 once >= N wrong in the window; this also self-caps row growth),
        -- else record the failure and DENY by empty result. The record path must
        -- NOT raise or the row rolls back (trap #3) and the counter never
        -- accumulates.
        PERFORM public._pin_throttle_assert(v_gathering_id, 10, interval '10 minutes');
        PERFORM public._pin_throttle_note_failure(v_gathering_id);
        RETURN;
    END IF;

    UPDATE public.ticket
       SET status            = 'CHECKED_IN',
           qr_token          = NULL,
           redeemed_token_fp = encode(digest(p_qr_token::text, 'sha256'), 'hex'),
           redeemed_at       = v_now,
           version           = version + 1
     WHERE id = v_ticket_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'TicketCheckedIn',
        1,
        jsonb_build_object(
            'ticket_id',           v_ticket_id,
            'ticket_ref',          v_ticket_ref,
            'gathering_id',        v_gathering_id,
            'person_id',           v_owner_id,
            'checked_in_at',       v_now,
            'operator_session_id', v_session_id
        ),
        jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
        NULL
    );

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'AttendanceSeedRecord',
        1,
        jsonb_build_object(
            'ticket_id',           v_ticket_id,
            'person_id',           v_owner_id,
            'gathering_id',        v_gathering_id,
            'checked_in_at',       v_now,
            'operator_session_id', v_session_id
        ),
        jsonb_build_object(
            'source',  'rpc:check_in_ticket',
            'version', 1,
            'note',    'Vol 10 Ch11 seed — Memory OS realises to Memory entity at DRL-1'
        ),
        NULL
    );

    RETURN QUERY SELECT v_ticket_id, v_owner_id, v_gathering_id, v_now;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.check_in_ticket(UUID, TEXT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.check_in_ticket(UUID, TEXT) TO anon, authenticated;

-- ---------------------------------------------------------------------
-- download_scanner_manifest — real-key existence check, then PIN throttle
--   (key = session_id, 5 / 10 min), then PIN verify. Wrong PIN -> empty.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.download_scanner_manifest(
    p_session_id   UUID,
    p_operator_pin TEXT
)
RETURNS TABLE (
    manifest_id       UUID,
    gathering_id      UUID,
    bloom_filter      BYTEA,
    bloom_m           INT,
    bloom_k           INT,
    ticket_hashes     TEXT[],
    capacity_snapshot INT,
    admitted_count    INT,
    generated_at      TIMESTAMPTZ,
    valid_until       TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_gathering UUID;
    v_pin_hash  TEXT;
BEGIN
    -- Real-key-only: resolve the session by id WITHOUT the PIN first. If no
    -- active session exists, DENY (empty) and write NO throttle row — random
    -- session-id spray must not flood the telemetry table.
    SELECT s.gathering_id, s.pin_hash
      INTO v_gathering, v_pin_hash
      FROM public.scanner_session s
     WHERE s.id = p_session_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > now());

    IF NOT FOUND THEN
        RETURN;   -- no such/active session -> empty, no telemetry
    END IF;

    -- ASSERT-BEFORE-CRYPT (S013-F0): check the lockout BEFORE evaluating the PIN,
    -- so a locked session refuses EVERY guess — including the winning one — for
    -- the window. This is what actually bounds brute-force of the ticket_hashes[]
    -- authority set (R006-F1/R012-F2). session_id is a 122-bit secret unreachable
    -- by anon (real-key-only above), so there is negligible DoS surface here —
    -- unlike check_in's public gathering_id key. ZK423 auto-clears (ADR-014).
    PERFORM public._pin_throttle_assert(p_session_id, 5, interval '10 minutes');

    -- Wrong PIN -> record failure (commits) + DENY by empty result (not raise,
    -- or the row rolls back — trap #3).
    IF crypt(p_operator_pin, v_pin_hash) <> v_pin_hash THEN
        PERFORM public._pin_throttle_note_failure(p_session_id);
        RETURN;
    END IF;

    RETURN QUERY
    SELECT m.id, m.gathering_id, m.bloom_filter, m.bloom_m, m.bloom_k,
           m.ticket_hashes, m.capacity_snapshot, m.admitted_count,
           m.generated_at, m.valid_until
      FROM public.scanner_manifest m
     WHERE m.scanner_session_id = p_session_id;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.download_scanner_manifest(UUID, TEXT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.download_scanner_manifest(UUID, TEXT) TO anon, authenticated;

-- ---------------------------------------------------------------------
-- sync_offline_scans — real-key existence + PIN throttle (5 / 10 min), clamp
--   scanned_at to [gathering.starts_at, now()] for the expiry decision + seed,
--   and store the fp (not the raw token) in offline_scan_log.
--
--   RETURN CONTRACT (document for the future Flutter client):
--     rows                -> per-scan reconciliation results (success)
--     EMPTY result        -> DENIED (wrong PIN, or no such/active session).
--                            Distinct from an empty p_scans batch only by intent;
--                            treat an empty return to a NON-empty batch as denial.
--     RAISE ZK423         -> locked out (too many failed PINs; retry shortly)
--     RAISE check_violation-> malformed p_scans (not a JSON array)
-- ---------------------------------------------------------------------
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
    v_starts_at  TIMESTAMPTZ;
    v_capacity   INT;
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
BEGIN
    -- Real-key-only PIN gate (mirrors download): resolve session sans PIN; deny
    -- empty + no telemetry if it does not exist / is inactive.
    SELECT s.gathering_id, s.pin_hash
      INTO v_gathering, v_pin_hash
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
    SELECT m.capacity_snapshot INTO v_capacity
      FROM public.scanner_manifest m WHERE m.scanner_session_id = p_session_id;
    SELECT count(*) INTO v_admitted
      FROM public.ticket WHERE gathering_id = v_gathering AND status = 'CHECKED_IN';

    FOR v_scan IN SELECT * FROM jsonb_array_elements(p_scans)
    LOOP
        v_token      := v_scan->>'qr_token';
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
        v_local      := COALESCE(v_scan->>'local_result', 'UNKNOWN');
        v_details    := NULL;
        v_ticket_id  := NULL;
        v_fp         := NULL;   -- reset per iteration (now persisted — trap: stale fp)

        IF v_token IS NULL OR v_token !~ c_uuid_re THEN
            v_result  := 'TOKEN_NOT_FOUND';
            v_details := jsonb_build_object('reason', 'malformed_token');
        ELSE
            v_uuid := v_token::uuid;
            -- fp from the canonical lowercase UUID text (ADR-023 §3), never the
            -- raw client string — an uppercase-cased token hashes identically to
            -- the lowercase form the server stored.
            v_fp   := encode(digest(v_uuid::text, 'sha256'), 'hex');

            -- Contextual-blind (Vol 14 Ch 6): bind the lookup to THIS session's
            -- gathering (N1 fix). A live token from a DIFFERENT gathering must
            -- not be resolved/admitted/burned here.
            SELECT t.id, t.status, t.owner_id, t.ticket_ref, t.expires_at
              INTO v_ticket_id, v_status, v_owner, v_ref, v_expires
              FROM public.ticket t
             WHERE t.qr_token = v_uuid
               AND t.gathering_id = v_gathering
               FOR UPDATE;

            IF FOUND THEN
                IF v_status = 'ISSUED' AND v_expires IS NOT NULL AND v_expires < v_scanned_at THEN
                    -- Expiry decision uses the CLAMPED scan time (R012-F1).
                    v_result  := 'INVALID_STATE';
                    v_details := jsonb_build_object(
                        'ticket_status', v_status, 'reason', 'expired', 'expires_at', v_expires);
                ELSIF v_status = 'ISSUED' THEN
                    -- CONFIRMED: admit. Overrun tolerated + surfaced.
                    UPDATE public.ticket
                       SET status            = 'CHECKED_IN',
                           qr_token          = NULL,
                           redeemed_token_fp = v_fp,
                           redeemed_at       = v_scanned_at,
                           version           = version + 1
                     WHERE id = v_ticket_id;

                    v_admitted := v_admitted + 1;
                    v_result   := 'CONFIRMED';

                    IF v_capacity IS NOT NULL AND v_admitted > v_capacity THEN
                        v_details := jsonb_build_object(
                            'capacity_overrun', true,
                            'capacity_snapshot', v_capacity,
                            'admitted_count', v_admitted
                        );
                    END IF;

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

                ELSIF v_status = 'CHECKED_IN' THEN
                    v_result := 'ALREADY_IN';
                ELSE
                    v_result  := 'INVALID_STATE';
                    v_details := jsonb_build_object('ticket_status', v_status);
                END IF;
            ELSE
                -- Token not live: redeemed (fp match) or never existed.
                SELECT t.id INTO v_ticket_id
                  FROM public.ticket t
                 WHERE t.redeemed_token_fp = v_fp
                   AND t.gathering_id = v_gathering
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

        -- S013 fix 4: store the fp, never the raw token (§4a). scanned_at is the
        -- clamped value.
        INSERT INTO public.offline_scan_log (
            scanner_session_id, gathering_id, qr_token_fp, scanned_at,
            local_result, synced_at, server_result, conflict_details
        ) VALUES (
            p_session_id, v_gathering, v_fp, v_scanned_at,
            v_local, v_now, v_result, v_details
        );

        qr_token := v_token;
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
