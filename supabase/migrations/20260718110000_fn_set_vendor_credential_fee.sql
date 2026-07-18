-- Migration: fn_set_vendor_credential_fee
-- Session: S056 (vendor-rate-authoring)
-- Parent: 20260706100000_vendor_organiser_setup.sql (defines vendor_credential_fee)
--
-- Capability: The PLATFORM RATE-AUTHORING WRITE-PATH for vendor_credential_fee.
--             Closes S024 offcut 1: create_vendor_tier() (20260709100000) DERIVES a
--             vendor tier's price from the active vendor_credential_fee row for
--             (category, trackability_tier), but the table had NO write path — real
--             fee rows existed only via direct superuser INSERT in test fixtures, so
--             the table is EMPTY in every real environment and create_vendor_tier()
--             fails loud ("No active platform fee ...") until a fee is authored.
--             This RPC is the in-app author: platform/ops sets Zuka's own per-category
--             surcharge (Ch 3H: "the PLATFORM sets a FIXED per-category fee; the
--             organiser does not adjust it. Zuka's revenue, Zuka's price").
--
--             NO money moves here — it WRITES CONFIGURATION (the reference number a
--             later ticket purchase charges through the existing Flutterwave rail).
--
-- Authority:  CONCEPT_In_Event_Vendor_Marketplace.md Ch 3H ("Zuka's revenue, Zuka's
--                          price" — platform-authoritative, trackability-tiered),
--                          Ch 3F (platform reference data, "added by the platform,
--                          not invented per event").
--             ADR-016 (modular monolith, Supabase-first).
--             Origin: S024 (crosswalk-write-path, 2026-07-09) — offcut 1.
--
-- Design rulings baked into this function:
--   R1  service_role ONLY. This is platform reference data, not an organiser or
--       attendee capability. There is NO platform_admin/ops person-role column in
--       this codebase; the established gate for platform-authoritative writes is
--       service_role (see issue_ticket bypass, 20260630180003_fn_deprecate_issue_ticket).
--       EXECUTE is revoked from PUBLIC/anon/authenticated and granted to service_role
--       only, AND an in-function JWT-role check backs the grant with defense in depth.
--       current_user is NOT usable here — inside a SECURITY DEFINER function it always
--       resolves to the function OWNER (postgres), never the caller (trap #2). Read the
--       request.jwt.claim.role GUC, the same GUC PostgREST sets from the JWT and the
--       exact pattern issue_ticket's bypass guard uses.
--   R2  Insert-only / versioned (MIRRORS save_vendor_terms_template, 20260706100001).
--       A new authored fee is a NEW active row; the prior active row for the pair is
--       DEACTIVATED (active = false), never UPDATEd in place. The superseded row
--       survives as history and the partial unique index
--       vendor_credential_fee_active_unique (one active per (category, tier)) always
--       holds. version auto-increments per (category, tier) lineage for legibility,
--       mirroring the template's per-lineage version.
--   R3  Validate before insert, fail loud. trackability_tier is checked against the
--       table's CHECK values (fully / partial_self_report / untrackable) and amount_ugx
--       against >= 0 with clear, actionable errors — the table CHECKs are the backstop,
--       but a raw constraint-violation message is a poor operator experience.
--   R4  Concurrency — the partial unique index is the correctness backstop. Two
--       concurrent authors for the same (category, tier) either (a) both find no active
--       row and both INSERT — one wins, the loser hits vendor_credential_fee_active_unique
--       (unique_violation, a loud, honest failure), or (b) contend on the deactivate
--       UPDATE of the shared active row — the blocked txn then updates 0 rows and its
--       INSERT hits the same unique index. Either way at most one active row survives.
--       No advisory lock is added: rate-authoring is a low-frequency ops action and the
--       index already enforces the invariant.
--
-- RLS / read-surface note (confirmed, not changed): the future rate-authoring SCREEN
--   reads CURRENT fees via the existing vendor_credential_fee_select_active policy
--   (authenticated, active = true, from 20260706100000). That is sufficient for
--   "show me the fee in force for each (category, tier)"; SELECT grants are NOT
--   widened here. Superseded/historical fee rows are intentionally NOT client-readable
--   (active = false is outside the policy) — historical/audit query surfaces are out of
--   this session's scope. service_role (BYPASSRLS) reads all versions if ops needs them.
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.set_vendor_credential_fee(
    p_vendor_category_id UUID,
    p_trackability_tier  TEXT,
    p_amount_ugx         BIGINT,
    p_attributes         JSONB DEFAULT '{}'
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_version   INT;
    v_fee_id    UUID;
BEGIN
    -- R1: service_role gate. current_user is the function OWNER inside SECURITY
    -- DEFINER (trap #2), so read the JWT role claim GUC — the same GUC PostgREST
    -- sets per request and the exact pattern issue_ticket's bypass guard uses.
    IF coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' THEN
        RAISE EXCEPTION 'set_vendor_credential_fee requires service_role (got role=%)',
            current_setting('request.jwt.claim.role', true)
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- R3: validate trackability_tier against the table CHECK values (fail loud with
    -- a clear message; the table CHECK is the backstop).
    IF p_trackability_tier IS NULL
       OR p_trackability_tier NOT IN ('fully','partial_self_report','untrackable') THEN
        RAISE EXCEPTION 'Invalid trackability_tier % (must be fully, partial_self_report or untrackable)',
            p_trackability_tier
            USING ERRCODE = 'check_violation';
    END IF;

    -- R3: amount must be a non-negative integer minor-unit UGX (locked-money invariant).
    IF p_amount_ugx IS NULL OR p_amount_ugx < 0 THEN
        RAISE EXCEPTION 'amount_ugx must be >= 0 (got %)', p_amount_ugx
            USING ERRCODE = 'check_violation';
    END IF;

    -- Category must exist. The FK (vendor_category_id REFERENCES vendor_category)
    -- enforces this, but a clear error beats a raw FK-violation at the operator.
    -- Gate on FOUND (create_vendor_tier pattern): a SELECT ... INTO with no rows
    -- sets the target to NULL, so an "IF NOT v_flag" test would fall through on the
    -- NULL — FOUND is the correct no-row signal.
    PERFORM 1 FROM public.vendor_category vc WHERE vc.id = p_vendor_category_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor category % not found', p_vendor_category_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- R2: next version in this (category, tier) lineage (1 for the first authored fee).
    SELECT COALESCE(max(vcf.version), 0) + 1 INTO v_version
      FROM public.vendor_credential_fee vcf
     WHERE vcf.vendor_category_id = p_vendor_category_id
       AND vcf.trackability_tier  = p_trackability_tier;

    -- R2: deactivate the prior active row for this pair (never UPDATE amount in
    -- place). The superseded row remains as history; active = false takes it out
    -- from under the partial unique index so the new row can claim the active slot.
    UPDATE public.vendor_credential_fee
       SET active = false
     WHERE vendor_category_id = p_vendor_category_id
       AND trackability_tier  = p_trackability_tier
       AND active = true;

    -- R2: insert the new active fee. vendor_credential_fee_active_unique guarantees
    -- at most one active row per (category, tier) survives (R4).
    INSERT INTO public.vendor_credential_fee (
        vendor_category_id,
        trackability_tier,
        amount_ugx,
        active,
        version,
        attributes
    )
    VALUES (
        p_vendor_category_id,
        p_trackability_tier,
        p_amount_ugx,
        true,
        v_version,
        COALESCE(p_attributes, '{}'::jsonb)
    )
    RETURNING id INTO v_fee_id;

    RETURN v_fee_id;
END;
$$;

-- R1: Supabase auto-grants EXECUTE to PUBLIC (covers anon + authenticated) on every
-- new function. Revoke that broadly — naming PUBLIC, anon AND authenticated so no
-- client role can reach platform rate-authoring — then grant to service_role only.
-- Effective ACL is verified in the s056 suite via has_function_privilege, not inferred.
REVOKE EXECUTE ON FUNCTION public.set_vendor_credential_fee(UUID, TEXT, BIGINT, JSONB)
    FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.set_vendor_credential_fee(UUID, TEXT, BIGINT, JSONB)
    TO service_role;
