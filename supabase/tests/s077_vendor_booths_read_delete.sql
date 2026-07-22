-- =====================================================================
-- S077 (vendor-booths-read-delete-backend) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migration under test):
--   20260722140000_fn_vendor_booths_read_delete.sql
--     get_vendor_company (+ vendor_status/plan/max_active_templates/
--       active_template_count, member-visible)
--     my_vendor_booths()  (booths list, lineage-derived signals)
--     deactivate_menu_template(UUID) (gated soft-deactivate + domain event)
--
-- Design authority: living-doc §17 (Vendor Template Manager /vendor A1) · ADR-035
--   (category typing / plan-cap seam / category-lock) · ADR-015 (append-only
--   events) · ADR-022 (_vendor_company_ids_for_caller) · ADR-026 §5 (vendor fee
--   settlement-excluded — the regression this suite pins).
--
-- Posture: demo-skeptic. Every assertion RAISE EXCEPTIONs on failure so a broken
--   invariant aborts the run non-zero.
--
-- Assertions:
--   [1] get_vendor_company: OWNER sees vendor_status/plan/max/count AND
--       momo_number/owner_person_id; a non-owner team MEMBER sees the four booth
--       fields but momo_number/owner_person_id are NULL; anon gets NO row.
--   [2] my_vendor_booths: returns ONLY the caller's own active lineages (a second
--       company's booth is invisible); category_locked true only after a paid
--       ticket; used_at_count survives a re-version; live_gathering_refs lists the
--       LIVE gatherings the lineage is imported into.
--   [3] deactivate_menu_template: rejects a paid-used lineage (check_violation);
--       rejects a booth attached to a LIVE gathering (check_violation); succeeds on
--       a free booth and is idempotent (one event, no error on the 2nd call); a
--       non-member is rejected (insufficient_privilege).
--   [4] settlement-exclusion (ADR-026 §5): none of the three paths write
--       commission_debt_ledger; fee_cleared is untouched.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXTURES (suffix ...0077)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('07700000-0000-0000-0000-0000000a0077'),  -- organiser
    ('07700000-0000-0000-0000-0000000b0077'),  -- owner alpha
    ('07700000-0000-0000-0000-0000000c0077'),  -- member bob (alpha team member, non-owner)
    ('07700000-0000-0000-0000-0000000d0077');  -- owner beta (isolation)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a7700000-0000-0000-0000-0000000a0077','07700000-0000-0000-0000-0000000a0077','Organiser S077','+256700000770',true),
    ('a7700000-0000-0000-0000-0000000b0077','07700000-0000-0000-0000-0000000b0077','Owner Alpha S077','+256700000771',true),
    ('a7700000-0000-0000-0000-0000000c0077','07700000-0000-0000-0000-0000000c0077','Member Bob S077','+256700000772',true),
    ('a7700000-0000-0000-0000-0000000d0077','07700000-0000-0000-0000-0000000d0077','Owner Beta S077','+256700000773',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c7700000-0000-0000-0000-0000000000cc','Kampala S077','kampala-s077',true);

-- Two gatherings: G_live (LIVE — allows credential issue + is a live listing) and
-- G_pub (PUBLISHED — an upcoming listing; not LIVE).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('67700000-0000-0000-0000-000000000001','c7700000-0000-0000-0000-0000000000cc','a7700000-0000-0000-0000-0000000a0077',
     'S077 G-Live', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL),
    ('67700000-0000-0000-0000-000000000002','c7700000-0000-0000-0000-0000000000cc','a7700000-0000-0000-0000-0000000a0077',
     'S077 G-Pub', now()+interval '2d', now()+interval '2d 4h','PUBLISHED',true,'physical',ARRAY['concert'], NULL);

-- Platform reference: FOOD + HENNA categories + fees.
INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES
    ('ca770000-0000-0000-0000-0000000000f0','Food S077','fully',true,1),
    ('ca770000-0000-0000-0000-0000000000f1','Henna S077','untrackable',true,2);

INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES
    ('ca770000-0000-0000-0000-0000000000f0','fully',100000),
    ('ca770000-0000-0000-0000-0000000000f1','untrackable',250000);

-- Company Alpha (owner b) + teams. fee_cleared DEFAULT true.
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000b0077';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID;
BEGIN
    v_company := public.create_vendor_company('Alpha Vendor Co S077', NULL, NULL);
    PERFORM set_config('s077.company_alpha', v_company::text, true);
    PERFORM set_config('s077.team1',       public.create_vendor_team(v_company, 'Alpha Crew 1')::text, true);
    PERFORM set_config('s077.team_import', public.create_vendor_team(v_company, 'Alpha Import')::text, true);
END $$;

-- Company Beta (owner d) + a booth (isolation target).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000d0077';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID;
BEGIN
    v_company := public.create_vendor_company('Beta Vendor Co S077', NULL, NULL);
    PERFORM set_config('s077.company_beta', v_company::text, true);
    PERFORM set_config('s077.beta_booth',
        (SELECT template_id FROM public.save_menu_template(
            v_company, 'Beta Booth S077',
            '[{"name":"BetaItem","price_ugx":3000}]'::jsonb,
            'ca770000-0000-0000-0000-0000000000f0'))::text, true);
END $$;

-- Bob becomes a MEMBER of Alpha's team1 (no add-member RPC yet — direct fixture
-- insert as superuser, exactly the membership _vendor_company_ids_for_caller reads).
RESET ROLE;
INSERT INTO public.vendor_team_member (vendor_team_id, person_id)
VALUES (current_setting('s077.team1')::uuid, 'a7700000-0000-0000-0000-0000000c0077');

