-- Migration: fn_go_live
-- Session: S004 (go-live-slice)
--
-- Capability: Gathering lifecycle — Go Live (PUBLISHED|ACTIVE → LIVE). MVP Proof 1.
-- Authority:  Vol 13 Ch5 (Gathering lifecycle state machine)
--             Vol 13 Ch6-7 (City Pulse / Go Live feed — LIVE status drives Realtime)
--             SOUL.md MVP Proof 1: 60-second Go Live (tap → event appended → Realtime push)
--             ADR-015 (append-only Event Store)
--
-- Posture: SECURITY DEFINER, SET search_path = public. Ownership + state guard
--          in-function. A DRAFT may NOT go live (must be PUBLISHED or ACTIVE first).
--          The GatheringWentLive event is what Realtime subscribers fan out on — the
--          row + event co-commit so the push is exactly-once.
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.go_live(
    p_gathering_id  UUID,
    p_organiser_id  UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_status        TEXT;
    v_organiser_id  UUID;
BEGIN
    SELECT status, organiser_id
      INTO v_status, v_organiser_id
      FROM public.gathering
     WHERE id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_organiser_id <> p_organiser_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering %',
            p_organiser_id, p_gathering_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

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
        aggregate_type,
        aggregate_id,
        event_type,
        event_version,
        payload,
        metadata,
        recorded_by
    )
    VALUES (
        'Gathering',
        p_gathering_id,
        'GatheringWentLive',
        1,
        jsonb_build_object(
            'gathering_id', p_gathering_id,
            'organiser_id', p_organiser_id,
            'status',       'LIVE'
        ),
        jsonb_build_object(
            'source',  'rpc:go_live',
            'version', 1
        ),
        p_organiser_id
    );

    RETURN p_gathering_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.go_live(UUID, UUID) TO authenticated;
