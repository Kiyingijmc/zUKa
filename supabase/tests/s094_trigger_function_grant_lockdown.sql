-- S094 (trigger-function grant lockdown) — verification suite
--
-- Authority: docs/architecture/MIGRATION_GRANT_CONVENTION.md (four-grantee REVOKE)
-- Found by:  ADR-039 contract baseline (supabase/tests/contract_baseline.txt)
--
-- WHY THIS EXISTS
--   Supabase's baseline default privileges GRANT EXECUTE on every newly created
--   public function to anon, authenticated and service_role. Four trigger
--   functions were created without the four-grantee REVOKE and so carried client
--   EXECUTE: set_updated_at, domain_events_append_only,
--   commission_debt_ledger_append_only, resource_template_sync_credential_flag.
--
--   This was NOT exploitable. PostgreSQL refuses a direct call to any
--   `RETURNS trigger` function — "trigger functions can only be called as
--   triggers" — so the grant bought a caller nothing. It was drift from the
--   convention, and it put four surfaces on the client contract that had no
--   business being there. Locking them moves the refusal one step earlier, from
--   a type check to a privilege check, which is where it belongs.
--
--   Trigger functions need NO execute grant to fire: the trigger machinery does
--   not check EXECUTE against the statement's caller. Three trigger functions in
--   this schema were already locked (_mint_admit_code, gathering_tier_stamp_class,
--   _commission_debt_ledger_recompute_fee_cleared) and fire correctly — that is
--   the in-repo proof, and section [2]-[4] below re-proves it behaviourally.
--
-- Single transaction; a RAISE aborts the run non-zero and nothing persists.
-- Assertions ENFORCE (they raise); [PASS] lines are informational.
\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
    v_leaks TEXT;
    v_n     INT;
BEGIN
    -- ── [1] THE INVARIANT, stated generically ────────────────────────────────
    -- Deliberately NOT a list of the four known offenders. A named list would go
    -- stale the moment someone adds a trigger function, and the whole point is
    -- that the auto-grant fires on CREATE for every new function. Any public
    -- trigger function reachable by a client role fails this.
    --
    -- Testing the three client roles is sufficient to also prove there is no
    -- grant to PUBLIC: a PUBLIC grant would necessarily show up as EXECUTE for
    -- anon/authenticated/service_role, since every role inherits PUBLIC.
    SELECT string_agg(
               p.proname || ' [' ||
               concat_ws(',',
                   CASE WHEN has_function_privilege('anon',         p.oid,'EXECUTE') THEN 'anon' END,
                   CASE WHEN has_function_privilege('authenticated',p.oid,'EXECUTE') THEN 'authenticated' END,
                   CASE WHEN has_function_privilege('service_role', p.oid,'EXECUTE') THEN 'service_role' END
               ) || ']', ', ' ORDER BY p.proname)
      INTO v_leaks
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.prorettype = 'trigger'::regtype
       AND (has_function_privilege('anon',          p.oid, 'EXECUTE')
         OR has_function_privilege('authenticated', p.oid, 'EXECUTE')
         OR has_function_privilege('service_role',  p.oid, 'EXECUTE'));

    IF v_leaks IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][1] public trigger function(s) hold client EXECUTE: %. Apply the four-grantee REVOKE (MIGRATION_GRANT_CONVENTION.md)', v_leaks;
    END IF;

    SELECT count(*) INTO v_n
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.prorettype = 'trigger'::regtype;
    RAISE NOTICE '[PASS][1] all % public trigger functions hold NO EXECUTE for anon/authenticated/service_role (and therefore none via PUBLIC)', v_n;
END $$;

-- ── [2] set_updated_at still fires after the revoke ─────────────────────────
-- The behavioural half. Revoking a grant that the trigger machinery never
-- consulted must be a no-op at runtime; this proves it rather than asserting it.
-- NOTE ON METHOD: set_updated_at does `NEW.updated_at = now()`, and now() is
-- TRANSACTION-stable. So "insert, update, assert the timestamp advanced" can
-- never pass inside one transaction — both reads return the same instant. That
-- naive test was written first here and failed, looking exactly like "the
-- revoke broke the trigger". It had not; the assertion was wrong.
--
-- The sound proof is to write a deliberately WRONG updated_at and show the
-- trigger overwrites it. If the trigger did not fire, the bogus value survives.
DO $$
DECLARE
    v_id    UUID := '5c094000-0000-4000-8000-00000000c094';
    v_bogus CONSTANT TIMESTAMPTZ := '2000-01-01 00:00:00+00';
    v_after TIMESTAMPTZ;
