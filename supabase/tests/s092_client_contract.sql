-- S092 (n1-client-compatibility) — verification suite
--
-- Spec:  docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md
-- Plan:  docs/superpowers/plans/2026-08-07-n1-client-compatibility-detective.md
-- Row:   CONCEPT_Operational_Readiness_Register.md §2.1
--
-- Single transaction; a RAISE aborts the run non-zero and nothing persists.
-- Assertions ENFORCE (they raise); [PASS] lines are informational.
\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE v_min INT;
BEGIN
    -- [1] THE SHIPPING FLOOR IS 0, AND MUST STAY 0 UNTIL DELIBERATELY RAISED.
    -- The installed app (1.0.0+1) sends no x-zuka-contract header, so it reads
    -- as contract 0. A floor of 1 refuses it — and every other installed build —
    -- on every money, entry and organiser-write path. A control meant to stop an
    -- out-of-date client failing silently would instead brick the whole fleet.
    -- Floor 0 = mechanism live, nobody refused. Raising it is an operator
    -- decision taken once a header-sending build is widely installed; that
    -- deliberate raise IS the transition window.
    SELECT min_contract INTO v_min FROM public.client_contract_policy WHERE id = 1;
    IF v_min IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION '[FAIL][1] shipping floor is % — expected 0. A non-zero floor locks out every installed build (see 20260807100006)', v_min;
    END IF;
    RAISE NOTICE '[PASS][1] shipping floor is 0 — no installed build is refused';

    -- [2] a second row is impossible
    BEGIN
        INSERT INTO public.client_contract_policy (id, min_contract, notice)
        VALUES (2, 5, 'nope');
        RAISE EXCEPTION '[FAIL][2] a second policy row was accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][2] second row rejected by CHECK';
    END;
END $$;

-- ── Arm the guard for the rest of this suite ──────────────────────────────
-- Everything below exercises the REFUSAL path, which needs a floor above 0.
-- Raised HERE, inside the suite's BEGIN…ROLLBACK, so the shipped default stays
-- 0 and assertion [1] keeps guarding it. Never seed a non-zero floor in a
-- migration — see 20260807100006.
UPDATE public.client_contract_policy SET min_contract = 1 WHERE id = 1;

DO $$
DECLARE v_got INT;
BEGIN
    -- [3] absent header reads as contract 0. Every build produced before this
    -- slice sends no header and is correctly treated as ancient.
    PERFORM set_config('request.headers', '', true);
    v_got := public._caller_client_contract();
    IF v_got <> 0 THEN
        RAISE EXCEPTION '[FAIL][3] absent header expected 0, got %', v_got;
    END IF;
    RAISE NOTICE '[PASS][3] absent header => 0';

    -- [4] below the floor raises ZK426
    BEGIN
        PERFORM public._assert_client_contract();
        RAISE EXCEPTION '[FAIL][4] contract 0 was allowed past floor 1';
    EXCEPTION WHEN SQLSTATE 'ZK426' THEN
        RAISE NOTICE '[PASS][4] below floor raises ZK426';
    END;

    -- [5] at the floor passes
    PERFORM set_config('request.headers', '{"x-zuka-contract":"1"}', true);
    PERFORM public._assert_client_contract();
    RAISE NOTICE '[PASS][5] at floor passes';

    -- [6] above the floor passes
    PERFORM set_config('request.headers', '{"x-zuka-contract":"99"}', true);
    PERFORM public._assert_client_contract();
    RAISE NOTICE '[PASS][6] above floor passes';

    -- [7] a malformed header degrades to 0, it does not error. A client that
    -- sends garbage must be refused, never 500.
    PERFORM set_config('request.headers', '{"x-zuka-contract":"banana"}', true);
    v_got := public._caller_client_contract();
    IF v_got <> 0 THEN
        RAISE EXCEPTION '[FAIL][7] malformed header expected 0, got %', v_got;
    END IF;
    RAISE NOTICE '[PASS][7] malformed header => 0';

    -- [8] non-JSON in the header degrades to 0 rather than raising out of the
    -- ::json cast. Belt-and-braces on the same failure class as [7].
    PERFORM set_config('request.headers', 'not-json-at-all', true);
    v_got := public._caller_client_contract();
    IF v_got <> 0 THEN
        RAISE EXCEPTION '[FAIL][8] non-JSON header expected 0, got %', v_got;
    END IF;
    RAISE NOTICE '[PASS][8] non-JSON header => 0';

    PERFORM set_config('request.headers', '', true);
END $$;

