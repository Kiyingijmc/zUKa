-- Migration: vendor_company_column_scoping
-- Session: S011 (vendor-marketplace-foundation) — Session A follow-up
-- Parent: 20260702120002_rls_vendor_company_team.sql
--
-- Capability: Stop leaking owner_person_id and momo_number to every team
--             member of a vendor_company — restrict those two columns to
--             the company's owner only.
-- Authority:  zuka-security finding [MED] x2, this session — the original
--             RLS policy (vendor_company_select_owner_or_member) is
--             row-correct (only owner-or-member sees the row at all) but
--             grants the FULL row once visible, including owner_person_id
--             (a raw Person id — Identity Graph join key) and momo_number
--             (payout PII) to non-owner team members who have no
--             legitimate need for either. Both are owner/billing-scoped,
--             not crew-scoped.
--
-- Design-path note (this session tried and rejected a `security_invoker`
-- view first — verified live, PostgreSQL 17.6): a security_invoker view
-- correctly applies RLS as the querying role, but Postgres then also
-- requires that role to hold direct column-level privileges on every
-- column the view references, INCLUDING columns only reachable through a
-- masking CASE. Granting those columns to `authenticated` so the view could
-- read them would let any authenticated caller bypass the view entirely and
-- SELECT the raw table directly — column masking cannot be built on top of
-- column-level GRANTs, because Postgres privileges are static per role, not
-- conditional on row content. A security_invoker=false view was also
-- rejected: it would run RLS as the view owner (bypassing RLS for a
-- superuser owner), exposing every company's row to every caller — a worse
-- regression than the one being fixed.
--
-- The correct fix, and the one applied here, reuses this codebase's own
-- established pattern for "curated, role-aware read that raw GRANT+RLS
-- cannot express": a SECURITY DEFINER STABLE function, exactly like
-- discovery_feed() (20260630140004_fn_discovery_feed.sql) already does for
-- anon-safe curated columns. get_vendor_company() computes owner-vs-member
-- status once inside the function (which bypasses RLS as the function
-- owner, same mechanism every other SECURITY DEFINER RPC in this codebase
-- already relies on) and returns momo_number/owner_person_id only when the
-- caller is that company's owner — NULL otherwise.
--
-- Direct table SELECT is revoked from authenticated entirely: this function
-- is now the sole authenticated read path for vendor_company (the RLS
-- policy from 20260702120002 stays enabled as defense-in-depth in case a
-- future migration re-grants table access by accident, but with no GRANT
-- outstanding it is not the active enforcement mechanism for this table).
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. Stop direct authenticated access to the base table.
-- ---------------------------------------------------------------------------
REVOKE SELECT ON TABLE public.vendor_company FROM authenticated;

-- ---------------------------------------------------------------------------
-- 2. Curated read: full row for the owner, momo_number/owner_person_id
--    nulled for a non-owner team member. No rows at all if the caller is
--    neither (mirrors this codebase's RLS-filter posture: absence, not an
--    error, for "not visible to you").
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_vendor_company(
    p_company_id UUID
)
RETURNS TABLE (
    id              UUID,
    name            TEXT,
    logo_url        TEXT,
    momo_number     TEXT,
    owner_person_id UUID,
    fee_cleared     BOOLEAN,
    reputation      NUMERIC(3,2),
    attributes      JSONB,
    version         INT,
    created_at      TIMESTAMPTZ,
    updated_at      TIMESTAMPTZ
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
        vc.updated_at
      FROM public.vendor_company vc
     WHERE vc.id = p_company_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.get_vendor_company(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.get_vendor_company(UUID) TO authenticated;
