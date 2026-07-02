-- Migration: fn_initiate_ticket_purchase_rate_limit
-- Session: S010 (rate-limiting-purchase-initiation)
-- Parent: 20260702110000_domain_events_velocity_idx.sql
--
-- Capability: closes the zuka-security MEDIUM finding from S007 (deferred
--             through S007 and S008): no rate-limiting on purchase-initiation
--             let a single authenticated Person flood initiate_ticket_purchase
--             against a popular tier, exhausting gathering_tier.tickets_sold
--             capacity against real buyers (a reservation-flood
--             denial-of-inventory attack).
--
-- PLAN-GATE (founder-confirmed before this migration was written):
--   Key:       person_id, resolved from auth.uid() the same way the rest of
--              this function already does — not raw auth.uid(), matching
--              every other RPC's existing auth pattern in this codebase.
--   Threshold/window: 5 PaymentIntentCreated events per Person per rolling
--              10-minute window. Founder deferred the exact number to this
--              session's judgment on Kampala group-buying behaviour: this
--              RPC creates exactly one ticket per call (no quantity param),
--              so a buyer purchasing for a group of friends in one sitting
--              plausibly calls it 3-6 times back-to-back — a Kampala
--              nightlife/entertainment group is commonly 4-8 people. A
--              3-call/5-minute window (the tighter alternative considered)
--              risked false-positive-blocking that exact legitimate case. At
--              5 calls/10 minutes a flood attacker is still capped at 30
--              reservation attempts/hour from one account — far too slow to
--              exhaust a real tier's capacity before a human or the existing
--              expire_pending_tickets() sweep (S009, every 5 minutes)
--              recovers abandoned reservations anyway.
--   Mechanism: windowed COUNT over domain_events (recorded_by, event_type,
--              occurred_at — indexed by the parent migration), checked
--              immediately after resolving the caller's person_id and BEFORE
--              the gathering/tier lookups or the tier's FOR UPDATE capacity
--              reservation. A rate-limited caller never touches gathering_tier
--              or inserts a ticket row — atomic with, and strictly prior to,
--              the existing capacity-reservation logic in the same
--              transaction. Read-only consumer of domain_events; no new
--              mutable counter state (ADR-015). zuka-security review
--              (this session, MEDIUM finding, fixed before ship): a bare
--              COUNT is TOCTOU under concurrency — simultaneous calls from
--              the same Person could all read count < 5 before any commits,
--              bursting past the threshold. Fixed with a transaction-scoped
--              advisory lock (pg_advisory_xact_lock, keyed on the Person)
--              taken immediately before the COUNT, serializing concurrent
--              calls from the same Person only; auto-released at transaction
--              end.
--   Rejection: distinct custom SQLSTATE 'ZK429' (HTTP-429-flavoured, chosen
--              to be unambiguous against this function's other exceptions —
--              insufficient_privilege, no_data_found, check_violation — so
--              the Flutter client can render "you're going too fast, try
--              again shortly" instead of a generic failure).
--   Edge Function (initiate-flutterwave-payment) — decision: NOT separately
--              rate-limited. It requires an existing ticket_id the caller
--              already owns in PAYMENT_PENDING status, which can only exist
--              because initiate_ticket_purchase already created it — so
--              gating this RPC already bounds how many PAYMENT_PENDING
--              tickets (targets for that Edge Function) a Person can create
--              to 5/10min. Repeat calls against the *same* ticket only
--              re-request a Flutterwave checkout link for the same tx_ref
--              (an external-API-cost nuisance to ZUKA, not a capacity/
--              inventory attack — the threat this session actually closes).
--              Non-blocking advisory, not built here.
--   Out of scope (unchanged): Cloudflare edge rate limiting (infra/dashboard
--              config, not a DB code change — non-blocking advisory only).
--
-- Authority: Vol 14 Ch10 Rule 2 (payment before issue — unaffected) ·
--            Infrastructure Guide §3 (windowed SQL over domain_events) ·
--            ADR-015 (append-only Event Store, read-only consumer) ·
--            ADR-016 (Supabase-first — no Redis/Cloudflare dependency added)
--
-- S007/S008 lessons re-applied: SECURITY DEFINER + auth.uid()-bound identity
-- (never current_user); Supabase auto-grants EXECUTE to PUBLIC/anon on every
-- new public-schema function, so the REVOKE/GRANT footer is re-stated below
-- even though the signature is unchanged from S007's original.
--
-- Forward-only. No rollback migration. CREATE OR REPLACE — same signature as
-- 20260630180001_fn_initiate_ticket_purchase.sql, so existing callers are
-- unaffected.

CREATE OR REPLACE FUNCTION public.initiate_ticket_purchase(
    p_gathering_id  UUID,
    p_tier_id       UUID
)
RETURNS TABLE (
    ticket_id   UUID,
    ticket_ref  TEXT,
    amount_ugx  BIGINT,
    tx_ref      TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid        UUID;
    v_person_id         UUID;
    v_recent_intents    INT;
    v_gathering_status  TEXT;
    v_tier_price_ugx    BIGINT;
    v_tier_capacity     INT;
    v_tier_tickets_sold INT;
    v_tier_is_active    BOOLEAN;
    v_ticket_type       TEXT;
    v_tx_ref            TEXT;
    v_ticket_id         UUID;
    v_ticket_ref        TEXT;
BEGIN
    -- Auth guard (S005 pattern — buyer must be an authenticated ZUKA account).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to purchase a ticket'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- S010 velocity check — checked first, before any gathering/tier lookup
    -- or capacity reservation, so a rate-limited caller never touches
    -- gathering_tier.tickets_sold or inserts a ticket row. Counts this
    -- Person's own PaymentIntentCreated events (recorded_by = v_person_id)
    -- in the trailing 10-minute window; indexed by
    -- domain_events_recorded_by_type_occurred_idx (parent migration).
    --
    -- zuka-security review (this session): a plain COUNT here is TOCTOU
    -- under concurrency — READ COMMITTED means N simultaneous calls from the
    -- same Person can all read count < 5 before any of them commits its own
    -- PaymentIntentCreated, letting a burst clear past the threshold in one
    -- volley. A transaction-scoped advisory lock keyed on the Person forces
    -- concurrent calls from the *same* Person to serialize here (released
    -- automatically at transaction end — commit or rollback — no separate
    -- unlock needed); calls from different Persons never contend, so this
    -- adds no cross-Person contention. hashtext() is a 32-bit hash of the
    -- Person UUID's text form — collisions between two different Persons are
    -- possible but harmless (worst case: two unrelated Persons occasionally
    -- serialize against each other, not a correctness issue).
    PERFORM pg_advisory_xact_lock(hashtext(v_person_id::text));

    SELECT count(*) INTO v_recent_intents
      FROM public.domain_events
     WHERE recorded_by = v_person_id
       AND event_type = 'PaymentIntentCreated'
       AND occurred_at > now() - interval '10 minutes';

    IF v_recent_intents >= 5 THEN
        RAISE EXCEPTION 'Too many purchase attempts — wait a few minutes and try again'
            USING ERRCODE = 'ZK429';
    END IF;

    -- Gathering must be in a ticketable state (same guard as issue_ticket).
    SELECT status INTO v_gathering_status
      FROM public.gathering
     WHERE id = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_gathering_status NOT IN ('PUBLISHED', 'ACTIVE', 'LIVE') THEN
        RAISE EXCEPTION 'Cannot purchase a ticket for gathering % in status % (must be PUBLISHED, ACTIVE or LIVE)',
            p_gathering_id, v_gathering_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Lock the tier row — capacity check-and-reserve must be atomic against
    -- concurrent purchases of the same tier.
    SELECT price_ugx, capacity, tickets_sold, is_active, tier_name
      INTO v_tier_price_ugx, v_tier_capacity, v_tier_tickets_sold, v_tier_is_active, v_ticket_type
      FROM public.gathering_tier
     WHERE id = p_tier_id
       AND gathering_id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tier % not found for gathering %', p_tier_id, p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF NOT v_tier_is_active THEN
        RAISE EXCEPTION 'Tier % is not active', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_tier_price_ugx <= 0 THEN
        RAISE EXCEPTION 'Tier % has no payable price — use comp/staff issuance for free tickets, not the payment flow',
            p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_tier_capacity IS NOT NULL AND v_tier_tickets_sold >= v_tier_capacity THEN
        RAISE EXCEPTION 'Tier % is sold out (% / % reserved)', p_tier_id, v_tier_tickets_sold, v_tier_capacity
            USING ERRCODE = 'check_violation';
    END IF;

    -- ticket_type: derive from tier_name when it matches a known class, else
    -- default to 'standard'. gathering_tier has no ticket_type column at MVP
    -- (Vol 14 Ch2 tiers and Ch2 ticket classes are cosmetically related but not
    -- formally crosswalked in the S007 schema) — deferred to S011's vendor
    -- marketplace build (founder decision, 2026-07-02), not built here.
    v_ticket_type := lower(v_ticket_type);
    IF v_ticket_type NOT IN ('standard','group','table','vip','streaming','comp','staff') THEN
        v_ticket_type := 'standard';
    END IF;

    -- Reserve the capacity slot now (released on explicit failure or the
    -- pg_cron expiry sweep — S009).
    UPDATE public.gathering_tier
       SET tickets_sold = tickets_sold + 1
     WHERE id = p_tier_id;

    -- tx_ref: our idempotency key with Flutterwave. Globally unique, prefixed
    -- for readability in the Flutterwave dashboard during debugging.
    v_tx_ref := 'ZKA-' || upper(replace(gen_random_uuid()::text, '-', ''));

    INSERT INTO public.ticket (
        gathering_id,
        owner_id,
        original_purchaser_id,
        ticket_type,
        status,
        provenance_origin,
        price_ugx,
        attributes
    )
    VALUES (
        p_gathering_id,
        v_person_id,
        v_person_id,
        v_ticket_type,
        'PAYMENT_PENDING',
        'purchase',
        v_tier_price_ugx,
        jsonb_build_object(
            'tier_id', p_tier_id,
            'tx_ref',  v_tx_ref
        )
    )
    RETURNING ticket.id, ticket.ticket_ref
         INTO v_ticket_id, v_ticket_ref;

    -- Append PaymentIntentCreated in the same transaction (Outbox / ADR-015).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'PaymentIntentCreated',
        1,
        jsonb_build_object(
            'ticket_id',    v_ticket_id,
            'ticket_ref',   v_ticket_ref,
            'gathering_id', p_gathering_id,
            'tier_id',      p_tier_id,
            'owner_id',     v_person_id,
            'amount_ugx',   v_tier_price_ugx,
            'currency',     'UGX',
            'tx_ref',       v_tx_ref,
            'status',       'PAYMENT_PENDING'
        ),
        jsonb_build_object('source', 'rpc:initiate_ticket_purchase', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_tier_price_ugx, v_tx_ref;
END;
$$;

-- S005/S006 privilege trap: Supabase auto-grants EXECUTE to PUBLIC (covers anon)
-- on every new public-schema function. This RPC touches real money — revoke and
-- re-grant narrowly.
REVOKE EXECUTE ON FUNCTION public.initiate_ticket_purchase(UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.initiate_ticket_purchase(UUID, UUID) TO authenticated;
