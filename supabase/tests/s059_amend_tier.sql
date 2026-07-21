-- =====================================================================
-- S059 (tier-amend-after-golive-backend) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S059. Suite file: s059 (one file per feature session).
--
-- Scope (migration under test):
--   20260718150000_fn_amend_tier.sql
--     amend_tier(p_tier_id, p_tier_name, p_price_ugx, p_capacity) —
--     SECURITY DEFINER, caller-scoped via auth.uid() -> person, organiser-owned,
--     partial-update (NULL = unchanged), appends TierAmended (ADR-015).
--
-- WHY: gathering_tier had zero client UPDATE policy. This is the one guarded
--   write path that lets an organiser fix a name/price/capacity typo after
--   go-live. The load-bearing invariants: caller isolation (only the organiser
--   amends), the capacity floor (never below tickets_sold, reject-only, no
--   revocation — ADR-014), the free/paid price partition (no boundary crossing),
--   vendor tiers rejected, receipts immutable, and a TierAmended event APPENDED
--   (never an UPDATE of GatheringTierCreated — ADR-015).
--
-- FIXTURE: organiser A owns gathering G with tiers:
--   PAID   (price 5000, capacity 10, tickets_sold 3)  — the main amend target
--   FREE   (price 0,    capacity 5,  tickets_sold 0)  — partition tests
--   VEND   (a vendor tier, vendor_category_id set)    — vendor-reject test
--   Organiser B owns nothing on G (the non-organiser).
--   Caller D is an auth.users row with NO Person (person-less).
--   One ISSUED ticket on PAID with price_ugx 5000 (the immutable-receipt test).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1]  HAPPY PATH: organiser amends name + price(same side) + capacity(>=sold);
--        the row reflects all three; a TierAmended event is APPENDED with
--        before/after per amended field; the returned row echoes the new state.
--   [2]  PARTIAL UPDATE: amend ONLY the name -> price + capacity unchanged.
--   [3]  NON-ORGANISER rejected (insufficient_privilege).
--   [4]  PERSON-LESS authed rejected (insufficient_privilege), not a silent pass.
--   [5]  EMPTY amend (all NULL) rejected (check_violation).
--   [6]  UNKNOWN tier id rejected (no_data_found).
--   [7]  CAPACITY FLOOR: p_capacity < tickets_sold rejected (check_violation);
--        capacity unchanged AND no ticket revoked (ADR-014).
--   [8]  CAPACITY == tickets_sold is allowed (the exact floor).
--   [9]  PRICE PARTITION free->paid rejected (check_violation).
--   [10] PRICE PARTITION paid->free rejected (check_violation).
--   [11] SAME-SIDE price change (paid->paid) allowed.
--   [12] VENDOR tier rejected (check_violation).
--   [13] RECEIPTS IMMUTABLE: an ISSUED ticket's price_ugx is unchanged after the
--        tier's live price changes.
--   [14] APPEND-ONLY: TierAmended is an INSERT; the prior GatheringTierCreated row
--        is untouched, and a raw UPDATE of the event is blocked by the trigger.
--   [15] EFFECTIVE ACL (teeth): anon=f, authenticated=t, service_role=f.
--   [16] ANON EXECUTE DENIED at runtime (insufficient_privilege).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0059)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('05900000-0000-0000-0000-0000000000a0'),  -- organiser A
    ('05900000-0000-0000-0000-0000000000b0'),  -- organiser B (non-organiser of G)
    ('05900000-0000-0000-0000-0000000000d0');  -- caller D (auth.users, NO Person)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('05900000-0000-0000-0000-0000000000aa','05900000-0000-0000-0000-0000000000a0','Organiser A S059','+256700000590',true),
    ('05900000-0000-0000-0000-0000000000bb','05900000-0000-0000-0000-0000000000b0','Organiser B S059','+256700000591',true);
    -- NOTE: no Person for D (05900000-...-d0) — the person-less authed case.

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('61590000-0000-0000-0000-000000000001', NULL,
     '05900000-0000-0000-0000-0000000000aa','A gathering S059', now()-interval '1h', now()+interval '4h',
     'LIVE', true,'physical',ARRAY['concert'], NULL);

