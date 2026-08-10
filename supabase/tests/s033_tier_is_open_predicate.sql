-- =====================================================================
-- S044 (shared-tier-is-open-predicate-extract) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S044 (shared-tier-is-open-predicate-extract).
-- Suite number: s033 is the next free suite (s032 taken by S040).
--
-- Scope (migration under test):
--   20260716120000_fn_tier_is_open_predicate.sql
--     1. NEW  public._tier_is_open(is_active, capacity, tickets_sold, gathering_status)
--     2. C-O-R list_open_vendor_tiers  — three inline predicate lines -> one call
--     3. C-O-R _issue_pending_ticket   — three availability booleans SOURCED from it
--
-- WHY (single source of truth for "is this tier open"): before this migration the
--   purchase ENGINE and DISCOVERY each hand-encoded the same three conditions as
--   separately-typed literals (live evidence at build time:
--   list_open_vendor_tiers:44,45,47 and _issue_pending_ticket:61,80,94). An edit to
--   any one condition in only ONE function silently desyncs discovery from what the
--   engine will accept — the exact "listed but rejects at registration" bug class
--   S040 closed for price. This suite proves the extracted predicate is EXACTLY the
--   logic it replaced, and — critically — pins the identity contract the engine
--   depends on (see [7][8][9]).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--   _tier_is_open is a PURE predicate over its args (no table access), so this suite
--   needs NO fixture: it asserts the function directly across its boundaries. The
--   end-to-end behaviour of the two call sites stays covered by the UNCHANGED
--   s029/s032 (discovery), s026/s007 (engine) and s018_concurrency (capacity race).
--
-- Assertions:
--   [1] FULLY OPEN: active + capacity slack + ticketable status -> TRUE.
--   [2] INACTIVE tier -> FALSE (all else open).
--   [3] AT CAPACITY (sold = capacity) -> FALSE; the boundary sold = cap-1 -> TRUE.
--   [4] NULL CAPACITY = unlimited -> TRUE even at high sold counts.
--   [5] NON-TICKETABLE gathering status (DRAFT/CANCELLED/ENDED) -> FALSE.
--   [6] FULL TRUTH TABLE (teeth): across the cartesian product of every boundary
--       value of all four args, _tier_is_open is EQUIVALENT (IS NOT DISTINCT FROM,
--       so NULLs count) to the reference expression it replaced. This is the
--       byte-for-byte behavioural proof that the extraction changed no semantics.
--   [7] IDENTITY COLLAPSE — STATUS: _tier_is_open(true, NULL, 0, s) is EQUIVALENT to
--       (s IN ('PUBLISHED','ACTIVE','LIVE')) for every s. This is the contract
--       _issue_pending_ticket's pre-lock gathering-status gate RELIES on.
--   [8] IDENTITY COLLAPSE — ACTIVE: _tier_is_open(a, NULL, 0, 'PUBLISHED') is
--       EQUIVALENT to a. The engine's tier-active gate relies on this.
--   [9] IDENTITY COLLAPSE — CAPACITY: _tier_is_open(true, cap, sold, 'PUBLISHED') is
--       EQUIVALENT to (cap IS NULL OR sold < cap). The engine's ZK410 sold-out gate
--       is the NEGATION of this call and relies on it.
--   [10] EFFECTIVE ACL (teeth): has_function_privilege shows anon=f, authenticated=t
--       — the REVOKE … FROM PUBLIC / GRANT … TO authenticated posture is asserted on
--       the EFFECTIVE ACL, not inferred from the DDL (the auto-EXECUTE-grant trap).
--
-- WHY [7][8][9] EXIST (do not delete them): the engine cannot make one whole-row
--   _tier_is_open call — it must keep THREE separately-messaged checks at three
--   points (status BEFORE the tier row lock; active and sold-out AFTER it, each with
--   its own ERRCODE). So each engine call passes IDENTITY args for the conditions it
--   is not testing, collapsing the conjunction to exactly one. That collapse is
--   LOAD-BEARING and INVISIBLE to the compiler: a future edit adding a condition over
--   an EXISTING param — e.g. `AND p_capacity > 0` — keeps the signature but silently
--   turns the engine's status call into NULL, disabling the status gate with no
--   error. [7][8][9] assert each collapse as an equivalence over a truth table, so
--   such an edit hard-FAILS here instead of shipping a silently-ungated engine.
--
-- CLEANUP: one ROLLBACK transaction; this suite creates no fixture data anyway.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- [1] FULLY OPEN — active, capacity slack (1 of 10 sold), PUBLISHED.
-- =========================================================================
DO $$
DECLARE v BOOLEAN;
BEGIN
    v := public._tier_is_open(true, 10, 1, 'PUBLISHED');
    IF v IS TRUE THEN
        RAISE NOTICE '[PASS][1] fully-open tier (active, 1/10 sold, PUBLISHED) -> TRUE';
    ELSE
        RAISE EXCEPTION '[FAIL][1] fully-open tier returned % (want TRUE)', COALESCE(v::text,'NULL');
    END IF;
