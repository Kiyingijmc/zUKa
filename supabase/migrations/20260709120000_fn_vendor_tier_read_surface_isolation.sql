-- Migration: fn_vendor_tier_read_surface_isolation
-- Session: S026 (vendor-tier-read-surface-isolation)
-- Parent: S024 (crosswalk-write-path) — closes RS024-F1 (HIGH) + RS024-F2 (MED)
--
-- WHY (RS024-F1, HIGH, CONFIRMED reproducible): S024's create_vendor_tier() made
-- vendor tiers a LIVE production row in the SHARED gathering_tier table, but no
-- attendee-facing reader excludes them (the vendor_category_id discriminator was
-- read NOWHERE except a partial index). So a vendor tier leaks onto THREE
-- attendee-facing surfaces — this migration closes all three (§2, §4/§5, §6):
--   (1) 3-tap purchase — initiate_ticket_purchase sells a vendor tier as a plain
--       ticket, bypassing register_vendor_credential's vendor gate, consuming the
--       vendor tier's capacity, and mis-collecting the credential fee as an
--       attendee ticket. (Empirically reproduced before this fix.)         -> §2
--   (2) zero-login discovery — discovery_feed / discovery_feed_nearby surface a
--       vendor credential fee as a gathering's MIN "from" price to anon.    -> §4/§5
--   (3) direct-table read — gathering_tier is SELECT-able via PostgREST/pg_graphql
--       (the checkout tier-picker lists tiers directly); the RLS SELECT policies'
--       public branch has no vendor discriminator, so anon / non-organiser
--       authenticated clients enumerate the vendor tier as a buyable option.
--       (Empirically reproduced: anon direct-select returned the vendor row.) -> §6
-- Both RPC gates (zuka-security + zuka-reviewer S026) independently flagged (3) as
-- the reader the first draft missed; §6 was added to actually close RS024-F1.
-- Currently inert (vendor_credential_fee is empty → no vendor tier exists in prod
-- yet), so this fix lands in the safe window BEFORE any fee seeding.
--
-- THE PURCHASE FIX (founder-ruled 2026-07-09: "extract internal engine"):
--   register_vendor_credential WRAPS initiate_ticket_purchase to charge the vendor
--   (S020's single-payment-path design). A naive "reject vendor tiers in
--   initiate_ticket_purchase" therefore breaks register; and a bypass PARAMETER is
--   unsafe (authenticated needs EXECUTE for normal purchases, so an attacker could
--   pass it). So:
--     * _issue_pending_ticket(gathering, tier) = the UNCHANGED purchase engine
--       (velocity, capacity FOR UPDATE, PAYMENT_PENDING ticket, PaymentIntentCreated),
--       body byte-faithful to 20260702110001. REVOKE'd from PUBLIC/anon/authenticated
--       — only owner-context SECURITY DEFINER callers reach it. NO vendor guard here.
--     * initiate_ticket_purchase(gathering, tier) = a thin SECURITY DEFINER wrapper
--       that REJECTS vendor tiers (the attendee path) then delegates to the engine.
--       Signature + RETURNS TABLE unchanged, so CREATE OR REPLACE is legal and every
--       existing client caller is unaffected for attendee tiers. GRANT authenticated.
--     * register_vendor_credential calls the ENGINE directly (it runs as owner —
--       legitimately past the attendee guard; the vendor gate is register's own).
--   An attacker cannot call the engine (revoked) and the public RPC always rejects
--   vendor tiers — no bypassable argument.
--
-- THE DISCOVERY FIX: add `AND t.vendor_category_id IS NULL` to every MIN(price_ugx)
--   subquery (1 in discovery_feed, 3 in discovery_feed_nearby) so a vendor tier
--   never contributes a gathering's advertised "from" price. Bodies otherwise
--   byte-faithful to 20260704110000 (the S014 anon-caps definitions).
--
-- vendor_category_id is immutable per tier (set once by create_vendor_tier, never
-- UPDATEd), so the wrapper's unlocked read is not a TOCTOU risk; the engine still
-- re-validates existence/active/price/capacity under its FOR UPDATE.
--
-- Authority: SOUL red line 5 (zero-login discovery must not misprice) + red line 4
--   (vendor money vendor-direct — a vendor slot must not be bought as a ticket).
--   ADR-015 (no event/state model change — read-shaping + a call-graph refactor).
--   Vol 14 Ch2/Ch11. Traps #1 (REVOKE), #2 (auth.uid()), #3 (event-after-row).
-- Forward-only. No rollback migration. No new dependency; within the locked stack.

-- =====================================================================
-- 1. _issue_pending_ticket — the purchase ENGINE (client-REVOKE'd). Body
--    byte-faithful to 20260702110001_fn_initiate_ticket_purchase_rate_limit.sql.
--    NO vendor-tier guard: register_vendor_credential legitimately charges vendor
--    tiers through this engine, so the attendee-vs-vendor decision CANNOT live here.
--
--    DEFENSE-IN-DEPTH INVARIANT (zuka-security S026, MED): the vendor guard lives in
--    the initiate_ticket_purchase wrapper, not here. The engine is REVOKE'd from all
--    client roles (only postgres/service_role + owner-context definer callers reach
--    it), so no ATTACKER path bypasses the guard. But this means: any future
--    owner-context / service_role caller that means to issue an ATTENDEE purchase MUST
--    route through initiate_ticket_purchase, never call the engine directly — calling
--    the engine skips the vendor-tier reject. Only register_vendor_credential (which
--    WANTS vendor tiers) may call the engine directly. Enforce this in review of any
--    new caller; the engine is the shared charge primitive, the wrapper owns intent.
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

    IF v_gathering_status NOT IN ('PUBLISHED', 'ACTIVE', 'LIVE') THEN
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

-- ENGINE is internal only: no client role may call it directly. Owner-context
-- SECURITY DEFINER callers (the wrapper + register_vendor_credential) reach it via
-- owner bypass. This is what makes the vendor-tier guard un-bypassable.
REVOKE EXECUTE ON FUNCTION public._issue_pending_ticket(UUID, UUID) FROM PUBLIC, anon, authenticated;

-- =====================================================================
-- 2. initiate_ticket_purchase — thin PUBLIC wrapper: reject vendor tiers, then
--    delegate to the engine. Signature + RETURNS TABLE unchanged (CREATE OR
--    REPLACE legal); attendee purchases behave exactly as before.
-- =====================================================================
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
    v_vendor_category_id UUID;
BEGIN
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
    -- it always did): delegate to the unchanged purchase engine.
    RETURN QUERY SELECT * FROM public._issue_pending_ticket(p_gathering_id, p_tier_id);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.initiate_ticket_purchase(UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.initiate_ticket_purchase(UUID, UUID) TO authenticated;

-- =====================================================================
-- 3. register_vendor_credential — repoint the wrapped call from
--    initiate_ticket_purchase to the engine _issue_pending_ticket. Body otherwise
--    byte-faithful to 20260708110001 (S023). Signature/RETURNS TABLE unchanged.
-- =====================================================================
CREATE OR REPLACE FUNCTION public.register_vendor_credential(
    p_gathering_id      UUID,
    p_tier_id           UUID,
    p_vendor_team_id    UUID,
    p_terms_template_id UUID
)
RETURNS TABLE (
    ticket_id       UUID,
    ticket_ref      TEXT,
    amount_ugx      BIGINT,
    tx_ref          TEXT,
    vendor_team_id  UUID
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_company_id    UUID;
    v_fee_cleared   BOOLEAN;
    v_tier_category UUID;
    v_terms_version INT;
    v_terms_organiser     UUID;
    v_gathering_organiser UUID;
    v_dup_count     INT;
    v_ticket_id     UUID;
    v_ticket_ref    TEXT;
    v_amount_ugx    BIGINT;
    v_tx_ref        TEXT;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to register a vendor credential'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Resolve the team's company.
    SELECT vt.vendor_company_id INTO v_company_id
      FROM public.vendor_team vt
     WHERE vt.id = p_vendor_team_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor team % not found', p_vendor_team_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Membership guard: caller must belong to the acquiring company.
    IF v_company_id NOT IN (SELECT public._vendor_company_ids_for_caller()) THEN
        RAISE EXCEPTION 'Person % may not acquire a credential for vendor company %',
            v_person_id, v_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Commission LOCK (Ch 3G): read fee_cleared; NEVER accrue (Route A prepaid).
    SELECT vc.fee_cleared INTO v_fee_cleared
      FROM public.vendor_company vc
     WHERE vc.id = v_company_id;

    IF NOT v_fee_cleared THEN
        RAISE EXCEPTION 'Vendor company % is locked by an unsettled platform fee — settle to acquire new credentials',
            v_company_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Organiser gate: the tier must be a designated vendor tier (crosswalk non-null).
    SELECT gt.vendor_category_id INTO v_tier_category
      FROM public.gathering_tier gt
     WHERE gt.id = p_tier_id
       AND gt.gathering_id = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tier % not found for gathering %', p_tier_id, p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_tier_category IS NULL THEN
        RAISE EXCEPTION 'Tier % is not a vendor tier (no vendor_category_id) — cannot issue a vendor credential against it',
            p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Genuine-consent gate.
    SELECT vtt.version, vtt.organiser_person_id INTO v_terms_version, v_terms_organiser
      FROM public.vendor_terms_template vtt
     WHERE vtt.id = p_terms_template_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor terms template % not found', p_terms_template_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Organiser-binding (defence in depth).
    SELECT g.organiser_id INTO v_gathering_organiser
      FROM public.gathering g WHERE g.id = p_gathering_id;

    IF v_terms_organiser <> v_gathering_organiser THEN
        RAISE EXCEPTION 'Terms template % does not belong to the organiser of gathering %',
            p_terms_template_id, p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.vendor_terms_acceptance vta
         WHERE vta.vendor_company_id = v_company_id
           AND vta.gathering_id      = p_gathering_id
           AND vta.terms_template_id = p_terms_template_id
           AND vta.terms_version     = v_terms_version
    ) THEN
        RAISE EXCEPTION 'Vendor company % has not accepted the current terms (template %, v%) for gathering % — accept before acquiring a credential',
            v_company_id, p_terms_template_id, v_terms_version, p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- No-double-issue guard (partial UNIQUE index 20260706120000 is the DB backstop).
    SELECT count(*) INTO v_dup_count
      FROM public.ticket tk
     WHERE tk.vendor_team_id = p_vendor_team_id
       AND tk.gathering_id   = p_gathering_id
       AND tk.ticket_type    = 'vendor'
       AND tk.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN');

    IF v_dup_count > 0 THEN
        RAISE EXCEPTION 'Vendor team % already has an active credential for gathering % (one credential per team per gathering)',
            p_vendor_team_id, p_gathering_id
            USING ERRCODE = 'unique_violation';
    END IF;

    -- S026: charge through the purchase ENGINE directly (not the public
    -- initiate_ticket_purchase wrapper, which now rejects vendor tiers). The engine
    -- is unchanged (velocity, capacity FOR UPDATE, PAYMENT_PENDING, PaymentIntentCreated);
    -- register runs as owner so it may call the client-REVOKE'd engine. auth.uid()
    -- inside resolves the SAME caller (JWT GUC survives the nested definer boundary).
    SELECT eng.ticket_id, eng.ticket_ref, eng.amount_ugx, eng.tx_ref
      INTO v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref
      FROM public._issue_pending_ticket(p_gathering_id, p_tier_id) eng;

    -- Stamp the vendor columns the engine cannot set.
    UPDATE public.ticket
       SET ticket_type        = 'vendor',
           vendor_team_id      = p_vendor_team_id,
           vendor_category_id  = v_tier_category
     WHERE id = v_ticket_id;

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref, p_vendor_team_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.register_vendor_credential(UUID, UUID, UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.register_vendor_credential(UUID, UUID, UUID, UUID) TO authenticated;

-- =====================================================================
-- 4. discovery_feed — exclude vendor tiers from the MIN "from" price. Body
--    byte-faithful to 20260704110000 EXCEPT `AND t.vendor_category_id IS NULL`.
-- =====================================================================
CREATE OR REPLACE FUNCTION public.discovery_feed(
    p_limit_n   INT DEFAULT 20,
    p_offset_n  INT DEFAULT 0
)
RETURNS TABLE (
    id               UUID,
    title            TEXT,
    gathering_type   TEXT,
    gathering_medium TEXT,
    starts_at        TIMESTAMPTZ,
    ends_at          TIMESTAMPTZ,
    status           TEXT,
    venue_id         UUID,
    max_capacity     INT,
    min_price_ugx    BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT
        g.id,
        g.title,
        g.gathering_type,
        g.gathering_medium,
        g.starts_at,
        g.ends_at,
        g.status,
        g.venue_id,
        g.max_capacity,
        (
            SELECT MIN(t.price_ugx)
              FROM public.gathering_tier t
             WHERE t.gathering_id = g.id
               AND t.is_active = true
               AND t.vendor_category_id IS NULL   -- RS024-F1: vendor tiers are not ticket prices
        ) AS min_price_ugx
    FROM public.gathering g
    WHERE g.is_discoverable = true
      AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
    ORDER BY g.starts_at ASC
    LIMIT  GREATEST(1, LEAST(COALESCE(p_limit_n, 20), 50))
    OFFSET GREATEST(0, COALESCE(p_offset_n, 0));
$$;

REVOKE ALL     ON FUNCTION public.discovery_feed(INT, INT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.discovery_feed(INT, INT) TO anon, authenticated;

-- =====================================================================
-- 5. discovery_feed_nearby — exclude vendor tiers from all three MIN "from"
--    price subqueries (live_now / ranked / digital_only). Body byte-faithful to
--    20260704110000 EXCEPT the three `AND t.vendor_category_id IS NULL` additions.
-- =====================================================================
CREATE OR REPLACE FUNCTION public.discovery_feed_nearby(
    p_lat       DOUBLE PRECISION,
    p_lng       DOUBLE PRECISION,
    p_limit_n   INT DEFAULT 20
)
RETURNS TABLE (
    id               UUID,
    title            TEXT,
    gathering_type   TEXT,
    gathering_medium TEXT,
    starts_at        TIMESTAMPTZ,
    ends_at          TIMESTAMPTZ,
    status           TEXT,
    venue_id         UUID,
    max_capacity     INT,
    min_price_ugx    BIGINT,
    is_live          BOOLEAN,
    distance_km      DOUBLE PRECISION,
    score            DOUBLE PRECISION,
    section          TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    v_point       geography;
    v_radius_m    DOUBLE PRECISION;
    v_ranked_ct   INT;
BEGIN
    v_point := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography;

    v_radius_m := 5000;

    SELECT count(*) INTO v_ranked_ct
      FROM public.gathering g
      JOIN public.venue vn ON vn.id = g.venue_id
     WHERE g.is_discoverable = true
       AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
       AND g.status <> 'LIVE'
       AND vn.geo IS NOT NULL
       AND ST_DWithin(vn.geo, v_point, v_radius_m);

    IF v_ranked_ct < 5 THEN
        v_radius_m := 10000;
        SELECT count(*) INTO v_ranked_ct
          FROM public.gathering g
          JOIN public.venue vn ON vn.id = g.venue_id
         WHERE g.is_discoverable = true
           AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
           AND g.status <> 'LIVE'
           AND vn.geo IS NOT NULL
           AND ST_DWithin(vn.geo, v_point, v_radius_m);
    END IF;

    IF v_ranked_ct < 5 THEN
        v_radius_m := NULL;
    END IF;

    RETURN QUERY
    SELECT * FROM (
    -- ================= live_now =================
    SELECT * FROM (
        SELECT
            g.id,
            g.title,
            g.gathering_type,
            g.gathering_medium,
            g.starts_at,
            g.ends_at,
            g.status,
            g.venue_id,
            g.max_capacity,
            (SELECT MIN(t.price_ugx) FROM public.gathering_tier t
              WHERE t.gathering_id = g.id AND t.is_active = true
                AND t.vendor_category_id IS NULL) AS min_price_ugx,
            true AS is_live,
            CASE WHEN vn.geo IS NOT NULL
                 THEN ST_Distance(vn.geo, v_point) / 1000.0
                 ELSE NULL END AS distance_km,
            NULL::DOUBLE PRECISION AS score,
            'live_now'::TEXT AS section
        FROM public.gathering g
        LEFT JOIN public.venue vn ON vn.id = g.venue_id
        WHERE g.is_discoverable = true
          AND g.status = 'LIVE'
        ORDER BY distance_km ASC NULLS LAST, g.starts_at ASC, g.id
        LIMIT 50
    ) live_section

    UNION ALL

    -- ================= ranked =================
    SELECT * FROM (
        SELECT
            g.id,
            g.title,
            g.gathering_type,
            g.gathering_medium,
            g.starts_at,
            g.ends_at,
            g.status,
            g.venue_id,
            g.max_capacity,
            (SELECT MIN(t.price_ugx) FROM public.gathering_tier t
              WHERE t.gathering_id = g.id AND t.is_active = true
                AND t.vendor_category_id IS NULL) AS min_price_ugx,
            false AS is_live,
            ST_Distance(vn.geo, v_point) / 1000.0 AS distance_km,
            (
                GREATEST(0, 1 - (ST_Distance(vn.geo, v_point)
                                 / COALESCE(v_radius_m, 50000))) * 0.55
                +
                GREATEST(0, LEAST(1,
                    1 - (EXTRACT(EPOCH FROM (g.starts_at - now())) / (14 * 86400.0))
                )) * 0.45
            )::DOUBLE PRECISION AS score,
            'ranked'::TEXT AS section
        FROM public.gathering g
        JOIN public.venue vn ON vn.id = g.venue_id
        WHERE g.is_discoverable = true
          AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
          AND g.status <> 'LIVE'
          AND vn.geo IS NOT NULL
          AND (v_radius_m IS NULL OR ST_DWithin(vn.geo, v_point, v_radius_m))
        ORDER BY score DESC
        LIMIT GREATEST(1, LEAST(COALESCE(p_limit_n, 20), 50))
    ) ranked_section

    UNION ALL

    -- ================= digital_only =================
    SELECT * FROM (
        SELECT
            g.id,
            g.title,
            g.gathering_type,
            g.gathering_medium,
            g.starts_at,
            g.ends_at,
            g.status,
            g.venue_id,
            g.max_capacity,
            (SELECT MIN(t.price_ugx) FROM public.gathering_tier t
              WHERE t.gathering_id = g.id AND t.is_active = true
                AND t.vendor_category_id IS NULL) AS min_price_ugx,
            false AS is_live,
            NULL::DOUBLE PRECISION AS distance_km,
            (
                GREATEST(0, LEAST(1,
                    1 - (EXTRACT(EPOCH FROM (g.starts_at - now())) / (14 * 86400.0))
                )) * 0.45
            )::DOUBLE PRECISION AS score,
            'digital_only'::TEXT AS section
        FROM public.gathering g
        WHERE g.is_discoverable = true
          AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
          AND g.status <> 'LIVE'
          AND g.venue_id IS NULL
        ORDER BY score DESC, g.starts_at ASC, g.id
        LIMIT 50
    ) digital_section
    ) feed
    ORDER BY
        CASE feed.section
            WHEN 'live_now'     THEN 0
            WHEN 'ranked'       THEN 1
            WHEN 'digital_only' THEN 2
        END,
        feed.score DESC NULLS LAST,
        feed.starts_at ASC;
END;
$$;

REVOKE ALL     ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT) TO anon, authenticated;

-- =====================================================================
-- 6. gathering_tier SELECT RLS — the THIRD leak surface (RS024-F1 completeness).
--
--    The discovery RPCs are not the only attendee-facing reader: gathering_tier is
--    ALSO directly SELECT-able via PostgREST (the checkout/tier-picker reads
--    `GET /gathering_tier?gathering_id=eq.X` to list buyable tiers), governed by two
--    RLS SELECT policies (20260630180000_gathering_tier.sql). Their public branch
--    (active tier of a discoverable gathering) has NO vendor discriminator — so an
--    anon or non-organiser authenticated client lists the vendor tier alongside the
--    attendee tiers, i.e. the tier-picker offers a vendor credential fee as a buyable
--    ticket. The wrapper (§2) blocks the PURCHASE and §4/§5 hide the min-PRICE, but
--    the DISPLAY still leaks without this. Empirically confirmed: anon direct-select
--    returned the vendor tier before this change.
--
--    Fix: recreate both policies, adding `vendor_category_id IS NULL` to the PUBLIC
--    (active + discoverable) branch only. The organiser branch of the authenticated
--    policy is UNCHANGED — an organiser still sees (and manages) their own gathering's
--    vendor tiers. NOTE (RS026-F2/N1, corrected 2026-07-10): there is currently NO
--    client-visible path for a VENDOR to enumerate open vendor tiers — no RPC returns
--    them (register_vendor_credential requires the caller to already know tier_id, which
--    comes out-of-band from the organiser today). An earlier draft of this comment
--    wrongly claimed the S019 vendor-console RPCs surface them; they do not (vendor_feed
--    reads vendor_presence, not gathering_tier). An "open vendor tiers" read RPC is a
--    vendor-console PREREQUISITE (backlog) — build it before the vendor Flutter console.
--    Forward-only: DROP + CREATE (Postgres has no CREATE OR REPLACE POLICY).
--
--    Operator-precedence note (authenticated policy): AND binds tighter than OR, so
--    the shape stays `(public-branch) OR (organiser-branch)`; the new predicate joins
--    the public branch only.
-- =====================================================================
DROP POLICY IF EXISTS gathering_tier_select_active_discoverable ON public.gathering_tier;
CREATE POLICY gathering_tier_select_active_discoverable
    ON public.gathering_tier
    FOR SELECT
    TO anon
    USING (
        is_active = true
        AND vendor_category_id IS NULL          -- RS024-F1: vendor tiers are not attendee-buyable
        AND gathering_id IN (
            SELECT id FROM public.gathering WHERE is_discoverable = true
        )
    );

DROP POLICY IF EXISTS gathering_tier_select_own_or_active ON public.gathering_tier;
CREATE POLICY gathering_tier_select_own_or_active
    ON public.gathering_tier
    FOR SELECT
    TO authenticated
    USING (
        (
            is_active = true
            AND vendor_category_id IS NULL       -- RS024-F1: hidden from non-organiser attendees
            AND gathering_id IN (
                SELECT id FROM public.gathering WHERE is_discoverable = true
            )
        )
        OR gathering_id IN (                     -- organiser branch UNCHANGED: sees own vendor tiers
            SELECT g.id FROM public.gathering g
             JOIN public.person p ON p.id = g.organiser_id
            WHERE p.auth_user_id = auth.uid()
        )
    );
