-- =====================================================================
-- S018 (vendor-menu-templates) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S022 (vendor-menu-templates, "Vendor Session E").
-- Suite FILE number: s018 is the next free SQL suite (s004-s017 taken). NOTE:
--   supabase/tests/s018_concurrency/ is a *bash* concurrency suite DIRECTORY
--   (S021) — this SQL file's distinct name avoids the collision.
--
-- Scope (migrations under test):
--   20260708100000_vendor_menu_templates.sql
--     (menu_template, vendor_menu_item, vendor_event_menu; RLS + grants on all 3)
--   20260708100001_fn_vendor_menu_templates.sql
--     (save_menu_template, import_menu_template)
--
-- Design authority: DESIGN_Vendor_Marketplace.md §5 / §7 SESSION E.
--   CONCEPT_In_Event_Vendor_Marketplace.md Ch 3D (versioned, reusable menus;
--   "the library template is never mutated by an import") / Ch 7 (durable vs
--   ephemeral split). Vol 05 (Temporal Truth). Vol 14 Ch15 (event registry).
--   Plan-gate ruling (founder, 2026-07-08): import writes an immutable
--   point-in-time (vendor_team_id, gathering_id) snapshot — option (A).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so
-- a broken invariant aborts the run non-zero.
--
-- Assertions:
--   [1] save_menu_template authors a versioned template + items: version=1,
--       active=true, its items are stored, exactly one MenuTemplateSaved event.
--   [2] Re-save of the same (company, name) bumps to version=2 (active), marks
--       v1 active=false but PRESERVES it and its items (history — Ch 3D
--       rollback); exactly two MenuTemplateSaved events for the name.
--   [3] import_menu_template produces the ruled-on target: one vendor_event_menu
--       snapshot for (team, gathering), items frozen from the imported version,
--       source_template_version pinned, exactly one MenuTemplateImported — AND
--       the library template + its items are UNCHANGED (Ch 3D core promise).
--   [4] Re-import supersedes-by-replace: still exactly one snapshot row for the
--       (team, gathering); its source version + items follow the latest import;
--       two MenuTemplateImported events total.
--   [5] RLS: owner sees it; a TEAM MEMBER (non-owner) sees it; a different
--       company sees ZERO; anon sees zero rows on all three tables.
--   [6] Direct-write denial: authenticated INSERT into menu_template /
--       vendor_menu_item / vendor_event_menu all denied (42501) — writes only
--       via the RPCs (closes the Supabase auto-grant trap on all three).
--   [7] Membership + ownership guards: save for a non-member company denied;
--       import by a non-member denied; import of ANOTHER company's template
--       denied (a vendor can only import their own company's menu).
--   [8] Input teeth: save with empty items and save with a negative price both
--       reject (check_violation) — proves the validation has teeth.
--   [9] anon cannot EXECUTE save_menu_template / import_menu_template.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0018)
--   Owner Alpha : owns vendor_company Alpha + team Alpha (the menu author).
--   Member Mia  : a MEMBER of team Alpha, not the owner (team-visibility RLS).
--   Owner Beta  : owns vendor_company Beta (cross-company RLS + ownership guard).
--   Unrelated X : no vendor relationship (membership-guard negative).
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018'),  -- owner alpha
    ('cccccccc-cccc-cccc-cccc-cccccccc0018'),  -- member mia
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0018'),  -- owner beta
    ('dddddddd-dddd-dddd-dddd-dddddddd0018');  -- unrelated x

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111110018','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018','Owner Alpha S018','+256700000181',true),
    ('33333333-3333-3333-3333-333333330018','cccccccc-cccc-cccc-cccc-cccccccc0018','Member Mia S018','+256700000183',true),
    ('22222222-2222-2222-2222-222222220018','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0018','Owner Beta S018','+256700000182',true),
    ('44444444-4444-4444-4444-444444440018','dddddddd-dddd-dddd-dddd-dddddddd0018','Unrelated X S018','+256700000184',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c1800000-0000-0000-0000-0000000000cc','Kampala S018','kampala-s018',true);

-- One gathering to import into (organiser is immaterial to menu import).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('61800000-0000-0000-0000-000000000001','c1800000-0000-0000-0000-0000000000cc','11111111-1111-1111-1111-111111110018',
     'S018 G1', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL);

-- Companies + teams via the S011 RPCs (the real write path).
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID;
BEGIN
    v_company := public.create_vendor_company('Alpha Vendor Co S018', NULL, NULL);
    PERFORM set_config('s018.company_alpha', v_company::text, true);
    v_team := public.create_vendor_team(v_company, 'Alpha Crew S018');
    PERFORM set_config('s018.team_alpha', v_team::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID;
BEGIN
    v_company := public.create_vendor_company('Beta Vendor Co S018', NULL, NULL);
    PERFORM set_config('s018.company_beta', v_company::text, true);
    v_team := public.create_vendor_team(v_company, 'Beta Crew S018');
    PERFORM set_config('s018.team_beta', v_team::text, true);
END $$;

-- Add Member Mia to team Alpha (no add-member RPC yet — direct insert as
-- superuser, exactly the seam S011 left open; makes her a team member so the
-- owner-or-team RLS helper resolves Alpha's company for her).
RESET ROLE;
INSERT INTO public.vendor_team_member (vendor_team_id, person_id)
VALUES (current_setting('s018.team_alpha')::uuid, '33333333-3333-3333-3333-333333330018');

-- Beta authors its OWN template (used only by the [7c] ownership guard).
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_ver INT;
BEGIN
    SELECT template_id, version INTO v_tid, v_ver
      FROM public.save_menu_template(
        current_setting('s018.company_beta')::uuid,
        'Beta Menu S018',
        '[{"name":"Beta Item","price_ugx":3000}]'::jsonb);
    PERFORM set_config('s018.beta_template', v_tid::text, true);
END $$;

-- =========================================================================
-- [1] save v1 — versioned template + items + one MenuTemplateSaved.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_ver INT;
BEGIN
    SELECT template_id, version INTO v_tid, v_ver
      FROM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid,
        'Rooftop Menu S018',
        '[{"name":"Skewers","price_ugx":8000,"sort_order":1},
          {"name":"Soda","price_ugx":2000,"sort_order":2}]'::jsonb);
    PERFORM set_config('s018.tmpl_v1', v_tid::text, true);
    IF v_ver <> 1 THEN
        RAISE EXCEPTION '[FAIL][1] first save returned version % (want 1)', v_ver;
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE
    v_tid UUID := current_setting('s018.tmpl_v1')::uuid;
    v_ver INT; v_active BOOLEAN; v_company UUID; v_items INT; v_events INT;
BEGIN
    SELECT mt.version, mt.active, mt.vendor_company_id
      INTO v_ver, v_active, v_company
      FROM public.menu_template mt WHERE mt.id = v_tid;
    SELECT count(*) INTO v_items FROM public.vendor_menu_item WHERE menu_template_id = v_tid;
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'MenuTemplateSaved' AND aggregate_id = v_tid;

    IF v_ver = 1 AND v_active AND v_company = current_setting('s018.company_alpha')::uuid
       AND v_items = 2 AND v_events = 1 THEN
        RAISE NOTICE '[PASS][1] save v1: version=1 active, 2 items, exactly 1 MenuTemplateSaved';
    ELSE
        RAISE EXCEPTION '[FAIL][1] ver=% active=% company_ok=% items=% events=% (want 1,t,t,2,1)',
            v_ver, v_active, (v_company = current_setting('s018.company_alpha')::uuid), v_items, v_events;
    END IF;
END $$;

-- =========================================================================
-- [2] re-save -> v2 active; v1 preserved but inactive; history intact.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_ver INT;
BEGIN
    SELECT template_id, version INTO v_tid, v_ver
      FROM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid,
        'Rooftop Menu S018',
        '[{"name":"Skewers","price_ugx":9000,"sort_order":1},
          {"name":"Soda","price_ugx":2000,"sort_order":2},
          {"name":"Water","price_ugx":1500,"sort_order":3}]'::jsonb);
    PERFORM set_config('s018.tmpl_v2', v_tid::text, true);
    IF v_ver <> 2 THEN
        RAISE EXCEPTION '[FAIL][2] re-save returned version % (want 2)', v_ver;
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE
    v_v1 UUID := current_setting('s018.tmpl_v1')::uuid;
    v_v2 UUID := current_setting('s018.tmpl_v2')::uuid;
    v_v1_active BOOLEAN; v_v2_active BOOLEAN;
    v_v1_items INT; v_v2_items INT; v_active_cnt INT; v_events INT;
BEGIN
    SELECT mt.active INTO v_v1_active FROM public.menu_template mt WHERE mt.id = v_v1;
    SELECT mt.active INTO v_v2_active FROM public.menu_template mt WHERE mt.id = v_v2;
    SELECT count(*) INTO v_v1_items FROM public.vendor_menu_item WHERE menu_template_id = v_v1;
    SELECT count(*) INTO v_v2_items FROM public.vendor_menu_item WHERE menu_template_id = v_v2;
    -- exactly one ACTIVE version of this named menu on Alpha's library
    SELECT count(*) INTO v_active_cnt FROM public.menu_template mt
     WHERE mt.vendor_company_id = current_setting('s018.company_alpha')::uuid
       AND mt.name = 'Rooftop Menu S018' AND mt.active;
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'MenuTemplateSaved'
       AND payload->>'name' = 'Rooftop Menu S018'
       AND payload->>'vendor_company_id' = current_setting('s018.company_alpha');

    IF v_v1_active = false AND v_v2_active = true
       AND v_v1_items = 2 AND v_v2_items = 3
       AND v_active_cnt = 1 AND v_events = 2 THEN
        RAISE NOTICE '[PASS][2] re-save: v2 active (3 items), v1 preserved+inactive (2 items), 1 active version, 2 MenuTemplateSaved';
    ELSE
        RAISE EXCEPTION '[FAIL][2] v1_active=% v2_active=% v1_items=% v2_items=% active_cnt=% events=% (want f,t,2,3,1,2)',
            v_v1_active, v_v2_active, v_v1_items, v_v2_items, v_active_cnt, v_events;
    END IF;
END $$;

-- =========================================================================
-- [3] import v2 -> snapshot; library UNCHANGED; one MenuTemplateImported.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_em UUID;
BEGIN
    v_em := public.import_menu_template(
        current_setting('s018.tmpl_v2')::uuid,
        '61800000-0000-0000-0000-000000000001',
        current_setting('s018.team_alpha')::uuid);
    PERFORM set_config('s018.event_menu', v_em::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE
    v_em UUID := current_setting('s018.event_menu')::uuid;
    v_rows INT; v_srcver INT; v_len INT; v_skewer_price BIGINT;
    v_events INT; v_lib_items INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.vendor_event_menu
     WHERE vendor_team_id = current_setting('s018.team_alpha')::uuid
       AND gathering_id = '61800000-0000-0000-0000-000000000001';
    SELECT vem.source_template_version, jsonb_array_length(vem.items)
      INTO v_srcver, v_len
      FROM public.vendor_event_menu vem WHERE vem.id = v_em;
    -- pull the frozen Skewers price out of the snapshot
    SELECT (elem->>'price_ugx')::bigint INTO v_skewer_price
      FROM public.vendor_event_menu vem,
           jsonb_array_elements(vem.items) AS elem
     WHERE vem.id = v_em AND elem->>'name' = 'Skewers';
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'MenuTemplateImported' AND aggregate_id = v_em;
    -- library template v2 must be untouched (Ch 3D core promise)
    SELECT count(*) INTO v_lib_items FROM public.vendor_menu_item
     WHERE menu_template_id = current_setting('s018.tmpl_v2')::uuid;

    IF v_rows = 1 AND v_srcver = 2 AND v_len = 3 AND v_skewer_price = 9000
       AND v_events = 1 AND v_lib_items = 3 THEN
        RAISE NOTICE '[PASS][3] import v2: 1 snapshot (v2, 3 frozen items, Skewers=9000), 1 MenuTemplateImported, library untouched';
    ELSE
        RAISE EXCEPTION '[FAIL][3] rows=% srcver=% len=% skewer=% events=% lib_items=% (want 1,2,3,9000,1,3)',
            v_rows, v_srcver, v_len, v_skewer_price, v_events, v_lib_items;
    END IF;
END $$;

-- =========================================================================
-- [4] re-import v1 -> supersede-by-replace (still one row; follows v1).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_em UUID;
BEGIN
    v_em := public.import_menu_template(
        current_setting('s018.tmpl_v1')::uuid,   -- import the OLDER version
        '61800000-0000-0000-0000-000000000001',
        current_setting('s018.team_alpha')::uuid);
    PERFORM set_config('s018.event_menu2', v_em::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_rows INT; v_srcver INT; v_len INT; v_events INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.vendor_event_menu
     WHERE vendor_team_id = current_setting('s018.team_alpha')::uuid
       AND gathering_id = '61800000-0000-0000-0000-000000000001';
    SELECT vem.source_template_version, jsonb_array_length(vem.items)
      INTO v_srcver, v_len
      FROM public.vendor_event_menu vem
     WHERE vem.vendor_team_id = current_setting('s018.team_alpha')::uuid
       AND vem.gathering_id = '61800000-0000-0000-0000-000000000001';
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'MenuTemplateImported'
       AND payload->>'vendor_team_id' = current_setting('s018.team_alpha')
       AND payload->>'gathering_id' = '61800000-0000-0000-0000-000000000001';

    IF v_rows = 1 AND v_srcver = 1 AND v_len = 2 AND v_events = 2 THEN
        RAISE NOTICE '[PASS][4] re-import: still ONE snapshot, now v1 (2 items); 2 MenuTemplateImported total (replace, not append)';
    ELSE
        RAISE EXCEPTION '[FAIL][4] rows=% srcver=% len=% events=% (want 1,1,2,2)',
            v_rows, v_srcver, v_len, v_events;
    END IF;
END $$;

-- =========================================================================
-- [5] RLS: owner + team member see it; other company sees zero; anon zero.
-- =========================================================================
-- [5a] Owner Alpha
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_t INT; v_i INT; v_e INT;
BEGIN
    SELECT count(*) INTO v_t FROM public.menu_template
     WHERE vendor_company_id = current_setting('s018.company_alpha')::uuid;
    SELECT count(*) INTO v_i FROM public.vendor_menu_item;
    SELECT count(*) INTO v_e FROM public.vendor_event_menu
     WHERE vendor_team_id = current_setting('s018.team_alpha')::uuid;
    IF v_t >= 2 AND v_i >= 5 AND v_e = 1 THEN
        RAISE NOTICE '[PASS][5a] owner sees own templates(%), items(%), event menu(%)', v_t, v_i, v_e;
    ELSE
        RAISE EXCEPTION '[FAIL][5a] owner t=% i=% e=% (want >=2,>=5,1)', v_t, v_i, v_e;
    END IF;
END $$;

-- [5b] Member Mia (team member, not owner) — team-visible
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_t INT; v_e INT;
BEGIN
    SELECT count(*) INTO v_t FROM public.menu_template
     WHERE vendor_company_id = current_setting('s018.company_alpha')::uuid;
    SELECT count(*) INTO v_e FROM public.vendor_event_menu
     WHERE vendor_team_id = current_setting('s018.team_alpha')::uuid;
    IF v_t >= 2 AND v_e = 1 THEN
        RAISE NOTICE '[PASS][5b] team member (non-owner) sees the company templates(%) + event menu(%)', v_t, v_e;
    ELSE
        RAISE EXCEPTION '[FAIL][5b] member t=% e=% (want >=2,1) — team-visibility RLS broken', v_t, v_e;
    END IF;
END $$;

-- [5c] Owner Beta sees ZERO of Alpha's menu data
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_t INT; v_i INT; v_e INT;
BEGIN
    SELECT count(*) INTO v_t FROM public.menu_template
     WHERE vendor_company_id = current_setting('s018.company_alpha')::uuid;
    SELECT count(*) INTO v_i FROM public.vendor_menu_item
     WHERE menu_template_id IN (current_setting('s018.tmpl_v1')::uuid, current_setting('s018.tmpl_v2')::uuid);
    SELECT count(*) INTO v_e FROM public.vendor_event_menu
     WHERE vendor_team_id = current_setting('s018.team_alpha')::uuid;
    IF v_t = 0 AND v_i = 0 AND v_e = 0 THEN
        RAISE NOTICE '[PASS][5c] Beta sees ZERO of Alpha''s templates/items/event menus (cross-company non-exposure)';
    ELSE
        RAISE EXCEPTION '[FAIL][5c] Beta saw t=% i=% e=% of Alpha (want 0,0,0 — RLS leak)', v_t, v_i, v_e;
    END IF;
END $$;

-- [5d] anon sees zero rows on all three tables
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_t INT; v_i INT; v_e INT;
BEGIN
    SELECT count(*) INTO v_t FROM public.menu_template;
    SELECT count(*) INTO v_i FROM public.vendor_menu_item;
    SELECT count(*) INTO v_e FROM public.vendor_event_menu;
    IF v_t = 0 AND v_i = 0 AND v_e = 0 THEN
        RAISE NOTICE '[PASS][5d] anon reads see ZERO rows on all three tables (RLS backstop)';
    ELSE
        RAISE EXCEPTION '[FAIL][5d] anon saw t=% i=% e=% (want 0,0,0 — RLS leak)', v_t, v_i, v_e;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    -- Clean-apply truth: no migration grants anon SELECT on the menu tables
    -- (the auto-grant trap is EXECUTE-on-functions, not SELECT-on-tables).
    -- Denied at the privilege level is STRONGER than the RLS-returns-0 backstop.
    RAISE NOTICE '[PASS][5d] anon denied on the menu tables at the privilege level (no SELECT grant)';
END $$;

-- =========================================================================
-- [6] Direct-write denial on all three tables (must use the RPCs).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    INSERT INTO public.menu_template (vendor_company_id, name)
    VALUES (current_setting('s018.company_alpha')::uuid, 'Sneaky S018');
    RAISE EXCEPTION '[FAIL][6a] authenticated INSERT into menu_template SUCCEEDED';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6a] menu_template direct write denied';
END $$;

DO $$
BEGIN
    INSERT INTO public.vendor_menu_item (menu_template_id, name, price_ugx)
    VALUES (current_setting('s018.tmpl_v2')::uuid, 'Sneaky Item', 1);
    RAISE EXCEPTION '[FAIL][6b] authenticated INSERT into vendor_menu_item SUCCEEDED';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6b] vendor_menu_item direct write denied';
END $$;

DO $$
BEGIN
    INSERT INTO public.vendor_event_menu
        (vendor_team_id, gathering_id, source_template_id, source_template_version, items, imported_by_person_id)
    VALUES (current_setting('s018.team_alpha')::uuid,'61800000-0000-0000-0000-000000000001',
            current_setting('s018.tmpl_v2')::uuid, 2, '[]'::jsonb, '11111111-1111-1111-1111-111111110018');
    RAISE EXCEPTION '[FAIL][6c] authenticated INSERT into vendor_event_menu SUCCEEDED';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6c] vendor_event_menu direct write denied';
