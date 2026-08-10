-- Internal helper grant lockdown — _tier_is_open only.
--
-- Authority: docs/architecture/MIGRATION_GRANT_CONVENTION.md (four-grantee REVOKE)
-- Verified by: supabase/tests/s095_internal_helper_grants.sql
-- Found by:  the ADR-039 client-contract baseline, which listed four
--            `_`-prefixed internals on the client-reachable surface.
--
-- ── SCOPE: ONE OF FOUR. THE OTHER THREE ARE DELIBERATELY LEFT ALONE ─────────
-- The baseline flagged four `_`-prefixed helpers as reachable by authenticated:
--
--     _tier_is_open                        <- revoked here
--     _vendor_company_ids_for_caller       <- KEPT, and must be
--     _vendor_company_ids_owned_by_caller  <- KEPT, and must be
--     _vendor_team_ids_for_caller          <- KEPT, and must be
--
-- The three vendor helpers are called INSIDE 11 RLS policies covering 10 tables
-- that authenticated reads through column-scoped grants (RLS on AND FORCED).
-- An RLS policy expression is evaluated with the QUERYING ROLE's privileges, so
-- revoking authenticated's EXECUTE would not hide them — it would break every
-- one of those reads with
--
--     ERROR: permission denied for function _vendor_company_ids_for_caller
--
-- measured directly in a rolled-back transaction before writing this migration.
-- Their grant is load-bearing. s095 [2] and [3] pin that in the OPPOSITE
-- direction, so a future "lock down the internals" sweep fails loudly instead
-- of taking the vendor console down.
--
-- ── WHY _tier_is_open IS DIFFERENT ──────────────────────────────────────────
-- No RLS policy references it, and all three callers are SECURITY DEFINER
-- (_issue_pending_ticket, claim_free_ticket, list_open_vendor_tiers), so the
-- EXECUTE check lands on the OWNER, not the client. Measured: with the grant
-- revoked in a rolled-back transaction, list_open_vendor_tiers still returns
-- normally as authenticated.
--
-- Severity is low by design — it is a pure predicate over four caller-supplied
-- scalars (is_active, capacity, tickets_sold, gathering_status). It reads no
-- table and leaked no data; a caller learns only what it already told the
-- function. This is client-surface reduction, not an incident fix.
--
-- Forward-only. No rollback migration.

-- Idempotent: REVOKE of a privilege not held is a no-op.
REVOKE EXECUTE ON FUNCTION public._tier_is_open(boolean, integer, integer, text)
    FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON FUNCTION public._tier_is_open(boolean, integer, integer, text) IS
    'Internal tier-open predicate. Zero client EXECUTE grants by design '
    '(20260810110000): every caller is SECURITY DEFINER, so the privilege check '
    'lands on the owner. Do not grant to a client role.';

-- Assert the split held, both ways, in the same transaction that made the change.
DO $$
DECLARE v_open BOOL; v_bad TEXT := '';
BEGIN
    SELECT has_function_privilege('anon',         'public._tier_is_open(boolean,integer,integer,text)','EXECUTE')
        OR has_function_privilege('authenticated','public._tier_is_open(boolean,integer,integer,text)','EXECUTE')
        OR has_function_privilege('service_role', 'public._tier_is_open(boolean,integer,integer,text)','EXECUTE')
      INTO v_open;
    IF v_open THEN
        RAISE EXCEPTION '_tier_is_open still holds client EXECUTE after the revoke';
    END IF;

    -- The other direction: the vendor helpers MUST still be callable by
    -- authenticated or their RLS policies cannot evaluate.
    IF NOT has_function_privilege('authenticated','public._vendor_company_ids_for_caller()','EXECUTE')
    OR NOT has_function_privilege('authenticated','public._vendor_company_ids_owned_by_caller()','EXECUTE')
    OR NOT has_function_privilege('authenticated','public._vendor_team_ids_for_caller()','EXECUTE') THEN
        RAISE EXCEPTION
            'a vendor id helper lost authenticated EXECUTE — 11 RLS policies across the '
            'vendor tables can no longer evaluate. Restore the grant.';
    END IF;
END $$;
