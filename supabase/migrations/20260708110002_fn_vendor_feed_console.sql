-- Migration: fn_vendor_feed_console
-- Session: S023 (vendor-feed-and-console) — VENDOR SESSION F (Route A, Phase 1)
-- Parent: 20260708110001_fn_register_vendor_credential_category.sql
--
-- The three Session-F RPCs (founder plan-gate rulings, 2026-07-08):
--
--   vendor_feed(p_gathering_id, p_limit, p_menu_item_limit)
--     The ATTENDEE-facing discovery read. A SEPARATE authenticated SECURITY
--     DEFINER RPC — NOT a discovery_feed() change (SOUL red line 5: zero-login
--     discovery stays anon + untouched). Gates DISPLAY on PARTICIPATION: the
--     caller must own a CHECKED_IN ticket for the gathering (Route A, condition
--     (e)) BEFORE any vendor row is returned. Returns the VISIBLE vendors
--     (non-terminal presence: LIVE / PAUSED / SOLD_OUT — item 1), each carrying
--     its DISPLAY STATUS so a PAUSED / SOLD_OUT vendor stays visible-but-labelled
--     (else the toggle would have no attendee-visible effect), plus company
--     name/logo, category (item 3a), and its imported menu snapshot. Bounded on
--     BOTH axes — vendor ROWS and per-vendor MENU ITEMS (RS022-F1: the S022
--     snapshot is uncapped at the app layer, so the feed caps/paginates rather
--     than trust it small; Africa-first 2 GB Android / 3G).
--
--   vendor_status_toggle(p_vendor_presence_id, p_command)
--     The vendor live-status console. Command vocabulary OPEN / PAUSE / SOLD_OUT
--     / DONE drives the single lifecycle column (item 1 mapping). Membership-
--     guarded (owner/team via _vendor_company_ids_for_caller()). Refuses a
--     terminal CLOSED presence. Emits exactly one VendorStatusChanged (ADR-015,
--     Vol 14 Ch15 — registered same-commit).
--
--   reactivate_vendor_presence(p_vendor_team_id, p_gathering_id)
--     The S020 item-2 deferral, closed. A blocked vendor is CHECKED_IN at the
--     gate but has NO presence row (check_in_ticket withheld it), and the ticket
--     is consumed — re-scanning RAISES "already checked in" (verified against
--     the real check_in_ticket()), so re-scan reactivation is NOT viable. This
--     dedicated RPC creates the LIVE presence the blocked scan withheld, but
--     only once the company is fee_cleared (Ch 3G: instant unlock on settlement,
--     no appeal queue). READS fee_cleared; NEVER writes the ledger (ADR-014,
--     SOUL red line 4). Emits VendorPresenceActivated (reuse — a presence went
--     live).
--
-- Authority: DESIGN_Vendor_Marketplace.md §3 / §7 SESSION F. CONCEPT Ch 3
--   (lifecycle + condition (e)), Ch 3G (instant unlock), Ch 5b (detail/menu
--   view), Ch 7 (VendorStatusChanged). Vol 14 Ch15 (registry). ADR-015
--   (append-only), ADR-014 (revocation/lock is human; settlement unlocks).
--   Traps: #1 (explicit REVOKE on every SECURITY DEFINER fn), #2 (auth.uid(),
--   never current_user), #3 (INSERT event then no raise).
--
-- Forward-only. No rollback migration.

