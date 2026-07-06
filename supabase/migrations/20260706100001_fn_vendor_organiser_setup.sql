-- Migration: fn_vendor_organiser_setup
-- Session: S020 (vendor-organiser-setup) — VENDOR SESSION D (Route A only)
-- Parent: 20260706100000_vendor_organiser_setup.sql
--
-- The three write paths for the organiser vendor plan. All SECURITY DEFINER,
-- auth.uid()-bound (S005 pattern), REVOKE FROM PUBLIC/anon + GRANT authenticated
-- (S005/S006 privilege trap). No current_user reference anywhere (trap #2 —
-- current_user would be the function owner, not the caller; auth.uid() reads
-- the request.jwt.claim.sub GUC, which survives the SECURITY DEFINER boundary,
-- including the nested initiate_ticket_purchase() call in
-- register_vendor_credential()).
--
--   save_vendor_terms_template()  — organiser authors reusable T&Cs.
--   accept_vendor_terms()         — a vendor affirmatively accepts, per event;
--                                   writes the projection row AND emits the
--                                   VendorTermsAccepted DomainEvent (the
--                                   ADR-015-protected consent record).
--   register_vendor_credential()  — wraps initiate_ticket_purchase() to issue
--                                   a Route-A vendor credential through the
--                                   EXISTING payment rail, unchanged.
--
-- Authority: DESIGN_Vendor_Marketplace.md §4 (money posture — non-aggregator,
--   vendor fee is Zuka's own B2B charge via the existing Flutterwave rail) /
--   §5 / §7 SESSION D. CONCEPT Ch 3F/3G. Vol 14 Ch11.
--   docs/session-reviews/S018_review.md (R018-F1 — addressed in header note 3).
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. save_vendor_terms_template — the authoring organiser is the owner.
--    A new row per call (never UPDATE a template body — Ch 3F versioning);
--    version auto-increments per organiser lineage for legibility.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.save_vendor_terms_template(
    p_body TEXT
)
RETURNS TABLE (
    template_id UUID,
    version     INT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid  UUID;
    v_person_id   UUID;
    v_version     INT;
    v_template_id UUID;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to save vendor terms'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_body IS NULL OR btrim(p_body) = '' THEN
        RAISE EXCEPTION 'Vendor terms body is required'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Next version in this organiser's own template lineage (1 for their first).
    SELECT COALESCE(max(vtt.version), 0) + 1 INTO v_version
      FROM public.vendor_terms_template vtt
     WHERE vtt.organiser_person_id = v_person_id;

    INSERT INTO public.vendor_terms_template (organiser_person_id, version, body)
    VALUES (v_person_id, v_version, p_body)
    RETURNING vendor_terms_template.id INTO v_template_id;

    RETURN QUERY SELECT v_template_id, v_version;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.save_vendor_terms_template(TEXT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.save_vendor_terms_template(TEXT) TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. accept_vendor_terms — genuine, affirmative, per-event consent (SOUL red
--    line 8: no buried checkbox — calling this RPC IS the affirmative act).
--    Caller must belong to the company (owner-or-team, ADR-022 helper). Writes
--    the projection row pinned to the template's CURRENT (id, version), then
--    emits VendorTermsAccepted (event inserted strictly AFTER the row, with no
--    possible raise afterward — trap #3, INSERT-then-RAISE-eats-event).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.accept_vendor_terms(
    p_vendor_company_id UUID,
    p_gathering_id      UUID,
    p_terms_template_id UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid          UUID;
    v_person_id           UUID;
    v_terms_version       INT;
    v_active              BOOLEAN;
    v_terms_organiser     UUID;
    v_gathering_organiser UUID;
    v_acceptance_id       UUID;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to accept vendor terms'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Membership guard: the caller must belong to the accepting company.
    IF p_vendor_company_id NOT IN (SELECT public._vendor_company_ids_for_caller()) THEN
        RAISE EXCEPTION 'Person % may not accept terms for vendor company %',
            v_person_id, p_vendor_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Gathering must exist; capture its organiser for the terms-binding check.
    SELECT g.organiser_id INTO v_gathering_organiser
      FROM public.gathering g WHERE g.id = p_gathering_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Resolve + pin the CURRENT template version; it must be active to accept.
    SELECT vtt.version, vtt.active, vtt.organiser_person_id
      INTO v_terms_version, v_active, v_terms_organiser
      FROM public.vendor_terms_template vtt
     WHERE vtt.id = p_terms_template_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor terms template % not found', p_terms_template_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF NOT v_active THEN
        RAISE EXCEPTION 'Vendor terms template % is not active', p_terms_template_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Organiser-binding (zuka-security F1 / zuka-backend C1 / zuka-legal): the
    -- template must be THIS gathering's organiser's terms — else a vendor could
    -- author a permissive template, self-accept it, and register against it,
    -- bypassing the organiser's real T&Cs (Ch 3F genuine consent). Bound here
    -- (the acceptance can only ever exist for the right terms) AND re-checked
    -- in register_vendor_credential (defence in depth).
    IF v_terms_organiser <> v_gathering_organiser THEN
        RAISE EXCEPTION 'Terms template % does not belong to the organiser of gathering %',
            p_terms_template_id, p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.vendor_terms_acceptance (
        vendor_company_id, gathering_id, terms_template_id,
        terms_version, accepted_by_person_id
    )
    VALUES (
        p_vendor_company_id, p_gathering_id, p_terms_template_id,
        v_terms_version, v_person_id
    )
    RETURNING vendor_terms_acceptance.id INTO v_acceptance_id;

    -- Immutable consent record (ADR-015). After the row, no raise follows.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'VendorTermsAcceptance', v_acceptance_id, 'VendorTermsAccepted', 1,
        jsonb_build_object(
            'acceptance_id',     v_acceptance_id,
            'vendor_company_id', p_vendor_company_id,
            'gathering_id',      p_gathering_id,
            'terms_template_id', p_terms_template_id,
            'terms_version',     v_terms_version,
            'accepted_by',       v_person_id
        ),
        jsonb_build_object('source', 'rpc:accept_vendor_terms', 'version', 1),
        v_person_id
    );

    RETURN v_acceptance_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.accept_vendor_terms(UUID, UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.accept_vendor_terms(UUID, UUID, UUID) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. register_vendor_credential — issues a Route-A vendor credential through
--    the EXISTING payment rail (no second payment code path).
--
--    Why a wrapper + post-stamp (not a bare initiate_ticket_purchase call):
--    initiate_ticket_purchase() derives ticket_type from tier_name and its
--    allow-list EXCLUDES 'vendor' (…:208 → silently coerces to 'standard'),
--    and it has no vendor_team_id parameter. So it cannot itself produce a
--    ticket_type='vendor' row with vendor_team_id populated. This function
--    calls it UNCHANGED (capacity reserve, price, tx_ref, PaymentIntentCreated,
--    rate-limit all inherited) and then stamps the two vendor columns it can't
--    set — one UPDATE, zero duplicated payment logic.
--
--    Guards, in order (all BEFORE reserving capacity except the two the wrapped
--    call itself owns): auth → team→company resolve → caller membership →
--    company NOT locked (plan-gate item 1: read fee_cleared, never accrue) →
--    tier IS a vendor tier (organiser gate) → prior terms acceptance exists
--    (genuine consent) → no duplicate live credential for (team, gathering).
--
--    Ambiguous-column trap (project memory, S008): the OUT column
--    vendor_team_id collides with ticket.vendor_team_id — every table ref is
--    alias-qualified and every value assigned to a v_ local before RETURN.
-- ---------------------------------------------------------------------------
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

    -- Plan-gate item 1: the commission LOCK (Ch 3G "cannot ACQUIRE NEW vendor
    -- credentials while locked"). A plain read of the derived flag — this
    -- function NEVER writes a commission_debt_ledger accrual (Route A is
    -- prepaid; accruals are the Phase-2 order fee). No FOR UPDATE: Phase 1
    -- never accrues, and a benign race with a settlement only ever unlocks.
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
    -- this category, at this price" declaration.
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

    -- No-double-issue guard (zuka-tester edge i): one team works one gathering
    -- with one credential. Reject a second non-terminal (PAYMENT_PENDING /
    -- ISSUED / CHECKED_IN) vendor credential for the same (team, gathering).
    -- Checked BEFORE the wrapped call so no capacity slot is reserved on reject.
    --
    -- zuka-security F2 / zuka-backend C2 (MED, DEFERRED with reason): this is a
    -- TOCTOU read with no DB backstop — two concurrent calls for the same
    -- (team, gathering) can both pass. The recommended fix (a partial UNIQUE
    -- index on ticket(vendor_team_id, gathering_id) WHERE ticket_type='vendor'
    -- AND status IN non-terminal) is NOT added here because it would reject
    -- S019's committed s016 fixture, which deliberately inserts TWO vendor
    -- credentials for one (team, gathering) to exercise the block path (verified
    -- s016:143-146,203-210). The exploit is bounded (each credential is paid +
    -- capacity-reserved + S010 velocity-capped; worst case is a duplicate
    -- unpaid presence), so the DB backstop is handed to the owed dblink/
    -- pg_background concurrency-harness session (R010-F2/R018-F2), where s016's
    -- fixture can be reconciled under real concurrency tooling. Logged in _INDEX.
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
    -- velocity limit (a vendor bulk-acquiring many spots hits ZK429 like any
    -- caller — intended: zuka-tester edge ii). auth.uid() inside resolves the
    -- SAME caller (JWT GUC survives the nested SECURITY DEFINER boundary).
    SELECT itp.ticket_id, itp.ticket_ref, itp.amount_ugx, itp.tx_ref
      INTO v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref
      FROM public.initiate_ticket_purchase(p_gathering_id, p_tier_id) itp;

    -- Stamp the two vendor columns initiate_ticket_purchase() cannot set. This
    -- is what makes S019's ticket.vendor_team_id real at issuance for the first
    -- time outside a test. provenance_origin stays 'purchase' (Route A; Design
    -- §1 — 'vendor_listing_fee' is the Route-B origin, not built).
    UPDATE public.ticket
       SET ticket_type    = 'vendor',
           vendor_team_id = p_vendor_team_id
     WHERE id = v_ticket_id;

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_amount_ugx, v_tx_ref, p_vendor_team_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.register_vendor_credential(UUID, UUID, UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.register_vendor_credential(UUID, UUID, UUID, UUID) TO authenticated;
