-- Migration: fn_publish_gathering
-- Session: S004 (go-live-slice)
--
-- Capability: Gathering lifecycle — publish step (DRAFT → PUBLISHED)
-- Authority:  Vol 13 Ch5 (Gathering lifecycle state machine)
--             Vol 15 (Discovery — PUBLISHED + is_discoverable feeds zero-login feed)
--             ADR-015 (append-only Event Store)
--             ADR-016 (transactional op as Postgres RPC)
--
-- Posture: SECURITY DEFINER, SET search_path = public. Ownership enforced in-function
--          (organiser_id must match caller-supplied p_organiser_id). State guard:
--          only a DRAFT may be published. Row locked FOR UPDATE to serialise
--          concurrent lifecycle transitions.
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.publish_gathering(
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
        'GatheringPublished',
        1,
        jsonb_build_object(
            'gathering_id',    p_gathering_id,
            'organiser_id',    p_organiser_id,
            'status',          'PUBLISHED',
            'is_discoverable', true
        ),
        jsonb_build_object(
            'source',  'rpc:publish_gathering',
            'version', 1
        ),
        p_organiser_id
    );

    RETURN p_gathering_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.publish_gathering(UUID, UUID) TO authenticated;
