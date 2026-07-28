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
--      LEAST(
--        GREATEST(COALESCE(gathering.ends_at, now() + 24h) + 6h grace,
--                 now() + 12h floor),
--        now() + 30 days ceiling
--      )   -- see FOUNDER RATIFICATION and the CEILING note below.
-- Everything else — auth checks, PIN format, kind-scope validation, the
-- RS061-F2 PIN-uniqueness check, the domain event — is byte-identical.
--
-- FOUNDER RATIFICATION (2026-07-28, S090, ADR-023 Addendum A §B / decision
-- 7): the review round flagged that a bare `ends_at + 6h` makes a session
-- for an ALREADY-ENDED gathering born expired — killing post-hoc
-- reconciliation the morning after an event, and (separately) leaves a
-- mis-set `ends_at` able to expire a gate mid-night if it undershoots the
-- real event length. Fix: take the LATER of the event-derived bound and a
-- creation-time floor —
--   GREATEST(COALESCE(ends_at, now()+24h) + 6h, now() + 12h)
-- HIGH-3's actual requirement was "bounded at all" (a permanent session-id+
-- PIN burn key), not "as short as possible" — a 12h creation-time floor is
-- still a hard, finite bound, and it is what lets an organiser open a
-- reconciliation session the morning after a Kampala event that overran its
-- scheduled `ends_at`, or immediately after one that already ended. The
-- event-derived branch (`ends_at + 6h`) still wins whenever the gathering
-- legitimately runs long past the 12h floor (e.g. a multi-day festival
-- gathering) — GREATEST never SHORTENS the event-derived bound, it only
-- lifts a bound that would otherwise fall in the past or too-near-future.
--
-- CEILING (ratification review, 2026-07-28): GREATEST alone only raises a
-- FLOOR — it never caps the top end. An organiser who sets `ends_at` years
-- out (mis-set, or a hostile organiser account) still gets a session whose
-- expiry is `ends_at + 6h`, i.e. years long, which is exactly the
-- unbounded-burn-key posture HIGH-3 exists to kill: ADR-023 Addendum A4's
-- burn-authority trade-off (any manifest holder who also knows the session
-- id + PIN can burn or partially consume any listed ticket, no attendee
-- present, no raw QR ever scanned) is accepted ONLY under a bounded window
-- — see A4 mitigation (3) and ratified decision 2. Fix: wrap the existing
-- GREATEST floor expression in an outer LEAST against a 30-day ceiling —
--   expires_at = LEAST(
--       GREATEST(COALESCE(ends_at, now()+24h) + 6h, now() + 12h),
--       now() + interval '30 days'
--   )
-- The floor protects a real gate that overruns or reconciles late; the
-- ceiling protects against a mis-set or hostile `ends_at` turning a session
-- id + PIN into a permanent burn key. 30 days comfortably covers any
-- legitimate multi-day festival gathering while keeping the bound
-- meaningful. LEAST never affects the floor branch (12h or a short/medium
-- ends_at+6h are always far under 30 days) — it only clips the far tail.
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
        -- RS090-SEC HIGH-3(a), widened by the S090 founder ratification
        -- (decision 7): server-set, no client parameter. Bounds a session
        -- id+PIN to a finite window instead of forever — a leaked fp/
        -- admit_key is only useful until the LATER of (event end + 6h
        -- grace) and (creation + 12h floor), capped by a 30-day ceiling,
        -- never permanently.
        -- gathering.ends_at is NOT NULL in this schema; the 24h fallback
        -- inside the COALESCE is defense-in-depth only, never expected to
        -- fire. The inner GREATEST is what protects the legitimate case:
        -- without it, a gathering whose ends_at has ALREADY PASSED (or is
        -- due very soon) would mint a session that is born expired or
        -- expires mid-event, blocking legitimate post-hoc reconciliation
        -- the morning after — the 12h floor guarantees every session
        -- survives at least half a day from creation regardless of how
        -- ends_at is set. The outer LEAST protects against the opposite
        -- failure: GREATEST alone only raises a floor, it never caps the
        -- top end, so a mis-set or hostile `ends_at` years out would
        -- otherwise mint a years-long session — the exact unbounded-burn-
        -- key posture HIGH-3 exists to kill (ADR-023 Addendum A4's burn-
        -- authority trade-off is accepted only under a bounded window).
        -- 30 days comfortably covers any legitimate multi-day festival
        -- gathering while keeping the bound meaningful.
        LEAST(
            GREATEST(
                COALESCE(v_gathering_ends_at, v_now + interval '24 hours') + interval '6 hours',
                v_now + interval '12 hours'
            ),
            v_now + interval '30 days'
        )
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
