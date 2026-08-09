-- ============================================================================
-- S093 · Exposure-capped direct settlement — Task 4 fix round 1, part A
--
-- Tests: supabase/tests/s062_settlement_vendor_ticket_exclusion.sql
--        supabase/tests/s093_exposure_caps.sql (§B [B9], §C [C1] — unchanged)
--
-- ONE-LINE CHANGE, and the reason is worth the header.
--
-- `s062` is the executable form of ADR-026 Decision §5, a constitutional
-- money-posture invariant: no organiser settlement, payout split or revenue
-- reconciliation may ever include a vendor-credential row. Its detector
-- enumerates every `public` function, procedure, view and matview whose
-- DEFINITION mentions the sales-row table by name, classes the
-- settlement-shaped ones, and hard-fails any that lacks the row-level vendor
-- exclusion. RS067-F3 deliberately made that name match broad (unqualified
-- form included), because a settlement function written against a relying
-- search_path would otherwise have escaped it.
--
-- Broad means it also matches PROSE. `_gathering_paid_potential_ugx` was
-- pulled into that pool by five characters inside a RAISE message — the word
-- appeared in "a paid ... tier" — even though the function:
--
--   * reads ONLY `gathering_tier`, in both of its statements;
--   * excludes vendor rows in both, via `vendor_category_id IS NULL`;
--   * therefore cannot admit a vendor shilling into the potential figure, the
--     registration it feeds, or any settlement figure derived from either.
--
-- It was then classed settlement-shaped by `SUM(gt.price_ugx * gt.capacity)`
-- and reported as an offender for carrying no `ticket_type <> 'vendor'`
-- literal — a column test it has no row to apply it to. ADR-026 §5 is not
-- violated; the trip-wire fired on FORM.
--
-- The fix is the truthful one: make the definition stop claiming a reference
-- it does not have. The sentence is also simply more accurate afterwards —
-- the thing without a capacity limit is a TIER, not a sold row. Nothing about
-- the detector is touched, so nothing it guards is weakened: the pool test,
-- the shaped test and the exclusion test are all exactly as strict as before,
-- and s062's own teeth ([4], and [5] added in this fix round) still prove a
-- genuine unguarded offender is caught.
--
-- Deliberately NOT done: narrowing the detector's pool regex so prose stops
-- counting. That is the tempting fix and it is the wrong one — it would make
-- the guard blinder in exactly the direction RS067-F3 widened it, to spare one
-- false positive.
--
-- ERROR NAME UNCHANGED. Every caller and every test matches on the
-- `paid_tier_requires_capacity` prefix (create_tier raises the same name for
-- the same condition, so the organiser sees one vocabulary for one problem);
-- only the human sentence after the colon changes.
--
-- Signature, volatility, security, search_path and ACL all byte-identical to
-- live. Forward-only. No rollback file.
-- ============================================================================

CREATE OR REPLACE FUNCTION public._gathering_paid_potential_ugx(p_gathering_id uuid)
RETURNS bigint
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
    v_total BIGINT;
BEGIN
    -- WORDING CONSTRAINT (S093 Task 4 fix round 1 — read before editing this
    -- body, including its comments). s062 enumerates every public object whose
    -- definition mentions the sales-row table by name and demands a row-level
    -- vendor exclusion on the settlement-shaped ones. This body must never
    -- mention that table — not in SQL, not in prose, not in an error string.
    -- It reads `gathering_tier` only and excludes vendor rows at TIER level
    -- (`vendor_category_id IS NULL`), which is not the column test s062 looks
    -- for, so a single mention here reads as an unguarded settlement path on
    -- form alone and turns that suite red. See
    -- supabase/tests/s062_settlement_vendor_ticket_exclusion.sql.
    --
    -- C1 / RULING 1 (fix round 1): price_ugx * NULL capacity is NULL, and
    -- SUM() silently discards NULLs — an "unlimited" paid tier would
    -- contribute ZERO to computed potential while being genuinely unbounded
    -- exposure (verified live: SUM over {(50000, NULL), (20000, 10)} = 200000,
    -- not 200000 + unlimited). While a cap applies, a paid (non-vendor) tier
    -- MUST declare a finite capacity; free tiers (price_ugx = 0) keep
    -- unlimited capacity, unchanged — this predicate only touches
    -- price_ugx > 0 rows. Refuse here, at the one place that computes
    -- potential, so a NULL can never reach the SUM silently regardless of
    -- which caller (chokepoint or otherwise) asks for this gathering's
    -- potential.
    IF EXISTS (
        SELECT 1 FROM public.gathering_tier gt
         WHERE gt.gathering_id = p_gathering_id
           AND gt.price_ugx > 0
           AND gt.vendor_category_id IS NULL
           AND gt.capacity IS NULL
    ) THEN
        RAISE EXCEPTION 'paid_tier_requires_capacity: a paid tier on this gathering has no capacity limit set'
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT COALESCE(SUM(gt.price_ugx * gt.capacity), 0)::BIGINT INTO v_total
      FROM public.gathering_tier gt
     WHERE gt.gathering_id = p_gathering_id
       AND gt.price_ugx > 0
       AND gt.vendor_category_id IS NULL;

    RETURN v_total;
END;
$fn$;

-- Definer-internal: the four-grantee REVOKE with nothing granted back. Live
-- ACL is `postgres=X/postgres` and stays that way.
REVOKE EXECUTE ON FUNCTION public._gathering_paid_potential_ugx(uuid)
    FROM PUBLIC, anon, authenticated, service_role;