END $$;

-- =========================================================================
-- [2] INACTIVE — every other condition open; is_active=false must close it.
-- =========================================================================
DO $$
DECLARE v BOOLEAN;
BEGIN
    v := public._tier_is_open(false, 10, 1, 'PUBLISHED');
    IF v IS FALSE THEN
        RAISE NOTICE '[PASS][2] inactive tier -> FALSE (is_active gate holds)';
    ELSE
        RAISE EXCEPTION '[FAIL][2] inactive tier returned % (want FALSE — an inactive tier would list but reject at registration)',
            COALESCE(v::text,'NULL');
    END IF;
END $$;

-- =========================================================================
-- [3] AT CAPACITY — sold = capacity closes it; sold = capacity-1 keeps it open.
--     Both sides asserted: a predicate that is too aggressive is as broken as one
--     that is too lax.
-- =========================================================================
DO $$
DECLARE v_at BOOLEAN; v_last BOOLEAN; v_over BOOLEAN;
BEGIN
    v_at   := public._tier_is_open(true, 5, 5, 'PUBLISHED');   -- sold = cap  -> closed
    v_last := public._tier_is_open(true, 5, 4, 'PUBLISHED');   -- last slot   -> open
    v_over := public._tier_is_open(true, 5, 6, 'PUBLISHED');   -- oversold    -> closed
    IF v_at IS FALSE AND v_last IS TRUE AND v_over IS FALSE THEN
        RAISE NOTICE '[PASS][3] capacity boundary: 5/5 FALSE, 4/5 TRUE, 6/5 FALSE';
    ELSE
        RAISE EXCEPTION '[FAIL][3] at_cap=% last_slot=% oversold=% (want FALSE,TRUE,FALSE)',
            COALESCE(v_at::text,'NULL'), COALESCE(v_last::text,'NULL'), COALESCE(v_over::text,'NULL');
    END IF;
END $$;

-- =========================================================================
-- [4] NULL CAPACITY = UNLIMITED — no sold count may close it.
-- =========================================================================
DO $$
DECLARE v_zero BOOLEAN; v_many BOOLEAN;
BEGIN
    v_zero := public._tier_is_open(true, NULL, 0,      'PUBLISHED');
    v_many := public._tier_is_open(true, NULL, 999999, 'PUBLISHED');
    IF v_zero IS TRUE AND v_many IS TRUE THEN
        RAISE NOTICE '[PASS][4] NULL capacity = unlimited -> TRUE at 0 and 999999 sold';
    ELSE
        RAISE EXCEPTION '[FAIL][4] unlimited@0=% unlimited@999999=% (want TRUE,TRUE — NULL capacity must never close a tier)',
            COALESCE(v_zero::text,'NULL'), COALESCE(v_many::text,'NULL');
    END IF;
END $$;

