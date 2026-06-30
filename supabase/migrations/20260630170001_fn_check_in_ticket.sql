-- Migration: fn_check_in_ticket
-- Session: S006 (scanner-checkin)
-- Parent: 20260630170000_scanner_session.sql
--
-- Capability: Gate check-in — validates QR token, authenticates gate operator via
--             PIN, transitions ISSUED → CHECKED_IN, emits two domain events.
-- Authority:  Vol 14 Ch3 (Ticket lifecycle — ISSUED → CHECKED_IN)
--             Vol 14 Ch6 (Scanner Session Binding — contextual-blind; server-side only)
--             Vol 14 Ch7 (Matching Engine — server derives result; scanner sees boolean)
--             Vol 14 Ch10 Rule 1 (One ticket per check-in — server-side dedup)
--             Vol 10 Ch11 (AttendanceSeedCreated — Memory OS seed signal)
--             ADR-015 (append-only Event Store — TicketCheckedIn + AttendanceSeedRecord
--                      co-commit in the same transaction)
--             ADR-016 (Supabase-first; SECURITY DEFINER RPC pattern)
--
-- Anon-callable rationale (Vol 14 Ch8):
--   Gate operators authenticate via a 6-digit PIN — they need no Zuka account and
--   carry no JWT. The scanner device calls this function as the anon role. It is safe
--   without a JWT because:
--     * Operator identity is proven by the bcrypt PIN (per-session, per-gathering).
--     * The function has no elevated read path beyond the ticket state transition.
--     * SECURITY DEFINER context isolates execution from the caller role.
--   GRANT EXECUTE to anon is intentional and documented here.
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.check_in_ticket(
    p_qr_token      UUID,
    p_operator_pin  TEXT
)
RETURNS TABLE (
    ticket_id       UUID,
    person_id       UUID,
    gathering_id    UUID,
    checked_in_at   TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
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
    -- Locate and lock the ticket by QR token.
    SELECT t.id, t.ticket_ref, t.gathering_id, t.owner_id, t.status, t.expires_at
      INTO v_ticket_id, v_ticket_ref, v_gathering_id, v_owner_id, v_status, v_expires_at
      FROM public.ticket t
     WHERE t.qr_token = p_qr_token
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No ticket found for the provided QR token'
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Double check-in guard (Vol 14 Ch10 Rule 1 — one ticket per check-in).
    IF v_status = 'CHECKED_IN' THEN
        RAISE EXCEPTION 'Ticket % has already been checked in', v_ticket_id
            USING ERRCODE = '23505';   -- unique_violation; scanner shows AMBER + escalate
    END IF;

    -- Status guard: only ISSUED tickets can be redeemed.
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION 'Ticket % cannot be checked in from status % (must be ISSUED)',
            v_ticket_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Expiry guard: reject tokens past their expires_at (if set).
    IF v_expires_at IS NOT NULL AND v_expires_at < v_now THEN
        RAISE EXCEPTION 'QR token for ticket % expired at %', v_ticket_id, v_expires_at
            USING ERRCODE = 'check_violation';
    END IF;

    -- PIN validation (Vol 14 Ch6 — contextual-blind; session bound to gathering).
    -- Finds an active scanner session for THIS gathering whose bcrypt hash matches.
    -- crypt(input, stored_hash) = stored_hash is the pgcrypto bcrypt verify pattern.
    -- A PIN valid for gathering B will not match any session for gathering A —
    -- the contextual-blind property is enforced by the gathering_id filter.
    SELECT s.id INTO v_session_id
      FROM public.scanner_session s
     WHERE s.gathering_id = v_gathering_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > v_now)
       AND crypt(p_operator_pin, s.pin_hash) = s.pin_hash
     LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Invalid operator PIN or no active scanner session for this gathering'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Transition ticket: ISSUED → CHECKED_IN (Vol 14 Ch3).
    UPDATE public.ticket
       SET status      = 'CHECKED_IN',
           redeemed_at = v_now,
           version     = version + 1
     WHERE id = v_ticket_id;

    -- Emit TicketCheckedIn (ADR-015 — append-only; Vol 14 Ch15 event registry).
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
        NULL   -- anon scanner: no Zuka account, no recorded_by (domain_events.recorded_by nullable)
    );

    -- Emit AttendanceSeedRecord (Vol 10 Ch11 — Memory OS seed signal).
    -- This event is the attendance signal for the Memory OS. At DRL-0 no Memory row is
    -- created; the payload in domain_events is the seed. The Memory OS session realises
    -- this into a Memory entity when DRL advances.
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
$$;

-- Anon-callable: gate operator devices carry no JWT; PIN is the auth mechanism.
-- See anon-callable rationale in migration header (Vol 14 Ch8).
GRANT EXECUTE ON FUNCTION public.check_in_ticket(UUID, TEXT) TO anon;
GRANT EXECUTE ON FUNCTION public.check_in_ticket(UUID, TEXT) TO authenticated;
