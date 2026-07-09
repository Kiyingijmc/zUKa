-- Migration: fn_create_vendor_tier
-- Session: S024 (crosswalk-write-path)
-- Parent: S023 (vendor-feed-and-console)
--
-- Capability: The organiser CROSSWALK WRITE-PATH. Closes the S020-logged
--             SEEDED-tier backlog item (R020-F3): every vendor tier so far was
--             a hand-seeded gathering_tier row whose vendor_category_id crosswalk
--             was set by a direct INSERT in a test. register_vendor_credential()
--             (S020) REQUIRES that crosswalk non-null as its organiser-gate, but
--             NO RPC set it. This is the in-app write: an organiser designates a
--             vendor tier ("I want vendors of category X at my gathering") without
--             a seeded row. Route A, Phase 1. NO money moves here — it DEFINES the
--             tier whose price the already-built Flutterwave rail later charges.
--
-- Authority:  CONCEPT_In_Event_Vendor_Marketplace.md Ch 3F (organiser designates
--                          categories), Ch 3H (TRACKABILITY-TIERED PRICING — "the
--                          PLATFORM sets a FIXED per-category fee; the organiser
--                          does not adjust it. Zuka's revenue, Zuka's price"),
--                          Ch 9 (commission-as-DATA, not hardcoded).
--             DESIGN_Vendor_Marketplace.md §4 (the vendor tier's price carries the
--                          Route-A commission via the existing rail; non-aggregator),
--                          §5 (NEW/EXTENDED RPCs names "create_vendor_tier()").
--             docs/session-reviews/RS020.md F1 (THE finding this session closes):
--                          a vendor tier's price_ugx MUST derive from the platform
--                          vendor_credential_fee, never be an organiser free-number,
--                          or Zuka loses control of its own commission.
--             Vol 14 Ch2   (up to 8 tiers per gathering; price points; capacity).
--             Vol 14 Ch15  (GatheringTierCreated — already registered; reused).
--             ADR-015      append-only Event Store (GatheringTierCreated emitted).
--             S008 create_tier (20260701090000) — the attendee-tier write whose
--                          auth-bind + FOR-UPDATE + ownership + 8-cap posture this
--                          MIRRORS. create_tier is left BYTE-FOR-BYTE unchanged
--                          (it is on the 3-tap-ticket path — regression discipline).
--
-- Founder plan-gate rulings (S024, 2026-07-09):
--   D1  Derive price, fail loud. The organiser designates a CATEGORY, not a price.
--       This function resolves the active vendor_credential_fee for
--       (category_id, category.trackability_level) and sets price_ugx := amount_ugx.
--       There is NO p_price_ugx argument. If no active fee row exists the create is
--       REJECTED (no default, no zero — a silent zero is platform mispricing, and
--       Ch 3H says the platform, not this function, owns that number).
--   D2  Separate function (not an extension of create_tier). SHARED 8-tier ceiling:
--       because create_tier counts ALL gathering_tier rows and is left untouched,
--       vendor tiers already count toward its cap; this function enforces the
--       IDENTICAL shared count (<=8 total tiers per gathering, attendee + vendor).
--   F-1 (concurrency, cross-function cap race — CLOSED BY CONSTRUCTION): a shared
--       cap could be over-run only if two create paths do not serialize. This
--       function takes the SAME gathering-row FOR UPDATE lock create_tier takes,
--       BEFORE its count. A concurrent create_tier/create_vendor_tier for the same
--       gathering therefore blocks on that row lock and counts only after the other
--       commits — the cap cannot be exceeded. Proven under contention by
--       supabase/tests/s018_concurrency/s018_06_finding_f1_cap_race.sh (no advisory
--       lock needed — the row lock already serializes; same physics as create_tier).
--   F-2 (event-emit ordering, trap #3): all validation/guards run BEFORE the
--       domain_events INSERT, and the function never RAISEs after it — so an INSERT
--       is never destroyed by a later exception in the same transaction.
--   F-3 (money posture, trap #9): the tier's price is ZUKA's OWN B2B fee, charged
--       later through the EXISTING Flutterwave rail (register_vendor_credential ->
--       initiate_ticket_purchase, unchanged). No funds move in this function; ZUKA
--       stays out of NPS-Act aggregator status (vendor order money is vendor-direct,
--       an S025 concern). This function only WRITES CONFIGURATION.
--   F-4 (scope, in-DRL): priced vendor slots are MVP-scope organiser capability,
--       not marketplace/settlement. This ships tier DEFINITION only — no onboarding,
--       catalogue, payout, or settlement path (those are dormant; DESIGN §9B governs
--       them and is untouched). [cite: DESIGN_Vendor_Marketplace.md §5 Phase-1 cut
--       lines + founder S024 ruling D1/F-4 — priced vendor slots in-DRL for S024].
--
-- RLS note (carry, not a gate): gathering_tier is ENABLE-but-not-FORCE RLS
--   (anon+authenticated SELECT policies, no INSERT policy). Authorization for the
--   write rests on THIS function's ownership guard, not on RLS. As a SECURITY
--   DEFINER function owned by postgres (rolbypassrls=t), the INSERT succeeds by
--   owner bypass — no RLS policy is added or needed (same posture as create_tier).
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.create_vendor_tier(
    p_gathering_id        UUID,
    p_vendor_category_id  UUID,
    p_tier_name           TEXT,
    p_capacity            INT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_cat_active    BOOLEAN;
    v_track_level   TEXT;
    v_price_ugx     BIGINT;
    v_status        TEXT;
    v_organiser_id  UUID;
    v_tier_count    INT;
    v_tier_id       UUID;
BEGIN
    -- Auth guard (S005/create_tier pattern; never a caller-supplied organiser id).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a vendor tier'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Input validation (defense in depth; table CHECKs exist but we want clear,
    -- actionable errors). tier_name is NOT NULL on the table; guard early.
    IF p_tier_name IS NULL OR btrim(p_tier_name) = '' THEN
        RAISE EXCEPTION 'tier_name is required'
            USING ERRCODE = 'check_violation';
    END IF;

    IF p_capacity IS NOT NULL AND p_capacity < 0 THEN
        RAISE EXCEPTION 'capacity must be NULL or >= 0 (got %)', p_capacity
            USING ERRCODE = 'check_violation';
    END IF;

    -- AUTHORIZE BEFORE RESOLVING REFERENCE DATA. Gather + LOCK the parent row and
    -- run the ownership/state guards FIRST — before touching vendor_category /
    -- vendor_credential_fee — so a non-organiser is rejected before it can probe
    -- which category UUIDs exist / are active / are priced (a marginal info-
    -- disclosure the zuka-security + zuka-reviewer gates flagged; authorize-then-
    -- resolve closes it). This is the SAME lock create_tier takes: it serializes
    -- concurrent create_tier / create_vendor_tier for one gathering so the shared
    -- 8-cap cannot be raced past (F-1, proven in s018_06). The category/fee reads
    -- now run under the held lock — two indexed reads, negligible hold cost.
    SELECT status, organiser_id
      INTO v_status, v_organiser_id
      FROM public.gathering
     WHERE id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Ownership guard: only the gathering's own organiser may designate its tiers.
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering %',
            v_person_id, p_gathering_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- State guard: no pricing for a dead gathering (mirror create_tier exactly).
    IF v_status IN ('CANCELLED', 'ENDED', 'CLOSED') THEN
        RAISE EXCEPTION 'Cannot create a vendor tier for gathering % in status %',
            p_gathering_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- D1: the category must exist and be active. The organiser picks the CATEGORY;
    -- the platform-assigned trackability_level of that category selects the fee.
    SELECT active, trackability_level
      INTO v_cat_active, v_track_level
      FROM public.vendor_category
     WHERE id = p_vendor_category_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor category % not found', p_vendor_category_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF NOT v_cat_active THEN
        RAISE EXCEPTION 'Vendor category % is inactive — cannot designate a vendor tier for it',
            p_vendor_category_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- D1: PLATFORM-AUTHORITATIVE price. Derive price_ugx from the active
    -- vendor_credential_fee for (category, trackability_level). Ch 3H: the platform
    -- sets the fee, the organiser does not. The unique index
    -- (vendor_category_id, trackability_tier) WHERE active guarantees at most one
    -- row, so no ambiguity. Missing fee -> REJECT (fail loud, no default/zero).
    SELECT vcf.amount_ugx
      INTO v_price_ugx
      FROM public.vendor_credential_fee vcf
     WHERE vcf.vendor_category_id = p_vendor_category_id
       AND vcf.trackability_tier  = v_track_level
       AND vcf.active = true;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No active platform fee for category % at trackability tier % — the platform must price this category before a vendor tier can be created (Ch 3H)',
            p_vendor_category_id, v_track_level
            USING ERRCODE = 'check_violation';
    END IF;

    -- D2: SHARED 8-tier cap. Count ALL tiers for the gathering — identical to
    -- create_tier's count — so attendee + vendor tiers share one ceiling of 8.
    SELECT count(*) INTO v_tier_count
      FROM public.gathering_tier
     WHERE gathering_id = p_gathering_id;

    IF v_tier_count >= 8 THEN
        RAISE EXCEPTION 'Gathering % already has % tiers (max 8 per Vol 14 Ch2, shared across attendee and vendor tiers)',
            p_gathering_id, v_tier_count
            USING ERRCODE = 'check_violation';
    END IF;

    -- Write the vendor tier: crosswalk set (vendor_category_id), price platform-
    -- derived. This is the row register_vendor_credential's organiser-gate reads.
    INSERT INTO public.gathering_tier (
        gathering_id,
        tier_name,
        price_ugx,
        capacity,
        vendor_category_id
    )
    VALUES (
        p_gathering_id,
        p_tier_name,
        v_price_ugx,
        p_capacity,
        p_vendor_category_id
    )
    RETURNING id INTO v_tier_id;

    -- F-2: emit AFTER all validation + the write; never RAISE past this point.
    -- Reuse GatheringTierCreated (Vol 14 Ch15) carrying vendor_category_id +
    -- trackability_tier so a vendor tier is distinguishable in the store. A vendor
    -- tier IS a gathering tier (same aggregate/table) — no new event type (RS020
    -- innovation register: add one only if audit legibility later needs it).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'GatheringTier', v_tier_id, 'GatheringTierCreated', 1,
        jsonb_build_object(
            'tier_id',            v_tier_id,
            'gathering_id',       p_gathering_id,
            'tier_name',          p_tier_name,
            'price_ugx',          v_price_ugx,
            'capacity',           p_capacity,
            'organiser_id',       v_person_id,
            'vendor_category_id', p_vendor_category_id,
            'trackability_tier',  v_track_level
        ),
        jsonb_build_object('source', 'rpc:create_vendor_tier', 'version', 1),
        v_person_id
    );

    RETURN v_tier_id;
END;
$$;

-- Supabase auto-grants EXECUTE to PUBLIC (covers anon) on every new function.
-- Revoke that, then grant narrowly to authenticated only. Note (project memory):
-- FROM PUBLIC is a no-op for the role-specific default grant — the load-bearing
-- revoke is FROM anon. Effective ACL is verified in s020 via has_function_privilege,
-- not inferred from this text.
REVOKE EXECUTE ON FUNCTION public.create_vendor_tier(UUID, UUID, TEXT, INT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_vendor_tier(UUID, UUID, TEXT, INT) TO authenticated;