-- =========================================================================
-- [5] NON-TICKETABLE GATHERING STATUS — only PUBLISHED/ACTIVE/LIVE are ticketable;
--     every other status closes an otherwise-perfect tier.
-- =========================================================================
DO $$
DECLARE s TEXT; v BOOLEAN; v_bad TEXT := '';
BEGIN
    FOREACH s IN ARRAY ARRAY['DRAFT','CANCELLED','ENDED','ARCHIVED'] LOOP
        v := public._tier_is_open(true, 10, 0, s);
        IF v IS DISTINCT FROM false THEN
            v_bad := v_bad || format('%s=>%s ', s, COALESCE(v::text,'NULL'));
        END IF;
    END LOOP;

    IF v_bad = '' THEN
        RAISE NOTICE '[PASS][5] non-ticketable statuses (DRAFT/CANCELLED/ENDED/ARCHIVED) -> FALSE';
    ELSE
        RAISE EXCEPTION '[FAIL][5] non-ticketable status(es) did NOT close the tier: % (want every one FALSE)', v_bad;
    END IF;
END $$;

-- =========================================================================
-- [6] FULL TRUTH TABLE (teeth) — across the cartesian product of every boundary
--     value of all four args, the extracted predicate must be EQUIVALENT to the
--     reference expression it replaced (the exact conjunction previously inlined
--     at list_open_vendor_tiers:44,45,47 / _issue_pending_ticket:61,80,94).
--     IS NOT DISTINCT FROM, so a NULL/FALSE divergence is caught too.
--     If the extraction changed ANY semantics, this fails and names the row.
-- =========================================================================
DO $$
DECLARE r RECORD; v_mismatch INT := 0; v_total INT := 0; v_first TEXT := '';
BEGIN
    FOR r IN
        SELECT a.v AS is_active, c.v AS capacity, s.v AS sold, st.v AS status
          FROM (VALUES (true),(false),(NULL::BOOLEAN))          a(v)
         CROSS JOIN (VALUES (NULL::INT),(0),(1),(5))            c(v)
         CROSS JOIN (VALUES (0),(1),(5))                        s(v)
         CROSS JOIN (VALUES ('PUBLISHED'),('ACTIVE'),('LIVE'),
                            ('DRAFT'),('CANCELLED'),(NULL::TEXT)) st(v)
    LOOP
        v_total := v_total + 1;
        IF public._tier_is_open(r.is_active, r.capacity, r.sold, r.status)
           IS DISTINCT FROM
           -- the reference expression: exactly what the two call sites inlined
           ( r.is_active
             AND (r.capacity IS NULL OR r.sold < r.capacity)
             AND r.status IN ('PUBLISHED','ACTIVE','LIVE') )
        THEN
            v_mismatch := v_mismatch + 1;
            IF v_first = '' THEN
                v_first := format('is_active=%s capacity=%s sold=%s status=%s',
                    COALESCE(r.is_active::text,'NULL'), COALESCE(r.capacity::text,'NULL'),
                    r.sold, COALESCE(r.status,'NULL'));
            END IF;
        END IF;
    END LOOP;

    IF v_mismatch = 0 THEN
        RAISE NOTICE '[PASS][6] full truth table: % combinations, _tier_is_open == the inline expression it replaced (0 mismatches)', v_total;
    ELSE
        RAISE EXCEPTION '[FAIL][6] % of % combinations DIVERGE from the replaced inline expression — first: % (the extraction changed semantics)',
            v_mismatch, v_total, v_first;
    END IF;
END $$;

