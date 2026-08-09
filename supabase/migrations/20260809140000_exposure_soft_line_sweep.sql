-- Migration: exposure_soft_line_sweep
-- Spec: 2026-08-08-exposure-capped-direct-settlement-design.md §5 (soft line).
-- Session: S093 Task 5 (soft-line sweep / circuit-breaker alert).
--
-- ADR-014 posture: the system FLAGS (appends an event), the founder ACTS. The
-- HARD ceiling needs no sweep — it is already enforced synchronously, inside
-- the same transaction as the mutation that would breach it, in
-- _register_gathering_exposure (go-live registration) and
-- _apply_paid_exposure_delta (post-go-live increases; see
-- 20260808120001_fn_exposure_cap_core.sql). This sweep exists only to
-- surface the SOFT line — a founder-facing early-warning threshold below the
-- hard ceiling — on a schedule, because nothing else observes it. It must
-- never disable, refuse or mutate anything; it only appends a domain event.
-- Cron precedent: 20260702100001_schedule_expire_pending_tickets_cron.sql
-- (naming, idempotent cron.schedule() usage, "runs as the migration role"
-- posture — a superuser-equivalent role that bypasses this function's own
-- REVOKE the same way it bypasses expire_pending_tickets').
--
-- Dedupe window: keyed on `recorded_at` (when the alert LANDED), not
-- `occurred_at` (when the fact occurred — both columns exist on
-- domain_events). This is a deliberate choice, not an oversight: the sweep
-- fires on a wall-clock schedule and the thing being throttled is "don't
-- write a second alert within a day of the last one landing", which is a
-- statement about write cadence, not about when the crossing happened. Do
-- not "fix" this to occurred_at.
--
-- recorded_by: domain_events.recorded_by is nullable (FK to person) — a
-- NULL is the correct system-actor value here, not a sentinel UUID. No
-- person row exists to attribute a cron-fired platform alert to.
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public._exposure_soft_line_sweep()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_live BIGINT;
    v_soft BIGINT;
BEGIN
    SELECT soft_ceiling_ugx INTO v_soft FROM public.platform_money_config WHERE id;
    v_live := public._platform_live_exposure_ugx();

    -- FLAG only: below (or at) the soft line, there is nothing to say.
    IF v_live <= v_soft THEN
        RETURN;
    END IF;

    -- At most one alert per rolling 24h window, keyed on recorded_at (see
    -- header). This is a read-then-insert on a non-unique predicate rather
    -- than a unique constraint: pg_cron runs this function serially on a
    -- single schedule (no concurrent invocations), so no unique index is
    -- needed to make the dedupe race-free in practice, and a constraint
    -- would be the wrong tool anyway — the window is time-relative, not a
    -- fixed key.
    IF EXISTS (
        SELECT 1 FROM public.domain_events
         WHERE event_type = 'PlatformExposureSoftLineCrossed'
           AND recorded_at > now() - interval '24 hours'
    ) THEN
        RETURN;
    END IF;

    -- Emit AFTER the state read, on a path that cannot RAISE past the
    -- insert: everything above this point is a SELECT/EXISTS, so there is
    -- no partial mutation for a later failure to roll back over.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    ) VALUES (
        'Platform', '00000000-0000-0000-0000-000000000000',
        'PlatformExposureSoftLineCrossed', 1,
        jsonb_build_object('live_exposure_ugx', v_live, 'soft_ceiling_ugx', v_soft),
        jsonb_build_object('source', 'cron:_exposure_soft_line_sweep', 'version', 1),
        NULL
    );
END;
$$;

-- Definer-internal only: four-grantee REVOKE, nothing granted back. pg_cron
-- invokes this as the owning (migration) role, which bypasses the REVOKE the
-- same way it bypasses every other guarded internal helper in this schema.
REVOKE EXECUTE ON FUNCTION public._exposure_soft_line_sweep() FROM PUBLIC, anon, authenticated, service_role;

-- Cron job naming in this project is HYPHENATED (expire-vendor-orders,
-- expire-pending-tickets, drain-notification-dispatch, invoke-send-sms,
-- invoke-send-fcm) — matching that precedent here rather than the
-- underscored name in the original spec draft.
SELECT cron.schedule(
    'exposure-soft-line-sweep',
    '15 * * * *',
    $cron$ SELECT public._exposure_soft_line_sweep(); $cron$
);