-- Organiser authors terms + a Food tier on G_live.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000a0077';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT template_id INTO v_tid FROM public.save_vendor_terms_template('S077 pitch terms; Zuka commission applies.');
    PERFORM set_config('s077.terms', v_tid::text, true);
    PERFORM set_config('s077.food_tier',
        public.create_vendor_tier('67700000-0000-0000-0000-000000000001','ca770000-0000-0000-0000-0000000000f0','Food Pitch S077', 8)::text, true);
END $$;

-- Alpha accepts terms (G_live) + authors three Food booths.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000b0077';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.accept_vendor_terms(
        current_setting('s077.company_alpha')::uuid,
        '67700000-0000-0000-0000-000000000001',
        current_setting('s077.terms')::uuid);

    PERFORM set_config('s077.food_booth',
        (SELECT template_id FROM public.save_menu_template(
            current_setting('s077.company_alpha')::uuid, 'Food Booth S077',
            '[{"name":"Skewers","price_ugx":8000}]'::jsonb,
            'ca770000-0000-0000-0000-0000000000f0'))::text, true);   -- gets a paid credential
    PERFORM set_config('s077.plain_booth',
        (SELECT template_id FROM public.save_menu_template(
            current_setting('s077.company_alpha')::uuid, 'Plain Booth S077',
            '[{"name":"Chips","price_ugx":4000}]'::jsonb,
            'ca770000-0000-0000-0000-0000000000f0'))::text, true);   -- free to deactivate
    PERFORM set_config('s077.live_booth',
        (SELECT template_id FROM public.save_menu_template(
            current_setting('s077.company_alpha')::uuid, 'Live Booth S077',
            '[{"name":"Juice","price_ugx":2000}]'::jsonb,
            'ca770000-0000-0000-0000-0000000000f0'))::text, true);   -- imported into G_live
END $$;

