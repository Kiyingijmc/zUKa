-- Migration: fn_deactivate_venue
-- Session: S051 (map-lens-feed-geo-venue-rpcs) — Map lens slice 1, venue self-service.
-- Parent: 20260717120002_fn_create_venue.sql. Authority: map-lens design spec §5.2.
--
-- WHY: The creator of a self-service venue can retire it (removes it from the venue
--   picker). Deactivation is is_active=false ONLY — pins on the map are gathering-
--   driven, so the map is unaffected directly; a venue with no future gatherings
--   simply stops being a pick-able target.
--
-- GUARDS:
--   * creator-only — venue.created_by_person_id must equal the caller's Person. A
--     founder-seeded venue (created_by_person_id IS NULL) has no self-service owner,
--     so no client may deactivate it here; anon is denied by grant. auth.uid()-bound
--     (trap #2 — never current_user, which is the definer/owner).
--   * no orphaning — hard-blocked while ANY non-terminal gathering points at the
--     venue (status NOT IN ENDED/CLOSED/CANCELLED = live or upcoming). Deactivating
--     out from under a live/upcoming gathering would strip its venue; the block keeps
--     go-live and discovery consistent.
--   * is_active only — no other column is touched; the row (and its geo) is retained
--     for history and any past gatherings that still reference it.
--
-- ROLLBACK-TRAP (ADR-015): VenueDeactivated is appended AFTER the UPDATE succeeds and
--   only on the success path — a denied/blocked call RAISEs before it and emits nothing.
--
-- Traps: #1 (REVOKE FROM PUBLIC), #2 (auth.uid()), #3 (event-after-row).
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.deactivate_venue(
    p_venue_id  UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid   UUID;
    v_person_id    UUID;
    v_owner_id     UUID;
    v_is_active    BOOLEAN;
    v_blocking_ct  INT;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to deactivate a venue'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Lock the venue row: the creator check + the deactivate must be atomic against a
    -- concurrent gathering-create pointing at this venue.
    SELECT created_by_person_id, is_active
      INTO v_owner_id, v_is_active
      FROM public.venue
     WHERE id = p_venue_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Venue % not found', p_venue_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Creator-only. A NULL owner (founder-seeded) is never the caller.
    IF v_owner_id IS NULL OR v_owner_id <> v_person_id THEN
        RAISE EXCEPTION 'Only the venue creator may deactivate it'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- No orphaning: block while any non-terminal (live or upcoming) gathering uses it.
    SELECT count(*) INTO v_blocking_ct
      FROM public.gathering g
     WHERE g.venue_id = p_venue_id
       AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED');

    IF v_blocking_ct > 0 THEN
        RAISE EXCEPTION 'Cannot deactivate venue % — % live or upcoming gathering(s) still use it', p_venue_id, v_blocking_ct
            USING ERRCODE = 'check_violation';
    END IF;

    -- Idempotent: already-inactive is a no-op success (no duplicate event).
    IF v_is_active = false THEN
        RETURN true;
    END IF;

    UPDATE public.venue
       SET is_active = false
     WHERE id = p_venue_id;

    -- Append VenueDeactivated AFTER the row change is durable (ADR-015 / rollback-trap).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Venue',
        p_venue_id,
        'VenueDeactivated',
        1,
        jsonb_build_object(
            'venue_id',   p_venue_id,
            'created_by', v_person_id
        ),
        jsonb_build_object('source', 'rpc:deactivate_venue', 'version', 1),
        v_person_id
    );

    RETURN true;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.deactivate_venue(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.deactivate_venue(UUID) TO authenticated;
