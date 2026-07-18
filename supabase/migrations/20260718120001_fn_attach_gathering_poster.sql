-- Migration: fn_attach_gathering_poster
-- Session: S057 (poster-media-pipeline). Parent: 20260718120000_gathering_poster_media.sql.
-- Authority: LIVING_DOC §5 A-08 · ADR-009 (Media reference) · ADR-015 (event-after-row)
--   · ADR-014 (human takedown).
--
-- WHY: The client uploads poster bytes to the gathering-poster bucket via the Storage
--   API (Storage RLS in the parent gates the write). attach_gathering_poster is the
--   link step: it authorises the organiser, PROVES the object exists and is within the
--   ≤ 80 KB hero budget, sets the reference on `gathering`, and records the fact.
--   clear_gathering_poster is the human takedown (ADR-014) — it drops the reference.
--
-- BUDGET INVARIANT: the ≤ 80 KB (81920-byte) product budget is enforced HERE, over
--   and above the bucket's 96 KiB storage cap, so it is a testable backend invariant
--   (s057 hard-fails an over-budget attach) rather than a config value alone.
--
-- Traps honoured: #1 (REVOKE EXECUTE FROM PUBLIC by name on a new SECURITY DEFINER
--   fn), #2 (identity via auth.uid(), never current_user), #3 (event appended AFTER
--   the row is durable, success path only — a failed attach emits nothing).
-- Forward-only. No rollback migration.

-- ── attach ───────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.attach_gathering_poster(
    p_gathering_id  UUID,
    p_object_path   TEXT
)
RETURNS TABLE (
    gathering_id        UUID,
    poster_object_path  TEXT,
    poster_updated_at   TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    -- ≤ 80 KB hero budget (binary KiB; the bucket backstop is 96 KiB in the parent).
    c_max_bytes    CONSTANT BIGINT := 81920;
    c_allowed_mime CONSTANT TEXT[] := ARRAY['image/jpeg','image/webp','image/png'];

    v_caller_uid   UUID;
    v_person_id    UUID;
    v_organiser_id UUID;
    v_size         BIGINT;
    v_mime         TEXT;
    v_updated_at   TIMESTAMPTZ;
BEGIN
    -- Auth guard: authenticated Person only.
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to attach a poster'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Ownership: the caller must be the organiser of this gathering.
    SELECT g.organiser_id INTO v_organiser_id
      FROM public.gathering g
     WHERE g.id = p_gathering_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % does not exist', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Only the organiser may attach this gathering''s poster'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Path must be present and must live under THIS gathering's folder — a poster
    -- reference cannot point at another gathering's object.
    IF p_object_path IS NULL OR btrim(p_object_path) = '' THEN
        RAISE EXCEPTION 'Poster object path is required'
            USING ERRCODE = 'check_violation';
    END IF;
    IF (storage.foldername(p_object_path))[1] IS DISTINCT FROM p_gathering_id::text THEN
        RAISE EXCEPTION 'Poster object path % is not under gathering %', p_object_path, p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Object must actually exist in the bucket (uploaded before attach), and satisfy
    -- the budget + mime invariants read from its Storage metadata.
    SELECT (o.metadata->>'size')::bigint, (o.metadata->>'mimetype')
      INTO v_size, v_mime
      FROM storage.objects o
     WHERE o.bucket_id = 'gathering-poster'
       AND o.name = p_object_path;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No uploaded object at % in gathering-poster — upload before attaching', p_object_path
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_size IS NULL THEN
        RAISE EXCEPTION 'Uploaded object % has no recorded size', p_object_path
            USING ERRCODE = 'check_violation';
    END IF;
    IF v_size > c_max_bytes THEN
        RAISE EXCEPTION 'Poster is % bytes — over the % byte hero budget; compress before uploading', v_size, c_max_bytes
            USING ERRCODE = 'ZK413';   -- payload too large (product budget)
    END IF;
    IF v_mime IS NULL OR NOT (v_mime = ANY (c_allowed_mime)) THEN
        RAISE EXCEPTION 'Poster mime % is not an allowed image type', COALESCE(v_mime, '(none)')
            USING ERRCODE = 'check_violation';
    END IF;

    -- Set the reference (the durable row change).
    UPDATE public.gathering
       SET poster_object_path = p_object_path,
           poster_updated_at  = now()
     WHERE id = p_gathering_id
    -- Qualify the RETURNING col: RETURNS TABLE names it as an implicit OUT var too,
    -- so a bare `poster_updated_at` is ambiguous (table column vs output column).
    RETURNING gathering.poster_updated_at INTO v_updated_at;

    -- Append GatheringPosterAttached AFTER the row is durable, success path only
    -- (ADR-015 rollback-trap): every RAISE above returns before we reach here.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Gathering',
        p_gathering_id,
        'GatheringPosterAttached',
        1,
        jsonb_build_object(
            'gathering_id', p_gathering_id,
            'object_path',  p_object_path,
            'size_bytes',   v_size,
            'mimetype',     v_mime,
            'attached_by',  v_person_id
        ),
        jsonb_build_object('source', 'rpc:attach_gathering_poster', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT p_gathering_id, p_object_path, v_updated_at;
END;
$$;

-- Grant posture: MIGRATION_GRANT_CONVENTION.md (S050) four-role REVOKE — name all four
-- grantees so neither the PUBLIC path nor any baseline per-role grant (incl. service_role)
-- survives, then GRANT back only authenticated (the organiser client role).
REVOKE EXECUTE ON FUNCTION public.attach_gathering_poster(UUID, TEXT)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.attach_gathering_poster(UUID, TEXT) TO authenticated;

-- ── clear (human takedown, ADR-014) ──────────────────────────────────────────
-- Drops the reference only. Byte removal is a separate Storage-API DELETE (owner
-- policy in the parent) + a future orphan janitor; the event store keeps the history.
CREATE OR REPLACE FUNCTION public.clear_gathering_poster(
    p_gathering_id  UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    v_caller_uid   UUID;
    v_person_id    UUID;
    v_organiser_id UUID;
    v_had_poster   BOOLEAN;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to clear a poster'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT g.organiser_id, (g.poster_object_path IS NOT NULL)
      INTO v_organiser_id, v_had_poster
      FROM public.gathering g
     WHERE g.id = p_gathering_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % does not exist', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Only the organiser may clear this gathering''s poster'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    UPDATE public.gathering
       SET poster_object_path = NULL,
           poster_updated_at  = now()
     WHERE id = p_gathering_id;

    -- Only record a takedown when there was actually a poster to take down.
    IF v_had_poster THEN
        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Gathering',
            p_gathering_id,
            'GatheringPosterCleared',
            1,
            jsonb_build_object('gathering_id', p_gathering_id, 'cleared_by', v_person_id),
            jsonb_build_object('source', 'rpc:clear_gathering_poster', 'version', 1),
            v_person_id
        );
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.clear_gathering_poster(UUID)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.clear_gathering_poster(UUID) TO authenticated;
