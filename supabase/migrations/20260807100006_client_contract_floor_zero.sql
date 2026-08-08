-- Migration: client_contract_floor_zero
-- Spec: docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md §3.1
-- ORR §2.1. CORRECTS a shipping defect in 20260807100000.
--
-- THE DEFECT
-- 20260807100000 seeded min_contract = 1 while the shipped app is at 1.0.0+1
-- and sends NO x-zuka-contract header at all (the header ships for the first
-- time in 8827275). Every installed build therefore reads as contract 0, below
-- the floor, and would be REFUSED on every money, entry and organiser-write
-- path the moment this reached production.
--
-- A control built to stop an out-of-date client failing SILENTLY would instead
-- have bricked the entire installed fleet LOUDLY. Strictly worse than the
-- problem it exists to solve.
--
-- Caught locally by 24 backend suites failing with the literal user-facing copy
-- ("Update ZUKA to continue — this version is out of date"), because psql-direct
-- suites also send no header. The test breakage was the symptom; the fleet
-- lockout was the defect.
--
-- lib/core/rpc/zuka_contract.dart already stated the rule this violated:
--   "Bump this ONLY together with a guarded-surface change, and raise
--    client_contract_policy.min_contract separately and deliberately — never in
--    the same breath. Bumping both at once locks out every installed build with
--    no transition window."
--
-- THE FIX — floor 0. The mechanism is installed, wired and provable, and
-- refuses nobody. min_contract is DATA, so raising it later is an operator
-- decision taken in seconds once a header-sending build is widely installed.
-- That deliberate, evidence-led raise IS the transition window.
--
-- Forward-only: 20260807100000 is untouched.

UPDATE public.client_contract_policy
   SET min_contract = 0,
       updated_at   = now()
 WHERE id = 1;

DO $$
DECLARE v INT;
BEGIN
    SELECT min_contract INTO v FROM public.client_contract_policy WHERE id = 1;
    IF v <> 0 THEN
        RAISE EXCEPTION 'client_contract floor is % — expected 0 (no transition window otherwise)', v;
    END IF;
END $$;
