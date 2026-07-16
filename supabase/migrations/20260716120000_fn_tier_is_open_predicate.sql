-- Migration: fn_tier_is_open_predicate — extract the shared "is this tier open"
--   predicate so discovery and the purchase engine cannot silently desync.
-- Session: S044 (shared-tier-is-open-predicate-extract). Parent: none (orchestrated).
-- Domain: schema_change (correctness, not security — no new privileged surface).
--
-- WHY (single source of truth for tier availability):
--   _issue_pending_ticket (20260711110003 §1) and list_open_vendor_tiers
--   (20260715140000) each HAND-ENCODE the same three "open" conditions as
--   separately-typed literals:
--       is_active
--       (capacity IS NULL OR tickets_sold < capacity)   -- capacity slack
--       gathering.status IN ('PUBLISHED','ACTIVE','LIVE')-- ticketable status
--   A future edit to any one condition in only one function silently desyncs
--   discovery from what the purchase engine will actually accept — reopening the
--   exact "listed in discovery but rejected at registration" class of bug S040
--   just closed for price. This extracts ONE definition of that predicate and
--   routes both call sites through it.
--
-- WHAT:
--   1. public._tier_is_open(is_active, capacity, tickets_sold, gathering_status)
--      RETURNS BOOLEAN — a pure predicate over its args (LANGUAGE sql, STABLE, no
--      table access, SECURITY INVOKER, no auth). Body is the exact conjunction the
--      two call sites currently inline.
--   2. list_open_vendor_tiers: its three inline predicate lines become one
--      _tier_is_open(...) call. The price_ugx > 0 line and the vendor_category_id
--      line are UNTOUCHED (price is a tier-type predicate, out of "open" by S040's
--      deliberate scoping).
--   3. _issue_pending_ticket: the gathering-status, tier-active and sold-out
--      boolean TESTS are now SOURCED from the same _tier_is_open definition, so a
--      change to the shared body moves the engine and discovery together. Control
--      flow, lock order, ERRCODEs and messages are byte-identical to 20260711110003
--      — only the SOURCE of each boolean changes. The engine must keep THREE
--      separately-messaged checks at three different points (status BEFORE the tier
--      row lock; active and sold-out AFTER it), so it cannot make one whole-row
--      call. Instead each check passes IDENTITY args for the sub-conditions it is
--      NOT testing, collapsing the conjunction to exactly one condition:
--        status  : _tier_is_open(true, NULL, 0, s)           = (s IN ('PUBLISHED','ACTIVE','LIVE'))
--        active  : _tier_is_open(a,    NULL, 0, 'PUBLISHED') = a
--        capacity: _tier_is_open(true, cap, sold,'PUBLISHED') = (cap IS NULL OR sold < cap)
--                  → the sold-out reject is the NEGATION of that call.
--
--      THE IDENTITY CONTRACT IS LOAD-BEARING, SO IT IS PINNED BY TEST, NOT BY
--      COMMENT (suite s033 [7][8][9]). The collapse holds only while each identity
--      argument is genuinely neutral for the conditions not under test.
--      A future edit that adds a condition over an EXISTING param — e.g.
--      `AND p_capacity > 0` — would keep this signature yet silently turn the
--      engine's status call into NULL, disabling the status gate with no
--      compiler error. s033 [7][8][9] assert each collapse as an equivalence over
--      a truth table, so that edit hard-FAILS the suite instead of shipping.
--      If you add a condition to _tier_is_open, you MUST re-derive these call
--      sites; the suite will tell you. (s033 [6] additionally pins the whole
--      predicate against the inline expression it replaced, over a truth table.)
--
-- OUT OF SCOPE (unchanged this migration): price_ugx > 0 (tier-type, not "open");
--   claim_free_ticket (its own capacity/status checks — separate concern, not named
--   in the backlog item); any client/RPC-contract change (no wire shape or error
--   code changes); any RLS policy (_tier_is_open touches no table).
--
-- BYTE-PRESERVATION (trap-9): the two CREATE OR REPLACE bodies below were derived
--   from the LIVE function source (pg_get_functiondef, which equals the parent
--   migration files 20260715140000 and 20260711110003 — no later migration alters
--   either). Only the enumerated hunks change; the diff of live-before vs
--   live-after was confirmed to contain only the intended predicate re-sourcing.
--
-- Authority: Vol 14 Ch2/Ch11 (tiers, price) · RS037-A1. Forward-only, no rollback.
-- No new dependency; within the locked Supabase stack.

