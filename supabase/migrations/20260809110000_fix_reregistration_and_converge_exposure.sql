-- ============================================================================
-- S093 · Exposure-capped direct settlement — Task 3 FIX ROUND 1
--
-- Follows: 20260809100000_wire_cap_gates_tier_golive.sql (already applied —
--          forward-only, so this corrects forward rather than editing it).
-- Tests:   supabase/tests/s093_exposure_caps.sql  (§D)
--
-- Two latent defects. Neither is reachable in today's code. Both are
-- DELIBERATELY WRITTEN logic that violates this task's headline invariant —
-- "the ceiling bounds one quantity and the frozen cap governs a registered
-- gathering" — the moment a state transition is added. Latent-but-wrong is
-- worse than absent, because a comment describing the intent reads as a
-- guarantee to the next person.
--
-- ---------------------------------------------------------------------------
-- I1 — the re-registration branch was silently wrong, and justified by a path
--      that does not exist.
-- ---------------------------------------------------------------------------
-- `_register_gathering_exposure` ended in:
--
--     INSERT INTO gathering_exposure_registration (...)
--     ON CONFLICT (gathering_id) DO UPDATE
--         SET potential_ugx = EXCLUDED.potential_ugx, updated_at = now();
--
-- On a conflict that branch was wrong three ways:
--
--   1. It never refreshed `cap_ugx_at_golive`, while the cap gate above it
--      checked `v_potential > v_cap` against the FRESHLY RESOLVED live ladder
--      cap. So a re-register enforces the live cap while storing the old one:
--      a ladder shrink retro-binds — the exact thing [C7] exists to forbid —
--      and the stored frozen cap diverges from the cap actually enforced.
--   2. The ceiling read added the full `v_potential` to
--      `_platform_live_exposure_ugx()`, which ALREADY includes this
--      gathering's existing registration. A re-register double-counts itself
--      and can raise a spurious `platform_ceiling_reached`.
--   3. The concurrency count excludes this gathering by id, which is right for
--      a first registration but silently re-grants a slot on a re-register.
--
-- The previous report justified the branch with "ACTIVE -> LIVE again after a
-- pause". THAT TRANSITION DOES NOT EXIST. Verified against live pg_proc on
-- staging: `publish_gathering` is DRAFT -> PUBLISHED only (`IF v_status <>
-- 'DRAFT' THEN RAISE`), `go_live` is PUBLISHED|ACTIVE -> LIVE, and no function
-- in `public` writes a gathering back to ACTIVE or PUBLISHED. A second
-- `go_live` on a registered gathering is refused by go_live's own status guard
-- before it ever reaches here.
--
-- RESOLUTION CHOSEN: make it explicit and loud. `_register_gathering_exposure`
-- now RAISEs `gathering_already_registered` on an existing registration, and
-- the upsert becomes a plain INSERT.
--
-- Why refuse rather than "make the branch correct": correctness here is not a
-- coding question, it is an unasked product question. Does a re-register keep
-- the original frozen cap or earn a fresh one? Does it re-consume a
-- concurrency slot or keep the one it had? Does `GatheringExposureRegistered`
-- fire twice for one aggregate? Writing a plausible answer to a question
-- nobody has ruled on is how the first version got here. A fail-closed RAISE
-- states the truth — the system cannot currently reach this — and forces the
-- spec decision on the day someone adds pause/resume, instead of silently
-- retro-binding an organiser's cap in production.
--
-- ---------------------------------------------------------------------------
-- I2 — the create_tier converge backstop charged exposure for a tier that was
--      never created.
-- ---------------------------------------------------------------------------
-- The exposure gate runs BEFORE `INSERT ... ON CONFLICT DO NOTHING`. If DO
-- NOTHING fires, `v_tier_id IS NULL`, the function returns the pre-existing
-- tier — and `_apply_paid_exposure_delta` has ALREADY incremented
-- `gathering_exposure_registration.potential_ugx` with no compensating
-- decrement. That is precisely the (a)/(c) drift the 20260809100000 header
-- warns about, and it fails closed in the wrong direction: inflated registered
-- exposure raises a spurious `platform_ceiling_reached` for every OTHER
-- organiser on the platform.
--
-- RESOLUTION: a real compensating delta in the converge branch, not just a
-- comment. The negation is exact — nothing else can have moved
-- `potential_ugx` in between, because this transaction holds the gathering row
-- lock (level 3) and the platform-exposure lock (level 4) for the whole call —
-- and a negative delta never gates, so the compensation itself cannot fail.
-- `GREATEST(0, ...)` cannot clamp it either: we are subtracting exactly what we
-- just added to a value that was already >= 0.
--
-- The comment is also re-tied to the EXPOSURE invariant rather than only to
-- idempotency. A future reader deleting the level-3 FOR UPDATE would otherwise
-- have no way to connect "the converge backstop becomes reachable" with
-- "registered platform exposure starts drifting upward".
--
-- Forward-only. No rollback file. Signatures unchanged (body-only CREATE OR
-- REPLACE) — a DROP+recreate would destroy the exact-signature grants and the
-- test teeth pinned to them. The lock-ordering contract in 20260809100000 is
-- unchanged and still governs; nothing here adds, moves, or removes a lock.
-- ============================================================================


