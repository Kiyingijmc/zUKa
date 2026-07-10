-- Migration: vendor_order (Phase-2 Vendor Order Fulfilment — schema)
-- Session: S025 (vendor-order-fulfilment) — VENDOR SESSION H (Route A, Phase 2)
-- Parent: 20260709120000_fn_vendor_tier_read_surface_isolation.sql (S026)
--
-- Capability: the append-only-event-sourced order between an attendee (buyer) and
--   a vendor team at a gathering — PLACED → PREPARING → READY → COLLECTED, with
--   REJECTED / CANCELLED / EXPIRED terminals. The row is a PROJECTION of the
--   order's domain-event history (ADR-015): transitions flow ONLY through the
--   SECURITY DEFINER RPCs (next migration), each of which appends the matching
--   VendorOrder* event AND advances this row's status in the same transaction.
--   The append-only truth lives in domain_events; this row mirrors the latest
--   state for cheap reads. No client role may write it (default-deny + REVOKE) —
--   an "illegal in-place state jump" is impossible because no caller can UPDATE
--   status directly, and the RPCs enforce the legal transition graph.
--
-- Money posture (SOUL red line 4 · NPS Act 2020 · CLAUDE.md §5): ZUKA is BLIND to
--   the buyer→vendor money. The buyer pays the vendor's own MoMo DIRECTLY; ZUKA
--   never initiates or splits that payment. THERE IS NO `PAID` STATE — the status
--   CHECK below deliberately omits it. The only money surface ZUKA owns is a
--   success-based B2B software fee accrued to the vendor COMPANY on the one
--   on-platform signal it can trust (COLLECTED), computed from the in-app LISTED
--   order value (never a real/confirmed amount), written as a direct 'accrual'
--   into commission_debt_ledger (S018). See the fee-policy table + the fn migration.
--
-- Authority: CONCEPT_In_Event_Vendor_Marketplace.md §9B (payment-blind fulfilment)
--   + Ch 9 (tiered forgiving order fee) + Ch 3G (company-level commission lock) +
--   Ch 3H (trackability — anti-gaming) + Ch 8 (Phase 2 boundary). Design of record:
--   docs/superpowers/specs/2026-07-06-settlement-triage-phase2-fulfilment-design.md
--   §3. Vol 14 Ch11 (vendor-direct money) / Ch15 (event registry — the seven
--   VendorOrder* events registered same-commit). ADR-015 (append-only), ADR-016
--   (Supabase-first), ADR-022 (circular-RLS SECURITY DEFINER helper pattern, S011).
--   Plan-gate rulings (founder-confirmed 2026-07-10): fee inert at launch (T=∞/R=0);
--   EXPIRED = pg_cron sweep, 4h TTL, offline-COLLECTED-supersedes-EXPIRED; cancel
--   only while PLACED; no fee on lapse. G2: the order lives as an order_qr_token in
--   the buyer's Smart Bucket (CONCEPT_Smart_Bucket_Reconciliation.md Extension 1) —
--   a typed collection-token REFERENCE on this row, NOT a new store (the future
--   BucketItem generalization stays dormant).
--
-- G1 / DPPA-2019 (CONCEPT_EventStore_PII_Erasure.md, PII-by-reference MVP cut):
--   this row and every VendorOrder* event payload carry IDs BY REFERENCE
--   (buyer_person_id, vendor_team_id, …) and non-identifying facts only. The
--   items JSONB holds MENU-ITEM product data (name/price/qty) — product data, not
--   personal data — never a buyer name/phone/email. No raw PII in the immutable store.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. vendor_order_fee_policy — the singleton platform fee config (Ch 9 tiers).
--    Launch state is INERT (tier0_threshold_ugx = BIGINT max ≈ ∞, rate_bps = 0)
--    so NO order fee is live until the founder + zuka-legal seed real numbers —
--    exactly the S024 "inert-by-config until seeded" pattern. rate_bps is basis
--    points (integer; 200 = 2%) to keep the locked integer-money invariant (no
--    DECIMAL). The fee helper (next migration) reads this as its owner, bypassing
--    RLS; no client role ever needs it, so it is default-deny with no SELECT grant.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_order_fee_policy (
    id                  BOOLEAN     NOT NULL DEFAULT true,   -- singleton guard
    tier0_threshold_ugx BIGINT      NOT NULL DEFAULT 9223372036854775807,
    rate_bps            INT         NOT NULL DEFAULT 0,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_order_fee_policy_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_order_fee_policy_singleton_chk CHECK (id = true),
    CONSTRAINT vendor_order_fee_policy_threshold_chk CHECK (tier0_threshold_ugx >= 0),
    CONSTRAINT vendor_order_fee_policy_rate_chk CHECK (rate_bps >= 0 AND rate_bps <= 10000)
);

