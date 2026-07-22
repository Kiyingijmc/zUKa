-- Migration: fn_menu_template_category_guards
-- Session: S075 (vendor-template-schema-backend) — ADR-035 build, function half
-- Parent: 20260722100000_menu_template_category_typed_schema.sql
--
-- Turns ADR-035 §2–§5 into forward-only DDL on S022's tables. Three changes:
--   1. save_menu_template()      — gains p_vendor_category_id; enforces the
--        plan-cap (new lineage) and the category-lock (paid lineage).
--   2. register_vendor_credential() — gains p_menu_template_id; enforces the
--        issue-time category-match guard, stamps the booth link, and flips the
--        durable vendor_status flag.
--   3. push_menu_template_to_live() — NEW. O1 "push updates to this live event":
--        re-imports the lineage's current active version into an already-imported
--        (team, gathering) snapshot, riding import_menu_template()'s own machinery.
--
-- ── O2 resolution (ADR-035 deferred this to zuka-backend detailed design) ──
--   Q: is the "booth" the template or the team, and does register_vendor_credential
--      take an explicit p_menu_template_id or resolve one implicitly?
--   DECISION: the booth is the category-typed **menu_template**; the credential
--      binds to it EXPLICITLY via a new optional p_menu_template_id argument, and
--      the ticket carries the link (ticket.vendor_menu_template_id, S075 schema
--      migration). Rationale: "booth-first binding" means the client picks the
--      booth (template) first and that drives which tier it may attach to — the
--      register-time guard `template.vendor_category_id == tier.vendor_category_id`
--      needs a SPECIFIC template, and the category-lock needs a durable
--      template↔paid-ticket link. An implicit "the team's current template" has no
--      well-defined binding (a company owns many named templates; a team is not
--      bound to one), so it cannot carry the guard soundly.
--   BLAST RADIUS (project memory: purchase-rpc-signature-blast-radius, S074):
--      p_menu_template_id is added as DEFAULT NULL, so every existing 4-arg caller
--      (s017/s019/s020/s021 + the s018_05 concurrency harness) resolves unchanged
--      to the new 5-arg function — NO call-site edits. The guard fires only when a
--      template is supplied (booth-first client). The exact-4-arg signature is
--      referenced only by historical migration REVOKE/GRANT lines (forward-only,
--      untouched) and by no drift-guard (fn_drift_guard.sh derives its baseline
--      from the clean apply via pg_get_function_identity_arguments — signature
--      agnostic). Because a 5-arg overload would leave the un-guarded 4-arg
--      function callable (a bypass), register_vendor_credential is DROP+CREATEd,
--      not CREATE OR REPLACEd. save_menu_template is DROP+CREATEd for the same
--      reason (its 3-arg form would bypass the cap/lock).
--
-- register_vendor_credential's body is byte-faithful to the LIVE definition
-- (20260709120000 — the newest CREATE OR REPLACE, which repointed the wrapped
-- charge to _issue_pending_ticket and kept the S023 category stamp), EXCEPT the
-- three additions named above. Derived from the live body per the trap-9
-- byte-preservation rule (not from the superseded 20260708110001 file).
--
-- Money posture (ADR-026 §5): NONE of these paths touch commission_debt_ledger or
-- accrue a fee. register still charges only through the engine
-- (_issue_pending_ticket); vendor_status/booth-link/guard are metadata. The pgTAP
-- suite proves settlement-exclusion still holds.
--
-- Traps observed: #2 (auth.uid(), never current_user) · #3 (events after their
-- rows, no RAISE after) · #8 (ambiguous OUT column — alias-qualified).
--
-- Forward-only. No rollback migration.

-- =====================================================================
-- 1. save_menu_template — + p_vendor_category_id, + plan-cap, + category-lock.
--    DROP+CREATE (the 3-arg form would bypass the cap/lock). Body byte-faithful to
--    20260708100001 EXCEPT: the new category param + resolution, the plan-cap gate
--    (new lineage only), the category-lock gate (paid lineage), the category on the
--    inserted version, and the category in the event payload.
-- =====================================================================
DROP FUNCTION IF EXISTS public.save_menu_template(UUID, TEXT, JSONB);

