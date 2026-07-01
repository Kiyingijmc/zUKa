-- Migration: fn_expire_pending_tickets
-- Session: S009 (payment-expiry-sweep)
-- Parent: 20260701090002_fn_discovery_feed_nearby.sql
--
-- Capability: Closes the capacity leak flagged (and deferred) in S007 and S008 —
--             initiate_ticket_purchase reserves a gathering_tier.tickets_sold
--             slot the moment checkout starts, before payment is confirmed. If
--             the buyer abandons checkout and no Flutterwave webhook ever
--             arrives, that slot was reserved forever. This function is a batch
--             sweep (not a request-response RPC): it finds PAYMENT_PENDING
--             tickets older than a TTL, transitions each to EXPIRED, releases
--             the tier capacity slot, and emits PaymentIntentExpired.
-- Authority:  Vol 14 Ch3 (lifecycle) · Ch10 Rule 2 (payment before issue) ·
--                         Ch15 (PaymentIntentExpired — registered in this same
--                         commit, per founder instruction; see
--                         14_Ticketing_Commerce.md Ch15 diff)
--             ADR-015 (append-only Event Store) · ADR-016 (Supabase-first,
--                         pg_cron is the locked scheduling mechanism)
--
-- STATUS DECISION (founder-confirmed, S009 plan-gate): reuse the existing
-- EXPIRED terminal status rather than reuse FAILED or add a new value. EXPIRED
-- already exists in ticket_status_check (used today for a GIFT_PENDING offer
-- that timed out, 72h, returns to donor) — a different real-world case, but
-- the same underlying shape: "a time-boxed reservation lapsed without action."
-- No ALTER TABLE needed. The two cases remain distinguishable in the
-- append-only event stream (PaymentIntentExpired vs TicketGiftExpired), which
-- is where that distinction actually belongs, not in the status column.
--
-- ADR-014 (revocation is human) — why this is not a "revocation": ADR-014
-- governs taking away something a Person already holds (an ISSUED, valid
-- ticket) — that requires a human decision because it affects confirmed
-- possession. A PAYMENT_PENDING ticket was never issued; it is an incomplete
-- reservation that never became a real ticket. Letting an unconsummated,
-- time-boxed reservation lapse is not revoking anything from anyone — it is
-- closer to a shopping-cart timeout than an enforcement action. No human
-- decision is being bypassed here.
--
-- Race safety (proven, not just asserted — see s009 test's race assertion):
-- both this function and confirm_ticket_payment SELECT ... FOR UPDATE the same
-- ticket row. Under Postgres READ COMMITTED, a FOR UPDATE query that blocks on
-- a concurrently-locked row re-evaluates its WHERE clause against the row's
-- post-commit version once the lock is granted. So whichever transaction
-- commits first "wins": if confirm_ticket_payment commits first, this sweep's
-- `WHERE status = 'PAYMENT_PENDING'` no longer matches that row and it is
-- silently skipped this run; if this sweep commits first, confirm_ticket_
-- payment's own status guard (`status <> 'PAYMENT_PENDING'`) raises its
-- existing exception — a fail-loud signal (webhook 5xx / alert), not a
-- silent wrong state. That specific "late webhook after sweep already
-- expired the ticket" case is a known, accepted residual risk — flagged
-- forward as discovered work for a future session, not fixed here (would
-- require touching confirm_ticket_payment, out of this session's scope).
--
-- Posture: SECURITY DEFINER, SET search_path = public. This is NOT a
--          caller-facing surface — REVOKE EXECUTE FROM PUBLIC, anon,
--          authenticated (S005/S006/S007/S008 auto-grant-revoke lesson).
--          Only pg_cron's scheduled job (runs as a superuser role locally;
--          Supabase-managed role in hosted envs) can invoke it — superuser
--          execution bypasses these grants entirely, same as service_role
--          bypasses them for confirm_ticket_payment.
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.expire_pending_tickets(
    p_ttl_minutes INT DEFAULT 30
)
RETURNS TABLE (
    expired_count INT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_cutoff  TIMESTAMPTZ := now() - make_interval(mins => p_ttl_minutes);
    v_ticket  RECORD;
    v_count   INT := 0;
BEGIN
    FOR v_ticket IN
        SELECT t.id, t.ticket_ref, t.gathering_id,
               (t.attributes->>'tier_id')::uuid AS tier_id,
               t.attributes->>'tx_ref'          AS tx_ref
          FROM public.ticket t
         WHERE t.status = 'PAYMENT_PENDING'
           AND t.created_at < v_cutoff
         FOR UPDATE
    LOOP
        UPDATE public.ticket
           SET status  = 'EXPIRED',
               version = version + 1
         WHERE id = v_ticket.id;

        IF v_ticket.tier_id IS NOT NULL THEN
            UPDATE public.gathering_tier
               SET tickets_sold = GREATEST(tickets_sold - 1, 0)
             WHERE id = v_ticket.tier_id;
        END IF;

        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket.id, 'PaymentIntentExpired', 1,
            jsonb_build_object(
                'ticket_id',    v_ticket.id,
                'ticket_ref',   v_ticket.ticket_ref,
                'gathering_id', v_ticket.gathering_id,
                'tier_id',      v_ticket.tier_id,
                'tx_ref',       v_ticket.tx_ref,
                'ttl_minutes',  p_ttl_minutes,
                'reason',       'payment_pending_ttl_exceeded'
            ),
            jsonb_build_object('source', 'rpc:expire_pending_tickets', 'version', 1),
            NULL
        );

        v_count := v_count + 1;
    END LOOP;

    RETURN QUERY SELECT v_count;
END;
$$;

-- S005/S006/S007/S008 privilege trap: Supabase auto-grants EXECUTE to PUBLIC
-- (covers anon) on every new public-schema function. This sweep releases real
-- capacity slots reserved during real-money checkout — revoke broadly.
REVOKE EXECUTE ON FUNCTION public.expire_pending_tickets(INT)
    FROM PUBLIC, anon, authenticated;
