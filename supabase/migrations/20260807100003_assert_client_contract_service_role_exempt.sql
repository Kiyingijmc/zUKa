-- Migration: assert_client_contract_service_role_exempt
-- Spec: docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md §3.5
-- ORR §2.1. CORRECTS a defect introduced by 20260807100002.
--
-- THE DEFECT (caught by s092 assertion [13] before merge):
--   confirm_ticket_payment is invoked by
--   supabase/functions/flutterwave-webhook/index.ts:24 — SERVER TO SERVER, as
--   service_role, sending no x-zuka-contract header. 20260807100002 guarded it,
--   so the guard read contract 0, raised ZK426, and the webhook failed.
--   Consequence: Flutterwave reports the payment succeeded, ZUKA never issues
--   the ticket, and the buyer has paid for nothing. A compatibility control had
--   become a money-path outage.
--
-- THE FIX: service_role is not a client and has no app version, so it cannot be
-- out of date. Exempt it.
--
-- WHY THIS IS NOT A LOOPHOLE: this is a COMPATIBILITY check, never an
-- authorisation one (authorisation stays with RLS). service_role is a secret
-- backend credential; anyone holding it has far more direct routes than
-- pretending to be a current client, and "bypassing" this check only re-exposes
-- the caller to the incompatibility it was being protected from.
--
-- Forward-only: 20260807100002 is left untouched; this replaces the helper.
-- Generalised deliberately rather than dropping confirm_ticket_payment from the
-- guarded set — the next server-called RPC would otherwise re-open the same
-- trap silently.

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
    -- Server-to-server callers are exempt. Same GUC the codebase already uses
    -- for service_role assertions (see fn_deprecate_issue_ticket,
    -- fn_set_vendor_credential_fee).
    IF coalesce(current_setting('request.jwt.claim.role', true), '') = 'service_role' THEN
        RETURN;
    END IF;

    SELECT min_contract, notice INTO v_min, v_notice
    FROM public.client_contract_policy WHERE id = 1;

    -- Fail OPEN if the policy row is somehow missing: a broken floor must not
    -- take down every guarded path.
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
