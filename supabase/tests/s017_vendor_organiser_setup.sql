-- =====================================================================
-- S017 (vendor-organiser-setup) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S020 (vendor-organiser-setup, "Vendor Session D").
-- Suite number: s017 is the next free suite (S011-S019 touched s004-s016).
--
-- Scope (migrations under test):
--   20260706100000_vendor_organiser_setup.sql
--     (vendor_category, vendor_credential_fee, vendor_terms_template,
--      vendor_terms_acceptance, gathering_tier.vendor_category_id crosswalk,
--      RLS + grants on all four tables)
--   20260706100001_fn_vendor_organiser_setup.sql
--     (save_vendor_terms_template, accept_vendor_terms,
--      register_vendor_credential)
--
-- Design authority: DESIGN_Vendor_Marketplace.md §1/§4/§5/§7 SESSION D.
--   CONCEPT_In_Event_Vendor_Marketplace.md Ch 3F/3G/3H/7/9. Vol 14 Ch1/Ch11/Ch15.
--   docs/session-reviews/S018_review.md (R018-F1).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure
-- so a broken invariant aborts the run non-zero.
--
-- Assertions:
--   [1] End-to-end issuance: organiser authors terms (RPC) -> vendor accepts
--       (RPC, exactly one VendorTermsAccepted event + one acceptance row) ->
--       register_vendor_credential() wraps initiate_ticket_purchase(): the
--       ticket is PAYMENT_PENDING, ticket_type='vendor', vendor_team_id set,
--       provenance_origin='purchase' (Route A), price = the vendor tier price,
--       exactly one PaymentIntentCreated with the returned tx_ref. This is
--       ticket.vendor_team_id becoming real at issuance for the first time
--       outside a test.
--   [2] Terms-not-accepted -> register rejects (check_violation); no ticket.
--   [3] Not-a-vendor-tier (attendee tier, vendor_category_id NULL) -> register
--       rejects (check_violation); no ticket (organiser gate).
--   [4] Company locked (fee_cleared flipped false by a DIRECT ledger accrual,
--       S018 pattern) -> register rejects (check_violation); no ticket AND no
--       new ledger row written by register (plan-gate item 1: read the lock,
--       never accrue).
--   [5] No double-issue: a second register for the same (team, gathering)
--       while a credential is non-terminal -> rejects (unique_violation); the
--       reject happens BEFORE any capacity reservation (tickets_sold unchanged).
--   [6] Grant hygiene + RLS on the four tables: authenticated may SELECT active
--       reference data but may NOT write vendor_category / vendor_credential_fee
--       / vendor_terms_template / vendor_terms_acceptance directly; a company
--       sees its own acceptance, a different company sees zero.
--   [7] accept_vendor_terms membership guard: an unrelated Person cannot accept
--       terms for a company they don't belong to (insufficient_privilege).
--   [8] Rate-limit propagation (inherited from initiate_ticket_purchase, S010):
--       a single Person acquiring vendor spots rapidly is throttled at the 6th
--       (ZK429) — intended, documented behaviour, not a defect.
--   [9] Organiser-binding: a vendor authoring their OWN template cannot accept
--       it for the organiser's gathering (check_violation) — closes the
--       self-authored-terms bypass (zuka-security F1 / zuka-backend C1).
--   [10] register_vendor_credential membership guard: a non-member (Beta owner)
--        cannot register onto another company's team (insufficient_privilege).
--   [11] vendor_terms_acceptance append-only BY GRANT: authenticated UPDATE and
--        DELETE both denied (42501) — the immutability claim's negative tests.
--   [12] anon lockout: anon sees 0 rows on all four tables (RLS backstop) and
--        cannot EXECUTE register_vendor_credential.
--   [13] accept_vendor_terms rejects an INACTIVE (superseded) template
--        (check_violation, Ch 3F).
--   (Groups [10]-[13] added by the zuka-tester gate; [9] by the build.)
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0017)
--   organiser: creates the gathering + authors the terms template
--   Owner Alpha: owns vendor_company Alpha + vendor_team Alpha (the acquirer)
--   Owner Beta:  owns vendor_company Beta  (cross-company RLS)
--   Unrelated X: no vendor relationship (membership-guard negative)
--   Owner Ray:   owns vendor_company Ray + 6 teams (rate-limit test)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('a17a0000-0000-0000-0000-00000000000a'), -- organiser
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017'),  -- owner alpha
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0017'),  -- owner beta
    ('dddddddd-dddd-dddd-dddd-dddddddd0017'),  -- unrelated x
    ('eeeeeeee-eeee-eeee-eeee-eeeeeeee0017');  -- owner ray (rate-limit)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a1700000-0000-0000-0000-0000000000aa','a17a0000-0000-0000-0000-00000000000a','Organiser S017','+256700000170',true),
    ('11111111-1111-1111-1111-111111110017','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017','Owner Alpha S017','+256700000171',true),
    ('22222222-2222-2222-2222-222222220017','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0017','Owner Beta S017','+256700000172',true),
    ('44444444-4444-4444-4444-444444440017','dddddddd-dddd-dddd-dddd-dddddddd0017','Unrelated X S017','+256700000174',true),
    ('55555555-5555-5555-5555-555555550017','eeeeeeee-eeee-eeee-eeee-eeeeeeee0017','Owner Ray S017','+256700000175',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c1700000-0000-0000-0000-0000000000cc','Kampala S017','kampala-s017',true);

-- G1: LIVE, discoverable — everything registers against it.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('61700000-0000-0000-0000-000000000001','c1700000-0000-0000-0000-0000000000cc','a1700000-0000-0000-0000-0000000000aa',
     'S017 G1', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL);

-- Platform reference data (direct INSERT as superuser — no client write path).
INSERT INTO public.vendor_category (id, name, trackability_level, sort_order)
VALUES ('ca170000-0000-0000-0000-0000000000f0','Food S017','fully',1);

INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES ('ca170000-0000-0000-0000-0000000000f0','fully',100000);

-- Vendor tier (crosswalk set) + an attendee tier (crosswalk NULL) on G1.
INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active, vendor_category_id)
VALUES
    ('7e170000-0000-0000-0000-0000000000d1','61700000-0000-0000-0000-000000000001','Food Pitch S017',100000,4,true,'ca170000-0000-0000-0000-0000000000f0'),
    ('7e170000-0000-0000-0000-0000000000d2','61700000-0000-0000-0000-000000000001','General S017',5000,100,true,NULL);

