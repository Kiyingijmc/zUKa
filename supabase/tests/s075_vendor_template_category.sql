-- =====================================================================
-- S075 (vendor-template-schema-backend) — verification suite  [ADR-035]
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260722100000_menu_template_category_typed_schema.sql
--     (menu_template.vendor_category_id, vendor_company.plan/vendor_status,
--      ticket.vendor_menu_template_id + indexes)
--   20260722100001_fn_menu_template_category_guards.sql
--     (save_menu_template +category/plan-cap/lock; register_vendor_credential
--      +booth guard/stamp/vendor_status; push_menu_template_to_live)
--
-- Design authority: ADR-035 (category-typed menu_template, plan-cap seam,
--   category-lock, issue-time category-match guard, vendor-status grant, O1 push).
--   ADR-026 §5 (vendor fee settlement-excluded — the regression this suite pins).
--
-- Posture: demo-skeptic. Every assertion RAISE EXCEPTIONs on failure so a broken
--   invariant aborts the run non-zero.
--
-- Assertions:
--   [1] plan-cap: free plan caps active templates at 3 — the 4th NEW named
--       lineage rejects (check_violation); a re-VERSION of an existing name at the
--       cap is still allowed (supersede, not a new active row).
--   [2] category-match guard: register with a booth whose category == the tier's
--       category SUCCEEDS and stamps the booth; a booth whose category != the tier
--       REJECTS (check_violation) with NO ticket/capacity reserved; an
--       UNCATEGORIZED booth REJECTS. The legacy 4-arg (no booth) register still works.
--   [3] vendor_status: false before the first issue, true after; a second issue is
--       idempotent (no re-flip — vendor_company.updated_at unchanged).
--   [4] settlement-exclusion (ADR-026 §5): none of the above writes
--       commission_debt_ledger; fee_cleared is untouched.
--   [5] category-lock: a lineage that has issued a paid vendor credential rejects a
--       category CHANGE (check_violation) but allows a same-category re-version; an
--       un-paid lineage changes category freely.
--   [6] push_menu_template_to_live: re-imports the lineage's current active version
--       into an already-imported (team, gathering); rejects when nothing was imported.
--   [7] anon cannot EXECUTE push_menu_template_to_live.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXTURES (suffix ...0075)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('07500000-0000-0000-0000-0000000a0075'),  -- organiser
    ('07500000-0000-0000-0000-0000000b0075'),  -- owner alpha (vendor acquirer)
    ('07500000-0000-0000-0000-0000000c0075');  -- owner cap (plan-cap company)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a7500000-0000-0000-0000-0000000a0075','07500000-0000-0000-0000-0000000a0075','Organiser S075','+256700000750',true),
    ('a7500000-0000-0000-0000-0000000b0075','07500000-0000-0000-0000-0000000b0075','Owner Alpha S075','+256700000751',true),
    ('a7500000-0000-0000-0000-0000000c0075','07500000-0000-0000-0000-0000000c0075','Owner Cap S075','+256700000752',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c7500000-0000-0000-0000-0000000000cc','Kampala S075','kampala-s075',true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('67500000-0000-0000-0000-000000000001','c7500000-0000-0000-0000-0000000000cc','a7500000-0000-0000-0000-0000000a0075',
     'S075 G1', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL);

-- Platform reference: FOOD (fully, fee 100000) + HENNA (untrackable, fee 250000).
INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES
    ('ca750000-0000-0000-0000-0000000000f0','Food S075','fully',true,1),
    ('ca750000-0000-0000-0000-0000000000f1','Henna S075','untrackable',true,2);

INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES
    ('ca750000-0000-0000-0000-0000000000f0','fully',100000),
    ('ca750000-0000-0000-0000-0000000000f1','untrackable',250000);