END $$;

-- =========================================================================
-- [7] Membership + ownership guards.
-- =========================================================================
-- [7a] save for a non-member company
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0018';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid, 'X Menu',
        '[{"name":"x","price_ugx":1}]'::jsonb);
    RAISE EXCEPTION '[FAIL][7a] non-member saved a menu for a company they don''t belong to';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][7a] save_menu_template membership guard holds (insufficient_privilege)';
END $$;

-- [7b] import by a non-member (X imports Alpha's template for Alpha's team)
DO $$
BEGIN
    PERFORM public.import_menu_template(
        current_setting('s018.tmpl_v2')::uuid,
        '61800000-0000-0000-0000-000000000001',
        current_setting('s018.team_alpha')::uuid);
    RAISE EXCEPTION '[FAIL][7b] non-member imported for a team they don''t belong to';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][7b] import_menu_template membership guard holds (insufficient_privilege)';
END $$;

-- [7c] ownership guard: Beta imports ALPHA's template for BETA's own team
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0018';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.import_menu_template(
        current_setting('s018.tmpl_v2')::uuid,       -- Alpha's template
        '61800000-0000-0000-0000-000000000001',
        current_setting('s018.team_beta')::uuid);    -- Beta's own team
    RAISE EXCEPTION '[FAIL][7c] Beta imported ALPHA''s template (cross-company menu theft)';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][7c] import ownership guard holds: cannot import another company''s template';