-- Vendor companies + teams via the S011 RPCs (fee_cleared DEFAULT true set as
-- production sets it).
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID;
BEGIN
    v_company := public.create_vendor_company('Alpha Vendor Co S017', NULL, NULL);
    PERFORM set_config('s017.company_alpha', v_company::text, true);
    v_team := public.create_vendor_team(v_company, 'Alpha Crew S017');
    PERFORM set_config('s017.team_alpha', v_team::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID;
BEGIN
    v_company := public.create_vendor_company('Beta Vendor Co S017', NULL, NULL);
    PERFORM set_config('s017.company_beta', v_company::text, true);
    v_team := public.create_vendor_team(v_company, 'Beta Crew S017');
    PERFORM set_config('s017.team_beta', v_team::text, true);
END $$;

-- Organiser authors a reusable terms template (RPC — proves the write path).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a17a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_ver INT;
BEGIN
    SELECT template_id, version INTO v_tid, v_ver
      FROM public.save_vendor_terms_template('You bring your own power; pitch fee non-refundable; Zuka commission applies. S017');
    PERFORM set_config('s017.template', v_tid::text, true);
    PERFORM set_config('s017.template_ver', v_ver::text, true);
END $$;

-- =========================================================================
-- [1] End-to-end issuance.
-- =========================================================================
-- Alpha accepts the terms for G1.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_acc UUID;
BEGIN
    v_acc := public.accept_vendor_terms(
        current_setting('s017.company_alpha')::uuid,
        '61700000-0000-0000-0000-000000000001',
        current_setting('s017.template')::uuid);
    PERFORM set_config('s017.acc_alpha', v_acc::text, true);
END $$;

-- Alpha registers the vendor credential.
DO $$
DECLARE v_ticket UUID; v_ref TEXT; v_amt BIGINT; v_tx TEXT; v_team UUID;
BEGIN
    SELECT ticket_id, ticket_ref, amount_ugx, tx_ref, vendor_team_id
      INTO v_ticket, v_ref, v_amt, v_tx, v_team
      FROM public.register_vendor_credential(
             '61700000-0000-0000-0000-000000000001',
             '7e170000-0000-0000-0000-0000000000d1',
             current_setting('s017.team_alpha')::uuid,
             current_setting('s017.template')::uuid);
    PERFORM set_config('s017.t1_ticket', v_ticket::text, true);
    PERFORM set_config('s017.t1_tx', v_tx, true);
    PERFORM set_config('s017.t1_amt', v_amt::text, true);
    PERFORM set_config('s017.t1_team', v_team::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE
    v_ticket UUID := current_setting('s017.t1_ticket')::uuid;
    v_type TEXT; v_status TEXT; v_prov TEXT; v_price BIGINT; v_vteam UUID; v_tx_attr TEXT;
    v_accepted_cnt INT; v_pic_cnt INT;
BEGIN
    SELECT ticket_type, status, provenance_origin, price_ugx, vendor_team_id, attributes->>'tx_ref'
      INTO v_type, v_status, v_prov, v_price, v_vteam, v_tx_attr
      FROM public.ticket WHERE id = v_ticket;

    SELECT count(*) INTO v_accepted_cnt FROM public.domain_events
     WHERE event_type = 'VendorTermsAccepted'
       AND payload->>'acceptance_id' = current_setting('s017.acc_alpha');

    SELECT count(*) INTO v_pic_cnt FROM public.domain_events
     WHERE event_type = 'PaymentIntentCreated'
       AND payload->>'ticket_id' = v_ticket::text;

    IF v_type = 'vendor'
       AND v_status = 'PAYMENT_PENDING'
       AND v_prov = 'purchase'
       AND v_price = 100000
       AND v_vteam = current_setting('s017.team_alpha')::uuid
       AND v_tx_attr = current_setting('s017.t1_tx')
       AND current_setting('s017.t1_amt') = '100000'
       AND v_accepted_cnt = 1
       AND v_pic_cnt = 1
    THEN
        RAISE NOTICE '[PASS][1] end-to-end: vendor credential PAYMENT_PENDING, vendor_team_id set, price 100000, 1 VendorTermsAccepted, 1 PaymentIntentCreated, tx_ref matches';
    ELSE
        RAISE EXCEPTION '[FAIL][1] type=% status=% prov=% price=% vteam=% tx_match=% amt=% accepted=% pic=%',
            v_type, v_status, v_prov, v_price, v_vteam, (v_tx_attr = current_setting('s017.t1_tx')),
            current_setting('s017.t1_amt'), v_accepted_cnt, v_pic_cnt;
    END IF;
END $$;

-- =========================================================================
-- [2] Terms-not-accepted -> reject, no ticket. Beta never accepted for G1.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_before INT; v_after INT;
BEGIN
    SELECT count(*) INTO v_before FROM public.ticket
     WHERE vendor_team_id = current_setting('s017.team_beta')::uuid;
    BEGIN
        PERFORM public.register_vendor_credential(
            '61700000-0000-0000-0000-000000000001',
            '7e170000-0000-0000-0000-0000000000d1',
            current_setting('s017.team_beta')::uuid,
            current_setting('s017.template')::uuid);
        RAISE EXCEPTION '[FAIL][2] register SUCCEEDED with no prior terms acceptance';
    EXCEPTION
        WHEN check_violation THEN NULL;  -- expected
    END;
    RESET ROLE;
    SELECT count(*) INTO v_after FROM public.ticket
     WHERE vendor_team_id = current_setting('s017.team_beta')::uuid;
    IF v_before = 0 AND v_after = 0 THEN
        RAISE NOTICE '[PASS][2] terms-not-accepted rejected (check_violation), no ticket created';
    ELSE
        RAISE EXCEPTION '[FAIL][2] ticket rows before=% after=% (want 0,0)', v_before, v_after;
    END IF;
END $$;

-- =========================================================================
-- [3] Not-a-vendor-tier (attendee tier d2, vendor_category_id NULL) -> reject.
--     Alpha already accepted terms, so this isolates the organiser gate.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sold_before INT; v_sold_after INT;
BEGIN
    SELECT tickets_sold INTO v_sold_before FROM public.gathering_tier
     WHERE id = '7e170000-0000-0000-0000-0000000000d2';
    BEGIN
        PERFORM public.register_vendor_credential(
            '61700000-0000-0000-0000-000000000001',
            '7e170000-0000-0000-0000-0000000000d2',   -- attendee tier
            current_setting('s017.team_alpha')::uuid,
            current_setting('s017.template')::uuid);
        RAISE EXCEPTION '[FAIL][3] register SUCCEEDED against a non-vendor tier';
    EXCEPTION
        WHEN check_violation THEN NULL;  -- expected
    END;
    RESET ROLE;
    SELECT tickets_sold INTO v_sold_after FROM public.gathering_tier
     WHERE id = '7e170000-0000-0000-0000-0000000000d2';
    IF v_sold_before = v_sold_after THEN
        RAISE NOTICE '[PASS][3] non-vendor tier rejected (check_violation), no capacity reserved';
    ELSE
        RAISE EXCEPTION '[FAIL][3] attendee tier tickets_sold moved %->% (capacity was reserved!)', v_sold_before, v_sold_after;
    END IF;
END $$;

-- =========================================================================
-- [4] Company locked -> reject; register writes NO ledger row (item 1).
--     Flip Beta fee_cleared=false via a direct accrual (S018 pattern). Beta
--     accepts terms first so ONLY the lock is under test.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_acc UUID;
BEGIN
    v_acc := public.accept_vendor_terms(
        current_setting('s017.company_beta')::uuid,
        '61700000-0000-0000-0000-000000000001',
        current_setting('s017.template')::uuid);
END $$;

RESET ROLE;
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES (current_setting('s017.company_beta')::uuid, 'accrual', 75000);
-- S018 trigger flips Beta fee_cleared -> false.

SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ledger_before INT; v_ledger_after INT;
BEGIN
    SELECT count(*) INTO v_ledger_before FROM public.commission_debt_ledger
     WHERE vendor_company_id = current_setting('s017.company_beta')::uuid;
    BEGIN
        PERFORM public.register_vendor_credential(
            '61700000-0000-0000-0000-000000000001',
            '7e170000-0000-0000-0000-0000000000d1',
            current_setting('s017.team_beta')::uuid,
            current_setting('s017.template')::uuid);
        RAISE EXCEPTION '[FAIL][4] register SUCCEEDED for a locked company';
    EXCEPTION
        WHEN check_violation THEN NULL;  -- expected (lock)
    END;
    RESET ROLE;
    SELECT count(*) INTO v_ledger_after FROM public.commission_debt_ledger
     WHERE vendor_company_id = current_setting('s017.company_beta')::uuid;
    IF v_ledger_before = 1 AND v_ledger_after = 1 THEN
        RAISE NOTICE '[PASS][4] locked company rejected (check_violation); register wrote NO ledger row (item 1: read the lock, never accrue)';
    ELSE
        RAISE EXCEPTION '[FAIL][4] ledger rows before=% after=% (want 1,1 — register must not accrue)', v_ledger_before, v_ledger_after;
    END IF;
END $$;

-- =========================================================================
-- [5] No double-issue for (team, gathering). Alpha's [1] credential is still
--     PAYMENT_PENDING; a second register must reject before reserving capacity.
-- =========================================================================
-- NOTE (S026): the vendor tier's tickets_sold is read as SUPERUSER (ground truth).
-- Since S026's §6, the gathering_tier SELECT RLS hides vendor tiers from a
-- non-organiser, and Alpha (a vendor) is not the organiser — a non-organiser-role
-- read of this vendor tier returns NULL. The register attempt still runs as the real
-- authenticated Alpha.
RESET ROLE;   -- superuser baseline for the vendor tier's tickets_sold
DO $$ BEGIN
    PERFORM set_config('s017.f5_sold_before',
        (SELECT tickets_sold::text FROM public.gathering_tier
          WHERE id = '7e170000-0000-0000-0000-0000000000d1'), true);
END $$;

SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_sold_before INT := current_setting('s017.f5_sold_before')::int;
    v_sold_after INT; v_cnt_before INT; v_cnt_after INT;
BEGIN
    SELECT count(*) INTO v_cnt_before FROM public.ticket
     WHERE vendor_team_id = current_setting('s017.team_alpha')::uuid;
    BEGIN
        PERFORM public.register_vendor_credential(
            '61700000-0000-0000-0000-000000000001',
            '7e170000-0000-0000-0000-0000000000d1',
            current_setting('s017.team_alpha')::uuid,
            current_setting('s017.template')::uuid);
        RAISE EXCEPTION '[FAIL][5] second register for the same (team,gathering) SUCCEEDED';
    EXCEPTION
        WHEN unique_violation THEN NULL;  -- expected
    END;
    RESET ROLE;
    SELECT tickets_sold INTO v_sold_after FROM public.gathering_tier
     WHERE id = '7e170000-0000-0000-0000-0000000000d1';
    SELECT count(*) INTO v_cnt_after FROM public.ticket
     WHERE vendor_team_id = current_setting('s017.team_alpha')::uuid;
    IF v_sold_before = v_sold_after AND v_cnt_before = 1 AND v_cnt_after = 1 THEN
        RAISE NOTICE '[PASS][5] double-issue rejected (unique_violation) before capacity reserve; still exactly 1 Alpha credential';
    ELSE
        RAISE EXCEPTION '[FAIL][5] sold %->% alpha_tickets %->% (want no change, 1,1)',
            v_sold_before, v_sold_after, v_cnt_before, v_cnt_after;
    END IF;
END $$;

-- =========================================================================
-- [6] Grant hygiene + RLS on the four tables.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_cat INT; v_fee INT; v_tmpl INT; v_acc_own INT;
BEGIN
    -- reads: active reference data + own acceptance visible
    SELECT count(*) INTO v_cat  FROM public.vendor_category WHERE active;
    SELECT count(*) INTO v_fee  FROM public.vendor_credential_fee WHERE active;
    SELECT count(*) INTO v_tmpl FROM public.vendor_terms_template WHERE active;
    SELECT count(*) INTO v_acc_own FROM public.vendor_terms_acceptance
     WHERE vendor_company_id = current_setting('s017.company_alpha')::uuid;
    IF v_cat >= 1 AND v_fee >= 1 AND v_tmpl >= 1 AND v_acc_own = 1 THEN
        RAISE NOTICE '[PASS][6a] authenticated reads: category/fee/template active + own acceptance visible';
    ELSE
        RAISE EXCEPTION '[FAIL][6a] cat=% fee=% tmpl=% own_acc=% (want >=1,>=1,>=1,1)', v_cat, v_fee, v_tmpl, v_acc_own;
    END IF;
END $$;

-- writes must be denied on all four tables (default-deny + explicit REVOKE)
DO $$
BEGIN
    INSERT INTO public.vendor_category (name, trackability_level) VALUES ('Hack S017','fully');
    RAISE EXCEPTION '[FAIL][6b] authenticated INSERT into vendor_category SUCCEEDED';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6b] vendor_category write denied';
END $$;

DO $$
BEGIN
    INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
    VALUES ('ca170000-0000-0000-0000-0000000000f0','fully',1);
    RAISE EXCEPTION '[FAIL][6c] authenticated INSERT into vendor_credential_fee SUCCEEDED';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6c] vendor_credential_fee write denied';
