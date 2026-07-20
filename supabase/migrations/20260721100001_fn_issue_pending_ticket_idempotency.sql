-- Migration: fn_issue_pending_ticket_idempotency
-- Session: S074 (purchase-idempotency-key-idempotency-key-on)
--
-- Capability: Add the client idempotency key to the purchase ENGINE. A double-tap /
--             retry that sends the SAME p_idempotency_key must converge to the
--             EXISTING pending ticket — one ticket, one tickets_sold reserve, one
--             tx_ref, one PaymentIntentCreated (ADR-015: the replay emits nothing).
--
-- Signature change ⇒ DROP + recreate (adding p_idempotency_key makes a new overload;
--   CREATE OR REPLACE cannot change the argument list). The new trailing param takes
--   DEFAULT NULL so the two existing 2-arg callers keep resolving unchanged:
--     * initiate_ticket_purchase (recreated with the key in the next migration)
--     * register_vendor_credential (20260709120000:449) — charges the engine
--       directly; it passes NO key (NULL) and relies on its own
--       ticket_vendor_credential_one_active_per_team_gathering_uidx guard.
--   Grants are re-asserted after recreate (Postgres auto-grants EXECUTE to PUBLIC on
--   a fresh function). The engine is client-REVOKE'd from ALL roles (internal —
--   reachable only through the SECURITY DEFINER wrappers), unchanged from live.
--
-- DERIVED FROM THE LIVE FUNCTION BODY (pg_get_functiondef at build time — trap-9 /
--   §4a), NOT from any historical migration file. The only changes vs live:
--     (1) new trailing param p_idempotency_key UUID DEFAULT NULL;
--     (2) an EARLY converge-return under the advisory lock, BEFORE the rate-limit
--         read and the capacity reserve (a replay consumes no rate-limit slot and
--         touches no capacity — it returns the existing ticket + its tx_ref);
--     (3) the ticket INSERT carries idempotency_key and an ON CONFLICT
--         (owner_id, idempotency_key) DO NOTHING converge (the durable, race-safe
--         backstop for the pathological case where the advisory lock is bypassed or
--         hashtext collides);
--     (4) the capacity reserve (tickets_sold += 1) is DEFERRED to AFTER a genuine
--         insert, so a converged loser reserves NOTHING. The tier row is held FOR
--         UPDATE from the SELECT through the reserve, so check-and-reserve stays
--         atomic despite the reorder;
--     (5) PaymentIntentCreated fires ONLY on the genuine first insert.
--   Everything else (auth guard, velocity check, gathering-status + tier gates via
--   _tier_is_open, ticket_type derivation, payload/metadata) is byte-preserved.
--   A NULL key (the not-yet-updated client) skips (2) and never conflicts at (3) —
--   the partial index excludes NULLs — so its path is byte-identical to today.
--
-- Authority:  Vol 14 (Ticketing & Commerce) · ADR-015 (append-only; event on first
--             insert only, emitted on the success path — rollback-trap rule holds)
--             S010 velocity + advisory lock (kept, built upon) · S048 idempotency
--
-- Forward-only. No rollback migration.

DROP FUNCTION IF EXISTS public._issue_pending_ticket(uuid, uuid);

