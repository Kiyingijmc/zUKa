-- Migration: scanner_manifest_v2
-- Contract: ADR-023 Addendum A3 (index-aligned admit_keys/seats + kdf params
-- + session_expires_at). Offline manifest hashing contract: see ADR-023
-- (frozen) + Addendum A. Spec: 2026-07-27 offline robustness §4/§5.
-- Forward-only.

ALTER TABLE public.scanner_manifest
    ADD COLUMN admit_keys         TEXT[] NOT NULL DEFAULT '{}',
    ADD COLUMN seats              INT[]  NOT NULL DEFAULT '{}',
    ADD COLUMN kdf_salt           TEXT,
    ADD COLUMN kdf_iterations     INT,
    ADD COLUMN session_expires_at TIMESTAMPTZ;

COMMENT ON COLUMN public.scanner_manifest.admit_keys IS
    'Addendum A3: ZUKA-KDF-1 admit-code keys, index-aligned with ticket_hashes '
    '('''' when a ticket has no code). Offline manual-entry authority.';
COMMENT ON COLUMN public.scanner_manifest.seats IS
    'Addendum A3: ticket.seats_per_unit snapshot, index-aligned with '
    'ticket_hashes — offline party admission.';
COMMENT ON COLUMN public.scanner_manifest.session_expires_at IS
    'Snapshot of scanner_session.expires_at at generation. Client hard-stop = '
    'LEAST(valid_until, session_expires_at) (spec §3, stolen-phone bound).';

-- ---------------------------------------------------------------------------
-- generate_scanner_manifest — same signature, CREATE OR REPLACE. LIVE body
-- from 20260719160000_scanner_authorized_kinds.sql:588-737 (confirmed via
-- \sf against this DB before editing), with EXACTLY these additions: fetch +
-- carry the gathering's KDF params and the session's expiry, and append the
-- per-ticket admit_key/seats_per_unit into two new index-aligned arrays in
-- the same loop iteration as ticket_hashes. S061 kind-scope predicate and
-- everything else is byte-identical.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.generate_scanner_manifest(
    p_gathering_id       UUID,
    p_scanner_session_id UUID,
    p_expected_n         INT     DEFAULT 1000,
    p_false_positive     NUMERIC DEFAULT 0.001,
    p_valid_hours        INT     DEFAULT 24
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_caller_uid  UUID;
    v_person_id   UUID;
    v_organiser   UUID;
    v_capacity    INT;
    v_session_g   UUID;
    v_session_kinds TEXT[];
    v_n           INT := p_expected_n;
    v_m           INT;
    v_k           INT;
    v_nbytes      INT;
    v_filter      BYTEA;
    v_hashes      TEXT[] := '{}';
    v_admit_keys  TEXT[] := '{}';
    v_seats       INT[]  := '{}';
    v_kdf_salt    TEXT;
    v_kdf_iter    INT;
    v_sess_exp    TIMESTAMPTZ;
    v_actual_n    INT := 0;
    v_admitted    INT;
    v_manifest_id UUID;
    v_tok         TEXT;
    v_i           INT;
    v_pos         BIGINT;
    v_byte        INT;
    v_d           BYTEA;
    r             RECORD;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to generate a scanner manifest'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id FROM public.person WHERE auth_user_id = v_caller_uid;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT organiser_id, max_capacity, encode(admit_salt, 'hex'), admit_kdf_iterations
      INTO v_organiser, v_capacity, v_kdf_salt, v_kdf_iter
      FROM public.gathering WHERE id = p_gathering_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_organiser <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering % — cannot generate manifest',
            v_person_id, p_gathering_id USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- S061: pull the session's kind scope alongside its gathering. NULL = unscoped.
    SELECT gathering_id, authorized_kinds, expires_at
      INTO v_session_g, v_session_kinds, v_sess_exp
      FROM public.scanner_session WHERE id = p_scanner_session_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Scanner session % not found', p_scanner_session_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_session_g <> p_gathering_id THEN
        RAISE EXCEPTION 'Scanner session % does not belong to gathering %',
            p_scanner_session_id, p_gathering_id USING ERRCODE = 'check_violation';
    END IF;

    IF v_n < 1 THEN v_n := 1; END IF;
    IF p_false_positive <= 0 OR p_false_positive >= 1 THEN
        RAISE EXCEPTION 'false_positive must be in (0,1), got %', p_false_positive
            USING ERRCODE = 'check_violation';
    END IF;

    -- Bloom parameters (ADR-023 §3)
    v_m := CEIL(-v_n * LN(p_false_positive) / (LN(2) ^ 2));
    IF v_m < 1 THEN v_m := 1; END IF;
    v_k := GREATEST(1, ROUND((v_m::numeric / v_n) * LN(2)));
    v_nbytes := CEIL(v_m / 8.0);
    v_filter := decode(repeat('00', v_nbytes), 'hex');

    -- Build filter + exact authority set from ISSUED tokens (post-rotation),
    -- narrowed to the session's authorized_kinds (S061 — NULL = all kinds).
    FOR r IN
        SELECT t.qr_token::text AS tok,
               COALESCE(t.admit_key, '') AS akey,
               t.seats_per_unit AS seats
          FROM public.ticket t
         WHERE t.gathering_id = p_gathering_id
           AND t.status = 'ISSUED'
           AND t.qr_token IS NOT NULL
           AND (v_session_kinds IS NULL OR t.ticket_type = ANY(v_session_kinds))
    LOOP
        v_tok := r.tok;
        v_hashes     := array_append(v_hashes, encode(digest(v_tok, 'sha256'), 'hex'));
        v_admit_keys := array_append(v_admit_keys, r.akey);
        v_seats      := array_append(v_seats, r.seats);
        -- (Bloom inner loop unchanged)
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

    SELECT count(*) INTO v_admitted
      FROM public.ticket
     WHERE gathering_id = p_gathering_id AND status = 'CHECKED_IN';

    INSERT INTO public.scanner_manifest (
        gathering_id, scanner_session_id, bloom_filter, bloom_n, bloom_p,
        bloom_m, bloom_k, actual_n, ticket_hashes, admit_keys, seats,
        kdf_salt, kdf_iterations, session_expires_at, capacity_snapshot,
        admitted_count, generated_at, valid_until
    )
    VALUES (
        p_gathering_id, p_scanner_session_id, v_filter, v_n, p_false_positive,
        v_m, v_k, v_actual_n, v_hashes, v_admit_keys, v_seats,
        v_kdf_salt, v_kdf_iter, v_sess_exp, v_capacity,
        v_admitted, now(), now() + make_interval(hours => p_valid_hours)
    )
    ON CONFLICT (gathering_id, scanner_session_id) DO UPDATE
        SET bloom_filter       = EXCLUDED.bloom_filter,
            bloom_n            = EXCLUDED.bloom_n,
            bloom_p            = EXCLUDED.bloom_p,
            bloom_m            = EXCLUDED.bloom_m,
            bloom_k            = EXCLUDED.bloom_k,
            actual_n           = EXCLUDED.actual_n,
            ticket_hashes      = EXCLUDED.ticket_hashes,
            admit_keys         = EXCLUDED.admit_keys,
            seats              = EXCLUDED.seats,
            kdf_salt           = EXCLUDED.kdf_salt,
            kdf_iterations     = EXCLUDED.kdf_iterations,
            session_expires_at = EXCLUDED.session_expires_at,
            capacity_snapshot  = EXCLUDED.capacity_snapshot,
            admitted_count     = EXCLUDED.admitted_count,
            generated_at       = EXCLUDED.generated_at,
            valid_until        = EXCLUDED.valid_until
    RETURNING id INTO v_manifest_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Gathering', p_gathering_id, 'ScannerManifestGenerated', 1,
        jsonb_build_object(
            'manifest_id', v_manifest_id, 'scanner_session_id', p_scanner_session_id,
            'actual_n', v_actual_n, 'bloom_m', v_m, 'bloom_k', v_k,
            'capacity_snapshot', v_capacity
        ),
        jsonb_build_object('source', 'rpc:generate_scanner_manifest', 'version', 1),
        v_person_id
    );

    RETURN v_manifest_id;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.generate_scanner_manifest(UUID, UUID, INT, NUMERIC, INT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.generate_scanner_manifest(UUID, UUID, INT, NUMERIC, INT) TO authenticated;

-- ---------------------------------------------------------------------------
-- download_scanner_manifest — RETURNS TABLE shape changes (5 new columns), so
-- CREATE OR REPLACE is impossible: DROP + recreate. Body is the LIVE
-- 20260704100002 pin-hardening version (session-keyed _pin_throttle_assert +
-- deny-by-return), confirmed via \sf before editing, byte-identical except
-- the final RETURN QUERY gaining the new columns.
-- ---------------------------------------------------------------------------

DROP FUNCTION public.download_scanner_manifest(UUID, TEXT);

CREATE FUNCTION public.download_scanner_manifest(
    p_session_id   UUID,
    p_operator_pin TEXT
)
RETURNS TABLE (
    manifest_id        UUID,
    gathering_id        UUID,
    bloom_filter        BYTEA,
    bloom_m             INT,
    bloom_k             INT,
    ticket_hashes       TEXT[],
    admit_keys          TEXT[],
    seats               INT[],
    kdf_salt            TEXT,
    kdf_iterations      INT,
    capacity_snapshot   INT,
    admitted_count      INT,
    generated_at        TIMESTAMPTZ,
    valid_until         TIMESTAMPTZ,
    session_expires_at  TIMESTAMPTZ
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
           m.ticket_hashes, m.admit_keys, m.seats, m.kdf_salt, m.kdf_iterations,
           m.capacity_snapshot, m.admitted_count,
           m.generated_at, m.valid_until, m.session_expires_at
      FROM public.scanner_manifest m
     WHERE m.scanner_session_id = p_session_id;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.download_scanner_manifest(UUID, TEXT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.download_scanner_manifest(UUID, TEXT) TO anon, authenticated;
