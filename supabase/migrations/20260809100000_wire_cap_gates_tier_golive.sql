-- ============================================================================
-- S093 · Exposure-capped direct settlement — Task 3: WIRE THE GATES
--
-- Spec:  docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md
-- Plan:  docs/superpowers/plans/2026-08-08-exposure-capped-direct-settlement.md
-- Tests: supabase/tests/s093_exposure_caps.sql  (§C)
--
-- Tasks 1-2 built the config table, the arithmetic cap-ladder helpers and the
-- chokepoint. Nothing CALLED them. This migration wires them into the three
-- organiser-facing RPCs and registers a gathering's exposure at go-live:
--
--   create_tier  — a PAID tier is a paid-exposure INCREASE. Gate it.
--   amend_tier   — a price/capacity change is a paid-exposure DELTA. Gate the
--                  increases, keep the registration current either way.
--   go_live      — the boundary where a gathering starts consuming platform
--                  exposure. Freeze the organiser's cap into a registration
--                  row and check every gate one final time.
--
-- All three are re-stated body-only via CREATE OR REPLACE from the LIVE
-- pg_proc definitions (guard migrations 20260807100004 / 100005 re-defined
-- them; the migration files are no longer the truth). Signatures are
-- byte-identical to the live ones — a DROP+recreate would destroy the
-- exact-signature grants and the test teeth that pin them.
--
-- Forward-only. No rollback file.
--
-- ---------------------------------------------------------------------------
-- LOCK-ORDERING CONTRACT  (read this before adding ANY lock to these paths)
-- ---------------------------------------------------------------------------
-- Task 2 shipped a real hard-ceiling race. `_apply_paid_exposure_delta`
-- checked `_platform_live_exposure_ugx() + delta > hard_ceiling` under the
-- per-GATHERING row lock only. Two increases on DIFFERENT gatherings never
-- contend for that lock, so at 59m live against a 60m ceiling two concurrent
-- 1m increases both read 59m, both pass, and the platform lands at 61m. The
-- plan's answer — a `pg_advisory_xact_lock` inside `_register_gathering_
-- exposure` — only covers the go-live path and leaves the post-go-live
-- increase path unserialised. A ceiling checkable from two paths with two
-- different serialisations is not a ceiling.
--
-- The fix is not another ad-hoc lock. It is ONE order, stated here, that every
-- path obeys. A path may SKIP a level; it must NEVER take a lower-numbered
-- level after it already holds a higher-numbered one.
--
--   1. per-Person advisory      pg_advisory_xact_lock(hashtext(person_id::text))
--                               S010 velocity serialisation. Taken by the
--                               purchase / claim engines, never by these RPCs.
--   2. gathering_tier ROW       SELECT ... FOR UPDATE
--                               amend_tier (target tier), purchase engine.
--   3. gathering ROW            SELECT ... FOR UPDATE
--                               create_tier, go_live, and
--                               _apply_paid_exposure_delta (which re-takes the
--                               same row its caller already holds — reentrant,
--                               a no-op).
--   4. PLATFORM EXPOSURE global pg_advisory_xact_lock(
--                                   hashtextextended('platform_exposure', 0))
--                               *** NEW in this migration. ***
--                               Taken ONLY through public._lock_platform_
--                               exposure(). One function owns the key so the
--                               two ceiling paths cannot drift apart again.
--   5. gathering_exposure_registration ROW   SELECT ... FOR UPDATE / upsert
--
-- *** WARNING — ONE PRE-EXISTING INVERSION, ONE EDGE FROM A DEADLOCK CYCLE ***
-- `remove_vendor` (20260731100000 / 20260801100000) takes the gathering row
-- lock (level 3) and THEN updates a VENDOR `gathering_tier` row (level 2). That
-- is a 3 -> 2 inversion against the order above, and it predates this
-- migration. It is NOT reachable as a deadlock today, because no path anywhere
-- holds a `gathering_tier` row lock (level 2) and then wants that gathering's
-- row (level 3): `amend_tier` is the only 2-then-3 path and it REFUSES vendor
-- tiers outright, so the two can never contend on the same tier row.
--   BUT: extending the S093 purchase backstop to `register_vendor_credential`
--   — the obvious next step, since that RPC calls `_issue_pending_ticket`
--   directly and therefore inherits NO cap backstop today — would take a
--   VENDOR tier row lock (level 2, inside the engine) and then the gathering
--   row (level 3, the backstop). That closes the cycle with `remove_vendor`
--   and produces a DETERMINISTIC deadlock, not a rare one.
-- Before writing that edge: fix `remove_vendor` to take level 2 before level 3,
-- or give the vendor path an ordering of its own. Do not discover this at 2am.
--
-- Why level 4 sits AFTER the gathering row lock, not before it:
--   * create_tier takes the gathering row lock before it knows whether the
--     tier is paid. Putting the global lock first would force EVERY tier
--     creation — including free ones — to serialise platform-wide.
--   * Nothing anywhere acquires a row lock on a DIFFERENT gathering while
--     holding the global lock. `_register_gathering_exposure` and
--     `_apply_paid_exposure_delta` touch only the gathering their caller
--     already holds. So the "hold global, wait for a row lock someone else
--     holds while they wait for global" cycle cannot form.
--
-- Correctness of the serialisation: pg_advisory_xact_lock is held to COMMIT.
-- `_platform_live_exposure_ugx()` is STABLE, but it is evaluated in a SQL
-- statement issued AFTER the lock statement, so under READ COMMITTED it takes
-- a fresh snapshot and sees the committed writes of whichever transaction held
-- the lock before us. Reading the ceiling and writing the registration are
-- therefore atomic with respect to every other exposure-increasing path.
--
-- Cost, stated plainly: every paid-exposure INCREASE now serialises
-- platform-wide (`p_delta_ugx > 0` only — decreases, free tiers, and free
-- go-lives never touch it). At Kampala-launch volumes that is a handful of
-- writes a minute and the simplicity is worth more than the concurrency. If
-- this ever becomes a throughput trigger, the migration ladder answer is a
-- maintained running-total row locked at level 4, NOT a second lock key.
--
-- ---------------------------------------------------------------------------
-- EXPOSURE SEMANTICS — which quantity does the hard ceiling bound, and why
-- ---------------------------------------------------------------------------
-- Three different numbers float around this design and they are NOT the same:
--
--   (a) TIER POTENTIAL     SUM(price_ugx * capacity) over paid, non-vendor
--                          tiers. What COULD be sold. Computed on demand by
--                          `_gathering_paid_potential_ugx`. This is what the
--                          organiser CAP gate reads.
--   (b) TICKET GROSS       what has ACTUALLY been sold so far. Strictly <= (a).
--                          Nothing in this design reads it.
--   (c) REGISTERED         `gathering_exposure_registration.potential_ugx`, an
--       POTENTIAL          accumulated running total maintained by deltas
--                          through the chokepoint, snapshotted from (a) at
--                          go-live. This is what the platform hard CEILING
--                          reads, via `_platform_live_exposure_ugx`.
--
-- The hard ceiling deliberately bounds (a)-as-accumulated-into-(c), i.e. the
-- total amount ZUKA could be on the hook for if every live paid gathering sold
-- out AND every organiser defaulted — not (b), what is actually owed today.
-- That is the conservative reading on purpose: the platform's exposure is a
-- risk budget, and a risk budget is sized against the worst case, not the
-- current case. Bounding (b) instead would let the platform accept unlimited
-- unsold liability and only notice once it converted to real money — by which
-- point the ceiling has no lever left to pull.
--
-- (a) and (c) are two independently maintained numbers for the same fact, so
-- they can drift: (a) is recomputed from gathering_tier, (c) is accumulated.
-- Any tier write that bypasses the chokepoint moves (a) without moving (c),
-- and `GREATEST(0, potential_ugx + delta)` in the chokepoint silently absorbs
-- the evidence of an under-run. Every tier write path in this schema now goes
-- through the chokepoint, and [C8a]/[C8b] in the suite assert
-- `registration.potential_ugx = _gathering_paid_potential_ugx(gathering_id)`
-- after a go-live registration plus an amendment in BOTH directions. If a
-- future tier-mutating path is added, it must route through
-- `_apply_paid_exposure_delta` or that invariant is what will break.
--
-- Known conservative behaviours, recorded rather than silently inherited:
--   * `_gathering_paid_potential_ugx` does not filter `is_active`. A
--     deactivated paid tier still counts toward potential. Conservative;
--     deliberate.
--   * `_platform_live_exposure_ugx`'s live predicate is
--     `status NOT IN ('ENDED','CLOSED') AND now() < COALESCE(ends_at,
--     starts_at + 24h)`, which still counts CANCELLED gatherings until their
--     end time. `_register_gathering_exposure` uses the IDENTICAL predicate
--     for its concurrency count so the two can never disagree. Narrowing it is
--     a spec decision, not a wiring decision, and is left alone here.
-- ============================================================================


-- ── (0) The single owner of the platform-exposure lock key ─────────────────
-- Level 4 of the lock-ordering contract above. This exists as its own function
-- so the key is written in exactly ONE place: the whole defect being fixed is
-- two paths reasoning about the same ceiling with different serialisation, and
-- two copies of a lock key is how that happens again.
CREATE OR REPLACE FUNCTION public._lock_platform_exposure()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $fn$
BEGIN
    -- Transaction-scoped: released at COMMIT/ROLLBACK, never on subtransaction
    -- abort. Reentrant — a path that takes it twice (go_live ->
    -- _register_gathering_exposure, then a nested chokepoint call) just bumps
    -- the count.
    PERFORM pg_advisory_xact_lock(hashtextextended('platform_exposure', 0));
END;
$fn$;

REVOKE EXECUTE ON FUNCTION public._lock_platform_exposure()
    FROM PUBLIC, anon, authenticated, service_role;


-- ── (1) _apply_paid_exposure_delta — join the lock contract ────────────────
-- Same signature, body-only change. The ONLY differences from the live
-- 20260808120500 definition are:
--   * the level-4 lock is taken for any positive delta, before the
--     registration row is read and long before the ceiling is evaluated;
--   * the comments that tie it to the contract above.
CREATE OR REPLACE FUNCTION public._apply_paid_exposure_delta(
    p_gathering_id uuid, p_organiser_id uuid, p_delta_ugx bigint
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $fn$
DECLARE
    v_cap BIGINT; v_conc INTEGER; v_clean INTEGER;
    v_current BIGINT;
    v_reg public.gathering_exposure_registration%ROWTYPE;
    v_grace INTEGER;
    v_hard BIGINT;
    v_gathering_organiser UUID;
BEGIN
    -- C2 (fix round 1): the single money chokepoint must never fail open on
    -- its own most-likely bad input. `NULL > 0` is NULL (falsy in an IF), so
    -- a NULL delta would otherwise skip every gate below AND wipe the
    -- registration's potential to 0 via GREATEST(0, potential_ugx + NULL) =
    -- GREATEST(0, NULL) = 0 — both verified live.
    IF p_delta_ugx IS NULL THEN
        RAISE EXCEPTION 'exposure_delta_required: paid-exposure delta must not be NULL'
            USING ERRCODE = 'check_violation';
    END IF;

    -- LOCK LEVEL 3 — the gathering row.
    --   I4 — pre-go-live TOCTOU: without this lock, two concurrent tier
    --   creations on the SAME gathering could each read the same unlocked
    --   v_current and each pass the cap gate. create_tier already takes
    --   FOR UPDATE on the parent gathering row (S005 pattern); the chokepoint
    --   takes the SAME lock so the two paths actually serialize.
    --   I3 — p_organiser_id must be cross-checked, never trusted: a caller
    --   passing the wrong organiser would silently gate against the wrong cap
    --   ladder. The gathering row is the source of truth.
    SELECT organiser_id INTO v_gathering_organiser
      FROM public.gathering WHERE id = p_gathering_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'gathering_not_found: % is not a known gathering', p_gathering_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;
    IF v_gathering_organiser IS DISTINCT FROM p_organiser_id THEN
        RAISE EXCEPTION 'organiser_mismatch: gathering % belongs to a different organiser than the one supplied', p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- LOCK LEVEL 4 — the platform-exposure global lock (Task 3).
    -- Taken BEFORE the registration row (level 5) and before anything reads
    -- `_platform_live_exposure_ugx()`, so the ceiling read below and the
    -- registration write at the bottom are atomic with respect to every other
    -- exposure-increasing path — including go-live registrations of OTHER
    -- gatherings, which is precisely the pair the per-gathering row lock could
    -- never serialise.
    --
    -- Only for INCREASES. A decrease cannot breach a ceiling, and a committed
    -- decrease racing an increase only makes the increase's read more
    -- conservative, never less. Free tiers and free go-lives never reach here
    -- at all.
    IF p_delta_ugx > 0 THEN
        PERFORM public._lock_platform_exposure();
    END IF;

    -- LOCK LEVEL 5 — registration upkeep happens for ANY delta; gating only
    -- for increases.
    SELECT * INTO v_reg FROM public.gathering_exposure_registration
     WHERE gathering_id = p_gathering_id FOR UPDATE;

    IF p_delta_ugx > 0 THEN
        -- gate 2 (seam — truthful zero today)
        SELECT grace_days, hard_ceiling_ugx INTO v_grace, v_hard
          FROM public.platform_money_config WHERE id;
        IF public._organiser_receivable_outstanding_ugx(p_organiser_id) > 0 THEN
            RAISE EXCEPTION 'organiser_receivable_overdue: settle the outstanding balance before adding paid capacity'
                USING ERRCODE = 'check_violation';
        END IF;

        -- gate 3: cap ladder (cap frozen at go-live wins if registered)
        SELECT o_cap_ugx, o_max_concurrent, o_clean_events
          INTO v_cap, v_conc, v_clean FROM public._organiser_cap(p_organiser_id);
        IF v_reg.gathering_id IS NOT NULL THEN
            v_cap := v_reg.cap_ugx_at_golive;
        END IF;
        -- C1 / RULING 1: _gathering_paid_potential_ugx RAISEs its OWN error
        -- (paid_tier_requires_capacity, NOT folded into organiser_cap_exceeded
        -- below) if a paid tier on this gathering has no capacity limit.
        v_current := public._gathering_paid_potential_ugx(p_gathering_id);
        IF v_current + p_delta_ugx > v_cap THEN
            RAISE EXCEPTION 'organiser_cap_exceeded: paid potential % + % exceeds cap % (clean events: %)',
                v_current, p_delta_ugx, v_cap, v_clean
                USING ERRCODE = 'check_violation';
        END IF;

        -- post-go-live increase also re-checks the platform hard ceiling.
        -- Registered gatherings only: an UNregistered gathering contributes
        -- nothing to `_platform_live_exposure_ugx` (which sums registrations),
        -- so there is no ceiling to breach yet — its one and only ceiling
        -- check happens at go-live, under this same level-4 lock.
        IF v_reg.gathering_id IS NOT NULL
           AND public._platform_live_exposure_ugx() + p_delta_ugx > v_hard THEN
            RAISE EXCEPTION 'platform_ceiling_reached: live exposure would exceed the hard ceiling'
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- keep the registration's potential current (positive or negative delta)
    IF v_reg.gathering_id IS NOT NULL THEN
        UPDATE public.gathering_exposure_registration
           SET potential_ugx = GREATEST(0, potential_ugx + p_delta_ugx),
               updated_at    = now()
         WHERE gathering_id = p_gathering_id;
    END IF;
END;
$fn$;

REVOKE EXECUTE ON FUNCTION public._apply_paid_exposure_delta(uuid, uuid, bigint)
    FROM PUBLIC, anon, authenticated, service_role;


-- ── (2) _register_gathering_exposure — the go-live boundary ────────────────
-- Definer-internal: nothing is granted back. Called only by go_live.
CREATE OR REPLACE FUNCTION public._register_gathering_exposure(
    p_gathering_id UUID, p_organiser_id UUID
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $fn$
DECLARE
    v_potential BIGINT;
    v_cap BIGINT; v_conc INTEGER; v_clean INTEGER;
    v_hard BIGINT;
    v_live_count INTEGER;
BEGIN
    -- A free / RSVP gathering carries no settlement exposure: no registration,
    -- no gates, nothing to serialise. It must not even take the level-4 lock —
    -- the 60-second Go Live proof covers free gatherings too, and they have no
    -- business queueing behind the platform's money serialisation.
    --
    -- This RAISEs paid_tier_requires_capacity (via
    -- `_gathering_paid_potential_ugx`) if any paid tier on this gathering has
    -- no capacity limit — an unbounded paid tier can never be registered.
    v_potential := public._gathering_paid_potential_ugx(p_gathering_id);
    IF v_potential = 0 THEN
        RETURN;
    END IF;

    -- LOCK LEVEL 4. The caller (go_live) already holds the gathering row lock
    -- (level 3), so this respects the contract in the header. Held to COMMIT,
    -- which is what makes the ceiling read below and the registration INSERT
    -- at the bottom atomic against a concurrent go-live or post-go-live
    -- increase on ANY other gathering.
    PERFORM public._lock_platform_exposure();

    SELECT o_cap_ugx, o_max_concurrent, o_clean_events
      INTO v_cap, v_conc, v_clean FROM public._organiser_cap(p_organiser_id);

    -- gate 2 — receivable (seam; truthfully zero until a fronting rail exists)
    IF public._organiser_receivable_outstanding_ugx(p_organiser_id) > 0 THEN
        RAISE EXCEPTION 'organiser_receivable_overdue: settle the outstanding balance before going live with paid tiers'
            USING ERRCODE = 'check_violation';
    END IF;

    -- gate 3 — cap (final sigma check at the go-live boundary)
    IF v_potential > v_cap THEN
        RAISE EXCEPTION 'organiser_cap_exceeded: paid potential % exceeds cap % (clean events: %)',
            v_potential, v_cap, v_clean USING ERRCODE = 'check_violation';
    END IF;

    -- gate 4a — concurrency. Live predicate IDENTICAL to
    -- `_platform_live_exposure_ugx` so the two views of "live" can never
    -- disagree. This gathering is excluded from its own count: a re-registration
    -- (ACTIVE -> LIVE again after a pause) must not be blocked by itself.
    SELECT COUNT(*) INTO v_live_count
      FROM public.gathering_exposure_registration r
      JOIN public.gathering g ON g.id = r.gathering_id
     WHERE r.organiser_id = p_organiser_id
       AND r.gathering_id <> p_gathering_id
       AND g.status NOT IN ('ENDED','CLOSED')
       AND now() < COALESCE(g.ends_at, g.starts_at + interval '24 hours');
    IF v_live_count >= v_conc THEN
        RAISE EXCEPTION 'organiser_cap_exceeded: % concurrent live paid gatherings is the maximum at this level (clean events: %)',
            v_conc, v_clean USING ERRCODE = 'check_violation';
    END IF;

    -- gate 4b — platform hard ceiling. Same quantity, same threshold, same
    -- lock as the post-go-live path in `_apply_paid_exposure_delta`.
    SELECT hard_ceiling_ugx INTO v_hard FROM public.platform_money_config WHERE id;
    IF public._platform_live_exposure_ugx() + v_potential > v_hard THEN
        RAISE EXCEPTION 'platform_ceiling_reached: live exposure would exceed the hard ceiling'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Freeze the cap. From here the organiser is governed by the ladder rung
    -- they held at go-live, not by whatever the ladder says later — a config
    -- change must never retro-bind a gathering that is already selling.
    INSERT INTO public.gathering_exposure_registration
        (gathering_id, organiser_id, cap_ugx_at_golive, potential_ugx)
    VALUES (p_gathering_id, p_organiser_id, v_cap, v_potential)
    ON CONFLICT (gathering_id) DO UPDATE
        SET potential_ugx = EXCLUDED.potential_ugx, updated_at = now();
END;
$fn$;

REVOKE EXECUTE ON FUNCTION public._register_gathering_exposure(UUID, UUID)
    FROM PUBLIC, anon, authenticated, service_role;


-- ── (3) create_tier — gate the paid-tier increase ──────────────────────────
-- Re-stated from live pg_proc. Body-only change: one gate block immediately
-- before the INSERT (after the idempotency converge and the 8-tier cap, so a
-- replayed create returns early and is never gated twice).
CREATE OR REPLACE FUNCTION public.create_tier(
    p_gathering_id uuid, p_tier_name text, p_price_ugx bigint,
    p_capacity integer, p_client_key uuid, p_seats_per_unit integer DEFAULT 1
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $fn$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_status        TEXT;
    v_organiser_id  UUID;
    v_tier_count    INT;
    v_tier_id       UUID;
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    -- Auth guard (S005 pattern)
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a tier'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Idempotency key is required (A1) — no key, no converge target (see
    -- create_gathering for the rationale).
    IF p_client_key IS NULL THEN
        RAISE EXCEPTION 'p_client_key is required (idempotency key)'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Input validation (defense in depth; table CHECKs exist but we want a
    -- clear, actionable error rather than the constraint's generic message).
    IF p_price_ugx < 0 THEN
        RAISE EXCEPTION 'price_ugx must be >= 0 (got %)', p_price_ugx
            USING ERRCODE = 'check_violation';
    END IF;

    IF p_capacity IS NOT NULL AND p_capacity < 0 THEN
        RAISE EXCEPTION 'capacity must be NULL or >= 0 (got %)', p_capacity
            USING ERRCODE = 'check_violation';
    END IF;

    -- Party size (seats per unit) — 1..50 (matches the table CHECK). NULL is
    -- rejected outright: the column is NOT NULL and the caller must pass a real
    -- size (the DEFAULT 1 only applies when the arg is OMITTED, not when it is
    -- explicitly NULL).
    IF p_seats_per_unit IS NULL OR p_seats_per_unit < 1 OR p_seats_per_unit > 50 THEN
        RAISE EXCEPTION 'seats_per_unit must be between 1 and 50 (got %)', p_seats_per_unit
            USING ERRCODE = 'check_violation';
    END IF;

    -- LOCK LEVEL 3. Gather + lock the parent row while we validate
    -- ownership/state and count tiers, so a concurrent create_tier can't race
    -- past the 8-tier cap — or, since S093, past the exposure cap.
    SELECT status, organiser_id
      INTO v_status, v_organiser_id
      FROM public.gathering
     WHERE id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Ownership guard
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering %',
            v_person_id, p_gathering_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- State guard: no pricing for a dead gathering. DRAFT/PUBLISHED/ACTIVE/LIVE
    -- are all allowed (organisers may add tiers pre-publish and even mid-LIVE).
    IF v_status IN ('CANCELLED', 'ENDED', 'CLOSED') THEN
        RAISE EXCEPTION 'Cannot create a tier for gathering % in status %',
            p_gathering_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Idempotency (A1): a converged replay of the SAME form-fill returns the
    -- existing tier and emits NO second event. Checked while HOLDING the parent
    -- FOR UPDATE lock (so a concurrent same-key caller is serialized behind us)
    -- and BEFORE the 8-cap count below, so replaying the 8th tier converges
    -- instead of tripping the cap (count would already be 8 on the retry).
    -- It is also before the S093 exposure gate below, for the same reason: a
    -- replay adds no new exposure and must not be charged for any.
    SELECT id INTO v_tier_id
      FROM public.gathering_tier
     WHERE gathering_id = p_gathering_id
       AND client_key   = p_client_key;
    IF FOUND THEN
        RETURN v_tier_id;
    END IF;

    -- 8-tier cap (Vol 14 Ch2). Judgment call: we count ALL tiers regardless of
    -- is_active. An inactive tier was still "created" and occupies a slot in the
    -- gathering's tier design; deactivating one is a soft-delete, not a slot
    -- reclaim. This is the conservative reading — it prevents unbounded churn of
    -- create/deactivate/create. If a future session wants deactivated tiers to
    -- free a slot, that's an explicit product decision.
    SELECT count(*) INTO v_tier_count
      FROM public.gathering_tier
     WHERE gathering_id = p_gathering_id;

    IF v_tier_count >= 8 THEN
        RAISE EXCEPTION 'Gathering % already has % tiers (max 8 per Vol 14 Ch2)',
            p_gathering_id, v_tier_count
            USING ERRCODE = 'check_violation';
    END IF;

    -- ── S093 exposure cap gate (spec §4, gate 3) ───────────────────────────
    -- PAID tiers only. A price_ugx = 0 tier carries no settlement exposure and
    -- must NOT be routed through the chokepoint: its delta would be
    -- 0 * capacity, which is NULL for a legitimately unlimited free tier, and
    -- the chokepoint's exposure_delta_required guard would refuse it.
    IF p_price_ugx > 0 THEN
        -- A paid tier with no capacity is unbounded exposure. Refuse it HERE
        -- with a fixable message rather than letting the chokepoint report a
        -- NULL delta — same error name the potential helper uses, so the
        -- organiser sees one vocabulary for one problem.
        IF p_capacity IS NULL THEN
            RAISE EXCEPTION 'paid_tier_requires_capacity: a paid tier must declare a finite capacity (price % with no capacity is unbounded exposure)',
                p_price_ugx
                USING ERRCODE = 'check_violation';
        END IF;
        PERFORM public._apply_paid_exposure_delta(
            p_gathering_id, v_organiser_id, p_price_ugx * p_capacity::BIGINT);
    END IF;

    INSERT INTO public.gathering_tier (
        gathering_id,
        tier_name,
        price_ugx,
        capacity,
        client_key,
        seats_per_unit
    )
    VALUES (
        p_gathering_id,
        p_tier_name,
        p_price_ugx,
        p_capacity,
        p_client_key,
        p_seats_per_unit
    )
    ON CONFLICT (gathering_id, client_key) WHERE client_key IS NOT NULL
        DO NOTHING
    RETURNING id INTO v_tier_id;

    -- Converge backstop: a concurrent same-key racer beat us past the lock (only
    -- reachable if the FOR UPDATE serialization above is ever removed). Return the
    -- existing tier and emit no event.
    IF v_tier_id IS NULL THEN
        SELECT id INTO v_tier_id
          FROM public.gathering_tier
         WHERE gathering_id = p_gathering_id
           AND client_key   = p_client_key;

        -- Same reasoning as create_gathering's converge re-SELECT: DO NOTHING
        -- fired, so the row exists; only a non-READ-COMMITTED snapshot could hide
        -- it. Raise loudly rather than return a NULL that surfaces as a Dart cast
        -- failure at the client.
        IF v_tier_id IS NULL THEN
            RAISE EXCEPTION
                'create_tier: converge re-SELECT found no row for (gathering %, client_key %) after ON CONFLICT DO NOTHING — unexpected isolation level?',
                p_gathering_id, p_client_key
                USING ERRCODE = 'internal_error';
        END IF;

        RETURN v_tier_id;
    END IF;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'GatheringTier', v_tier_id, 'GatheringTierCreated', 1,
        jsonb_build_object(
            'tier_id',        v_tier_id,
            'gathering_id',   p_gathering_id,
            'tier_name',      p_tier_name,
            'price_ugx',      p_price_ugx,
            'capacity',       p_capacity,
            'seats_per_unit', p_seats_per_unit,
            'organiser_id',   v_person_id
        ),
        jsonb_build_object('source', 'rpc:create_tier', 'version', 1),
        v_person_id
    );

    RETURN v_tier_id;
END;
$fn$;

REVOKE EXECUTE ON FUNCTION public.create_tier(uuid, text, bigint, integer, uuid, integer)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_tier(uuid, text, bigint, integer, uuid, integer)
    TO authenticated;


-- ── (4) amend_tier — gate the delta, keep the registration current ─────────
-- Re-stated from live pg_proc. Body-only change: the delta computation + gate
-- before the UPDATE, and a GatheringExposureAmended event appended AFTER it.
CREATE OR REPLACE FUNCTION public.amend_tier(
    p_tier_id uuid,
    p_tier_name text DEFAULT NULL::text,
    p_price_ugx bigint DEFAULT NULL::bigint,
    p_capacity integer DEFAULT NULL::integer,
    p_seats_per_unit integer DEFAULT NULL::integer
)
RETURNS TABLE(tier_id uuid, tier_name text, price_ugx bigint, capacity integer,
              seats_per_unit integer, tickets_sold integer)
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $fn$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_gathering_id  UUID;
    v_vendor_cat    UUID;
    v_organiser_id  UUID;
    v_old_name      TEXT;
    v_old_price     BIGINT;
    v_old_capacity  INT;
    v_old_seats     INT;
    v_tickets_sold  INT;
    v_changes       JSONB := '{}'::jsonb;
    -- S093 exposure wiring
    v_new_price       BIGINT;
    v_new_capacity    INT;
    v_old_potential   BIGINT;
    v_new_potential   BIGINT;
    v_exposure_delta  BIGINT;
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    -- Auth guard (S005 pattern).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to amend a tier'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT p.id INTO v_person_id
      FROM public.person p
     WHERE p.auth_user_id = v_caller_uid;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- At least one field must be provided — an all-NULL call has nothing to amend
    -- and must never emit an empty event.
    IF p_tier_name IS NULL AND p_price_ugx IS NULL AND p_capacity IS NULL
       AND p_seats_per_unit IS NULL THEN
        RAISE EXCEPTION 'amend_tier: at least one of p_tier_name, p_price_ugx, p_capacity, p_seats_per_unit must be provided'
            USING ERRCODE = 'check_violation';
    END IF;

    -- LOCK LEVEL 2 — the target tier row (same row the purchase engine
    -- serializes on), so the capacity floor below is checked against a
    -- tickets_sold that cannot move under us. Read the current values for the
    -- before/after payload in the same shot.
    SELECT gt.gathering_id, gt.vendor_category_id, gt.tier_name,
           gt.price_ugx, gt.capacity, gt.seats_per_unit, gt.tickets_sold
      INTO v_gathering_id, v_vendor_cat, v_old_name,
           v_old_price, v_old_capacity, v_old_seats, v_tickets_sold
      FROM public.gathering_tier gt
     WHERE gt.id = p_tier_id
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tier % not found', p_tier_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Ownership guard — resolve the organiser of the tier's gathering.
    SELECT g.organiser_id INTO v_organiser_id
      FROM public.gathering g
     WHERE g.id = v_gathering_id;
    IF v_organiser_id IS DISTINCT FROM v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of the gathering owning tier %',
            v_person_id, p_tier_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Vendor tiers are out of scope for this RPC (a separate future concern).
    IF v_vendor_cat IS NOT NULL THEN
        RAISE EXCEPTION 'Tier % is a vendor tier and cannot be amended here', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Price guards (only when a price change is requested).
    IF p_price_ugx IS NOT NULL THEN
        IF p_price_ugx < 0 THEN
            RAISE EXCEPTION 'price_ugx must be >= 0 (got %)', p_price_ugx
                USING ERRCODE = 'check_violation';
        END IF;
        -- Price-space partition: reject any crossing of the free/paid boundary in
        -- either direction. (old=0) XOR (new=0) is true exactly when the boundary
        -- is crossed.
        IF (v_old_price = 0) <> (p_price_ugx = 0) THEN
            RAISE EXCEPTION
                'price change from % to % crosses the free/paid boundary (price_ugx = 0) — not allowed here',
                v_old_price, p_price_ugx
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- Capacity floor (only when a capacity change is requested). NULL (unchanged)
    -- is always allowed past this guard. A finite capacity below tickets already
    -- sold is rejected outright — NEVER clamped, NEVER revokes a ticket (ADR-014).
    IF p_capacity IS NOT NULL THEN
        IF p_capacity < 0 THEN
            RAISE EXCEPTION 'capacity must be NULL or >= 0 (got %)', p_capacity
                USING ERRCODE = 'check_violation';
        END IF;
        IF p_capacity < v_tickets_sold THEN
            RAISE EXCEPTION
                'capacity % is below the % ticket(s) already sold — lower the count by refunding, never by force (ADR-014)',
                p_capacity, v_tickets_sold
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- Party size guard (only when a change is requested). NULL = unchanged;
    -- otherwise 1..50 (matches the table CHECK + create_tier).
    IF p_seats_per_unit IS NOT NULL THEN
        IF p_seats_per_unit < 1 OR p_seats_per_unit > 50 THEN
            RAISE EXCEPTION 'seats_per_unit must be between 1 and 50 (got %)', p_seats_per_unit
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- ── S093 exposure cap gate (spec §4, gate 3) ───────────────────────────
    -- NULL parameter = unchanged, so the post-amend shape is COALESCE'd first.
    -- The free/paid boundary cannot be crossed here (guard above), so a free
    -- tier stays free and both potentials are 0 — delta 0, gate skipped, free
    -- path completely untouched (including a legitimately NULL-capacity free
    -- tier, whose delta would otherwise be NULL).
    v_new_price    := COALESCE(p_price_ugx, v_old_price);
    v_new_capacity := COALESCE(p_capacity,  v_old_capacity);

    IF v_new_price > 0 AND v_new_capacity IS NULL THEN
        RAISE EXCEPTION 'paid_tier_requires_capacity: a paid tier must declare a finite capacity (price % with no capacity is unbounded exposure)',
            v_new_price
            USING ERRCODE = 'check_violation';
    END IF;

    v_old_potential := CASE WHEN v_old_price > 0
                            THEN v_old_price * v_old_capacity::BIGINT ELSE 0 END;
    v_new_potential := CASE WHEN v_new_price > 0
                            THEN v_new_price * v_new_capacity::BIGINT ELSE 0 END;

    -- v_old_potential is NULL only for a LEGACY paid tier that was created with
    -- no capacity, before this migration made that impossible. Zero such rows
    -- exist. COALESCE keeps the arithmetic total rather than silently skipping
    -- the gate: the amendment is then charged as if the tier were new, which is
    -- the conservative direction. Such a tier's gathering is in any case
    -- un-gateable until it is fixed, because `_gathering_paid_potential_ugx`
    -- refuses it — a recorded, currently-unreachable edge, not a supported path.
    v_exposure_delta := v_new_potential - COALESCE(v_old_potential, 0);

    IF v_exposure_delta <> 0 THEN
        PERFORM public._apply_paid_exposure_delta(
            v_gathering_id, v_organiser_id, v_exposure_delta);
    END IF;

    -- Apply the partial update (COALESCE = leave unchanged on NULL). updated_at is
    -- maintained by the existing gathering_tier_set_updated_at BEFORE-UPDATE trigger.
    UPDATE public.gathering_tier gt
       SET tier_name      = COALESCE(p_tier_name, gt.tier_name),
           price_ugx      = COALESCE(p_price_ugx, gt.price_ugx),
           capacity       = COALESCE(p_capacity,  gt.capacity),
           seats_per_unit = COALESCE(p_seats_per_unit, gt.seats_per_unit)
     WHERE gt.id = p_tier_id;

    -- Build the before/after payload for exactly the amended fields.
    IF p_tier_name IS NOT NULL THEN
        v_changes := v_changes || jsonb_build_object(
            'tier_name', jsonb_build_object('before', v_old_name, 'after', p_tier_name));
    END IF;
    IF p_price_ugx IS NOT NULL THEN
        v_changes := v_changes || jsonb_build_object(
            'price_ugx', jsonb_build_object('before', v_old_price, 'after', p_price_ugx));
    END IF;
    IF p_capacity IS NOT NULL THEN
        v_changes := v_changes || jsonb_build_object(
            'capacity', jsonb_build_object('before', v_old_capacity, 'after', p_capacity));
    END IF;
    IF p_seats_per_unit IS NOT NULL THEN
        v_changes := v_changes || jsonb_build_object(
            'seats_per_unit', jsonb_build_object('before', v_old_seats, 'after', p_seats_per_unit));
    END IF;

    -- Append TierAmended (ADR-015). NEVER an UPDATE of GatheringTierCreated.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'GatheringTier', p_tier_id, 'TierAmended', 1,
        jsonb_build_object(
            'tier_id',      p_tier_id,
            'gathering_id', v_gathering_id,
            'amended_by',   v_person_id,
            'changes',      v_changes
        ),
        jsonb_build_object('source', 'rpc:amend_tier', 'version', 1),
        v_person_id
    );

    -- S093: the exposure of a REGISTERED gathering moved. Appended AFTER the
    -- state change (ADR-015), and only when there is a registration to amend —
    -- a pre-go-live tier edit changes nothing anyone has committed to yet.
    -- `_gathering_paid_potential_ugx` is read post-UPDATE, so the event carries
    -- the settled total, not the pre-amend one.
    IF v_exposure_delta <> 0
       AND EXISTS (SELECT 1 FROM public.gathering_exposure_registration r
                    WHERE r.gathering_id = v_gathering_id) THEN
        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Gathering', v_gathering_id, 'GatheringExposureAmended', 1,
            jsonb_build_object(
                'gathering_id',  v_gathering_id,
                'tier_id',       p_tier_id,
                'delta_ugx',     v_exposure_delta,
                'potential_ugx', public._gathering_paid_potential_ugx(v_gathering_id)
            ),
            jsonb_build_object('source', 'rpc:amend_tier', 'version', 1),
            v_person_id
        );
    END IF;

    -- Return the authoritative post-amend row (qualified select — no bare
    -- reference can collide with the RETURNS TABLE OUT-params, trap #4).
    RETURN QUERY
    SELECT gt.id, gt.tier_name, gt.price_ugx, gt.capacity, gt.seats_per_unit, gt.tickets_sold
      FROM public.gathering_tier gt
     WHERE gt.id = p_tier_id;
END $fn$;

REVOKE EXECUTE ON FUNCTION public.amend_tier(uuid, text, bigint, integer, integer)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.amend_tier(uuid, text, bigint, integer, integer)
    TO authenticated;


-- ── (5) go_live — register the exposure at the boundary ────────────────────
-- Re-stated from live pg_proc. Body-only change: registration before the
-- status flip, GatheringExposureRegistered appended after the state change.
CREATE OR REPLACE FUNCTION public.go_live(p_gathering_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $fn$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_status        TEXT;
    v_organiser_id  UUID;
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    -- Auth guard
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to go live'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- LOCK LEVEL 3 — gather + lock.
    SELECT status, organiser_id
      INTO v_status, v_organiser_id
      FROM public.gathering
     WHERE id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Ownership guard
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering %',
            v_person_id, p_gathering_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- State guard
    IF v_status NOT IN ('PUBLISHED', 'ACTIVE') THEN
        RAISE EXCEPTION 'Gathering % cannot go live from status % (must be PUBLISHED or ACTIVE)',
            p_gathering_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- S093 exposure registration (spec §4, gates 2-4). Runs BEFORE the status
    -- flip so a refusal leaves the gathering exactly as it was. A free / RSVP
    -- gathering returns from here untouched: no registration, no gates, no
    -- platform lock — the 60-second Go Live proof is not taxed by money
    -- machinery it does not use.
    PERFORM public._register_gathering_exposure(p_gathering_id, v_organiser_id);

    UPDATE public.gathering
       SET status     = 'LIVE',
           version    = version + 1,
           updated_at = now()
     WHERE id = p_gathering_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Gathering', p_gathering_id, 'GatheringWentLive', 1,
        jsonb_build_object(
            'gathering_id', p_gathering_id,
            'organiser_id', v_person_id,
            'status',       'LIVE'
        ),
        jsonb_build_object('source', 'rpc:go_live', 'version', 2),
        v_person_id
    );

    -- Paid gatherings only — the EXISTS is the discriminator, because
    -- `_register_gathering_exposure` writes no row for a free one. Appended
    -- AFTER the state change (ADR-015), reading the row it just wrote so the
    -- event carries the actual frozen cap, not a recomputation of it.
    IF EXISTS (SELECT 1 FROM public.gathering_exposure_registration r
                WHERE r.gathering_id = p_gathering_id) THEN
        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        SELECT 'Gathering', p_gathering_id, 'GatheringExposureRegistered', 1,
            jsonb_build_object(
                'gathering_id',      p_gathering_id,
                'organiser_id',      v_person_id,
                'cap_ugx_at_golive', r.cap_ugx_at_golive,
                'potential_ugx',     r.potential_ugx
            ),
            jsonb_build_object('source', 'rpc:go_live', 'version', 1),
            v_person_id
          FROM public.gathering_exposure_registration r
         WHERE r.gathering_id = p_gathering_id;
    END IF;

    RETURN p_gathering_id;
END;
$fn$;

REVOKE EXECUTE ON FUNCTION public.go_live(uuid)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.go_live(uuid)
    TO authenticated;
