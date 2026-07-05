-- Migration: commission_debt_ledger
-- Session: S018 (vendor-commission-lock) — VENDOR SESSION C
-- Parent: 20260702120005_vendor_company_column_scoping.sql
--
-- Capability: The source-of-truth ledger for what a vendor_company owes ZUKA
--             (never vendor money, never buyer→vendor money — Zuka's own B2B
--             platform fee). Append-only (ADR-015): an 'accrual' records a
--             debt Zuka's own sale drove; a 'settlement' records that debt
--             being paid off. vendor_company.fee_cleared (S011, stored as
--             DEFAULT true, never derived until now) is the precomputed cache
--             this ledger feeds — see 20260705100001_fn_commission_debt_ledger.sql
--             for the derivation trigger and settle_commission_debt() RPC.
-- Authority:  DESIGN_Vendor_Marketplace.md §2 Q6 (precomputed-flag design,
--             "instant unlock, no appeal queue") + §4 (Commission and Money
--             Posture) + §7 step 4 (Session C's exact deliverables).
--             CONCEPT_In_Event_Vendor_Marketplace.md Ch 3G/Ch 9 (anti-drain:
--             "not extending more vendor credit until settled is fair, not
--             extractive"). Vol 14 Ch10 Rule 2/4. Vol 23 Ch6/Ch9 (PSP-only
--             money movement, anti-drain). ADR-015 (append-only). ADR-022
--             (circular-RLS SECURITY DEFINER helper pattern, S011).
--
-- Money posture (NPS Act 2020, SOUL.md red line 4): this table NEVER holds
-- vendor money. It records a debt owed TO Zuka (a B2B platform fee), not
-- buyer→vendor order money — Zuka does not sit in that flow at any point.
-- Confirmed against DESIGN_Vendor_Marketplace.md §4's NPS Act analysis.
--
-- Schema note (deliberate divergence from vendor_company's CanonicalEntity
-- shape): no attributes/version/updated_at. Ledger rows are never updated
-- after insert (enforced below) — those fields exist elsewhere in this
-- codebase to support in-place mutation, which does not apply here. This
-- table's shape mirrors domain_events (S002), not vendor_company (S011).
--
-- Forward-only. No rollback migration — corrections append per ADR-015.

-- ---------------------------------------------------------------------------
-- 1. commission_debt_ledger — append-only
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.commission_debt_ledger (
    id                   UUID        NOT NULL DEFAULT gen_random_uuid(),

    vendor_company_id    UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,

    entry_type           TEXT        NOT NULL,
    amount_ugx           BIGINT      NOT NULL,

    -- Nullable: an accrual cites the gathering whose sale drove the debt;
    -- a settlement pays off an accumulated balance, not one gathering.
    source_gathering_id  UUID        REFERENCES public.gathering(id) ON DELETE RESTRICT,

    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT commission_debt_ledger_pkey PRIMARY KEY (id),
    CONSTRAINT commission_debt_ledger_entry_type_chk
        CHECK (entry_type IN ('accrual', 'settlement')),
    CONSTRAINT commission_debt_ledger_amount_ugx_chk
        CHECK (amount_ugx > 0)
);

-- Read pattern: "this company's ledger" (owner-only RLS below) and the
-- derivation trigger's own per-company balance aggregate.
CREATE INDEX IF NOT EXISTS commission_debt_ledger_company_idx
    ON public.commission_debt_ledger (vendor_company_id);

-- ---------------------------------------------------------------------------
-- 2. Append-only enforcement (ADR-015) — identical mechanism to
--    domain_events_append_only() (S002, 20260630120001_event_store.sql).
--    UPDATE/DELETE/TRUNCATE all raise. Table-owner/superuser override is the
--    same accepted MVP residual as domain_events; governed by forward-only
--    migration discipline, not a stronger DB-level guarantee.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.commission_debt_ledger_append_only()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION
        'commission_debt_ledger is append-only (ADR-015). Updates, deletes, and truncates are forbidden. '
        'To correct an entry, append a compensating entry.';
END;
$$;

CREATE TRIGGER commission_debt_ledger_no_update
    BEFORE UPDATE ON public.commission_debt_ledger
    FOR EACH ROW EXECUTE FUNCTION public.commission_debt_ledger_append_only();

CREATE TRIGGER commission_debt_ledger_no_delete
    BEFORE DELETE ON public.commission_debt_ledger
    FOR EACH ROW EXECUTE FUNCTION public.commission_debt_ledger_append_only();

CREATE TRIGGER commission_debt_ledger_no_truncate
    BEFORE TRUNCATE ON public.commission_debt_ledger
    FOR EACH STATEMENT EXECUTE FUNCTION public.commission_debt_ledger_append_only();

-- ---------------------------------------------------------------------------
-- 3. RLS — owner-only read. Deliberately NARROWER than S011's
--    _vendor_company_ids_for_caller() (which unions in team members): a debt
--    ledger is more sensitive than a company profile, and this codebase has
--    no finance/trust-staff role distinct from "team member" yet (S013), so
--    the safe default is owner-only, not owner-or-crew. Founder-ruled
--    (plan-gate judgment call #2, S018).
--
--    New helper mirrors _vendor_company_ids_for_caller()'s exact identity
--    resolution (person via auth.uid()) minus the vendor_team_member UNION
--    branch. SECURITY DEFINER for the same reason as every helper in this
--    family (ADR-022): vendor_company's own base-table SELECT is revoked
--    from authenticated (20260702120005), so a plain RLS subquery against it
--    would see zero rows — the helper bypasses RLS as its owner to do the
--    lookup, then the caller-facing policy only ever sees the resulting id set.
--
--    No INSERT/UPDATE/DELETE policy for any client role: default-deny. The
--    only writers are the append-only triggers' own inserters —
--    settle_commission_debt() (SECURITY DEFINER, service_role-only — next
--    migration) and, in a future session, the accrual write Session B wires
--    into check_in_ticket() (also SECURITY DEFINER). Both bypass RLS as their
--    function owner; no client role ever gets an INSERT grant on this table.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._vendor_company_ids_owned_by_caller()
RETURNS SETOF UUID
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
    SELECT vc.id
      FROM public.vendor_company vc
     WHERE vc.owner_person_id IN (
         SELECT id FROM public.person WHERE auth_user_id = auth.uid()
     );
$$;

REVOKE EXECUTE ON FUNCTION public._vendor_company_ids_owned_by_caller() FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public._vendor_company_ids_owned_by_caller() TO authenticated;

ALTER TABLE public.commission_debt_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.commission_debt_ledger FORCE  ROW LEVEL SECURITY;

CREATE POLICY commission_debt_ledger_select_owner
    ON public.commission_debt_ledger
    FOR SELECT
    TO authenticated
    USING (vendor_company_id IN (SELECT public._vendor_company_ids_owned_by_caller()));

-- No INSERT/UPDATE/DELETE policy exists for any client role → default-deny,
-- on top of the append-only triggers blocking UPDATE/DELETE outright.

GRANT SELECT ON TABLE public.commission_debt_ledger TO authenticated;
