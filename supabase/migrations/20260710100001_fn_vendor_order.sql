-- Migration: fn_vendor_order (Phase-2 Vendor Order Fulfilment — RPCs)
-- Session: S025 (vendor-order-fulfilment) — VENDOR SESSION H (Route A, Phase 2)
-- Parent: 20260710100000_vendor_order.sql
--
-- Capability: the transition RPCs that drive the vendor_order state machine, the
--   FULFILMENT confirmation scan (READY → COLLECTED), the forgiving fee helper,
--   and the pg_cron expiry sweep. Every transition appends its VendorOrder* event
--   (ADR-015) AND advances the projection row in one transaction. All caller-facing
--   RPCs are SECURITY DEFINER, auth.uid()-bound (trap #2 — current_user is the
--   function owner, never referenced), REVOKE'd from PUBLIC (trap #1), and emit
--   their event only AFTER every possible RAISE (trap #3 / domain-event-rollback).
--   Forward-only (trap #5).
--
-- Money posture: the accrual on COLLECTED is a DIRECT INSERT of an 'accrual' row
--   into commission_debt_ledger (S018) — it does NOT call settle_commission_debt()
--   (that is the separate service-role path by which a vendor PAYS a fee they owe).
--   The S018 AFTER INSERT trigger recomputes vendor_company.fee_cleared and emits
--   VendorCompanyLocked/Unlocked for free. The accrual keys off the in-app LISTED
--   order value (ZUKA is blind to real takings) — the sharpened RS018-F1: a software
--   charge on tracked volume, not a cut of any confirmed PSP amount, which is exactly
--   why the non-aggregator posture holds. At launch the fee policy is inert (T=∞/R=0)
--   so NO accrual is ever written — the mechanism ships built-but-dormant (S024 pattern).
--
-- Forward-only. No rollback migration.

-- ===========================================================================
-- 0. Fee helper — the forgiving-tier amount for one order (Ch 9).
--    Reads the singleton policy + the company's PRIOR tracked (COLLECTED) volume.
--    Below the Tier-0 threshold → 0 (free). At/above → rate_bps of THIS order's
--    listed value, integer floor (locked integer-money invariant; no DECIMAL).
--    fee = 0 means the caller writes NO ledger row (commission_debt_ledger has
--    CHECK (amount_ugx > 0), so a zero accrual is illegal — "Tier-0 free" = no row).
--    Internal only: REVOKE from every client role (bypassed by its SECURITY DEFINER
--    callers as owner). STABLE — reads only, called before the collect writes so
--    the current order is naturally excluded from prior volume.
-- ===========================================================================
CREATE OR REPLACE FUNCTION public._vendor_order_accrual_fee_ugx(
    p_vendor_company_id UUID,
    p_listed_value_ugx  BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
    v_threshold_ugx BIGINT;
    v_rate_bps      INT;
    v_prior_volume  BIGINT;
BEGIN
    SELECT p.tier0_threshold_ugx, p.rate_bps
      INTO v_threshold_ugx, v_rate_bps
      FROM public.vendor_order_fee_policy p
     WHERE p.id = true;

    -- No policy row (should never happen — seeded in the schema migration) → inert.
    IF NOT FOUND OR v_rate_bps = 0 THEN
        RETURN 0;
    END IF;

    SELECT COALESCE(SUM(vo.listed_value_ugx), 0)
      INTO v_prior_volume
      FROM public.vendor_order vo
     WHERE vo.vendor_company_id = p_vendor_company_id
       AND vo.status = 'COLLECTED';

    IF v_prior_volume < v_threshold_ugx THEN
        RETURN 0;   -- Tier-0: still free
    END IF;

    -- Integer floor of (listed × rate_bps / 10000). May be 0 for a tiny order at a
    -- tiny rate — the caller treats 0 as "no accrual", which is correct.
    RETURN (p_listed_value_ugx * v_rate_bps) / 10000;
END;
$$;

REVOKE EXECUTE ON FUNCTION public._vendor_order_accrual_fee_ugx(UUID, BIGINT)
    FROM PUBLIC, anon, authenticated;

-- ===========================================================================
-- 1. place_vendor_order — buyer places an order against a vendor team's live
--    event listing (the vendor_event_menu snapshot). Prices come from the frozen
--    snapshot, never from the client (anti-tamper); listed_value is computed
--    server-side (G3). Gated on the buyer holding a CHECKED_IN ticket for the
--    gathering — only real attendees can queue orders (abuse-resistance, mirrors
--    the S023 vendor_feed attendance gate).
--
--    p_items shape: [ { "name": text, "quantity": int(>=1) }, ... ]
-- ===========================================================================
CREATE OR REPLACE FUNCTION public.place_vendor_order(
    p_gathering_id   UUID,
    p_vendor_team_id UUID,
    p_items          JSONB
)
RETURNS TABLE (
    order_id         UUID,
    order_qr_token   UUID,
    listed_value_ugx BIGINT,
    status           TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid            UUID := auth.uid();
    v_buyer          UUID;
    v_company        UUID;
    v_snapshot_id    UUID;
    v_snapshot_items JSONB;
    v_frozen_items   JSONB;
    v_listed         BIGINT;
    v_has_problem    BOOLEAN;
    v_order_id       UUID;
    v_token          UUID;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_buyer FROM public.person WHERE auth_user_id = v_uid;
    IF v_buyer IS NULL THEN
        RAISE EXCEPTION 'No Person for the authenticated account' USING ERRCODE = 'no_data_found';
    END IF;

    -- Attendance gate: must hold a CHECKED_IN ticket for this gathering.
    IF NOT EXISTS (
        SELECT 1 FROM public.ticket t
         WHERE t.owner_id = v_buyer
           AND t.gathering_id = p_gathering_id
           AND t.status = 'CHECKED_IN'
    ) THEN
        RAISE EXCEPTION 'You must be checked in to this gathering to place an order'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Resolve team → company (the accrual/lock are company-level, Ch 3G).
    SELECT vt.vendor_company_id INTO v_company
      FROM public.vendor_team vt WHERE vt.id = p_vendor_team_id;
    IF v_company IS NULL THEN
        RAISE EXCEPTION 'Vendor team % not found', p_vendor_team_id USING ERRCODE = 'no_data_found';
    END IF;

    -- The live listing to order from: the frozen event-menu snapshot for (team, gathering).
    SELECT vem.id, vem.items INTO v_snapshot_id, v_snapshot_items
      FROM public.vendor_event_menu vem
     WHERE vem.vendor_team_id = p_vendor_team_id
       AND vem.gathering_id  = p_gathering_id;
    IF v_snapshot_id IS NULL THEN
        RAISE EXCEPTION 'This vendor has no menu at this gathering' USING ERRCODE = 'no_data_found';
    END IF;

    IF jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'p_items must be a non-empty JSON array' USING ERRCODE = 'check_violation';
    END IF;

    -- Resolve every requested item against the frozen snapshot (available only),
    -- freeze name+price+qty, compute Σ line values (G3). Any unknown/unavailable
    -- item or bad quantity fails the whole order loud.
    SELECT
        jsonb_agg(jsonb_build_object(
            'name',           r.name,
            'unit_price_ugx', r.unit_price_ugx,
            'quantity',       r.quantity,
            'line_value_ugx', r.unit_price_ugx * r.quantity
        ) ORDER BY r.ord),
        COALESCE(SUM(r.unit_price_ugx * r.quantity), 0),
        bool_or(r.unit_price_ugx IS NULL OR r.quantity IS NULL OR r.quantity < 1)
      INTO v_frozen_items, v_listed, v_has_problem
    FROM (
        SELECT
            req.ord,
            req.name,
            req.quantity,
            snap.unit_price_ugx
        FROM (
            SELECT (e.item->>'name')       AS name,
                   (e.item->>'quantity')::int AS quantity,
                   e.ord
              FROM jsonb_array_elements(p_items) WITH ORDINALITY AS e(item, ord)
        ) req
        LEFT JOIN LATERAL (
            SELECT (s.item->>'price_ugx')::bigint AS unit_price_ugx
              FROM jsonb_array_elements(v_snapshot_items) AS s(item)
             WHERE (s.item->>'name') = req.name
               AND (s.item->>'available')::boolean = true
             LIMIT 1
        ) snap ON true
    ) r;

    IF v_has_problem THEN
        RAISE EXCEPTION 'One or more ordered items are unknown, unavailable, or have an invalid quantity'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Persist the projection row (PLACED) + the token.
    INSERT INTO public.vendor_order (
        gathering_id, vendor_team_id, vendor_company_id, buyer_person_id,
        source_event_menu_id, status, items, listed_value_ugx
    )
    VALUES (
        p_gathering_id, p_vendor_team_id, v_company, v_buyer,
        v_snapshot_id, 'PLACED', v_frozen_items, v_listed
    )
    RETURNING id, vendor_order.order_qr_token INTO v_order_id, v_token;

    -- Append VendorOrderPlaced (ADR-015; references + facts only — G1/DPPA).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by
    )
    VALUES (
        'VendorOrder', v_order_id, 'VendorOrderPlaced', 1,
        jsonb_build_object(
            'order_id',          v_order_id,
            'gathering_id',      p_gathering_id,
            'vendor_team_id',    p_vendor_team_id,
            'vendor_company_id', v_company,
            'buyer_person_id',   v_buyer,
            'listed_value_ugx',  v_listed,
            'item_count',        jsonb_array_length(v_frozen_items)
        ),
        jsonb_build_object('source', 'rpc:place_vendor_order', 'version', 1),
        v_buyer
    );

    RETURN QUERY SELECT v_order_id, v_token, v_listed, 'PLACED'::TEXT;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.place_vendor_order(UUID, UUID, JSONB) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.place_vendor_order(UUID, UUID, JSONB) TO authenticated;

-- ===========================================================================
-- 2. Vendor-side transitions: accept (PLACED→PREPARING), ready (PREPARING→READY),
--    reject (PLACED|PREPARING→REJECTED). Actor must belong to the order's team.
--    No fee on any of these (fee is COLLECTED-only). "Start preparing" is the
--    vendor's own payment-risk call — ZUKA never asserts payment (no PAID state).
-- ===========================================================================
CREATE OR REPLACE FUNCTION public.accept_vendor_order(p_order_id UUID)
RETURNS TABLE (order_id UUID, status TEXT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_uid    UUID := auth.uid();
    v_person UUID;
    v_team   UUID;
    v_status TEXT;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT id INTO v_person FROM public.person WHERE auth_user_id = v_uid;

    SELECT vo.vendor_team_id, vo.status INTO v_team, v_status
      FROM public.vendor_order vo WHERE vo.id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order % not found', p_order_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_team NOT IN (SELECT public._vendor_team_ids_for_caller()) THEN
        RAISE EXCEPTION 'Order % does not belong to your team', p_order_id USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF v_status <> 'PLACED' THEN
        RAISE EXCEPTION 'Cannot accept an order in status % (must be PLACED)', v_status USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.vendor_order SET status = 'PREPARING' WHERE id = p_order_id;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('VendorOrder', p_order_id, 'VendorOrderPreparing', 1,
        jsonb_build_object('order_id', p_order_id, 'vendor_team_id', v_team),
        jsonb_build_object('source', 'rpc:accept_vendor_order', 'version', 1), v_person);

    RETURN QUERY SELECT p_order_id, 'PREPARING'::TEXT;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.accept_vendor_order(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.accept_vendor_order(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.ready_vendor_order(p_order_id UUID)
RETURNS TABLE (order_id UUID, status TEXT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_uid    UUID := auth.uid();
    v_person UUID;
    v_team   UUID;
    v_status TEXT;
    v_now    TIMESTAMPTZ := now();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT id INTO v_person FROM public.person WHERE auth_user_id = v_uid;

    SELECT vo.vendor_team_id, vo.status INTO v_team, v_status
      FROM public.vendor_order vo WHERE vo.id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order % not found', p_order_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_team NOT IN (SELECT public._vendor_team_ids_for_caller()) THEN
        RAISE EXCEPTION 'Order % does not belong to your team', p_order_id USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF v_status <> 'PREPARING' THEN
        RAISE EXCEPTION 'Cannot mark ready an order in status % (must be PREPARING)', v_status USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.vendor_order SET status = 'READY', ready_at = v_now WHERE id = p_order_id;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('VendorOrder', p_order_id, 'VendorOrderReady', 1,
        jsonb_build_object('order_id', p_order_id, 'vendor_team_id', v_team, 'ready_at', v_now),
        jsonb_build_object('source', 'rpc:ready_vendor_order', 'version', 1), v_person);

    RETURN QUERY SELECT p_order_id, 'READY'::TEXT;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ready_vendor_order(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.ready_vendor_order(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.reject_vendor_order(p_order_id UUID, p_reason TEXT DEFAULT NULL)
RETURNS TABLE (order_id UUID, status TEXT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_uid    UUID := auth.uid();
    v_person UUID;
    v_team   UUID;
    v_status TEXT;
    v_now    TIMESTAMPTZ := now();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT id INTO v_person FROM public.person WHERE auth_user_id = v_uid;

    SELECT vo.vendor_team_id, vo.status INTO v_team, v_status
      FROM public.vendor_order vo WHERE vo.id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order % not found', p_order_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_team NOT IN (SELECT public._vendor_team_ids_for_caller()) THEN
        RAISE EXCEPTION 'Order % does not belong to your team', p_order_id USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF v_status NOT IN ('PLACED', 'PREPARING') THEN
        RAISE EXCEPTION 'Cannot reject an order in status % (must be PLACED or PREPARING)', v_status USING ERRCODE = 'check_violation';
    END IF;

    -- G1/DPPA (RS025 legal B-1): p_reason is written verbatim into the immutable
    -- VendorOrderRejected payload. Constrain it to a bounded reason-code vocabulary
    -- so no free text (hence no raw PII — a buyer name/phone) can ever land in the
    -- append-only store, which DPPA-2019 erasure could not later honour (ADR-015 ⋂
    -- CONCEPT_EventStore_PII_Erasure.md). NULL = unspecified.
    IF p_reason IS NOT NULL AND p_reason NOT IN ('sold_out','closing','cannot_fulfil','other') THEN
        RAISE EXCEPTION 'Invalid reject reason code % (allowed: sold_out, closing, cannot_fulfil, other)', p_reason
            USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.vendor_order SET status = 'REJECTED', terminal_at = v_now WHERE id = p_order_id;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('VendorOrder', p_order_id, 'VendorOrderRejected', 1,
        jsonb_build_object('order_id', p_order_id, 'vendor_team_id', v_team, 'reason', p_reason),
        jsonb_build_object('source', 'rpc:reject_vendor_order', 'version', 1), v_person);

    RETURN QUERY SELECT p_order_id, 'REJECTED'::TEXT;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.reject_vendor_order(UUID, TEXT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.reject_vendor_order(UUID, TEXT) TO authenticated;

-- ===========================================================================
-- 3. cancel_vendor_order — buyer cancels, ONLY while PLACED (plan-gate 2b: once
--    the vendor starts PREPARING, no in-app cancel; disputes are off-rail — ZUKA
--    isn't in the money). No fee. No in-app money moves (records CANCELLED only).
-- ===========================================================================
CREATE OR REPLACE FUNCTION public.cancel_vendor_order(p_order_id UUID)
RETURNS TABLE (order_id UUID, status TEXT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_uid    UUID := auth.uid();
    v_buyer  UUID;
    v_owner  UUID;
    v_status TEXT;
    v_now    TIMESTAMPTZ := now();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT id INTO v_buyer FROM public.person WHERE auth_user_id = v_uid;

    SELECT vo.buyer_person_id, vo.status INTO v_owner, v_status
      FROM public.vendor_order vo WHERE vo.id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order % not found', p_order_id USING ERRCODE = 'no_data_found';
    END IF;
    IF v_owner IS DISTINCT FROM v_buyer THEN
        RAISE EXCEPTION 'Order % is not yours to cancel', p_order_id USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF v_status <> 'PLACED' THEN
        RAISE EXCEPTION 'Cannot cancel an order in status % (cancel only while PLACED)', v_status USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.vendor_order SET status = 'CANCELLED', terminal_at = v_now WHERE id = p_order_id;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
    VALUES ('VendorOrder', p_order_id, 'VendorOrderCancelled', 1,
        jsonb_build_object('order_id', p_order_id, 'buyer_person_id', v_buyer),
        jsonb_build_object('source', 'rpc:cancel_vendor_order', 'version', 1), v_buyer);

    RETURN QUERY SELECT p_order_id, 'CANCELLED'::TEXT;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.cancel_vendor_order(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.cancel_vendor_order(UUID) TO authenticated;

-- ===========================================================================
-- 4. collect_vendor_order — the FULFILMENT scan (READY → COLLECTED). The vendor
--    (authenticated team member, in-app) scans the buyer's order QR at handover.
--    This is the ONLINE core; its verify+record shape (a p_scanned_at physical
--    time + supersede semantics) is built so the deferred offline manifest session
--    can feed it with NO rework.
--
--    Fraud/trust boundary (R012-N1 gathering/team binding): a forged or foreign
--    order QR is rejected — the token must map to an order owned by a team the
--    caller belongs to. Marking COLLECTED only RAISES the vendor's own fee, so
--    there is no padding incentive.
--
--    G4 — offline-COLLECTED-supersedes-EXPIRED: occurred_at = p_scanned_at
--    (physical time). A collection scanned WITHIN the READY window
--    (ready_at, ready_at + 4h] wins even if the pg_cron sweep already flipped the
--    order to EXPIRED (the physical handover happened before expiry; a late SYNC
--    must not lose it). Terminal-state semantics, explicit:
--        COLLECTED / CANCELLED / REJECTED → hard terminal (raise).
--        EXPIRED                          → soft vs a valid in-window collection
--                                           (supersede), hard otherwise.
--
--    G5 — raise-safety: every RAISE (auth, binding, state, window) precedes any
--    write. The fee is computed BEFORE the writes. Then: status update →
--    VendorOrderCollected event → (fee>0 only) the accrual INSERT as the LAST
--    mutation. Nothing RAISEs after the event; the fee=0 branch simply skips the
--    accrual. Trap #3 / domain-event-rollback avoided by construction.
--
--    PROJECTION-REBUILD FOLD CONTRACT (RS025 reviewer REV-1 — ADR-015 rebuild
--    determinism): the VendorOrder aggregate MUST be folded by `recorded_at`
--    (system-of-record / causal insert order), NOT by `occurred_at`. On the G4
--    supersede path `occurred_at` is deliberately BACKDATED to the physical scan
--    time (p_scanned_at), so a VendorOrderCollected can carry an occurred_at
--    EARLIER than the VendorOrderExpired it supersedes (which is recorded at sweep
--    time). Folding by occurred_at would therefore mis-order Collected before
--    Expired and land on EXPIRED, contradicting the correct live projection
--    (COLLECTED). `occurred_at` is physical/business time (display, fee timeline);
--    `recorded_at` is the true causal order of decisions (Expired recorded, THEN
--    Collected recorded, superseding it). The Collected event's
--    `superseded_expiry = true` is the in-band marker a rebuild uses to know the
--    prior Expired was reversed. Any future projection-rebuild path must honour
--    this or emit a compensating reversal event; the live transactional path is
--    already correct.
-- ===========================================================================
CREATE OR REPLACE FUNCTION public.collect_vendor_order(
    p_order_qr_token UUID,
    p_scanned_at     TIMESTAMPTZ DEFAULT now()
)
RETURNS TABLE (
    order_id        UUID,
    buyer_person_id UUID,
    status          TEXT,
    fee_accrued_ugx BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid        UUID := auth.uid();
    v_operator   UUID;
    v_order_id   UUID;
    v_gathering  UUID;
    v_team       UUID;
    v_company    UUID;
    v_buyer      UUID;
    v_status     TEXT;
    v_listed     BIGINT;
    v_ready_at   TIMESTAMPTZ;
    v_fee        BIGINT;
    v_superseded BOOLEAN := false;
    -- plan-gate 2a: READY→EXPIRED window. MUST stay equal to expire_vendor_orders'
    -- default TTL (240 min) below — the supersede window and the sweep cutoff are
    -- two views of the same 4h boundary (RS025 security advisory: keep in sync).
    c_ttl        INTERVAL := INTERVAL '4 hours';
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT id INTO v_operator FROM public.person WHERE auth_user_id = v_uid;

    -- Guard a forged future timestamp (offline buffers are always in the past).
    IF p_scanned_at > now() + INTERVAL '2 minutes' THEN
        RAISE EXCEPTION 'scanned_at cannot be in the future' USING ERRCODE = 'check_violation';
    END IF;

    -- Locate + lock the order by its collection token.
    SELECT vo.id, vo.gathering_id, vo.vendor_team_id, vo.vendor_company_id,
           vo.buyer_person_id, vo.status, vo.listed_value_ugx, vo.ready_at
      INTO v_order_id, v_gathering, v_team, v_company,
           v_buyer, v_status, v_listed, v_ready_at
      FROM public.vendor_order vo
     WHERE vo.order_qr_token = p_order_qr_token
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No order for the provided QR token' USING ERRCODE = 'no_data_found';
    END IF;

    -- R012-N1 team/gathering binding: reject a foreign order QR.
    IF v_team NOT IN (SELECT public._vendor_team_ids_for_caller()) THEN
        RAISE EXCEPTION 'This order does not belong to your team' USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Terminal-state machine + G4 supersede.
    IF v_status = 'COLLECTED' THEN
        RAISE EXCEPTION 'Order already collected' USING ERRCODE = '23505';   -- double-scan guard
    ELSIF v_status IN ('CANCELLED', 'REJECTED') THEN
        RAISE EXCEPTION 'Order is %; cannot collect', v_status USING ERRCODE = 'check_violation';
    ELSIF v_status = 'EXPIRED' THEN
        -- Soft terminal: a valid in-window collection supersedes the sweep.
        IF v_ready_at IS NULL
           OR p_scanned_at <= v_ready_at
           OR p_scanned_at > v_ready_at + c_ttl THEN
            RAISE EXCEPTION 'Order expired; collection window has closed' USING ERRCODE = 'check_violation';
        END IF;
        v_superseded := true;
    ELSIF v_status <> 'READY' THEN
        RAISE EXCEPTION 'Order is %; not ready for collection', v_status USING ERRCODE = 'check_violation';
    END IF;

    -- SEC-MED (RS025 security): lower-bound scanned_at. A collection cannot
    -- physically precede READY. Without this, the plain READY path accepts any past
    -- p_scanned_at (the window check runs only on the EXPIRED branch), letting a
    -- vendor persist a fabricated occurred_at into the immutable store (temporal /
    -- Ch 3H trackability gaming). The EXPIRED branch already bounds to
    -- (ready_at, ready_at+4h]; enforce the lower bound for the READY path too. The
    -- upper bound is the future-guard above. (The deferred offline session will
    -- additionally require a signed, window-bounded attestation, not a bare arg.)
    IF v_ready_at IS NOT NULL AND p_scanned_at < v_ready_at THEN
        RAISE EXCEPTION 'scanned_at (%) precedes the order READY time (%)', p_scanned_at, v_ready_at
            USING ERRCODE = 'check_violation';
    END IF;

    -- Compute the forgiving fee BEFORE any write (this order still excluded from
    -- prior COLLECTED volume). Inert (0) at launch.
    v_fee := public._vendor_order_accrual_fee_ugx(v_company, v_listed);

    -- ---- writes only past here; nothing RAISEs after the event (G5) ----
    UPDATE public.vendor_order
       SET status          = 'COLLECTED',
           collected_at    = p_scanned_at,
           terminal_at     = p_scanned_at,
           fee_accrued_ugx = NULLIF(v_fee, 0)
     WHERE id = v_order_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by, occurred_at
    )
    VALUES (
        'VendorOrder', v_order_id, 'VendorOrderCollected', 1,
        jsonb_build_object(
            'order_id',           v_order_id,
            'gathering_id',       v_gathering,
            'vendor_team_id',     v_team,
            'vendor_company_id',  v_company,
            'buyer_person_id',    v_buyer,
            'listed_value_ugx',   v_listed,
            'fee_accrued_ugx',    v_fee,
            'scanned_at',         p_scanned_at,
            'superseded_expiry',  v_superseded
        ),
        jsonb_build_object('source', 'rpc:collect_vendor_order', 'version', 1),
        v_operator,
        p_scanned_at   -- occurred_at = physical scan time (G4); see fold contract in header
    );

    -- The accrual is the LAST mutation. fee = 0 (Tier-0/inert) writes NO row
    -- (commission_debt_ledger CHECK amount_ugx > 0). The S018 AFTER INSERT trigger
    -- recomputes fee_cleared + emits VendorCompanyLocked/Unlocked. Not a call to
    -- settle_commission_debt() — this is an 'accrual', not a settlement.
    IF v_fee > 0 THEN
        INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx, source_gathering_id)
        VALUES (v_company, 'accrual', v_fee, v_gathering);
    END IF;

    RETURN QUERY SELECT v_order_id, v_buyer, 'COLLECTED'::TEXT, v_fee;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.collect_vendor_order(UUID, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.collect_vendor_order(UUID, TIMESTAMPTZ) TO authenticated;

-- ===========================================================================
-- 5. expire_vendor_orders — the pg_cron sweep. READY orders uncollected past the
--    4h TTL lapse to EXPIRED (no fee — plan-gate 2c). Mirrors S009's
--    expire_pending_tickets exactly (batch sweep, FOR UPDATE, event per row).
--    NOT caller-facing — REVOKE from every client role; only pg_cron's superuser
--    job invokes it (superuser bypasses the REVOKE). A late in-window collection
--    still supersedes this via collect_vendor_order's G4 branch.
-- ===========================================================================
CREATE OR REPLACE FUNCTION public.expire_vendor_orders(p_ttl_minutes INT DEFAULT 240)
RETURNS TABLE (expired_count INT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_cutoff TIMESTAMPTZ := now() - make_interval(mins => p_ttl_minutes);
    v_order  RECORD;
    v_count  INT := 0;
    v_now    TIMESTAMPTZ := now();
BEGIN
    FOR v_order IN
        SELECT vo.id, vo.vendor_team_id, vo.ready_at
          FROM public.vendor_order vo
         WHERE vo.status = 'READY'
           AND vo.ready_at IS NOT NULL
           AND vo.ready_at < v_cutoff
         FOR UPDATE
    LOOP
        UPDATE public.vendor_order SET status = 'EXPIRED', terminal_at = v_now WHERE id = v_order.id;

        INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
        VALUES ('VendorOrder', v_order.id, 'VendorOrderExpired', 1,
            jsonb_build_object(
                'order_id', v_order.id,
                'vendor_team_id', v_order.vendor_team_id,
                'ready_at', v_order.ready_at,
                'ttl_minutes', p_ttl_minutes,
                'reason', 'ready_uncollected_ttl_exceeded'
            ),
            jsonb_build_object('source', 'rpc:expire_vendor_orders', 'version', 1),
            NULL);

        v_count := v_count + 1;
    END LOOP;

    RETURN QUERY SELECT v_count;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.expire_vendor_orders(INT) FROM PUBLIC, anon, authenticated;
