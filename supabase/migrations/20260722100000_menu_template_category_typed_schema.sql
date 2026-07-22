-- Migration: menu_template_category_typed_schema
-- Session: S075 (vendor-template-schema-backend) — ADR-035 build, schema half
-- Parent: 20260721110000_gathering_tier_seats_per_unit.sql
--
-- ADR-035 (ACCEPTED 2026-07-21) closes the one real schema gap the founder named:
-- there is NO link between a durable vendor `menu_template` (S022) and a
-- `vendor_category`. Templates are name-keyed only; category lives entirely on the
-- tier/credential side — so nothing stops a cheap-category booth being run under an
-- expensive-category credential (the underpayment hole). This migration adds the
-- load-bearing columns; the guards/RPCs land in the sibling fn migration
-- (20260722100001). It does NOT introduce a parallel `vendor_template` entity
-- (ADR-035 decision 1, rejected alternative) — it extends S022's `menu_template`.
--
-- Columns added (all forward-only, ADR-035 §2/§4/§5 + the O2 detailed-design call):
--   menu_template.vendor_category_id  — the category-type (nullable until first
--       categorized use — ADR-035 decision 2). FK RESTRICT to vendor_category.
--   vendor_company.plan               — the plan-cap SEAM (ADR-035 §4). Defaults
--       'free'; the real tiers/entitlements/billing are sub-project E (its own
--       ADR + legal + security). This migration only reserves the field.
--   vendor_company.vendor_status      — durable capability flag, auto-granted on
--       first successful vendor-credential issue (ADR-035 §5). Set by
--       register_vendor_credential (sibling migration); this is what will gate the
--       client's /vendor entry point.
--   ticket.vendor_menu_template_id    — the booth↔credential link (O2 resolution,
--       see the fn migration header). Nullable (legacy/uncategorized issues carry
--       NULL). This is the direct signal save_menu_template() reads to enforce the
--       category-lock ("a lineage that has issued a paid vendor ticket").
--
-- ── Shared-table read-surface sweep (DoD §4a, PRE-build) ──
--   menu_template   — SELECT is company owner-or-member only (RLS
--       menu_template_select_owner_or_member + table GRANT SELECT). A new
--       category column widens NO reader: it is visible only to a company's own
--       people, same as every other menu_template column. No attendee/back-office
--       reader exists.
--   ticket          — direct authenticated SELECT is REVOKEd (20260630150000);
--       the only client read is the row-owner RLS policy ticket_select_own
--       (20260630160002). vendor_menu_template_id on a vendor ticket is a company's
--       own template id, visible only to that ticket's owner (the vendor). Not
--       personal data, not attendee-facing. No new reader, no leak.
--   vendor_company  — direct authenticated SELECT is REVOKEd (20260702120005);
--       the sole client read is get_vendor_company(), a curated SECURITY DEFINER
--       RPC with a FIXED column list. plan / vendor_status are therefore NOT
--       client-readable by adding them here — they are set/read server-side and by
--       superuser tests only. Exposing them to the client (to gate /vendor and
--       disable "+ New booth" at the cap) is a deliberate FOLLOW-UP for the
--       vendor-template-manager-flutter session, which will add them to
--       get_vendor_company's RETURNS TABLE and echo the shape into the RPC
--       contract. Kept out of THIS session to avoid a read-RPC signature change.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. menu_template.vendor_category_id — the category-type (ADR-035 decision 2).
--    Nullable until first categorized use; FK RESTRICT so a category in use by a
--    template cannot be hard-deleted out from under it (categories are
--    deactivated, never deleted — vendor_category.active).
-- ---------------------------------------------------------------------------
ALTER TABLE public.menu_template
    ADD COLUMN IF NOT EXISTS vendor_category_id UUID
        REFERENCES public.vendor_category(id) ON DELETE RESTRICT;

-- Partial: only categorized templates are indexed (most reads filter to a
-- category an event accepts; uncategorized drafts are not a filter target).
CREATE INDEX IF NOT EXISTS menu_template_category_idx
    ON public.menu_template (vendor_category_id) WHERE vendor_category_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 2. vendor_company.plan — the plan-cap seam (ADR-035 §4). Free-tier default.
--    NOT a billing/entitlement matrix (that is sub-project E). No CHECK on the
--    value set: E will introduce paid plan labels without needing to alter this
--    constraint; the cap resolution in save_menu_template() treats any non-'free'
--    plan as uncapped until E wires real caps.
-- ---------------------------------------------------------------------------
ALTER TABLE public.vendor_company
    ADD COLUMN IF NOT EXISTS plan TEXT NOT NULL DEFAULT 'free';

ALTER TABLE public.vendor_company
    ADD COLUMN IF NOT EXISTS vendor_status BOOLEAN NOT NULL DEFAULT false;

COMMENT ON COLUMN public.vendor_company.plan IS
    'ADR-035 §4 plan-cap seam. Free-tier default; real paid plans + entitlement matrix are sub-project E (separate ADR/legal/security). Read by save_menu_template() to resolve max active templates.';
COMMENT ON COLUMN public.vendor_company.vendor_status IS
    'ADR-035 §5 durable vendor-status. Auto-set true (idempotent) by register_vendor_credential on the first successful vendor-credential issue. Gates the client /vendor template manager (client read exposure is a vendor-template-manager-flutter follow-up).';

-- ---------------------------------------------------------------------------
-- 3. ticket.vendor_menu_template_id — the booth↔credential link (O2). Nullable:
--    a credential MAY be acquired for a specific booth (menu_template) so the
--    issue path can enforce template.vendor_category_id == tier.vendor_category_id
--    and so save_menu_template() can detect "this lineage issued a paid credential"
--    for the category-lock. Legacy/uncategorized issues carry NULL. FK RESTRICT —
--    menu_template rows are versioned+deactivated, never deleted.
-- ---------------------------------------------------------------------------
ALTER TABLE public.ticket
    ADD COLUMN IF NOT EXISTS vendor_menu_template_id UUID
        REFERENCES public.menu_template(id) ON DELETE RESTRICT;

-- The category-lock lookup in save_menu_template() joins tickets by this column.
CREATE INDEX IF NOT EXISTS ticket_vendor_menu_template_idx
    ON public.ticket (vendor_menu_template_id) WHERE vendor_menu_template_id IS NOT NULL;

COMMENT ON COLUMN public.ticket.vendor_menu_template_id IS
    'ADR-035 O2 booth↔credential link. The menu_template a vendor credential was acquired for (nullable; NULL for legacy/uncategorized issues). Set by register_vendor_credential; read by save_menu_template() for the category-lock.';
