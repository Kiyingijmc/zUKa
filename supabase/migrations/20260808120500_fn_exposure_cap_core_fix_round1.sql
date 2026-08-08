-- Migration: fn_exposure_cap_core_fix_round1
-- Spec: 2026-08-08-exposure-capped-direct-settlement-design.md §2, §4, §5, §8
-- Follow-on to 20260808120001_fn_exposure_cap_core.sql (Task 2), which is
-- ALREADY APPLIED to this shared dev DB and already committed — per the
-- project's forward-only rule and this repo's own established precedent
-- (20260807100005_guarded_rpc_four_grantee_grant_repair.sql repairs 100004
-- via a NEW file rather than editing it), that file is not touched here.
-- Everything below is CREATE OR REPLACE on the same signatures — no DROP, so
-- there is nothing to re-grant: all four remain locked to definer-internal
-- use, callable by NO role (not even service_role).
--
-- Fix round 1 of the review loop. Addresses:
--   RULING 1 (C1) — a paid, non-vendor tier must declare a finite capacity
--     while a cap applies; free tiers (price_ugx = 0) keep unlimited
--     capacity, unchanged.
--   RULING 2 — a gathering counts as paid-AND-DELIVERED only on ticket
--     status ISSUED or CHECKED_IN. PAYMENT_PENDING is an unfinished
--     checkout; REFUND_QUEUED/REFUNDED is money that went back out. Neither
--     is a delivery, and neither may ratchet the organiser's cap up a rung.
--   C2 — the chokepoint must never fail open on a NULL delta.
--   I1 — the ladder-resolution NULL guard must cover max_concurrent too.
--   I2 — the chokepoint's pre-mutation calling contract must be documented.
--   I3 — the chokepoint must not trust p_organiser_id blindly.
--   I4 — the chokepoint must take the gathering-row lock itself, not rely
--     on create_tier's lock.
-- Forward-only. No rollback migration.

-- ── Clean paid event count (RULING 2: delivered, not merely attempted) ────
CREATE OR REPLACE FUNCTION public._organiser_clean_paid_event_count(p_organiser_id UUID)
RETURNS INTEGER
LANGUAGE sql STABLE
SECURITY DEFINER SET search_path = public
AS $$
    SELECT COUNT(*)::INTEGER
      FROM public.gathering g
     WHERE g.organiser_id = p_organiser_id
       AND g.status <> 'CANCELLED'
       -- completed (time-proxy: ends_at, else starts_at + 24h) + clean window elapsed
       AND now() >= COALESCE(g.ends_at, g.starts_at + interval '24 hours')
                    + make_interval(days => (SELECT clean_window_days
                                               FROM public.platform_money_config WHERE id))
       -- RULING 2 (fix round 1): paid-AND-DELIVERED only. ISSUED/CHECKED_IN
       -- are the only statuses where money landed and stayed landed.
       -- PAYMENT_PENDING is an unfinished checkout (money never landed);
       -- REFUND_QUEUED/REFUNDED is money that went back out. Neither is a
       -- delivery, and neither may ratchet the organiser's cap up a rung.
       AND EXISTS (
             SELECT 1 FROM public.ticket t
              WHERE t.gathering_id = g.id
                AND t.price_ugx > 0
                AND t.ticket_type <> 'vendor'
                AND t.status IN ('ISSUED','CHECKED_IN')
           )
       -- organiser-level receivable must be clear (seam: 0 today)
       AND public._organiser_receivable_outstanding_ugx(p_organiser_id) = 0;
$$;

