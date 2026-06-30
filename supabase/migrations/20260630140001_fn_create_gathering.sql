-- Migration: fn_create_gathering
-- Session: S004 (go-live-slice)
--
-- Capability: Gathering lifecycle — creation step (DRAFT)
-- Authority:  Vol 13 Ch5 (Gathering lifecycle: DRAFT→PUBLISHED→ACTIVE→LIVE→...)
--             ADR-015 (append-only Event Store — emit GatheringCreated in same txn)
--             ADR-016 (modular monolith — transactional op as Postgres RPC)
--
-- Posture: SECURITY DEFINER so the function — not the client — owns the write.
--          Direct INSERT on gathering is closed to client roles (see RLS migration
--          20260630140006); all writes flow through these audited RPCs that
--          co-commit the row and its DomainEvent in one transaction (Outbox).
--          SET search_path = public pins schema resolution (no search_path hijack).
--
-- Forward-only. No rollback migration.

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
    v_gathering_id UUID;
BEGIN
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

    -- Append GatheringCreated in the same transaction (Outbox / ADR-015).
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
        v_gathering_id,
        'GatheringCreated',
        1,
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
        jsonb_build_object(
            'source',  'rpc:create_gathering',
            'version', 1
        ),
        p_organiser_id
    );

    RETURN v_gathering_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_gathering(
    UUID, UUID, TEXT, TIMESTAMPTZ, TEXT, TEXT
) TO authenticated;