-- =========================================================================
-- [7] IDENTITY COLLAPSE — STATUS. _issue_pending_ticket's PRE-LOCK gathering-status
--     gate calls _tier_is_open(true, NULL, 0, v_gathering_status) and relies on the
--     tier identity args collapsing it to exactly the status test. Pin that.
-- =========================================================================
DO $$
DECLARE s TEXT; v_bad TEXT := '';
BEGIN
    FOREACH s IN ARRAY ARRAY['PUBLISHED','ACTIVE','LIVE','DRAFT','CANCELLED','ENDED',NULL] LOOP
        IF public._tier_is_open(true, NULL, 0, s)
           IS DISTINCT FROM (s IN ('PUBLISHED','ACTIVE','LIVE'))
        THEN
            v_bad := v_bad || COALESCE(s,'NULL') || ' ';
        END IF;
    END LOOP;

    IF v_bad = '' THEN
        RAISE NOTICE '[PASS][7] identity collapse STATUS: _tier_is_open(true,NULL,0,s) == (s IN ticketable) for all s';
    ELSE
        RAISE EXCEPTION '[FAIL][7] STATUS identity collapse BROKEN for: % — _issue_pending_ticket''s pre-lock status gate is now silently mis-gated. If you added a condition to _tier_is_open over an existing param, re-derive the engine call sites.', v_bad;
    END IF;
END $$;

-- =========================================================================
-- [8] IDENTITY COLLAPSE — ACTIVE. The engine's tier-active gate calls
--     _tier_is_open(v_tier_is_active, NULL, 0, 'PUBLISHED') and relies on it
--     collapsing to exactly v_tier_is_active.
-- =========================================================================
DO $$
DECLARE a BOOLEAN; v_bad TEXT := '';
BEGIN
    FOREACH a IN ARRAY ARRAY[true,false,NULL] LOOP
        IF public._tier_is_open(a, NULL, 0, 'PUBLISHED') IS DISTINCT FROM a THEN
            v_bad := v_bad || COALESCE(a::text,'NULL') || ' ';
        END IF;
    END LOOP;

    IF v_bad = '' THEN
        RAISE NOTICE '[PASS][8] identity collapse ACTIVE: _tier_is_open(a,NULL,0,''PUBLISHED'') == a for all a';
    ELSE
        RAISE EXCEPTION '[FAIL][8] ACTIVE identity collapse BROKEN for: % — _issue_pending_ticket''s tier-active gate is now silently mis-gated.', v_bad;
    END IF;
END $$;

-- =========================================================================
-- [9] IDENTITY COLLAPSE — CAPACITY. The engine's ZK410 sold-out gate is the
--     NEGATION of _tier_is_open(true, cap, sold, 'PUBLISHED') and relies on it
--     collapsing to exactly the capacity-slack test.
-- =========================================================================
DO $$
DECLARE r RECORD; v_bad TEXT := '';
BEGIN
    FOR r IN
        SELECT c.v AS capacity, s.v AS sold
          FROM (VALUES (NULL::INT),(0),(1),(5)) c(v)
         CROSS JOIN (VALUES (0),(1),(5))        s(v)
    LOOP
        IF public._tier_is_open(true, r.capacity, r.sold, 'PUBLISHED')
           IS DISTINCT FROM (r.capacity IS NULL OR r.sold < r.capacity)
        THEN
            v_bad := v_bad || format('(cap=%s,sold=%s) ', COALESCE(r.capacity::text,'NULL'), r.sold);
        END IF;
    END LOOP;

    IF v_bad = '' THEN
        RAISE NOTICE '[PASS][9] identity collapse CAPACITY: _tier_is_open(true,cap,sold,''PUBLISHED'') == (cap IS NULL OR sold < cap)';
    ELSE
        RAISE EXCEPTION '[FAIL][9] CAPACITY identity collapse BROKEN for: % — the engine''s ZK410 sold-out gate (its negation) is now silently mis-gated.', v_bad;
    END IF;
END $$;

