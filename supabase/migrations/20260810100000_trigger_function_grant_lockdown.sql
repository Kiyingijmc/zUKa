-- Trigger-function grant lockdown — the four-grantee REVOKE applied to the four
-- public trigger functions that were created without it.
--
-- Authority: docs/architecture/MIGRATION_GRANT_CONVENTION.md (ratified S050)
-- Verified by: supabase/tests/s094_trigger_function_grant_lockdown.sql
-- Found by:  the ADR-039 client-contract baseline (supabase/tests/contract_baseline.txt),
--            which listed all four on the client-reachable surface.
--
-- ── WHAT WAS WRONG ───────────────────────────────────────────────────────────
-- Supabase's baseline default privileges GRANT EXECUTE on every newly created
-- public function to anon, authenticated AND service_role, as explicit per-role
-- grants applied at CREATE FUNCTION time. These four trigger functions never
-- received the four-grantee REVOKE, so they carried EXECUTE for all three
-- client roles:
--
--     set_updated_at                          (12 triggers)
--     domain_events_append_only               (3 triggers, ADR-015)
--     commission_debt_ledger_append_only      (3 triggers)
--     resource_template_sync_credential_flag  (1 trigger)
--
-- ── WHAT IT WAS *NOT* ────────────────────────────────────────────────────────
-- Not exploitable. PostgreSQL refuses a direct call to any RETURNS trigger
-- function regardless of privilege:
--
--     SET ROLE authenticated; SELECT public.set_updated_at();
--     ERROR:  trigger functions can only be called as triggers
--
-- So no caller could do anything with the grant. This is hygiene and
-- defence-in-depth, not an incident: it removes four surfaces that never
-- belonged on the client contract, and moves the refusal from a type check to a
-- privilege check (a locked trigger function answers "permission denied for
-- function" instead, which fails earlier and reads correctly in an audit).
--
-- ── WHY NO GRANT BACK ────────────────────────────────────────────────────────
-- Trigger functions need NO EXECUTE grant to fire — the trigger machinery does
-- not check EXECUTE against the statement's caller. This is not a claim taken on
-- faith: three trigger functions in this very schema were already locked to zero
-- grants and fire correctly in production paths —
--     _mint_admit_code                              (20260727120000)
--     gathering_tier_stamp_class                    (20260725100001)
--     _commission_debt_ledger_recompute_fee_cleared (20260705100001)
-- and s094 [2]-[4] re-prove it behaviourally after this migration: set_updated_at
-- still advances updated_at, and both append-only guards still refuse TRUNCATE.
--
-- Forward-only. No rollback migration.

-- Idempotent: REVOKE of a privilege not held is a no-op, so a re-apply is safe.
REVOKE EXECUTE ON FUNCTION public.set_updated_at()
    FROM PUBLIC, anon, authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.domain_events_append_only()
    FROM PUBLIC, anon, authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.commission_debt_ledger_append_only()
    FROM PUBLIC, anon, authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.resource_template_sync_credential_flag()
    FROM PUBLIC, anon, authenticated, service_role;

-- Fail loudly here rather than leaving the leak to be re-found later: if any
-- public trigger function still holds client EXECUTE after the statements above,
-- a new one has been added without the convention and this migration is no
-- longer sufficient.
DO $$
DECLARE v_leaks TEXT;
BEGIN
    SELECT string_agg(p.proname, ', ' ORDER BY p.proname) INTO v_leaks
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.prorettype = 'trigger'::regtype
       AND (has_function_privilege('anon',          p.oid, 'EXECUTE')
         OR has_function_privilege('authenticated', p.oid, 'EXECUTE')
         OR has_function_privilege('service_role',  p.oid, 'EXECUTE'));
    IF v_leaks IS NOT NULL THEN
        RAISE EXCEPTION
            'public trigger function(s) still hold client EXECUTE after lockdown: %. '
            'Add the four-grantee REVOKE for them (MIGRATION_GRANT_CONVENTION.md).', v_leaks;
    END IF;
END $$;

COMMENT ON FUNCTION public.set_updated_at() IS
    'Trigger function. Zero EXECUTE grants by design (20260810100000): trigger '
    'functions fire without the caller holding EXECUTE. Do not grant.';