-- ── (1) _register_gathering_exposure — refuse re-registration, loudly ──────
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
    -- (level 3), so this respects the contract in 20260809100000's header.
    -- Held to COMMIT, which is what makes the ceiling read below and the
    -- registration INSERT at the bottom atomic against a concurrent go-live or
    -- post-go-live increase on ANY other gathering.
    PERFORM public._lock_platform_exposure();

    -- I1 (fix round 1): registration is ONCE per gathering, and there is no
    -- correct silent second time.
    --
    -- Checked under the level-4 lock so a concurrent racer cannot slip between
    -- this read and the INSERT below. Unreachable today — go_live's status
    -- guard (PUBLISHED|ACTIVE -> LIVE) refuses a second go_live on a gathering
    -- that is already LIVE, and nothing in `public` writes a gathering back to
    -- PUBLISHED or ACTIVE (verified against live pg_proc: publish_gathering is
    -- DRAFT -> PUBLISHED only). It is a RAISE rather than an upsert because the
    -- upsert had no defensible semantics: which cap wins on a re-register,
    -- whether the concurrency slot is re-consumed, and whether the domain event
    -- fires twice are all product rulings that do not exist yet. Refusing keeps
    -- the frozen cap honest and makes the missing ruling visible the day a
    -- pause/resume transition is added.
    IF EXISTS (SELECT 1 FROM public.gathering_exposure_registration r
                WHERE r.gathering_id = p_gathering_id) THEN
        RAISE EXCEPTION 'gathering_already_registered: gathering % already holds an exposure registration; re-registration has no defined cap or concurrency semantics and is refused', p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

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
    -- disagree. The `<>` self-exclusion that used to sit here is gone: with
    -- re-registration refused above, this gathering provably has no
    -- registration row yet, so it cannot appear in its own count. Keeping the
    -- exclusion would have been dead code that quietly re-granted a slot if
    -- the refusal above were ever relaxed.
    SELECT COUNT(*) INTO v_live_count
      FROM public.gathering_exposure_registration r
      JOIN public.gathering g ON g.id = r.gathering_id
     WHERE r.organiser_id = p_organiser_id
       AND g.status NOT IN ('ENDED','CLOSED')
       AND now() < COALESCE(g.ends_at, g.starts_at + interval '24 hours');
    IF v_live_count >= v_conc THEN
        RAISE EXCEPTION 'organiser_cap_exceeded: % concurrent live paid gatherings is the maximum at this level (clean events: %)',
            v_conc, v_clean USING ERRCODE = 'check_violation';
    END IF;

    -- gate 4b — platform hard ceiling. Same quantity, same threshold, same
    -- lock as the post-go-live path in `_apply_paid_exposure_delta`. No
    -- double-count is possible: this gathering has no registration row, so
    -- `_platform_live_exposure_ugx()` cannot already include its potential.
    SELECT hard_ceiling_ugx INTO v_hard FROM public.platform_money_config WHERE id;
    IF public._platform_live_exposure_ugx() + v_potential > v_hard THEN
        RAISE EXCEPTION 'platform_ceiling_reached: live exposure would exceed the hard ceiling'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Freeze the cap. From here the organiser is governed by the ladder rung
    -- they held at go-live, not by whatever the ladder says later — a config
    -- change must never retro-bind a gathering that is already selling.
    --
    -- Plain INSERT, no ON CONFLICT: the EXISTS above already refused the only
    -- conflict case under the same lock, so a unique_violation here would mean
    -- the lock contract itself is broken. Fail loud on that rather than paper
    -- over it with an upsert.
    INSERT INTO public.gathering_exposure_registration
        (gathering_id, organiser_id, cap_ugx_at_golive, potential_ugx)
    VALUES (p_gathering_id, p_organiser_id, v_cap, v_potential);
END;
$fn$;

REVOKE EXECUTE ON FUNCTION public._register_gathering_exposure(UUID, UUID)
    FROM PUBLIC, anon, authenticated, service_role;


-- ── (2) create_tier — compensate the converge backstop ─────────────────────
-- Body-only re-statement of the 20260809100000 definition. The ONLY change is
-- the compensating delta inside the `v_tier_id IS NULL` converge branch.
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
    -- past the 8-tier cap — or, since S093, past the exposure cap. See the
    -- converge backstop below before weakening this.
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
    --
    -- This CHARGES the exposure before the row exists. If the INSERT below
    -- converges instead of inserting, the charge is compensated there — see
    -- "S093-I2 converge compensation".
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

    -- Converge backstop: a concurrent same-key racer beat us past the lock.
    -- Only reachable if the LOCK LEVEL 3 `FOR UPDATE` above is ever removed —
    -- and that removal now costs MORE than a duplicate event.
    IF v_tier_id IS NULL THEN
        -- S093-I2 converge compensation. The exposure gate above already
        -- charged this tier's potential to the registration, but DO NOTHING
        -- fired, so NO tier was created. Without this decrement the platform
        -- carries exposure for a row that does not exist — the (a)/(c) drift
        -- the 20260809100000 header warns about — and it fails closed in the
        -- WRONG direction: inflated registered exposure raises a spurious
        -- platform_ceiling_reached for every OTHER organiser.
        --
        -- The negation is exact. This transaction has held the gathering row
        -- lock (level 3) and the platform-exposure lock (level 4) since before
        -- the charge, so nothing else can have moved potential_ugx in between.
        -- A negative delta never gates, so the compensation itself cannot
        -- fail, and GREATEST(0, ...) cannot clamp it — we subtract exactly what
        -- we just added to a value that was already >= 0.
        IF p_price_ugx > 0 THEN
            PERFORM public._apply_paid_exposure_delta(
                p_gathering_id, v_organiser_id, -(p_price_ugx * p_capacity::BIGINT));
        END IF;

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
