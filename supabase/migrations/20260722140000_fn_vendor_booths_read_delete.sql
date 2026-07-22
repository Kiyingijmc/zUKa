-- Migration: fn_vendor_booths_read_delete
-- Session: S077 (vendor-booths-read-delete-backend)
-- Parent: 20260722130000_fn_my_team_vendor_orders.sql
--
-- Closes the three hard backend dependencies the §17 A1 design pass named as
-- blocking the /vendor Template Manager entirely:
--   1. get_vendor_company()   — + vendor_status / plan / max_active_templates /
--        active_template_count. This is the deferred FOLLOW-UP that S075's schema
--        migration (20260722100000:44-48) explicitly punted to this session: it
--        added vendor_company.plan/vendor_status server-side but did NOT expose
--        them on the sole client read RPC. The /vendor entry gate reads
--        vendor_status; the at-cap "+ New booth" affordance reads
--        active_template_count vs max_active_templates. All four are visible to a
--        team MEMBER as well as the owner (unlike momo_number/owner_person_id,
--        which stay owner-only) — the gate/affordance apply to the whole team.
--   2. my_vendor_booths()     — NEW. The booths list: one row per ACTIVE
--        menu_template lineage across all of the caller's companies, with the
--        derived signals the manager renders (category name, usage count, the
--        category-lock flag, and any LIVE gatherings the booth is imported into).
--   3. deactivate_menu_template() — NEW. The delete affordance. menu_template has
--        NO hard-DELETE path (FK RESTRICT from vendor_menu_item/ticket/
--        vendor_event_menu + the versioned-never-deleted invariant); "delete" is a
--        soft deactivate (active=false), gated so a paid-used or upcoming/live-
--        attached booth cannot vanish out from under a credential or a live listing.
--
-- ── get_vendor_company: DROP+CREATE is REQUIRED (not CREATE OR REPLACE) ──
--   Appending four columns to a RETURNS TABLE changes the function's return type,
--   which CREATE OR REPLACE cannot do ("cannot change return type of existing
--   function"). Verified against the live shape (pg_get_function_result). There are
--   NO internal callers (grep: get_vendor_company is referenced only by prose in
--   migration headers) — it is a client-only read RPC — so the DROP is safe. The
--   REVOKE ... FROM PUBLIC, anon / GRANT ... TO authenticated posture from
--   20260702120005 is preserved verbatim below.
--
-- ── Lineage joins (the derived signals must survive a re-version) ──
--   A "booth" is the (vendor_company_id, name) LINEAGE, surfaced as its current
--   active menu_template row. used_at_count / category_locked / live_gathering_refs
--   are counted across the WHOLE lineage (join ticket/vendor_event_menu back to
--   menu_template by (company, name), NOT by the single active row's id) — a
--   re-version mints a new active id, so keying on that id would reset the count to
--   0 and drop the lock. This mirrors the category-lock predicate
--   save_menu_template() itself uses (20260722100001:208-217).
--
-- ── Read-surface sweep (DoD §4a) ──
--   All three functions are SECURITY DEFINER and self-scope every row to the
--   caller's own companies via _vendor_company_ids_for_caller() (ADR-022). They
--   widen NO table grant and NO RLS policy, and introduce NO new row class on a
--   shared table. get_vendor_company still returns exactly one company (its fixed,
--   now-wider column list); my_vendor_booths returns only the caller's own active
--   lineages (a second company's booths are invisible). No attendee/back-office
--   surface changes. anon cannot EXECUTE any of the three (REVOKE below).
--
-- Money posture (ADR-026 §5): NONE of these paths touch commission_debt_ledger or
--   accrue a fee — they are metadata reads and a soft-deactivate. The pgTAP suite
--   pins settlement-exclusion for all three.
--
-- Traps handled: #1 (REVOKE FROM PUBLIC), #2 (auth.uid(), never current_user),
--   #3 (domain event after its row, no RAISE after), #8 (ambiguous OUT column —
--   every output column sourced from a subquery alias / table alias).
--
-- Authority: living-doc §17 (Vendor Template Manager /vendor A1) · ADR-035 (booth
--   category typing / plan-cap seam / category-lock) · ADR-015 (append-only events)
--   · ADR-022 (_vendor_company_ids_for_caller) · ADR-026 §5 (settlement exclusion)
--   · Bible Vol 14 (Ticketing & Commerce — vendor marketplace).
--
-- Forward-only. No rollback migration. No new dependency; within the locked stack.

-- =====================================================================
-- 1. get_vendor_company — + vendor_status / plan / max_active_templates /
--    active_template_count (member-visible; momo_number/owner_person_id stay
--    owner-only). DROP+CREATE for the return-type change; grants preserved.
-- =====================================================================
DROP FUNCTION IF EXISTS public.get_vendor_company(UUID);

CREATE FUNCTION public.get_vendor_company(
    p_company_id UUID
)
RETURNS TABLE (
    id                     UUID,
    name                   TEXT,
    logo_url               TEXT,
    momo_number            TEXT,
    owner_person_id        UUID,
    fee_cleared            BOOLEAN,
    reputation             NUMERIC(3,2),
    attributes             JSONB,
    version                INT,
    created_at             TIMESTAMPTZ,
    updated_at             TIMESTAMPTZ,
    vendor_status          BOOLEAN,
    plan                   TEXT,
    max_active_templates   INT,
    active_template_count  INT
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
    v_person_id UUID;
    v_is_owner  BOOLEAN := false;
    v_is_member BOOLEAN := false;
BEGIN
    SELECT p.id INTO v_person_id
      FROM public.person p
     WHERE p.auth_user_id = auth.uid();

    IF NOT FOUND THEN
        RETURN; -- unauthenticated or no Person record: no rows
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.vendor_company vc
         WHERE vc.id = p_company_id AND vc.owner_person_id = v_person_id
    ) INTO v_is_owner;

    IF NOT v_is_owner THEN
        SELECT EXISTS (
            SELECT 1
              FROM public.vendor_team vt
              JOIN public.vendor_team_member vtm ON vtm.vendor_team_id = vt.id
             WHERE vt.vendor_company_id = p_company_id
               AND vtm.person_id = v_person_id
        ) INTO v_is_member;
    END IF;

    IF NOT (v_is_owner OR v_is_member) THEN
        RETURN; -- not visible to this caller
    END IF;

    RETURN QUERY
    SELECT
        vc.id,
        vc.name,
        vc.logo_url,
        CASE WHEN v_is_owner THEN vc.momo_number ELSE NULL END,
        CASE WHEN v_is_owner THEN vc.owner_person_id ELSE NULL END,
        vc.fee_cleared,
        vc.reputation,
        vc.attributes,
        vc.version,
        vc.created_at,
        vc.updated_at,
        -- Member-visible booth-manager fields (ADR-035 §4/§5). The plan-cap mirrors
        -- save_menu_template's resolution (20260722100001:180): free = 3 active
        -- templates, any other plan uncapped (NULL) until sub-project E wires real
        -- caps. active_template_count is the live count the client compares against
        -- max_active_templates to disable "+ New booth" at the cap.
        vc.vendor_status,
        vc.plan,
        (CASE vc.plan WHEN 'free' THEN 3 ELSE NULL END)::INT,
        (SELECT count(*)::INT
           FROM public.menu_template mt
          WHERE mt.vendor_company_id = vc.id
            AND mt.active = true)
      FROM public.vendor_company vc
     WHERE vc.id = p_company_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.get_vendor_company(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.get_vendor_company(UUID) TO authenticated;

-- =====================================================================
-- 2. my_vendor_booths — the booths list. One row per ACTIVE lineage across all of
--    the caller's companies. Derived signals are counted across the whole
--    (company, name) lineage so a re-version never resets them.
-- =====================================================================
CREATE OR REPLACE FUNCTION public.my_vendor_booths()
RETURNS TABLE (
    template_id         UUID,
    vendor_company_id   UUID,
    name                TEXT,
    vendor_category_id  UUID,
    category_name       TEXT,
    version             INT,
    used_at_count       INT,
    category_locked     BOOLEAN,
    live_gathering_refs UUID[]
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid UUID;
BEGIN
    -- Auth guard (trap #2: identity via auth.uid(), inside the helper). anon is
    -- denied at the ACL; this is defence-in-depth for that path.
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to list your vendor booths'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Every output column is taken from the subquery alias q, so no bare reference
    -- collides with an implicit OUT-param of the RETURNS TABLE (trap #8). The
    -- LATERALs count over the whole (company, name) lineage — join ticket /
    -- vendor_event_menu back to menu_template by lineage keys, never the active id.
    RETURN QUERY
    SELECT q.template_id, q.vendor_company_id, q.name, q.vendor_category_id,
           q.category_name, q.version, q.used_at_count, q.category_locked,
           q.live_gathering_refs
    FROM (
        SELECT
            b.id                AS template_id,
            b.vendor_company_id AS vendor_company_id,
            b.name              AS name,
            b.vendor_category_id AS vendor_category_id,
            vcat.name           AS category_name,
            b.version           AS version,
            COALESCE(u.used_at_count, 0)            AS used_at_count,
            COALESCE(l.category_locked, false)      AS category_locked,
            COALESCE(lg.live_gathering_refs, ARRAY[]::uuid[]) AS live_gathering_refs
        FROM public.menu_template b
        LEFT JOIN public.vendor_category vcat
               ON vcat.id = b.vendor_category_id
        -- used_at_count: tickets referencing ANY version in this lineage.
        LEFT JOIN LATERAL (
            SELECT count(*)::INT AS used_at_count
              FROM public.ticket tk
              JOIN public.menu_template mt ON mt.id = tk.vendor_menu_template_id
             WHERE mt.vendor_company_id = b.vendor_company_id
               AND mt.name              = b.name
        ) u ON true
        -- category_locked: same predicate save_menu_template uses (a paid,
        -- non-terminal vendor credential exists on the lineage).
        LEFT JOIN LATERAL (
            SELECT EXISTS (
                SELECT 1
                  FROM public.ticket tk
                  JOIN public.menu_template mt ON mt.id = tk.vendor_menu_template_id
                 WHERE mt.vendor_company_id = b.vendor_company_id
                   AND mt.name              = b.name
                   AND tk.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN')
            ) AS category_locked
        ) l ON true
        -- live_gathering_refs: LIVE gatherings the lineage is imported into.
        LEFT JOIN LATERAL (
            SELECT array_agg(DISTINCT g.id) AS live_gathering_refs
              FROM public.vendor_event_menu vem
              JOIN public.menu_template mt ON mt.id = vem.source_template_id
              JOIN public.gathering g      ON g.id  = vem.gathering_id
             WHERE mt.vendor_company_id = b.vendor_company_id
               AND mt.name              = b.name
               AND g.status             = 'LIVE'
        ) lg ON true
        WHERE b.active = true
          AND b.vendor_company_id IN (SELECT public._vendor_company_ids_for_caller())
    ) q
    ORDER BY q.vendor_company_id, q.name;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.my_vendor_booths()
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.my_vendor_booths() TO authenticated;

-- =====================================================================
-- 3. deactivate_menu_template — the /vendor delete affordance. Soft deactivate
--    only (menu_template has no hard-DELETE path). Gated: a paid-used lineage or a
--    booth attached to an upcoming/live gathering cannot be deactivated.
-- =====================================================================
CREATE OR REPLACE FUNCTION public.deactivate_menu_template(
    p_template_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid  UUID;
    v_person_id   UUID;
    v_company_id  UUID;
    v_name        TEXT;
    v_rows        INT;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to deactivate a menu template'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Resolve the template's lineage (company, name).
    SELECT mt.vendor_company_id, mt.name
      INTO v_company_id, v_name
      FROM public.menu_template mt
     WHERE mt.id = p_template_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Menu template % not found', p_template_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Membership guard: the caller must belong to the owning company.
    IF v_company_id NOT IN (SELECT public._vendor_company_ids_for_caller()) THEN
        RAISE EXCEPTION 'Person % may not deactivate a menu for vendor company %',
            v_person_id, v_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Guard 1 (paid-used): a lineage that has issued a paid (non-terminal) vendor
    -- credential cannot be deactivated — its booth backs a live credential. Only
    -- its CATEGORY is locked (save_menu_template); the booth itself must remain.
    -- Same predicate as the category-lock check, but a DISTINCT message.
    IF EXISTS (
        SELECT 1
          FROM public.ticket tk
          JOIN public.menu_template mt ON mt.id = tk.vendor_menu_template_id
         WHERE mt.vendor_company_id = v_company_id
           AND mt.name              = v_name
           AND tk.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN')
    ) THEN
        RAISE EXCEPTION 'Menu "%" has issued a paid vendor credential — a paid-used booth cannot be deactivated (only its category is locked); it must remain for its credential', v_name
            USING ERRCODE = 'check_violation';
    END IF;

    -- Guard 2 (upcoming/live-attached): a booth imported into a gathering that is
    -- still PUBLISHED/ACTIVE/LIVE cannot vanish from under that listing. ENDED /
    -- CLOSED / CANCELLED / DRAFT are fine (a stale or draft listing may be dropped).
    IF EXISTS (
        SELECT 1
          FROM public.vendor_event_menu vem
          JOIN public.menu_template mt ON mt.id = vem.source_template_id
          JOIN public.gathering g      ON g.id  = vem.gathering_id
         WHERE mt.vendor_company_id = v_company_id
           AND mt.name              = v_name
           AND g.status IN ('PUBLISHED','ACTIVE','LIVE')
    ) THEN
        RAISE EXCEPTION 'Menu "%" is attached to an upcoming or live gathering — remove it from that listing before deactivating the booth', v_name
            USING ERRCODE = 'check_violation';
    END IF;

    -- Soft deactivate (idempotent — the WHERE matches nothing if already inactive,
    -- so a second call is a no-op with no event churn).
    UPDATE public.menu_template mt
       SET active = false
     WHERE mt.id = p_template_id
       AND mt.active = true;
    GET DIAGNOSTICS v_rows = ROW_COUNT;

    -- Emit the domain event only on a real state change (ADR-015). After the row,
    -- no RAISE follows (trap #3).
    IF v_rows > 0 THEN
        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'MenuTemplate', p_template_id, 'MenuTemplateDeactivated', 1,
            jsonb_build_object(
                'template_id',       p_template_id,
                'vendor_company_id', v_company_id,
                'name',              v_name
            ),
            jsonb_build_object('source', 'rpc:deactivate_menu_template', 'version', 1),
            v_person_id
        );
    END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.deactivate_menu_template(UUID)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.deactivate_menu_template(UUID) TO authenticated;