-- ===========================================================================
-- 1. vendor_feed — attendance-gated attendee discovery (separate RPC).
-- ===========================================================================
CREATE FUNCTION public.vendor_feed(
    p_gathering_id    UUID,
    p_limit           INT DEFAULT 100,
    p_menu_item_limit INT DEFAULT 50
)
RETURNS TABLE (
    vendor_company_id  UUID,
    company_name       TEXT,
    logo_url           TEXT,
    vendor_team_id     UUID,
    team_label         TEXT,
    category_name      TEXT,
    display_status     TEXT,
    location_text      TEXT,
    vendor_presence_id UUID,
    menu_items         JSONB,
    menu_item_total    INT,
    menu_truncated     BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $function$
DECLARE
    v_caller_uid UUID;
    v_person_id  UUID;
    -- Hard bounds: even if a client asks for more, the attendee hot path stays
    -- cheap (Africa-first). Clamp to [1, 200] on both axes.
    v_row_cap    INT := LEAST(GREATEST(COALESCE(p_limit, 100), 1), 200);
    v_item_cap   INT := LEAST(GREATEST(COALESCE(p_menu_item_limit, 50), 1), 200);
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RETURN;  -- anon is REVOKEd from EXECUTE anyway; belt-and-suspenders.
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;
    IF NOT FOUND THEN
        RETURN;  -- authenticated but no Person → nothing visible.
    END IF;

    -- Attendance gate (Route A, condition (e)): a CHECKED_IN ticket for THIS
    -- gathering. No such ticket → zero rows (non-leaky: a non-attendee cannot
    -- even tell whether any vendor exists). This is the whole reason vendor_feed
    -- is a distinct RPC from the anon discovery_feed() — opposite posture.
    IF NOT EXISTS (
        SELECT 1 FROM public.ticket t
         WHERE t.gathering_id = p_gathering_id
           AND t.owner_id     = v_person_id
           AND t.status       = 'CHECKED_IN'
    ) THEN
        RETURN;
    END IF;

    RETURN QUERY
    SELECT
        vc.id,
        vc.name,
        vc.logo_url,
        vt.id,
        vt.label,
        vcat.name,
        vp.status,
        vp.location_text,
        vp.id,
        COALESCE(capped.items, '[]'::jsonb),
        COALESCE(jsonb_array_length(vem.items), 0),
        COALESCE(jsonb_array_length(vem.items), 0) > v_item_cap
      FROM public.vendor_presence vp
      JOIN public.vendor_team vt    ON vt.id = vp.vendor_team_id
      JOIN public.vendor_company vc ON vc.id = vt.vendor_company_id
      JOIN public.ticket cred       ON cred.id = vp.credential_id
      LEFT JOIN public.vendor_category vcat ON vcat.id = cred.vendor_category_id
      LEFT JOIN public.vendor_event_menu vem
             ON vem.vendor_team_id = vp.vendor_team_id
            AND vem.gathering_id   = vp.gathering_id
      -- Per-vendor menu-item cap (RS022-F1): slice the frozen snapshot to the
      -- first v_item_cap items in sort order — never ship the whole blob.
      LEFT JOIN LATERAL (
          SELECT jsonb_agg(sliced.elem ORDER BY sliced.ord) AS items
            FROM (
                SELECT a.elem, a.ord
                  FROM jsonb_array_elements(vem.items) WITH ORDINALITY AS a(elem, ord)
                 ORDER BY a.ord
                 LIMIT v_item_cap
            ) sliced
      ) capped ON true
     WHERE vp.gathering_id = p_gathering_id
       AND vp.status IN ('LIVE','PAUSED','SOLD_OUT')     -- item 1 visible set
     ORDER BY COALESCE(vcat.sort_order, 2147483647), vc.name, vp.id
     LIMIT v_row_cap;                                    -- vendor-row cap
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.vendor_feed(UUID, INT, INT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.vendor_feed(UUID, INT, INT) TO authenticated;

-- ===========================================================================
-- 2. vendor_status_toggle — the vendor live-status console.
-- ===========================================================================
CREATE FUNCTION public.vendor_status_toggle(
    p_vendor_presence_id UUID,
    p_command            TEXT
)
RETURNS TABLE (
    vendor_presence_id UUID,
    old_status         TEXT,
    new_status         TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
    v_caller_uid UUID;
    v_person_id  UUID;
    v_old_status TEXT;
    v_new_status TEXT;
    v_team_id    UUID;
    v_company_id UUID;
    v_gathering  UUID;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to change vendor status'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Resolve the acting Person for event attribution (recorded_by). The
    -- membership guard below is the real access control; this is for the audit
    -- trail parity with reactivate_vendor_presence().
    SELECT prsn.id INTO v_person_id
      FROM public.person prsn WHERE prsn.auth_user_id = v_caller_uid;

    -- Command → lifecycle status (item 1 mapping). Unknown command → reject.
    v_new_status := CASE upper(btrim(p_command))
        WHEN 'OPEN'     THEN 'LIVE'
        WHEN 'PAUSE'    THEN 'PAUSED'
        WHEN 'SOLD_OUT' THEN 'SOLD_OUT'
        WHEN 'DONE'     THEN 'CLOSED'
        ELSE NULL
    END;
    IF v_new_status IS NULL THEN
        RAISE EXCEPTION 'Unknown vendor status command % (expected OPEN, PAUSE, SOLD_OUT, DONE)', p_command
            USING ERRCODE = 'check_violation';
    END IF;

    -- Lock the presence row; resolve its team / company / gathering.
    SELECT vp.status, vp.vendor_team_id, vp.gathering_id, vt.vendor_company_id
      INTO v_old_status, v_team_id, v_gathering, v_company_id
      FROM public.vendor_presence vp
      JOIN public.vendor_team vt ON vt.id = vp.vendor_team_id
     WHERE vp.id = p_vendor_presence_id
       FOR UPDATE OF vp;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor presence % not found', p_vendor_presence_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Membership guard: only the owning company's owner/team may toggle.
    IF v_company_id NOT IN (SELECT public._vendor_company_ids_for_caller()) THEN
        RAISE EXCEPTION 'Caller may not change status for vendor presence % (not a member of its company)',
            p_vendor_presence_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- CLOSED is terminal (Ch 7): a done/closed listing cannot be re-toggled.
    IF v_old_status = 'CLOSED' THEN
        RAISE EXCEPTION 'Vendor presence % is CLOSED (terminal) — cannot change its status', p_vendor_presence_id
            USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.vendor_presence
       SET status    = v_new_status,
           closed_at = CASE WHEN v_new_status = 'CLOSED' THEN now() ELSE closed_at END,
           version   = version + 1
     WHERE id = p_vendor_presence_id;

    -- VendorStatusChanged (ADR-015; Vol 14 Ch15). After the row UPDATE, no raise
    -- follows (trap #3). References only — no personal data (zuka-legal light).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'VendorPresence', p_vendor_presence_id, 'VendorStatusChanged', 1,
        jsonb_build_object(
            'vendor_presence_id', p_vendor_presence_id,
            'vendor_team_id',     v_team_id,
            'vendor_company_id',  v_company_id,
            'gathering_id',       v_gathering,
            'command',            upper(btrim(p_command)),
            'old_status',         v_old_status,
            'new_status',         v_new_status
        ),
        jsonb_build_object('source', 'rpc:vendor_status_toggle', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT p_vendor_presence_id, v_old_status, v_new_status;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.vendor_status_toggle(UUID, TEXT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.vendor_status_toggle(UUID, TEXT) TO authenticated;

-- ===========================================================================
-- 3. reactivate_vendor_presence — the S020 item-2 deferral, closed.
-- ===========================================================================
CREATE FUNCTION public.reactivate_vendor_presence(
    p_vendor_team_id UUID,
    p_gathering_id   UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_company_id    UUID;
    v_company_name  TEXT;
    v_fee_cleared   BOOLEAN;
    v_credential_id UUID;
    v_presence_id   UUID;
    v_now           TIMESTAMPTZ := now();
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to reactivate a vendor listing'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn WHERE prsn.auth_user_id = v_caller_uid;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Resolve the team's company (+ its lock flag; plain read, never FOR UPDATE).
    SELECT vt.vendor_company_id, vc.name, vc.fee_cleared
      INTO v_company_id, v_company_name, v_fee_cleared
      FROM public.vendor_team vt
      JOIN public.vendor_company vc ON vc.id = vt.vendor_company_id
     WHERE vt.id = p_vendor_team_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor team % not found', p_vendor_team_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Membership guard.
    IF v_company_id NOT IN (SELECT public._vendor_company_ids_for_caller()) THEN
        RAISE EXCEPTION 'Person % may not reactivate a listing for vendor company %',
            v_person_id, v_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- The blocked-at-the-gate credential: a CHECKED_IN vendor ticket for this
    -- (team, gathering) with NO presence row yet. The Person was admitted but the
    -- listing was withheld. The no-double-issue index (20260706120000) guarantees
    -- at most one non-terminal credential per (team, gathering), so this is
    -- unambiguous.
    SELECT t.id INTO v_credential_id
      FROM public.ticket t
     WHERE t.vendor_team_id = p_vendor_team_id
       AND t.gathering_id   = p_gathering_id
       AND t.ticket_type    = 'vendor'
       AND t.status         = 'CHECKED_IN'
       AND NOT EXISTS (
           SELECT 1 FROM public.vendor_presence vp WHERE vp.credential_id = t.id
       )
     LIMIT 1;

    IF v_credential_id IS NULL THEN
        RAISE EXCEPTION 'No checked-in vendor credential awaiting reactivation for team % at gathering % (nothing was blocked at the gate)',
            p_vendor_team_id, p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Ch 3G: INSTANT UNLOCK on settlement, no appeal queue. Still locked →
    -- refuse; the vendor settles (settle_commission_debt flips fee_cleared) and
    -- calls this again. This NEVER writes the ledger (ADR-014, SOUL red line 4).
    IF NOT v_fee_cleared THEN
        RAISE EXCEPTION 'Vendor company % is still locked by an unsettled platform fee — settle to reactivate the listing',
            v_company_name
            USING ERRCODE = 'check_violation';
    END IF;

    -- Create the LIVE presence the blocked scan withheld. UNIQUE(credential_id)
    -- makes a concurrent second call fail on the constraint (one presence per
    -- credential) — safe by construction.
    INSERT INTO public.vendor_presence (
        vendor_team_id, gathering_id, credential_id, status, activated_at
    )
    VALUES (
        p_vendor_team_id, p_gathering_id, v_credential_id, 'LIVE', v_now
    )
    RETURNING id INTO v_presence_id;

    -- Reuse VendorPresenceActivated (a presence went live — same semantics as
    -- the scan path), tagged with a distinct source + reactivated flag. After
    -- the row, no raise follows (trap #3).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'VendorPresence', v_presence_id, 'VendorPresenceActivated', 1,
        jsonb_build_object(
            'vendor_presence_id', v_presence_id,
            'vendor_team_id',     p_vendor_team_id,
            'vendor_company_id',  v_company_id,
            'gathering_id',       p_gathering_id,
            'credential_id',      v_credential_id,
            'activated_at',       v_now,
            'reactivated',        true
        ),
        jsonb_build_object('source', 'rpc:reactivate_vendor_presence', 'version', 1),
        v_person_id
    );

    RETURN v_presence_id;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.reactivate_vendor_presence(UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.reactivate_vendor_presence(UUID, UUID) TO authenticated;
