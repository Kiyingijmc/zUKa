-- Migration: vendor_organiser_setup
-- Session: S020 (vendor-organiser-setup) — VENDOR SESSION D (Route A only)
-- Parent: 20260705110001_fn_check_in_ticket_vendor_branch.sql
--
-- Capability: the organiser's vendor plan as data — the platform category
--   checklist, its category × trackability-tier pricing reference, and the
--   reusable-terms / per-event-acceptance pair — plus the one crosswalk that
--   lets a gathering_tier be designated a *vendor* tier so the existing
--   payment rail can price a vendor credential. The RPCs that write onto these
--   tables (save_vendor_terms_template, accept_vendor_terms,
--   register_vendor_credential) land in the next migration.
--
-- Authority: DESIGN_Vendor_Marketplace.md §5 (minimum viable schema) / §7
--   SESSION D. CONCEPT_In_Event_Vendor_Marketplace.md Ch 3F (organiser setup,
--   reusable T&Cs), Ch 3H (trackability spectrum + per-category pricing), Ch 7
--   (entity registry). Vol 14 Ch1/Ch11. ADR-015 (append-only — the immutable
--   consent record is the VendorTermsAccepted DomainEvent, not these tables).
--
-- ── Plan-gate rulings baked into this schema (founder-confirmed 2026-07-06) ──
-- item 1 (accrual-vs-prepay): RESOLVED — Route A's credential fee is PREPAID
--   through the existing initiate_ticket_purchase() rail (Ch 7: "Zuka's
--   PaymentIntent IS used for the vendor ticket / listing fee"). What accrues
--   into commission_debt_ledger (S018) is the *VendorPlatformFee* — the
--   tiered success-based ORDER fee (Ch 7:698-700), which needs VendorOrder
--   (Phase 2, not built). So NOTHING in this session writes a ledger accrual;
--   register_vendor_credential() only READS vendor_company.fee_cleared to
--   enforce Ch 3G's "cannot ACQUIRE NEW vendor credentials while locked".
--   Read the lock, never write it.
-- item 2 (blocked-vendor reactivation): DEFERRED to Session F — re-logged in
--   _INDEX backlog with sharpened framing. The blocked-at-scan path (S019) is
--   only reachable once a Phase-2 order-fee accrual sets fee_cleared=false;
--   building the reactivation half in D would build against a dormant trigger.
-- item 3 (R018-F1 PSP-amount assert): NOT triggered here — D wires no
--   settlement webhook; the credential fee rides confirm_ticket_payment()
--   (marks a ticket ISSUED; settles no debt). R018-F1 stays owed to whoever
--   first wires the Phase-2 order-fee settlement webhook.
--
-- Terms mutability (NEXT.md §2 item 3 asks this be decided + stated):
--   vendor_terms_acceptance is APPEND-FRIENDLY, not full ADR-015 append-only.
--   The ADR-015-protected record of consent is the VendorTermsAccepted
--   DomainEvent in domain_events; this table is the queryable read-model
--   projection. It is INSERT-only by grant (explicit REVOKE UPDATE, DELETE —
--   founder ruling item 3b, not convention alone) so a past acceptance can
--   never be silently rewritten, matching "updating the template never
--   silently changes what a past vendor agreed to" (Ch 3F).
--
-- Reference-data posture: vendor_category and vendor_credential_fee are
--   PLATFORM-managed reference data (Ch 3F "added by the platform, not
--   invented per event"; Ch 3H "the PLATFORM sets a FIXED per-category
--   surcharge, the organiser does not adjust it"). No client write path:
--   default-deny + explicit REVOKE; readable by authenticated. This migration
--   does not seed numbers (Design §6.3 — exact rates decided separately with
--   zuka-growth; the schema stores them as data so no schema change is needed
--   later). The service_role write path for vendor_credential_fee now exists:
--   set_vendor_credential_fee() (S056, 20260718110000_fn_set_vendor_credential_fee)
--   authors/versions active fee rows insert-only; seeding real production rates
--   is the separate launch-checklist step. vendor_category is still authored
--   directly by service_role (BYPASSRLS) — no RPC yet, none in scope here.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. vendor_category — the platform-provided checklist (Ch 3F/3H).
--    Each category carries a platform-assigned trackability level; the
--    organiser picks from this list (not free-text) so every category carries
--    its trackability + fee semantics.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_category (
    id                  UUID        NOT NULL DEFAULT gen_random_uuid(),

    name                TEXT        NOT NULL,
    trackability_level  TEXT        NOT NULL,
    active              BOOLEAN     NOT NULL DEFAULT true,
    sort_order          INT         NOT NULL DEFAULT 0,

    attributes          JSONB       NOT NULL DEFAULT '{}',
    version             INT         NOT NULL DEFAULT 1,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_category_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_category_name_unique UNIQUE (name),
    CONSTRAINT vendor_category_trackability_chk
        CHECK (trackability_level IN ('fully','partial_self_report','untrackable'))
);

CREATE TRIGGER vendor_category_set_updated_at
    BEFORE UPDATE ON public.vendor_category
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE INDEX IF NOT EXISTS vendor_category_active_idx
    ON public.vendor_category (sort_order) WHERE active = true;

-- ---------------------------------------------------------------------------
-- 2. vendor_credential_fee — category × trackability-tier pricing reference
--    (Ch 3H; shape proposed in Design §5, verified against Ch 3H's spectrum:
--    fully / partial_self_report / untrackable each price differently). This
--    is the PLATFORM baseline the organiser prices a vendor tier against; the
--    authoritative charged price at issue time is the gathering_tier.price_ugx
--    (read by initiate_ticket_purchase), so register_vendor_credential() does
--    not need to dereference this table at issue — it exists as the pricing
--    reference and the future validation source. amount_ugx = integer minor
--    units UGX (locked-money invariant), numbers supplied later (Design §6.3).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_credential_fee (
    id                  UUID        NOT NULL DEFAULT gen_random_uuid(),

    vendor_category_id  UUID        NOT NULL REFERENCES public.vendor_category(id) ON DELETE RESTRICT,
    trackability_tier   TEXT        NOT NULL,
    amount_ugx          BIGINT      NOT NULL,

    active              BOOLEAN     NOT NULL DEFAULT true,
    effective_from      TIMESTAMPTZ NOT NULL DEFAULT now(),

    attributes          JSONB       NOT NULL DEFAULT '{}',
    version             INT         NOT NULL DEFAULT 1,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_credential_fee_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_credential_fee_tier_chk
        CHECK (trackability_tier IN ('fully','partial_self_report','untrackable')),
    CONSTRAINT vendor_credential_fee_amount_chk CHECK (amount_ugx >= 0)
);

CREATE TRIGGER vendor_credential_fee_set_updated_at
    BEFORE UPDATE ON public.vendor_credential_fee
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- One active fee per (category, tier): a partial unique index (does not
-- constrain superseded/inactive historical rows).
CREATE UNIQUE INDEX IF NOT EXISTS vendor_credential_fee_active_unique
    ON public.vendor_credential_fee (vendor_category_id, trackability_tier)
    WHERE active = true;

-- ---------------------------------------------------------------------------
-- 3. vendor_terms_template — reusable organiser T&Cs (Ch 3F). Versioned:
--    "updating the template never silently changes what a past vendor agreed
--    to" is honoured by never UPDATEing a template's body — a new version is a
--    new row (REVOKE UPDATE/DELETE below), and an acceptance pins (id,version).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_terms_template (
    id                  UUID        NOT NULL DEFAULT gen_random_uuid(),

    organiser_person_id UUID        NOT NULL REFERENCES public.person(id) ON DELETE RESTRICT,
    version             INT         NOT NULL DEFAULT 1,
    body                TEXT        NOT NULL,
    active              BOOLEAN     NOT NULL DEFAULT true,

    attributes          JSONB       NOT NULL DEFAULT '{}',
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_terms_template_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_terms_template_version_chk CHECK (version >= 1),
    CONSTRAINT vendor_terms_template_body_chk CHECK (btrim(body) <> ''),
    -- Per-organiser version labels are authoritative: two concurrent saves by
    -- the same organiser cannot both mint version N (zuka-backend C3 — closes
    -- the max(version)+1 race; the loser retries). Consent integrity never
    -- depended on this — an acceptance pins (template_id, version) and
    -- template_id is the PK — but the label is now unambiguous.
    CONSTRAINT vendor_terms_template_organiser_version_unique
        UNIQUE (organiser_person_id, version)
);

CREATE INDEX IF NOT EXISTS vendor_terms_template_organiser_idx
    ON public.vendor_terms_template (organiser_person_id);

-- ---------------------------------------------------------------------------
-- 4. vendor_terms_acceptance — the per-event, timestamped acceptance record
--    (Ch 3F, Temporal Truth Vol 05). Append-friendly read-model projection
--    (see header) — the immutable consent record is the VendorTermsAccepted
--    DomainEvent. Pins (template_id, terms_version) so what was agreed is
--    unambiguous even after the organiser publishes a new template version.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_terms_acceptance (
    id                    UUID        NOT NULL DEFAULT gen_random_uuid(),

    vendor_company_id     UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,
    gathering_id          UUID        NOT NULL REFERENCES public.gathering(id) ON DELETE RESTRICT,
    terms_template_id     UUID        NOT NULL REFERENCES public.vendor_terms_template(id) ON DELETE RESTRICT,
    terms_version         INT         NOT NULL,
    accepted_by_person_id UUID        NOT NULL REFERENCES public.person(id) ON DELETE RESTRICT,
    accepted_at           TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_terms_acceptance_pkey PRIMARY KEY (id)
);

CREATE INDEX IF NOT EXISTS vendor_terms_acceptance_lookup_idx
    ON public.vendor_terms_acceptance (vendor_company_id, gathering_id, terms_template_id, terms_version);

-- ---------------------------------------------------------------------------
-- 5. gathering_tier.vendor_category_id — the crosswalk (_INDEX.md:90, the
--    "ticket_type crosswalk column on gathering_tier … belongs to vendor
--    Session D" item). NON-NULL designates a gathering_tier a *vendor* tier
--    for that category. This is BOTH the price source (register wraps
--    initiate_ticket_purchase, which reads gathering_tier.price_ugx) AND the
--    organiser gate: no vendor tier means no vendor credential can be issued,
--    so a vendor cannot self-issue for an event the organiser never opened to
--    that category. NULL for every attendee tier — the 99% path is unaffected.
--    (The production path that populates it — extend create_tier / a
--    create_vendor_tier RPC — is out of this session's stated scope and logged
--    as a small follow-on; this migration adds the column and register reads
--    it, exactly as S019 added ticket.vendor_team_id ahead of D populating it.)
-- ---------------------------------------------------------------------------
ALTER TABLE public.gathering_tier
    ADD COLUMN vendor_category_id UUID REFERENCES public.vendor_category(id) ON DELETE RESTRICT;

CREATE INDEX IF NOT EXISTS gathering_tier_vendor_category_idx
    ON public.gathering_tier (vendor_category_id) WHERE vendor_category_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 6. RLS + grants.
--    vendor_category / vendor_credential_fee : platform reference data —
--      readable by authenticated (the active checklist/pricing), no client
--      write path (default-deny; seeded by service_role which BYPASSes RLS).
--    vendor_terms_template : readable by authenticated when active, or by its
--      authoring organiser; written only by save_vendor_terms_template()
--      (SECURITY DEFINER, next migration).
--    vendor_terms_acceptance : readable by the owning company (owner-or-team,
--      ADR-022 helper); written only by accept_vendor_terms() (SECURITY
--      DEFINER, next migration); INSERT-only by grant.
--    Every table gets the explicit REVOKE that S019 established as the
--    codebase convention (closes the Supabase broad auto-grant / TRUNCATE
--    trap on WRITES; project memory: the auto-grant trap). NOTE (zuka-tester
--    hygiene obs.): anon retains the Supabase default SELECT grant on these
--    four tables — reads are blocked by RLS (no anon SELECT policy → default
--    deny → 0 rows, proven by s017 [12a]), which is the same posture as every
--    RLS-gated table here. An explicit REVOKE SELECT FROM anon (so RLS isn't
--    the sole backstop) is a cheap defense-in-depth follow-on, logged in
--    _INDEX rather than added here — it would turn [12a]'s "anon sees 0 rows"
--    into a permission error, so it lands with its own test.
-- ---------------------------------------------------------------------------

-- vendor_category ------------------------------------------------------------
ALTER TABLE public.vendor_category ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_category FORCE  ROW LEVEL SECURITY;

CREATE POLICY vendor_category_select_active
    ON public.vendor_category
    FOR SELECT
    TO authenticated
    USING (active = true);

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.vendor_category FROM anon, authenticated;
GRANT SELECT ON TABLE public.vendor_category TO authenticated;

-- vendor_credential_fee ------------------------------------------------------
ALTER TABLE public.vendor_credential_fee ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_credential_fee FORCE  ROW LEVEL SECURITY;

CREATE POLICY vendor_credential_fee_select_active
    ON public.vendor_credential_fee
    FOR SELECT
    TO authenticated
    USING (active = true);

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.vendor_credential_fee FROM anon, authenticated;
GRANT SELECT ON TABLE public.vendor_credential_fee TO authenticated;

-- vendor_terms_template ------------------------------------------------------
ALTER TABLE public.vendor_terms_template ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_terms_template FORCE  ROW LEVEL SECURITY;

-- A vendor about to accept must read the active template; the authoring
-- organiser reads their own (incl. inactive/superseded).
CREATE POLICY vendor_terms_template_select_active_or_own
    ON public.vendor_terms_template
    FOR SELECT
    TO authenticated
    USING (
        active = true
        OR organiser_person_id IN (
            SELECT p.id FROM public.person p WHERE p.auth_user_id = auth.uid()
        )
    );

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.vendor_terms_template FROM anon, authenticated;
GRANT SELECT ON TABLE public.vendor_terms_template TO authenticated;

-- vendor_terms_acceptance ----------------------------------------------------
ALTER TABLE public.vendor_terms_acceptance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_terms_acceptance FORCE  ROW LEVEL SECURITY;

CREATE POLICY vendor_terms_acceptance_select_own_company
    ON public.vendor_terms_acceptance
    FOR SELECT
    TO authenticated
    USING (
        vendor_company_id IN (SELECT public._vendor_company_ids_for_caller())
    );

-- INSERT-only by grant (append-friendly projection): explicit REVOKE UPDATE,
-- DELETE — founder ruling item 3b, not convention alone. (INSERT/TRUNCATE also
-- revoked; the only writer is accept_vendor_terms(), SECURITY DEFINER.)
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.vendor_terms_acceptance FROM anon, authenticated;
GRANT SELECT ON TABLE public.vendor_terms_acceptance TO authenticated;
