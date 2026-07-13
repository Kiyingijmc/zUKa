-- Migration: fn_confirm_ticket_payment_expired_recovery
-- Session: S030 (settlement-webhook-expired-recovery) — plan-gate ruling ①/②.
-- Parent: 20260703100000_qr_token_rotation.sql §3 (S012 — the LIVE body this
--         replaces: S007's 20260630180002 + the S012 qr_token rotation on the
--         ISSUED transition). Replaced whole, same signature, CREATE OR
--         REPLACE — RETURNS TABLE unchanged so no 42P13 drop needed.
--         LINEAGE NOTE (in-session finding): the first cut of this migration
--         was rebuilt from the S007 body (the file the session spec cited for
--         the :97 guard) and silently DROPPED the S012 rotation — caught by
--         s012 [1] in the full sweep before any gate. This is trap 9 / the
--         plan-gate LOW-2 in action: byte-preservation is proven against
--         pg_get_functiondef of the LIVE function, never against whichever
--         historical file a header cites.
--
-- WHY (R009-F2 half-2, RS029-F1): the S007 function hard-RAISEs for any status
-- other than PAYMENT_PENDING (bar the ISSUED/FAILED idempotent return). The TTL
-- sweep (20260702100000) can therefore orphan a genuinely PAID ticket: buyer
-- pays, the webhook rides Flutterwave's retry tail past the 90-min TTL
-- (20260711110000 = half-1), the sweep marks the ticket EXPIRED and releases
-- its capacity slot, and the late verified-successful webhook then errors
-- forever — the paid ticket is lost. This migration adds the EXPIRED-recovery
-- branch: EXACTLY inverting the sweep when there is room (re-reserve the slot
-- under the same tier FOR UPDATE the rest of the engine uses, resurrect to
-- ISSUED), and NEVER silently dropping a paid ticket when there is not
-- (REFUND_QUEUED + flag event for HUMAN refund action — ADR-014, wallet
-- frozen, no auto-refund; the queue is a tracked payable, money stays at the
-- PSP).
--
-- WHAT CHANGES vs the LIVE body (20260703100000 §3 — everything else
-- byte-preserved, verified against pg_get_functiondef, not this comment;
-- trap 9):
--   1. The idempotent no-op set gains REFUND_QUEUED + REFUNDED (both become
--      reachable via S030's own queue — a replay against either would
--      otherwise RAISE false 5xx alerts) and CHECKED_IN (A2c, ruled in:
--      door-sale → ISSUED → checked in minutes later → Flutterwave duplicate
--      delivery inside its 3×30-min retry window is a real Kampala scenario;
--      the duplicate must be a no-op, not an alert).
--   2. A v_status = 'EXPIRED' branch BEFORE the catch-all RAISE:
--      · p_status='failed'      → idempotent no-op (EXPIRED, already_processed
--        = true). NO capacity decrement — the sweep already released the slot
--        (20260702100000:92-96); decrementing again would corrupt
--        tickets_sold.
--      · p_status='successful'  → recovery:
--        (a) resurrection replay guard (zuka-security S030 HIGH-1): if a
--            PaymentIntentVerified event already exists for this ticket, it
--            was paid once before — EXPIRED is spec-overloaded with the
--            gift-window lapse (20260630130003:50), and a gift-expired ticket
--            still carries its original tx_ref. Refuse fail-loud. Uses
--            domain_events_aggregate_idx (20260630120001).
--        (b) amount/currency integrity guard, SAME MISMATCH posture as the
--            PAYMENT_PENDING path (flag, don't transition; event commits, no
--            RAISE) — compared against the FROZEN ticket.price_ugx, never a
--            tier re-read (a mid-flight tier price change must not defeat it).
--        (c) v_tier_id IS NULL → no capacity constraint exists (A1: NULL
--            capacity = unlimited; the sweep's own guard is IF v_tier_id IS
--            NOT NULL) → straight to resurrection, no tier lock, no increment.
--        (d) tier row locked FOR UPDATE (ticket→tier lock order — identical to
--            the sweep and this function's own failed-branch; no deadlock
--            cycle with initiate_ticket_purchase, which locks tier only).
--            Room (capacity IS NULL OR tickets_sold < capacity) → re-reserve
--            (tickets_sold + 1), ticket → ISSUED, events LAST.
--            Full → REFUND_QUEUED + flag event, capacity untouched.
--            Tier row GONE (v_tier_id non-null, no row) → REFUND_QUEUED,
--            never a silent no-op (zuka-security S030 MED-2).
--   3. All other statuses keep the catch-all RAISE byte-for-byte.
--
-- EVENTS (ruling ②, Vol 14 Ch15 registered same-commit, ADR-015):
--   room path  → PaymentIntentVerified + TicketPurchased + TicketResurrected.
--     TicketPurchased is emitted because it never fired for this ticket (it
--     expired before the webhook) — omitting it would silently undercount
--     real paid tickets in every downstream consumer (zuka-security MED-3,
--     founder-confirmed against 20260630180002:162). Payload mirrors the
--     original; TicketResurrected carries resurrected_from='EXPIRED'.
--   full path  → PaymentIntentVerified + PaidTicketRefundQueued. The flag
--     payload is human-executable (zuka-legal F3): flw_transaction_id,
--     amount_ugx, currency, queued_at, reason, plus ticket/tx/gathering/tier
--     refs — a human can execute the Flutterwave refund without guesswork.
--     By-reference only, no raw PII (ADR-025 posture; tx_ref is opaque
--     'ZKA-'||uuid).
--   All events are the LAST mutations in their path; no RAISE after any event
--   INSERT (trap 3).
--
-- Authority: S030 plan-gate rulings (founder 2026-07-13) · RS029-F1 / R009-F2
--            · Vol 14 Ch3/Ch10/Ch15 · ADR-014 · ADR-015 · API laws 1,2,5,7.
-- Posture unchanged: SECURITY DEFINER, service_role-only (webhook Edge
-- Function is the sole caller; it needs no edit — it branches only on
-- MISMATCH and logs+200s unknown statuses).
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.confirm_ticket_payment(
    p_tx_ref        TEXT,
    p_flw_tx_id     TEXT,
    p_status        TEXT,      -- 'successful' | 'failed' (Flutterwave v3 data.status values)
    p_amount_ugx    BIGINT,
    p_currency      TEXT
)
RETURNS TABLE (
    ticket_id           UUID,
    status              TEXT,
    already_processed   BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_ticket_id      UUID;
    v_ticket_ref     TEXT;
    v_gathering_id   UUID;
    v_owner_id       UUID;
    v_status         TEXT;
    v_price_ugx      BIGINT;
    v_tier_id        UUID;
    v_now            TIMESTAMPTZ := now();
    -- S030 recovery locals
    v_tier_capacity     INT;
    v_tier_tickets_sold INT;
    v_tier_found        BOOLEAN := false;
    v_has_room          BOOLEAN := false;
    v_refund_reason     TEXT;
BEGIN
    IF p_status NOT IN ('successful', 'failed') THEN
        RAISE EXCEPTION 'Unrecognised payment status %', p_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Locate and lock the ticket by tx_ref (stored at initiate_ticket_purchase).
    SELECT t.id, t.ticket_ref, t.gathering_id, t.owner_id, t.status, t.price_ugx,
           (t.attributes->>'tier_id')::uuid
      INTO v_ticket_id, v_ticket_ref, v_gathering_id, v_owner_id, v_status, v_price_ugx, v_tier_id
      FROM public.ticket t
     WHERE t.attributes->>'tx_ref' = p_tx_ref
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No ticket found for tx_ref %', p_tx_ref
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Idempotency: second delivery for an already-terminal ticket is a no-op.
    -- (This also means qr_token rotation happens exactly once — a re-delivered
    --  webhook will not re-rotate an already-ISSUED ticket.)
    -- S030 (A2): REFUND_QUEUED + REFUNDED join the set — both are reachable
    -- via this function's own recovery queue, and a Flutterwave replay against
    -- either must not raise a false 5xx alert. (A2c, ruled in): CHECKED_IN
    -- joins too — a door-sale ticket checked in inside the provider's
    -- 3×30-min retry window is already consummated; the duplicate is a no-op.
    IF v_status IN ('ISSUED', 'FAILED', 'CHECKED_IN', 'REFUND_QUEUED', 'REFUNDED') THEN
        RETURN QUERY SELECT v_ticket_id, v_status, true;
        RETURN;
    END IF;

    -- ── S030 EXPIRED-recovery branch (R009-F2 half-2) ────────────────────────
    IF v_status = 'EXPIRED' THEN
        IF p_status = 'failed' THEN
            -- The sweep already released the capacity slot when it expired the
            -- ticket (20260702100000:92-96); a late 'failed' confirms the
            -- reservation is dead. Idempotent-terminal: NO capacity touch — a
            -- second decrement would corrupt tickets_sold.
            RETURN QUERY SELECT v_ticket_id, v_status, true;
            RETURN;
        END IF;

        -- p_status = 'successful': a verified-successful payment for a swept
        -- ticket — the paid-ticket-lost class this session closes.

        -- (a) Resurrection replay guard (zuka-security HIGH-1): an
        -- already-paid ticket can NEVER be resurrected by a webhook. EXPIRED
        -- is spec-overloaded (payment-TTL lapse today; gift-window lapse per
        -- 20260630130003:50 when gifting lands) and a gift-expired ticket was
        -- paid and ISSUED once, still carrying its original tx_ref — a
        -- replayed/late delivery for that old tx_ref would pass the frozen-
        -- price guard. Positive proof discriminates: a payment-TTL-expired
        -- ticket has no PaymentIntentVerified event; a once-paid one does.
        IF EXISTS (
            SELECT 1
              FROM public.domain_events de
             WHERE de.aggregate_type = 'Ticket'
               AND de.aggregate_id   = v_ticket_id
               AND de.event_type     = 'PaymentIntentVerified'
        ) THEN
            RAISE EXCEPTION 'Ticket % (EXPIRED) was already paid once — a PaymentIntentVerified event exists; refusing webhook resurrection',
                v_ticket_id
                USING ERRCODE = 'check_violation';
        END IF;

        -- (b) Integrity guard — SAME posture as the PAYMENT_PENDING MISMATCH
        -- branch below: flag (event commits), do not transition (a mismatch
        -- means money may already be collected; ADR-014 requires a human),
        -- no RAISE (trap 3). Compared against the FROZEN ticket.price_ugx.
        IF p_currency <> 'UGX' OR p_amount_ugx <> v_price_ugx THEN
            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'Ticket', v_ticket_id, 'PaymentIntentFailed', 1,
                jsonb_build_object(
                    'ticket_id', v_ticket_id, 'tx_ref', p_tx_ref,
                    'reason', 'amount_or_currency_mismatch',
                    'expected_amount_ugx', v_price_ugx, 'received_amount', p_amount_ugx,
                    'received_currency', p_currency,
                    'ticket_status_at_delivery', 'EXPIRED'
                ),
                jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 2),
                NULL
            );
            RETURN QUERY SELECT v_ticket_id, 'MISMATCH'::text, false;
            RETURN;
        END IF;

        -- (c)/(d) Capacity: exactly invert the sweep where possible.
        IF v_tier_id IS NULL THEN
            -- A1 (founder-ruled): no tier = no capacity constraint (the sweep's
            -- own release is guarded IF v_tier_id IS NOT NULL) → straight to
            -- resurrection; no tier lock, no increment.
            v_has_room := true;
        ELSE
            -- Same tier-row FOR UPDATE the whole engine serializes on
            -- (initiate_ticket_purchase's check-and-reserve, this function's
            -- failed-branch release, the sweep's release). Ticket→tier lock
            -- order matches every existing path — no deadlock cycle.
            SELECT gt.capacity, gt.tickets_sold
              INTO v_tier_capacity, v_tier_tickets_sold
              FROM public.gathering_tier gt
             WHERE gt.id = v_tier_id
               FOR UPDATE;
            v_tier_found := FOUND;

            IF NOT v_tier_found THEN
                -- Tier row gone between sweep and recovery (zuka-security
                -- MED-2): never silent — the buyer paid; route to the queue.
                v_has_room      := false;
                v_refund_reason := 'tier_missing_at_recovery';
            ELSIF v_tier_capacity IS NULL OR v_tier_tickets_sold < v_tier_capacity THEN
                v_has_room := true;
            ELSE
                v_has_room      := false;
                v_refund_reason := 'tier_full_at_recovery';
            END IF;
        END IF;

        IF v_has_room THEN
            -- Re-reserve the slot the sweep released (only when a tier row
            -- exists and is locked above), then resurrect.
            IF v_tier_id IS NOT NULL AND v_tier_found THEN
                UPDATE public.gathering_tier
                   SET tickets_sold = tickets_sold + 1
                 WHERE id = v_tier_id;
            END IF;

            -- S012/C2 rotation applies to resurrection too: this IS an ISSUED
            -- transition (Vol 14 Ch 4), and rotating here additionally kills
            -- any QR the buyer captured before the sweep expired the ticket.
            UPDATE public.ticket
               SET status     = 'ISSUED',
                   qr_token   = gen_random_uuid(),
                   issued_at  = v_now,
                   version    = version + 1
             WHERE id = v_ticket_id;

            -- Events LAST (trap 3). PaymentIntentVerified (payment-layer
            -- truth), TicketPurchased (never fired for this ticket — expired
            -- before the webhook; omitting it undercounts real paid tickets),
            -- TicketResurrected (the recovery provenance, Ch15-registered
            -- this commit).
            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'Ticket', v_ticket_id, 'PaymentIntentVerified', 1,
                jsonb_build_object(
                    'ticket_id', v_ticket_id, 'tx_ref', p_tx_ref,
                    'flw_transaction_id', p_flw_tx_id,
                    'amount_ugx', p_amount_ugx, 'currency', p_currency
                ),
                jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 2),
                NULL
            );

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'Ticket', v_ticket_id, 'TicketPurchased', 1,
                jsonb_build_object(
                    'ticket_id', v_ticket_id, 'ticket_ref', v_ticket_ref,
                    'gathering_id', v_gathering_id, 'owner_id', v_owner_id,
                    'tier_id', v_tier_id, 'price_ugx', v_price_ugx,
                    'provenance_origin', 'purchase', 'status', 'ISSUED'
                ),
                jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 2),
                v_owner_id
            );

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'Ticket', v_ticket_id, 'TicketResurrected', 1,
                jsonb_build_object(
                    'ticket_id', v_ticket_id, 'ticket_ref', v_ticket_ref,
                    'gathering_id', v_gathering_id, 'owner_id', v_owner_id,
                    'tier_id', v_tier_id, 'tx_ref', p_tx_ref,
                    'flw_transaction_id', p_flw_tx_id,
                    'resurrected_from', 'EXPIRED'
                ),
                jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 2),
                NULL
            );

            RETURN QUERY SELECT v_ticket_id, 'ISSUED'::text, false;
            RETURN;
        ELSE
            -- NEVER silently drop a paid ticket: queue it for HUMAN refund
            -- action (ADR-014; wallet frozen — no auto-refund). Capacity
            -- untouched: this ticket's slot was released at the sweep and is
            -- now legitimately held by whoever bought it since.
            UPDATE public.ticket
               SET status  = 'REFUND_QUEUED',
                   version = version + 1
             WHERE id = v_ticket_id;

            -- Events LAST (trap 3). The flag payload is human-executable
            -- (zuka-legal F3): everything needed to execute the Flutterwave
            -- refund without guesswork. By-reference only — no raw PII.
            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'Ticket', v_ticket_id, 'PaymentIntentVerified', 1,
                jsonb_build_object(
                    'ticket_id', v_ticket_id, 'tx_ref', p_tx_ref,
                    'flw_transaction_id', p_flw_tx_id,
                    'amount_ugx', p_amount_ugx, 'currency', p_currency
                ),
                jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 2),
                NULL
            );

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'Ticket', v_ticket_id, 'PaidTicketRefundQueued', 1,
                jsonb_build_object(
                    'ticket_id', v_ticket_id, 'ticket_ref', v_ticket_ref,
                    'gathering_id', v_gathering_id, 'owner_id', v_owner_id,
                    'tier_id', v_tier_id, 'tx_ref', p_tx_ref,
                    'flw_transaction_id', p_flw_tx_id,
                    'amount_ugx', p_amount_ugx, 'currency', p_currency,
                    'queued_at', v_now,
                    'reason', v_refund_reason
                ),
                jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 2),
                NULL
            );

            RETURN QUERY SELECT v_ticket_id, 'REFUND_QUEUED'::text, false;
            RETURN;
        END IF;
    END IF;
    -- ── end S030 EXPIRED-recovery branch ─────────────────────────────────────

    IF v_status <> 'PAYMENT_PENDING' THEN
        RAISE EXCEPTION 'Ticket % is in status % — confirm_ticket_payment only accepts PAYMENT_PENDING',
            v_ticket_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Integrity guard: what Flutterwave confirms must match what we charged.
    --
    -- zuka-security finding (S007, HIGH — fixed): this branch previously
    -- INSERTed the PaymentIntentFailed event and then RAISE EXCEPTION'd in the
    -- same transaction — the exception aborted the transaction and rolled the
    -- event back with it, silently destroying the exact fraud signal this
    -- guard exists to preserve. Fixed: no exception. The event commits
    -- normally, the ticket is left PAYMENT_PENDING (unresolved — a mismatch
    -- means money may already be collected; ADR-014 requires a human to act,
    -- not an automated state transition), and the RETURNS TABLE `status`
    -- column signals 'MISMATCH' distinctly from the ticket's own status so the
    -- webhook caller can alert without a SQL exception.
    IF p_currency <> 'UGX' OR p_amount_ugx <> v_price_ugx THEN
        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket_id, 'PaymentIntentFailed', 1,
            jsonb_build_object(
                'ticket_id', v_ticket_id, 'tx_ref', p_tx_ref,
                'reason', 'amount_or_currency_mismatch',
                'expected_amount_ugx', v_price_ugx, 'received_amount', p_amount_ugx,
                'received_currency', p_currency
            ),
            jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 1),
            NULL
        );
        RETURN QUERY SELECT v_ticket_id, 'MISMATCH'::text, false;
        RETURN;
    END IF;

    IF p_status = 'successful' THEN
        -- S012/C2: rotate qr_token on the ISSUED transition (Vol 14 Ch 4).
        UPDATE public.ticket
           SET status     = 'ISSUED',
               qr_token   = gen_random_uuid(),
               issued_at  = v_now,
               version    = version + 1
         WHERE id = v_ticket_id;

        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket_id, 'PaymentIntentVerified', 1,
            jsonb_build_object(
                'ticket_id', v_ticket_id, 'tx_ref', p_tx_ref,
                'flw_transaction_id', p_flw_tx_id,
                'amount_ugx', p_amount_ugx, 'currency', p_currency
            ),
            jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 1),
            NULL
        );

        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket_id, 'TicketPurchased', 1,
            jsonb_build_object(
                'ticket_id', v_ticket_id, 'ticket_ref', v_ticket_ref,
                'gathering_id', v_gathering_id, 'owner_id', v_owner_id,
                'tier_id', v_tier_id, 'price_ugx', v_price_ugx,
                'provenance_origin', 'purchase', 'status', 'ISSUED'
            ),
            jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 1),
            v_owner_id
        );

        RETURN QUERY SELECT v_ticket_id, 'ISSUED'::text, false;
    ELSE
        -- p_status = 'failed': release the reserved capacity slot, mark ticket FAILED.
        UPDATE public.ticket
           SET status  = 'FAILED',
               version = version + 1
         WHERE id = v_ticket_id;

        IF v_tier_id IS NOT NULL THEN
            UPDATE public.gathering_tier
               SET tickets_sold = GREATEST(tickets_sold - 1, 0)
             WHERE id = v_tier_id;
        END IF;

        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket_id, 'PaymentIntentFailed', 1,
            jsonb_build_object(
                'ticket_id', v_ticket_id, 'tx_ref', p_tx_ref,
                'flw_transaction_id', p_flw_tx_id, 'reason', 'flutterwave_status_failed'
            ),
            jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 1),
            NULL
        );

        RETURN QUERY SELECT v_ticket_id, 'FAILED'::text, false;
    END IF;
END;
$$;

-- Webhook-only: never callable by a logged-in buyer (see the S007 posture note
-- in the parent migration — a buyer calling this with a fabricated tx_ref +
-- status='successful' would self-issue a free ticket; with S030, could also
-- self-resurrect). Grants re-stated because CREATE OR REPLACE preserves the
-- existing ACL but the posture must survive a from-scratch apply of this file
-- ordering; effective ACL re-verified in s027 (trap 1).
REVOKE EXECUTE ON FUNCTION public.confirm_ticket_payment(TEXT, TEXT, TEXT, BIGINT, TEXT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_ticket_payment(TEXT, TEXT, TEXT, BIGINT, TEXT)
    TO service_role;