END $$;

DO $$
BEGIN
    INSERT INTO public.vendor_terms_template (organiser_person_id, body)
    VALUES ('11111111-1111-1111-1111-111111110017','sneaky');
    RAISE EXCEPTION '[FAIL][6d] authenticated INSERT into vendor_terms_template SUCCEEDED (must use RPC)';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6d] vendor_terms_template direct write denied';
END $$;

DO $$
BEGIN
    INSERT INTO public.vendor_terms_acceptance
        (vendor_company_id, gathering_id, terms_template_id, terms_version, accepted_by_person_id)
    VALUES (current_setting('s017.company_alpha')::uuid,'61700000-0000-0000-0000-000000000001',
            current_setting('s017.template')::uuid,1,'11111111-1111-1111-1111-111111110017');
    RAISE EXCEPTION '[FAIL][6e] authenticated INSERT into vendor_terms_acceptance SUCCEEDED (must use RPC)';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][6e] vendor_terms_acceptance direct write denied (append-only by grant)';
END $$;

-- cross-company acceptance non-exposure: Beta sees zero of Alpha's acceptances
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.vendor_terms_acceptance
     WHERE vendor_company_id = current_setting('s017.company_alpha')::uuid;
    IF v_rows = 0 THEN
        RAISE NOTICE '[PASS][6f] Beta sees ZERO of Alpha''s acceptances (cross-company non-exposure)';
    ELSE
        RAISE EXCEPTION '[FAIL][6f] Beta saw % of Alpha''s acceptances (want 0)', v_rows;
    END IF;
