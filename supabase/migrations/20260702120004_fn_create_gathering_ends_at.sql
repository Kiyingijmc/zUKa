-- Migration: fn_create_gathering_ends_at
-- Session: S011 (vendor-marketplace-foundation) — PREREQUISITE follow-up
-- Parent: 20260702120000_gathering_ends_at_not_null.sql
--
-- Capability: create_gathering() gains a required p_ends_at parameter.
-- Authority:  zuka-reviewer finding, this session — the prerequisite migration
--             (20260702120000) made gathering.ends_at NOT NULL, but
--             create_gathering()'s INSERT never supplied ends_at. Verified
--             live: every call to create_gathering() started failing with
--             `null value in column "ends_at" violates not-null constraint`
--             the moment that migration landed — a real regression to MVP
--             Proof 1 (60-second Go Live), which SOUL.md red line 5 and
--             CLAUDE.md §5 both declare sacred ("nothing regresses them").
--             This is NOT deferred to a future session — a sacred-proof
--             regression is fixed within the session that caused it, not
--             tracked as discovered follow-up.
--
-- What changes: p_ends_at TIMESTAMPTZ added as a required parameter,
--   positioned right after p_starts_at (matches the pair's semantic
--   relationship). A guard rejects p_ends_at <= p_starts_at with a clear
--   message before hitting the table's CHECK constraint, matching this
--   codebase's existing pattern of explicit, readable RPC-level guards
--   rather than surfacing a raw constraint-violation to the caller.
--   grace_window_minutes is NOT added as a parameter — the table's
--   DEFAULT 120 (set in the prerequisite migration) covers it; this session
--   does not build organiser-facing grace-window configuration.
--
-- Forward-only. No rollback migration.

-- Drop old signature first (CREATE OR REPLACE cannot change parameter list).
DROP FUNCTION IF EXISTS public.create_gathering(UUID, UUID, TEXT, TIMESTAMPTZ, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.create_gathering(
    p_organiser_id      UUID,
    p_venue_id          UUID,
    p_title             TEXT,
    p_starts_at         TIMESTAMPTZ,
    p_ends_at           TIMESTAMPTZ,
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

    -- Duration guard (mirrors the table's gathering_ends_after_starts_chk with
    -- a readable message, rather than surfacing a raw constraint violation).
    IF p_ends_at <= p_starts_at THEN
        RAISE EXCEPTION 'p_ends_at % must be after p_starts_at %', p_ends_at, p_starts_at
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.gathering (
        organiser_id,
        venue_id,
        title,
        starts_at,
        ends_at,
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
        p_ends_at,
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
            'ends_at',          p_ends_at,
            'gathering_type',   p_gathering_type,
            'gathering_medium', p_gathering_medium,
            'status',           'DRAFT'
        ),
        jsonb_build_object('source', 'rpc:create_gathering', 'version', 3),
        p_organiser_id
    );

    RETURN v_gathering_id;
END;
$$;

-- Grant: same posture as before (authenticated only; this RPC has never had
-- an explicit REVOKE FROM PUBLIC — that gap is tracked separately as Fable
-- Five Finding H2, explicitly out of S011's scope, not fixed here).
GRANT EXECUTE ON FUNCTION public.create_gathering(
    UUID, UUID, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT
) TO authenticated;
