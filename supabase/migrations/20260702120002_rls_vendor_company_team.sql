-- Migration: rls_vendor_company_team
-- Session: S011 (vendor-marketplace-foundation) — SESSION A
-- Parent: 20260702120001_vendor_company_team.sql
--
-- Capability: Row-level security on vendor_company, vendor_team,
--             vendor_team_member — owner and team-member read access;
--             no client-role writes (writes go through SECURITY DEFINER RPCs).
-- Authority:  NEXT.md S011 §2 item 2 (explicit instruction: decide and state
--             who can read/write a vendor_company and its teams, justified
--             against Vol 08 and this codebase's RLS conventions)
--
-- Access model decision (stated, not silently picked):
--
--   There is no public vendor directory at MVP. Unlike venue (public listing,
--   no PII, SOUL.md MVP Proof 2 zero-login discovery), vendor_company/team
--   data is a business's own operational record — name/logo/momo_number/
--   reputation are not attendee-facing here. The actual attendee-facing
--   vendor discovery surface is vendor_feed() (design doc §3, Session F),
--   which is its own gated RPC (authenticated + proven-attendance check) —
--   NOT a relaxation of these tables' RLS. That precedent (discovery_feed()
--   vs. raw gathering table access, S004-addendum) is followed here
--   deliberately: no anon or broad-authenticated SELECT on these tables now;
--   a future session may add a narrower SECURITY DEFINER read path for
--   vendor_feed() without touching this policy.
--
--   Readers, this session: the company's owner (owner_person_id), and any
--   person who is a member of one of the company's teams (vendor_team_member)
--   — matches CONCEPT doc Ch 3G's "independent activation, shared
--   accountability": a team member needs to see their own team and company
--   context (e.g. a future vendor console), but not other companies'.
--
--   Writers, this session: none via direct grant. create_vendor_company()
--   and create_vendor_team() (SECURITY DEFINER, next migration) are the sole
--   write path — same two-layer discipline as every other mutating table in
--   this codebase (RLS default-deny + narrow RPC). No UPDATE/DELETE RPC
--   exists yet for any of these three tables — out of this session's scope.
--
--   vendor_team_member has no rows yet from this session (no add/remove RPC
--   — NEXT.md explicitly leaves this as an open decision; deferred, see
--   fn_vendor_company_team.sql's header for the reasoning). Its SELECT
--   policy is still added now so a future session's RPC does not need a
--   follow-up RLS migration to become visible to its members.
--
-- Infinite-recursion fix: see ADR-022 (docs/architecture/ADR-022.md) for the
-- general pattern; this migration is its reference example. Found by this
-- session's own verification suite, s011_vendor_marketplace_foundation.sql
-- assertion [5]: the natural policy
-- shape — vendor_company's policy subquerying vendor_team/vendor_team_member,
-- vendor_team's policy subquerying vendor_company, vendor_team_member's
-- policy subquerying both — is mutually circular. Evaluating any one table's
-- RLS policy re-triggers another table's RLS policy, which re-triggers the
-- first, and Postgres raises "infinite recursion detected in policy for
-- relation". Fixed with the standard pattern: a single SECURITY DEFINER
-- helper function that computes "which vendor_company ids can auth.uid()
-- see" by reading the three tables AS THE FUNCTION OWNER (bypasses RLS
-- entirely, same bypass mechanism this codebase's SECURITY DEFINER RPCs
-- already rely on for table writes) — so the cross-table lookups inside the
-- helper never re-enter any policy. All three tables' policies then filter
-- through this one non-recursive helper instead of querying each other
-- directly.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 0. Helper: vendor_company ids visible to the calling auth.uid() (owner or
--    team member). SECURITY DEFINER so its internal reads bypass RLS on all
--    three tables — breaks the cross-table recursion described above.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._vendor_company_ids_for_caller()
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
     )
    UNION
    SELECT vt.vendor_company_id
      FROM public.vendor_team vt
      JOIN public.vendor_team_member vtm ON vtm.vendor_team_id = vt.id
      JOIN public.person p ON p.id = vtm.person_id
     WHERE p.auth_user_id = auth.uid();
$$;

REVOKE EXECUTE ON FUNCTION public._vendor_company_ids_for_caller() FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public._vendor_company_ids_for_caller() TO authenticated;

-- ---------------------------------------------------------------------------
-- 1. vendor_company
-- ---------------------------------------------------------------------------
ALTER TABLE public.vendor_company ENABLE ROW LEVEL SECURITY;

CREATE POLICY vendor_company_select_owner_or_member
    ON public.vendor_company
    FOR SELECT
    TO authenticated
    USING (id IN (SELECT public._vendor_company_ids_for_caller()));

-- No INSERT/UPDATE/DELETE policies for client roles → default-deny.
-- No anon policy at all → default-deny (no public vendor directory at MVP).

GRANT SELECT ON TABLE public.vendor_company TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. vendor_team
-- ---------------------------------------------------------------------------
ALTER TABLE public.vendor_team ENABLE ROW LEVEL SECURITY;

CREATE POLICY vendor_team_select_owner_or_member
    ON public.vendor_team
    FOR SELECT
    TO authenticated
    USING (vendor_company_id IN (SELECT public._vendor_company_ids_for_caller()));

GRANT SELECT ON TABLE public.vendor_team TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. vendor_team_member
-- ---------------------------------------------------------------------------
ALTER TABLE public.vendor_team_member ENABLE ROW LEVEL SECURITY;

CREATE POLICY vendor_team_member_select_owner_or_self
    ON public.vendor_team_member
    FOR SELECT
    TO authenticated
    USING (
        person_id IN (
            SELECT id FROM public.person WHERE auth_user_id = auth.uid()
        )
        OR vendor_team_id IN (
            SELECT vt.id FROM public.vendor_team vt
             WHERE vt.vendor_company_id IN (SELECT public._vendor_company_ids_for_caller())
        )
    );

GRANT SELECT ON TABLE public.vendor_team_member TO authenticated;
