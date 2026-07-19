-- Migration: scanner_authorized_kinds
-- Session: S061 (scanner-authorized-kinds)
-- Parent: none
--
-- Capability: default-deny KIND scope for a scanner session. Today any active
--             gathering PIN redeems any ticket_type (standard/vip/staff/vendor
--             alike) — the "a food-vendor scanner can't inspect a VIP pass"
--             claim in CONCEPT_Scanner_Pro §11 is currently vacuous. This closes
--             the enforcement boundary so a scanner session's authority is scoped
--             SERVER-SIDE, unblocking §4 delegation and future gate/zone work.
--
-- Authority:  CONCEPT_Scanner_Pro_Capability_Model.md §11 (proposal, pre-ADR).
--             Vol 14 Ch6/Ch8 (Scanner Session Binding — contextual-blind scanner).
--             ADR-015 (append-only Event Store — ScannerSessionCreated payload
--             gains authorized_kinds).
--             ADR-014 (revocation is human — this scopes at CREATE time; it adds
--             no auto-block/auto-revoke precedent).
--
-- Design of the enforcement (ONE-BIT RULE — Vol 14 Ch6):
--   authorized_kinds text[] on scanner_session.
--     NULL              = UNSCOPED — admits every ticket_type (MVP main-gate
--                         default; backward-compatible with every existing
--                         session and every 2-arg create_scanner_session caller).
--                         RATIFIED by the founder 2026-07-19 (S061 spec approval):
--                         "NULL = unscoped at the main gate; any delegated
--                         sub-scanner (§4) must carry an explicit non-null array."
--     non-null (subset) = admits ONLY those kinds. A ticket of any OTHER kind
--                         returns the SAME 0-row shape as a wrong PIN, with no
--                         distinguishable "wrong kind" signal and no RAISE.
--
--   RS061-F1 — where the kind is evaluated, and why NOT in the WHERE clause.
--   The scope was originally folded into the session-resolution predicate. That
--   made an out-of-scope scan fall through the wrong-PIN branch, which calls
--   _pin_throttle_assert/_note_failure keyed on gathering_id (shared across a
--   venue's gates). Consequences: routine operator mis-scans polluted the only
--   brute-force PIN telemetry there is, burned the gathering's 10-per-10-minutes
--   budget, and — once exhausted — made a CORRECT PIN raise ZK423, re-coupling a
--   correct-PIN path to the throttle that S013 explicitly decoupled (see the
--   S013 note in check_in_ticket below). So: the session is now resolved on PIN
--   ALONE (one crypt pass, unchanged), and the kind is evaluated in plpgsql
--   afterwards. A PIN-matching but out-of-scope session returns empty WITHOUT
--   throttling or recording a failure. The throttle now fires only when NO
--   session matches the PIN at all — i.e. only on a genuinely wrong PIN.
--   RESIDUAL (honest): the deny paths are no longer latency-identical — the
--   out-of-scope path skips two throttle calls that the wrong-PIN path makes.
--   The RESPONSE is still one bit (0 rows, no raise, ticket untouched); only a
--   local timing oracle could separate them, and it discloses "this PIN is valid
--   for some session here", which a wrong-kind scan already implies to whoever
--   holds the scanner. Restoring telemetry fidelity and the no-RAISE-on-correct-
--   PIN guarantee is worth that trade.
--
--   RS061-F2 — PIN uniqueness is what makes the scope an actual boundary.
--   check_in_ticket resolves whichever ACTIVE session on the gathering matches
--   the PIN. Before S061 every session on a gathering carried identical
--   authority, so which one matched was immaterial; S061 makes sessions carry
--   DIFFERENT authority. If an organiser reuses one PIN for an unscoped main-gate
--   session and a ['vendor']-scoped session, the unscoped row resolves and the
--   kind boundary is silently void. No constraint can express this (bcrypt salts
--   make UNIQUE(gathering_id, pin_hash) impossible), so create_scanner_session
--   now crypt-compares the new PIN against every currently-active session on the
--   same gathering and RAISEs check_violation on a match — under the gathering
--   row's FOR UPDATE, which also serialises concurrent creates.
--   RESIDUAL: sessions created BEFORE this migration were never collision-checked;
--   two pre-existing active sessions on one gathering may already share a PIN.
--   Scoping such a gathering should start from a fresh session.
--
-- Offline parity (why sync_offline_scans is scoped here too — see NOTE below):
--   Scoping only the manifest build would leave an OFFLINE BYPASS: a caller could
--   submit an arbitrary in-gathering ISSUED token of an out-of-scope kind straight
--   to sync_offline_scans (which resolves tokens against the live ticket table,
--   NOT the manifest's ticket_hashes) and have it admitted. To make "the offline
--   path can't bypass the same-session scope the online path enforces" TRUE, the
--   same session-kind predicate is applied to sync_offline_scans' token lookups —
--   an out-of-scope token resolves to TOKEN_NOT_FOUND, the same indistinguishable
--   outcome a foreign-gathering token already gets.
--
-- Byte-preservation (project trap-9): each function body below was derived from
-- the LIVE pg_get_functiondef() at build time (create_scanner_session +
-- download_scanner_manifest = 20260704100002 pin_hardening; check_in_ticket =
-- 20260705110001 vendor branch; generate_scanner_manifest/sync_offline_scans =
-- 20260703100002), edited in place. The ONLY changes are the kind-scope additions
-- documented per function. download_scanner_manifest is intentionally UNCHANGED:
-- it returns the manifest already built (and narrowed) by generate_scanner_manifest
-- for the SAME session_id it PIN-validates, so its authority set is transitively
-- kind-scoped with no per-hash filtering possible in the read (ticket_hashes carries
-- no kind tag — the narrowing MUST happen at generation).
--
-- Event versioning (RS061-F5): ScannerSessionCreated gains authorized_kinds, so
-- its payload SHAPE changed — the payload is emitted at event_version = 2. This
-- is the repo's first payload evolution; the convention it sets is: ANY payload
-- key addition bumps event_version, so a replay can tell the shapes apart from
-- the log alone rather than inferring from the recorded date. (No consumer reads
-- this payload today — only tests — so the bump breaks nothing.)
--
-- Kind-list duplication (RS061-F4): the ticket_type value list already exists in
-- two table CHECKs (20260630130003_ticket.sql:36 and, extended with 'vendor',
-- 20260705110000_vendor_credential_presence.sql:48). S061 therefore adds exactly
-- ONE new copy — the scanner_session_authorized_kinds_valid CHECK below, which
-- must be self-contained. create_scanner_session deliberately does NOT carry its
-- own copy: it lets that CHECK reject unknown kinds (and NULL elements, which
-- `<@` already excludes) at INSERT, loudly, with the same check_violation
-- SQLSTATE. Single-sourcing all three copies (a ticket_kind lookup or a domain)
-- is tracked as RS061-F4 and should happen before a fourth copy appears.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. scanner_session.authorized_kinds — nullable (NULL = unscoped), with a
--    defense-in-depth CHECK so a non-null value is a NON-EMPTY subset of the 8
--    live ticket_type kinds even for a direct/seeded insert. An empty array is
--    rejected so a scoped session can never silently "match nothing".
-- ---------------------------------------------------------------------------

ALTER TABLE public.scanner_session
    ADD COLUMN authorized_kinds text[];   -- NULL = unscoped (admits all kinds)

ALTER TABLE public.scanner_session
    ADD CONSTRAINT scanner_session_authorized_kinds_valid
    CHECK (
        authorized_kinds IS NULL
        OR (
            cardinality(authorized_kinds) > 0
            AND authorized_kinds <@ ARRAY[
                'standard','group','table','vip','streaming','comp','staff','vendor'
            ]::text[]
        )
    );

COMMENT ON COLUMN public.scanner_session.authorized_kinds IS
    'Server-side kind scope for this scanner session (CONCEPT_Scanner_Pro §11). '
    'NULL = unscoped: admits every ticket_type (the MVP main-gate default). '
    'A non-null value is a non-empty subset of the 8 live ticket_type kinds; '
    'check_in_ticket / sync_offline_scans / generate_scanner_manifest then admit '
    'ONLY those kinds and treat any other kind as indistinguishable from a wrong '
    'PIN (one-bit rule). Delegated sub-scanners (§4, future) MUST carry an '
    'explicit non-null array.';

-- ---------------------------------------------------------------------------
-- 2. create_scanner_session — add p_authorized_kinds (DEFAULT NULL). The added
--    param changes the argument list, which CREATE OR REPLACE cannot do, so the
--    2-arg function is DROPped and recreated with the 3-arg signature; the
--    DEFAULT NULL keeps every existing 2-arg caller (tests, clients) working
--    unchanged. Unknown kinds are rejected LOUDLY (check_violation) at create
--    time by the column CHECK — never silently coerced to a match-nothing scope.
--    RS061-F2: also rejects a PIN already in use by an active session on the same
--    gathering, since PIN uniqueness is what makes the kind scope enforceable.
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.create_scanner_session(uuid, text);

CREATE FUNCTION public.create_scanner_session(
    p_gathering_id     uuid,
    p_pin              text,
    p_authorized_kinds text[] DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_caller_uid          UUID;
    v_person_id           UUID;
    v_gathering_organiser UUID;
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
        authorized_kinds
    )
    VALUES (
        p_gathering_id,
        v_person_id,
        crypt(p_pin, gen_salt('bf', 10)),   -- S013: cost 6 -> 10
        true,
        p_authorized_kinds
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

-- S005 privilege trap: REVOKE FROM PUBLIC (covers all roles incl. anon) then
-- GRANT authenticated only — organiser-only RPC.
REVOKE EXECUTE ON FUNCTION public.create_scanner_session(uuid, text, text[]) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_scanner_session(uuid, text, text[]) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. check_in_ticket — resolve the session on PIN alone, then evaluate the kind
--    scope in plpgsql (RS061-F1). Derived byte-for-byte from the LIVE 20260705110001
--    vendor-branch body; the ONLY changes are the added authorized_kinds column on
--    the session SELECT, the v_session_kinds local, and the out-of-scope RETURN
--    below (plus these comments). Still ONE crypt pass — the kind is NOT in the
--    WHERE clause, precisely so an out-of-scope scan does not fall through the
--    wrong-PIN branch and consume the gathering-wide throttle (header, RS061-F1).
--    v_ticket_type is already selected above (S019), so this adds zero queries.
--    RETURNS TABLE shape is unchanged → CREATE OR REPLACE (no signature change).
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.check_in_ticket(
    p_qr_token uuid,
    p_operator_pin text
)
RETURNS TABLE(
    ticket_id uuid,
    person_id uuid,
    gathering_id uuid,
    checked_in_at timestamp with time zone,
    vendor_lock_message text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_ticket_id     UUID;
    v_ticket_ref    TEXT;
    v_gathering_id  UUID;
    v_owner_id      UUID;
    v_status        TEXT;
    v_expires_at    TIMESTAMPTZ;
    v_session_id    UUID;
    v_session_kinds TEXT[];
    v_now           TIMESTAMPTZ := now();
    -- vendor-branch locals (S019)
    v_ticket_type       TEXT;
    v_vendor_team_id    UUID;
    v_vendor_company_id UUID;
    v_fee_cleared       BOOLEAN;
    v_company_name      TEXT;
    v_outstanding_ugx   BIGINT;
    v_vendor_presence_id UUID;
    v_vendor_lock_message TEXT;
BEGIN
    SELECT t.id, t.ticket_ref, t.gathering_id, t.owner_id, t.status, t.expires_at,
           t.ticket_type, t.vendor_team_id
      INTO v_ticket_id, v_ticket_ref, v_gathering_id, v_owner_id, v_status, v_expires_at,
           v_ticket_type, v_vendor_team_id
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
    -- gate. The throttle now applies ONLY to the wrong-PIN path, and correct-PIN
    -- entry never touches the advisory lock either (dissolves the hot-key smell).
    --
    -- S061: resolve on the PIN ALONE and pull the session's kind scope with it.
    -- The kind is deliberately NOT a WHERE predicate (RS061-F1) — otherwise an
    -- out-of-scope scan reaches the throttle below on a CORRECT PIN.
    SELECT s.id, s.authorized_kinds INTO v_session_id, v_session_kinds
      FROM public.scanner_session s
     WHERE s.gathering_id = v_gathering_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > v_now)
       AND crypt(p_operator_pin, s.pin_hash) = s.pin_hash
     LIMIT 1;

    IF NOT FOUND THEN
        -- Genuinely wrong PIN: no active session on this gathering matches it.
        -- Throttle the WRONG-guess rate only: assert first (RAISE ZK423 once >= N
        -- wrong in the window; this also self-caps row growth), else record the
        -- failure and DENY by empty result. The record path must NOT raise or the
        -- row rolls back (trap #3) and the counter never accumulates.
        PERFORM public._pin_throttle_assert(v_gathering_id, 10, interval '10 minutes');
        PERFORM public._pin_throttle_note_failure(v_gathering_id);
        RETURN;
    END IF;

    -- S061 kind scope (one-bit rule). Correct PIN, but this session is not
    -- authorized for this ticket's kind → deny with the SAME 0-row shape as a
    -- wrong PIN, WITHOUT touching the throttle: the PIN was right, so this is not
    -- a wrong-guess event and must not consume the gathering's lockout budget or
    -- pollute scanner_pin_attempt (RS061-F1). PIN uniqueness per gathering — which
    -- makes "the session that matched" the RIGHT session — is enforced at create
    -- time (RS061-F2).
    -- Fail-closed: written so a NULL v_ticket_type (unreachable today — ticket.
    -- ticket_type is NOT NULL — but the three-valued logic must not admit) denies.
    IF v_session_kinds IS NOT NULL
       AND COALESCE(v_ticket_type = ANY(v_session_kinds), false) = false THEN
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

    -- ------------------------------------------------------------------
    -- VENDOR BRANCH (S019). Runs only for ticket_type = 'vendor' — the 99%
    -- attendee path never enters this block. "No scan, no listing":
    -- activation/block happens in this same transaction as the check-in
    -- above, so no listing can go live without a real scan and no second
    -- call can be skipped or replayed.
    -- ------------------------------------------------------------------
    IF v_ticket_type = 'vendor' THEN
        -- Plain read, NO FOR UPDATE (R018 deadlock note) — this function never
        -- takes a lock on vendor_company, so it cannot lock-order-cycle with
        -- settle_commission_debt()'s / the S018 trigger's FOR UPDATE on that
        -- same row.
        SELECT vt.vendor_company_id, vc.fee_cleared, vc.name
          INTO v_vendor_company_id, v_fee_cleared, v_company_name
          FROM public.vendor_team vt
          JOIN public.vendor_company vc ON vc.id = vt.vendor_company_id
         WHERE vt.id = v_vendor_team_id;

        IF NOT FOUND THEN
            -- Malformed/unlinked vendor credential (no vendor_team_id, or a
            -- dangling one). Not reachable via a real register_vendor_credential()
            -- issuance (Session D always sets vendor_team_id) — but a directly
            -- seeded/malformed row must not crash an otherwise-successful
            -- check-in. Treated as blocked, never raised (trap #3): the
            -- attendee's own check-in already committed above.
            v_vendor_lock_message := 'Vendor credential has no linked team — listing cannot activate.';

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'VendorPresence',
                v_ticket_id,
                'VendorPresenceBlocked',
                1,
                jsonb_build_object(
                    'credential_id', v_ticket_id,
                    'gathering_id',  v_gathering_id,
                    'reason',        'no_vendor_team_linked'
                ),
                jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
                NULL
            );
        ELSIF v_fee_cleared THEN
            INSERT INTO public.vendor_presence (
                vendor_team_id, gathering_id, credential_id, status, activated_at
            )
            VALUES (
                v_vendor_team_id, v_gathering_id, v_ticket_id, 'LIVE', v_now
            )
            RETURNING id INTO v_vendor_presence_id;

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'VendorPresence',
                v_vendor_presence_id,
                'VendorPresenceActivated',
                1,
                jsonb_build_object(
                    'vendor_presence_id', v_vendor_presence_id,
                    'vendor_team_id',     v_vendor_team_id,
                    'vendor_company_id',  v_vendor_company_id,
                    'gathering_id',       v_gathering_id,
                    'credential_id',      v_ticket_id,
                    'activated_at',       v_now
                ),
                jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
                NULL
            );
        ELSE
            -- Locked. Outstanding balance — same aggregate the S018 trigger /
            -- settle_commission_debt() use — only computed on this rare path
            -- (no added latency to the common LIVE case).
            SELECT COALESCE(
                       SUM(CASE WHEN cdl.entry_type = 'accrual'
                                THEN cdl.amount_ugx
                                ELSE -cdl.amount_ugx
                           END),
                       0
                   )
              INTO v_outstanding_ugx
              FROM public.commission_debt_ledger cdl
             WHERE cdl.vendor_company_id = v_vendor_company_id;

            v_vendor_lock_message := format(
                'Listing locked. %s has an unsettled platform fee of UGX %s. Settle to go live.',
                v_company_name, v_outstanding_ugx
            );

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'VendorPresence',
                v_ticket_id,
                'VendorPresenceBlocked',
                1,
                jsonb_build_object(
                    'vendor_team_id',    v_vendor_team_id,
                    'vendor_company_id', v_vendor_company_id,
                    'gathering_id',      v_gathering_id,
                    'credential_id',     v_ticket_id,
                    'outstanding_ugx',   v_outstanding_ugx,
                    'reason',            'fee_not_cleared'
                ),
                jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
                NULL
            );
        END IF;
    END IF;

    RETURN QUERY SELECT v_ticket_id, v_owner_id, v_gathering_id, v_now, v_vendor_lock_message;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.check_in_ticket(UUID, TEXT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.check_in_ticket(UUID, TEXT) TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. generate_scanner_manifest — narrow the Bloom filter build + ticket_hashes
--    authority set to the GENERATING session's authorized_kinds. Derived from the
--    LIVE 20260703100002 body; the ONLY changes are: (a) v_session_kinds local;
--    (b) authorized_kinds added to the existing session SELECT (zero extra query);
--    (c) the kind predicate on the token loop. capacity_snapshot/admitted_count
--    stay gathering-wide (they are venue capacity metrics, not the authority set).
--    Because the manifest is built per scanner_session_id, download_scanner_manifest
--    returns THIS narrowed set unchanged — the offline path inherits the scope.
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

    -- S061: pull the session's kind scope alongside its gathering. NULL = unscoped.
    SELECT gathering_id, authorized_kinds INTO v_session_g, v_session_kinds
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
        SELECT t.qr_token::text AS tok
          FROM public.ticket t
         WHERE t.gathering_id = p_gathering_id
           AND t.status = 'ISSUED'
           AND t.qr_token IS NOT NULL
           AND (v_session_kinds IS NULL OR t.ticket_type = ANY(v_session_kinds))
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

-- ---------------------------------------------------------------------------
-- 5. sync_offline_scans — apply the SAME session-kind predicate to its token
--    lookups so the offline sync path cannot bypass the scope the online path
--    (check_in_ticket) enforces. Derived byte-for-byte from the LIVE
--    20260704100002 pin_hardening body (session-keyed PIN throttle, scanned_at
--    clamp, qr_token_fp at-rest — NOT the older 20260703100002 body); the ONLY
--    changes are: (a) v_session_kinds local; (b) authorized_kinds added to the
--    session-resolution SELECT; (c) the kind predicate on BOTH the live-token and
--    the redeemed-fp ticket lookups. An out-of-scope token therefore resolves to
--    TOKEN_NOT_FOUND — the same indistinguishable outcome a foreign-gathering
--    token already gets. Everything else (real-key PIN gate, throttle, clamp,
--    capacity overrun, event inserts, the 5 sync_result outcomes) is byte-identical.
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
            -- S061: also bind to the session's authorized_kinds — an out-of-scope
            -- kind must not be admissible via the offline path either.
            SELECT t.id, t.status, t.owner_id, t.ticket_ref, t.expires_at
              INTO v_ticket_id, v_status, v_owner, v_ref, v_expires
              FROM public.ticket t
             WHERE t.qr_token = v_uuid
               AND t.gathering_id = v_gathering
               AND (v_session_kinds IS NULL OR t.ticket_type = ANY(v_session_kinds))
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

-- download_scanner_manifest is INTENTIONALLY unchanged: it PIN-validates and
-- returns the manifest row for the SAME session_id, which generate_scanner_manifest
-- has already narrowed to that session's authorized_kinds. ticket_hashes carries no
-- per-hash kind tag, so the narrowing must (and does) happen at generation; the read
-- inherits it. See header NOTE.