-- Seed the singleton at launch-inert values (T = ∞, R = 0 → every order free).
INSERT INTO public.vendor_order_fee_policy (id)
VALUES (true)
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.vendor_order_fee_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_order_fee_policy FORCE  ROW LEVEL SECURITY;
-- No policies → default-deny for every client role. Writers/readers are the
-- SECURITY DEFINER fee helper (bypasses RLS as owner) and superuser migrations.
REVOKE ALL ON TABLE public.vendor_order_fee_policy FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. vendor_order — the projection row.
--    vendor_company_id is denormalized from vendor_team at placement (the
--    commission lock + accrual are COMPANY-level, Ch 3G; a team's company never
--    changes) so the accrual path needs no join. listed_value_ugx is computed
--    SERVER-SIDE from the frozen items at placement (G3) — the buyer never sets
--    a price. source_event_menu_id records the exact vendor_event_menu snapshot
--    the order was placed against (temporal-truth provenance: the buyer ordered
--    from the frozen event listing, which itself carries source_template_id/
--    version — a stronger provenance than a mutable library vendor_menu_item id,
--    which the S022 snapshot deliberately dropped to stay decoupled).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_order (
    id                  UUID        NOT NULL DEFAULT gen_random_uuid(),

    gathering_id        UUID        NOT NULL REFERENCES public.gathering(id) ON DELETE RESTRICT,
    vendor_team_id      UUID        NOT NULL REFERENCES public.vendor_team(id) ON DELETE RESTRICT,
    vendor_company_id   UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,
    buyer_person_id     UUID        NOT NULL REFERENCES public.person(id) ON DELETE RESTRICT,
    source_event_menu_id UUID       NOT NULL REFERENCES public.vendor_event_menu(id) ON DELETE RESTRICT,

    status              TEXT        NOT NULL DEFAULT 'PLACED',

    -- Frozen line-item snapshot at placement (product data, not PII):
    --   [ { "name": text, "unit_price_ugx": bigint, "quantity": int,
    --       "line_value_ugx": bigint }, ... ]
    items               JSONB       NOT NULL,
    listed_value_ugx    BIGINT      NOT NULL,   -- Σ line_value_ugx (G3, server-computed)

    -- The collection token in the buyer's Smart Bucket (G2): the vendor scans this
    -- at handover. Reference only; no new bucket store.
    order_qr_token      UUID        NOT NULL DEFAULT gen_random_uuid(),

    -- Audit convenience: the accrual amount written on COLLECTED (NULL when none —
    -- Tier-0/inert or a non-COLLECTED terminal). The ledger remains the source of truth.
    fee_accrued_ugx     BIGINT,

    placed_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    ready_at            TIMESTAMPTZ,             -- set on →READY; the EXPIRED TTL anchor
    collected_at        TIMESTAMPTZ,             -- physical scan time (= occurred_at) on COLLECTED
    terminal_at         TIMESTAMPTZ,             -- when any terminal state was reached
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_order_pkey PRIMARY KEY (id),
    -- NO 'PAID' — ZUKA is blind to the money (SOUL red line 4). Do not add it.
    CONSTRAINT vendor_order_status_chk CHECK (
        status IN ('PLACED','PREPARING','READY','COLLECTED','REJECTED','CANCELLED','EXPIRED')
    ),
    CONSTRAINT vendor_order_items_is_array_chk
        CHECK (jsonb_typeof(items) = 'array' AND jsonb_array_length(items) > 0),
    CONSTRAINT vendor_order_listed_value_chk CHECK (listed_value_ugx >= 0),
    CONSTRAINT vendor_order_fee_accrued_chk CHECK (fee_accrued_ugx IS NULL OR fee_accrued_ugx > 0),
    CONSTRAINT vendor_order_qr_token_unique UNIQUE (order_qr_token)
);

