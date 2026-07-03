-- =====================================================================
-- S012 · Main scope (O1 + O2) — Offline manifest & sync RPCs
-- =====================================================================
-- Authority: Vol 14 Ch 8. Design + frozen hashing contract: ADR-023.
-- Offline manifest hashing contract: see ADR-023 (frozen).
--
--   generate_scanner_manifest()  organiser-only; builds Bloom pre-filter +
--                                exact ticket_hashes[] authority from ISSUED
--                                tokens; upserts scanner_manifest.
--   download_scanner_manifest()  PIN-validated; returns the manifest to cache.
--   sync_offline_scans()         PIN-validated; reconciles queued offline scans
--                                into the 5 sync_result outcomes; capacity
--                                overrun tolerated + surfaced (never blocked,
--                                never auto-revoked — ADR-014).
--
-- Grant posture (Supabase auto-EXECUTE-grant trap): REVOKE FROM PUBLIC first,
-- then GRANT explicitly. generate = authenticated organiser only. download +
-- sync = anon + authenticated (the scanner is PIN-authenticated, no account),
-- mirroring check_in_ticket.
-- =====================================================================

-- ---------------------------------------------------------------------
-- generate_scanner_manifest — organiser builds the manifest pre-event (online)
-- ---------------------------------------------------------------------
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
    v_n           INT := p_expected_n;
    v_m           INT;
    v_k           INT;
    v_nbytes      INT;
    v_filter      BYTEA;
    v_hashes      TEXT[] := '{}';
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

    SELECT organiser_id, max_capacity INTO v_organiser, v_capacity
      FROM public.gathering WHERE id = p_gathering_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_organiser <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering % — cannot generate manifest',
            v_person_id, p_gathering_id USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT gathering_id INTO v_session_g FROM public.scanner_session WHERE id = p_scanner_session_id;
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

    -- Build filter + exact authority set from ISSUED tokens (post-rotation).
    FOR r IN
        SELECT t.qr_token::text AS tok
          FROM public.ticket t
         WHERE t.gathering_id = p_gathering_id
           AND t.status = 'ISSUED'
           AND t.qr_token IS NOT NULL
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

    SELECT count(*) INTO v_admitted
      FROM public.ticket
     WHERE gathering_id = p_gathering_id AND status = 'CHECKED_IN';

    INSERT INTO public.scanner_manifest (
        gathering_id, scanner_session_id, bloom_filter, bloom_n, bloom_p,
        bloom_m, bloom_k, actual_n, ticket_hashes, capacity_snapshot,
        admitted_count, generated_at, valid_until
    )
    VALUES (
        p_gathering_id, p_scanner_session_id, v_filter, v_n, p_false_positive,
        v_m, v_k, v_actual_n, v_hashes, v_capacity,
        v_admitted, now(), now() + make_interval(hours => p_valid_hours)
    )
    ON CONFLICT (gathering_id, scanner_session_id) DO UPDATE
        SET bloom_filter      = EXCLUDED.bloom_filter,
            bloom_n           = EXCLUDED.bloom_n,
            bloom_p           = EXCLUDED.bloom_p,
            bloom_m           = EXCLUDED.bloom_m,
            bloom_k           = EXCLUDED.bloom_k,
            actual_n          = EXCLUDED.actual_n,
            ticket_hashes     = EXCLUDED.ticket_hashes,
            capacity_snapshot = EXCLUDED.capacity_snapshot,
            admitted_count    = EXCLUDED.admitted_count,
            generated_at      = EXCLUDED.generated_at,
            valid_until       = EXCLUDED.valid_until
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

-- ---------------------------------------------------------------------
-- download_scanner_manifest — PIN-validated scanner fetch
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
BEGIN
    -- Contextual-blind: the manifest is a compact index of every valid ticket,
    -- so a caller must prove the session PIN before reading it.
    SELECT s.gathering_id INTO v_gathering
      FROM public.scanner_session s
     WHERE s.id = p_session_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > now())
       AND crypt(p_operator_pin, s.pin_hash) = s.pin_hash;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Invalid operator PIN or inactive scanner session'
            USING ERRCODE = 'insufficient_privilege';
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
-- sync_offline_scans — reconcile queued offline scans on reconnect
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
    -- PIN-validate (contextual-blind)
    SELECT s.gathering_id INTO v_gathering
      FROM public.scanner_session s
     WHERE s.id = p_session_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > v_now)
       AND crypt(p_operator_pin, s.pin_hash) = s.pin_hash;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Invalid operator PIN or inactive scanner session'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_scans IS NULL OR jsonb_typeof(p_scans) <> 'array' THEN
        RAISE EXCEPTION 'p_scans must be a JSON array of scans' USING ERRCODE = 'check_violation';
    END IF;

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
        -- batch (which would lose every admission in it) — degrade to v_now,
        -- mirroring the graceful degradation the token path already has.
        BEGIN
            v_scanned_at := COALESCE((v_scan->>'scanned_at')::timestamptz, v_now);
        EXCEPTION WHEN data_exception THEN
            v_scanned_at := v_now;
        END;
        v_local      := COALESCE(v_scan->>'local_result', 'UNKNOWN');
        v_details    := NULL;
        v_ticket_id  := NULL;

        IF v_token IS NULL OR v_token !~ c_uuid_re THEN
            v_result  := 'TOKEN_NOT_FOUND';
            v_details := jsonb_build_object('reason', 'malformed_token');
        ELSE
            v_uuid := v_token::uuid;
            -- fp from the canonical lowercase UUID text (ADR-023 §3), never the
            -- raw client string — an uppercase-cased token must hash identically
            -- to the lowercase form the server stored.
            v_fp   := encode(digest(v_uuid::text, 'sha256'), 'hex');

            -- Contextual-blind (Vol 14 Ch 6): bind the lookup to THIS session's
            -- gathering. A live token belonging to a DIFFERENT gathering must not
            -- be resolved/admitted/burned here (else a foreign ticket is checked
            -- in and attendance mis-attributed).
            SELECT t.id, t.status, t.owner_id, t.ticket_ref, t.expires_at
              INTO v_ticket_id, v_status, v_owner, v_ref, v_expires
              FROM public.ticket t
             WHERE t.qr_token = v_uuid
               AND t.gathering_id = v_gathering
               FOR UPDATE;

            IF FOUND THEN
                IF v_status = 'ISSUED' AND v_expires IS NOT NULL AND v_expires < v_scanned_at THEN
                    -- Parity with online check_in_ticket: an expired token is not
                    -- admissible, even offline (expired at the offline scan time).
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
                    -- Live token still present but already checked in (defensive;
                    -- normal check-in nulls the token so this is rare).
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
                    IF EXISTS (
                        SELECT 1 FROM public.offline_scan_log l
                         WHERE l.qr_token = v_token AND l.server_result = 'CONFIRMED'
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

        INSERT INTO public.offline_scan_log (
            scanner_session_id, gathering_id, qr_token, scanned_at,
            local_result, synced_at, server_result, conflict_details
        ) VALUES (
            p_session_id, v_gathering, COALESCE(v_token, ''), v_scanned_at,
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