-- ── Ladder resolution (I1: guard BOTH out params, not just the cap) ───────
CREATE OR REPLACE FUNCTION public._organiser_cap(
    p_organiser_id UUID,
    OUT o_cap_ugx BIGINT, OUT o_max_concurrent INTEGER, OUT o_clean_events INTEGER
)
LANGUAGE plpgsql STABLE
SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_ladder JSONB;
BEGIN
    o_clean_events := public._organiser_clean_paid_event_count(p_organiser_id);
    SELECT ladder INTO v_ladder FROM public.platform_money_config WHERE id;
    -- highest rung whose clean_events threshold is met
    SELECT (r->>'cap_ugx')::BIGINT, (r->>'max_concurrent')::INTEGER
      INTO o_cap_ugx, o_max_concurrent
      FROM jsonb_array_elements(v_ladder) AS r
     WHERE (r->>'clean_events')::INTEGER <= o_clean_events
     ORDER BY (r->>'clean_events')::INTEGER DESC
     LIMIT 1;
    -- I1 (fix round 1): a ladder rung with a missing/NULL max_concurrent
    -- would otherwise propagate NULL into Task 3's concurrency gate, where
    -- `n >= NULL` is falsy — the gate would fail OPEN. Guard both out
    -- params with the same loud RAISE (there is no CHECK on
    -- platform_money_config.ladder's shape, and set_platform_money_config
    -- does not validate it either, so a malformed rung is reachable).
    IF o_cap_ugx IS NULL OR o_max_concurrent IS NULL THEN
        RAISE EXCEPTION 'platform_money_config ladder resolves an incomplete rung (cap_ugx=%, max_concurrent=%) for % clean events',
            o_cap_ugx, o_max_concurrent, o_clean_events USING ERRCODE = 'data_exception';
    END IF;
END;
$$;

-- ── Paid potential of one gathering (C1 / RULING 1) ────────────────────────
-- Vendor discriminator (Task 2 Step 1): gathering_tier.vendor_category_id IS
-- NULL is the non-vendor predicate (RS024-F1 convention).
CREATE OR REPLACE FUNCTION public._gathering_paid_potential_ugx(p_gathering_id UUID)
RETURNS BIGINT
LANGUAGE plpgsql STABLE
SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_total BIGINT;
BEGIN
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
        RAISE EXCEPTION 'paid_tier_requires_capacity: a paid ticket tier on this gathering has no capacity limit set'
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT COALESCE(SUM(gt.price_ugx * gt.capacity), 0)::BIGINT INTO v_total
      FROM public.gathering_tier gt
     WHERE gt.gathering_id = p_gathering_id
       AND gt.price_ugx > 0
       AND gt.vendor_category_id IS NULL;

    RETURN v_total;
END;
$$;

