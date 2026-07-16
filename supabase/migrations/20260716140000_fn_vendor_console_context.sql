-- Migration: fn_vendor_console_context
-- Session: F010 (vendor-console-context-resolver-rf009-carries)
-- Parent: none (orchestrated). Domain: schema_change (new privileged read surface).
--
-- WHY (F009 seam → real resolver):
--   The Flutter vendor console (F009) needs "my vendor team + terms template +
--   presence + current status FOR this gathering" to make register + live-status
--   toggle real. F009 shipped a STUB provider (vendorConsoleContextProvider) that
--   always yields null — so EVERY console consumer degrades to the "couldn't load
--   your vendor details" / "set up your team" states, for everyone, making the
--   feature unusable end-to-end. The only vendor-presence reader that exists,
--   vendor_feed, is the ATTENDEE-facing, attendance-gated discovery path — NOT a
--   vendor-self lookup. This is that missing resolver. Read-only: no writes, no
--   funds move, NO domain event emitted.
--
-- WHAT: vendor_console_context(p_gathering_id) — a SECURITY DEFINER, vendor-
--   membership-guarded read that resolves, for the CALLER, at most ONE row:
--     * vendor_team_id     — the caller's ACTING team for this gathering
--     * terms_template_id  — the organiser's active terms template (what register
--                            binds to); NULL if the organiser has not published
--                            terms yet — the toggle path never depends on it
--     * vendor_presence_id — the acting team's live presence row, if it has
--                            checked in at the gate (else NULL)
--     * current_status     — that presence's lifecycle status (LIVE/PAUSED/
--                            SOLD_OUT/CLOSED), else NULL
--
-- OWN-TEAM-ONLY (the access-control boundary — no cross-vendor leakage):
--   Every team candidate is filtered through `vendor_company_id IN
--   (_vendor_company_ids_for_caller())` — the SAME owner-or-team-member helper
--   register_vendor_credential and list_open_vendor_tiers use (ADR-022). A caller
--   can therefore NEVER resolve another vendor company's team, presence, or status.
--   The pgTAP suite (s034) proves this with two companies sharing one gathering:
--   caller A gets A's context, never B's; a non-member gets zero rows.
--
-- ACTING-TEAM RESOLUTION (deterministic, single row): a person may belong to more
--   than one team; we pick ONE, in priority order, so the console is stable across
--   refetches:
--     1. a team already bearing a PRESENCE for this gathering (the toggle path —
--        what an already-live vendor opens the console to change)         >
--     2. a team already bearing a vendor CREDENTIAL (registered, not yet checked in)
--     3. a team whose company has ACCEPTED terms for this gathering (engaged)
--     4. the earliest-created team (stable tiebreak)
--   All ties finally broken by vt.id so the choice is reproducible.
--
-- MEMBERSHIP GUARD — MIRRORS list_open_vendor_tiers / register_vendor_credential:
--   resolve the caller via auth.uid() (trap #2: NOT current_user, which under
--   SECURITY DEFINER is the function owner). A caller in NO vendor company (or a
--   member whose company has no team yet, or with no acting team for this
--   gathering) gets ZERO ROWS — the console then renders the honest "set up your
--   team" state, NOT an error. anon is blocked at the ACL layer.
--
-- GRANTS (trap #1 — Postgres grants EXECUTE to PUBLIC by default on a new fn):
--   REVOKE FROM PUBLIC, anon; GRANT TO authenticated. Effective ACL verified in the
--   suite via has_function_privilege (anon=f, authenticated=t) — never inferred from
--   the REVOKE text.
--
-- READ-SURFACE NOTE (shared-table sweep): this RPC reads vendor_team,
--   vendor_presence, vendor_terms_template, vendor_terms_acceptance, ticket, and
--   gathering — all as EXISTING row classes, no new row class introduced. It widens
--   NO table grant and NO RLS policy; it runs SECURITY DEFINER and self-scopes every
--   team candidate to the caller's own companies. Non-members get zero rows; anon
--   cannot EXECUTE. No attendee surface changes.
--
-- Result set is at most ONE row (a single acting context) — naturally bounded, so no
--   LIMIT/cap needs echoing to the RPC contract beyond documenting the shape.
--
-- Authority: DESIGN_Vendor_Marketplace.md §1 (team = event-scoped credential holder),
--   Ch 3G (independent activation, shared accountability). Vol 14 Ch1/Ch3 (credential
--   + presence lifecycle). ADR-015 (read-only — no event, no state change). ADR-022
--   (_vendor_company_ids_for_caller helper). Traps handled: #1 (REVOKE FROM PUBLIC),
--   #2 (auth.uid() not current_user), RETURNS TABLE ambiguous-column (every ref is
--   alias-qualified / local-variable sourced).
-- Forward-only. No rollback migration. No new dependency; within the locked stack.

