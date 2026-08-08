-- Migration: guard_money_entry_rpcs
-- Spec: docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md §3.6
-- ORR §2.1. The FAILS CLOSED half of the per-path posture (founder decision).
-- Money, entry, and scanner-session paths refuse a below-floor client, because
-- proceeding against a contract the client does not understand is dangerous.
--
-- METHOD: each body below was dumped from live pg_get_functiondef and re-emitted
-- with a BYTE-IDENTICAL SIGNATURE. No DROP. Grants, exact-signature test teeth,
-- and s018_concurrency/run_all.sh are therefore all untouched.
--
-- A wrong arity here would NOT error — it would create an OVERLOAD, leaving the
-- original live and granted with the guard on a function nothing calls. Two
-- signatures in the plan were wrong for exactly this reason (see 324eda0), which
-- is why these come from the database, not from a file.
--
-- The only change to each body is one line, first inside the outermost BEGIN:
--     PERFORM public._assert_client_contract();

-- ===================== initiate_ticket_purchase =====================
CREATE OR REPLACE FUNCTION public.initiate_ticket_purchase(p_gathering_id uuid, p_tier_id uuid, p_idempotency_key uuid DEFAULT NULL::uuid)
 RETURNS TABLE(ticket_id uuid, ticket_ref text, amount_ugx bigint, tx_ref text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_vendor_category_id UUID;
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
    RETURN QUERY SELECT * FROM public._issue_pending_ticket(p_gathering_id, p_tier_id, p_idempotency_key);
END;
$function$

;

-- ===================== confirm_ticket_payment =====================
CREATE OR REPLACE FUNCTION public.confirm_ticket_payment(p_tx_ref text, p_flw_tx_id text, p_status text, p_amount_ugx bigint, p_currency text)
 RETURNS TABLE(ticket_id uuid, status text, already_processed boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    v_gathering_status  TEXT;
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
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

        -- (c) Gathering-terminal guard (RS030-F1 — S031). A verified-successful
        -- late webhook must NEVER resurrect a ticket into a dead Gathering: the
        -- buyer paid, the ticket would confer nothing, and no human would be
        -- flagged (pre-S031 this delivery silently succeeded into a useless
        -- state). Route it to the same REFUND_QUEUED human queue this function
        -- already owns — ADR-014, wallet frozen, no auto-refund.
        --
        -- The gathering row is read UNLOCKED, deliberately (RS028-F4
        -- advisory-class TOCTOU). Locking it here would be semantically
        -- POINTLESS, not merely deadlock-risky: this guard has no serialization
        -- semantics to protect — even a locked read cannot stop a gathering
        -- ENDing 1ms after the ticket resurrects. A lock would buy zero
        -- invariant and put a row lock on a hot row in the money path.
        -- ticket.gathering_id is NOT NULL REFERENCES gathering(id) ON DELETE
        -- RESTRICT (20260630130003_ticket.sql:26), so the row always exists and
        -- v_gathering_status can never be NULL.
        SELECT g.status INTO v_gathering_status
          FROM public.gathering g
         WHERE g.id = v_gathering_id;

        -- (c)/(d) Capacity: exactly invert the sweep where possible — unless the
        -- gathering is terminal. Gathering-terminal takes PRECEDENCE over
        -- tier-full as the recorded reason (a dead gathering's room is
        -- irrelevant), and takes NO tier lock. It sets the same two routing
        -- locals the tier paths set and falls into the SHARED refund block
        -- below — so the terminal route reuses that block's single
        -- PaymentIntentVerified emit and cannot drift from the tier-full route
        -- (zuka-security C4). That emit is payment-layer truth; it does NOT arm
        -- the HIGH-1 replay guard for THIS ticket — once REFUND_QUEUED, a replay
        -- short-circuits in the idempotent no-op set and never reaches HIGH-1
        -- (RS031-F1 repair; s027[19] proves the no-op, not the arming).
        IF v_gathering_status IN ('ENDED', 'CLOSED', 'CANCELLED') THEN
            v_has_room      := false;
            v_refund_reason := 'gathering_terminal_at_recovery';
        ELSIF v_tier_id IS NULL THEN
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

    -- ── S091 REVOKED-credential branch (RS091-F1) ────────────────────────────
    -- remove_vendor (20260731100000) introduced ticket.status = 'REVOKED' — the
    -- first status value this function had never seen. A vendor credential is
    -- minted THROUGH initiate_ticket_purchase (20260708110001:188-192): it is
    -- PAYMENT_PENDING carrying a live Flutterwave tx_ref for the whole MoMo
    -- confirm + retry window, which is exactly when an organiser removes a
    -- no-show. Before this branch the delivery fell through to the
    -- `<> 'PAYMENT_PENDING'` RAISE below, flutterwave-webhook 500'd
    -- (functions/flutterwave-webhook/index.ts:150-153), Flutterwave retried
    -- 3x30min and 500'd each time, and real money sat at the PSP against a dead
    -- credential with NOTHING in the human refund queue. Same posture as every
    -- other terminal route in this function: never drop a paid ticket silently.
    IF v_status = 'REVOKED' THEN
        IF p_status = 'failed' THEN
            -- Nothing was collected, so nothing is owed. CAPACITY: the slot of a
            -- never-paid credential was ALREADY released at revocation
            -- (remove_vendor, RS091-F2) — decrementing again here would corrupt
            -- tickets_sold. Same idempotent-terminal shape as EXPIRED + failed.
            RETURN QUERY SELECT v_ticket_id, v_status, true;
            RETURN;
        END IF;

        -- (a) Already-paid replay guard — the EXPIRED HIGH-1 discriminator,
        -- reused. remove_vendor also accepts ISSUED and CHECKED_IN credentials:
        -- those were paid once, already carry a PaymentIntentVerified, and keep
        -- their tier slot. A re-delivered/late webhook for that old tx_ref must
        -- NOT queue a second refund for money already verified. Unlike HIGH-1
        -- this NO-OPs instead of RAISEing: raising is precisely what re-creates
        -- the webhook 500-loop this branch exists to kill, and the duplicate
        -- delivery is already recorded upstream by the provider.
        IF EXISTS (
            SELECT 1
              FROM public.domain_events de
             WHERE de.aggregate_type = 'Ticket'
               AND de.aggregate_id   = v_ticket_id
               AND de.event_type     = 'PaymentIntentVerified'
        ) THEN
            RETURN QUERY SELECT v_ticket_id, v_status, true;
            RETURN;
        END IF;

        -- (b) Integrity guard, ahead of any refund routing (S007/S031 posture,
        -- and the EXPIRED branch's own ordering): a sum we do not trust is
        -- FLAGGED for a human, never queued as a refund. The event commits, the
        -- ticket does not transition, and there is no RAISE (trap 3). Compared
        -- against the FROZEN ticket.price_ugx — the credential fee.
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
                    'ticket_status_at_delivery', 'REVOKED'
                ),
                jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 2),
                NULL
            );
            RETURN QUERY SELECT v_ticket_id, 'MISMATCH'::text, false;
            RETURN;
        END IF;

        -- (c) A genuine verified payment for a credential the organiser revoked
        -- before it could confirm. Route it to the EXISTING human refund queue
        -- (ADR-014 — a human executes the Flutterwave refund; wallet frozen; the
        -- money stays at the PSP). No new event type and no Vol 14 Ch15 edit: a
        -- fifth `reason` value on PaidTicketRefundQueued, exactly the precedent
        -- this file's header records for the fourth.
        -- CAPACITY: deliberately untouched. remove_vendor released this slot at
        -- revocation (never-paid case, RS091-F2); releasing here too would be a
        -- second decrement for one reservation.
        v_refund_reason := 'credential_revoked_before_confirmation';

        UPDATE public.ticket
           SET status  = 'REFUND_QUEUED',
               version = version + 1
         WHERE id = v_ticket_id;

        -- Events LAST (trap 3). Both emitters are the refund routes' emitters
        -- above (PaymentIntentVerified + PaidTicketRefundQueued; NO
        -- TicketPurchased — this credential never became a live listing); only
        -- the recorded reason differs, through v_refund_reason set above.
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
    -- ── end S091 REVOKED-credential branch ───────────────────────────────────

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
        -- ── S032 in-flight gathering-terminal guard (RS031 "Next build") ─────
        -- A verified-successful payment must NOT be ISSUED into a dead Gathering.
        -- Unlike S031's EXPIRED-recovery path (the sweep had already released the
        -- slot), this PAYMENT_PENDING ticket still HOLDS its reserved tier slot,
        -- so the terminal route must RELEASE it (founder ruling Q1 — required for
        -- capacity honesty, not merely defensible: a held slot on a dead tier is
        -- a phantom reservation counting a REFUND_QUEUED, not ISSUED, ticket).
        -- Gathering read UNLOCKED (RS028-F4 advisory class; a lock cannot stop a
        -- gathering ENDing 1ms later — zero invariant, hot-row lock avoided).
        -- gathering_id is NOT NULL REFERENCES gathering(id) ON DELETE RESTRICT
        -- (20260630130003_ticket.sql:26) → v_gathering_status is never NULL.
        -- Fires on p_status='successful' ONLY: a FAILED payment into a terminal
        -- gathering still goes FAILED + releases below — no refund is owed on a
        -- failed payment (founder correctness pin).
        SELECT g.status INTO v_gathering_status
          FROM public.gathering g
         WHERE g.id = v_gathering_id;

        IF v_gathering_status IN ('ENDED', 'CLOSED', 'CANCELLED') THEN
            -- Route the paid ticket to the EXISTING human refund queue
            -- (ADR-014, wallet frozen, funds stay at the PSP). Distinct reason
            -- so ops can tell the in-flight case from S031's late-recovery case.
            v_refund_reason := 'gathering_terminal_at_payment';

            UPDATE public.ticket
               SET status  = 'REFUND_QUEUED',
                   version = version + 1
             WHERE id = v_ticket_id;

            -- RELEASE the still-held reserved slot — byte-mirror of the failed
            -- branch below (bare row-locked UPDATE, GREATEST clamp; ticket→tier
            -- order under the ticket FOR UPDATE already held; no new lock class).
            IF v_tier_id IS NOT NULL THEN
                UPDATE public.gathering_tier
                   SET tickets_sold = GREATEST(tickets_sold - 1, 0)
                 WHERE id = v_tier_id;
            END IF;

            -- Events LAST (trap 3). Emitters BYTE-IDENTICAL to the EXPIRED refund
            -- path's (PaymentIntentVerified + PaidTicketRefundQueued; NO
            -- TicketPurchased — never purchased into a live gathering). The
            -- recorded reason differs only via v_refund_reason set above.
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
$function$