INSERT INTO public.vendor_category (id, name, trackability_level)
VALUES ('7c590000-0000-0000-0000-000000000001','Food S059','fully')
ON CONFLICT (name) DO NOTHING;

-- Tiers. tickets_sold set explicitly to make the capacity-floor teeth real.
INSERT INTO public.gathering_tier
    (id, gathering_id, tier_name, price_ugx, capacity, tickets_sold, is_active, vendor_category_id)
VALUES
    ('71590000-0000-0000-0000-000000000001','61590000-0000-0000-0000-000000000001','Ordinary', 5000, 10, 3, true,  NULL),  -- PAID
    ('71590000-0000-0000-0000-000000000002','61590000-0000-0000-0000-000000000001','Free RSVP',   0,  5, 0, true,  NULL),  -- FREE
    ('71590000-0000-0000-0000-000000000003','61590000-0000-0000-0000-000000000001','Food stall',  0, NULL, 0, true,
     '7c590000-0000-0000-0000-000000000001');                                                                              -- VENDOR

-- One ISSUED ticket on the PAID tier at its current price (immutable-receipt test).
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token, attributes)
VALUES
    ('7d590000-0000-0000-0000-000000000001','61590000-0000-0000-0000-000000000001',
     '05900000-0000-0000-0000-0000000000bb','05900000-0000-0000-0000-0000000000bb',
     'standard','ISSUED','purchase', 5000, gen_random_uuid(),
     jsonb_build_object('tier_id','71590000-0000-0000-0000-000000000001'));

-- A prior GatheringTierCreated event for the PAID tier, so [14] can prove that an
-- amend NEVER rewrites the created event (append-only isolation, ADR-015). Without
-- a real created row the "prior GatheringTierCreated row is untouched" clause would
-- be vacuous — the fixture seeds tiers by direct INSERT and emits no such event
-- otherwise (RS059-F1). Its exact payload is asserted byte-unchanged in [14].
INSERT INTO public.domain_events
    (aggregate_type, aggregate_id, event_type, event_version, payload, metadata, recorded_by)
VALUES
    ('GatheringTier','71590000-0000-0000-0000-000000000001','GatheringTierCreated', 1,
     jsonb_build_object('tier_id','71590000-0000-0000-0000-000000000001',
                        'price_ugx',5000,'capacity',10,'tier_name','Ordinary'),
     '{}'::jsonb, '05900000-0000-0000-0000-0000000000aa');

-- Helper: run as organiser A / B / D.
-- (inline SET LOCAL per assertion below; no function needed.)

-- =========================================================================
-- [1] HAPPY PATH — amend name + price(same side) + capacity(>=sold).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE
    v_ret_name TEXT; v_ret_price BIGINT; v_ret_cap INT; v_ret_sold INT;
    v_row_name TEXT; v_row_price BIGINT; v_row_cap INT;
    v_ev JSONB;