BEGIN
    INSERT INTO public.venue (id, name, slug, is_active)
    VALUES (v_id, 'S094 Trigger Venue', 's094-trigger-venue', true);

    UPDATE public.venue
       SET name = 'S094 Trigger Venue (renamed)',
           updated_at = v_bogus                      -- the trigger must clobber this
     WHERE id = v_id;

    SELECT updated_at INTO v_after FROM public.venue WHERE id = v_id;

    IF v_after IS NULL OR v_after = v_bogus THEN
        RAISE EXCEPTION '[FAIL][2] set_updated_at did NOT fire — the bogus updated_at (%) survived the UPDATE', v_bogus;
    END IF;
    IF v_after <> now() THEN
        RAISE EXCEPTION '[FAIL][2] updated_at is % — expected now() (%)', v_after, now();
    END IF;
    RAISE NOTICE '[PASS][2] set_updated_at fires with zero EXECUTE grants — it overwrote a bogus updated_at with now()';
END $$;

-- ── [3] domain_events append-only still enforced (ADR-015) ──────────────────
-- TRUNCATE is used deliberately: it is a STATEMENT-level trigger, so it fires
-- on an empty table and needs no fixture row. A row-level UPDATE/DELETE test
-- against zero rows would fire nothing and pass vacuously.
DO $$
BEGIN
    BEGIN
        TRUNCATE public.domain_events;
        RAISE EXCEPTION '[FAIL][3] TRUNCATE on domain_events was ACCEPTED — append-only (ADR-015) is not enforced';
    EXCEPTION WHEN raise_exception THEN
        IF position('append-only' IN SQLERRM) = 0 THEN RAISE; END IF;
        RAISE NOTICE '[PASS][3] domain_events_append_only fires with zero EXECUTE grants — TRUNCATE refused (ADR-015)';
    END;
END $$;

-- ── [4] commission_debt_ledger append-only still enforced ───────────────────
DO $$
BEGIN
    BEGIN
        TRUNCATE public.commission_debt_ledger;
        RAISE EXCEPTION '[FAIL][4] TRUNCATE on commission_debt_ledger was ACCEPTED — append-only is not enforced';
    EXCEPTION WHEN raise_exception THEN
        IF position('append-only' IN SQLERRM) = 0 THEN RAISE; END IF;
        RAISE NOTICE '[PASS][4] commission_debt_ledger_append_only fires with zero EXECUTE grants — TRUNCATE refused';
    END;
END $$;

-- ── [5] every trigger is still ATTACHED and ENABLED ─────────────────────────
-- Guards the other way a "lockdown" could silently break things: a migration
-- that dropped and recreated a function would take its triggers with it.
-- resource_template_sync_credential_flag has no cheap behavioural fixture, so
-- wiring is asserted for all four by trigger count + enabled state.
DO $$
DECLARE r RECORD;
BEGIN
    FOR r IN
        SELECT p.proname, count(*) AS n,
               count(*) FILTER (WHERE t.tgenabled <> 'O') AS disabled
          FROM pg_proc p
          JOIN pg_namespace n ON n.oid = p.pronamespace
          LEFT JOIN pg_trigger t ON t.tgfoid = p.oid AND NOT t.tgisinternal
         WHERE n.nspname = 'public'
           AND p.proname IN ('set_updated_at','domain_events_append_only',
                             'commission_debt_ledger_append_only',
                             'resource_template_sync_credential_flag')
         GROUP BY p.proname
    LOOP
        IF r.n = 0 THEN
            RAISE EXCEPTION '[FAIL][5] % has no attached triggers — the lockdown dropped its wiring', r.proname;
        END IF;
        IF r.disabled > 0 THEN
            RAISE EXCEPTION '[FAIL][5] % has % disabled trigger(s)', r.proname, r.disabled;
        END IF;
    END LOOP;
    RAISE NOTICE '[PASS][5] all four formerly-leaking trigger functions remain attached and enabled';
END $$;

ROLLBACK;
\echo '--- s094 suite complete (transaction rolled back; no test data persisted) ---'
