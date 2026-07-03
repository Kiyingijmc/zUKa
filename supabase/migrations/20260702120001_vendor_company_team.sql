-- Migration: vendor_company_team
-- Session: S011 (vendor-marketplace-foundation) — SESSION A
-- Parent: 20260702120000_gathering_ends_at_not_null.sql (this session's prerequisite)
--
-- Capability: New Tier-1 entity foundation for the vendor marketplace —
--             vendor_company (durable business entity), vendor_team (a unit
--             of the company that works a specific event), vendor_team_member
--             (join table). No dependency on anything vendor-specific in the
--             ticket/scan path yet (that's Session B).
-- Authority:  DESIGN_Vendor_Marketplace.md §1 (Entity Design), §5 (minimum
--             viable schema), §7 Session A
--             CONCEPT_In_Event_Vendor_Marketplace.md Ch 3G (two-level
--             hierarchy: company owns billing/debt/reputation; team is the
--             event-scoped credential holder)
--             Vol 04 Ch2 (Organisation — Tier 1 Operational entity; VendorCompany
--             specializes from this precedent, though no Organisation table
--             exists yet to inherit from — VendorCompany is genuinely new,
--             per DESIGN_Vendor_Marketplace.md §0 finding 4)
--             Vol 08 (Identity OS — a company must outlive a change to the
--             Person who registered it; owner_person_id is a reference, not
--             an identity merge)
--
-- Design notes:
--
--   fee_cleared DEFAULT true: per DESIGN_Vendor_Marketplace.md §2 Q6 — a
--   brand-new company owes nothing yet, so "cleared" is the correct starting
--   state, not a loophole (there is no debt to clear). It is flipped false by
--   a future session's commission_debt_ledger accrual trigger (Session C) —
--   this session only stores the column; it does not derive it (NEXT.md
--   explicit scope boundary).
--
--   reputation NUMERIC(3,2): a 0.00-5.00 rating scale placeholder, per
--   CONCEPT doc Ch 3D ("accumulated reputation... travels across events").
--   Nullable, no default — inert until a later session's rating logic
--   populates it. The CHECK constraint below is a safe bound regardless of
--   when that logic lands; it does not presuppose the calculation itself.
--
--   vendor_team_member has no version/updated_at: it is a pure membership
--   join table (add/remove, not edit-in-place), matching this codebase's
--   existing join-table-free precedent for FK relationships — added_at is
--   sufficient provenance.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. vendor_company — the durable business entity
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_company (
    id              UUID        NOT NULL DEFAULT gen_random_uuid(),

    name            TEXT        NOT NULL,
    logo_url        TEXT,
    momo_number     TEXT,

    owner_person_id UUID        NOT NULL REFERENCES public.person(id) ON DELETE RESTRICT,

    -- Derived cache — see design notes above. Session C wires the real
    -- derivation trigger; this session only stores the column.
    fee_cleared     BOOLEAN     NOT NULL DEFAULT true,

    -- Accumulated rating, 0.00-5.00. Inert until a later session's rating
    -- logic populates it (CONCEPT doc Ch 3D / Ch 5d).
    reputation      NUMERIC(3,2),

    -- CanonicalEntity metadata (Vol 04 Ch4)
    attributes      JSONB       NOT NULL DEFAULT '{}',
    version         INT         NOT NULL DEFAULT 1,

    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_company_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_company_reputation_chk
        CHECK (reputation IS NULL OR (reputation >= 0 AND reputation <= 5))
);

CREATE TRIGGER vendor_company_set_updated_at
    BEFORE UPDATE ON public.vendor_company
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Owner lookup: "my companies" queries (vendor console, future session).
CREATE INDEX IF NOT EXISTS vendor_company_owner_idx
    ON public.vendor_company (owner_person_id);

-- ---------------------------------------------------------------------------
-- 2. vendor_team — a labelled unit of a company, working a specific event
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_team (
    id                  UUID        NOT NULL DEFAULT gen_random_uuid(),

    vendor_company_id   UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,

    label               TEXT        NOT NULL,

    attributes          JSONB       NOT NULL DEFAULT '{}',
    version             INT         NOT NULL DEFAULT 1,

    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_team_pkey PRIMARY KEY (id)
);

CREATE TRIGGER vendor_team_set_updated_at
    BEFORE UPDATE ON public.vendor_team
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE INDEX IF NOT EXISTS vendor_team_company_idx
    ON public.vendor_team (vendor_company_id);

-- ---------------------------------------------------------------------------
-- 3. vendor_team_member — join table (a Person working a specific team)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_team_member (
    vendor_team_id  UUID        NOT NULL REFERENCES public.vendor_team(id) ON DELETE RESTRICT,
    person_id       UUID        NOT NULL REFERENCES public.person(id) ON DELETE RESTRICT,

    added_at        TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_team_member_pkey PRIMARY KEY (vendor_team_id, person_id)
);

-- Reverse lookup: "which teams is this person on" (vendor console, future session).
CREATE INDEX IF NOT EXISTS vendor_team_member_person_idx
    ON public.vendor_team_member (person_id);