BEGIN
    SELECT r.tier_name, r.price_ugx, r.capacity, r.tickets_sold
      INTO v_ret_name, v_ret_price, v_ret_cap, v_ret_sold
      FROM public.amend_tier(
             '71590000-0000-0000-0000-000000000001'::uuid,
             'Ordinary+', 6000::bigint, 8) r;

    SELECT tier_name, price_ugx, capacity
      INTO v_row_name, v_row_price, v_row_cap
      FROM public.gathering_tier WHERE id = '71590000-0000-0000-0000-000000000001';

    -- Select THIS amend's event by its unique post-state (after-name 'Ordinary+'),
    -- NOT by physical row order. ctid is a physical locator with no insertion-order
    -- guarantee (page fill / slot reuse) — a logical predicate is deterministic
    -- across a clean-apply table and a fragmented dev DB alike (RS059-F2).
    SELECT payload INTO v_ev
      FROM public.domain_events
     WHERE aggregate_id = '71590000-0000-0000-0000-000000000001'
       AND event_type = 'TierAmended'
       AND payload->'changes'->'tier_name'->>'after' = 'Ordinary+';

    IF v_row_name = 'Ordinary+' AND v_row_price = 6000 AND v_row_cap = 8
       AND v_ret_name = 'Ordinary+' AND v_ret_price = 6000 AND v_ret_cap = 8 AND v_ret_sold = 3
       AND v_ev->'changes'->'tier_name'->>'before' = 'Ordinary'
       AND v_ev->'changes'->'tier_name'->>'after'  = 'Ordinary+'
       AND (v_ev->'changes'->'price_ugx'->>'before')::bigint = 5000
       AND (v_ev->'changes'->'price_ugx'->>'after')::bigint  = 6000
       AND (v_ev->'changes'->'capacity'->>'before')::int = 10
       AND (v_ev->'changes'->'capacity'->>'after')::int  = 8
       AND v_ev->>'amended_by' = '05900000-0000-0000-0000-0000000000aa'
    THEN
        RAISE NOTICE '[PASS][1] happy path: row amended (name/price/capacity), returned row echoes new state, TierAmended has correct before/after + amended_by';
    ELSE
        RAISE EXCEPTION '[FAIL][1] row(%,%,%) ret(%,%,%,%) event=%',
            v_row_name, v_row_price, v_row_cap, v_ret_name, v_ret_price, v_ret_cap, v_ret_sold, v_ev;
    END IF;
END $$;

-- =========================================================================
-- [2] PARTIAL UPDATE — amend ONLY the name; price + capacity unchanged.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_price BIGINT; v_cap INT; v_name TEXT; v_changes JSONB;
BEGIN
    PERFORM public.amend_tier('71590000-0000-0000-0000-000000000001'::uuid, 'VIP', NULL, NULL);
    SELECT tier_name, price_ugx, capacity INTO v_name, v_price, v_cap
      FROM public.gathering_tier WHERE id = '71590000-0000-0000-0000-000000000001';
    -- Deterministic select of THIS amend's event by its unique post-state
    -- (after-name 'VIP'), not physical ctid order (RS059-F2).
    SELECT payload->'changes' INTO v_changes
      FROM public.domain_events
     WHERE aggregate_id = '71590000-0000-0000-0000-000000000001'
       AND event_type = 'TierAmended'
       AND payload->'changes'->'tier_name'->>'after' = 'VIP';
    -- price/capacity carried over from [1] (6000 / 8) and MUST be unchanged; the
    -- event's changes object must contain ONLY tier_name.
    IF v_name = 'VIP' AND v_price = 6000 AND v_cap = 8
       AND v_changes ? 'tier_name' AND NOT (v_changes ? 'price_ugx') AND NOT (v_changes ? 'capacity')
    THEN
        RAISE NOTICE '[PASS][2] partial update: only name changed, price/capacity untouched, event changes = {tier_name} only';
    ELSE
        RAISE EXCEPTION '[FAIL][2] name=% price=% cap=% changes=%', v_name, v_price, v_cap, v_changes;
    END IF;
END $$;

