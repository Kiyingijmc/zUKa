-- Migration: fn_rpc_auth_bind
-- Session: S005 (rls-identity-layer)
-- Parent: S004 (go-live-slice)
--
-- Capability: Close the HIGH security finding from S004 — mutating RPCs were trusting
--             caller-supplied organiser_id/owner_id instead of binding to auth.uid().
--             Any authenticated session could impersonate any organiser. This migration
--             rewrites the three affected RPCs and adds an auth.uid() guard to the fourth.
--
-- Authority:  SOUL.md red line 3 (Event Store integrity — writes must be trustworthy)
--             ADR-015 (append-only Event Store)
--             ADR-016 (Supabase-first; SECURITY DEFINER RPC pattern)
--             S004 security finding [High — DEFERRED TO S005]
--
-- What changes:
--   publish_gathering(UUID, UUID) → publish_gathering(UUID)
--     Removes p_organiser_id; derives organiser from auth.uid() via person lookup.
--     Ownership guard unchanged (v_person_id must equal gathering.organiser_id).
--
--   go_live(UUID, UUID) → go_live(UUID)
--     Same pattern as publish_gathering.
--
--   issue_ticket(UUID, UUID, TEXT, BIGINT, TEXT) → issue_ticket(UUID, TEXT, BIGINT, TEXT)
--     Removes p_owner_id; derives owner from auth.uid() via person lookup.
--     original_purchaser_id set to the same derived person.
--
--   create_gathering(UUID, UUID, TEXT, TIMESTAMPTZ, TEXT, TEXT) — signature unchanged
--     Keeps p_organiser_id (caller must name which person is organising).
--     Adds auth guard: person derived from auth.uid() must equal p_organiser_id.
--     This closes impersonation without requiring the Persona layer yet.
--
-- Note: discovery_feed() is STABLE SECURITY DEFINER with no auth dependency — untouched.
--
-- auth.uid() note:
--   auth.uid() reads current_setting('request.jwt.claim.sub', true)::uuid.
--   It is accessible from SECURITY DEFINER context because it reads a session GUC,
--   not a permission-gated resource. PostgREST sets this GUC from the JWT before
--   dispatching each request.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- Shared helper: resolve auth.uid() to a person.id
-- Used inline in each function (no separate helper function to avoid coupling).
-- Pattern:
--   1. Verify auth.uid() is not NULL (authentication guard).
--   2. Lookup person.id WHERE auth_user_id = auth.uid().
--   3. If no person found, RAISE (prevents unregistered auth accounts from acting).
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- 1. publish_gathering — remove p_organiser_id, bind to auth.uid()
-- ---------------------------------------------------------------------------

-- Drop old signature first (CREATE OR REPLACE cannot change parameter list)
DROP FUNCTION IF EXISTS public.publish_gathering(UUID, UUID);

CREATE OR REPLACE FUNCTION public.publish_gathering(
    p_gathering_id  UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_status        TEXT;
    v_organiser_id  UUID;
BEGIN
    -- Auth guard
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to publish a gathering'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Gather + lock
    SELECT status, organiser_id
      INTO v_status, v_organiser_id
      FROM public.gathering
     WHERE id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Ownership guard
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering %',
            v_person_id, p_gathering_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- State guard
    IF v_status <> 'DRAFT' THEN
        RAISE EXCEPTION 'Gathering % cannot be published from status % (must be DRAFT)',
            p_gathering_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.gathering
       SET status          = 'PUBLISHED',
           is_discoverable = true,
           version         = version + 1,
           updated_at      = now()
     WHERE id = p_gathering_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Gathering', p_gathering_id, 'GatheringPublished', 1,
        jsonb_build_object(
            'gathering_id',    p_gathering_id,
            'organiser_id',    v_person_id,
            'status',          'PUBLISHED',
            'is_discoverable', true
        ),
        jsonb_build_object('source', 'rpc:publish_gathering', 'version', 2),
        v_person_id
    );

    RETURN p_gathering_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.publish_gathering(UUID) TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. go_live — remove p_organiser_id, bind to auth.uid()
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.go_live(UUID, UUID);

CREATE OR REPLACE FUNCTION public.go_live(
    p_gathering_id  UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_status        TEXT;
    v_organiser_id  UUID;
BEGIN
    -- Auth guard
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to go live'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Gather + lock
    SELECT status, organiser_id
      INTO v_status, v_organiser_id
      FROM public.gathering
     WHERE id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Ownership guard
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering %',
            v_person_id, p_gathering_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- State guard
    IF v_status NOT IN ('PUBLISHED', 'ACTIVE') THEN
        RAISE EXCEPTION 'Gathering % cannot go live from status % (must be PUBLISHED or ACTIVE)',
            p_gathering_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.gathering
       SET status     = 'LIVE',
           version    = version + 1,
           updated_at = now()
     WHERE id = p_gathering_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Gathering', p_gathering_id, 'GatheringWentLive', 1,
        jsonb_build_object(
            'gathering_id', p_gathering_id,
            'organiser_id', v_person_id,
            'status',       'LIVE'
        ),
        jsonb_build_object('source', 'rpc:go_live', 'version', 2),
        v_person_id
    );

    RETURN p_gathering_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.go_live(UUID) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. issue_ticket — remove p_owner_id, bind to auth.uid()
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.issue_ticket(UUID, UUID, TEXT, BIGINT, TEXT);

