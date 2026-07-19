-- =====================================================================
-- S038 (tx-ref-payments-index) — payment-confirm tx_ref lookup index suite
-- Suite file s030 (next sequential suite; suite counter, not session id —
--   RS037 added s029). Review owed: RS038.
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migration under test):
--   20260715120000_ticket_tx_ref_index.sql
--     → UNIQUE partial expression index on (attributes->>'tx_ref')
--       WHERE (attributes->>'tx_ref') IS NOT NULL
--
-- Posture: demo-skeptic. Every "can" gets its "cannot". The index is asserted
-- STRUCTURALLY (pg_indexes/pg_get_indexdef) so the suite hard-fails if a future
-- migration drops or alters it; the UNIQUE invariant is proven by a rejected
-- duplicate; the partial exemption is proven by co-existing NULL-tx_ref rows;
-- and planner usability is proven by an enable_seqscan=off EXPLAIN that names
-- the index (a deterministic proof the seq-scan gap is closed — cost-based plan
-- choice on a tiny fixture is NOT relied on).
--
-- Assertions:
--   [1] ticket_tx_ref_idx exists, is UNIQUE, is PARTIAL (WHERE …IS NOT NULL),
--       and is on the EXPRESSION (attributes->>'tx_ref') — not a column.
--       Hard-fails if the index is ever dropped/renamed/altered.
--   [2] UNIQUE enforcement: a second ticket carrying an already-issued tx_ref
--       is REJECTED with unique_violation (SQLSTATE 23505) — replay integrity.
--   [3] PARTIAL exemption: multiple tickets with NO tx_ref (comp/free) coexist
--       — the NULLs are excluded from the index and never collide.
--   [4] Planner usability: with enable_seqscan off, the confirm predicate
--       (…WHERE attributes->>'tx_ref' = $1) plans an Index Scan on
--       ticket_tx_ref_idx — the seq-scan → index-scan closure this session
--       exists to make.
--   [5] Non-regression: confirm_ticket_payment still LOCATES the ticket by
--       tx_ref and issues it (MVP Proof 3 step 2 intact) — the index changed
--       no function body.
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE: entire suite runs inside ONE ROLLBACK transaction.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXTURES (suffix ...0038): organiser + buyer, one LIVE discoverable
-- gathering, one active tier @ 5000 UGX. Buyer purchases one ticket via the
-- real initiate_ticket_purchase RPC → a genuine 'ZKA-'||uuid tx_ref.
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0038'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0038');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111110038',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0038', 'Organiser S038', '+256700000381', true),
    ('22222222-2222-2222-2222-222222220038',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0038', 'Buyer S038', '+256700000382', true);

INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES
    ('33333333-3333-3333-3333-333333330038'::uuid, 'Venue KLA S038', 'venue-kla-s038', true,
     ST_SetSRID(ST_MakePoint(32.5825, 0.3476), 4326)::geography);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('44444444-0038-0000-0000-000000000001'::uuid,
     '33333333-3333-3333-3333-333333330038'::uuid, '11111111-1111-1111-1111-111111110038',
     'Index Test S038', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours',
     'LIVE', true, 'physical', ARRAY['concert']);

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
VALUES
    ('55555555-0038-0000-0000-000000000001'::uuid,
     '44444444-0038-0000-0000-000000000001'::uuid, 'GA', 5000, 50, true);

-- Buyer purchases one ticket → real tx_ref (stashed for later assertions).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0038';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0038-0000-0000-000000000001'::uuid, '55555555-0038-0000-0000-000000000001'::uuid);
    PERFORM set_config('s038.tid',   v_tid::text, false);
    PERFORM set_config('s038.txref', v_txref,     false);
    RAISE NOTICE '[SETUP] purchased ticket=% tx_ref=% (PAYMENT_PENDING)', v_tid, v_txref;
END $$;
RESET ROLE;   -- back to postgres (superuser) → RLS bypassed for direct inserts