-- =========================================================================
-- [3] NON-ORGANISER rejected (insufficient_privilege).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000b0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.amend_tier('71590000-0000-0000-0000-000000000001'::uuid, 'Hijacked', NULL, NULL);
        v_msg := 'NON-ORGANISER SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][3] non-organiser amend denied (insufficient_privilege)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [4] PERSON-LESS authed rejected (insufficient_privilege).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000d0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.amend_tier('71590000-0000-0000-0000-000000000001'::uuid, 'Ghost', NULL, NULL);
        v_msg := 'PERSON-LESS SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][4] person-less authed caller denied (insufficient_privilege) — a write path is never a clean empty';
    ELSE
        RAISE EXCEPTION '[FAIL][4] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [5] EMPTY amend (all NULL) rejected (check_violation).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.amend_tier('71590000-0000-0000-0000-000000000001'::uuid, NULL, NULL, NULL);
        v_msg := 'EMPTY AMEND SUCCEEDED';
    EXCEPTION WHEN check_violation THEN v_msg := 'rejected';
    END;
    IF v_msg = 'rejected' THEN
        RAISE NOTICE '[PASS][5] all-NULL amend rejected (check_violation) — no empty event';
    ELSE
        RAISE EXCEPTION '[FAIL][5] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [6] UNKNOWN tier id rejected (no_data_found).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.amend_tier('71590000-0000-0000-0000-0000deadbeef'::uuid, 'X', NULL, NULL);
        v_msg := 'UNKNOWN TIER SUCCEEDED';
    EXCEPTION WHEN no_data_found THEN v_msg := 'not found';
    END;
    IF v_msg = 'not found' THEN
        RAISE NOTICE '[PASS][6] unknown tier id rejected (no_data_found)';
    ELSE
        RAISE EXCEPTION '[FAIL][6] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [7] CAPACITY FLOOR — p_capacity < tickets_sold rejected; capacity unchanged AND
--     no ticket revoked (ADR-014). PAID tier has tickets_sold = 3, capacity = 8.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_msg TEXT; v_cap INT; v_issued INT;
BEGIN
    BEGIN
        PERFORM public.amend_tier('71590000-0000-0000-0000-000000000001'::uuid, NULL, NULL, 2);  -- 2 < sold 3
        v_msg := 'FLOOR BREACH SUCCEEDED';
    EXCEPTION WHEN check_violation THEN v_msg := 'rejected';
    END;
    SELECT capacity INTO v_cap FROM public.gathering_tier WHERE id = '71590000-0000-0000-0000-000000000001';
    SELECT count(*) INTO v_issued FROM public.ticket
      WHERE gathering_id = '61590000-0000-0000-0000-000000000001' AND status = 'ISSUED';
    IF v_msg = 'rejected' AND v_cap = 8 AND v_issued = 1 THEN
        RAISE NOTICE '[PASS][7] capacity below tickets_sold rejected (check_violation); capacity stayed 8; the ISSUED ticket was NOT revoked (ADR-014)';
    ELSE
        RAISE EXCEPTION '[FAIL][7] msg=% capacity=% issued=% (want rejected,8,1)', v_msg, v_cap, v_issued;
    END IF;
END $$;

-- =========================================================================
-- [8] CAPACITY == tickets_sold is allowed (the exact floor, 3 == 3).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_cap INT;
BEGIN
    PERFORM public.amend_tier('71590000-0000-0000-0000-000000000001'::uuid, NULL, NULL, 3);  -- exactly sold
    SELECT capacity INTO v_cap FROM public.gathering_tier WHERE id = '71590000-0000-0000-0000-000000000001';
    IF v_cap = 3 THEN
        RAISE NOTICE '[PASS][8] capacity == tickets_sold (3) is allowed — the floor is inclusive';
    ELSE
        RAISE EXCEPTION '[FAIL][8] capacity=% (want 3)', v_cap;
    END IF;
END $$;

-- =========================================================================
-- [9] PRICE PARTITION free->paid rejected (check_violation). FREE tier (price 0).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_msg TEXT; v_price BIGINT;
BEGIN
    BEGIN
        PERFORM public.amend_tier('71590000-0000-0000-0000-000000000002'::uuid, NULL, 3000::bigint, NULL);
        v_msg := 'FREE->PAID SUCCEEDED';
    EXCEPTION WHEN check_violation THEN v_msg := 'rejected';
    END;
    SELECT price_ugx INTO v_price FROM public.gathering_tier WHERE id = '71590000-0000-0000-0000-000000000002';
    IF v_msg = 'rejected' AND v_price = 0 THEN
        RAISE NOTICE '[PASS][9] free->paid crossing rejected (check_violation); price stayed 0';
    ELSE
        RAISE EXCEPTION '[FAIL][9] msg=% price=% (want rejected,0)', v_msg, v_price;
    END IF;
