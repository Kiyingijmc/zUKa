-- Migration: scanner_session
-- Session: S006 (scanner-checkin)
-- Parent: S005 (rls-identity-layer)
--
-- Capability: Gate operator PIN authentication + scanner session binding.
-- Authority:  Vol 14 Ch6 (Scanner Session Binding — contextual-blind security;
--                         scanner is BLIND outside its session scope)
--             Vol 14 Ch8 (Gate operators authenticate via 6-digit SMS PIN;
--                         no Zuka account required for the physical scanner)
--             Vol 14 Ch10 Rule 1 (One ticket per check-in — dedup on server)
--             ADR-015 (append-only Event Store — ScannerSessionCreated co-commits)
--             ADR-016 (Supabase-first; SECURITY DEFINER RPC pattern)
--             S005 lesson: Supabase auto-grants EXECUTE on all public-schema
--               functions to anon, authenticated, service_role. REVOKE from anon
--               after creation of any privileged SECURITY DEFINER function.
--
-- What this migration does:
--   1. Creates scanner_session table with bcrypt PIN hash storage (pgcrypto).
--   2. REVOKE ALL from anon + authenticated on the table — pin_hash must never
--      be returned to any client role. All PIN checks go through the RPC.
--   3. Enables RLS with default-deny. Organiser SELECT policy documented for
--      future session-status visibility; requires explicit column-level grant
--      to be useful — deferred until a read RPC is needed.
--   4. Creates create_scanner_session(p_gathering_id UUID, p_pin TEXT):
--      validates PIN is exactly 6 digits; ownership guard (caller must be
--      gathering organiser via auth.uid()); stores crypt(pin, gen_salt('bf'));
--      emits ScannerSessionCreated domain event; returns session_id.
--   5. REVOKE EXECUTE from anon (S005 privilege trap); GRANT to authenticated.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. scanner_session table
-- ---------------------------------------------------------------------------

CREATE TABLE public.scanner_session (
    id                  UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    gathering_id        UUID        NOT NULL REFERENCES public.gathering(id)  ON DELETE RESTRICT,
    operator_person_id  UUID        NOT NULL REFERENCES public.person(id)     ON DELETE RESTRICT,
    pin_hash            TEXT        NOT NULL,   -- bcrypt via pgcrypto; never returned to client
    is_active           BOOLEAN     NOT NULL DEFAULT true,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at          TIMESTAMPTZ              -- NULL = no expiry
);

-- Fast lookup: PIN validation in check_in_ticket filters by (gathering_id, is_active).
CREATE INDEX scanner_session_gathering_active_idx
    ON public.scanner_session (gathering_id, is_active);

COMMENT ON COLUMN public.scanner_session.pin_hash IS
    'bcrypt hash of the 6-digit operator PIN stored via pgcrypto crypt(). '
    'Never returned to client roles — all PIN verification runs inside '
    'SECURITY DEFINER check_in_ticket.';

-- ---------------------------------------------------------------------------
-- 2. Lock down table-level access — pin_hash must never reach a client role.
--    All reads and writes go through SECURITY DEFINER RPCs.
-- ---------------------------------------------------------------------------

REVOKE ALL ON TABLE public.scanner_session FROM anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. RLS — enabled + default-deny
-- ---------------------------------------------------------------------------

ALTER TABLE public.scanner_session ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scanner_session FORCE ROW LEVEL SECURITY;

-- Organiser can SELECT their own sessions (e.g. to confirm is_active status).
-- Effective only if authenticated is later granted column-level SELECT (excluding
-- pin_hash). For MVP, no explicit grant is added — policy documents the intent.
-- All operational access goes through SECURITY DEFINER RPCs.
CREATE POLICY scanner_session_select_own ON public.scanner_session FOR SELECT
    TO authenticated
    USING (
        operator_person_id IN (
            SELECT id FROM public.person
             WHERE auth_user_id = auth.uid()
        )
    );

-- No INSERT / UPDATE / DELETE policies — all mutations through SECURITY DEFINER RPCs.

-- ---------------------------------------------------------------------------
-- 4. create_scanner_session RPC
-- ---------------------------------------------------------------------------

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
    -- Auth guard: scanner session creation requires a ZUKA account (organiser).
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

    -- PIN format: exactly 6 digits (Vol 14 Ch8 — 6-digit SMS PIN).
    IF p_pin IS NULL OR p_pin !~ '^[0-9]{6}$' THEN
        RAISE EXCEPTION 'Operator PIN must be exactly 6 digits (0–9)'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Gathering existence + ownership guard.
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

    -- Insert session. PIN is hashed with bcrypt (cost factor from gen_salt default).
    -- Plain PIN is never stored or logged.
    INSERT INTO public.scanner_session (
        gathering_id,
        operator_person_id,
        pin_hash,
        is_active
    )
    VALUES (
        p_gathering_id,
        v_person_id,
        crypt(p_pin, gen_salt('bf')),
        true
    )
    RETURNING id INTO v_session_id;

    -- Append ScannerSessionCreated (ADR-015 — append-only Event Store).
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

-- S005 privilege trap: Supabase auto-grants EXECUTE to anon, authenticated, service_role
-- AND PUBLIC on every new public-schema function. create_scanner_session is organiser-only —
-- revoke from PUBLIC (covers all roles including anon) then re-grant authenticated only.
REVOKE EXECUTE ON FUNCTION public.create_scanner_session(UUID, TEXT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_scanner_session(UUID, TEXT) TO authenticated;
