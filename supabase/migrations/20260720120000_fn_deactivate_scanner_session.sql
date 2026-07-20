-- Migration: fn_deactivate_scanner_session
-- Session: S070 (scanner-session-deactivate-rpc)
-- Parent: 20260630170000_scanner_session.sql (create_scanner_session + the table);
--         pattern precedent 20260717120003_fn_deactivate_venue.sql (S051).
-- Authority: ADR-014 (revocation is human — the owning organiser acts; this adds
--            no auto-revoke). ADR-015 (append-only Event Store — ScannerSessionDeactivated
--            appends after the durable UPDATE). Vol 14 Ch6/Ch8 (Scanner Session Binding).
--            Design: ZUKA_DESIGN_LIVING_DOC.md §10.11 (NAMED M0 SECURITY DEPENDENCY).
--
-- WHY: is_active / expires_at exist on scanner_session (20260630170000:41-43) but
--   NOTHING toggled them — a leaked code+PIN could not be revoked mid-event. This
--   is the leak-response control the security gate named at M0. Once a session is
--   deactivated, check_in_ticket / download_scanner_manifest / sync_offline_scans
--   all already resolve on `is_active = true`, so its PIN silently stops working
--   (their existing "wrong PIN" empty-result path — no code change there).
--   Composed with create_scanner_session, this ALSO delivers PIN rotation for free:
--   deactivate the old session, then create a fresh one with a new PIN (the
--   active-PIN-uniqueness check of RS061-F2 no longer sees the retired session).
--
-- GUARDS:
--   * operator-only — scanner_session.operator_person_id must equal the caller's
--     Person (auth.uid()-bound — trap #2, never current_user which is the definer/
--     owner). A MISSING row and a NON-OWNER row are treated IDENTICALLY: both RAISE
--     insufficient_privilege, never no_data_found. This is deliberate non-disclosure
--     — the same posture the table's REVOKE ALL + default-deny RLS take (a caller
--     must not learn whether a session id exists just by probing this RPC).
--   * FOR UPDATE — the row is locked before the ownership check + the update so the
--     read-check-write is atomic against a concurrent call on the same session.
--   * is_active only — no other column is touched; expires_at and the row itself are
--     retained (offline_scan_log / manifest rows still reference the session id).
--
-- IDEMPOTENT: an already-inactive session returns true as a no-op and emits NO
--   second event — a repeat call must not duplicate ScannerSessionDeactivated.
--
-- ROLLBACK-TRAP (ADR-015 / trap #3): ScannerSessionDeactivated is appended AFTER the
--   UPDATE succeeds and ONLY on the success path — a denied call RAISEs before it and
--   emits nothing; an idempotent no-op returns before it.
--
-- Traps: #1 (REVOKE FROM PUBLIC), #2 (auth.uid()), #3 (event-after-row).
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.deactivate_scanner_session(
    p_session_id  UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    v_caller_uid   UUID;
    v_person_id    UUID;
    v_owner_id     UUID;
    v_gathering_id UUID;
    v_is_active    BOOLEAN;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to deactivate a scanner session'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Lock the session row: the ownership check + the deactivate must be atomic
    -- against a concurrent deactivate/create on the same session.
    SELECT operator_person_id, gathering_id, is_active
      INTO v_owner_id, v_gathering_id, v_is_active
      FROM public.scanner_session
     WHERE id = p_session_id
       FOR UPDATE;

    -- Non-disclosure: a missing session and a non-owned session are indistinguishable
    -- to the caller — both raise insufficient_privilege (never no_data_found). A caller
    -- must not learn a session id exists by probing this RPC. operator_person_id is
    -- NOT NULL on every real row, so a found row always has a comparable owner.
    IF NOT FOUND OR v_owner_id <> v_person_id THEN
        RAISE EXCEPTION 'Only the scanner session operator may deactivate it'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Idempotent: already-inactive is a no-op success (no duplicate event).
    IF v_is_active = false THEN
        RETURN true;
    END IF;

    UPDATE public.scanner_session
       SET is_active = false
     WHERE id = p_session_id;

    -- Append ScannerSessionDeactivated AFTER the row change is durable (ADR-015 /
    -- rollback-trap). Mirrors the ScannerSessionCreated aggregate/shape.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'ScannerSession',
        p_session_id,
        'ScannerSessionDeactivated',
        1,
        jsonb_build_object(
            'session_id',         p_session_id,
            'gathering_id',       v_gathering_id,
            'operator_person_id', v_person_id
        ),
        jsonb_build_object('source', 'rpc:deactivate_scanner_session', 'version', 1),
        v_person_id
    );

    RETURN true;
END;
$$;

-- S005 privilege trap: Supabase auto-grants EXECUTE to PUBLIC (incl. anon) on every
-- new public-schema function. deactivate_scanner_session is organiser/operator-only —
-- REVOKE FROM PUBLIC (covers all roles incl. anon) then GRANT authenticated only.
REVOKE EXECUTE ON FUNCTION public.deactivate_scanner_session(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.deactivate_scanner_session(UUID) TO authenticated;
