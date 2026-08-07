-- S091 (n1-client-compatibility) — verification suite
--
-- Spec:  docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md
-- Plan:  docs/superpowers/plans/2026-08-07-n1-client-compatibility-detective.md
-- Row:   CONCEPT_Operational_Readiness_Register.md §2.1
--
-- Single transaction; a RAISE aborts the run non-zero and nothing persists.
-- Assertions ENFORCE (they raise); [PASS] lines are informational.
\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE v_min INT;
BEGIN
    -- [1] the policy row exists and is seeded to 1
    SELECT min_contract INTO v_min FROM public.client_contract_policy WHERE id = 1;
    IF v_min IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION '[FAIL][1] min_contract expected 1, got %', v_min;
    END IF;
    RAISE NOTICE '[PASS][1] policy seeded min_contract=1';

    -- [2] a second row is impossible
    BEGIN
        INSERT INTO public.client_contract_policy (id, min_contract, notice)
        VALUES (2, 5, 'nope');
        RAISE EXCEPTION '[FAIL][2] a second policy row was accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][2] second row rejected by CHECK';
    END;
END $$;

ROLLBACK;
