-- =====================================================================
-- F010 (vendor-console-context-resolver-rf009-carries) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session F010. Suite number: s034 is the next free suite
--   (s033 taken by S044/tier_is_open; s034 free).
--
-- Scope (migration under test):
--   20260716140000_fn_vendor_console_context.sql
--     vendor_console_context(p_gathering_id) — SECURITY DEFINER, vendor-membership-
--     guarded resolver of the CALLER's acting team + terms template + presence +
--     status for one gathering. OWN-TEAM-ONLY (no cross-vendor leakage).
--
-- WHY (the RF009 carry): F009's vendorConsoleContextProvider was a stub returning
--   null for everyone; this RPC makes the console real. The load-bearing invariant
--   is the ACCESS-CONTROL BOUNDARY — a vendor must resolve ITS OWN team's context
--   and NEVER another vendor company's, even when both share the gathering.
--
-- FIXTURE (teeth): ONE gathering G (PUBLISHED). TWO independent vendor companies —
--   Alpha (caller A owns it) and Beta (caller B owns it) — each with a team, each
--   CHECKED IN (a LIVE vendor_presence) at G. The organiser has an active terms
--   template. A third caller C is an authenticated Person in NO vendor company.
--     * A calling for G  -> exactly Alpha's team + Alpha's presence (status LIVE),
--                           terms template resolved; NEVER Beta's ids.
--     * B calling for G  -> exactly Beta's team + Beta's presence; NEVER Alpha's.
--     * C calling for G  -> zero rows (membership guard).
--   If the own-team filter ever loosens, A would see Beta's row and [1]/[2] break.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1] OWN-TEAM ONLY (A): caller A resolves EXACTLY one row = Alpha's team +
--       Alpha's presence (LIVE) + the active terms template. Alpha's ids, never Beta's.
--   [2] OWN-TEAM ONLY (B): caller B resolves EXACTLY one row = Beta's team + Beta's
--       presence — proving the resolver is caller-scoped, not returning "the first team".
--   [3] NON-MEMBER GETS NOTHING: caller C (no vendor company) resolves zero rows.
--   [4] TERMS-NULL DOES NOT BLOCK THE TOGGLE PATH: with the organiser's template
--       deactivated, A STILL resolves its team + presence + status, only terms_template_id
--       goes NULL — the checked-in vendor can still toggle.
--   [5] NO-PRESENCE CONTEXT: a fresh company Gamma (owner D) that has ACCEPTED terms
--       but never checked in resolves its team + terms, with presence/status NULL.
--   [6] EFFECTIVE ACL (teeth): has_function_privilege shows anon=f, authenticated=t.
--   [7] ANON EXECUTE DENIED: calling as the anon role raises insufficient_privilege.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0034)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('03400000-0000-0000-0000-0000000000a0'),  -- organiser
    ('03400000-0000-0000-0000-0000000000b0'),  -- caller C (non-vendor)
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0034'),   -- caller A (owns Alpha)
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0034'),   -- caller B (owns Beta)
    ('dddddddd-dddd-dddd-dddd-dddddddd0034');   -- caller D (owns Gamma, no check-in)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('03400000-0000-0000-0000-0000000000aa','03400000-0000-0000-0000-0000000000a0','Organiser F010','+256700000340',true),
    ('03400000-0000-0000-0000-0000000000bb','03400000-0000-0000-0000-0000000000b0','Caller C F010','+256700000341',true),
    ('a1111111-1111-1111-1111-111111110034','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0034','Owner Alpha F010','+256700000342',true),
    ('b1111111-1111-1111-1111-111111110034','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0034','Owner Beta F010','+256700000343',true),
    ('d1111111-1111-1111-1111-111111110034','dddddddd-dddd-dddd-dddd-dddddddd0034','Owner Gamma F010','+256700000344',true);

-- G: PUBLISHED + discoverable.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('63400000-0000-0000-0000-000000000001',NULL,'03400000-0000-0000-0000-0000000000aa',
     'F010 G', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'digital',ARRAY['livestream'], NULL);

-- Organiser's active terms template (version 1).
INSERT INTO public.vendor_terms_template (id, organiser_person_id, version, body, active)
VALUES ('7e340000-0000-0000-0000-0000000000f0','03400000-0000-0000-0000-0000000000aa',1,'F010 vendor terms',true);