-- =========================================================================
-- [10] EFFECTIVE ACL (teeth) — Postgres grants EXECUTE to PUBLIC by default, so
--      assert the EFFECTIVE ACL via has_function_privilege (a one-time "all
--      locked" sweep rots; the DDL is not the oracle).
--
--      POSTURE CHANGED 2026-08-10 (migration 20260810110000). This previously
--      required `authenticated = true`, matching what the original migration
--      chose: REVOKE FROM PUBLIC, GRANT authenticated. That grant served no
--      caller. Every caller of _tier_is_open is SECURITY DEFINER
--      (_issue_pending_ticket, claim_free_ticket, list_open_vendor_tiers), so
--      the EXECUTE check lands on the OWNER, not the client, and no RLS policy
--      references it. Measured before changing: with the grant revoked,
--      list_open_vendor_tiers still returns normally as authenticated.
--
--      So the expectation is now "no client role at all". As this comment
--      already noted, _tier_is_open leaks no data — it reads no table and only
--      sees four scalars the caller itself supplied — so this is client-surface
--      reduction, not an incident fix. See s095_internal_helper_grants.sql,
--      which also pins the OPPOSITE requirement for the three vendor id helpers
--      (they MUST keep authenticated EXECUTE or their RLS policies break).
-- =========================================================================
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN; v_svc BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public._tier_is_open(boolean,int,int,text)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public._tier_is_open(boolean,int,int,text)','EXECUTE');
    v_svc  := has_function_privilege('service_role','public._tier_is_open(boolean,int,int,text)','EXECUTE');
    IF v_anon = false AND v_auth = false AND v_svc = false THEN
        RAISE NOTICE '[PASS][10] effective ACL: no client role holds EXECUTE (four-grantee REVOKE held; DEFINER callers reach it as owner)';
    ELSE
        RAISE EXCEPTION '[FAIL][10] anon_exec=% auth_exec=% service_role_exec=% (want false,false,false — see 20260810110000)', v_anon, v_auth, v_svc;
    END IF;
END $$;

-- =========================================================================
-- ENGINE END-TO-END ([11][12]) — coverage the repo did NOT have.
--
-- [1]–[10] prove the predicate and its identity collapses in isolation. But this
-- migration re-sourced THREE engine booleans, and at build time a sweep of
-- supabase/tests/ found ZERO committed coverage for two of them: the engine's
-- tier-active gate ('Tier % is not active') and its gathering-status gate
-- ('Cannot purchase a ticket for gathering %…') were asserted by NO suite. The
-- sold-out gate was covered (s026 [8], ZK410) — the other two were not.
--
-- That is exactly the hole this migration could have fallen into: a wrong identity
-- argument in either engine call would have re-gated the engine with NOTHING to
-- catch it. So these two assertions prove the gates END-TO-END through the real
-- initiate_ticket_purchase RPC — SQLSTATE and message asserted, not inferred.
-- These are NEW coverage, not a port of an existing test.
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('03300000-0000-0000-0000-00000000000a'),   -- organiser (GP)
    ('03300000-0000-0000-0000-00000000000b'),   -- attendee (the buyer under test)
    -- S093 fixture repair: GD needs its OWN organiser. GP's [11]/[13] paid+free
    -- tiers make GP the first gathering to acquire paid exposure for organiser a;
    -- at L0 that consumes the platform's one-concurrent-paid-gathering slot for
    -- organiser a, so GD's paid tier (below) would otherwise trip
    -- organiser_cap_exceeded on an organiser-sharing question this suite never
    -- intended to ask — GD/GP are isolating the STATUS vs ACTIVE gate, not testing
    -- shared-organiser concurrency.
    ('03300000-0000-0000-0000-00000000000c');   -- organiser (GD)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('03300000-0000-0000-0000-0000000000a0','03300000-0000-0000-0000-00000000000a','Organiser S044',    '+256700000330',true),
    ('03300000-0000-0000-0000-0000000000b0','03300000-0000-0000-0000-00000000000b','Attendee S044',     '+256700000331',true),
    ('03300000-0000-0000-0000-0000000000c0','03300000-0000-0000-0000-00000000000c','Organiser GD S044', '+256700000332',true);

-- GP: PUBLISHED (ticketable) -> isolates the TIER-ACTIVE gate.
-- GD: DRAFT (non-ticketable) -> isolates the GATHERING-STATUS gate.
-- GD's organiser is 'c' (S093 fixture repair — see person-seed comment above),
-- not 'a'; the two gatherings are deliberately owned by different organisers.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('03310000-0000-0000-0000-000000000001',NULL,'03300000-0000-0000-0000-0000000000a0',
     'S044 GP published', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'digital',ARRAY['livestream'],NULL),
    ('03310000-0000-0000-0000-000000000002',NULL,'03300000-0000-0000-0000-0000000000c0',
     'S044 GD draft',     now()+interval '2h', now()+interval '6h','DRAFT',    false,'digital',ARRAY['livestream'],NULL);

-- Tiers authored via the real RPC (both paid + roomy, so ONLY the gate under test
-- can reject: price > 0 clears the price guard, capacity 50/0 sold clears sold-out).
-- Each gathering's tier is created under ITS OWN organiser's identity (S093
-- fixture repair split this into two role switches for that reason).
SET LOCAL "request.jwt.claim.sub" TO '03300000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM set_config('s044.tier_inactive',
        public.create_tier('03310000-0000-0000-0000-000000000001','S044 Inactive Tier', 5000, 50, gen_random_uuid())::text, true);