END $$;

-- =========================================================================
-- [7] accept_vendor_terms membership guard: unrelated X cannot accept for Alpha.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0017';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.accept_vendor_terms(
        current_setting('s017.company_alpha')::uuid,
        '61700000-0000-0000-0000-000000000001',
        current_setting('s017.template')::uuid);
    RAISE EXCEPTION '[FAIL][7] unrelated Person accepted terms for a company they don''t belong to';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][7] accept_vendor_terms membership guard holds (insufficient_privilege)';
END $$;

-- =========================================================================
-- [8] Rate-limit propagation (S010, inherited). Ray + 6 teams, one accept,
--     one vendor tier (capacity NULL). 1-5 succeed; the 6th -> ZK429.
-- =========================================================================
RESET ROLE;
INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active, vendor_category_id)
VALUES ('7e170000-0000-0000-0000-0000000000d8','61700000-0000-0000-0000-000000000001','Rate Pitch S017',50000,NULL,true,'ca170000-0000-0000-0000-0000000000f0');

SET LOCAL "request.jwt.claim.sub" TO 'eeeeeeee-eeee-eeee-eeee-eeeeeeee0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID; v_team UUID; i INT;
BEGIN
    v_company := public.create_vendor_company('Ray Vendor Co S017', NULL, NULL);
    PERFORM set_config('s017.company_ray', v_company::text, true);
    FOR i IN 1..6 LOOP
        v_team := public.create_vendor_team(v_company, 'Ray Team '||i);
        PERFORM set_config('s017.ray_team_'||i, v_team::text, true);
    END LOOP;
    PERFORM public.accept_vendor_terms(v_company, '61700000-0000-0000-0000-000000000001',
                                       current_setting('s017.template')::uuid);
