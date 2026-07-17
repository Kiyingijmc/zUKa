-- Migration: fn_create_gathering_idempotency
-- Session: S048 (hosting-idempotency-client-key)
--
-- Capability: Add an idempotency client_key to create_gathering (Hosting
--             robustness A1). A dropped response + a re-tap must no longer create
--             a second gathering — a converged replay returns the existing id and
--             emits NO second GatheringCreated event (ADR-015).
--
-- Signature change ⇒ DROP + recreate (adding p_client_key makes a new overload;
--   CREATE OR REPLACE cannot change the argument list). Grants are re-asserted
--   after recreate — Postgres auto-grants EXECUTE to PUBLIC on a fresh function,
--   so the REVOKE FROM PUBLIC discipline must be redone (verified live via
--   has_function_privilege in s034).
--
-- DERIVED FROM THE LIVE FUNCTION BODY (pg_get_functiondef at build time), NOT
--   from any historical migration file (trap-9 / §4a). The only changes vs live:
--     (1) new trailing param p_client_key UUID (+ a NULL guard — a signature
--         cannot express NOT NULL);
--     (2) client_key added to the INSERT + an ON CONFLICT converge path;
--     (3) the GatheringCreated event now fires ONLY on the genuine first insert.
--   Everything else (auth/impersonation/duration guards, payload, metadata
--   version 3) is byte-preserved. s034 diffs live-before vs live-after to prove
--   only these hunks changed.
--
-- Authority:  Design spec 2026-07-16-hosting-robustness-design.md §2 (A1)
--             ADR-015 (append-only; event on first insert only, emitted on the
--                      success path — the rollback-trap rule holds)
--             Vol 13 (Gathering lifecycle)
--
-- Forward-only. No rollback migration.

DROP FUNCTION IF EXISTS public.create_gathering(
    uuid, uuid, text, timestamptz, timestamptz, text, text
);

CREATE FUNCTION public.create_gathering(
    p_organiser_id      uuid,
    p_venue_id          uuid,
    p_title             text,
    p_starts_at         timestamptz,
    p_ends_at           timestamptz,
    p_gathering_type    text,
    p_gathering_medium  text,
    p_client_key        uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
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

    -- Idempotency key is required (A1). A signature cannot express NOT NULL, so
    -- guard it here: without a key there is no converge target and a retry would
    -- silently double-create — the exact bug this closes.
    IF p_client_key IS NULL THEN
        RAISE EXCEPTION 'p_client_key is required (idempotency key)'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Duration guard (mirrors the table's gathering_ends_after_starts_chk with
    -- a readable message, rather than surfacing a raw constraint violation).
    IF p_ends_at <= p_starts_at THEN
        RAISE EXCEPTION 'p_ends_at % must be after p_starts_at %', p_ends_at, p_starts_at
            USING ERRCODE = 'check_violation';
    END IF;

    -- Idempotency (A1): the client mints one p_client_key per form-fill, stable
    -- across timeout retries. On the genuine first insert we create the row and
    -- append the event below; a converged replay (same organiser + key) hits the
    -- partial unique index, inserts nothing, and returns the existing id WITHOUT
    -- a second GatheringCreated event (ADR-015). There is no parent row to lock
    -- here, so ON CONFLICT is the sole race guard: a concurrent same-key caller
    -- BLOCKS on the unique index, then converges once the winner commits.
    INSERT INTO public.gathering (
        organiser_id,
        venue_id,
        title,
        starts_at,
        ends_at,
        gathering_type,
        gathering_medium,
        status,
        is_discoverable,
        client_key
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
        false,
        p_client_key
    )
    ON CONFLICT (organiser_id, client_key) WHERE client_key IS NOT NULL
        DO NOTHING
    RETURNING id INTO v_gathering_id;

    -- Converged replay: the row already existed for this (organiser, client_key).
    -- Return its id and emit NO second event.
    IF v_gathering_id IS NULL THEN
        SELECT id INTO v_gathering_id
          FROM public.gathering
         WHERE organiser_id = p_organiser_id
           AND client_key   = p_client_key;

        -- DO NOTHING fired, so a conflicting row exists — under READ COMMITTED
        -- (PostgREST's default) this re-SELECT takes a fresh snapshot and always
        -- finds it. Under REPEATABLE READ it could read an older snapshot and miss
        -- it. Raise rather than return NULL: a silent NULL surfaces three layers
        -- away as a Dart cast failure on `id as String`, with nothing to diagnose.
        IF v_gathering_id IS NULL THEN
            RAISE EXCEPTION
                'create_gathering: converge re-SELECT found no row for (organiser %, client_key %) after ON CONFLICT DO NOTHING — unexpected isolation level?',
                p_organiser_id, p_client_key
                USING ERRCODE = 'internal_error';
        END IF;

        RETURN v_gathering_id;
    END IF;

    -- Genuine first insert — append GatheringCreated in the same txn (Outbox /
    -- ADR-015). Emitted on the success path only; nothing raises after it.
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
$function$;

-- Re-assert grants after DROP+recreate. Supabase auto-grants EXECUTE to PUBLIC
-- (covers anon) on a fresh function; revoke that, then grant narrowly.
REVOKE EXECUTE ON FUNCTION public.create_gathering(
    uuid, uuid, text, timestamptz, timestamptz, text, text, uuid
) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_gathering(
    uuid, uuid, text, timestamptz, timestamptz, text, text, uuid
) TO authenticated;