-- The fulfilment scan looks up by order_qr_token (covered by the UNIQUE above).
-- Vendor console: "my team's live orders" — status-filtered per team.
CREATE INDEX IF NOT EXISTS vendor_order_team_status_idx
    ON public.vendor_order (vendor_team_id, status);
-- Buyer: "my orders".
CREATE INDEX IF NOT EXISTS vendor_order_buyer_idx
    ON public.vendor_order (buyer_person_id);
-- Company accrual read: "this company's prior COLLECTED volume" (fee tiering).
CREATE INDEX IF NOT EXISTS vendor_order_company_status_idx
    ON public.vendor_order (vendor_company_id, status);
-- The EXPIRED sweep scans only READY orders by age.
CREATE INDEX IF NOT EXISTS vendor_order_ready_sweep_idx
    ON public.vendor_order (ready_at) WHERE status = 'READY';

-- ---------------------------------------------------------------------------
-- 3. RLS. Read-only for the two parties (buyer, vendor team); NO client write
--    path (default-deny + explicit REVOKE closes the Supabase auto-grant trap).
--    All writes flow through the SECURITY DEFINER RPCs (next migration), which
--    bypass RLS as owner.
-- ---------------------------------------------------------------------------

-- Helper: the vendor_team ids the caller may act for — direct team membership
-- UNION teams of companies the caller owns/co-manages (ADR-022 family helper;
-- mirrors _vendor_company_ids_for_caller()'s identity resolution). SECURITY
-- DEFINER because vendor_team_member / vendor_company base reads are RLS/REVOKE
-- restricted — the helper resolves the id set as its owner, then the caller-facing
-- policy only sees the resulting ids.
CREATE OR REPLACE FUNCTION public._vendor_team_ids_for_caller()
RETURNS SETOF UUID
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
    SELECT vtm.vendor_team_id
      FROM public.vendor_team_member vtm
     WHERE vtm.person_id IN (SELECT id FROM public.person WHERE auth_user_id = auth.uid())
    UNION
    SELECT vt.id
      FROM public.vendor_team vt
     WHERE vt.vendor_company_id IN (SELECT public._vendor_company_ids_for_caller());
$$;

REVOKE EXECUTE ON FUNCTION public._vendor_team_ids_for_caller() FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public._vendor_team_ids_for_caller() TO authenticated;

ALTER TABLE public.vendor_order ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_order FORCE  ROW LEVEL SECURITY;

-- Buyer reads their own orders.
CREATE POLICY vendor_order_select_buyer
    ON public.vendor_order
    FOR SELECT
    TO authenticated
    USING (buyer_person_id IN (SELECT id FROM public.person WHERE auth_user_id = auth.uid()));

-- Vendor team (member or company owner) reads its orders.
CREATE POLICY vendor_order_select_team
    ON public.vendor_order
    FOR SELECT
    TO authenticated
    USING (vendor_team_id IN (SELECT public._vendor_team_ids_for_caller()));

-- No INSERT/UPDATE/DELETE policy for any client role → default-deny. The only
-- writers are the SECURITY DEFINER transition RPCs (next migration).
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.vendor_order FROM anon, authenticated;
GRANT SELECT ON TABLE public.vendor_order TO authenticated;