END $$;

DO $$
DECLARE i INT; v_ok INT := 0;
BEGIN
    -- First 5 acquisitions succeed (velocity limit is 5 PaymentIntentCreated
    -- per Person per 10 min).
    FOR i IN 1..5 LOOP
        PERFORM public.register_vendor_credential(
            '61700000-0000-0000-0000-000000000001',
            '7e170000-0000-0000-0000-0000000000d8',
            current_setting('s017.ray_team_'||i)::uuid,
            current_setting('s017.template')::uuid);
        v_ok := v_ok + 1;
    END LOOP;

    -- The 6th is throttled by the inherited initiate_ticket_purchase limit.
    BEGIN
        PERFORM public.register_vendor_credential(
            '61700000-0000-0000-0000-000000000001',
            '7e170000-0000-0000-0000-0000000000d8',
            current_setting('s017.ray_team_6')::uuid,
            current_setting('s017.template')::uuid);
        RAISE EXCEPTION '[FAIL][8] 6th rapid acquisition was NOT rate-limited (no ZK429)';
    EXCEPTION
        WHEN sqlstate 'ZK429' THEN
            IF v_ok = 5 THEN
                RAISE NOTICE '[PASS][8] rate-limit inherited: 5 acquisitions succeeded, 6th throttled (ZK429)';
            ELSE
                RAISE EXCEPTION '[FAIL][8] ZK429 fired but only % of first 5 succeeded', v_ok;
            END IF;
    END;