;

-- ===================== claim_free_ticket =====================
CREATE OR REPLACE FUNCTION public.claim_free_ticket(p_gathering_id uuid, p_tier_id uuid)
 RETURNS TABLE(ticket_id uuid, ticket_ref text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_uid          UUID;
    v_person_id           UUID;
    v_recent_claims       INT;
    v_gathering_status    TEXT;
    v_tier_price_ugx      BIGINT;
    v_tier_capacity       INT;
    v_tier_tickets_sold   INT;
    v_tier_is_active      BOOLEAN;
    v_tier_vendor_cat_id  UUID;
    v_ticket_type         TEXT;
    v_ticket_id           UUID;
    v_ticket_ref          TEXT;
    v_existing            UUID;
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    -- Auth guard — a free ticket still binds to an authenticated Person.
    -- auth.uid(), never current_user (trap #2 — current_user is the owner).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to claim a free ticket'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- (1) Velocity — FIRST, before any gathering/tier lookup, so a rate-limited
    -- caller never touches gathering_tier or inserts a ticket. Advisory lock
    -- keyed on the Person serialises this Person's concurrent calls (auto-
    -- released at txn end); different Persons never contend. Counts THIS
    -- Person's own TicketClaimed events in the trailing 10 minutes (indexed by
    -- domain_events_recorded_by_type_occurred_idx, S010 parent migration).
    PERFORM pg_advisory_xact_lock(hashtext(v_person_id::text));

    SELECT count(*) INTO v_recent_claims
      FROM public.domain_events
     WHERE recorded_by = v_person_id
       AND event_type = 'TicketClaimed'
       AND occurred_at > now() - interval '10 minutes';

    IF v_recent_claims >= 5 THEN
        RAISE EXCEPTION 'Too many claim attempts — wait a few minutes and try again'
            USING ERRCODE = 'ZK429';
    END IF;

    -- (2) Gathering must be in a claimable state (mirror _issue_pending_ticket).
    SELECT status INTO v_gathering_status
      FROM public.gathering
     WHERE id = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Gathering-status test SOURCED from the shared _tier_is_open (S054): identity
    -- args for the tier sub-conditions (active=true, capacity NULL, sold 0) collapse
    -- it to exactly (v_gathering_status IN ('PUBLISHED','ACTIVE','LIVE')). Checked
    -- BEFORE the tier row lock, as before (fail-fast). ERRCODE/message unchanged.
    IF NOT public._tier_is_open(true, NULL, 0, v_gathering_status) THEN
        RAISE EXCEPTION 'Cannot claim a ticket for gathering % in status % (must be PUBLISHED, ACTIVE or LIVE)',
            p_gathering_id, v_gathering_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- (3) SINGLE locked tier read — the SAME tier-row FOR UPDATE lock
    -- initiate_ticket_purchase takes (:150-156), so free claims and paid intents
    -- serialize on ONE tier's capacity. is_active / price / vendor / capacity
    -- all evaluate below under this one held lock.
    SELECT price_ugx, capacity, tickets_sold, is_active, tier_name, vendor_category_id
      INTO v_tier_price_ugx, v_tier_capacity, v_tier_tickets_sold,
           v_tier_is_active, v_ticket_type, v_tier_vendor_cat_id
      FROM public.gathering_tier
     WHERE id = p_tier_id
       AND gathering_id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tier % not found for gathering %', p_tier_id, p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Tier-active test SOURCED from the shared _tier_is_open (S054): identity args
    -- (capacity NULL, sold 0, status ticketable) collapse it to exactly
    -- v_tier_is_active. ERRCODE/message unchanged.
    IF NOT public._tier_is_open(v_tier_is_active, NULL, 0, 'PUBLISHED') THEN
        RAISE EXCEPTION 'Tier % is not active', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- (4) PRICE-SPACE PARTITION — free claims take price_ugx = 0 ONLY. The
    -- honest inverse of initiate's <= 0 reject: together they exactly partition
    -- the (>= 0) price space. (A claim-vs-purchase ROUTING rule, not an "open"
    -- condition — deliberately OUT of _tier_is_open's scope, S040.)
    IF v_tier_price_ugx <> 0 THEN
        RAISE EXCEPTION 'Tier % is a paid tier — use the purchase flow, not the free-claim path', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- (5) Vendor-tier reject (S026 / RS024-F1): a vendor slot is never a free
    -- attendee ticket — it is acquired only via register_vendor_credential.
    IF v_tier_vendor_cat_id IS NOT NULL THEN
        RAISE EXCEPTION 'Tier % is a vendor tier and cannot be claimed as a free attendee ticket', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- (6) Capacity under the held lock. Sold-out BOOLEAN now SOURCED from the shared
    -- _tier_is_open (S054): identity args (active=true, status ticketable) collapse
    -- _tier_is_open(true, cap, sold, 'PUBLISHED') to (cap IS NULL OR sold < cap), so
    -- its NEGATION is the sold-out test (cap IS NOT NULL AND sold >= cap) — byte-
    -- equivalent to the prior inline test, NULL capacity still never sold out.
    -- >>> S029 ZK410 (PRESERVED, do NOT regress): sold out is a distinct code and the
    --     message carries no count (founder ruling ②/③). Same code as the paid
    --     engine's sold-out reject. Only the boolean's SOURCE changed this session.
    IF NOT public._tier_is_open(true, v_tier_capacity, v_tier_tickets_sold, 'PUBLISHED') THEN
        RAISE EXCEPTION 'Tier % is sold out', p_tier_id
            USING ERRCODE = 'ZK410';
    END IF;
    -- <<< end S029 ZK410 delta

    -- (7) Dedupe pre-check — one LIVE free ticket per (Person, Gathering),
    -- keyed on original_purchaser_id (immutable claimer identity). Friendly
    -- path; the partial UNIQUE index is the race backstop, and both surface
    -- ZK409 so §7.2b renders the already-claimed copy either way.
    SELECT id INTO v_existing
      FROM public.ticket
     WHERE original_purchaser_id = v_person_id
       AND gathering_id = p_gathering_id
       AND provenance_origin = 'free_claim'
       AND status IN ('ISSUED','CHECKED_IN')
     LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'You already have a free ticket for this gathering'
            USING ERRCODE = 'ZK409';
    END IF;

    -- ticket_type: derive from tier_name when it matches a known class, else
    -- 'standard' (mirror _issue_pending_ticket:179-184).
    v_ticket_type := lower(v_ticket_type);
    IF v_ticket_type NOT IN ('standard','group','table','vip','streaming','comp','staff') THEN
        v_ticket_type := 'standard';
    END IF;

    -- Consume the capacity slot under the held lock.
    UPDATE public.gathering_tier
       SET tickets_sold = tickets_sold + 1
     WHERE id = p_tier_id;

    -- Issue the ticket, born ISSUED (no PAYMENT_PENDING hold; qr_token set now,
    -- no rotation point). The partial UNIQUE index is the dedupe race backstop:
    -- a concurrent double-submit that slips past the pre-check aborts here with
    -- unique_violation, re-raised as ZK409 so BOTH paths return one signal.
    BEGIN
        INSERT INTO public.ticket (
            gathering_id,
            owner_id,
            original_purchaser_id,
            ticket_type,
            status,
            provenance_origin,
            price_ugx,
            qr_token,
            attributes
        )
        VALUES (
            p_gathering_id,
            v_person_id,
            v_person_id,
            v_ticket_type,
            'ISSUED',
            'free_claim',
            0,
            gen_random_uuid(),
            jsonb_build_object('tier_id', p_tier_id)
        )
        RETURNING ticket.id, ticket.ticket_ref
             INTO v_ticket_id, v_ticket_ref;
    EXCEPTION WHEN unique_violation THEN
        RAISE EXCEPTION 'You already have a free ticket for this gathering'
            USING ERRCODE = 'ZK409';
    END;

    -- Emit TicketClaimed LAST (trap #3 — an event INSERT followed by a RAISE in
    -- the same txn rolls the event back). A successful claim persists exactly
    -- one event; a rejected claim emits none. IDs by reference only (trap #6 —
    -- no raw PII); no qr_token (no token leak into the append-only store).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'TicketClaimed',
        1,
        jsonb_build_object(
            'ticket_id',         v_ticket_id,
            'ticket_ref',        v_ticket_ref,
            'gathering_id',      p_gathering_id,
            'tier_id',           p_tier_id,
            'owner_id',          v_person_id,
            'provenance_origin', 'free_claim',
            'price_ugx',         0,
            'status',            'ISSUED'
        ),
        jsonb_build_object('source', 'rpc:claim_free_ticket', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref;
END;
$function$

;

-- ===================== check_in_ticket =====================
CREATE OR REPLACE FUNCTION public.check_in_ticket(p_qr_token uuid, p_operator_pin text)
 RETURNS TABLE(ticket_id uuid, person_id uuid, gathering_id uuid, checked_in_at timestamp with time zone, vendor_lock_message text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_ticket_id     UUID;
    v_ticket_ref    TEXT;
    v_gathering_id  UUID;
    v_owner_id      UUID;
    v_status        TEXT;
    v_expires_at    TIMESTAMPTZ;
    v_session_id    UUID;
    v_session_kinds TEXT[];
    v_now           TIMESTAMPTZ := now();
    -- vendor-branch locals (S019)
    v_ticket_type       TEXT;
    v_vendor_team_id    UUID;
    v_vendor_company_id UUID;
    v_fee_cleared       BOOLEAN;
    v_company_name      TEXT;
    v_outstanding_ugx   BIGINT;
    v_vendor_presence_id UUID;
    v_vendor_lock_message TEXT;
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    SELECT t.id, t.ticket_ref, t.gathering_id, t.owner_id, t.status, t.expires_at,
           t.ticket_type, t.vendor_team_id
      INTO v_ticket_id, v_ticket_ref, v_gathering_id, v_owner_id, v_status, v_expires_at,
           v_ticket_type, v_vendor_team_id
      FROM public.ticket t
     WHERE t.qr_token = p_qr_token
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No ticket found for the provided QR token'
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_status = 'CHECKED_IN' THEN
        RAISE EXCEPTION 'Ticket % has already been checked in', v_ticket_id
            USING ERRCODE = '23505';
    END IF;

    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION 'Ticket % cannot be checked in from status % (must be ISSUED)',
            v_ticket_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_expires_at IS NOT NULL AND v_expires_at < v_now THEN
        RAISE EXCEPTION 'QR token for ticket % expired at %', v_ticket_id, v_expires_at
            USING ERRCODE = 'check_violation';
    END IF;

    -- S013 fix 1: verify the PIN FIRST. A CORRECT PIN is NEVER gated by the
    -- throttle, so a wrong-PIN burst can never lock out a legitimate operator —
    -- closing the denial-of-entry the zuka-security gate flagged (HIGH): the key
    -- here is gathering_id, shared across a venue's gates, so throttling BEFORE
    -- the PIN check would let one live ticket + 10 wrong PINs block the whole
    -- gate. The throttle now applies ONLY to the wrong-PIN path, and correct-PIN
    -- entry never touches the advisory lock either (dissolves the hot-key smell).
    --
    -- S061: resolve on the PIN ALONE and pull the session's kind scope with it.
    -- The kind is deliberately NOT a WHERE predicate (RS061-F1) — otherwise an
    -- out-of-scope scan reaches the throttle below on a CORRECT PIN.
    SELECT s.id, s.authorized_kinds INTO v_session_id, v_session_kinds
      FROM public.scanner_session s
     WHERE s.gathering_id = v_gathering_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > v_now)
       AND crypt(p_operator_pin, s.pin_hash) = s.pin_hash
     LIMIT 1;

    IF NOT FOUND THEN
        -- Genuinely wrong PIN: no active session on this gathering matches it.
        -- Throttle the WRONG-guess rate only: assert first (RAISE ZK423 once >= N
        -- wrong in the window; this also self-caps row growth), else record the
        -- failure and DENY by empty result. The record path must NOT raise or the
        -- row rolls back (trap #3) and the counter never accumulates.
        PERFORM public._pin_throttle_assert(v_gathering_id, 10, interval '10 minutes');
        PERFORM public._pin_throttle_note_failure(v_gathering_id);
        RETURN;
    END IF;

    -- S061 kind scope (one-bit rule). Correct PIN, but this session is not
    -- authorized for this ticket's kind → deny with the SAME 0-row shape as a
    -- wrong PIN, WITHOUT touching the throttle: the PIN was right, so this is not
    -- a wrong-guess event and must not consume the gathering's lockout budget or
    -- pollute scanner_pin_attempt (RS061-F1). PIN uniqueness per gathering — which
    -- makes "the session that matched" the RIGHT session — is enforced at create
    -- time (RS061-F2).
    -- Fail-closed: written so a NULL v_ticket_type (unreachable today — ticket.
    -- ticket_type is NOT NULL — but the three-valued logic must not admit) denies.
    IF v_session_kinds IS NOT NULL
       AND COALESCE(v_ticket_type = ANY(v_session_kinds), false) = false THEN
        RETURN;
    END IF;

    UPDATE public.ticket
       SET status            = 'CHECKED_IN',
           qr_token          = NULL,
           redeemed_token_fp = encode(digest(p_qr_token::text, 'sha256'), 'hex'),
           redeemed_at       = v_now,
           version           = version + 1
     WHERE id = v_ticket_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'TicketCheckedIn',
        1,
        jsonb_build_object(
            'ticket_id',           v_ticket_id,
            'ticket_ref',          v_ticket_ref,
            'gathering_id',        v_gathering_id,
            'person_id',           v_owner_id,
            'checked_in_at',       v_now,
            'operator_session_id', v_session_id
        ),
        jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
        NULL
    );

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'AttendanceSeedRecord',
        1,
        jsonb_build_object(
            'ticket_id',           v_ticket_id,
            'person_id',           v_owner_id,
            'gathering_id',        v_gathering_id,
            'checked_in_at',       v_now,
            'operator_session_id', v_session_id
        ),
        jsonb_build_object(
            'source',  'rpc:check_in_ticket',
            'version', 1,
            'note',    'Vol 10 Ch11 seed — Memory OS realises to Memory entity at DRL-1'
        ),
        NULL
    );

    -- ------------------------------------------------------------------
    -- VENDOR BRANCH (S019). Runs only for ticket_type = 'vendor' — the 99%
    -- attendee path never enters this block. "No scan, no listing":
    -- activation/block happens in this same transaction as the check-in
    -- above, so no listing can go live without a real scan and no second
    -- call can be skipped or replayed.
    -- ------------------------------------------------------------------
    IF v_ticket_type = 'vendor' THEN
        -- Plain read, NO FOR UPDATE (R018 deadlock note) — this function never
        -- takes a lock on vendor_company, so it cannot lock-order-cycle with
        -- settle_commission_debt()'s / the S018 trigger's FOR UPDATE on that
        -- same row.
        SELECT vt.vendor_company_id, vc.fee_cleared, vc.name
          INTO v_vendor_company_id, v_fee_cleared, v_company_name
          FROM public.vendor_team vt
          JOIN public.vendor_company vc ON vc.id = vt.vendor_company_id
         WHERE vt.id = v_vendor_team_id;

        IF NOT FOUND THEN
            -- Malformed/unlinked vendor credential (no vendor_team_id, or a
            -- dangling one). Not reachable via a real register_vendor_credential()
            -- issuance (Session D always sets vendor_team_id) — but a directly
            -- seeded/malformed row must not crash an otherwise-successful
            -- check-in. Treated as blocked, never raised (trap #3): the
            -- attendee's own check-in already committed above.
            v_vendor_lock_message := 'Vendor credential has no linked team — listing cannot activate.';

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'VendorPresence',
                v_ticket_id,
                'VendorPresenceBlocked',
                1,
                jsonb_build_object(
                    'credential_id', v_ticket_id,
                    'gathering_id',  v_gathering_id,
                    'reason',        'no_vendor_team_linked'
                ),
                jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
                NULL
            );
        ELSIF v_fee_cleared THEN
            INSERT INTO public.vendor_presence (
                vendor_team_id, gathering_id, credential_id, status, activated_at
            )
            VALUES (
                v_vendor_team_id, v_gathering_id, v_ticket_id, 'LIVE', v_now
            )
            RETURNING id INTO v_vendor_presence_id;

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'VendorPresence',
                v_vendor_presence_id,
                'VendorPresenceActivated',
                1,
                jsonb_build_object(
                    'vendor_presence_id', v_vendor_presence_id,
                    'vendor_team_id',     v_vendor_team_id,
                    'vendor_company_id',  v_vendor_company_id,
                    'gathering_id',       v_gathering_id,
                    'credential_id',      v_ticket_id,
                    'activated_at',       v_now
                ),
                jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
                NULL
            );
        ELSE
            -- Locked. Outstanding balance — same aggregate the S018 trigger /
            -- settle_commission_debt() use — only computed on this rare path
            -- (no added latency to the common LIVE case).
            SELECT COALESCE(
                       SUM(CASE WHEN cdl.entry_type = 'accrual'
                                THEN cdl.amount_ugx
                                ELSE -cdl.amount_ugx
                           END),
                       0
                   )
              INTO v_outstanding_ugx
              FROM public.commission_debt_ledger cdl
             WHERE cdl.vendor_company_id = v_vendor_company_id;

            v_vendor_lock_message := format(
                'Listing locked. %s has an unsettled platform fee of UGX %s. Settle to go live.',
                v_company_name, v_outstanding_ugx
            );

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'VendorPresence',
                v_ticket_id,
                'VendorPresenceBlocked',
                1,
                jsonb_build_object(
                    'vendor_team_id',    v_vendor_team_id,
                    'vendor_company_id', v_vendor_company_id,
                    'gathering_id',      v_gathering_id,
                    'credential_id',     v_ticket_id,
                    'outstanding_ugx',   v_outstanding_ugx,
                    'reason',            'fee_not_cleared'
                ),
                jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
                NULL
            );
        END IF;
    END IF;

    RETURN QUERY SELECT v_ticket_id, v_owner_id, v_gathering_id, v_now, v_vendor_lock_message;
