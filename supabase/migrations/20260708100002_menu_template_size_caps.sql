-- Migration: menu_template_size_caps
-- Session: S023 pre-work (closes RS022-F1) — bound the vendor menu snapshot so
--   Session F's vendor_feed() attendee hot-path read stays genuinely cheap
--   (Africa-first: 2 GB Android / 3G).
-- Parent: 20260708100001_fn_vendor_menu_templates.sql
--
-- RS022-F1: save_menu_template() / import_menu_template() accepted UNBOUNDED item
--   sets, so the vendor_event_menu.items JSONB that the S022 plan-gate justified as
--   a "one cheap row, items inline" hot-path read for vendor_feed() had no size
--   bound. A vendor could freeze a 5,000-item menu into the snapshot and Session F
--   would ship it whole to a 2 GB phone over 3G — silently defeating the very
--   Africa-first promise the snapshot design exists to deliver.
--
-- This lands the bounds at the STORAGE layer (CHECK constraints — cannot be
--   bypassed by any write path, present or future), and the vendor_event_menu
--   items-count CHECK is the authoritative cap on exactly the blob vendor_feed
--   reads. Generous limits — a real vendor menu is ~20-80 items:
--     * vendor_event_menu.items   : <= 200 elements   (THE hot-path blob cap)
--     * vendor_menu_item.name      : <= 120 chars
--     * vendor_menu_item.category  : <= 60 chars
--     * vendor_menu_item.price_ugx : <= 100,000,000    (display sanity ceiling; still >= 0)
--     * menu_template.name         : <= 120 chars
--
-- The RPCs already let a check_violation bubble as a clean rejection, so no
--   function rewrite is required for the bound itself. A FRIENDLY per-message guard
--   at save_menu_template() (reject > 200 items up front, so a vendor is told at
--   authoring time rather than at import) is a nice-to-have to fold into
--   save_menu_template()'s next CREATE OR REPLACE — the storage CHECK below is the
--   hard, unbypassable bound and closes RS022-F1 on its own.
--
-- Pre-launch: no production menu data — these validate immediately against dev/test
--   fixtures (all well under the caps). Forward-only. No rollback migration.

ALTER TABLE public.menu_template
    ADD CONSTRAINT menu_template_name_len_chk
    CHECK (char_length(name) <= 120);

ALTER TABLE public.vendor_menu_item
    ADD CONSTRAINT vendor_menu_item_name_len_chk
    CHECK (char_length(name) <= 120);

ALTER TABLE public.vendor_menu_item
    ADD CONSTRAINT vendor_menu_item_category_len_chk
    CHECK (category IS NULL OR char_length(category) <= 60);

-- Upper bound complements the existing vendor_menu_item_price_chk (price_ugx >= 0).
ALTER TABLE public.vendor_menu_item
    ADD CONSTRAINT vendor_menu_item_price_ceiling_chk
    CHECK (price_ugx <= 100000000);

-- THE hot-path bound: the frozen snapshot vendor_feed() reads can never exceed
-- 200 items, regardless of which path (RPC or a future one) wrote it.
ALTER TABLE public.vendor_event_menu
    ADD CONSTRAINT vendor_event_menu_items_count_chk
    CHECK (jsonb_array_length(items) <= 200);

COMMENT ON CONSTRAINT vendor_event_menu_items_count_chk ON public.vendor_event_menu IS
    'RS022-F1: caps the frozen snapshot at 200 items so Session F vendor_feed() stays a cheap attendee-hot-path read (Africa-first). Storage-layer bound, unbypassable.';
