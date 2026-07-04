-- =====================================================================
-- S013 · Fix 1 (W-S012-1 / R012-F2 / standing R006-F1) — shared PIN-attempt
--        velocity/lockout primitive for the offline-scanner PIN surface.
-- =====================================================================
-- Authority: Vol 14 Ch 6 (contextual-blind scanner) · Vol 14 Ch 8 (6-digit PIN)
--            ADR-014 (revocation is HUMAN — this is a time-boxed THROTTLE, never
--                     revocation; see the auto-clear note below)
--            ADR-015 (append-only Event Store — NOT used for throttle telemetry;
--                     see "why a dedicated table" below)
--            ADR-016 (Supabase-first — pure Postgres, no new dependency)
--            S010 reference pattern: pg_advisory_xact_lock + windowed COUNT
--              (20260702110001_fn_initiate_ticket_purchase_rate_limit.sql)
--
-- WHY THIS EXISTS
--   S012 shipped three PIN-gated anon RPCs (check_in_ticket,
--   download_scanner_manifest, sync_offline_scans) with NO metering. A 6-digit
--   PIN is a 10^6 space; download hands back the entire ticket_hashes[] authority
--   set on a correct guess (R012-F2). This primitive throttles wrong-PIN bursts.
--
-- THE ROLLBACK-TRAP CONSTRAINT (why the throttle looks the way it does)
--   The obvious design — "on wrong PIN, log the attempt then RAISE" — CANNOT
--   work on this stack. PostgREST runs each RPC in one transaction; a RAISE
--   aborts it and ROLLS BACK the very attempt row that was meant to accumulate
--   (ZUKA known-trap #3: INSERT-then-RAISE destroys the row). A durable,
--   cross-call failure counter therefore REQUIRES the wrong-PIN path to COMMIT,
--   i.e. NOT raise. The three RPCs consequently deny a wrong PIN by returning an
--   EMPTY result (which commits the recorded failure); only a LOCKOUT raises
--   (SQLSTATE ZK423). An autonomous-transaction alternative (dblink/pg_background)
--   would be a new dependency = an ADR, and is out of scope. Founder-confirmed
--   (S013 plan-gate, 2026-07-04).
--
-- ADR-014 — THIS IS A THROTTLE, NOT A REVOCATION
--   Lockout is purely "COUNT(failed attempts in the trailing window) >= N". When
--   the window rolls off, the count falls below N and access resumes with NO
--   human action and NO state mutation — no row is ever set to "disabled". The
--   scanner session itself is never touched. Systems flag; people revoke.
--
-- WHY A DEDICATED TABLE (not domain_events)
--   Brute-force probes are operational security TELEMETRY, not domain facts. The
--   append-only Event Store (ADR-015) must stay clean of high-volume probe noise
--   and must never be pruned; this table CAN be pruned by a future pg_cron sweep.
--   It stores only the throttle key + a timestamp — NO PIN, NO token, NO PII
--   (§4a: no PII in any at-rest security record).
--
-- Forward-only. No rollback migration.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Telemetry table — one row per recorded failed PIN attempt.
--   throttle_key = the protected resource being guessed against:
--     download / sync   -> scanner_session.id
--     check_in_ticket    -> gathering.id (the only key available before the PIN
--                           resolves a session; see the function migration)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.scanner_pin_attempt (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    throttle_key UUID        NOT NULL,
    attempted_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Windowed COUNT filters (throttle_key, attempted_at) — index it.
CREATE INDEX IF NOT EXISTS scanner_pin_attempt_key_time_idx
    ON public.scanner_pin_attempt (throttle_key, attempted_at);

COMMENT ON TABLE public.scanner_pin_attempt IS
    'Operational security telemetry (S013): one row per RECORDED failed operator '
    'PIN attempt. NOT the domain Event Store (ADR-015) — prunable, carries no PIN/'
    'token/PII. Backs the shared PIN velocity/lockout primitive. Time-boxed '
    'throttle, auto-clearing — never a revocation (ADR-014).';

-- Writes happen ONLY through the SECURITY DEFINER helpers below (owned by the
-- superuser role, which bypasses RLS). No client role touches this table.
ALTER TABLE public.scanner_pin_attempt ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scanner_pin_attempt FORCE  ROW LEVEL SECURITY;
REVOKE ALL ON public.scanner_pin_attempt FROM anon, authenticated;
-- No SELECT/INSERT policy: default-deny for every client role.

-- ---------------------------------------------------------------------
-- _pin_throttle_assert — RAISE ZK423 if the key is currently locked out.
--   Call at the top of each PIN RPC, AFTER confirming the protected resource
--   exists (real-key-only) and BEFORE validating the PIN.
--
--   Concurrency (S010 pattern): a transaction-scoped advisory lock keyed on the
--   throttle_key serialises concurrent attempts against the SAME key so the
--   windowed COUNT is not TOCTOU (a burst cannot all read count<N before any of
--   them commits its failure row). Different keys never contend. Auto-released
--   at transaction end.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._pin_throttle_assert(
    p_key    UUID,
    p_max    INT,
    p_window INTERVAL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_recent INT;
BEGIN
    -- Serialise same-key attempt accounting (S010). 'pin_throttle:' namespaces
    -- the advisory-lock space away from any other advisory-lock use.
    PERFORM pg_advisory_xact_lock(hashtext('pin_throttle:' || p_key::text));

    SELECT count(*) INTO v_recent
      FROM public.scanner_pin_attempt
     WHERE throttle_key = p_key
       AND attempted_at > now() - p_window;

    IF v_recent >= p_max THEN
        -- Distinct SQLSTATE (HTTP-423-Locked-flavoured, distinct from S010's
        -- ZK429 velocity code) so the client can render "locked, try again
        -- shortly". Auto-clears when the window rolls off (ADR-014).
        RAISE EXCEPTION 'Too many failed operator-PIN attempts — locked for a short window'
            USING ERRCODE = 'ZK423';
    END IF;
END;
$function$;

-- ---------------------------------------------------------------------
-- _pin_throttle_note_failure — append one failed-attempt row (commits with the
--   caller's normal, non-raising return; that is the whole point — see the
--   rollback-trap note above). Call ONLY when a real protected resource exists
--   and the PIN was wrong (real-key-only: random-key spray writes nothing).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._pin_throttle_note_failure(
    p_key UUID
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    INSERT INTO public.scanner_pin_attempt (throttle_key) VALUES (p_key);
END;
$function$;

-- Internal helpers — no client role may call them directly.
REVOKE EXECUTE ON FUNCTION public._pin_throttle_assert(UUID, INT, INTERVAL) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public._pin_throttle_note_failure(UUID)          FROM PUBLIC, anon, authenticated;
