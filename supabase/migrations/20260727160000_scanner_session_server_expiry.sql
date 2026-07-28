-- Migration: scanner_session_server_expiry
-- Security gate finding HIGH-3(a) (RS090-SEC, 2026-07-28): create_scanner_
-- session NEVER set scanner_session.expires_at (it stayed NULL unless an
-- organiser manually UPDATEd the row, which no client path does) — so the
-- Addendum A3/A4 expiry mitigation (ADR-023 Addendum A4 mitigation (3): "both
-- the admit codes and the manifest die with the session — expiry
-- (session_expires_at) ... bound the window in which a leaked fp is useful")
-- was vacuous. A session id + PIN was a PERMANENT burn key, blocking A4
-- ratification.
--
-- Fix: create_scanner_session now server-sets expires_at itself — NO new
-- client parameter, signature stays (uuid, text, text[]) so every existing
-- caller/test/client is unaffected. Derived verbatim from the LIVE S061 body
-- (20260719160000_scanner_authorized_kinds.sql, confirmed via \sf against
-- this DB before editing); the ONLY changes are:
--   1. the existing `SELECT organiser_id ... FOR UPDATE` (already locks/
--      validates the gathering row) is extended to also read ends_at;
--   2. the INSERT gains an expires_at value:
--      COALESCE(gathering.ends_at, now() + 24h) + 6h grace.
-- Everything else — auth checks, PIN format, kind-scope validation, the
-- RS061-F2 PIN-uniqueness check, the domain event — is byte-identical.
--
-- Grants re-asserted per project convention even though CREATE OR REPLACE
-- with an unchanged signature normally preserves ACLs.
-- Forward-only.

CREATE OR REPLACE FUNCTION public.create_scanner_session(
    p_gathering_id      UUID,
    p_pin                TEXT,
    p_authorized_kinds   TEXT[] DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_caller_uid          UUID;
    v_person_id           UUID;
    v_gathering_organiser UUID;
    v_gathering_ends_at   TIMESTAMPTZ;
    v_session_id          UUID;
    v_now                 TIMESTAMPTZ := now();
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

    -- Kind scope (CONCEPT_Scanner_Pro §11). NULL = unscoped/all kinds. A provided
    -- array must be NON-EMPTY — checked here for a message that tells the caller
    -- what to pass instead. MEMBERSHIP (unknown kinds, NULL elements) is left to
    -- the scanner_session_authorized_kinds_valid CHECK on the INSERT below, which
    -- raises the same check_violation SQLSTATE — see RS061-F4 in the header: the
    -- value list is deliberately NOT duplicated into this function.
    IF p_authorized_kinds IS NOT NULL AND cardinality(p_authorized_kinds) = 0 THEN
        RAISE EXCEPTION 'authorized_kinds, when provided, must be non-empty (pass NULL for an unscoped session)'
            USING ERRCODE = 'check_violation';
    END IF;

    -- RS090-SEC HIGH-3(a): also read ends_at in this SAME locking SELECT —
    -- it already validates the gathering exists/is organiser-owned, so the
    -- expiry input is fetched at no extra query cost.
    SELECT organiser_id, ends_at INTO v_gathering_organiser, v_gathering_ends_at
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

    -- RS061-F2: PIN uniqueness within a gathering's ACTIVE sessions. check_in_ticket
    -- resolves whichever active session matches the PIN; now that sessions carry
    -- DIFFERENT authority, a reused PIN would let an unscoped session answer for a
    -- scoped one and silently void the kind boundary. Enforced here because no
    -- constraint can express it (bcrypt salts defeat UNIQUE(gathering_id, pin_hash)).
    -- Runs under the gathering row's FOR UPDATE above, so two concurrent creates on
    -- the same gathering serialise and cannot both pass this check. Organiser path
    -- only: a handful of bcrypt comparisons here is latency the 60-second Go Live
    -- proof never sees.
    IF EXISTS (
        SELECT 1
          FROM public.scanner_session s
         WHERE s.gathering_id = p_gathering_id
           AND s.is_active = true
           AND (s.expires_at IS NULL OR s.expires_at > v_now)
           AND crypt(p_pin, s.pin_hash) = s.pin_hash
    ) THEN
        RAISE EXCEPTION 'PIN already in use by an active scanner session for this gathering — choose a different PIN'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.scanner_session (
        gathering_id,
        operator_person_id,
        pin_hash,
        is_active,
        authorized_kinds,
        expires_at
    )
    VALUES (
        p_gathering_id,
        v_person_id,
        crypt(p_pin, gen_salt('bf', 10)),   -- S013: cost 6 -> 10
        true,
        p_authorized_kinds,
        -- RS090-SEC HIGH-3(a): server-set, no client parameter. Bounds a
        -- session id+PIN to a finite window instead of forever — a leaked
        -- fp/admit_key is only useful until the event's end + a 6h grace
        -- (late reconciliation, staff clock skew), never permanently.
        -- gathering.ends_at is NOT NULL in this schema; the 24h fallback is
        -- defense-in-depth only, never expected to fire.
        COALESCE(v_gathering_ends_at, v_now + interval '24 hours') + interval '6 hours'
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
        2,    -- RS061-F5: payload shape changed (gained authorized_kinds)
        jsonb_build_object(
            'session_id',         v_session_id,
            'gathering_id',       p_gathering_id,
            'operator_person_id', v_person_id,
            'is_active',          true,
            'authorized_kinds',   p_authorized_kinds
        ),
        jsonb_build_object('source', 'rpc:create_scanner_session', 'version', 1),
        v_person_id
    );

    RETURN v_session_id;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.create_scanner_session(uuid, text, text[]) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_scanner_session(uuid, text, text[]) TO authenticated;