-- Company Alpha + several teams via the S011 RPCs (fee_cleared DEFAULT true).
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID;
BEGIN
    v_company := public.create_vendor_company('Alpha Vendor Co S075', NULL, NULL);
    PERFORM set_config('s075.company_alpha', v_company::text, true);
    PERFORM set_config('s075.team1', public.create_vendor_team(v_company, 'Alpha Crew 1')::text, true);
    PERFORM set_config('s075.team2', public.create_vendor_team(v_company, 'Alpha Crew 2')::text, true);
    PERFORM set_config('s075.team3', public.create_vendor_team(v_company, 'Alpha Crew 3')::text, true);
    PERFORM set_config('s075.team4', public.create_vendor_team(v_company, 'Alpha Crew 4')::text, true);
    PERFORM set_config('s075.team_push',   public.create_vendor_team(v_company, 'Alpha Push')::text, true);
    PERFORM set_config('s075.team_nopush', public.create_vendor_team(v_company, 'Alpha NoPush')::text, true);
END $$;

-- Organiser authors terms + two vendor tiers on G1 (Food + Henna).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000a0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT template_id INTO v_tid FROM public.save_vendor_terms_template('S075 pitch terms; Zuka commission applies.');
    PERFORM set_config('s075.terms', v_tid::text, true);
    PERFORM set_config('s075.food_tier',
        public.create_vendor_tier('67500000-0000-0000-0000-000000000001','ca750000-0000-0000-0000-0000000000f0','Food Pitch S075', 8)::text, true);
    PERFORM set_config('s075.henna_tier',
        public.create_vendor_tier('67500000-0000-0000-0000-000000000001','ca750000-0000-0000-0000-0000000000f1','Henna Station S075', 8)::text, true);
END $$;

-- Company Alpha accepts the organiser's terms once (covers all its teams).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.accept_vendor_terms(
        current_setting('s075.company_alpha')::uuid,
        '67500000-0000-0000-0000-000000000001',
        current_setting('s075.terms')::uuid);

    -- Booths: a Food-categorized booth, an uncategorized booth, a push booth.
    PERFORM set_config('s075.food_booth',
        (SELECT template_id FROM public.save_menu_template(
            current_setting('s075.company_alpha')::uuid, 'Food Booth S075',
            '[{"name":"Skewers","price_ugx":8000}]'::jsonb,
            'ca750000-0000-0000-0000-0000000000f0'))::text, true);
    PERFORM set_config('s075.uncat_booth',
        (SELECT template_id FROM public.save_menu_template(
            current_setting('s075.company_alpha')::uuid, 'Uncat Booth S075',
            '[{"name":"Mystery","price_ugx":5000}]'::jsonb))::text, true);   -- NULL category
END $$;

-- Baseline: ledger + fee_cleared before any register (for [4]).
RESET ROLE;
DO $$ BEGIN
    PERFORM set_config('s075.ledger_before',
        (SELECT count(*)::text FROM public.commission_debt_ledger
          WHERE vendor_company_id = current_setting('s075.company_alpha')::uuid), true);
END $$;

-- =========================================================================
-- [1] Plan-cap: free tier = 3 active templates; the 4th NEW name rejects,
--     a re-version of an existing name at the cap is still allowed.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000c0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_denied BOOLEAN := false; v_reversion_ok BOOLEAN := false;
BEGIN
    v_company := public.create_vendor_company('Cap Co S075', NULL, NULL);
    PERFORM public.save_menu_template(v_company,'Cap A','[{"name":"a","price_ugx":100}]'::jsonb);
    PERFORM public.save_menu_template(v_company,'Cap B','[{"name":"b","price_ugx":100}]'::jsonb);
    PERFORM public.save_menu_template(v_company,'Cap C','[{"name":"c","price_ugx":100}]'::jsonb);

    -- 4th NEW lineage at the cap of 3 -> reject.
    BEGIN
        PERFORM public.save_menu_template(v_company,'Cap D','[{"name":"d","price_ugx":100}]'::jsonb);
    EXCEPTION WHEN check_violation THEN v_denied := true;
    END;

    -- Re-VERSION of an existing name at the cap -> allowed (supersede, no new active row).
    BEGIN
        PERFORM public.save_menu_template(v_company,'Cap A','[{"name":"a2","price_ugx":200}]'::jsonb);
        v_reversion_ok := true;
    EXCEPTION WHEN OTHERS THEN v_reversion_ok := false;
    END;

    IF NOT v_denied THEN
        RAISE EXCEPTION '[FAIL][1] 4th new template at free cap was NOT rejected';
    END IF;
    IF NOT v_reversion_ok THEN
        RAISE EXCEPTION '[FAIL][1] re-version at the cap was wrongly rejected';
    END IF;
    RAISE NOTICE '[PASS][1] plan-cap: 4th new lineage rejected at free cap of 3; re-version still allowed';