-- Register a paid credential for food_booth (team1 on G_live), then re-VERSION
-- food_booth (same Food category — allowed) so used_at_count must survive it.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000b0077';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.register_vendor_credential(
        '67700000-0000-0000-0000-000000000001',
        current_setting('s077.food_tier')::uuid,
        current_setting('s077.team1')::uuid,
        current_setting('s077.terms')::uuid,
        current_setting('s077.food_booth')::uuid);

    -- re-version (Food -> Food) — the ticket still points at v1's id (same lineage).
    PERFORM public.save_menu_template(
        current_setting('s077.company_alpha')::uuid, 'Food Booth S077',
        '[{"name":"Skewers","price_ugx":9000},{"name":"Soda","price_ugx":2000}]'::jsonb,
        'ca770000-0000-0000-0000-0000000000f0');

    -- import Live Booth into G_live (LIVE) — populates live_gathering_refs + backs
    -- the deactivate guard-2 (attached to a LIVE gathering).
    PERFORM public.import_menu_template(
        current_setting('s077.live_booth')::uuid,
        '67700000-0000-0000-0000-000000000001',
        current_setting('s077.team_import')::uuid);
END $$;

-- Baseline ledger count for Alpha (for [4]).
RESET ROLE;
DO $$ BEGIN
    PERFORM set_config('s077.ledger_before',
        (SELECT count(*)::text FROM public.commission_debt_ledger
          WHERE vendor_company_id = current_setting('s077.company_alpha')::uuid), true);
END $$;

-- =========================================================================
-- [1] get_vendor_company — owner sees everything; member sees the four booth
--     fields but NULL momo/owner; anon gets no row.
-- =========================================================================
-- [1a] OWNER
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000b0077';
SET LOCAL ROLE authenticated;
DO $$
DECLARE r RECORD; v_expected_count INT;
BEGIN
    SELECT * INTO r FROM public.get_vendor_company(current_setting('s077.company_alpha')::uuid);
    RESET ROLE;
    SELECT count(*)::INT INTO v_expected_count FROM public.menu_template
     WHERE vendor_company_id = current_setting('s077.company_alpha')::uuid AND active = true;

    IF r.vendor_status = true
       AND r.plan = 'free'
       AND r.max_active_templates = 3
       AND r.active_template_count = v_expected_count
       AND v_expected_count = 3
       AND r.momo_number IS NULL          -- Alpha was created with NULL momo (still owner-visible field)
       AND r.owner_person_id = 'a7700000-0000-0000-0000-0000000b0077' THEN
        RAISE NOTICE '[PASS][1a] owner: vendor_status=t plan=free max=3 count=% owner_person_id present', r.active_template_count;
    ELSE
        RAISE EXCEPTION '[FAIL][1a] vs=% plan=% max=% count=% (expected %) owner_id=%',
            r.vendor_status, r.plan, r.max_active_templates, r.active_template_count, v_expected_count, r.owner_person_id;
    END IF;
END $$;

-- [1b] MEMBER (bob) — four booth fields visible; momo/owner NULL.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000c0077';
SET LOCAL ROLE authenticated;
DO $$
DECLARE r RECORD;
BEGIN
    SELECT * INTO r FROM public.get_vendor_company(current_setting('s077.company_alpha')::uuid);
    IF r.id IS NULL THEN
        RAISE EXCEPTION '[FAIL][1b] member saw NO row (should see the company)';
    END IF;
    IF r.vendor_status = true
       AND r.plan = 'free'
       AND r.max_active_templates = 3
       AND r.active_template_count = 3
       AND r.momo_number IS NULL
       AND r.owner_person_id IS NULL THEN
        RAISE NOTICE '[PASS][1b] member: booth fields visible; momo_number/owner_person_id NULL (owner-only preserved)';
    ELSE
        RAISE EXCEPTION '[FAIL][1b] vs=% plan=% max=% count=% momo=% owner=%',
            r.vendor_status, r.plan, r.max_active_templates, r.active_template_count, r.momo_number, r.owner_person_id;
    END IF;
END $$;

-- [1c] anon gets no row.
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_cnt INT;
BEGIN
    -- anon cannot EXECUTE — expect a privilege error (defence at the ACL).
    BEGIN
        SELECT count(*) INTO v_cnt FROM public.get_vendor_company(current_setting('s077.company_alpha')::uuid);
        RAISE EXCEPTION '[FAIL][1c] anon EXECUTEd get_vendor_company (got % rows)', v_cnt;
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][1c] anon cannot EXECUTE get_vendor_company (REVOKE FROM anon holds)';
    END;
