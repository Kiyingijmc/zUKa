-- Migration: vendor_menu_templates
-- Session: S022 (vendor-menu-templates) — VENDOR SESSION E (Route A, Phase 1)
-- Parent: 20260706120000_vendor_credential_no_double_issue_index.sql
--
-- Capability: the DURABLE vendor menu library (Ch 3D) — a vendor builds a menu
--   once, versions it over time, and imports a point-in-time snapshot of it into
--   any gathering's listing. Two durable library tables + one event-scoped
--   snapshot. NO money, NO ordering, NO display surface (that is Session F /
--   Phase 2). Menu prices are DISPLAY DATA, not a charge — no payment path here.
--
-- Authority: DESIGN_Vendor_Marketplace.md §5 (minimum viable schema:
--   menu_template, vendor_menu_item at Ch 3D) / §7 SESSION E (deps: Session A
--   only; independent of B/C/D). CONCEPT_In_Event_Vendor_Marketplace.md Ch 3D
--   (named, reusable, versioned menus; "create once → save → import into any
--   event → per-event tweak overrides for that event only → the library
--   template is never mutated by an import") and Ch 7 (durable-vs-ephemeral
--   entity split — the template is durable on the VendorCompany library; the
--   imported instance is ephemeral/event-scoped). Vol 05 (Temporal Truth —
--   versioned menus track price change over time). Vol 14 Ch15 (event registry).
--
-- ── Plan-gate ruling baked into this schema (founder-confirmed 2026-07-08) ──
--   Q: what does import_menu_template() write into, given Session F owns display
--      and Phase 2 owns ordering, and VendorPresence (Session B, not built) is
--      only created at the entrance scan — AFTER a pre-event import?
--   RULING: (A) — import writes an immutable point-in-time SNAPSHOT into a new
--      lightweight table vendor_event_menu, keyed (vendor_team_id, gathering_id)
--      exactly as VendorPresence / vendor_feed() key. The snapshot freezes the
--      library items as JSONB so:
--        * the durable library template is NEVER mutated by an import (Ch 3D's
--          core promise) — import only READS menu_template + vendor_menu_item;
--        * Session F's vendor_feed() gets a ready read-model with a CHEAP read
--          (one row per (team, gathering), items inline — no per-item join on
--          the attendee hot path; Africa-first);
--        * it is a zero-logic seam — no money, no ordering, no presence/credential
--          coupling (import is pre-event listing setup; it does NOT require a
--          scan or a credential, so Session E stays parallel-safe with B/C/D).
--      This is decoupled from VendorPresence deliberately: the concept's literal
--      "import into VendorPresence" cannot hold in Phase 1 because the presence
--      does not exist until the entrance scan, which is AFTER the pre-event
--      import. Keying the snapshot on (team, gathering) matches how B/F will key,
--      so Session B's presence and Session F's feed both read it without rework.
--
-- Versioning model: mirrors S020's vendor_terms_template — a new version is a
--   NEW ROW, never an UPDATE of a template body (a re-save of the same named
--   menu supersedes: prior versions go active=false, the new one is active=true;
--   history is preserved so a vendor can roll back). The UNIQUE(company, name,
--   version) constraint closes the max(version)+1 race (S020 C3 pattern — the
--   loser retries), and the partial unique active index backstops double-active.
--
-- Write posture: every new table gets ENABLE + FORCE RLS and the explicit
--   REVOKE INSERT/UPDATE/DELETE/TRUNCATE… that S019/S020 established as the
--   codebase convention (closes the Supabase broad auto-grant / TRUNCATE trap on
--   WRITES; project memory: the auto-grant trap). SELECT is owner-or-team via
--   S011's non-recursive _vendor_company_ids_for_caller() helper (ADR-022).
--   Writes flow ONLY through save_menu_template() / import_menu_template()
--   (SECURITY DEFINER, next migration). vendor_feed()'s attendee-facing read is
--   a separate gated SECURITY DEFINER path Session F adds — NOT a relaxation of
--   these tables' RLS (same precedent as vendor_presence RLS, S011).
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. menu_template — the durable, versioned menu on the vendor_company library
--    (Ch 7: survives every gathering). A "menu" is identified by
--    (vendor_company_id, name) — "Rooftop Menu", "Festival Menu" — and
--    accumulates versions over time (Temporal Truth). The CURRENT version of a
--    named menu is the active=true row.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.menu_template (
    id                UUID        NOT NULL DEFAULT gen_random_uuid(),

    vendor_company_id UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,
    name              TEXT        NOT NULL,
    version           INT         NOT NULL DEFAULT 1,
    active            BOOLEAN     NOT NULL DEFAULT true,

    attributes        JSONB       NOT NULL DEFAULT '{}',
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT menu_template_pkey PRIMARY KEY (id),
    CONSTRAINT menu_template_name_chk CHECK (btrim(name) <> ''),
    CONSTRAINT menu_template_version_chk CHECK (version >= 1),
    -- Per (company, name) version labels are authoritative: two concurrent saves
    -- cannot both mint version N (closes the max(version)+1 race — S020 C3). The
    -- loser retries.
    CONSTRAINT menu_template_company_name_version_unique
        UNIQUE (vendor_company_id, name, version)
);

CREATE TRIGGER menu_template_set_updated_at
    BEFORE UPDATE ON public.menu_template
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- One CURRENT (active) version per named menu on a company's library. Backstops
-- the supersede logic in save_menu_template() (two concurrent saves cannot both
-- leave an active row).
CREATE UNIQUE INDEX IF NOT EXISTS menu_template_active_unique
    ON public.menu_template (vendor_company_id, name) WHERE active = true;