-- Two vendor companies + a team each, via the S011 RPCs (fee_cleared DEFAULT true).
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0034';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_co UUID; v_team UUID;
BEGIN
    v_co   := public.create_vendor_company('Alpha Co F010', NULL, NULL);
    v_team := public.create_vendor_team(v_co, 'Alpha Team');
    PERFORM set_config('f010.alpha_co',   v_co::text,   true);
    PERFORM set_config('f010.alpha_team', v_team::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0034';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_co UUID; v_team UUID;
BEGIN
    v_co   := public.create_vendor_company('Beta Co F010', NULL, NULL);
    v_team := public.create_vendor_team(v_co, 'Beta Team');
    PERFORM set_config('f010.beta_co',   v_co::text,   true);
    PERFORM set_config('f010.beta_team', v_team::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0034';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_co UUID; v_team UUID;
BEGIN
    v_co   := public.create_vendor_company('Gamma Co F010', NULL, NULL);
    v_team := public.create_vendor_team(v_co, 'Gamma Team');
    PERFORM set_config('f010.gamma_co',   v_co::text,   true);
    PERFORM set_config('f010.gamma_team', v_team::text, true);
END $$;

-- Superuser fixture: give Alpha + Beta each a CHECKED_IN vendor credential (ticket)
-- and a LIVE vendor_presence at G. (Presence has no client write path; check_in_ticket
-- is out of scope — direct insert as owner mirrors s029's superuser fixture pattern.)
RESET ROLE;
INSERT INTO public.ticket (id, gathering_id, owner_id, ticket_type, status, provenance_origin, price_ugx, vendor_team_id)
VALUES
    ('c1a40000-0000-0000-0000-000000000001','63400000-0000-0000-0000-000000000001',
     'a1111111-1111-1111-1111-111111110034','vendor','CHECKED_IN','vendor_listing_fee',500,
     current_setting('f010.alpha_team')::uuid),
    ('c1b40000-0000-0000-0000-000000000001','63400000-0000-0000-0000-000000000001',
     'b1111111-1111-1111-1111-111111110034','vendor','CHECKED_IN','vendor_listing_fee',500,
     current_setting('f010.beta_team')::uuid);

INSERT INTO public.vendor_presence (id, vendor_team_id, gathering_id, credential_id, status, activated_at)
VALUES
    ('9a340000-0000-0000-0000-000000000001',current_setting('f010.alpha_team')::uuid,
     '63400000-0000-0000-0000-000000000001','c1a40000-0000-0000-0000-000000000001','LIVE',now()),
    ('9b340000-0000-0000-0000-000000000001',current_setting('f010.beta_team')::uuid,
     '63400000-0000-0000-0000-000000000001','c1b40000-0000-0000-0000-000000000001','LIVE',now());

-- Gamma: ACCEPTED terms but NEVER checked in (no presence) — the register-not-yet-live case.
INSERT INTO public.vendor_terms_acceptance
    (vendor_company_id, gathering_id, terms_template_id, terms_version, accepted_by_person_id)
VALUES
    (current_setting('f010.gamma_co')::uuid,'63400000-0000-0000-0000-000000000001',
     '7e340000-0000-0000-0000-0000000000f0',1,'d1111111-1111-1111-1111-111111110034');

-- =========================================================================
-- [1] OWN-TEAM ONLY (A) — caller A resolves exactly Alpha's team + presence + terms.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0034';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ct INT; v_team UUID; v_terms UUID; v_pres UUID; v_status TEXT;
    v_alpha_team UUID := current_setting('f010.alpha_team')::uuid;
    v_beta_team  UUID := current_setting('f010.beta_team')::uuid;
BEGIN
    SELECT count(*), max(r.vendor_team_id::text)::uuid, max(r.terms_template_id::text)::uuid,
           max(r.vendor_presence_id::text)::uuid, max(r.current_status)
      INTO v_ct, v_team, v_terms, v_pres, v_status
      FROM public.vendor_console_context('63400000-0000-0000-0000-000000000001') r;

    IF v_ct = 1 AND v_team = v_alpha_team AND v_team <> v_beta_team
       AND v_pres = '9a340000-0000-0000-0000-000000000001'
       AND v_status = 'LIVE'
       AND v_terms = '7e340000-0000-0000-0000-0000000000f0'
    THEN
        RAISE NOTICE '[PASS][1] caller A resolves ONLY Alpha team + Alpha presence (LIVE) + terms — never Beta';
    ELSE
        RAISE EXCEPTION '[FAIL][1] ct=% team=% (alpha=% beta=%) pres=% status=% terms=%',
            v_ct, v_team, v_alpha_team, v_beta_team, v_pres, v_status, v_terms;
    END IF;
END $$;

-- =========================================================================
-- [2] OWN-TEAM ONLY (B) — caller B resolves Beta's team + presence, never Alpha's.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0034';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ct INT; v_team UUID; v_pres UUID;
    v_beta_team  UUID := current_setting('f010.beta_team')::uuid;
    v_alpha_team UUID := current_setting('f010.alpha_team')::uuid;
BEGIN
    SELECT count(*), max(r.vendor_team_id::text)::uuid, max(r.vendor_presence_id::text)::uuid
      INTO v_ct, v_team, v_pres
      FROM public.vendor_console_context('63400000-0000-0000-0000-000000000001') r;

    IF v_ct = 1 AND v_team = v_beta_team AND v_team <> v_alpha_team
       AND v_pres = '9b340000-0000-0000-0000-000000000001'
    THEN
        RAISE NOTICE '[PASS][2] caller B resolves ONLY Beta team + Beta presence — resolver is caller-scoped';
    ELSE
        RAISE EXCEPTION '[FAIL][2] ct=% team=% (beta=% alpha=%) pres=%',
            v_ct, v_team, v_beta_team, v_alpha_team, v_pres;
    END IF;
END $$;

-- =========================================================================
-- [3] NON-MEMBER GETS NOTHING — caller C (no vendor company) resolves zero rows.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '03400000-0000-0000-0000-0000000000b0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct
      FROM public.vendor_console_context('63400000-0000-0000-0000-000000000001');
    IF v_ct = 0 THEN
        RAISE NOTICE '[PASS][3] non-vendor caller resolves zero rows — membership guard holds';
    ELSE
        RAISE EXCEPTION '[FAIL][3] non-member resolved % rows (want 0; a non-member saw a context)', v_ct;
    END IF;
END $$;

-- =========================================================================
-- [4] TERMS-NULL DOES NOT BLOCK THE TOGGLE PATH — deactivate the organiser's
--     template; A still resolves its team + presence + status, only terms goes NULL.
-- =========================================================================
RESET ROLE;
UPDATE public.vendor_terms_template SET active = false
 WHERE id = '7e340000-0000-0000-0000-0000000000f0';

SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0034';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_team UUID; v_terms UUID; v_pres UUID; v_status TEXT;
BEGIN
    SELECT count(*), max(r.vendor_team_id::text)::uuid, max(r.terms_template_id::text)::uuid,
           max(r.vendor_presence_id::text)::uuid, max(r.current_status)
      INTO v_ct, v_team, v_terms, v_pres, v_status
      FROM public.vendor_console_context('63400000-0000-0000-0000-000000000001') r;

    IF v_ct = 1 AND v_team = current_setting('f010.alpha_team')::uuid
       AND v_pres = '9a340000-0000-0000-0000-000000000001' AND v_status = 'LIVE'
       AND v_terms IS NULL
    THEN
        RAISE NOTICE '[PASS][4] terms deactivated → terms_template_id NULL, but the toggle context (team+presence+status) still resolves';
    ELSE
        RAISE EXCEPTION '[FAIL][4] ct=% team=% pres=% status=% terms=% (want 1, alpha, alpha-pres, LIVE, NULL)',
            v_ct, v_team, v_pres, v_status, v_terms;
    END IF;
END $$;

-- restore for cleanliness (not required — rolled back — but keeps state legible).
RESET ROLE;
UPDATE public.vendor_terms_template SET active = true
 WHERE id = '7e340000-0000-0000-0000-0000000000f0';

-- =========================================================================
-- [5] NO-PRESENCE CONTEXT — Gamma accepted terms but never checked in: resolves its
--     team + terms, presence/status NULL (register-possible, not-yet-live).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0034';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_team UUID; v_terms UUID; v_pres UUID; v_status TEXT;
BEGIN
    SELECT count(*), max(r.vendor_team_id::text)::uuid, max(r.terms_template_id::text)::uuid,
           max(r.vendor_presence_id::text)::uuid, max(r.current_status)
      INTO v_ct, v_team, v_terms, v_pres, v_status
      FROM public.vendor_console_context('63400000-0000-0000-0000-000000000001') r;

    IF v_ct = 1 AND v_team = current_setting('f010.gamma_team')::uuid
       AND v_terms = '7e340000-0000-0000-0000-0000000000f0'
       AND v_pres IS NULL AND v_status IS NULL
    THEN
        RAISE NOTICE '[PASS][5] Gamma (accepted terms, no check-in) resolves team + terms, presence/status NULL';
    ELSE
        RAISE EXCEPTION '[FAIL][5] ct=% team=% terms=% pres=% status=% (want 1, gamma, terms, NULL, NULL)',
            v_ct, v_team, v_terms, v_pres, v_status;
    END IF;
END $$;

-- =========================================================================
-- [6] EFFECTIVE ACL (teeth) — anon NO EXECUTE, authenticated EXECUTE.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public.vendor_console_context(uuid)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.vendor_console_context(uuid)','EXECUTE');
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][6] effective ACL: anon NO EXECUTE, authenticated EXECUTE (lock verified, not inferred)';
    ELSE
        RAISE EXCEPTION '[FAIL][6] anon_exec=% auth_exec=% (want false,true)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [7] ANON EXECUTE DENIED — calling as the anon role raises insufficient_privilege.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.vendor_console_context('63400000-0000-0000-0000-000000000001');
        v_msg := 'ANON EXECUTE SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][7] anon EXECUTE denied (insufficient_privilege) — vendor console context is closed to anon';
    ELSE
        RAISE EXCEPTION '[FAIL][7] %', v_msg;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[F010] all assertions passed — vendor_console_context resolves the caller''s OWN team context only (RF009 carry closed)';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- F010 (s034) suite complete (transaction rolled back; no test data persisted) ---'