END $$;

-- =========================================================================
-- [9] Organiser-binding (zuka-security F1 / backend C1): a vendor authors
--     their OWN template and tries to accept it for the organiser's gathering
--     -> rejected. Closes the self-authored-terms bypass — a vendor cannot
--     substitute permissive terms the organiser never wrote.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_self_tmpl UUID; v_ver INT;
BEGIN
    -- Alpha (a vendor, NOT G1's organiser) authors a self-serving template.
    SELECT template_id, version INTO v_self_tmpl, v_ver
      FROM public.save_vendor_terms_template('I accept nothing and owe no fee. S017 self-authored.');
    PERFORM set_config('s017.self_tmpl', v_self_tmpl::text, true);

    BEGIN
        PERFORM public.accept_vendor_terms(
            current_setting('s017.company_alpha')::uuid,
            '61700000-0000-0000-0000-000000000001',   -- organiser = Organiser, not Alpha
            v_self_tmpl);
        RAISE EXCEPTION '[FAIL][9] vendor accepted a self-authored template for the organiser''s gathering';
    EXCEPTION
        WHEN check_violation THEN NULL;  -- expected: template organiser != gathering organiser
    END;
    RAISE NOTICE '[PASS][9] organiser-binding holds: a self-authored template cannot be accepted for the organiser''s gathering';
END $$;

-- =========================================================================
-- [10] register_vendor_credential membership guard (negative). Beta's owner
--      tries to acquire a credential for ALPHA's team. Distinct from [7] (which
--      covers accept_vendor_terms). It is an authz boundary on money +
--      provenance: a company must not issue a paid credential onto a team it
--      does not own. Membership is checked BEFORE the lock/tier/terms/dup gates,
--      so Beta hits it first (insufficient_privilege), even though Alpha's team
--      already holds a live credential from [1].
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0017';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.register_vendor_credential(
        '61700000-0000-0000-0000-000000000001',
        '7e170000-0000-0000-0000-0000000000d1',
        current_setting('s017.team_alpha')::uuid,   -- Alpha's team; Beta is caller
        current_setting('s017.template')::uuid);
    RAISE EXCEPTION '[FAIL][10] Beta registered a credential for a team it does not own';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][10] register_vendor_credential membership guard holds (insufficient_privilege)';