-- ── THE CHOKEPOINT: gate every paid-potential increase ────────────────────
-- Gate 2 (receivable, seam-dormant) + gate 3 (cap ladder). Registration upkeep
-- for post-go-live tier changes. Gate 1 (subaccount) is S084's; gate 4 (hard
-- ceiling) + concurrency live in go_live's registration (migration ...120002).
--
-- CALLING CONTRACT (I2, fix round 1): the caller MUST invoke this BEFORE the
-- gathering_tier INSERT/UPDATE it is gating.
--   * CREATE (new tier): the tier row does not exist yet, so
--     _gathering_paid_potential_ugx(p_gathering_id) reads the PRE-create
--     total; p_delta_ugx must be the new tier's full price*capacity
--     contribution.
--   * AMEND (existing tier): the OLD row is still present in gathering_tier
--     when this is called (v_current still includes it), so p_delta_ugx
--     must be the NET change: (new_price*new_capacity) − (old_price*old_capacity).
-- Calling this AFTER the mutation double-counts on CREATE and stale-reads on
-- AMEND. Task 3's wiring (a different session) must respect this ordering —
-- there is no way for this function to detect a violation of it after the
-- fact, so the contract is enforced by convention, documented here.
CREATE OR REPLACE FUNCTION public._apply_paid_exposure_delta(
    p_gathering_id UUID, p_organiser_id UUID, p_delta_ugx BIGINT
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_cap BIGINT; v_conc INTEGER; v_clean INTEGER;
    v_current BIGINT;
    v_reg public.gathering_exposure_registration%ROWTYPE;
    v_grace INTEGER;
    v_hard BIGINT;
    v_gathering_organiser UUID;
BEGIN
    -- C2 (fix round 1): the single money chokepoint must never fail open on
    -- its own most-likely bad input. `NULL > 0` is NULL (falsy in an IF), so
    -- a NULL delta would otherwise skip every gate below AND wipe the
    -- registration's potential to 0 via GREATEST(0, potential_ugx + NULL) =
    -- GREATEST(0, NULL) = 0 — both verified live. This is reachable from the
    -- natural Task 3 wiring `p_delta_ugx := p_price_ugx * p_capacity`, which
    -- is NULL for exactly a C1-violating (NULL-capacity) tier.
    IF p_delta_ugx IS NULL THEN
        RAISE EXCEPTION 'exposure_delta_required: paid-exposure delta must not be NULL'
            USING ERRCODE = 'check_violation';
    END IF;

    -- I3 + I4 (fix round 1): lock the gathering row itself (not just the
    -- possibly-absent registration row) and derive its real organiser_id.
    --   I4 — pre-go-live TOCTOU: without this lock, two concurrent tier
    --   creations on the SAME gathering could each read the same unlocked
    --   v_current (from gathering_tier, below) and each pass the cap gate.
    --   create_tier already takes FOR UPDATE on the parent gathering row
    --   (S005 pattern); the chokepoint now takes the SAME lock so the two
    --   paths actually serialize against each other, instead of the
    --   chokepoint silently relying on a lock it never takes itself.
    --   I3 — p_organiser_id was previously trusted and never cross-checked.
    --   A caller passing the wrong organiser would silently gate against
    --   the wrong cap ladder. The gathering row is the source of truth for
    --   which organiser owns it; assert the match and RAISE on mismatch
    --   rather than trusting the parameter blindly.
    SELECT organiser_id INTO v_gathering_organiser
      FROM public.gathering WHERE id = p_gathering_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'gathering_not_found: % is not a known gathering', p_gathering_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;
    IF v_gathering_organiser IS DISTINCT FROM p_organiser_id THEN
        RAISE EXCEPTION 'organiser_mismatch: gathering % belongs to a different organiser than the one supplied', p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- registration upkeep happens for ANY delta; gating only for increases
    SELECT * INTO v_reg FROM public.gathering_exposure_registration
     WHERE gathering_id = p_gathering_id FOR UPDATE;

    IF p_delta_ugx > 0 THEN
        -- gate 2 (seam — truthful zero today)
        SELECT grace_days, hard_ceiling_ugx INTO v_grace, v_hard
          FROM public.platform_money_config WHERE id;
        IF public._organiser_receivable_outstanding_ugx(p_organiser_id) > 0 THEN
            RAISE EXCEPTION 'organiser_receivable_overdue: settle the outstanding balance before adding paid capacity'
                USING ERRCODE = 'check_violation';
        END IF;

        -- gate 3: cap ladder (cap frozen at go-live wins if registered)
        SELECT o_cap_ugx, o_max_concurrent, o_clean_events
          INTO v_cap, v_conc, v_clean FROM public._organiser_cap(p_organiser_id);
        IF v_reg.gathering_id IS NOT NULL THEN
            v_cap := v_reg.cap_ugx_at_golive;
        END IF;
        -- C1 / RULING 1: _gathering_paid_potential_ugx RAISEs its OWN error
        -- (paid_tier_requires_capacity, NOT folded into organiser_cap_exceeded
        -- below) if a paid tier on this gathering has no capacity limit.
        v_current := public._gathering_paid_potential_ugx(p_gathering_id);
        IF v_current + p_delta_ugx > v_cap THEN
            RAISE EXCEPTION 'organiser_cap_exceeded: paid potential % + % exceeds cap % (clean events: %)',
                v_current, p_delta_ugx, v_cap, v_clean
                USING ERRCODE = 'check_violation';
        END IF;

        -- post-go-live increase also re-checks the platform hard ceiling
        IF v_reg.gathering_id IS NOT NULL
           AND public._platform_live_exposure_ugx() + p_delta_ugx > v_hard THEN
            RAISE EXCEPTION 'platform_ceiling_reached: live exposure would exceed the hard ceiling'
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- keep the registration's potential current (positive or negative delta)
    IF v_reg.gathering_id IS NOT NULL THEN
        UPDATE public.gathering_exposure_registration
           SET potential_ugx = GREATEST(0, potential_ugx + p_delta_ugx),
               updated_at    = now()
         WHERE gathering_id = p_gathering_id;
    END IF;
END;
$$;

-- Four-grantee lock, re-asserted for every function CREATE OR REPLACEd above
-- (nothing granted back — definer-internal only; one physical line per
-- REVOKE so scripts/check-migrations.sh's untested-RPC exemption check can
-- see the FROM-list on the same line as the function name — ADR-027).
REVOKE EXECUTE ON FUNCTION public._organiser_clean_paid_event_count(UUID) FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._organiser_cap(UUID) FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._gathering_paid_potential_ugx(UUID) FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._apply_paid_exposure_delta(UUID, UUID, BIGINT) FROM PUBLIC, anon, authenticated, service_role;