END $$;

-- =========================================================================
-- [8] Input teeth: empty items and negative price both reject.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid, 'Empty S018', '[]'::jsonb);
    RAISE EXCEPTION '[FAIL][8a] save with empty items SUCCEEDED';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE '[PASS][8a] empty item list rejected (check_violation)';
END $$;

DO $$
BEGIN
    PERFORM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid, 'NegPrice S018',
        '[{"name":"Bad","price_ugx":-500}]'::jsonb);
    RAISE EXCEPTION '[FAIL][8b] save with a negative price SUCCEEDED';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE '[PASS][8b] negative price rejected (check_violation)';
END $$;

-- =========================================================================
-- [9] anon cannot EXECUTE either RPC.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid, 'Anon', '[{"name":"a","price_ugx":1}]'::jsonb);
    RAISE EXCEPTION '[FAIL][9a] anon EXECUTEd save_menu_template';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][9a] anon cannot EXECUTE save_menu_template';
END $$;

DO $$
BEGIN
    PERFORM public.import_menu_template(
        current_setting('s018.tmpl_v2')::uuid,
        '61800000-0000-0000-0000-000000000001',
        current_setting('s018.team_alpha')::uuid);
    RAISE EXCEPTION '[FAIL][9b] anon EXECUTEd import_menu_template';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][9b] anon cannot EXECUTE import_menu_template';