END $$;

-- =========================================================================
-- [10] PRICE PARTITION paid->free rejected (check_violation). PAID tier now 6000.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_msg TEXT; v_price BIGINT;
BEGIN
    BEGIN
        PERFORM public.amend_tier('71590000-0000-0000-0000-000000000001'::uuid, NULL, 0::bigint, NULL);
        v_msg := 'PAID->FREE SUCCEEDED';
    EXCEPTION WHEN check_violation THEN v_msg := 'rejected';
    END;
    SELECT price_ugx INTO v_price FROM public.gathering_tier WHERE id = '71590000-0000-0000-0000-000000000001';
    IF v_msg = 'rejected' AND v_price = 6000 THEN
        RAISE NOTICE '[PASS][10] paid->free crossing rejected (check_violation); price stayed 6000';
    ELSE
        RAISE EXCEPTION '[FAIL][10] msg=% price=% (want rejected,6000)', v_msg, v_price;
    END IF;
END $$;

-- =========================================================================
-- [11] SAME-SIDE price change (paid->paid) allowed. 6000 -> 7500.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_price BIGINT;
BEGIN
    PERFORM public.amend_tier('71590000-0000-0000-0000-000000000001'::uuid, NULL, 7500::bigint, NULL);
    SELECT price_ugx INTO v_price FROM public.gathering_tier WHERE id = '71590000-0000-0000-0000-000000000001';
    IF v_price = 7500 THEN
        RAISE NOTICE '[PASS][11] same-side paid->paid price change (6000->7500) allowed';
    ELSE
        RAISE EXCEPTION '[FAIL][11] price=% (want 7500)', v_price;
    END IF;
END $$;

-- =========================================================================
-- [12] VENDOR tier rejected (check_violation).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05900000-0000-0000-0000-0000000000a0';
-- role stays postgres; auth.uid() reads request.jwt.claim.sub set above (postgres
-- bypasses the EXECUTE grant AND can read domain_events for the assertions; the
-- grant matrix itself is proven by [15] has_function_privilege + [16] real anon).
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.amend_tier('71590000-0000-0000-0000-000000000003'::uuid, 'Amended vendor', NULL, NULL);
        v_msg := 'VENDOR AMEND SUCCEEDED';
    EXCEPTION WHEN check_violation THEN v_msg := 'rejected';
    END;
    IF v_msg = 'rejected' THEN
        RAISE NOTICE '[PASS][12] vendor tier rejected (check_violation) — vendor amendment is a separate concern';
    ELSE
        RAISE EXCEPTION '[FAIL][12] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [13] RECEIPTS IMMUTABLE — the ISSUED ticket's price_ugx (5000) is unchanged even
--      though the tier's live price has moved (now 7500 from [11]).
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_ticket_price BIGINT; v_tier_price BIGINT;
BEGIN
    SELECT price_ugx INTO v_ticket_price FROM public.ticket WHERE id = '7d590000-0000-0000-0000-000000000001';
    SELECT price_ugx INTO v_tier_price  FROM public.gathering_tier WHERE id = '71590000-0000-0000-0000-000000000001';
    IF v_ticket_price = 5000 AND v_tier_price = 7500 THEN
        RAISE NOTICE '[PASS][13] receipt immutable: ticket.price_ugx stayed 5000 while tier.price_ugx moved to 7500';
    ELSE
        RAISE EXCEPTION '[FAIL][13] ticket_price=% tier_price=% (want 5000, 7500)', v_ticket_price, v_tier_price;
    END IF;
END $$;

