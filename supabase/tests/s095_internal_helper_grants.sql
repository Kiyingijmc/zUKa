-- S095 (internal helper grant posture) — verification suite
--
-- Authority: docs/architecture/MIGRATION_GRANT_CONVENTION.md (four-grantee REVOKE)
-- Found by:  the ADR-039 contract baseline, which listed four `_`-prefixed
--            internals on the client-reachable surface.
--
-- ── THE POINT OF THIS SUITE ─────────────────────────────────────────────────
-- Four `_`-prefixed helpers appeared on the client contract. A blanket "lock
-- down all internals" would have been WRONG and would have broken the vendor
-- console. They split two ways, and this suite pins BOTH halves:
--
--   _tier_is_open                        -> locked (no client EXECUTE)
--   _vendor_company_ids_for_caller       -> MUST KEEP authenticated EXECUTE
--   _vendor_company_ids_owned_by_caller  -> MUST KEEP authenticated EXECUTE
--   _vendor_team_ids_for_caller          -> MUST KEEP authenticated EXECUTE
--
-- WHY THE THREE VENDOR HELPERS KEEP THEIR GRANT
--   They are called INSIDE 11 RLS policies, on 10 tables that authenticated can
--   read through column-scoped grants (RLS is on AND FORCED on all of them).
--   An RLS policy expression is evaluated with the QUERYING ROLE's privileges,
--   so revoking authenticated's EXECUTE does not merely hide a function — it
--   makes every one of those reads fail:
--
--       ERROR: permission denied for function _vendor_company_ids_for_caller
--
--   That was measured, not assumed: with the grant, `SET ROLE authenticated;
--   SELECT count(*) FROM public.menu_template;` returns cleanly; with it revoked
--   in a rolled-back transaction, it raises the error above. Section [3] keeps
--   that measurement running.
--
--   This is the same family as the column-grant trap already on the record: a
--   missing privilege inside a policy subquery surfaces as a failed or empty
--   read, not as an obvious permission problem at the call site.
--
-- WHY _tier_is_open DOES NOT
--   No RLS policy references it, and every caller (_issue_pending_ticket,
--   claim_free_ticket, list_open_vendor_tiers) is SECURITY DEFINER, so the
--   privilege check lands on the OWNER, not the client. Revoking it from
--   authenticated leaves those callers working — measured in section [4].
--   It is a pure predicate over four caller-supplied scalars; it reads nothing
--   and leaked nothing. Removing it is surface reduction, not an incident fix.
--
-- Single transaction; a RAISE aborts the run non-zero and nothing persists.
\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE v_a BOOL; v_u BOOL; v_s BOOL;
BEGIN
    -- ── [1] _tier_is_open is locked to no client role ────────────────────────
    SELECT has_function_privilege('anon',         'public._tier_is_open(boolean,integer,integer,text)','EXECUTE'),
           has_function_privilege('authenticated','public._tier_is_open(boolean,integer,integer,text)','EXECUTE'),
           has_function_privilege('service_role', 'public._tier_is_open(boolean,integer,integer,text)','EXECUTE')
      INTO v_a, v_u, v_s;
    IF v_a OR v_u OR v_s THEN
        RAISE EXCEPTION '[FAIL][1] _tier_is_open still holds client EXECUTE (anon=% authenticated=% service_role=%)', v_a, v_u, v_s;
    END IF;
    RAISE NOTICE '[PASS][1] _tier_is_open holds no EXECUTE for anon/authenticated/service_role';
END $$;

DO $$
DECLARE r RECORD; v_missing TEXT := '';
BEGIN
    -- ── [2] the three vendor helpers KEEP authenticated, and ONLY authenticated ──
    -- A regression guard pointing the OPPOSITE way to [1]. A future "lock down
    -- the internals" sweep that revokes these would break 11 RLS policies and
    -- take the vendor console down; this fails first and says why.
    FOR r IN
        SELECT fn,
               has_function_privilege('anon',         fn,'EXECUTE') AS a,
               has_function_privilege('authenticated',fn,'EXECUTE') AS u,
               has_function_privilege('service_role', fn,'EXECUTE') AS s
          FROM (VALUES ('public._vendor_company_ids_for_caller()'),
                       ('public._vendor_company_ids_owned_by_caller()'),
                       ('public._vendor_team_ids_for_caller()')) t(fn)
    LOOP
        IF NOT r.u THEN
            v_missing := v_missing || r.fn || ' (authenticated EXECUTE REVOKED — this breaks its RLS policies), ';
        END IF;
        IF r.a OR r.s THEN
            v_missing := v_missing || r.fn || ' (unexpected anon/service_role grant), ';
        END IF;
    END LOOP;
    IF v_missing <> '' THEN
        RAISE EXCEPTION '[FAIL][2] vendor helper grant posture wrong: %', v_missing;
    END IF;
    RAISE NOTICE '[PASS][2] all three vendor helpers hold authenticated EXECUTE and nothing else — their 11 RLS policies can evaluate';
END $$;

-- ── [3] BEHAVIOURAL: an RLS-policy read that calls a vendor helper still works ─
-- This is the assertion that would actually have caught a wrong revoke. The read
-- runs AS authenticated; if the helper were not executable by that role the
-- policy would raise "permission denied for function" and ON_ERROR_STOP would
-- fail the suite here. Row count is irrelevant — completing without error is
-- the proof.
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO '5c095000-0000-4000-8000-00000000c095';
SELECT count(*) AS menu_template_readable FROM public.menu_template;
SELECT count(*) AS vendor_order_readable  FROM public.vendor_order;

-- ── [4] BEHAVIOURAL: a SECURITY DEFINER caller still reaches _tier_is_open ────
-- list_open_vendor_tiers is DEFINER and calls _tier_is_open. With [1]'s revoke
-- in force, this proves the privilege check lands on the owner, not the client.
SELECT count(*) AS definer_caller_ok
  FROM public.list_open_vendor_tiers('00000000-0000-4000-8000-000000000000'::uuid);
RESET ROLE;

DO $$
BEGIN
    RAISE NOTICE '[PASS][3] authenticated read through vendor-helper RLS policies completed without error';
    RAISE NOTICE '[PASS][4] SECURITY DEFINER caller reached _tier_is_open with the client grant revoked';
END $$;

ROLLBACK;
\echo '--- s095 suite complete (transaction rolled back; no test data persisted) ---'
