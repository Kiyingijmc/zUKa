-- Migration: gathering_tier
-- Session: S007 (payments-flutterwave)
-- Parent: S006 (scanner-checkin)
--
-- Capability: Per-tier pricing for a gathering. Server-side price source for
--             initiate_ticket_purchase — closes the caller-supplied-price
--             vulnerability flagged in S004/S005 (issue_ticket previously
--             trusted p_price_ugx from the caller).
-- Authority:  Vol 14 Ch2 (Ticket classes & tiers; up to 8 tiers per gathering,
--                         price points, per-tier capacity)
--             Vol 14 Ch10 Rule 2 (payment verified before ticket issued)
--             SOUL.md — price_ugx is BIGINT integer minor UGX units
--
-- Scope note (NEXT.md S007 explicit OUT-of-scope):
--   No create_tier RPC or admin UI this session. Organiser-facing tier creation
--   is S008 work (discovery-tiers-geo). Rows are inserted directly by an admin
--   (postgres/service_role) for now — no client role has INSERT/UPDATE/DELETE.
--
-- Forward-only. No rollback migration.

CREATE TABLE IF NOT EXISTS public.gathering_tier (
    id              UUID        NOT NULL DEFAULT gen_random_uuid(),

    gathering_id    UUID        NOT NULL REFERENCES public.gathering(id) ON DELETE RESTRICT,

    tier_name       TEXT        NOT NULL,

    -- BIGINT integer minor UGX units (SOUL.md + NPS Act 2020) — no DECIMAL/FLOAT.
    price_ugx       BIGINT      NOT NULL CHECK (price_ugx >= 0),

    -- NULL = unlimited capacity for this tier.
    capacity        INT,

    -- Reserved at PAYMENT_PENDING creation (initiate_ticket_purchase), released
    -- on explicit payment failure (confirm_ticket_payment) or future pg_cron
    -- expiry sweep (S007 watch-out — not built this session). Confirmed at ISSUED,
    -- no further increment needed there.
    tickets_sold    INT         NOT NULL DEFAULT 0,

    is_active       BOOLEAN     NOT NULL DEFAULT true,

    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT gathering_tier_pkey PRIMARY KEY (id),
    CONSTRAINT gathering_tier_capacity_chk CHECK (capacity IS NULL OR capacity >= 0),
    CONSTRAINT gathering_tier_tickets_sold_chk CHECK (tickets_sold >= 0)
);

-- updated_at auto-update (reuses the shared trigger fn from S003 person.sql).
CREATE TRIGGER gathering_tier_set_updated_at
    BEFORE UPDATE ON public.gathering_tier
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Discovery / checkout hot path: active tiers for a gathering.
CREATE INDEX IF NOT EXISTS gathering_tier_gathering_active_idx
    ON public.gathering_tier (gathering_id)
    WHERE is_active = true;

-- ---------------------------------------------------------------------------
-- RLS — enabled; no client mutation policies (admin-only direct insert for MVP).
-- ---------------------------------------------------------------------------
ALTER TABLE public.gathering_tier ENABLE ROW LEVEL SECURITY;

-- anon: SELECT active tiers of discoverable gatherings only (checkout price display).
CREATE POLICY gathering_tier_select_active_discoverable
    ON public.gathering_tier
    FOR SELECT
    TO anon
    USING (
        is_active = true
        AND gathering_id IN (
            SELECT id FROM public.gathering WHERE is_discoverable = true
        )
    );

-- authenticated: organiser can SELECT their own gathering's tiers (incl. inactive,
-- for a future tier-management dashboard). Also covers active-discoverable via the
-- same broader-or-equal visibility a buyer needs at checkout.
CREATE POLICY gathering_tier_select_own_or_active
    ON public.gathering_tier
    FOR SELECT
    TO authenticated
    USING (
        is_active = true
        AND gathering_id IN (
            SELECT id FROM public.gathering WHERE is_discoverable = true
        )
        OR gathering_id IN (
            SELECT g.id FROM public.gathering g
             JOIN public.person p ON p.id = g.organiser_id
            WHERE p.auth_user_id = auth.uid()
        )
    );

-- No INSERT / UPDATE / DELETE policies for any client role — default-deny.
-- tickets_sold is mutated only by initiate_ticket_purchase / confirm_ticket_payment
-- (SECURITY DEFINER, bypass RLS as table owner).

GRANT SELECT ON TABLE public.gathering_tier TO anon, authenticated;

-- zuka-tester finding (S007): the anon RLS policy above subqueries
-- public.gathering (is_discoverable), but 20260630150000_harden_table_grants.sql
-- (S004-addendum) deliberately REVOKEd anon's full-row SELECT on gathering to
-- close a column leak (organiser_id/description/attributes were readable
-- through the old anon_select_discoverable policy) — discovery_feed() became
-- the sole anon read path for gathering data. That REVOKE also silently broke
-- this new subquery: anon gets "permission denied for table gathering" on any
-- gathering_tier read, not just a filtered-empty result.
--
-- Fix: a narrow COLUMN-level grant, not a table-level one — anon can read only
-- (id, is_discoverable), never organiser_id/title/description/attributes. This
-- restores just enough for the tier-visibility subquery without reopening the
-- S004 leak. The pre-existing "anon_select_discoverable" RLS policy on
-- gathering (still present, previously "harmless without the grant") now
-- applies again, but only to these two columns.
GRANT SELECT (id, is_discoverable) ON public.gathering TO anon;