-- =====================================================================
-- 1. _tier_is_open — the single shared "is this tier open" predicate.
--    Pure function of its args: no table access, no auth, no DEFINER. STABLE
--    (the boolean is deterministic for given args; STABLE is the conservative
--    label the spec pins). search_path is emptied because the body resolves no
--    schema objects — only params, built-in operators and constants.
-- =====================================================================
CREATE OR REPLACE FUNCTION public._tier_is_open(
    p_is_active        BOOLEAN,
    p_capacity         INT,
    p_tickets_sold     INT,
    p_gathering_status TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
    SELECT p_is_active
       AND (p_capacity IS NULL OR p_tickets_sold < p_capacity)
       AND p_gathering_status IN ('PUBLISHED', 'ACTIVE', 'LIVE');
$$;

-- Trap #1: Postgres grants EXECUTE to PUBLIC by default. REVOKE it (naming
-- PUBLIC — the path-independent lock), then grant the authenticated client role.
-- The two SECURITY DEFINER callers run as the function owner, who retains EXECUTE
-- by ownership regardless of this REVOKE, so the internal calls are unaffected.
REVOKE EXECUTE ON FUNCTION public._tier_is_open(BOOLEAN, INT, INT, TEXT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public._tier_is_open(BOOLEAN, INT, INT, TEXT) TO authenticated;

-- =====================================================================
-- 2. list_open_vendor_tiers — body byte-faithful to 20260715140000 EXCEPT the
--    three inline predicate lines (is_active / capacity-slack / gathering-status),
--    now replaced by ONE _tier_is_open(...) call. The vendor-tier guard, the
--    price_ugx > 0 line, the ORDER BY, RETURNS TABLE shape, membership guard and
--    grant posture are all unchanged.
-- =====================================================================
CREATE OR REPLACE FUNCTION public.list_open_vendor_tiers(p_gathering_id UUID)
RETURNS TABLE (
    tier_id            UUID,
    tier_name          TEXT,
    vendor_category_id UUID,
    price_ugx          BIGINT,
    capacity           INT,
    tickets_sold       INT,
    slots_remaining    INT      -- NULL when capacity is unlimited (capacity IS NULL)
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
    v_caller_uid UUID;
BEGIN
    -- Auth guard (trap #2: bind identity to the CALLER via auth.uid(), never
    -- current_user — which under SECURITY DEFINER is the function owner).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to list vendor tiers'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Membership guard (mirrors register_vendor_credential): only a vendor-company
    -- member may enumerate vendor tiers. A non-vendor authenticated caller gets zero
    -- rows (clean empty state), not an error. _vendor_company_ids_for_caller() is
    -- itself SECURITY DEFINER and resolves the caller via auth.uid().
    IF NOT EXISTS (SELECT 1 FROM public._vendor_company_ids_for_caller()) THEN
        RETURN;   -- returns zero rows
    END IF;

    -- Open vendor tiers for this gathering. The availability predicate is now the
    -- SHARED _tier_is_open (S044) — the SAME definition the purchase engine tests,
    -- so discovery and registerability cannot desync. price_ugx > 0 stays a
    -- separate tier-type predicate (S040, out of "open"). Every column reference is
    -- alias-qualified (gt./g.) so no output OUT-param name shadows a table column
    -- (RETURNS TABLE ambiguous-column trap).
    RETURN QUERY
    SELECT
        gt.id                AS tier_id,
        gt.tier_name         AS tier_name,
        gt.vendor_category_id AS vendor_category_id,
        gt.price_ugx         AS price_ugx,
        gt.capacity          AS capacity,
        gt.tickets_sold      AS tickets_sold,
        CASE WHEN gt.capacity IS NULL THEN NULL
             ELSE GREATEST(0, gt.capacity - gt.tickets_sold) END AS slots_remaining
      FROM public.gathering_tier gt
      JOIN public.gathering g ON g.id = gt.gathering_id
     WHERE gt.gathering_id = p_gathering_id
       AND gt.vendor_category_id IS NOT NULL                       -- it is a vendor tier
       AND public._tier_is_open(gt.is_active, gt.capacity, gt.tickets_sold, g.status)  -- shared open predicate (S044)
       AND gt.price_ugx > 0                                        -- engine: rejects price <= 0 (S040 discovery/registerable parity)
     ORDER BY gt.price_ugx ASC, gt.tier_name ASC, gt.id ASC;
END;
$$;

-- Grant posture re-stated (defensive; asserted on the effective ACL in s033/s032):
-- anon must NOT enumerate vendor tiers.
REVOKE EXECUTE ON FUNCTION public.list_open_vendor_tiers(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.list_open_vendor_tiers(UUID) TO authenticated;

-- =====================================================================
-- 3. _issue_pending_ticket — the purchase ENGINE. Body byte-faithful to
--    20260711110003 §1 EXCEPT the THREE availability boolean tests, now sourced
--    from the shared _tier_is_open predicate via identity args (see header).
--    Control flow, lock order, and every RAISE (code + message) are unchanged.
--    Still REVOKE'd from all client roles (internal engine).
-- =====================================================================
CREATE OR REPLACE FUNCTION public._issue_pending_ticket(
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

    -- S010 velocity check (advisory-lock serialised; see 20260702110001 header).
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

    -- Reserve the capacity slot now (released on failure or the S009 expiry sweep).
    UPDATE public.gathering_tier
       SET tickets_sold = tickets_sold + 1
     WHERE id = p_tier_id;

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

REVOKE EXECUTE ON FUNCTION public._issue_pending_ticket(UUID, UUID) FROM PUBLIC, anon, authenticated;