END $$;

-- =========================================================================
-- [11] vendor_terms_acceptance is append-only BY GRANT (migration header: an
--      explicit REVOKE UPDATE, DELETE — "founder ruling item 3b, not convention
--      alone"). [6e] only proved INSERT is denied; the immutability claim ("a
--      past acceptance can never be silently rewritten") requires UPDATE and
--      DELETE to fail too. Alpha's acceptance row from [1] is the target; both
--      must raise insufficient_privilege (42501).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    UPDATE public.vendor_terms_acceptance
       SET terms_version = 999
     WHERE vendor_company_id = current_setting('s017.company_alpha')::uuid;
    RAISE EXCEPTION '[FAIL][11a] authenticated UPDATE on vendor_terms_acceptance SUCCEEDED (consent record is mutable!)';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][11a] vendor_terms_acceptance UPDATE denied (append-only consent record holds)';
END $$;

DO $$
BEGIN
    DELETE FROM public.vendor_terms_acceptance
     WHERE vendor_company_id = current_setting('s017.company_alpha')::uuid;
    RAISE EXCEPTION '[FAIL][11b] authenticated DELETE on vendor_terms_acceptance SUCCEEDED (consent record erasable!)';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][11b] vendor_terms_acceptance DELETE denied (consent record cannot be erased)';
