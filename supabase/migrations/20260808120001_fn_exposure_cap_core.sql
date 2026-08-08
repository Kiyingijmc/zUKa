-- Migration: fn_exposure_cap_core
-- Spec: 2026-08-08-exposure-capped-direct-settlement-design.md §2, §4, §5, §8
-- Posture: internal helpers + the chokepoint. ALL functions here are
--          definer-internal: four-grantee REVOKE, nothing granted back.
--          The cap ladder is arithmetic on observed facts (clean completed
--          gatherings) — never a trust score, never client-readable raw.
-- Seams (documented, truthful today):
--   _organiser_receivable_outstanding_ugx returns 0 because no fronting rail
--   exists yet (refund-engine R1 unmerged). When the organiser→ZUKA receivable
--   ledger lands, ONLY that function body changes; gate 2 then bites everywhere.
--   Gate 1 (verified subaccount) is S084's — it wires into go_live when
--   organiser_subaccount exists. Neither seam is faked here.
-- Vendor-tier grounding (Task 2 Step 1, verified against the live schema and
--   20260709120000_fn_vendor_tier_read_surface_isolation.sql / RS024-F1):
--   `gathering_tier` DOES carry a vendor-discriminating column:
--   `vendor_category_id UUID` (nullable, FK to vendor_category(id)). Every
--   attendee-facing reader in this codebase treats `vendor_category_id IS NULL`
--   as "this is a real, buyable ticket tier" and excludes non-NULL rows as
--   vendor marketplace slots (see RS024-F1 comments throughout the discovery
--   RPCs). `_gathering_paid_potential_ugx` below follows the same convention.
-- Forward-only. No rollback migration.

CREATE TABLE public.gathering_exposure_registration (
    gathering_id      UUID        PRIMARY KEY REFERENCES public.gathering(id),
    organiser_id      UUID        NOT NULL REFERENCES public.person(id),
    cap_ugx_at_golive BIGINT      NOT NULL CHECK (cap_ugx_at_golive >= 0),
    potential_ugx     BIGINT      NOT NULL CHECK (potential_ugx >= 0),
    registered_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX gathering_exposure_registration_organiser_idx
    ON public.gathering_exposure_registration (organiser_id);
REVOKE ALL ON TABLE public.gathering_exposure_registration FROM PUBLIC, anon, authenticated;

-- ── Seam: organiser receivable (activates with refund-engine R1) ──────────
CREATE OR REPLACE FUNCTION public._organiser_receivable_outstanding_ugx(p_organiser_id UUID)
RETURNS BIGINT
LANGUAGE sql STABLE
SECURITY DEFINER SET search_path = public
AS $$
    -- TRUTHFUL ZERO: no fronting rail exists yet, so no organiser receivable
    -- can exist. Replace this body (only) when the receivable ledger lands.
    SELECT 0::BIGINT;
$$;

-- ── Clean paid event count (spec §4 "clean") ──────────────────────────────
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
       -- it was a PAID gathering: at least one money-state non-vendor paid ticket
       AND EXISTS (
             SELECT 1 FROM public.ticket t
              WHERE t.gathering_id = g.id
                AND t.price_ugx > 0
                AND t.ticket_type <> 'vendor'
                AND t.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN','REFUND_QUEUED','REFUNDED')
           )
       -- organiser-level receivable must be clear (seam: 0 today)
       AND public._organiser_receivable_outstanding_ugx(p_organiser_id) = 0;
$$;

-- ── Ladder resolution ─────────────────────────────────────────────────────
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
    IF o_cap_ugx IS NULL THEN
        RAISE EXCEPTION 'platform_money_config ladder resolves no rung for % clean events',
            o_clean_events USING ERRCODE = 'data_exception';
    END IF;
END;
$$;

-- ── Paid potential of one gathering (Σ price × capacity over paid tiers) ──
-- Vendor discriminator (Task 2 Step 1): gathering_tier.vendor_category_id IS
-- NULL is the non-vendor predicate — verified against the live schema and
-- RS024-F1's convention (20260709120000_fn_vendor_tier_read_surface_isolation.sql).
CREATE OR REPLACE FUNCTION public._gathering_paid_potential_ugx(p_gathering_id UUID)
RETURNS BIGINT
LANGUAGE sql STABLE
SECURITY DEFINER SET search_path = public
AS $$
    SELECT COALESCE(SUM(gt.price_ugx * gt.capacity), 0)::BIGINT
      FROM public.gathering_tier gt
     WHERE gt.gathering_id = p_gathering_id
       AND gt.price_ugx > 0
       AND gt.vendor_category_id IS NULL;
$$;

-- ── Platform live exposure (conservative: registered POTENTIAL, spec §5 note) ──
CREATE OR REPLACE FUNCTION public._platform_live_exposure_ugx()
RETURNS BIGINT
LANGUAGE sql STABLE
SECURITY DEFINER SET search_path = public
AS $$
    SELECT COALESCE(SUM(r.potential_ugx), 0)::BIGINT
      FROM public.gathering_exposure_registration r
      JOIN public.gathering g ON g.id = r.gathering_id
     WHERE g.status NOT IN ('ENDED','CLOSED')
       AND now() < COALESCE(g.ends_at, g.starts_at + interval '24 hours');
$$;

-- ── THE CHOKEPOINT: gate every paid-potential increase ────────────────────
-- Gate 2 (receivable, seam-dormant) + gate 3 (cap ladder). Registration upkeep
-- for post-go-live tier changes. Gate 1 (subaccount) is S084's; gate 4 (hard
-- ceiling) + concurrency live in go_live's registration (migration ...120002).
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
BEGIN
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

-- Four-grantee lock on EVERYTHING; nothing granted back — definer-internal only.
-- (One physical line per REVOKE: scripts/check-migrations.sh's untested-RPC
-- check greps a single line for the FROM-list to recognise a "fully-REVOKEd
-- internal helper" exemption — see ADR-027. All six are exactly that: called
-- only via PERFORM from inside another SECURITY DEFINER body.)
REVOKE EXECUTE ON FUNCTION public._organiser_receivable_outstanding_ugx(UUID) FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._organiser_clean_paid_event_count(UUID) FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._organiser_cap(UUID) FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._gathering_paid_potential_ugx(UUID) FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._platform_live_exposure_ugx() FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._apply_paid_exposure_delta(UUID, UUID, BIGINT) FROM PUBLIC, anon, authenticated, service_role;