DO $$
BEGIN
    -- [9] MONEY path refuses a below-floor client with ZK426 — not 42501, not
    -- success. Moving THAT outcome is the whole point of the slice. The guard
    -- must fire before any row lookup, which is why an all-zero UUID is enough.
    PERFORM set_config('request.headers', '{"x-zuka-contract":"0"}', true);
    BEGIN
        PERFORM public.initiate_ticket_purchase(
            '00000000-0000-0000-0000-000000000000'::uuid,
            '00000000-0000-0000-0000-000000000000'::uuid,
            '00000000-0000-0000-0000-000000000000'::uuid
        );
        RAISE EXCEPTION '[FAIL][9] below-floor client reached initiate_ticket_purchase';
    EXCEPTION
        WHEN SQLSTATE 'ZK426' THEN
            RAISE NOTICE '[PASS][9] money path refuses below-floor with ZK426';
        WHEN SQLSTATE '42501' THEN
            RAISE EXCEPTION '[FAIL][9] got 42501 — the guard did not fire first';
    END;

    -- [10] ENTRY path is guarded too
    BEGIN
        PERFORM public.check_in_ticket(
            '00000000-0000-0000-0000-000000000000'::uuid, '000000'
        );
        RAISE EXCEPTION '[FAIL][10] below-floor client reached check_in_ticket';
    EXCEPTION WHEN SQLSTATE 'ZK426' THEN
        RAISE NOTICE '[PASS][10] entry path refuses below-floor with ZK426';
    END;

    -- [11] and the free-claim money-adjacent path
    BEGIN
        PERFORM public.claim_free_ticket(
            '00000000-0000-0000-0000-000000000000'::uuid,
            '00000000-0000-0000-0000-000000000000'::uuid
        );
        RAISE EXCEPTION '[FAIL][11] below-floor client reached claim_free_ticket';
    EXCEPTION WHEN SQLSTATE 'ZK426' THEN
        RAISE NOTICE '[PASS][11] claim_free_ticket refuses below-floor with ZK426';
    END;

    -- [12] an AT-FLOOR client is NOT stopped by the guard. It will fail later
    -- for its own reasons (no such gathering) — the assertion is only that the
    -- failure is NOT ZK426, i.e. the guard let it through.
    PERFORM set_config('request.headers', '{"x-zuka-contract":"1"}', true);
    BEGIN
        PERFORM public.claim_free_ticket(
            '00000000-0000-0000-0000-000000000000'::uuid,
            '00000000-0000-0000-0000-000000000000'::uuid
        );
        RAISE NOTICE '[PASS][12] at-floor client passed the guard';
    EXCEPTION
        WHEN SQLSTATE 'ZK426' THEN
            RAISE EXCEPTION '[FAIL][12] at-floor client was refused as out of date';
        WHEN others THEN
            RAISE NOTICE '[PASS][12] at-floor client passed the guard (failed later on %)', SQLSTATE;
    END;

    PERFORM set_config('request.headers', '', true);
END $$;

DO $$
BEGIN
    -- [13] SERVICE_ROLE IS NOT A CLIENT. confirm_ticket_payment is invoked by
    -- supabase/functions/flutterwave-webhook/index.ts:24 — server-to-server,
    -- as service_role, sending NO x-zuka-contract header. Without an exemption
    -- the guard reads contract 0, raises ZK426, and PAYMENT CONFIRMATION
    -- BREAKS: Flutterwave says paid, ZUKA never issues the ticket.
    --
    -- The N-1 guard is about CLIENT versions. A webhook has no app version and
    -- cannot be out of date. Exempting service_role is semantically correct,
    -- not a loophole — and it grants nothing, since a compatibility check is
    -- not an authorisation check (authorisation stays with RLS).
    PERFORM set_config('request.headers', '', true);
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    BEGIN
        PERFORM public.confirm_ticket_payment(
            'ZK_NO_SUCH_TXREF', 'flw-0', 'successful', 1000::bigint, 'UGX'
        );
        RAISE NOTICE '[PASS][13] service_role passed the guard';
    EXCEPTION
        WHEN SQLSTATE 'ZK426' THEN
            RAISE EXCEPTION '[FAIL][13] service_role webhook was refused as out of date — the Flutterwave payment path is BROKEN';
        WHEN others THEN
            RAISE NOTICE '[PASS][13] service_role passed the guard (failed later on %)', SQLSTATE;
    END;

    -- [14] the exemption is role-scoped: an ordinary out-of-date client is
    -- still refused on the very same function.
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    BEGIN
        PERFORM public.confirm_ticket_payment(
            'ZK_NO_SUCH_TXREF', 'flw-0', 'successful', 1000::bigint, 'UGX'
        );
        RAISE EXCEPTION '[FAIL][14] below-floor authenticated client was NOT refused';
    EXCEPTION WHEN SQLSTATE 'ZK426' THEN
        RAISE NOTICE '[PASS][14] below-floor non-service_role still refused';
    END;

    PERFORM set_config('request.jwt.claim.role', '', true);
END $$;