END $$;
RESET ROLE;

SET LOCAL "request.jwt.claim.sub" TO '03300000-0000-0000-0000-00000000000c';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM set_config('s044.tier_draft_g',
        public.create_tier('03310000-0000-0000-0000-000000000002','S044 Draft Gathering Tier', 5000, 50, gen_random_uuid())::text, true);
END $$;
RESET ROLE;

-- Superuser fixture mutation: deactivate the tier on the PUBLISHED gathering.
UPDATE public.gathering_tier SET is_active = false
 WHERE id = current_setting('s044.tier_inactive')::uuid;

-- =========================================================================
-- [11] ENGINE — TIER-ACTIVE gate. An inactive tier on a ticketable gathering must
--      still reject with check_violation and the byte-identical message. Sourced
--      via _tier_is_open(v_tier_is_active, NULL, 0, 'PUBLISHED') after this
--      migration; previously the inline `IF NOT v_tier_is_active`.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '03300000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT := 'NONE'; v_msg TEXT := '';
BEGIN
    BEGIN
        PERFORM public.initiate_ticket_purchase(
            '03310000-0000-0000-0000-000000000001'::uuid,
            current_setting('s044.tier_inactive')::uuid);
    EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE; v_msg := SQLERRM;
    END;

    IF v_state = '23514' AND v_msg LIKE '%is not active%' THEN
        RAISE NOTICE '[PASS][11] ENGINE tier-active gate: inactive tier REJECTED with check_violation (%) — msg: %', v_state, v_msg;
    ELSE
        RAISE EXCEPTION '[FAIL][11] inactive tier: SQLSTATE=% msg=% (want 23514 check_violation + ''is not active''. NONE means the engine ISSUED A TICKET on an inactive tier — the identity args in the tier-active _tier_is_open call are wrong).',
            v_state, COALESCE(NULLIF(v_msg,''),'<none>');
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [12] ENGINE — GATHERING-STATUS gate (checked BEFORE the tier row lock). A tier on
--      a DRAFT gathering must reject with check_violation and the byte-identical
--      message. Sourced via _tier_is_open(true, NULL, 0, v_gathering_status) after
--      this migration; previously the inline `IF v_gathering_status NOT IN (…)`.
--      This is the gate the [7] identity collapse protects — if _tier_is_open ever
--      gained a condition over an existing param, this call would go NULL and the
--      gate would silently vanish. [12] proves it is live.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '03300000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT := 'NONE'; v_msg TEXT := '';
BEGIN
    BEGIN
        PERFORM public.initiate_ticket_purchase(
            '03310000-0000-0000-0000-000000000002'::uuid,
            current_setting('s044.tier_draft_g')::uuid);
    EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE; v_msg := SQLERRM;
    END;

    IF v_state = '23514' AND v_msg LIKE '%must be PUBLISHED, ACTIVE or LIVE%' THEN
        RAISE NOTICE '[PASS][12] ENGINE gathering-status gate: DRAFT gathering REJECTED with check_violation (%) — msg: %', v_state, v_msg;
    ELSE
        RAISE EXCEPTION '[FAIL][12] DRAFT gathering: SQLSTATE=% msg=% (want 23514 check_violation + ''must be PUBLISHED, ACTIVE or LIVE''. NONE means the engine SOLD A TICKET for a DRAFT gathering — the pre-lock status gate is dead).',
            v_state, COALESCE(NULLIF(v_msg,''),'<none>');
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- CLAIM-PATH END-TO-END ([13][14][15]) — added by S054 (adopt-shared-tier-is-open
-- -predicate), which routes the THIRD, last hand-encoded call site,
-- claim_free_ticket, through _tier_is_open (migration 20260718100000).
--
-- [7][8][9] already pin the PURE identity collapse for the exact three signatures
-- the claim path uses — they are SHARED with the engine (same identity args), so a
-- future edit to _tier_is_open that breaks any collapse fails there regardless of
-- call site. These three add the END-TO-END proof for the free-claim path: they
-- drive the real claim_free_ticket RPC and assert SQLSTATE + message, exactly the
-- coverage [11][12] added for the purchase engine. A wrong identity argument in any
-- claim_free_ticket _tier_is_open call would re-gate the claim path with NOTHING
-- else to catch it — so these prove each gate is LIVE.
--
-- Free tiers (price 0) so ONLY the gate under test can reject (a paid tier would be
-- caught first by the claim path's price-space partition, out of _tier_is_open):
--   claim_inactive : free, roomy (cap 50), on the PUBLISHED gathering, deactivated
--   claim_draft_g  : free, roomy, on the DRAFT gathering
--   claim_soldout  : free, capacity 1, on the PUBLISHED gathering, pre-filled to 1
-- GD (gathering 002) is owned by organiser 'c' (S093 fixture repair, see the
-- [11]/[12] setup above) — its tier is created under that identity below.
-- Free tiers never reach the exposure chokepoint (price 0), so this split is
-- purely to satisfy create_tier's ownership guard, not the cap gate.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '03300000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM set_config('s044.claim_inactive',
        public.create_tier('03310000-0000-0000-0000-000000000001','S054 Free Inactive', 0, 50, gen_random_uuid())::text, true);
    PERFORM set_config('s044.claim_soldout',
        public.create_tier('03310000-0000-0000-0000-000000000001','S054 Free Cap1', 0, 1, gen_random_uuid())::text, true);
END $$;
RESET ROLE;

SET LOCAL "request.jwt.claim.sub" TO '03300000-0000-0000-0000-00000000000c';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM set_config('s044.claim_draft_g',
        public.create_tier('03310000-0000-0000-0000-000000000002','S054 Free Draft Gathering', 0, 50, gen_random_uuid())::text, true);
END $$;
RESET ROLE;

-- Superuser fixture mutation: deactivate the free tier; fill the cap-1 free tier.
UPDATE public.gathering_tier SET is_active = false
 WHERE id = current_setting('s044.claim_inactive')::uuid;
UPDATE public.gathering_tier SET tickets_sold = 1
 WHERE id = current_setting('s044.claim_soldout')::uuid;

-- =========================================================================
-- [13] CLAIM — TIER-ACTIVE gate. An inactive free tier on a ticketable gathering
--      must reject check_violation + 'is not active'. Sourced via
--      _tier_is_open(v_tier_is_active, NULL, 0, 'PUBLISHED') after S054.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '03300000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT := 'NONE'; v_msg TEXT := '';
BEGIN
    BEGIN
        PERFORM public.claim_free_ticket(
            '03310000-0000-0000-0000-000000000001'::uuid,
            current_setting('s044.claim_inactive')::uuid);
    EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE; v_msg := SQLERRM;
    END;

    IF v_state = '23514' AND v_msg LIKE '%is not active%' THEN
        RAISE NOTICE '[PASS][13] CLAIM tier-active gate: inactive free tier REJECTED with check_violation (%) — msg: %', v_state, v_msg;
    ELSE
        RAISE EXCEPTION '[FAIL][13] inactive free tier: SQLSTATE=% msg=% (want 23514 check_violation + ''is not active''. NONE means claim_free_ticket ISSUED a ticket on an inactive tier — the identity args in its tier-active _tier_is_open call are wrong).',
            v_state, COALESCE(NULLIF(v_msg,''),'<none>');
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [14] CLAIM — GATHERING-STATUS gate (checked BEFORE the tier row lock). A free
--      tier on a DRAFT gathering must reject check_violation + 'must be PUBLISHED,
--      ACTIVE or LIVE'. Sourced via _tier_is_open(true, NULL, 0, v_gathering_status)
--      after S054 — the [7] identity collapse protects it (a condition added over an
--      existing param would send this call NULL and silently kill the gate).
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '03300000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT := 'NONE'; v_msg TEXT := '';
BEGIN
    BEGIN
        PERFORM public.claim_free_ticket(
            '03310000-0000-0000-0000-000000000002'::uuid,
            current_setting('s044.claim_draft_g')::uuid);
    EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE; v_msg := SQLERRM;
    END;

    IF v_state = '23514' AND v_msg LIKE '%must be PUBLISHED, ACTIVE or LIVE%' THEN
        RAISE NOTICE '[PASS][14] CLAIM gathering-status gate: DRAFT gathering REJECTED with check_violation (%) — msg: %', v_state, v_msg;
    ELSE
        RAISE EXCEPTION '[FAIL][14] DRAFT gathering: SQLSTATE=% msg=% (want 23514 check_violation + ''must be PUBLISHED, ACTIVE or LIVE''. NONE means claim_free_ticket issued for a DRAFT gathering — its pre-lock status gate is dead).',
            v_state, COALESCE(NULLIF(v_msg,''),'<none>');
    END IF;
END $$;
RESET ROLE;

-- =========================================================================
-- [15] CLAIM — SOLD-OUT gate (the NEGATION of _tier_is_open(true, cap, sold,
--      'PUBLISHED')). A free capacity-1 tier already at 1 sold must reject with the
--      distinct ZK410 code and 'is sold out' — the S029 ruling PRESERVED by S054
--      (do NOT regress to check_violation / a count message). This proves the claim
--      path's re-sourced sold-out boolean is byte-equivalent AND still speaks ZK410.
-- =========================================================================
SET LOCAL "request.jwt.claim.sub" TO '03300000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT := 'NONE'; v_msg TEXT := '';
BEGIN
    BEGIN
        PERFORM public.claim_free_ticket(
            '03310000-0000-0000-0000-000000000001'::uuid,
            current_setting('s044.claim_soldout')::uuid);
    EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE; v_msg := SQLERRM;
    END;

    IF v_state = 'ZK410' AND v_msg LIKE '%is sold out%' THEN
        RAISE NOTICE '[PASS][15] CLAIM sold-out gate: full free tier REJECTED with ZK410 (%) — msg: % (S029 count-free code preserved)', v_state, v_msg;
    ELSE
        RAISE EXCEPTION '[FAIL][15] full free tier: SQLSTATE=% msg=% (want ZK410 + ''is sold out''. A 23514/count message means S054 REGRESSED S029; NONE means claim_free_ticket oversold — its sold-out _tier_is_open negation is wrong).',
            v_state, COALESCE(NULLIF(v_msg,''),'<none>');
    END IF;
END $$;
RESET ROLE;

DO $$
BEGIN
    RAISE NOTICE '[S044] all assertions passed — _tier_is_open is the single source of truth for tier availability; engine and discovery cannot desync';
    RAISE NOTICE '[S054] claim_free_ticket (the third call site) proven end-to-end on the same predicate ([13][14][15]); free-claim path cannot desync either';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes the [11]/[12]/[13][14][15] fixtures ([1]–[10] none).
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S044 suite complete (transaction rolled back; no test data persisted) ---'