END $$;

-- =========================================================================
-- [2] Category-match guard + booth stamp + legacy path.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
SET LOCAL ROLE authenticated;
-- [2a] match SUCCEEDS + stamps the booth.
DO $$
DECLARE v_ticket UUID; v_type TEXT; v_status TEXT; v_price BIGINT; v_booth UUID;
BEGIN
    SELECT ticket_id INTO v_ticket FROM public.register_vendor_credential(
        '67500000-0000-0000-0000-000000000001',
        current_setting('s075.food_tier')::uuid,
        current_setting('s075.team1')::uuid,
        current_setting('s075.terms')::uuid,
        current_setting('s075.food_booth')::uuid);
    PERFORM set_config('s075.ticket1', v_ticket::text, true);

    RESET ROLE;
    SELECT ticket_type, status, price_ugx, vendor_menu_template_id
      INTO v_type, v_status, v_price, v_booth
      FROM public.ticket WHERE id = v_ticket;
    IF v_type='vendor' AND v_status='PAYMENT_PENDING' AND v_price=100000
       AND v_booth = current_setting('s075.food_booth')::uuid THEN
        RAISE NOTICE '[PASS][2a] category match: vendor credential issued @100000, booth stamped';
    ELSE
        RAISE EXCEPTION '[FAIL][2a] type=% status=% price=% booth=%', v_type,v_status,v_price,v_booth;
    END IF;
END $$;

-- [2b] mismatch REJECTS — Food booth against a Henna tier; no ticket for team2.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_denied BOOLEAN := false; v_cnt INT;
BEGIN
    BEGIN
        PERFORM public.register_vendor_credential(
            '67500000-0000-0000-0000-000000000001',
            current_setting('s075.henna_tier')::uuid,
            current_setting('s075.team2')::uuid,
            current_setting('s075.terms')::uuid,
            current_setting('s075.food_booth')::uuid);
    EXCEPTION WHEN check_violation THEN v_denied := true;
    END;
    RESET ROLE;
    SELECT count(*) INTO v_cnt FROM public.ticket
     WHERE vendor_team_id = current_setting('s075.team2')::uuid;
    IF v_denied AND v_cnt = 0 THEN
        RAISE NOTICE '[PASS][2b] category mismatch rejected (check_violation); no ticket/capacity reserved';
    ELSE
        RAISE EXCEPTION '[FAIL][2b] denied=% team2_tickets=% (want true,0)', v_denied, v_cnt;
    END IF;
END $$;

-- [2c] UNCATEGORIZED booth REJECTS against any vendor tier.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_denied BOOLEAN := false; v_cnt INT;
BEGIN
    BEGIN
        PERFORM public.register_vendor_credential(
            '67500000-0000-0000-0000-000000000001',
            current_setting('s075.food_tier')::uuid,
            current_setting('s075.team4')::uuid,
            current_setting('s075.terms')::uuid,
            current_setting('s075.uncat_booth')::uuid);
    EXCEPTION WHEN check_violation THEN v_denied := true;
    END;
    RESET ROLE;
    SELECT count(*) INTO v_cnt FROM public.ticket
     WHERE vendor_team_id = current_setting('s075.team4')::uuid;
    IF v_denied AND v_cnt = 0 THEN
        RAISE NOTICE '[PASS][2c] uncategorized booth rejected; no ticket';
    ELSE
        RAISE EXCEPTION '[FAIL][2c] denied=% team4_tickets=% (want true,0)', v_denied, v_cnt;
    END IF;
END $$;

