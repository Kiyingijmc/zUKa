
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

