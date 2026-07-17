-- Migration: fn_device_token_rpcs
-- Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
-- Capability: the client-facing SECURITY DEFINER RPCs that let the Flutter app
--   register / unregister its FCM device token. register is an idempotent upsert
--   keyed on the token with a per-person cap (abuse control); unregister is a
--   hard-delete scoped to the caller's own token (DPPA erasure).
-- DRL target: 0.
--
-- ── SECURITY MODEL (schema_change gate — zuka-security review) ───────────────────
--   * Both functions are SECURITY DEFINER (owner postgres) so writes bypass the
--     owner-only RLS on person_device_token; the auth binding below is the trust
--     boundary, NOT a client-supplied person_id.
--   * IDENTITY BINDING (trap 2): the owner is derived from auth.uid() via the
--     person lookup — NEVER current_user (the function owner) and NEVER a caller
--     argument. A caller can only ever touch its OWN device rows.
--   * Auto-grant (trap 1): Supabase grants EXECUTE to PUBLIC/anon on new public
--     functions. Each is REVOKEd FROM PUBLIC, anon and GRANTed to authenticated
--     only — a device token belongs to a signed-in Person, never an anon visitor.
--     Effective ACL (authenticated=t, anon=f) is proven in the s049 suite.
--   * ABUSE CONTROL (per-person cap): a caller cannot inflate the fan-out or the
--     table by registering unbounded tokens — c_max_tokens_per_person (5) rows are
--     kept, oldest-by-last_seen evicted (hard-delete). The cap is echoed into the
--     Flutter RPC contract so the client designs around it (RS029-F3).
--
-- Authority: fn_register_person.sql (auth-bind + REVOKE idiom) · rls_ticket.sql
--   (person.id from auth.uid()) · DPPA §9/§10 (hard-delete erasure) · trap 1/2.
-- Forward-only. No rollback migration.

-- ── register_device_token — idempotent upsert + per-person cap ───────────────────
CREATE OR REPLACE FUNCTION public.register_device_token(
    p_token    TEXT,
    p_platform TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    -- Abuse control: keep at most N devices per Person (oldest-by-last_seen
    -- evicted). ~5 covers phone + tablet + web with headroom.
    c_max_tokens_per_person CONSTANT INTEGER := 5;
    v_uid       UUID;
    v_person_id UUID;
    v_token     TEXT;
    v_id        UUID;
BEGIN
    -- 1. Auth guard.
    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to register a device token'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- 2. Resolve the caller's Person (must be provisioned via register_person).
    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_uid;
    IF v_person_id IS NULL THEN
        RAISE EXCEPTION 'No Person for the authenticated account — register first'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- 3. Validation (zero-trust of client — the RPC is directly callable).
    v_token := btrim(coalesce(p_token, ''));
    IF v_token = '' THEN
        RAISE EXCEPTION 'A device token is required'
            USING ERRCODE = 'check_violation';
    END IF;
    IF char_length(v_token) > 4096 THEN
        RAISE EXCEPTION 'Device token is too long' USING ERRCODE = 'check_violation';
    END IF;
    IF p_platform IS NULL OR p_platform NOT IN ('android','ios','web') THEN
        RAISE EXCEPTION 'platform must be one of android|ios|web'
            USING ERRCODE = 'check_violation';
    END IF;

    -- 4. Idempotent upsert keyed on the token. A token that re-registers (same
    --    device re-launch, or a device handed to another account) re-points to the
    --    current caller and refreshes last_seen — never a duplicate row.
    --    last_seen_at uses clock_timestamp() (NOT now()) so the LRU cap below can
    --    order same-transaction re-registrations by real wall-clock arrival.
    INSERT INTO public.person_device_token (person_id, fcm_token, platform, last_seen_at)
    VALUES (v_person_id, v_token, p_platform, clock_timestamp())
    ON CONFLICT (fcm_token) DO UPDATE
        SET person_id    = excluded.person_id,
            platform     = excluded.platform,
            last_seen_at = clock_timestamp()
    RETURNING id INTO v_id;

    -- 5. Per-person cap (abuse control): keep the N most-recently-seen; hard-delete
    --    the rest. Bound by last_seen_at so an active device is never evicted.
    DELETE FROM public.person_device_token
     WHERE person_id = v_person_id
       AND id NOT IN (
             SELECT id FROM public.person_device_token
              WHERE person_id = v_person_id
              ORDER BY last_seen_at DESC, id
              LIMIT c_max_tokens_per_person
           );

    RETURN v_id;
END;
$$;

-- ── unregister_device_token — hard-delete the caller's own token (DPPA erasure) ──
-- Scoped to the caller's Person so one account can never delete another's token.
-- Returns true iff a row was removed (idempotent: a second call returns false).
CREATE OR REPLACE FUNCTION public.unregister_device_token(p_token TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid       UUID;
    v_person_id UUID;
    v_deleted   INTEGER;
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to unregister a device token'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_uid;
    IF v_person_id IS NULL THEN
        RETURN false;   -- no Person → nothing this caller could own
    END IF;

    DELETE FROM public.person_device_token
     WHERE fcm_token = btrim(coalesce(p_token, ''))
       AND person_id = v_person_id;
    GET DIAGNOSTICS v_deleted = ROW_COUNT;

    RETURN v_deleted > 0;
END;
$$;

-- ── Grants (trap 1: revoke the auto-grant, then grant the minimum) ───────────────
-- Target effective ACL: authenticated=true, anon=false (proven via
-- has_function_privilege in s049). anon inherits EXECUTE via PUBLIC, so revoke
-- PUBLIC *and* anon (the register_person lesson).
REVOKE EXECUTE ON FUNCTION public.register_device_token(TEXT, TEXT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.register_device_token(TEXT, TEXT) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.unregister_device_token(TEXT)     FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.unregister_device_token(TEXT)     TO authenticated;