END $$;

-- =========================================================================
-- [10-13] RS022-F1 size caps — the snapshot vendor_feed() reads must stay a
--   cheap attendee-hot-path blob (Africa-first). Storage-layer CHECK bounds
--   (20260708100002): items <= 200, item name <= 120, category <= 60,
--   price <= 100,000,000. (S023 pre-work.)
-- =========================================================================

-- [10] a 201-item menu SAVES (no per-row bound) but cannot be IMPORTED — the
--      vendor_event_menu items-count CHECK is the hot-path bound.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_big JSONB; v_tid UUID;
BEGIN
    SELECT jsonb_agg(jsonb_build_object('name', 'Item ' || g, 'price_ugx', 1000))
      INTO v_big FROM generate_series(1, 201) g;
    SELECT template_id INTO v_tid
      FROM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid, 'Oversize Menu S018', v_big);
    BEGIN
        PERFORM public.import_menu_template(
            v_tid, '61800000-0000-0000-0000-000000000001',
            current_setting('s018.team_alpha')::uuid);
        RAISE EXCEPTION '[FAIL][10] a 201-item snapshot imported (RS022-F1 not closed)';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][10] 201-item import rejected by vendor_event_menu_items_count_chk (snapshot capped at 200)';
    END;
END $$;

-- [11] exactly 200 imports cleanly (ceiling, not off-by-one).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_items JSONB; v_tid UUID; v_emid UUID; v_n INT;
BEGIN
    SELECT jsonb_agg(jsonb_build_object('name', 'Item ' || g, 'price_ugx', 1000))
      INTO v_items FROM generate_series(1, 200) g;
    SELECT template_id INTO v_tid
      FROM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid, 'Exactly200 Menu S018', v_items);
    v_emid := public.import_menu_template(
        v_tid, '61800000-0000-0000-0000-000000000001',
        current_setting('s018.team_alpha')::uuid);
    SELECT jsonb_array_length(items) INTO v_n FROM public.vendor_event_menu WHERE id = v_emid;
    IF v_n <> 200 THEN
        RAISE EXCEPTION '[FAIL][11] 200-item snapshot has % items (want 200)', v_n;
    END IF;
    RAISE NOTICE '[PASS][11] 200-item menu imports cleanly (boundary ok)';
END $$;

-- [12] over-length item name rejected at save.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid, 'Longname Menu S018',
        jsonb_build_array(jsonb_build_object('name', repeat('x', 121), 'price_ugx', 1000)));
    RAISE EXCEPTION '[FAIL][12] a 121-char item name was accepted';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE '[PASS][12] over-length item name rejected (vendor_menu_item_name_len_chk)';
END $$;

-- [13] display price above the sanity ceiling rejected.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0018';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.save_menu_template(
        current_setting('s018.company_alpha')::uuid, 'Overpriced Menu S018',
        jsonb_build_array(jsonb_build_object('name', 'Gold Skewer', 'price_ugx', 100000001)));
    RAISE EXCEPTION '[FAIL][13] a price above the ceiling was accepted';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE '[PASS][13] over-ceiling price rejected (vendor_menu_item_price_ceiling_chk)';
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S018] all assertions passed — durable vendor menu library (save/version/import + RLS + RS022-F1 size caps) verified';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S018 suite complete (transaction rolled back; no test data persisted) ---'
