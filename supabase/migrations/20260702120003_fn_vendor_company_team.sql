-- Migration: fn_vendor_company_team
-- Session: S011 (vendor-marketplace-foundation) — SESSION A
-- Parent: 20260702120002_rls_vendor_company_team.sql
--
-- Capability: create_vendor_company(), create_vendor_team() — the sole write
--             path onto the two new Tier-1 entities (RLS default-denies
--             direct client INSERT).
-- Authority:  DESIGN_Vendor_Marketplace.md §5 (RPC list, Session A scope only)
--
-- Domain event decision (NEXT.md explicitly asks this to be stated, not
-- assumed): checked this codebase's actual precedent before deciding.
-- DESIGN_Vendor_Marketplace.md's own Ch7 event list only names
-- VendorCompanyLocked/Unlocked (Session C's fee_cleared mechanism, not this
-- session's job). But every existing entity-creating RPC in this codebase
-- (create_gathering -> GatheringCreated, issue_ticket -> TicketPurchased,
-- initiate_ticket_purchase -> PaymentIntentCreated) emits a domain event in
-- the same transaction — there is no actual precedent for a silent
-- RPC-driven Tier-1 creation. (venue has NO domain event, but also has NO
-- creation RPC at all — it's admin-only direct insert, per
-- 20260630160003_rls_venue.sql's own comment — so it is not a counter-example
-- of "RPC creates row, no event," it's simply not created via RPC.) Given
-- that precedent, this migration adds two new event types not in the design
-- doc's Ch7 list: VendorCompanyCreated and VendorTeamCreated. This is
-- consistent, not an invention out of nothing.
--
-- Auth/ownership decisions:
--   create_vendor_company: any authenticated Person may create a company
--   they own (owner_person_id derived from auth.uid(), no impersonation
--   surface — same pattern as issue_ticket's owner_id derivation).
--
--   create_vendor_team: restricted to the calling person being the target
--   company's owner_person_id. The design doc does not explicitly address
--   whether a team member (not just the owner) may create further teams;
--   absent that spec, the safest default is owner-only, matching this
--   codebase's existing ownership-guard pattern (publish_gathering/go_live
--   restrict to organiser_id, not any authorised party). A future session
--   can relax this if a real multi-team-manager use case surfaces.
--
--   Team-member add/remove RPC: NOT built this session (NEXT.md explicitly
--   flags this as an open decision to state, not assumed). Reasoning:
--   nothing in Session A's own scope consumes vendor_team_member yet — no
--   activation flow (Session B), no organiser setup (Session D) reads team
--   membership for an access decision this session makes. Building it now
--   would be speculative ahead of a concrete consumer. Deferred to whichever
--   later session first needs to add a second person to a team.
--
-- Posture: SECURITY DEFINER, SET search_path = public. auth.uid()-bound
--          (S005 pattern). REVOKE EXECUTE FROM PUBLIC, anon (S005/S006
--          privilege-trap lesson); GRANT to authenticated only.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. create_vendor_company
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_vendor_company(
    p_name          TEXT,
    p_logo_url      TEXT,
    p_momo_number   TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_company_id    UUID;
BEGIN
    -- Auth guard
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a vendor company'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_name IS NULL OR btrim(p_name) = '' THEN
        RAISE EXCEPTION 'Vendor company name is required'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.vendor_company (
        name,
        logo_url,
        momo_number,
        owner_person_id
    )
    VALUES (
        p_name,
        p_logo_url,
        p_momo_number,
        v_person_id
    )
    RETURNING id INTO v_company_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'VendorCompany', v_company_id, 'VendorCompanyCreated', 1,
        jsonb_build_object(
            'vendor_company_id', v_company_id,
            'name',              p_name,
            'owner_person_id',   v_person_id
        ),
        jsonb_build_object('source', 'rpc:create_vendor_company', 'version', 1),
        v_person_id
    );

    RETURN v_company_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.create_vendor_company(TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_vendor_company(TEXT, TEXT, TEXT) TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. create_vendor_team
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_vendor_team(
    p_vendor_company_id UUID,
    p_label             TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid        UUID;
    v_person_id         UUID;
    v_owner_person_id   UUID;
    v_team_id           UUID;
BEGIN
    -- Auth guard
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a vendor team'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_label IS NULL OR btrim(p_label) = '' THEN
        RAISE EXCEPTION 'Vendor team label is required'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Ownership guard: only the company's owner may create a team under it
    -- (see header note — owner-only is this session's stated call).
    SELECT owner_person_id INTO v_owner_person_id
      FROM public.vendor_company
     WHERE id = p_vendor_company_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor company % not found', p_vendor_company_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_owner_person_id <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the owner of vendor company %',
            v_person_id, p_vendor_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    INSERT INTO public.vendor_team (
        vendor_company_id,
        label
    )
    VALUES (
        p_vendor_company_id,
        p_label
    )
    RETURNING id INTO v_team_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'VendorTeam', v_team_id, 'VendorTeamCreated', 1,
        jsonb_build_object(
            'vendor_team_id',    v_team_id,
            'vendor_company_id', p_vendor_company_id,
            'label',             p_label
        ),
        jsonb_build_object('source', 'rpc:create_vendor_team', 'version', 1),
        v_person_id
    );

    RETURN v_team_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.create_vendor_team(UUID, TEXT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_vendor_team(UUID, TEXT) TO authenticated;