END $$;

-- =========================================================================
-- [12] anon lockout. Supabase auto-grants SELECT to anon on new public tables;
--      RLS (policies TO authenticated only) must be the backstop, and the RPCs
--      must be un-executable by anon (REVOKE ... FROM anon). Prove BOTH: anon
--      reads see zero rows on all four tables (even where superuser-seeded rows
--      exist) and anon cannot EXECUTE register_vendor_credential.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_cat INT; v_fee INT; v_tmpl INT; v_acc INT;
BEGIN
    SELECT count(*) INTO v_cat  FROM public.vendor_category;
    SELECT count(*) INTO v_fee  FROM public.vendor_credential_fee;
    SELECT count(*) INTO v_tmpl FROM public.vendor_terms_template;
    SELECT count(*) INTO v_acc  FROM public.vendor_terms_acceptance;
    IF v_cat = 0 AND v_fee = 0 AND v_tmpl = 0 AND v_acc = 0 THEN
        RAISE NOTICE '[PASS][12a] anon reads see ZERO rows on all four vendor tables (RLS backstop)';
    ELSE
        RAISE EXCEPTION '[FAIL][12a] anon saw rows: cat=% fee=% tmpl=% acc=% (want all 0 — RLS leak)', v_cat, v_fee, v_tmpl, v_acc;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    -- Clean-apply truth: no migration grants anon SELECT on the vendor tables
    -- (the auto-grant trap is EXECUTE-on-functions, not SELECT-on-tables).
    -- Denied at the privilege level is STRONGER than the RLS-returns-0 backstop.
    RAISE NOTICE '[PASS][12a] anon denied on the vendor tables at the privilege level (no SELECT grant)';
END $$;

DO $$
BEGIN
    PERFORM public.register_vendor_credential(
        '61700000-0000-0000-0000-000000000001',
        '7e170000-0000-0000-0000-0000000000d1',
        current_setting('s017.team_alpha')::uuid,
        current_setting('s017.template')::uuid);
    RAISE EXCEPTION '[FAIL][12b] anon EXECUTEd register_vendor_credential';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][12b] anon cannot EXECUTE register_vendor_credential (REVOKE FROM anon holds)';
END $$;

-- =========================================================================
-- [13] accept_vendor_terms rejects an INACTIVE template (Ch 3F — a superseded
--      template can no longer be freshly agreed to). The G1 organiser authors a
--      second template, superuser flips it inactive, and a member's accept must
--      be rejected (check_violation). Organiser-authored so it clears the [9]
--      organiser-binding gate and isolates the active check; uses a throwaway
--      template so the shared one ([1]-[10]) is untouched.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a17a0000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_ver INT;
BEGIN
    SELECT template_id, version INTO v_tid, v_ver
      FROM public.save_vendor_terms_template('Superseded terms S017 — not acceptable once inactive');
    PERFORM set_config('s017.template_dead', v_tid::text, true);
END $$;

RESET ROLE;
UPDATE public.vendor_terms_template SET active = false
 WHERE id = current_setting('s017.template_dead')::uuid;

SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0017';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.accept_vendor_terms(
        current_setting('s017.company_alpha')::uuid,
        '61700000-0000-0000-0000-000000000001',
        current_setting('s017.template_dead')::uuid);
    RAISE EXCEPTION '[FAIL][13] accept_vendor_terms SUCCEEDED against an INACTIVE template';
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE '[PASS][13] accept_vendor_terms rejects an inactive template (check_violation)';
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S017] all assertions passed — organiser vendor setup + register_vendor_credential (Route A) verified';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S017 suite complete (transaction rolled back; no test data persisted) ---'