END $$;

-- =========================================================================
-- [2] my_vendor_booths — own lineages only; derived signals correct.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000b0077';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_total INT; v_beta_seen INT;
    r_food RECORD; r_plain RECORD; r_live RECORD;
BEGIN
    SELECT count(*) INTO v_total FROM public.my_vendor_booths();
    SELECT count(*) INTO v_beta_seen FROM public.my_vendor_booths()
     WHERE vendor_company_id = current_setting('s077.company_beta')::uuid;

    SELECT * INTO r_food  FROM public.my_vendor_booths() WHERE name = 'Food Booth S077';
    SELECT * INTO r_plain FROM public.my_vendor_booths() WHERE name = 'Plain Booth S077';
    SELECT * INTO r_live  FROM public.my_vendor_booths() WHERE name = 'Live Booth S077';

    IF v_total <> 3 THEN
        RAISE EXCEPTION '[FAIL][2] owner b saw % booths (want 3 active alpha lineages)', v_total;
    END IF;
    IF v_beta_seen <> 0 THEN
        RAISE EXCEPTION '[FAIL][2] beta booth leaked into alpha owner''s list';
    END IF;

    -- Food booth: locked (paid), used_at_count survived the re-version (=1),
    -- category name joined, active version = 2.
    IF NOT (r_food.category_locked
            AND r_food.used_at_count = 1
            AND r_food.category_name = 'Food S077'
            AND r_food.version = 2) THEN
        RAISE EXCEPTION '[FAIL][2] food booth: locked=% used=% cat=% ver=% (want t,1,Food S077,2)',
            r_food.category_locked, r_food.used_at_count, r_food.category_name, r_food.version;
    END IF;

    -- Plain booth: unlocked, unused.
    IF NOT (r_plain.category_locked = false AND r_plain.used_at_count = 0) THEN
        RAISE EXCEPTION '[FAIL][2] plain booth: locked=% used=% (want f,0)',
            r_plain.category_locked, r_plain.used_at_count;
    END IF;

    -- Live booth: imported into the LIVE gathering -> live_gathering_refs = [G_live].
    IF NOT (r_live.live_gathering_refs = ARRAY['67700000-0000-0000-0000-000000000001'::uuid]) THEN
        RAISE EXCEPTION '[FAIL][2] live booth live_gathering_refs=% (want {G_live})', r_live.live_gathering_refs;
    END IF;

    RAISE NOTICE '[PASS][2] my_vendor_booths: 3 own lineages, beta invisible; food locked+used=1(survived re-version); live_gathering_refs correct';
END $$;

-- =========================================================================
-- [3] deactivate_menu_template — guards + idempotent success + non-member.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000b0077';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_paid_denied BOOLEAN := false;
    v_live_denied BOOLEAN := false;
    v_active_id   UUID;
    v_after_1 BOOLEAN; v_after_2 BOOLEAN;
    v_events INT;
BEGIN
    -- [3a] paid-used lineage (food booth) -> reject (resolve its current active id).
    SELECT id INTO v_active_id FROM public.menu_template
     WHERE vendor_company_id = current_setting('s077.company_alpha')::uuid
       AND name = 'Food Booth S077' AND active = true;
    BEGIN
        PERFORM public.deactivate_menu_template(v_active_id);
    EXCEPTION WHEN check_violation THEN v_paid_denied := true;
    END;

    -- [3b] LIVE-attached lineage (live booth) -> reject.
    BEGIN
        PERFORM public.deactivate_menu_template(current_setting('s077.live_booth')::uuid);
    EXCEPTION WHEN check_violation THEN v_live_denied := true;
    END;

    -- [3c] free booth (plain) -> succeeds, then idempotent no-op.
    PERFORM public.deactivate_menu_template(current_setting('s077.plain_booth')::uuid);
    PERFORM public.deactivate_menu_template(current_setting('s077.plain_booth')::uuid);  -- idempotent

    RESET ROLE;
    SELECT NOT active INTO v_after_1 FROM public.menu_template
     WHERE id = current_setting('s077.plain_booth')::uuid;
    v_after_2 := true;  -- second call above raised nothing (idempotent) if we reached here

    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE aggregate_id = current_setting('s077.plain_booth')::uuid
       AND event_type = 'MenuTemplateDeactivated';

    IF v_paid_denied AND v_live_denied AND v_after_1 AND v_after_2 AND v_events = 1 THEN
        RAISE NOTICE '[PASS][3a-c] paid + live-attached rejected; free booth deactivated idempotently; exactly 1 MenuTemplateDeactivated event';
    ELSE
        RAISE EXCEPTION '[FAIL][3] paid_denied=% live_denied=% inactive=% events=% (want t,t,t,1)',
            v_paid_denied, v_live_denied, v_after_1, v_events;
    END IF;
