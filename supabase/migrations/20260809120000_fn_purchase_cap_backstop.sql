-- ============================================================================
-- S093 · Exposure-capped direct settlement — Task 4: THE PURCHASE BACKSTOP
--
-- Spec:  docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md
-- Plan:  docs/superpowers/plans/2026-08-08-exposure-capped-direct-settlement.md
-- Tests: supabase/tests/s093_exposure_caps.sql  (§E)
--        supabase/tests/s018_concurrency/s018_17_gathering_cap_race.sh
--        supabase/tests/s018_concurrency/s018_18_tier_cap_race.sh
--        supabase/tests/s018_concurrency/s018_19_platform_ceiling_race.sh
--
-- Tasks 1-3 gate the ORGANISER-facing writes: create_tier, amend_tier and
-- go_live all bound PAID POTENTIAL (price x capacity — quantity (a)/(c) in
-- 20260809100000's header). That is the whole design only while potential is
-- the only way exposure can grow. It is not:
--
--   * `cap_ugx_at_golive` is FROZEN at go-live and can be lowered
--     administratively while the gathering is already selling (risk decision,
--     dispute, chargeback). No organiser gate runs again after that.
--   * A future tier-mutating path that bypasses the chokepoint moves (a)
--     without moving (c) — the drift 20260809100000 warns about. Nothing
--     downstream would notice.
--   * PUBLISHED is a ticketable status. A gathering can sell BEFORE go_live,
--     i.e. before any registration exists at all.
--
-- So the last thing before a purchase commits re-checks the one quantity the
-- organiser gates never read: TICKET GROSS — (b) — what has actually been
-- sold. This is a BACKSTOP, not the primary gate. In the healthy case
-- gross <= potential <= cap and it never fires; it exists for the cases above,
-- where the primary gate has already run and cannot be consulted again.
--
-- Forward-only. No rollback file.
--
-- ---------------------------------------------------------------------------
-- WHY THE CHECK RUNS AFTER THE ENGINE, NOT BEFORE IT
-- ---------------------------------------------------------------------------
-- 20260809100000's header states the lock order every path obeys:
--
--   1. per-Person advisory        pg_advisory_xact_lock(hashtext(person_id))
--   2. gathering_tier ROW         SELECT ... FOR UPDATE
--   3. gathering ROW              SELECT ... FOR UPDATE
--   4. platform-exposure global   public._lock_platform_exposure()
--   5. gathering_exposure_registration ROW
--
-- A path may SKIP a level; it must NEVER take a lower-numbered level after it
-- already holds a higher-numbered one.
--
-- `initiate_ticket_purchase` is a thin wrapper: `_issue_pending_ticket` owns
-- levels 1 and 2 and both are XACT locks, held to COMMIT. Putting the backstop
-- BEFORE the delegation would therefore take level 3 before levels 1 and 2 —
-- a textbook inversion against `amend_tier` (2 then 3) and against the engine
-- itself. The plan's suggestion of a NEW `gathering_exposure:<id>` advisory key
-- has the same problem plus a worse one: a second per-gathering key that
-- `create_tier` / `amend_tier` / `go_live` do not take is not a serialisation
-- at all — a purchase and a tier amendment would each hold a different lock
-- and race each other regardless.
--
-- The backstop therefore runs AFTER the engine returns and takes LEVEL 3 —
-- the SAME `gathering` row lock `create_tier`, `go_live` and
-- `_apply_paid_exposure_delta` take. Consequences, stated plainly:
--
--   * Two purchases on the same gathering serialise on that row (this is the
--     race s018_17 proves), and so do a purchase and a concurrent tier write.
--   * The pending ticket ALREADY EXISTS when the check runs, so the comparison
--     is `gross_including_this_ticket > cap`, not `gross + price > cap`. Same
--     arithmetic, and it is also correct for an idempotent replay, where the
--     converged ticket is already in the sum exactly once.
--   * A refusal RAISEs, which unwinds the insert, the capacity reserve and the
--     PaymentIntentCreated event with it. Nothing is left behind. §E's [E1c]
--     asserts that unwind rather than assuming it.
--   * Level 4 is deliberately NOT taken. The gross check is per-gathering and
--     reads nothing platform-wide; making every ticket sale serialise on the
--     global exposure lock would be a throughput disaster for a check that
--     does not need it.
--
-- ---------------------------------------------------------------------------
-- WHAT COUNTS AS GROSS
-- ---------------------------------------------------------------------------
--   price_ugx > 0            free / comp / staff tickets carry no settlement.
--   ticket_type <> 'vendor'  vendor order money is VENDOR-DIRECT (money
--                            posture, NPS Act 2020). It never passes through
--                            the organiser's settlement, so counting a vendor
--                            listing fee would refuse attendee sales for
--                            exposure ZUKA does not carry.
--   status IN (PAYMENT_PENDING, ISSUED, CHECKED_IN, REFUND_QUEUED)
--                            money that is in flight, collected, or queued for
--                            a human refund that has not happened yet. FAILED /
--                            EXPIRED / REFUNDED / REVOKED are excluded because
--                            no settlement is owed on them, and leaving them in
--                            would ratchet the gross upward forever on a
--                            gathering with retries.
--                            [CORRECTED 2026-08-09, comment-only — no DDL in
--                            this file changed; see 20260809160000 I2(c).]
--                            The GIFT/TRANSFER-lifecycle statuses are also
--                            excluded, and the original claim that no
--                            settlement is owed on them was FALSE: a paid
--                            ticket in a gift or transfer state carries money
--                            the organiser is owed, exactly like an ISSUED one.
--                            The exclusion is safe only because those statuses
--                            are UNREACHABLE today — the gift/transfer
--                            lifecycle is unbuilt. IT MUST BE REVISITED WHEN
--                            THAT LIFECYCLE LANDS.
--
-- Money is BIGINT UGX minor units throughout.
-- ============================================================================

-- Re-stated from LIVE pg_proc (20260807100002 re-defined it; the migration
-- files are no longer the truth). Signature byte-identical — a DROP+recreate
-- would destroy the exact-signature grants and the teeth pinned to them.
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
    --
    -- S093: captured into locals instead of `RETURN QUERY SELECT * FROM ...`.
    -- Behaviourally identical (the engine returns exactly one row on every
    -- path it does not RAISE on), but the row is now in hand for the backstop.
    SELECT e.ticket_id, e.ticket_ref, e.amount_ugx, e.tx_ref
      INTO v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref
      FROM public._issue_pending_ticket(p_gathering_id, p_tier_id, p_idempotency_key) e;

    -- ── S093 exposure-cap purchase backstop (spec §4, enforcement point 2) ──
    -- Runs AFTER the engine (which owns lock levels 1 and 2) and takes LOCK
    -- LEVEL 3 — see the lock-order contract in this migration's header and in
    -- 20260809100000's. Skipping straight from level 2 to level 3 is legal;
    -- taking level 3 first would not be.
    --
    -- Free tickets never reach the paid engine, but guard anyway: a zero
    -- amount can never move gross, so serialising the whole gathering for one
    -- would be pure contention for no gate.
    IF COALESCE(v_amount_ugx, 0) > 0 THEN
        -- LOCK LEVEL 3 — the gathering row. This is what makes the read-then-
        -- decide below atomic against every other purchase on this gathering
        -- AND against a concurrent create_tier / amend_tier / go_live, all of
        -- which take this same row. Under READ COMMITTED the statements after
        -- it take a fresh snapshot, so the gross sum sees the committed writes
        -- of whoever held the row before us.
        SELECT g.organiser_id INTO v_organiser_id
          FROM public.gathering g
         WHERE g.id = p_gathering_id
           FOR UPDATE;

        -- The frozen go-live cap wins where it exists — the same precedence
        -- `_apply_paid_exposure_delta` uses, so a config change can never
        -- retro-bind a gathering that is already selling.
        SELECT r.cap_ugx_at_golive INTO v_cap_ugx
          FROM public.gathering_exposure_registration r
         WHERE r.gathering_id = p_gathering_id;

        IF v_cap_ugx IS NULL THEN
            -- Not registered: a pre-go-live sale. Resolve the organiser's cap
            -- live from the ladder. `_organiser_cap` RAISEs on a malformed
            -- rung rather than returning NULL, so this cannot fail open.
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
        IF v_gross_ugx > v_cap_ugx THEN
            RAISE EXCEPTION 'organiser_cap_exceeded: gathering gross % UGX (including this % UGX ticket) exceeds the settlement cap of % UGX',
                v_gross_ugx, v_amount_ugx, v_cap_ugx
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref;
END;
$fn$;

-- Four-grantee REVOKE + the exact grant set the live signature already holds
-- (read from pg_proc.proacl: postgres=X/postgres, authenticated=X/postgres,
-- service_role=X/postgres — anon has none). CREATE OR REPLACE preserves the
-- ACL; the convention wants it visible and re-asserted at every redefinition.
REVOKE EXECUTE ON FUNCTION public.initiate_ticket_purchase(uuid, uuid, uuid)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.initiate_ticket_purchase(uuid, uuid, uuid)
    TO authenticated, service_role;