DO $$
DECLARE v_n INT;
BEGIN
    PERFORM set_config('request.headers', '{"x-zuka-contract":"0"}', true);

    -- [15] ORGANISER WRITES refuse a below-floor client
    BEGIN
        PERFORM public.go_live('00000000-0000-0000-0000-000000000000'::uuid);
        RAISE EXCEPTION '[FAIL][15] below-floor client reached go_live';
    EXCEPTION WHEN SQLSTATE 'ZK426' THEN
        RAISE NOTICE '[PASS][15] go_live refuses below-floor with ZK426';
    END;

    BEGIN
        PERFORM public.amend_tier(
            '00000000-0000-0000-0000-000000000000'::uuid, NULL, NULL, NULL, NULL
        );
        RAISE EXCEPTION '[FAIL][16] below-floor client reached amend_tier';
    EXCEPTION WHEN SQLSTATE 'ZK426' THEN
        RAISE NOTICE '[PASS][16] amend_tier refuses below-floor with ZK426';
    END;

    -- [17] OPEN PATHS STAY OPEN. Zero-login discovery is a sacred MVP proof;
    -- a version wall in front of browsing would regress a constitutional
    -- invariant, not add safety. This is the negative case that stops the
    -- guarded set quietly growing to swallow discovery.
    SELECT count(*) INTO v_n FROM public.discovery_feed(NULL);
    RAISE NOTICE '[PASS][17] discovery_feed still serves a below-floor client (% rows)', v_n;

    -- [18] my_tickets stays open too — blocking someone from seeing their own
    -- ticket AT THE GATE because their app is one version behind is worse than
    -- a stale render. Read paths degrade; they do not block.
    BEGIN
        PERFORM public.my_tickets();
        RAISE NOTICE '[PASS][18] my_tickets still serves a below-floor client';
    EXCEPTION
        WHEN SQLSTATE 'ZK426' THEN
            RAISE EXCEPTION '[FAIL][18] my_tickets was version-walled — read paths must degrade, not block';
        WHEN others THEN
            RAISE NOTICE '[PASS][18] my_tickets not version-walled (failed later on %)', SQLSTATE;
    END;

    PERFORM set_config('request.headers', '', true);
END $$;

-- ── Grant hygiene: the definitive four-grantee lock ────────────────────────
-- MIGRATION_GRANT_CONVENTION.md: neither single-form REVOKE is sufficient.
-- Nine of the ten guarded functions shipped with the two-grantee form
-- (`FROM PUBLIC, anon`), leaving service_role's create-time grant standing.
DO $$
DECLARE
    r        RECORD;
    v_leaks  TEXT := '';
BEGIN
    -- [19] the SEVEN with no server-side caller must NOT be service_role-callable
    FOR r IN
        SELECT * FROM (VALUES
            ('public.amend_tier(uuid,text,bigint,integer,integer)'),
            ('public.check_in_ticket(uuid,text)'),
            ('public.claim_free_ticket(uuid,uuid)'),
            ('public.create_gathering(uuid,uuid,text,timestamptz,timestamptz,text[],text,uuid)'),
            ('public.create_scanner_session(uuid,text,text[])'),
            ('public.create_tier(uuid,text,bigint,integer,uuid,integer)'),
            ('public.go_live(uuid)')
        ) AS t(sig)
    LOOP
        IF has_function_privilege('service_role', r.sig, 'EXECUTE') THEN
            v_leaks := v_leaks || r.sig || ' ';
        END IF;
    END LOOP;
    IF v_leaks <> '' THEN
        RAISE EXCEPTION '[FAIL][19] service_role still holds EXECUTE on: %', v_leaks;
    END IF;
    RAISE NOTICE '[PASS][19] all seven no-server-caller RPCs are service_role-locked';

    -- [20] the TWO with real Edge Function callers MUST KEEP service_role.
    -- initiate-flutterwave-payment/index.ts:78 and flutterwave-webhook both use
    -- SUPABASE_SERVICE_ROLE_KEY. Revoking either breaks the payment path — this
    -- assertion exists so a future "tidy up the grants" sweep cannot do it.
    IF NOT has_function_privilege('service_role',
           'public.confirm_ticket_payment(text,text,text,bigint,text)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][20] confirm_ticket_payment lost service_role — the Flutterwave WEBHOOK is broken';
    END IF;
    IF NOT has_function_privilege('service_role',
           'public.initiate_ticket_purchase(uuid,uuid,uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][20] initiate_ticket_purchase lost service_role — payment INITIATION is broken';
    END IF;
    RAISE NOTICE '[PASS][20] both Edge-Function-called RPCs retain service_role';

    -- [21] client roles are unchanged — the repair must not narrow real access.
    -- check_in_ticket is anon-callable BY DESIGN: gate operators scan with a
    -- 6-digit PIN and no ZUKA account.
    IF NOT has_function_privilege('anon', 'public.check_in_ticket(uuid,text)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][21] check_in_ticket lost anon — gate operators cannot scan';
    END IF;
    IF NOT has_function_privilege('authenticated', 'public.go_live(uuid)', 'EXECUTE')
       OR NOT has_function_privilege('authenticated', 'public.create_tier(uuid,text,bigint,integer,uuid,integer)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][21] an organiser write lost authenticated EXECUTE';
    END IF;
    RAISE NOTICE '[PASS][21] anon + authenticated access preserved';
END $$;

ROLLBACK;