-- =========================================================================
-- [1] STRUCTURAL — the index exists, UNIQUE, partial, on the expression.
-- =========================================================================
DO $$
DECLARE v_def TEXT;
BEGIN
    SELECT pg_get_indexdef(c.oid) INTO v_def
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE c.relname = 'ticket_tx_ref_idx' AND n.nspname = 'public';

    IF v_def IS NULL THEN
        RAISE EXCEPTION '[FAIL][1] ticket_tx_ref_idx does not exist';
    END IF;
    IF position('UNIQUE' in v_def) = 0 THEN
        RAISE EXCEPTION '[FAIL][1] index is not UNIQUE: %', v_def;
    END IF;
    IF position('attributes ->> ''tx_ref''' in v_def) = 0 THEN
        RAISE EXCEPTION '[FAIL][1] index is not on the (attributes->>''tx_ref'') expression: %', v_def;
    END IF;
    IF position('WHERE' in v_def) = 0 OR position('IS NOT NULL' in v_def) = 0 THEN
        RAISE EXCEPTION '[FAIL][1] index is not partial (WHERE …IS NOT NULL): %', v_def;
    END IF;
    RAISE NOTICE '[PASS][1] ticket_tx_ref_idx present, UNIQUE, partial, on (attributes->>''tx_ref''): %', v_def;
END $$;

-- =========================================================================
-- [2] UNIQUE ENFORCEMENT — a duplicate tx_ref is rejected (23505).
-- =========================================================================
DO $$
DECLARE v_rejected BOOLEAN := false;
BEGIN
    BEGIN
        INSERT INTO public.ticket (gathering_id, ticket_type, attributes)
        VALUES ('44444444-0038-0000-0000-000000000001'::uuid, 'standard',
                jsonb_build_object('tx_ref', current_setting('s038.txref')));
    EXCEPTION WHEN unique_violation THEN
        v_rejected := true;
    END;

    IF v_rejected THEN
        RAISE NOTICE '[PASS][2] duplicate tx_ref INSERT rejected (unique_violation) — replay integrity holds';
    ELSE
        RAISE EXCEPTION '[FAIL][2] duplicate tx_ref INSERT was ACCEPTED — UNIQUE not enforced';
    END IF;
END $$;

-- =========================================================================
-- [3] PARTIAL EXEMPTION — many NULL-tx_ref tickets coexist (comp/free).
-- =========================================================================
DO $$
DECLARE v_before INT; v_after INT;
BEGIN
    SELECT count(*) INTO v_before FROM public.ticket
        WHERE gathering_id = '44444444-0038-0000-0000-000000000001'::uuid
          AND attributes->>'tx_ref' IS NULL;

    -- Two comp tickets, neither carrying a tx_ref (attributes defaults to '{}').
    INSERT INTO public.ticket (gathering_id, ticket_type)
    VALUES ('44444444-0038-0000-0000-000000000001'::uuid, 'comp'),
           ('44444444-0038-0000-0000-000000000001'::uuid, 'comp');

    SELECT count(*) INTO v_after FROM public.ticket
        WHERE gathering_id = '44444444-0038-0000-0000-000000000001'::uuid
          AND attributes->>'tx_ref' IS NULL;

    IF v_after = v_before + 2 THEN
        RAISE NOTICE '[PASS][3] two NULL-tx_ref tickets inserted without collision (partial index exempts NULLs)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] NULL-tx_ref insert count wrong: before=% after=% (expected +2)', v_before, v_after;
    END IF;
END $$;

-- =========================================================================
-- [4] PLANNER USABILITY — with seqscan off, the confirm predicate plans an
--     Index Scan on ticket_tx_ref_idx (closes the seq-scan gap R007-F2).
-- =========================================================================
DO $$
DECLARE v_line TEXT; v_plan TEXT := '';
BEGIN
    SET LOCAL enable_seqscan = off;
    FOR v_line IN
        EXECUTE format(
            'EXPLAIN SELECT id FROM public.ticket WHERE attributes->>''tx_ref'' = %L',
            current_setting('s038.txref'))
    LOOP
        v_plan := v_plan || v_line || E'\n';
    END LOOP;

    IF position('ticket_tx_ref_idx' in v_plan) > 0 THEN
        RAISE NOTICE '[PASS][4] confirm predicate planned via ticket_tx_ref_idx (Index Scan) — seq-scan gap closed. Plan:%', E'\n' || v_plan;
    ELSE
        RAISE EXCEPTION '[FAIL][4] confirm predicate did NOT use ticket_tx_ref_idx (seq scan). Plan:%', E'\n' || v_plan;
    END IF;
END $$;

-- =========================================================================
-- [5] NON-REGRESSION — confirm_ticket_payment still locates the ticket by
--     tx_ref and issues it (index changed no function body).
-- =========================================================================
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s038.txref'), 'flw-s038', 'successful', 5000, 'UGX');

    IF v_status = 'ISSUED' THEN
        RAISE NOTICE '[PASS][5] confirm_ticket_payment located ticket by tx_ref → ISSUED (MVP Proof 3 step 2 intact)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] confirm_ticket_payment status=% (expected ISSUED) — lookup broken', v_status;
    END IF;
END $$;

ROLLBACK;
