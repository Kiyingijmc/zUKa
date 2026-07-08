-- Migration: fn_vendor_menu_templates
-- Session: S022 (vendor-menu-templates) — VENDOR SESSION E (Route A, Phase 1)
-- Parent: 20260708100000_vendor_menu_templates.sql
--
-- The two write paths for the durable vendor menu library. Both SECURITY
-- DEFINER, auth.uid()-bound (S005/S020 pattern), REVOKE FROM PUBLIC/anon +
-- GRANT authenticated (the Supabase auto-grant EXECUTE trap — project memory
-- #1), membership-guarded via S011's _vendor_company_ids_for_caller(). No
-- current_user anywhere (trap #2 — current_user is the function owner, not the
-- caller; auth.uid() reads request.jwt.claim.sub and survives the SECURITY
-- DEFINER boundary). Events are inserted strictly AFTER their projection rows
-- with no possible RAISE afterward (trap #3 — INSERT-then-RAISE eats the event).
--
--   save_menu_template()    — author/version a menu on the caller's company
--                             library; emits MenuTemplateSaved.
--   import_menu_template()  — freeze a point-in-time snapshot of a library menu
--                             into a (vendor_team_id, gathering_id) event menu;
--                             emits MenuTemplateImported. The library template is
--                             only READ — never mutated (Ch 3D core promise).
--
-- NO money: menu prices are display data; nothing here touches a payment rail,
-- commission_debt_ledger, or a credential. import does NOT require a credential
-- or a scan (pre-event listing setup) — Session E stays parallel-safe with B/C/D.
--
-- Authority: DESIGN_Vendor_Marketplace.md §5 / §7 SESSION E. CONCEPT Ch 3D/Ch 7.
--   Vol 14 Ch15 (MenuTemplateSaved / MenuTemplateImported registered same-commit).
--   ADR-015 (append-only events — register new types, never mutate history).
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. save_menu_template — author or re-version a named menu on the caller's
--    company library. A re-save of the same (company, name) supersedes: prior
--    versions go active=false, the new version is active=true; history is
--    preserved (a vendor can roll back). New version = max(version)+1 for that
--    (company, name); the UNIQUE(company, name, version) constraint closes the
--    race (loser retries). Items are copied into vendor_menu_item rows for the
--    new version (the library is relational; the import snapshot is JSONB).
--
--    p_items shape (a non-empty JSONB array):
--      [ { "name": text (required, non-empty),
--          "price_ugx": integer minor units UGX (required, >= 0),
--          "category": text (optional),
--          "sort_order": int (optional, default 0),
--          "available": bool (optional, default true) }, ... ]
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.save_menu_template(
    p_vendor_company_id UUID,
    p_name              TEXT,
    p_items             JSONB
)
RETURNS TABLE (
    template_id UUID,
    version     INT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid  UUID;
    v_person_id   UUID;
    v_version     INT;
    v_template_id UUID;
    v_item        JSONB;
    v_item_count  INT;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to save a menu template'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Membership guard: the caller must belong to the owning company.
    IF p_vendor_company_id NOT IN (SELECT public._vendor_company_ids_for_caller()) THEN
        RAISE EXCEPTION 'Person % may not author a menu for vendor company %',
            v_person_id, p_vendor_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_name IS NULL OR btrim(p_name) = '' THEN
        RAISE EXCEPTION 'Menu name is required'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Items must be a non-empty JSON array.
    IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' THEN
        RAISE EXCEPTION 'Menu items must be a JSON array'
            USING ERRCODE = 'check_violation';
    END IF;

    v_item_count := jsonb_array_length(p_items);
    IF v_item_count = 0 THEN
        RAISE EXCEPTION 'A menu must have at least one item'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Validate every item up front (fail before any write).
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
        IF v_item ->> 'name' IS NULL OR btrim(v_item ->> 'name') = '' THEN
            RAISE EXCEPTION 'Every menu item needs a non-empty name'
                USING ERRCODE = 'check_violation';
        END IF;
        IF v_item ->> 'price_ugx' IS NULL THEN
            RAISE EXCEPTION 'Menu item "%" is missing price_ugx', v_item ->> 'name'
                USING ERRCODE = 'check_violation';
        END IF;
        IF (v_item ->> 'price_ugx')::BIGINT < 0 THEN
            RAISE EXCEPTION 'Menu item "%" has a negative price', v_item ->> 'name'
                USING ERRCODE = 'check_violation';
        END IF;
    END LOOP;

    -- Next version in this (company, name) lineage (1 for the first save).
    SELECT COALESCE(max(mt.version), 0) + 1 INTO v_version
      FROM public.menu_template mt
     WHERE mt.vendor_company_id = p_vendor_company_id
       AND mt.name              = p_name;

    -- Supersede the prior current version of this named menu (history kept).
    UPDATE public.menu_template mt
       SET active = false
     WHERE mt.vendor_company_id = p_vendor_company_id
       AND mt.name              = p_name
       AND mt.active            = true;

    INSERT INTO public.menu_template (vendor_company_id, name, version, active)
    VALUES (p_vendor_company_id, p_name, v_version, true)
    RETURNING menu_template.id INTO v_template_id;

    INSERT INTO public.vendor_menu_item
        (menu_template_id, name, price_ugx, category, sort_order, available)
    SELECT
        v_template_id,
        elem ->> 'name',
        (elem ->> 'price_ugx')::BIGINT,
        elem ->> 'category',
        COALESCE((elem ->> 'sort_order')::INT, 0),
        COALESCE((elem ->> 'available')::BOOLEAN, true)
      FROM jsonb_array_elements(p_items) AS elem;

    -- Register the save (ADR-015). After the row(s), no raise follows.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'MenuTemplate', v_template_id, 'MenuTemplateSaved', 1,
        jsonb_build_object(
            'template_id',       v_template_id,
            'vendor_company_id', p_vendor_company_id,
            'name',              p_name,
            'version',           v_version,
            'item_count',        v_item_count
        ),
        jsonb_build_object('source', 'rpc:save_menu_template', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT v_template_id, v_version;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.save_menu_template(UUID, TEXT, JSONB) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.save_menu_template(UUID, TEXT, JSONB) TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. import_menu_template — freeze a point-in-time snapshot of a library menu
--    into a (vendor_team_id, gathering_id) event menu (plan-gate ruling A). The
--    library template is only READ; the snapshot is JSONB so Session F reads one
--    cheap row. Re-import supersedes-by-replace (DELETE the prior snapshot, then
--    INSERT) — a vendor fixing a menu before doors. A vendor can only import a
--    template their OWN company owns into a gathering (membership + ownership
--    guards). No credential/scan required — this is pre-event listing setup.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.import_menu_template(
    p_menu_template_id UUID,
    p_gathering_id     UUID,
    p_vendor_team_id   UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid       UUID;
    v_person_id        UUID;
    v_company_id       UUID;
    v_template_company UUID;
    v_template_version INT;
    v_items            JSONB;
    v_event_menu_id    UUID;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to import a menu template'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Resolve the target team's company.
    SELECT vt.vendor_company_id INTO v_company_id
      FROM public.vendor_team vt
     WHERE vt.id = p_vendor_team_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor team % not found', p_vendor_team_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Membership guard: caller must belong to the importing company.
    IF v_company_id NOT IN (SELECT public._vendor_company_ids_for_caller()) THEN
        RAISE EXCEPTION 'Person % may not import a menu for vendor company %',
            v_person_id, v_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Resolve + ownership-guard the template: it must belong to the SAME
    -- company (a vendor cannot import another company's menu).
    SELECT mt.vendor_company_id, mt.version
      INTO v_template_company, v_template_version
      FROM public.menu_template mt
     WHERE mt.id = p_menu_template_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Menu template % not found', p_menu_template_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_template_company <> v_company_id THEN
        RAISE EXCEPTION 'Menu template % does not belong to vendor company % (team %)',
            p_menu_template_id, v_company_id, p_vendor_team_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Gathering must exist.
    IF NOT EXISTS (SELECT 1 FROM public.gathering g WHERE g.id = p_gathering_id) THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Freeze the library items into an ordered JSONB array (the snapshot).
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'name',       vmi.name,
                'price_ugx',  vmi.price_ugx,
                'category',   vmi.category,
                'sort_order', vmi.sort_order,
                'available',  vmi.available
            )
            ORDER BY vmi.sort_order, vmi.name
        ),
        '[]'::jsonb
    ) INTO v_items
      FROM public.vendor_menu_item vmi
     WHERE vmi.menu_template_id = p_menu_template_id;

    IF jsonb_array_length(v_items) = 0 THEN
        RAISE EXCEPTION 'Menu template % has no items to import', p_menu_template_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Supersede-by-replace: one live snapshot per (team, gathering).
    DELETE FROM public.vendor_event_menu vem
     WHERE vem.vendor_team_id = p_vendor_team_id
       AND vem.gathering_id   = p_gathering_id;

    INSERT INTO public.vendor_event_menu (
        vendor_team_id, gathering_id, source_template_id,
        source_template_version, items, imported_by_person_id
    )
    VALUES (
        p_vendor_team_id, p_gathering_id, p_menu_template_id,
        v_template_version, v_items, v_person_id
    )
    RETURNING vendor_event_menu.id INTO v_event_menu_id;

    -- Register the import (ADR-015). After the row, no raise follows.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'VendorEventMenu', v_event_menu_id, 'MenuTemplateImported', 1,
        jsonb_build_object(
            'event_menu_id',           v_event_menu_id,
            'vendor_team_id',          p_vendor_team_id,
            'gathering_id',            p_gathering_id,
            'source_template_id',      p_menu_template_id,
            'source_template_version', v_template_version,
            'item_count',              jsonb_array_length(v_items)
        ),
        jsonb_build_object('source', 'rpc:import_menu_template', 'version', 1),
        v_person_id
    );

    RETURN v_event_menu_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.import_menu_template(UUID, UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.import_menu_template(UUID, UUID, UUID) TO authenticated;
