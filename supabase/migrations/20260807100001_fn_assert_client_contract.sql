-- Migration: fn_assert_client_contract
-- Spec: docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md §3.5
-- ORR §2.1. The N-1 guard. ZK426 reads as HTTP 426 Upgrade Required.
--
-- WHY A HEADER AND NOT AN RPC PARAMETER: adding p_client_version to each
-- guarded RPC would change every signature, forcing DROP+recreate, which
-- destroys exact-signature grants and test teeth — precisely the class of
-- breakage this guard exists to prevent. The control must not be the hazard.
--
-- THIS IS A COMPATIBILITY CONTROL, NOT AN AUTHENTICATION ONE. The header is
-- client-supplied and spoofable. Spoofing a NEWER contract only re-exposes the
-- caller to the incompatibility it was being protected from; it grants nothing.
-- Authorisation remains RLS's job.

CREATE OR REPLACE FUNCTION public._caller_client_contract()
RETURNS INTEGER
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_raw TEXT;
BEGIN
    -- Absent, blank, malformed, or non-JSON all mean "older than anything we
    -- know", which is 0. A client that sends garbage must be REFUSED, never
    -- 500 — so the ::json cast is wrapped, not trusted.
    BEGIN
        v_raw := nullif(
            current_setting('request.headers', true)::json ->> 'x-zuka-contract',
            ''
        );
    EXCEPTION WHEN others THEN
        RETURN 0;
    END;

    IF v_raw IS NULL OR v_raw !~ '^[0-9]+$' THEN
        RETURN 0;
    END IF;

    RETURN v_raw::INTEGER;
END;
$function$;

-- Internal helper only: called from inside guarded SECURITY DEFINER bodies,
-- which run as owner. No client role needs EXECUTE.
REVOKE EXECUTE ON FUNCTION public._caller_client_contract()
    FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public._assert_client_contract()
RETURNS VOID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_caller INTEGER;
    v_min    INTEGER;
    v_notice TEXT;
BEGIN
    SELECT min_contract, notice INTO v_min, v_notice
    FROM public.client_contract_policy WHERE id = 1;

    -- Fail OPEN if the policy row is somehow missing: a broken floor must not
    -- take down every guarded path. The row is seeded by migration and
    -- protected by a single-row CHECK, so this is a belt-and-braces branch.
    IF v_min IS NULL THEN
        RETURN;
    END IF;

    v_caller := public._caller_client_contract();

    IF v_caller < v_min THEN
        RAISE EXCEPTION '%', v_notice USING ERRCODE = 'ZK426';
    END IF;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public._assert_client_contract()
    FROM PUBLIC, anon, authenticated, service_role;
