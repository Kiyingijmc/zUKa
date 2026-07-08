-- Migration: fn_register_vendor_credential_category
-- Session: S023 (vendor-feed-and-console) — VENDOR SESSION F (Route A, Phase 1)
-- Parent: 20260708110000_vendor_feed_console_schema.sql
--
-- Item 3a wiring (founder-confirmed 2026-07-08): stamp ticket.vendor_category_id
-- at issuance so vendor_feed() can show a vendor's per-event category via an
-- authoritative row-level path (presence.credential_id → ticket.vendor_category_id
-- → vendor_category), instead of reading the event store or touching the
-- throttle-critical check_in_ticket().
--
-- This is a CREATE OR REPLACE of the S020 register_vendor_credential(): the
-- argument signature and RETURNS TABLE shape are UNCHANGED (so CREATE OR REPLACE
-- is legal — no 42P13), and the body is byte-faithful to
-- 20260706100001_fn_vendor_organiser_setup.sql EXCEPT the single new assignment
-- `vendor_category_id = v_tier_category` in the final stamping UPDATE. The
-- category value is the SAME v_tier_category the function already resolves and
-- NOT-NULL-validates (the organiser-gate SELECT of gt.vendor_category_id) — so
-- there is zero new query and the value is guaranteed non-null when stamped.
--
-- Everything else — auth bind, membership guard, commission-lock read (never
-- accrues), organiser vendor-tier gate, genuine-consent gate, no-double-issue
-- guard, the wrapped initiate_ticket_purchase() call — is identical to S020.
--
-- Authority: DESIGN_Vendor_Marketplace.md §3/§4/§7. CONCEPT Ch 3F/3G. Vol 14 Ch11.
--   Trap #2 (auth.uid(), never current_user). Trap #8 (ambiguous OUT column
--   vendor_team_id — every table ref alias-qualified, values assigned to v_ locals).
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.register_vendor_credential(
    p_gathering_id      UUID,
    p_tier_id           UUID,
    p_vendor_team_id    UUID,
    p_terms_template_id UUID
)
RETURNS TABLE (
    ticket_id       UUID,
    ticket_ref      TEXT,
    amount_ugx      BIGINT,
    tx_ref          TEXT,
    vendor_team_id  UUID
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_company_id    UUID;
    v_fee_cleared   BOOLEAN;
    v_tier_category UUID;
    v_terms_version INT;
    v_terms_organiser     UUID;
    v_gathering_organiser UUID;
    v_dup_count     INT;
    v_ticket_id     UUID;
    v_ticket_ref    TEXT;
    v_amount_ugx    BIGINT;
    v_tx_ref        TEXT;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to register a vendor credential'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Resolve the team's company.
    SELECT vt.vendor_company_id INTO v_company_id
      FROM public.vendor_team vt
     WHERE vt.id = p_vendor_team_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor team % not found', p_vendor_team_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Membership guard: caller must belong to the acquiring company.
    IF v_company_id NOT IN (SELECT public._vendor_company_ids_for_caller()) THEN
        RAISE EXCEPTION 'Person % may not acquire a credential for vendor company %',
            v_person_id, v_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Plan-gate item 1 (S020): the commission LOCK (Ch 3G "cannot ACQUIRE NEW
    -- vendor credentials while locked"). A plain read of the derived flag — this
    -- function NEVER writes a commission_debt_ledger accrual (Route A is prepaid;
    -- accruals are the Phase-2 order fee). No FOR UPDATE: Phase 1 never accrues,
    -- and a benign race with a settlement only ever unlocks.
    SELECT vc.fee_cleared INTO v_fee_cleared
      FROM public.vendor_company vc
     WHERE vc.id = v_company_id;

    IF NOT v_fee_cleared THEN
        RAISE EXCEPTION 'Vendor company % is locked by an unsettled platform fee — settle to acquire new credentials',
            v_company_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Organiser gate: the tier must be a designated vendor tier for this
    -- gathering (crosswalk non-null). This is what stops a vendor self-issuing
    -- against a cheap attendee tier, and is the organiser's "I want vendors of
    -- this category, at this price" declaration. (S023: v_tier_category is now
    -- also stamped onto the ticket for the feed's category display — item 3a.)
    SELECT gt.vendor_category_id INTO v_tier_category
      FROM public.gathering_tier gt
     WHERE gt.id = p_tier_id
       AND gt.gathering_id = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tier % not found for gathering %', p_tier_id, p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_tier_category IS NULL THEN
        RAISE EXCEPTION 'Tier % is not a vendor tier (no vendor_category_id) — cannot issue a vendor credential against it',
            p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Genuine-consent gate: a current acceptance of this template must already
    -- exist for (company, gathering, current template version).
    SELECT vtt.version, vtt.organiser_person_id INTO v_terms_version, v_terms_organiser
      FROM public.vendor_terms_template vtt
     WHERE vtt.id = p_terms_template_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor terms template % not found', p_terms_template_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Organiser-binding (defence in depth; accept_vendor_terms already enforces
    -- it, so a valid acceptance implies a bound template — but re-assert here so
    -- register never issues against a template that isn't this gathering's
    -- organiser's terms, independent of how the acceptance row arose).
    SELECT g.organiser_id INTO v_gathering_organiser
      FROM public.gathering g WHERE g.id = p_gathering_id;

    IF v_terms_organiser <> v_gathering_organiser THEN
        RAISE EXCEPTION 'Terms template % does not belong to the organiser of gathering %',
            p_terms_template_id, p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.vendor_terms_acceptance vta
         WHERE vta.vendor_company_id = v_company_id
           AND vta.gathering_id      = p_gathering_id
           AND vta.terms_template_id = p_terms_template_id
           AND vta.terms_version     = v_terms_version
    ) THEN
        RAISE EXCEPTION 'Vendor company % has not accepted the current terms (template %, v%) for gathering % — accept before acquiring a credential',
            v_company_id, p_terms_template_id, v_terms_version, p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- No-double-issue guard (one team works one gathering with one credential).
    -- Reject a second non-terminal (PAYMENT_PENDING / ISSUED / CHECKED_IN) vendor
    -- credential for the same (team, gathering). Checked BEFORE the wrapped call
    -- so no capacity slot is reserved on reject. (A partial UNIQUE index —
    -- 20260706120000 — is the DB backstop.)
    SELECT count(*) INTO v_dup_count
      FROM public.ticket tk
     WHERE tk.vendor_team_id = p_vendor_team_id
       AND tk.gathering_id   = p_gathering_id
       AND tk.ticket_type    = 'vendor'
       AND tk.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN');

    IF v_dup_count > 0 THEN
        RAISE EXCEPTION 'Vendor team % already has an active credential for gathering % (one credential per team per gathering)',
            p_vendor_team_id, p_gathering_id
            USING ERRCODE = 'unique_violation';
    END IF;

    -- Wrap the EXISTING rail, unchanged: reserves capacity, creates the
    -- PAYMENT_PENDING ticket, emits PaymentIntentCreated, enforces the S010
    -- velocity limit. auth.uid() inside resolves the SAME caller (JWT GUC
    -- survives the nested SECURITY DEFINER boundary).
    SELECT itp.ticket_id, itp.ticket_ref, itp.amount_ugx, itp.tx_ref
      INTO v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref
      FROM public.initiate_ticket_purchase(p_gathering_id, p_tier_id) itp;

    -- Stamp the vendor columns initiate_ticket_purchase() cannot set:
    -- vendor_team_id (S019 scan-time resolution) AND, new in S023, the resolved
    -- vendor_category_id (item 3a — vendor_feed() reads it for category display).
    -- provenance_origin stays 'purchase' (Route A; 'vendor_listing_fee' is the
    -- Route-B origin, not built).
    UPDATE public.ticket
       SET ticket_type        = 'vendor',
           vendor_team_id      = p_vendor_team_id,
           vendor_category_id  = v_tier_category
     WHERE id = v_ticket_id;

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref, p_vendor_team_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.register_vendor_credential(UUID, UUID, UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.register_vendor_credential(UUID, UUID, UUID, UUID) TO authenticated;