-- =========================================================================
-- [14] APPEND-ONLY — TierAmended is APPENDED; the prior GatheringTierCreated row is
--      untouched, and a raw UPDATE of a domain event is blocked by the trigger.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_amended INT; v_created INT; v_blocked TEXT;
BEGIN
    SELECT count(*) INTO v_amended FROM public.domain_events
      WHERE aggregate_type = 'GatheringTier' AND aggregate_id = '71590000-0000-0000-0000-000000000001'
        AND event_type = 'TierAmended';
    -- (>= 4 TierAmended rows: [1] name+price+cap, [2] name, [8] capacity, [11] price.)
    -- The prior GatheringTierCreated event (seeded in the fixture) must survive every
    -- amend byte-unchanged — amend appends TierAmended and never rewrites the created
    -- event (append-only isolation, ADR-015). Assert the exact row still exists with
    -- its original payload (RS059-F1: this was a dead, aggregate-unscoped tautology).
    SELECT count(*) INTO v_created FROM public.domain_events
      WHERE aggregate_type = 'GatheringTier'
        AND aggregate_id = '71590000-0000-0000-0000-000000000001'
        AND event_type = 'GatheringTierCreated'
        AND payload = jsonb_build_object('tier_id','71590000-0000-0000-0000-000000000001',
                                         'price_ugx',5000,'capacity',10,'tier_name','Ordinary');
    BEGIN
        UPDATE public.domain_events SET payload = '{}'::jsonb
         WHERE aggregate_id = '71590000-0000-0000-0000-000000000001' AND event_type = 'TierAmended';
        v_blocked := 'UPDATE ALLOWED (append-only VIOLATED)';
    EXCEPTION WHEN OTHERS THEN v_blocked := 'blocked';
    END;
    IF v_amended >= 4 AND v_created = 1 AND v_blocked = 'blocked' THEN
        RAISE NOTICE '[PASS][14] % TierAmended rows appended; the prior GatheringTierCreated event is byte-unchanged; domain_events UPDATE blocked by the append-only trigger (ADR-015)', v_amended;
    ELSE
        RAISE EXCEPTION '[FAIL][14] amended=% created_unchanged=% blocked=% (want >=4, 1, blocked)', v_amended, v_created, v_blocked;
    END IF;
END $$;

-- =========================================================================
-- [15] EFFECTIVE ACL (teeth) — 4-role lock: anon=f, authenticated=t, service_role=f.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN; v_svc BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon',          'public.amend_tier(uuid,text,bigint,integer,integer)','EXECUTE');
    v_auth := has_function_privilege('authenticated', 'public.amend_tier(uuid,text,bigint,integer,integer)','EXECUTE');
    v_svc  := has_function_privilege('service_role',  'public.amend_tier(uuid,text,bigint,integer,integer)','EXECUTE');
    IF v_anon = false AND v_auth = true AND v_svc = false THEN
        RAISE NOTICE '[PASS][15] effective ACL: anon=f, authenticated=t, service_role=f (4-role lock verified, not inferred)';
    ELSE
        RAISE EXCEPTION '[FAIL][15] anon=% auth=% svc=% (want f,t,f)', v_anon, v_auth, v_svc;
    END IF;
END $$;

-- =========================================================================
-- [16] ANON EXECUTE DENIED at runtime.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.amend_tier('71590000-0000-0000-0000-000000000001'::uuid, 'Anon', NULL, NULL);
        v_msg := 'ANON EXECUTE SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][16] anon EXECUTE denied (insufficient_privilege) — amend is closed to anon';
    ELSE
        RAISE EXCEPTION '[FAIL][16] %', v_msg;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S059] all assertions passed — amend_tier is caller-scoped, organiser-owned, anon-locked, capacity-floored (reject-only), price-partitioned, vendor-rejected, receipt-immutable, and append-only';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S059 (s059) suite complete (transaction rolled back; no test data persisted) ---'
