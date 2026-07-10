-- Migration: fn_place_vendor_order_input_bounds (RS025-F1 hardening)
-- Session: S025 (vendor-order-fulfilment) — post-review hardening
-- Parent: 20260710100001_fn_vendor_order.sql
--
-- Capability: closes RS025-F1 (MED) — place_vendor_order bounded neither the
--   p_items array length nor per-line quantity, so a single CHECKED_IN attendee
--   could submit an arbitrarily large items array (unbounded JSONB payload →
--   storage-DoS / write-amplification on a hot table) or an absurd quantity
--   (theoretical listed_value_ugx overflow once the fee is active). This is a
--   forward-only CREATE OR REPLACE — the body is byte-faithful to
--   20260710100001_fn_vendor_order.sql with exactly TWO documented deltas:
--     Δ1  a MAX_LINE_ITEMS cap (50) right after the non-empty-array check;
--     Δ2  the item-resolution problem predicate additionally rejects
--         quantity > MAX_QTY (99) — "invalid quantity" already covers < 1.
--   The caps pair with the edge (Cloudflare) per-Person velocity limit on /place
--   (RS025 SEC-LOW): the edge caps request RATE, these caps request SIZE.
--
-- Forward-only. No rollback migration.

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
    c_max_line_items CONSTANT INT := 50;   -- RS025-F1 Δ1
    c_max_qty        CONSTANT INT := 99;   -- RS025-F1 Δ2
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

    -- RS025-F1 Δ1: cap the line-item count — an order cannot carry an unbounded
    -- JSONB payload (storage-DoS on a hot table).
    IF jsonb_array_length(p_items) > c_max_line_items THEN
        RAISE EXCEPTION 'An order may not exceed % line items', c_max_line_items
            USING ERRCODE = 'check_violation';
    END IF;

    -- Resolve every requested item against the frozen snapshot (available only),
    -- freeze name+price+qty, compute Σ line values (G3). Any unknown/unavailable
    -- item or bad quantity fails the whole order loud. (RS025-F1 Δ2: quantity is
    -- bounded 1..c_max_qty — the upper bound blocks an absurd-quantity overflow.)
    SELECT
        jsonb_agg(jsonb_build_object(
            'name',           r.name,
            'unit_price_ugx', r.unit_price_ugx,
            'quantity',       r.quantity,
            'line_value_ugx', r.unit_price_ugx * r.quantity
        ) ORDER BY r.ord),
        COALESCE(SUM(r.unit_price_ugx * r.quantity), 0),
        bool_or(r.unit_price_ugx IS NULL OR r.quantity IS NULL OR r.quantity < 1 OR r.quantity > c_max_qty)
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