CREATE FUNCTION public._issue_pending_ticket(
    p_gathering_id     uuid,
    p_tier_id          uuid,
    p_idempotency_key  uuid DEFAULT NULL
)
RETURNS TABLE(ticket_id uuid, ticket_ref text, amount_ugx bigint, tx_ref text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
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

    -- S010 velocity check (advisory-lock serialised; see 20260702110001 header).
    PERFORM pg_advisory_xact_lock(hashtext(v_person_id::text));

    -- S074 idempotency (client-supplied key): a double-tapped / retried 3-tap
    -- purchase re-sends the SAME p_idempotency_key. When present, a converged replay
    -- must return the EXISTING pending ticket + its tx_ref and touch NOTHING else —
    -- no rate-limit slot, no capacity reserve, no new tx_ref, no 2nd
    -- PaymentIntentCreated (ADR-015). The advisory lock above already serialises a
    -- same-Person double-tap, so this SELECT (a fresh READ COMMITTED snapshot taken
    -- once the first call commits and releases the lock) sees the winner's ticket.
    -- The partial UNIQUE(owner_id, idempotency_key) index is the durable backstop for
    -- the pathological case where the lock is bypassed or hashtext collides. A NULL
    -- key (the not-yet-updated client) skips this entirely — behaviour is unchanged.
    IF p_idempotency_key IS NOT NULL THEN
        SELECT t.id, t.ticket_ref, t.price_ugx, t.attributes->>'tx_ref'
          INTO v_ticket_id, v_ticket_ref, v_tier_price_ugx, v_tx_ref
          FROM public.ticket t
         WHERE t.owner_id = v_person_id
           AND t.idempotency_key = p_idempotency_key;
        IF FOUND THEN
            RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_tier_price_ugx, v_tx_ref;
            RETURN;
        END IF;
    END IF;

    SELECT count(*) INTO v_recent_intents
      FROM public.domain_events
     WHERE recorded_by = v_person_id
       AND event_type = 'PaymentIntentCreated'
       AND occurred_at > now() - interval '10 minutes';

    IF v_recent_intents >= 5 THEN
        RAISE EXCEPTION 'Too many purchase attempts — wait a few minutes and try again'
            USING ERRCODE = 'ZK429';
    END IF;

    -- Gathering must be in a ticketable state.
    SELECT status INTO v_gathering_status
      FROM public.gathering
     WHERE id = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Gathering-status test SOURCED from the shared _tier_is_open (S044): identity
    -- args for the tier sub-conditions (active=true, capacity NULL, sold 0) collapse
    -- it to exactly (v_gathering_status IN ('PUBLISHED','ACTIVE','LIVE')). Checked
    -- BEFORE the tier row lock, as before (fail-fast). ERRCODE/message unchanged.
    IF NOT public._tier_is_open(true, NULL, 0, v_gathering_status) THEN
        RAISE EXCEPTION 'Cannot purchase a ticket for gathering % in status % (must be PUBLISHED, ACTIVE or LIVE)',
            p_gathering_id, v_gathering_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Lock the tier row — capacity check-and-reserve must be atomic.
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

    -- Tier-active test SOURCED from the shared _tier_is_open (S044): identity args
    -- (capacity NULL, sold 0, status ticketable) collapse it to exactly
    -- v_tier_is_active. ERRCODE/message unchanged.
    IF NOT public._tier_is_open(v_tier_is_active, NULL, 0, 'PUBLISHED') THEN
        RAISE EXCEPTION 'Tier % is not active', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_tier_price_ugx <= 0 THEN
        RAISE EXCEPTION 'Tier % has no payable price — use comp/staff issuance for free tickets, not the payment flow',
            p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- >>> S029 ZK410: sold-out is a distinct code; the message carries no count
    --     (ruling ②/③). S044: the sold-out BOOLEAN is now SOURCED from the shared
    --     _tier_is_open — identity args (active=true, status ticketable) collapse
    --     _tier_is_open(true, cap, sold, 'PUBLISHED') to (cap IS NULL OR sold < cap),
    --     so its negation is the sold-out test (cap IS NOT NULL AND sold >= cap),
    --     byte-equivalent to the prior inline test. Code/message unchanged.
    IF NOT public._tier_is_open(true, v_tier_capacity, v_tier_tickets_sold, 'PUBLISHED') THEN
        RAISE EXCEPTION 'Tier % is sold out', p_tier_id
            USING ERRCODE = 'ZK410';
    END IF;
    -- <<< end S029 ZK410 delta

    -- ticket_type: derive from tier_name when it matches a known class, else
    -- 'standard'. (register_vendor_credential re-stamps 'vendor' after this call.)
    v_ticket_type := lower(v_ticket_type);
    IF v_ticket_type NOT IN ('standard','group','table','vip','streaming','comp','staff') THEN
        v_ticket_type := 'standard';
    END IF;

    v_tx_ref := 'ZKA-' || upper(replace(gen_random_uuid()::text, '-', ''));

    -- S074: INSERT the pending ticket FIRST, carrying the idempotency key, with an
    -- ON CONFLICT converge on the partial UNIQUE(owner_id, idempotency_key). The
    -- capacity reserve is DEFERRED to after a genuine insert (below) so a converged
    -- loser — one that lost the unique-index race after the advisory lock was
    -- bypassed / collided — reserves NOTHING and emits NOTHING. The tier row is held
    -- FOR UPDATE from the SELECT above through the reserve below, so check-and-reserve
    -- remains atomic despite the reorder. A NULL key never satisfies the partial
    -- index predicate, so ON CONFLICT is inert and this is a plain insert (today's
    -- exact path).
    INSERT INTO public.ticket (
        gathering_id,
        owner_id,
        original_purchaser_id,
        ticket_type,
        status,
        provenance_origin,
        price_ugx,
        idempotency_key,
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
        p_idempotency_key,
        jsonb_build_object(
            'tier_id', p_tier_id,
            'tx_ref',  v_tx_ref
        )
    )
    ON CONFLICT (owner_id, idempotency_key) WHERE idempotency_key IS NOT NULL
        DO NOTHING
    RETURNING ticket.id, ticket.ticket_ref
         INTO v_ticket_id, v_ticket_ref;

    -- Converged replay (pathological lock-bypass race loser): the winner already
    -- inserted this (owner, key). Return the existing ticket, reserve nothing, emit
    -- nothing.
    IF v_ticket_id IS NULL THEN
        SELECT t.id, t.ticket_ref, t.price_ugx, t.attributes->>'tx_ref'
          INTO v_ticket_id, v_ticket_ref, v_tier_price_ugx, v_tx_ref
          FROM public.ticket t
         WHERE t.owner_id = v_person_id
           AND t.idempotency_key = p_idempotency_key;

        -- DO NOTHING fired, so a conflicting row exists — under READ COMMITTED
        -- (PostgREST's default) this re-SELECT takes a fresh snapshot and always
        -- finds it. Raise rather than return NULL: a silent NULL surfaces layers
        -- away as a Dart cast failure, with nothing to diagnose (S048 rationale).
        IF v_ticket_id IS NULL THEN
            RAISE EXCEPTION
                '_issue_pending_ticket: converge re-SELECT found no row for (owner %, idempotency_key %) after ON CONFLICT DO NOTHING — unexpected isolation level?',
                v_person_id, p_idempotency_key
                USING ERRCODE = 'internal_error';
        END IF;

        RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_tier_price_ugx, v_tx_ref;
        RETURN;
    END IF;

    -- Genuine first insert — reserve the capacity slot now (released on failure or
    -- the S009 expiry sweep), then append PaymentIntentCreated in the same txn
    -- (Outbox / ADR-015). Emitted on the success path only; nothing raises after it.
    UPDATE public.gathering_tier
       SET tickets_sold = tickets_sold + 1
     WHERE id = p_tier_id;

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
$function$;

-- Re-assert grants after DROP+recreate. The engine is INTERNAL — reachable only
-- through the SECURITY DEFINER wrappers (initiate_ticket_purchase /
-- register_vendor_credential), never by a client role. Revoke the auto PUBLIC grant
-- and every client role, matching the live posture (20260716120000:362).
REVOKE EXECUTE ON FUNCTION public._issue_pending_ticket(uuid, uuid, uuid)
    FROM PUBLIC, anon, authenticated;