CREATE FUNCTION public.save_menu_template(
    p_vendor_company_id  UUID,
    p_name               TEXT,
    p_items              JSONB,
    p_vendor_category_id UUID DEFAULT NULL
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
    v_caller_uid       UUID;
    v_person_id        UUID;
    v_version          INT;
    v_template_id      UUID;
    v_item             JSONB;
    v_item_count       INT;
    v_is_new_lineage   BOOLEAN;
    v_current_category UUID;
    v_new_category     UUID;
    v_plan             TEXT;
    v_max_templates    INT;
    v_active_count     INT;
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

    -- ── ADR-035: category resolution + guards (before any write) ──
    -- Resolve the lineage's CURRENT category (the active version's), and whether
    -- this is a brand-new named lineage. A re-save inherits the current category
    -- when p_vendor_category_id is not supplied (so an ordinary re-version never
    -- silently un-types the booth).
    SELECT mt.vendor_category_id INTO v_current_category
      FROM public.menu_template mt
     WHERE mt.vendor_company_id = p_vendor_company_id
       AND mt.name              = p_name
       AND mt.active            = true;
    v_is_new_lineage := NOT FOUND;
    v_new_category   := COALESCE(p_vendor_category_id, v_current_category);

    -- A supplied category must reference an ACTIVE platform category (teeth —
    -- mirrors create_vendor_tier; the FK already guarantees existence).
    IF p_vendor_category_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.vendor_category vcat
                        WHERE vcat.id = p_vendor_category_id AND vcat.active = true) THEN
        RAISE EXCEPTION 'Vendor category % is not an active category', p_vendor_category_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Plan-cap (ADR-035 §4) — only a NEW named lineage adds an active template.
    -- A re-version supersedes in place (active count unchanged) and is never
    -- capped. Free tier = 3 active templates; any other plan is uncapped here
    -- (sub-project E wires real caps).
    IF v_is_new_lineage THEN
        SELECT vc.plan INTO v_plan
          FROM public.vendor_company vc
         WHERE vc.id = p_vendor_company_id;

        v_max_templates := CASE v_plan WHEN 'free' THEN 3 ELSE NULL END;

        IF v_max_templates IS NOT NULL THEN
            -- Serialise the cap read↔insert per company (RS075-F3): the count and
            -- the new-lineage INSERT are not otherwise atomic, so two concurrent
            -- saves of DIFFERENT new names could both read count < cap and both
            -- insert (the S022 UNIQUE(company,name,version) only closes the
            -- same-name race). A per-company xact-advisory lock forces the second
            -- caller to read the first's committed insert. Mirrors the velocity
            -- pattern in _issue_pending_ticket / create_venue.
            PERFORM pg_advisory_xact_lock(hashtext('save_menu_template:' || p_vendor_company_id::text));

            SELECT count(*) INTO v_active_count
              FROM public.menu_template mt
             WHERE mt.vendor_company_id = p_vendor_company_id
               AND mt.active            = true;

            IF v_active_count >= v_max_templates THEN
                RAISE EXCEPTION 'Vendor company % is at its % plan cap of % active templates — upgrade or deactivate a booth to add another',
                    p_vendor_company_id, v_plan, v_max_templates
                    USING ERRCODE = 'check_violation';
            END IF;
        END IF;
    END IF;

    -- Category-lock (ADR-035 §3) — once a lineage has issued a paid (non-terminal)
    -- vendor credential, its category bound a fee and is immutable. Freely editable
    -- (including category) before first paid use; a different service = a new booth.
    IF (NOT v_is_new_lineage)
       AND (v_new_category IS DISTINCT FROM v_current_category)
       AND EXISTS (
            SELECT 1
              FROM public.ticket tk
              JOIN public.menu_template mt3 ON mt3.id = tk.vendor_menu_template_id
             WHERE mt3.vendor_company_id = p_vendor_company_id
               AND mt3.name              = p_name
               AND tk.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN')
       ) THEN
        RAISE EXCEPTION 'Menu "%" has issued a paid vendor credential — its category is locked; create a new booth for a different category', p_name
            USING ERRCODE = 'check_violation';
    END IF;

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

    INSERT INTO public.menu_template (vendor_company_id, name, version, active, vendor_category_id)
    VALUES (p_vendor_company_id, p_name, v_version, true, v_new_category)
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
            'template_id',        v_template_id,
            'vendor_company_id',  p_vendor_company_id,
            'name',               p_name,
            'version',            v_version,
            'vendor_category_id', v_new_category,
            'item_count',         v_item_count
        ),
        jsonb_build_object('source', 'rpc:save_menu_template', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT v_template_id, v_version;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.save_menu_template(UUID, TEXT, JSONB, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.save_menu_template(UUID, TEXT, JSONB, UUID) TO authenticated;

-- =====================================================================
-- 2. register_vendor_credential — + p_menu_template_id (booth link), the
--    issue-time category-match guard, the booth stamp, and the vendor_status flip.
--    DROP+CREATE (a 5-arg overload would leave the un-guarded 4-arg form callable).
--    Body byte-faithful to the LIVE 20260709120000 definition EXCEPT the additions.
-- =====================================================================
DROP FUNCTION IF EXISTS public.register_vendor_credential(UUID, UUID, UUID, UUID);

CREATE FUNCTION public.register_vendor_credential(
    p_gathering_id      UUID,
    p_tier_id           UUID,
    p_vendor_team_id    UUID,
    p_terms_template_id UUID,
    p_menu_template_id  UUID DEFAULT NULL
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
    v_tmpl_company  UUID;
    v_tmpl_category UUID;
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

    -- ── ADR-035: issue-time category-match guard (booth-first binding) ──
    -- When a booth (menu_template) is named, its category MUST match the tier's
    -- category. Rejected BEFORE the wrapped engine call, so no capacity is
    -- reserved on reject. An uncategorized template (NULL category) can never bind
    -- a paid credential — categorize the booth first. This is what closes the
    -- underpayment hole for the booth-first client (ADR-035 §2/consequences).
    IF p_menu_template_id IS NOT NULL THEN
        SELECT mt.vendor_company_id, mt.vendor_category_id
          INTO v_tmpl_company, v_tmpl_category
          FROM public.menu_template mt
         WHERE mt.id = p_menu_template_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Menu template % not found', p_menu_template_id
                USING ERRCODE = 'no_data_found';
        END IF;

        IF v_tmpl_company <> v_company_id THEN
            RAISE EXCEPTION 'Menu template % does not belong to vendor company %',
                p_menu_template_id, v_company_id
                USING ERRCODE = 'insufficient_privilege';
        END IF;

        IF v_tmpl_category IS DISTINCT FROM v_tier_category THEN
            RAISE EXCEPTION 'Menu template category does not match the vendor tier category — a booth may only be credentialed against its own category tier'
                USING ERRCODE = 'check_violation';
        END IF;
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

    -- Stamp the vendor columns the engine cannot set (+ the booth link, S075).
    UPDATE public.ticket
       SET ticket_type             = 'vendor',
           vendor_team_id          = p_vendor_team_id,
           vendor_category_id      = v_tier_category,
           vendor_menu_template_id = p_menu_template_id
     WHERE id = v_ticket_id;

    -- ADR-035 §5: grant durable vendor_status on the first successful issue.
    -- Idempotent — the WHERE flips it exactly once; a second issue matches no row
    -- (no re-flip, no updated_at churn, no event).
    UPDATE public.vendor_company
       SET vendor_status = true
     WHERE id = v_company_id
       AND vendor_status = false;

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref, p_vendor_team_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.register_vendor_credential(UUID, UUID, UUID, UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.register_vendor_credential(UUID, UUID, UUID, UUID, UUID) TO authenticated;

-- =====================================================================
-- 3. push_menu_template_to_live — O1 "push updates to this live event".
--    Resolves the (team, gathering)'s existing snapshot → its source template's
--    (company, name) lineage → the CURRENT active version, then re-imports it via
--    import_menu_template()'s existing supersede-by-replace machinery. No new
--    snapshot logic. Requires a prior import (this refreshes a live listing; the
--    first import is import_menu_template's job).
-- =====================================================================
CREATE OR REPLACE FUNCTION public.push_menu_template_to_live(
    p_vendor_team_id UUID,
    p_gathering_id   UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid         UUID;
    v_person_id          UUID;
    v_company_id         UUID;
    v_src_template_id    UUID;
    v_lineage_company    UUID;
    v_lineage_name       TEXT;
    v_active_template_id UUID;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to push a menu template'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Resolve the team's company + membership guard (defence in depth;
    -- import_menu_template re-checks membership and ownership).
    SELECT vt.vendor_company_id INTO v_company_id
      FROM public.vendor_team vt
     WHERE vt.id = p_vendor_team_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor team % not found', p_vendor_team_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_company_id NOT IN (SELECT public._vendor_company_ids_for_caller()) THEN
        RAISE EXCEPTION 'Person % may not push a menu for vendor company %',
            v_person_id, v_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- There must already be an imported snapshot to refresh.
    SELECT vem.source_template_id INTO v_src_template_id
      FROM public.vendor_event_menu vem
     WHERE vem.vendor_team_id = p_vendor_team_id
       AND vem.gathering_id   = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No imported menu for team % at gathering % — import a menu before pushing updates',
            p_vendor_team_id, p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Resolve the source template's lineage → its CURRENT active version.
    SELECT mt.vendor_company_id, mt.name
      INTO v_lineage_company, v_lineage_name
      FROM public.menu_template mt
     WHERE mt.id = v_src_template_id;

    SELECT mt.id INTO v_active_template_id
      FROM public.menu_template mt
     WHERE mt.vendor_company_id = v_lineage_company
       AND mt.name              = v_lineage_name
       AND mt.active            = true;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Menu lineage "%" has no active version to push', v_lineage_name
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Re-import the current active version (supersede-by-replace). Rides S022's
    -- machinery end-to-end: import_menu_template re-checks auth/membership/ownership,
    -- replaces the (team, gathering) snapshot, and emits MenuTemplateImported.
    RETURN public.import_menu_template(v_active_template_id, p_gathering_id, p_vendor_team_id);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.push_menu_template_to_live(UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.push_menu_template_to_live(UUID, UUID) TO authenticated;