END $$;

-- [3d] non-member (bob is Alpha-only) cannot deactivate a BETA booth.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07700000-0000-0000-0000-0000000c0077';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_denied BOOLEAN := false; v_still_active BOOLEAN;
BEGIN
    BEGIN
        PERFORM public.deactivate_menu_template(current_setting('s077.beta_booth')::uuid);
    EXCEPTION WHEN insufficient_privilege THEN v_denied := true;
    END;
    RESET ROLE;
    SELECT active INTO v_still_active FROM public.menu_template
     WHERE id = current_setting('s077.beta_booth')::uuid;
    IF v_denied AND v_still_active THEN
        RAISE NOTICE '[PASS][3d] non-member rejected (insufficient_privilege); beta booth still active';
    ELSE
        RAISE EXCEPTION '[FAIL][3d] denied=% still_active=% (want t,t)', v_denied, v_still_active;
    END IF;
END $$;

-- =========================================================================
-- [4] settlement-exclusion (ADR-026 §5): no accrual; fee_cleared intact.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_before INT; v_after INT; v_cleared BOOLEAN;
BEGIN
    v_before := current_setting('s077.ledger_before')::int;
    SELECT count(*) INTO v_after FROM public.commission_debt_ledger
     WHERE vendor_company_id = current_setting('s077.company_alpha')::uuid;
    SELECT fee_cleared INTO v_cleared FROM public.vendor_company
     WHERE id = current_setting('s077.company_alpha')::uuid;
    IF v_before = 0 AND v_after = 0 AND v_cleared THEN
        RAISE NOTICE '[PASS][4] settlement-exclusion holds: commission_debt_ledger untouched (0), fee_cleared true';
    ELSE
        RAISE EXCEPTION '[FAIL][4] ledger %->% fee_cleared=% (want 0,0,true)', v_before, v_after, v_cleared;
    END IF;
END $$;

-- =========================================================================
-- [5] Effective ACL (live has_function_privilege — not trusted from DDL text).
-- =========================================================================
RESET ROLE;
DO $$
BEGIN
    IF     has_function_privilege('authenticated', 'public.my_vendor_booths()', 'EXECUTE')
       AND NOT has_function_privilege('anon', 'public.my_vendor_booths()', 'EXECUTE')
       AND has_function_privilege('authenticated', 'public.deactivate_menu_template(uuid)', 'EXECUTE')
       AND NOT has_function_privilege('anon', 'public.deactivate_menu_template(uuid)', 'EXECUTE')
       AND has_function_privilege('authenticated', 'public.get_vendor_company(uuid)', 'EXECUTE')
       AND NOT has_function_privilege('anon', 'public.get_vendor_company(uuid)', 'EXECUTE') THEN
        RAISE NOTICE '[PASS][5] ACL: all three GRANTed to authenticated, REVOKEd from anon';
    ELSE
        RAISE EXCEPTION '[FAIL][5] effective ACL wrong on one of the three functions';
    END IF;
END $$;

RESET ROLE;
DO $$ BEGIN RAISE NOTICE '[S077] all assertions passed — vendor booths read/delete backend verified'; END $$;

ROLLBACK;
