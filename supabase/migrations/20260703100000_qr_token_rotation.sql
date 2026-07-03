-- =====================================================================
-- S012 · Prerequisite (Finding C2, HIGH) — QR Token Rotation
-- =====================================================================
-- Authority: Vol 14 Ch 4 (QR Token Architecture) — "Rotated on every
-- significant state change ... Permanently nulled after check-in."
-- Source findings: 02_qr_code_deep_analysis.md §2B, 07_patches_and_improvements.md C2.
-- Offline manifest hashing contract: see ADR-023 (frozen).
--
-- WHAT THIS DOES (forward-only):
--   1. ticket.qr_token becomes NULLABLE. It is currently NOT NULL, so the
--      mandated "NULL on check-in" would fail with 23502. The UNIQUE
--      constraint stays — multiple NULLs are legal under a UNIQUE index in
--      Postgres, so many CHECKED_IN tickets can each hold NULL.
--   2. ticket.redeemed_token_fp: a one-way SHA-256 fingerprint (hex) of the
--      token a ticket held at check-in. NOT the token, NOT clone-usable (the
--      CHECKED_IN status guard already blocks reuse). It exists so that
--      sync_offline_scans() (S012 main scope) can still recognise a ticket
--      that was checked in ONLINE — whose live qr_token was nulled — and
--      return ALREADY_IN (legit double-entry) instead of misclassifying it as
--      TOKEN_NOT_FOUND (fraud). Written in the SAME atomic UPDATE as the
--      check-in + null, so a rolled-back transaction never leaves a partial
--      state. See ADR-023.
--   3. confirm_ticket_payment(): rotate qr_token = gen_random_uuid() on the
--      ISSUED transition. A screenshot leaked before issuance is invalid the
--      moment payment confirms. No extra version bump; qr_token never enters
--      any event payload (no token leak into the append-only store).
--   4. check_in_ticket(): qr_token = NULL + redeemed_token_fp on CHECKED_IN.
--
-- Functions are CREATE OR REPLACE'd in full (forward-only convention); only the
-- two state-transition UPDATEs change vs the prior definitions.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1 + 2 · Schema: nullable qr_token, redemption fingerprint
-- ---------------------------------------------------------------------
ALTER TABLE public.ticket
    ALTER COLUMN qr_token DROP NOT NULL;

ALTER TABLE public.ticket
    ADD COLUMN IF NOT EXISTS redeemed_token_fp TEXT;

COMMENT ON COLUMN public.ticket.redeemed_token_fp IS
    'SHA-256 hex fingerprint of the qr_token this ticket held at check-in '
    '(fp = ADR-023 exact-authority hash). Set atomically when qr_token is '
    'nulled on CHECKED_IN. Enables offline-sync ALREADY_IN reconciliation. '
    'One-way, not clone-usable.';

-- Partial index: sync_offline_scans() looks tickets up by this fingerprint only
-- for the redeemed set, which is a small fraction of all tickets.
CREATE INDEX IF NOT EXISTS ticket_redeemed_token_fp_idx
    ON public.ticket (redeemed_token_fp)
    WHERE redeemed_token_fp IS NOT NULL;

-- ---------------------------------------------------------------------
-- 3 · confirm_ticket_payment — rotate qr_token on ISSUED
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.confirm_ticket_payment(
    p_tx_ref TEXT,
    p_flw_tx_id TEXT,
    p_status TEXT,
    p_amount_ugx BIGINT,
    p_currency TEXT
)
RETURNS TABLE(ticket_id UUID, status TEXT, already_processed BOOLEAN)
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
    IF v_status IN ('ISSUED', 'FAILED') THEN
        RETURN QUERY SELECT v_ticket_id, v_status, true;
        RETURN;
    END IF;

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
$function$;

-- ---------------------------------------------------------------------
-- 4 · check_in_ticket — NULL qr_token + record redeemed_token_fp on CHECKED_IN
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.check_in_ticket(
    p_qr_token UUID,
    p_operator_pin TEXT
)
RETURNS TABLE(ticket_id UUID, person_id UUID, gathering_id UUID, checked_in_at TIMESTAMPTZ)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_ticket_id    UUID;
    v_ticket_ref   TEXT;
    v_gathering_id UUID;
    v_owner_id     UUID;
    v_status       TEXT;
    v_expires_at   TIMESTAMPTZ;
    v_session_id   UUID;
    v_now          TIMESTAMPTZ := now();
BEGIN
    SELECT t.id, t.ticket_ref, t.gathering_id, t.owner_id, t.status, t.expires_at
      INTO v_ticket_id, v_ticket_ref, v_gathering_id, v_owner_id, v_status, v_expires_at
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

    SELECT s.id INTO v_session_id
      FROM public.scanner_session s
     WHERE s.gathering_id = v_gathering_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > v_now)
       AND crypt(p_operator_pin, s.pin_hash) = s.pin_hash
     LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Invalid operator PIN or no active scanner session for this gathering'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- S012/C2 (Vol 14 Ch 4 + ADR-023): null the live token AND, atomically,
    -- record its one-way fingerprint so an offline sync can still reconcile
    -- this admission (ALREADY_IN) after the token is gone. fp = ADR-023
    -- exact-authority hash of the canonical token text.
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

    RETURN QUERY SELECT v_ticket_id, v_owner_id, v_gathering_id, v_now;
END;
$function$;
