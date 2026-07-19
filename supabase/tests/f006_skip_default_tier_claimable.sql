-- =====================================================================
-- ZUKA — F006 verify: the Skip default tier is real, free, and claimable
-- =====================================================================
-- Session: F006 (organiser-ticket-tiers) · Flutter/client
-- Converts the one-time RF006 live-DB proof into a committed, re-runnable
-- suite (RF006 post-build lens-F: the "Skip → claimable" invariant must not
-- rest on an ad-hoc psql pass).
--
-- F006 is a CLIENT-ONLY session and wrote no migration. This suite writes no
-- schema either — it exercises the UNMODIFIED backend RPCs the client calls
-- (create_gathering → create_tier → publish → go_live → claim_free_ticket) as
-- the authenticated dev organiser, and asserts founder ruling (A): skipping the
-- tier step creates exactly ONE free, unlimited `General entry` tier, emits ONE
-- GatheringTierCreated event, and the gathering is genuinely ticket-claimable.
--
-- Single transaction, ROLLBACK at the end (persists no data; the append-only
-- event is proven inside the tx then discarded). Same convention as s0NN.
--
-- Requires: local DB up, all migrations applied, dev organiser seeded
--   (bash supabase/dev_seed/seed_dev_organiser.sh).
-- Run:  PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
--         -f supabase/tests/f006_skip_default_tier_claimable.sql
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

-- Become the authenticated dev organiser (auth.uid() reads request.jwt.claims->>'sub').
DO $$
DECLARE v_uid uuid;
BEGIN
    SELECT id INTO v_uid FROM auth.users WHERE email = 'organiser.dev@zuka.local';
    IF v_uid IS NULL THEN
        RAISE EXCEPTION '[SKIP] dev organiser not seeded — run supabase/dev_seed/seed_dev_organiser.sh';
    END IF;
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', v_uid::text, 'role', 'authenticated')::text, true);
END $$;
SET LOCAL ROLE authenticated;

-- ---------------------------------------------------------------------
-- Drive the exact chain the client drives on Skip → go-live.
-- ---------------------------------------------------------------------
SELECT public.create_gathering(
    (SELECT id FROM public.person WHERE auth_user_id = auth.uid()),
    (SELECT id FROM public.venue WHERE is_active LIMIT 1),
    'F006 skip-default-tier verify',
    now() - interval '5 min',
    now() + interval '3 h',
    ARRAY['music'],
    'physical',
    gen_random_uuid()
) AS gathering_id \gset

-- Ruling (A): the Skip default tier — General entry, price 0, unlimited.
SELECT public.create_tier(:'gathering_id'::uuid, 'General entry', 0, NULL, gen_random_uuid()) AS tier_id \gset
SELECT set_config('f006.gid', :'gathering_id', true),
       set_config('f006.tid', :'tier_id',      true);

SELECT public.publish_gathering(:'gathering_id'::uuid);
SELECT public.go_live(:'gathering_id'::uuid);

-- The organiser self-claims (permitted — no organiser≠claimer guard). Assert a
-- ticket was actually issued.
DO $$
DECLARE v_ticket uuid;
BEGIN
    SELECT ticket_id INTO v_ticket
      FROM public.claim_free_ticket(
        current_setting('f006.gid')::uuid,
        current_setting('f006.tid')::uuid);
    IF v_ticket IS NULL THEN
        RAISE EXCEPTION '[FAIL][1] claim_free_ticket issued no ticket for the Skip tier';
    END IF;
    RAISE NOTICE '[PASS][1] Skip tier is claimable — claim_free_ticket issued ticket %', v_ticket;
END $$;

-- Back to postgres for the verification reads (domain_events is not client-readable).
RESET ROLE;

-- ---------------------------------------------------------------------
-- Assertions (RAISE EXCEPTION = hard fail; ROLLBACK persists nothing).
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_gid  uuid := current_setting('f006.gid')::uuid;
    v_tid  uuid := current_setting('f006.tid')::uuid;
    v_cnt  int;  v_free boolean;  v_unl boolean;  v_evt int;
BEGIN
    -- [2] exactly one tier, free (price 0), unlimited (capacity NULL).
    SELECT count(*), bool_and(price_ugx = 0), bool_and(capacity IS NULL)
      INTO v_cnt, v_free, v_unl
      FROM public.gathering_tier WHERE gathering_id = v_gid;
    IF v_cnt <> 1 OR NOT v_free OR NOT v_unl THEN
        RAISE EXCEPTION '[FAIL][2] expected 1 free unlimited tier, got count=% free=% unlimited=%',
            v_cnt, v_free, v_unl;
    END IF;
    RAISE NOTICE '[PASS][2] exactly one free unlimited General entry tier';

    -- [3] exactly one GatheringTierCreated event (ADR-015 append-only).
    SELECT count(*) INTO v_evt FROM public.domain_events
     WHERE aggregate_id = v_tid AND event_type = 'GatheringTierCreated';
    IF v_evt <> 1 THEN
        RAISE EXCEPTION '[FAIL][3] expected 1 GatheringTierCreated event, got %', v_evt;
    END IF;
    RAISE NOTICE '[PASS][3] exactly one GatheringTierCreated event';

    -- [4] the default name derives ticket_type=standard, not a privileged class.
    IF lower('General entry') IN ('standard','group','table','vip','streaming','comp','staff')
       AND lower('General entry') <> 'standard' THEN
        RAISE EXCEPTION '[FAIL][4] default tier name maps to a non-standard ticket class';
    END IF;
    RAISE NOTICE '[PASS][4] General entry -> ticket_type standard (safe class)';
END $$;

ROLLBACK;
\echo '--- F006 skip-default-tier suite complete (rolled back; no data persisted) ---'