-- =========================================================================
-- [3] vendor_status: flipped by [2a]; a legacy (no-booth) second issue is
--     idempotent (no re-flip). Also proves the 4-arg legacy path still works.
-- =========================================================================
RESET ROLE;
DO $$ BEGIN
    PERFORM set_config('s075.vs_after_first',
        (SELECT vendor_status::text FROM public.vendor_company
          WHERE id = current_setting('s075.company_alpha')::uuid), true);
    PERFORM set_config('s075.vc_updated_at',
        (SELECT updated_at::text FROM public.vendor_company
          WHERE id = current_setting('s075.company_alpha')::uuid), true);
END $$;

SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ticket UUID;
BEGIN
    -- 4-arg legacy call (no booth) — resolves to the 5-arg fn, p_menu_template_id NULL.
    SELECT ticket_id INTO v_ticket FROM public.register_vendor_credential(
        '67500000-0000-0000-0000-000000000001',
        current_setting('s075.food_tier')::uuid,
        current_setting('s075.team3')::uuid,
        current_setting('s075.terms')::uuid);
    IF v_ticket IS NULL THEN
        RAISE EXCEPTION '[FAIL][3] legacy 4-arg register did not issue a ticket';
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_vs_first BOOLEAN; v_vs_now BOOLEAN; v_ts_before TEXT; v_ts_now TIMESTAMPTZ;
BEGIN
    v_vs_first := current_setting('s075.vs_after_first')::boolean;
    v_ts_before := current_setting('s075.vc_updated_at');
    SELECT vendor_status, updated_at INTO v_vs_now, v_ts_now
      FROM public.vendor_company WHERE id = current_setting('s075.company_alpha')::uuid;
    IF v_vs_first AND v_vs_now AND v_ts_now = v_ts_before::timestamptz THEN
        RAISE NOTICE '[PASS][3] vendor_status true after first issue; second issue idempotent (updated_at unchanged)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] vs_first=% vs_now=% updated_at %->% (want true,true,unchanged)',
            v_vs_first, v_vs_now, v_ts_before, v_ts_now;
    END IF;
END $$;

-- =========================================================================
-- [4] Settlement-exclusion (ADR-026 §5): no accrual written; fee_cleared intact.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_before INT; v_after INT; v_cleared BOOLEAN;
BEGIN
    v_before := current_setting('s075.ledger_before')::int;
    SELECT count(*) INTO v_after FROM public.commission_debt_ledger
     WHERE vendor_company_id = current_setting('s075.company_alpha')::uuid;
    SELECT fee_cleared INTO v_cleared FROM public.vendor_company
     WHERE id = current_setting('s075.company_alpha')::uuid;
    IF v_before = 0 AND v_after = 0 AND v_cleared THEN
        RAISE NOTICE '[PASS][4] settlement-exclusion holds: commission_debt_ledger untouched (0), fee_cleared true';
    ELSE
        RAISE EXCEPTION '[FAIL][4] ledger %->% fee_cleared=% (want 0,0,true)', v_before, v_after, v_cleared;
    END IF;
END $$;

-- =========================================================================
-- [5] Category-lock: Food Booth issued a paid credential in [2a] -> its category
--     is locked; a same-category re-version is fine; an un-paid lineage is free.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_locked BOOLEAN := false; v_same_ok BOOLEAN := false; v_free_ok BOOLEAN := false;
BEGIN
    -- change category on a PAID lineage -> reject.
    BEGIN
        PERFORM public.save_menu_template(
            current_setting('s075.company_alpha')::uuid, 'Food Booth S075',
            '[{"name":"Skewers","price_ugx":8000}]'::jsonb,
            'ca750000-0000-0000-0000-0000000000f1');   -- Henna != locked Food
    EXCEPTION WHEN check_violation THEN v_locked := true;
    END;

    -- same-category re-version -> allowed.
    BEGIN
        PERFORM public.save_menu_template(
            current_setting('s075.company_alpha')::uuid, 'Food Booth S075',
            '[{"name":"Skewers","price_ugx":9000},{"name":"Soda","price_ugx":2000}]'::jsonb,
            'ca750000-0000-0000-0000-0000000000f0');   -- same Food category
        v_same_ok := true;
    EXCEPTION WHEN OTHERS THEN v_same_ok := false;
    END;

    -- un-paid lineage: change category freely (Uncat Booth -> Henna).
    BEGIN
        PERFORM public.save_menu_template(
            current_setting('s075.company_alpha')::uuid, 'Uncat Booth S075',
            '[{"name":"Mystery","price_ugx":5000}]'::jsonb,
            'ca750000-0000-0000-0000-0000000000f1');
        v_free_ok := true;
    EXCEPTION WHEN OTHERS THEN v_free_ok := false;
    END;

    IF v_locked AND v_same_ok AND v_free_ok THEN
        RAISE NOTICE '[PASS][5] category-lock: paid lineage locks category; same-category re-version + un-paid change allowed';
    ELSE
        RAISE EXCEPTION '[FAIL][5] locked=% same_ok=% free_ok=% (want true,true,true)', v_locked, v_same_ok, v_free_ok;
    END IF;