CREATE INDEX IF NOT EXISTS menu_template_company_idx
    ON public.menu_template (vendor_company_id);

-- ---------------------------------------------------------------------------
-- 2. vendor_menu_item — the line items of a menu_template VERSION (Ch 3D/Ch 7).
--    price_ugx is integer minor units UGX (locked-money invariant) and is
--    DISPLAY DATA only — no payment path dereferences it. Items are wholly owned
--    by their template version (CASCADE): a new save is a new version row with
--    its own item set; prior versions keep their own items (history preserved).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_menu_item (
    id               UUID        NOT NULL DEFAULT gen_random_uuid(),

    menu_template_id UUID        NOT NULL REFERENCES public.menu_template(id) ON DELETE CASCADE,
    name             TEXT        NOT NULL,
    price_ugx        BIGINT      NOT NULL,
    category         TEXT,
    sort_order       INT         NOT NULL DEFAULT 0,
    available        BOOLEAN     NOT NULL DEFAULT true,

    attributes       JSONB       NOT NULL DEFAULT '{}',
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_menu_item_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_menu_item_name_chk CHECK (btrim(name) <> ''),
    CONSTRAINT vendor_menu_item_price_chk CHECK (price_ugx >= 0)
);

CREATE INDEX IF NOT EXISTS vendor_menu_item_template_idx
    ON public.vendor_menu_item (menu_template_id, sort_order);

-- ---------------------------------------------------------------------------
-- 3. vendor_event_menu — the event-scoped SNAPSHOT (plan-gate ruling A). One
--    per (vendor_team_id, gathering_id). Freezes the library items as JSONB at
--    import time so the durable template is never mutated by an import, and so
--    Session F's vendor_feed() reads one cheap row (items inline, no join) per
--    (team, gathering). Re-import supersedes-by-replace (save_menu_template's
--    sibling RPC deletes + re-inserts this row); the UNIQUE below enforces one
--    live snapshot per event.
--
--    items JSONB shape (frozen copy of the library items at import time):
--      [ { "name": text, "price_ugx": bigint, "category": text|null,
--          "sort_order": int, "available": bool }, ... ]
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_event_menu (
    id                      UUID        NOT NULL DEFAULT gen_random_uuid(),

    vendor_team_id          UUID        NOT NULL REFERENCES public.vendor_team(id) ON DELETE RESTRICT,
    gathering_id            UUID        NOT NULL REFERENCES public.gathering(id) ON DELETE RESTRICT,
    source_template_id      UUID        NOT NULL REFERENCES public.menu_template(id) ON DELETE RESTRICT,
    source_template_version INT         NOT NULL,
    items                   JSONB       NOT NULL,
    imported_by_person_id   UUID        NOT NULL REFERENCES public.person(id) ON DELETE RESTRICT,
    imported_at             TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_event_menu_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_event_menu_items_is_array CHECK (jsonb_typeof(items) = 'array'),
    -- One live snapshot per team per gathering (re-import replaces).
    CONSTRAINT vendor_event_menu_team_gathering_unique
        UNIQUE (vendor_team_id, gathering_id)
);

-- Session F's vendor_feed() reads per gathering — index for it (a company-scoped
-- read here; F's attendee read is its own gated SECURITY DEFINER path).
CREATE INDEX IF NOT EXISTS vendor_event_menu_gathering_idx
    ON public.vendor_event_menu (gathering_id);

-- ---------------------------------------------------------------------------
-- 4. RLS + grants. Owner-or-team read via the ADR-022 helper; no client write
--    path (default-deny + explicit REVOKE closes the Supabase auto-grant trap).
-- ---------------------------------------------------------------------------

-- menu_template --------------------------------------------------------------
ALTER TABLE public.menu_template ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.menu_template FORCE  ROW LEVEL SECURITY;

CREATE POLICY menu_template_select_owner_or_member
    ON public.menu_template
    FOR SELECT
    TO authenticated
    USING (vendor_company_id IN (SELECT public._vendor_company_ids_for_caller()));

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.menu_template FROM anon, authenticated;
GRANT SELECT ON TABLE public.menu_template TO authenticated;

-- vendor_menu_item -----------------------------------------------------------
ALTER TABLE public.vendor_menu_item ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_menu_item FORCE  ROW LEVEL SECURITY;

CREATE POLICY vendor_menu_item_select_owner_or_member
    ON public.vendor_menu_item
    FOR SELECT
    TO authenticated
    USING (
        menu_template_id IN (
            SELECT mt.id FROM public.menu_template mt
             WHERE mt.vendor_company_id IN (SELECT public._vendor_company_ids_for_caller())
        )
    );

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.vendor_menu_item FROM anon, authenticated;
GRANT SELECT ON TABLE public.vendor_menu_item TO authenticated;

-- vendor_event_menu ----------------------------------------------------------
ALTER TABLE public.vendor_event_menu ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_event_menu FORCE  ROW LEVEL SECURITY;

CREATE POLICY vendor_event_menu_select_owner_or_member
    ON public.vendor_event_menu
    FOR SELECT
    TO authenticated
    USING (
        vendor_team_id IN (
            SELECT vt.id FROM public.vendor_team vt
             WHERE vt.vendor_company_id IN (SELECT public._vendor_company_ids_for_caller())
        )
    );

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.vendor_event_menu FROM anon, authenticated;
GRANT SELECT ON TABLE public.vendor_event_menu TO authenticated;