END;
$function$

;

-- ===================== create_scanner_session =====================
CREATE OR REPLACE FUNCTION public.create_scanner_session(p_gathering_id uuid, p_pin text, p_authorized_kinds text[] DEFAULT NULL::text[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_caller_uid          UUID;
    v_person_id           UUID;
    v_gathering_organiser UUID;
    v_gathering_ends_at   TIMESTAMPTZ;
    v_session_id          UUID;
    v_now                 TIMESTAMPTZ := now();
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a scanner session'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_pin IS NULL OR p_pin !~ '^[0-9]{6}$' THEN
        RAISE EXCEPTION 'Operator PIN must be exactly 6 digits (0–9)'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Kind scope (CONCEPT_Scanner_Pro §11). NULL = unscoped/all kinds. A provided
    -- array must be NON-EMPTY — checked here for a message that tells the caller
    -- what to pass instead. MEMBERSHIP (unknown kinds, NULL elements) is left to
    -- the scanner_session_authorized_kinds_valid CHECK on the INSERT below, which
    -- raises the same check_violation SQLSTATE — see RS061-F4 in the header: the
    -- value list is deliberately NOT duplicated into this function.
    IF p_authorized_kinds IS NOT NULL AND cardinality(p_authorized_kinds) = 0 THEN
        RAISE EXCEPTION 'authorized_kinds, when provided, must be non-empty (pass NULL for an unscoped session)'
            USING ERRCODE = 'check_violation';
    END IF;

    -- RS090-SEC HIGH-3(a): also read ends_at in this SAME locking SELECT —
    -- it already validates the gathering exists/is organiser-owned, so the
    -- expiry input is fetched at no extra query cost.
    SELECT organiser_id, ends_at INTO v_gathering_organiser, v_gathering_ends_at
      FROM public.gathering
     WHERE id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_gathering_organiser <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering % — cannot create scanner session',
            v_person_id, p_gathering_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- RS061-F2: PIN uniqueness within a gathering's ACTIVE sessions. check_in_ticket
    -- resolves whichever active session matches the PIN; now that sessions carry
    -- DIFFERENT authority, a reused PIN would let an unscoped session answer for a
    -- scoped one and silently void the kind boundary. Enforced here because no
    -- constraint can express it (bcrypt salts defeat UNIQUE(gathering_id, pin_hash)).
    -- Runs under the gathering row's FOR UPDATE above, so two concurrent creates on
    -- the same gathering serialise and cannot both pass this check. Organiser path
    -- only: a handful of bcrypt comparisons here is latency the 60-second Go Live
    -- proof never sees.
    IF EXISTS (
        SELECT 1
          FROM public.scanner_session s
         WHERE s.gathering_id = p_gathering_id
           AND s.is_active = true
           AND (s.expires_at IS NULL OR s.expires_at > v_now)
           AND crypt(p_pin, s.pin_hash) = s.pin_hash
    ) THEN
        RAISE EXCEPTION 'PIN already in use by an active scanner session for this gathering — choose a different PIN'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.scanner_session (
        gathering_id,
        operator_person_id,
        pin_hash,
        is_active,
        authorized_kinds,
        expires_at
    )
    VALUES (
        p_gathering_id,
        v_person_id,
        crypt(p_pin, gen_salt('bf', 10)),   -- S013: cost 6 -> 10
        true,
        p_authorized_kinds,
        -- RS090-SEC HIGH-3(a), widened by the S090 founder ratification
        -- (decision 7): server-set, no client parameter. Bounds a session
        -- id+PIN to a finite window instead of forever — a leaked fp/
        -- admit_key is only useful until the LATER of (event end + 6h
        -- grace) and (creation + 12h floor), capped by a 30-day ceiling,
        -- never permanently.
        -- gathering.ends_at is NOT NULL in this schema; the 24h fallback
        -- inside the COALESCE is defense-in-depth only, never expected to
        -- fire. The inner GREATEST is what protects the legitimate case:
        -- without it, a gathering whose ends_at has ALREADY PASSED (or is
        -- due very soon) would mint a session that is born expired or
        -- expires mid-event, blocking legitimate post-hoc reconciliation
        -- the morning after — the 12h floor guarantees every session
        -- survives at least half a day from creation regardless of how
        -- ends_at is set. The outer LEAST protects against the opposite
        -- failure: GREATEST alone only raises a floor, it never caps the
        -- top end, so a mis-set or hostile `ends_at` years out would
        -- otherwise mint a years-long session — the exact unbounded-burn-
        -- key posture HIGH-3 exists to kill (ADR-023 Addendum A4's burn-
        -- authority trade-off is accepted only under a bounded window).
        -- 30 days comfortably covers any legitimate multi-day festival
        -- gathering while keeping the bound meaningful.
        LEAST(
            GREATEST(
                COALESCE(v_gathering_ends_at, v_now + interval '24 hours') + interval '6 hours',
                v_now + interval '12 hours'
            ),
            v_now + interval '30 days'
        )
    )
    RETURNING id INTO v_session_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'ScannerSession',
        v_session_id,
        'ScannerSessionCreated',
        2,    -- RS061-F5: payload shape changed (gained authorized_kinds)
        jsonb_build_object(
            'session_id',         v_session_id,
            'gathering_id',       p_gathering_id,
            'operator_person_id', v_person_id,
            'is_active',          true,
            'authorized_kinds',   p_authorized_kinds
        ),
        jsonb_build_object('source', 'rpc:create_scanner_session', 'version', 1),
        v_person_id
    );

    RETURN v_session_id;
END;
$function$

;