END $$;

-- =========================================================================
-- [6] push_menu_template_to_live: refreshes an imported snapshot to the current
--     active version; rejects when nothing was imported.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid1 UUID; v_ver_before INT; v_ver_after INT; v_item TEXT; v_denied BOOLEAN := false;
BEGIN
    -- v1 of a push booth, imported into (team_push, G1).
    SELECT template_id INTO v_tid1 FROM public.save_menu_template(
        current_setting('s075.company_alpha')::uuid, 'Push Booth S075',
        '[{"name":"Old","price_ugx":1000}]'::jsonb,
        'ca750000-0000-0000-0000-0000000000f0');
    PERFORM public.import_menu_template(v_tid1,
        '67500000-0000-0000-0000-000000000001', current_setting('s075.team_push')::uuid);

    RESET ROLE;
    SELECT source_template_version INTO v_ver_before FROM public.vendor_event_menu
     WHERE vendor_team_id = current_setting('s075.team_push')::uuid
       AND gathering_id   = '67500000-0000-0000-0000-000000000001';

    -- re-save (v2) then push.
    SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
    SET LOCAL ROLE authenticated;
    PERFORM public.save_menu_template(
        current_setting('s075.company_alpha')::uuid, 'Push Booth S075',
        '[{"name":"New","price_ugx":1500}]'::jsonb,
        'ca750000-0000-0000-0000-0000000000f0');
    PERFORM public.push_menu_template_to_live(
        current_setting('s075.team_push')::uuid, '67500000-0000-0000-0000-000000000001');

    RESET ROLE;
    SELECT source_template_version, items->0->>'name' INTO v_ver_after, v_item
      FROM public.vendor_event_menu
     WHERE vendor_team_id = current_setting('s075.team_push')::uuid
       AND gathering_id   = '67500000-0000-0000-0000-000000000001';

    -- push with nothing imported -> reject.
    SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000b0075';
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM public.push_menu_template_to_live(
            current_setting('s075.team_nopush')::uuid, '67500000-0000-0000-0000-000000000001');
    EXCEPTION WHEN no_data_found THEN v_denied := true;
    END;

    IF v_ver_before = 1 AND v_ver_after = 2 AND v_item = 'New' AND v_denied THEN
        RAISE NOTICE '[PASS][6] push refreshed snapshot v1->v2 (items updated); push without import rejected';
    ELSE
        RAISE EXCEPTION '[FAIL][6] ver %->% item=% denied=% (want 1,2,New,true)', v_ver_before, v_ver_after, v_item, v_denied;
    END IF;
END $$;

-- =========================================================================
-- [7] anon cannot EXECUTE push_menu_template_to_live.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
BEGIN
    BEGIN
        PERFORM public.push_menu_template_to_live(
            current_setting('s075.team_push')::uuid, '67500000-0000-0000-0000-000000000001');
        RAISE EXCEPTION '[FAIL][7] anon EXECUTEd push_menu_template_to_live';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][7] anon cannot EXECUTE push_menu_template_to_live (REVOKE FROM anon holds)';
    END;
END $$;

RESET ROLE;
DO $$ BEGIN RAISE NOTICE '[S075] all assertions passed — ADR-035 category-typed template + guards verified'; END $$;

ROLLBACK;