CREATE OR REPLACE FUNCTION public.vendor_console_context(p_gathering_id UUID)
RETURNS TABLE (
    vendor_team_id     UUID,
    terms_template_id  UUID,
    vendor_presence_id UUID,
    current_status     TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
    v_caller_uid  UUID;
    v_team_id     UUID;
    v_organiser   UUID;
    v_terms_id    UUID;
    v_presence_id UUID;
    v_status      TEXT;
BEGIN
    -- Auth guard (trap #2: bind identity to the CALLER via auth.uid()).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to resolve the vendor console context'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Membership guard: only a vendor-company member resolves a context. A non-vendor
    -- authenticated caller gets zero rows (clean "set up your team" state), not an error.
    IF NOT EXISTS (SELECT 1 FROM public._vendor_company_ids_for_caller()) THEN
        RETURN;   -- zero rows
    END IF;

    -- Resolve the caller's ACTING team for this gathering — scoped to companies the
    -- caller belongs to (OWN-TEAM-ONLY: cross-vendor leakage is impossible here).
    -- Deterministic priority: presence-bearing > credential-bearing > terms-accepted
    -- > earliest team; final tiebreak on vt.id so the choice is reproducible.
    SELECT vt.id
      INTO v_team_id
      FROM public.vendor_team vt
     WHERE vt.vendor_company_id IN (SELECT public._vendor_company_ids_for_caller())
     ORDER BY
        (EXISTS (SELECT 1 FROM public.vendor_presence vp
                  WHERE vp.vendor_team_id = vt.id
                    AND vp.gathering_id = p_gathering_id)) DESC,
        (EXISTS (SELECT 1 FROM public.ticket tk
                  WHERE tk.vendor_team_id = vt.id
                    AND tk.gathering_id = p_gathering_id
                    AND tk.ticket_type = 'vendor')) DESC,
        (EXISTS (SELECT 1 FROM public.vendor_terms_acceptance vta
                  WHERE vta.vendor_company_id = vt.vendor_company_id
                    AND vta.gathering_id = p_gathering_id)) DESC,
        vt.created_at ASC,
        vt.id ASC
     LIMIT 1;

    IF v_team_id IS NULL THEN
        RETURN;   -- member of a company with no team yet → no actable context
    END IF;

    -- The organiser's ACTIVE terms template for this gathering (what register binds
    -- to). May be NULL if the organiser has not published terms yet — the console can
    -- still show the live-status toggle; only register needs a terms template.
    SELECT g.organiser_id INTO v_organiser
      FROM public.gathering g
     WHERE g.id = p_gathering_id;

    SELECT vtt.id
      INTO v_terms_id
      FROM public.vendor_terms_template vtt
     WHERE vtt.organiser_person_id = v_organiser
       AND vtt.active = true
     ORDER BY vtt.version DESC
     LIMIT 1;

    -- The acting team's live presence for this gathering, if it has checked in at the
    -- gate. Most recent by created_at (belt-and-braces; one credential → one presence
    -- via the vendor_presence_credential_unique constraint).
    SELECT vp.id, vp.status
      INTO v_presence_id, v_status
      FROM public.vendor_presence vp
     WHERE vp.vendor_team_id = v_team_id
       AND vp.gathering_id = p_gathering_id
     ORDER BY vp.created_at DESC, vp.id DESC
     LIMIT 1;

    RETURN QUERY SELECT v_team_id, v_terms_id, v_presence_id, v_status;
END;
$$;

-- Trap #1: Postgres grants EXECUTE to PUBLIC by default on a freshly created
-- function. REVOKE it (naming PUBLIC), then grant only the authenticated client
-- role. anon must NOT be able to resolve any vendor's console context.
REVOKE EXECUTE ON FUNCTION public.vendor_console_context(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.vendor_console_context(UUID) TO authenticated;