CREATE OR REPLACE FUNCTION public.issue_ticket(
    p_gathering_id      UUID,
    p_ticket_type       TEXT,
    p_price_ugx         BIGINT,
    p_provenance_origin TEXT
)
RETURNS TABLE (
    ticket_id   UUID,
    ticket_ref  TEXT,
    qr_token    UUID
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid       UUID;
    v_person_id        UUID;
    v_gathering_status TEXT;
    v_ticket_id        UUID;
    v_ticket_ref       TEXT;
    v_qr_token         UUID;
BEGIN
    -- Auth guard
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to purchase a ticket'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT status
      INTO v_gathering_status
      FROM public.gathering
     WHERE id = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_gathering_status NOT IN ('PUBLISHED', 'ACTIVE', 'LIVE') THEN
        RAISE EXCEPTION 'Cannot issue ticket for gathering % in status % (must be PUBLISHED, ACTIVE or LIVE)',
            p_gathering_id, v_gathering_status
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.ticket (
        gathering_id,
        owner_id,
        original_purchaser_id,
        ticket_type,
        status,
        provenance_origin,
        price_ugx
    )
    VALUES (
        p_gathering_id,
        v_person_id,
        v_person_id,
        p_ticket_type,
        'ISSUED',
        p_provenance_origin,
        p_price_ugx
    )
    RETURNING ticket.id, ticket.ticket_ref, ticket.qr_token
         INTO v_ticket_id, v_ticket_ref, v_qr_token;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket', v_ticket_id, 'TicketPurchased', 1,
        jsonb_build_object(
            'ticket_id',         v_ticket_id,
            'ticket_ref',        v_ticket_ref,
            'gathering_id',      p_gathering_id,
            'owner_id',          v_person_id,
            'ticket_type',       p_ticket_type,
            'price_ugx',         p_price_ugx,
            'provenance_origin', p_provenance_origin,
            'status',            'ISSUED'
        ),
        jsonb_build_object('source', 'rpc:issue_ticket', 'version', 2),
        v_person_id
    );

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_qr_token;
END;
$$;

GRANT EXECUTE ON FUNCTION public.issue_ticket(
    UUID, TEXT, BIGINT, TEXT
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. create_gathering — same signature, add auth.uid() guard
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_gathering(
    p_organiser_id      UUID,
    p_venue_id          UUID,
    p_title             TEXT,
    p_starts_at         TIMESTAMPTZ,
    p_gathering_type    TEXT,
    p_gathering_medium  TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid        UUID;
    v_caller_person_id  UUID;
    v_gathering_id      UUID;
BEGIN
    -- Auth guard: verify caller is authenticated and has a Person record
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a gathering'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_caller_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Impersonation guard: caller-supplied organiser must be the calling person
    IF v_caller_person_id <> p_organiser_id THEN
        RAISE EXCEPTION 'p_organiser_id % does not match the authenticated person % (impersonation blocked)',
            p_organiser_id, v_caller_person_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    INSERT INTO public.gathering (
        organiser_id,
        venue_id,
        title,
        starts_at,
        gathering_type,
        gathering_medium,
        status,
        is_discoverable
    )
    VALUES (
        p_organiser_id,
        p_venue_id,
        p_title,
        p_starts_at,
        p_gathering_type,
        p_gathering_medium,
        'DRAFT',
        false
    )
    RETURNING id INTO v_gathering_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Gathering', v_gathering_id, 'GatheringCreated', 1,
        jsonb_build_object(
            'gathering_id',     v_gathering_id,
            'organiser_id',     p_organiser_id,
            'venue_id',         p_venue_id,
            'title',            p_title,
            'starts_at',        p_starts_at,
            'gathering_type',   p_gathering_type,
            'gathering_medium', p_gathering_medium,
            'status',           'DRAFT'
        ),
        jsonb_build_object('source', 'rpc:create_gathering', 'version', 2),
        p_organiser_id
    );

    RETURN v_gathering_id;
END;
$$;

-- Grant unchanged (same signature)
GRANT EXECUTE ON FUNCTION public.create_gathering(
    UUID, UUID, TEXT, TIMESTAMPTZ, TEXT, TEXT
) TO authenticated;
