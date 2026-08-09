-- ============================================================================
-- S093 · Exposure-capped direct settlement — WHOLE-BRANCH REVIEW FIX,
-- I1 + I2(a)(b)(c). Four small corrections, one migration.
--
-- Spec:  docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md §5, §7, §8
-- Tests: supabase/tests/s093_exposure_caps.sql (§A [A5]/[A6], §E [E1b])
-- Forward-only. No rollback file. No signature changes.
--
-- ---------------------------------------------------------------------------
-- I1 — the buyer-facing refusal disclosed the organiser's revenue
-- ---------------------------------------------------------------------------
-- 20260809120000 raised, from `initiate_ticket_purchase` (granted to
-- `authenticated`):
--
--   'organiser_cap_exceeded: gathering gross % UGX (including this % UGX
--    ticket) exceeds the settlement cap of % UGX'
--
-- Any buyer who trips that learns the gathering's total gross to the shilling
-- and the organiser's settlement cap. Spec §7 authorises showing a cap to the
-- ORGANISER ("This gathering can sell up to UGX 5,000,000"); it authorises
-- nothing of the sort toward an arbitrary buyer, and gross-to-the-shilling is
-- competitor-useful information ZUKA has no business handing out at a failed
-- checkout.
--
-- The structured error NAME is unchanged — `organiser_cap_exceeded` is what
-- tests and clients match on, and the whole point of a structured error is
-- that the name, not the sentence, is the contract. Only the numbers go.
--
-- The organiser-facing raises in 20260809100000 / 20260809150000
-- (`create_tier`, `amend_tier`, `go_live` -> the chokepoint) keep their
-- figures: those are self-disclosure to the person whose gathering it is, and
-- an organiser who cannot see the number cannot fix the problem.
--
-- ---------------------------------------------------------------------------
-- I2(c) — the gift-lifecycle exclusion comment was factually wrong
-- ---------------------------------------------------------------------------
-- 20260809120000's header claimed the gift/transfer-lifecycle ticket statuses
-- are excluded from gross because "no settlement is owed on them". That is
-- false: a PAID ticket sitting in a gift or transfer state carries money the
-- organiser is owed, exactly like an ISSUED one. The exclusion is safe TODAY
-- for one reason only — those statuses are unreachable, because the
-- gift/transfer lifecycle is unbuilt. The corrected wording lives in the
-- re-stated function body below and has also been corrected in place in
-- 20260809120000's header (a comment-only edit: not one byte of that file's
-- DDL changed, so a clean re-apply is identical).
--
-- WHEN THE GIFT/TRANSFER LIFECYCLE LANDS, THIS PREDICATE MUST BE REVISITED.
--
-- ---------------------------------------------------------------------------
-- I2(a) — RLS on the last two tables in `public` without it
-- ---------------------------------------------------------------------------
-- Verified live before writing this: `platform_money_config` and
-- `gathering_exposure_registration` were the ONLY two base tables in `public`
-- with `relrowsecurity = false`. Every other table has it, including ones
-- carrying the same service_role-only grant shape.
--
-- Both get RLS ENABLED with NO policies, and the existing grants are left
-- exactly as they are. `postgres` and `service_role` are both BYPASSRLS
-- (verified live), the tables are owned by `postgres`, and every reader is a
-- SECURITY DEFINER function owned by `postgres` — so nothing operational
-- changes today. This is defence in depth against a future blanket-grant
-- change: this repo has already shipped one such migration
-- (20260807100005's grant repair), and "no client role holds a grant" is a
-- weaker guarantee than "no client role holds a grant AND there is no policy
-- that could let one read a row".
--
-- ---------------------------------------------------------------------------
-- I2(b) — a hard ceiling below the soft ceiling is not a configuration
-- ---------------------------------------------------------------------------
-- `set_platform_money_config` accepted `hard_ceiling_ugx < soft_ceiling_ugx`,
-- which makes the soft line meaningless: the founder alert would fire only
-- after the automatic hard stop had already refused every new paid go-live.
-- A table CHECK is used rather than a guard inside the RPC because it also
-- binds the raw UPDATE path (the s018_19 race harness patches the row directly
-- precisely to avoid appending a domain event). The seeded row is 30,000,000 /
-- 60,000,000, so the existing data satisfies it.
-- ============================================================================


-- ── I1 + I2(c) · initiate_ticket_purchase, re-stated from LIVE pg_proc ─────
-- Body-only CREATE OR REPLACE; signature byte-identical (a DROP+recreate would
-- destroy the exact-signature grants and the teeth pinned to them). The ONLY
-- changes from 20260809120000 are the sanitised RAISE message and the
-- corrected gross-status commentary.
CREATE OR REPLACE FUNCTION public.initiate_ticket_purchase(
    p_gathering_id      uuid,
    p_tier_id           uuid,
    p_idempotency_key   uuid DEFAULT NULL::uuid
)
RETURNS TABLE(ticket_id uuid, ticket_ref text, amount_ugx bigint, tx_ref text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
    v_vendor_category_id UUID;
    -- S093: the engine's return, captured rather than streamed, so the
    -- backstop below can read the price it just committed to.
    v_ticket_id   UUID;
    v_ticket_ref  TEXT;
    v_amount_ugx  BIGINT;
    v_tx_ref      TEXT;
    v_organiser_id UUID;
    v_cap_ugx     BIGINT;
    v_gross_ugx   BIGINT;
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    -- RS024-F1: a vendor tier lives in the shared gathering_tier table with a
    -- non-null vendor_category_id. The attendee purchase path must reject it — a
    -- vendor slot is acquired only via register_vendor_credential (which charges
    -- it through the engine directly). vendor_category_id is immutable per tier,
    -- so this unlocked read is race-safe; the engine re-locks + re-validates.
    SELECT gt.vendor_category_id INTO v_vendor_category_id
      FROM public.gathering_tier gt
     WHERE gt.id = p_tier_id
       AND gt.gathering_id = p_gathering_id;

    IF FOUND AND v_vendor_category_id IS NOT NULL THEN
        RAISE EXCEPTION 'Tier % is a vendor tier and is not directly purchasable — vendors acquire it via register_vendor_credential',
            p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Attendee tier (or a not-found tier — the engine raises the same no_data_found
    -- it always did): delegate to the purchase engine, threading the client
    -- idempotency key (S074) through so a double-tap / retry converges to the
    -- existing pending ticket.
    SELECT e.ticket_id, e.ticket_ref, e.amount_ugx, e.tx_ref
      INTO v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref
      FROM public._issue_pending_ticket(p_gathering_id, p_tier_id, p_idempotency_key) e;

    -- ── S093 exposure-cap purchase backstop (spec §4, enforcement point 2) ──
    -- Runs AFTER the engine (which owns lock levels 1 and 2) and takes LOCK
    -- LEVEL 3 — see the lock-order contract in 20260809100000's header.
    -- Skipping straight from level 2 to level 3 is legal; taking level 3 first
    -- would not be.
    --
    -- WHAT COUNTS AS GROSS (corrected in 20260809160000 — I2(c)):
    --   price_ugx > 0            free / comp / staff tickets carry no settlement.
    --   ticket_type <> 'vendor'  vendor order money is VENDOR-DIRECT (money
    --                            posture, NPS Act 2020). It never passes through
    --                            the organiser's settlement.
    --   status IN (PAYMENT_PENDING, ISSUED, CHECKED_IN, REFUND_QUEUED)
    --                            money that is in flight, collected, or queued
    --                            for a human refund that has not happened yet.
    --                            FAILED / EXPIRED / REFUNDED / REVOKED are
    --                            excluded because no settlement is owed on them
    --                            and leaving them in would ratchet the gross
    --                            upward forever on a gathering with retries.
    --                            The GIFT/TRANSFER-lifecycle statuses are ALSO
    --                            excluded, and the earlier claim that "no
    --                            settlement is owed on them" was WRONG: a paid
    --                            ticket in a gift or transfer state carries
    --                            money the organiser is owed, exactly like an
    --                            ISSUED one. The exclusion is safe only because
    --                            those statuses are UNREACHABLE today — the
    --                            gift/transfer lifecycle is unbuilt. IT MUST BE
    --                            REVISITED WHEN THAT LIFECYCLE LANDS, or this
    --                            backstop will under-count real exposure.
    --
    -- Free tickets never reach the paid engine, but guard anyway: a zero
    -- amount can never move gross, so serialising the whole gathering for one
    -- would be pure contention for no gate.
    IF COALESCE(v_amount_ugx, 0) > 0 THEN
        -- LOCK LEVEL 3 — the gathering row.
        SELECT g.organiser_id INTO v_organiser_id
          FROM public.gathering g
         WHERE g.id = p_gathering_id
           FOR UPDATE;

        -- The frozen cap wins where it exists — the same precedence
        -- `_apply_paid_exposure_delta` uses, so a config change can never
        -- retro-bind a gathering that is already selling.
        SELECT r.cap_ugx_at_golive INTO v_cap_ugx
          FROM public.gathering_exposure_registration r
         WHERE r.gathering_id = p_gathering_id;

        IF v_cap_ugx IS NULL THEN
            -- Not registered. Since 20260809150000 every RPC route to positive
            -- paid potential registers the gathering, so this is now the
            -- non-RPC-write residue (fixtures, legacy rows) rather than the
            -- ordinary pre-go-live case — but it must still gate, not fail
            -- open. `_organiser_cap` RAISEs on a malformed rung rather than
            -- returning NULL, so this cannot fail open.
            SELECT c.o_cap_ugx INTO v_cap_ugx
              FROM public._organiser_cap(v_organiser_id) c;
        END IF;

        SELECT COALESCE(SUM(t.price_ugx), 0)::BIGINT INTO v_gross_ugx
          FROM public.ticket t
         WHERE t.gathering_id = p_gathering_id
           AND t.price_ugx > 0
           AND t.ticket_type <> 'vendor'
           AND t.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN','REFUND_QUEUED');

        -- v_gross_ugx already INCLUDES the ticket the engine just inserted
        -- (or, on an idempotent replay, the converged one — counted exactly
        -- once either way).
        --
        -- I1: the message carries NO figures. This RAISE is seen by an
        -- arbitrary BUYER, and the old wording handed them the gathering's
        -- gross to the shilling plus the organiser's cap. The structured name
        -- is the contract; the sentence is not.
        IF v_gross_ugx > v_cap_ugx THEN
            RAISE EXCEPTION 'organiser_cap_exceeded: this gathering has reached its settlement cap and cannot sell more tickets right now'
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref;
END;
$fn$;

-- Four-grantee REVOKE + the exact grant set the live signature already holds
-- (postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres —
-- anon has none). CREATE OR REPLACE preserves the ACL; the convention wants it
-- visible and re-asserted at every redefinition.
REVOKE EXECUTE ON FUNCTION public.initiate_ticket_purchase(uuid, uuid, uuid)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.initiate_ticket_purchase(uuid, uuid, uuid)
    TO authenticated, service_role;


-- ── I2(a) · RLS on, no policies, grants untouched ──────────────────────────
ALTER TABLE public.platform_money_config           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.gathering_exposure_registration ENABLE ROW LEVEL SECURITY;


-- ── I2(b) · the hard ceiling may never sit below the soft ceiling ──────────
ALTER TABLE public.platform_money_config
    ADD CONSTRAINT platform_money_config_ceilings_ordered
    CHECK (hard_ceiling_ugx >= soft_ceiling_ugx);
