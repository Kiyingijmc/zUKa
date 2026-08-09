-- ============================================================================
-- S093 · Exposure-capped direct settlement — WHOLE-BRANCH REVIEW FIX, C1
-- (CRITICAL): the platform hard ceiling and the per-organiser concurrency
-- bound were bypassable through ordinary `authenticated`-granted RPCs.
--
-- Spec:  docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md §4, §5
-- Tests: supabase/tests/s093_exposure_caps.sql  (§B, §C incl. the new [C4b-e]
--        reproduction siblings, §D)
-- Follows: 20260809100000 (lock contract + gate wiring) and 20260809110000
--        (re-registration refusal). Forward-only — neither file is edited for
--        behaviour; this corrects forward.
--
-- ---------------------------------------------------------------------------
-- THE DEFECT (reproduced before it was fixed; both transcripts are in the
-- session record and in .superpowers/sdd/.../final-fix-report.md)
-- ---------------------------------------------------------------------------
-- Three individually-defensible decisions composed into a hole:
--
--   1. `_register_gathering_exposure` returns early with NO registration row
--      when paid potential is 0 at go-live (20260809110000:116-119). Correct
--      on its own: a free gathering carries no settlement exposure.
--   2. `create_tier` explicitly permits adding tiers mid-LIVE
--      (20260809110000:295-301). Deliberate product behaviour.
--   3. `_apply_paid_exposure_delta` skipped the hard-ceiling check entirely
--      when there was no registration (20260809100000:261-265), reasoning that
--      an unregistered gathering "contributes nothing to
--      `_platform_live_exposure_ugx`, so there is no ceiling to breach yet".
--      True — and exactly the problem: nothing but `go_live` ever inserted a
--      registration, and `go_live` refuses a gathering that is already LIVE.
--
-- Composed, every step an ordinary granted RPC:
--   create gathering -> publish -> create_tier(price 0) -> go_live.
--   Potential 0 => no registration, no ceiling check, no concurrency slot.
--   Status LIVE.
--   create_tier(price 100000, capacity 50) on the now-LIVE gathering. The
--   chokepoint runs, the per-gathering cap passes (5,000,000 <= the L0 cap),
--   the ceiling check is SKIPPED and there is no registration to update.
--   That gathering can now sell UGX 5,000,000 of paid tickets which
--   `_platform_live_exposure_ugx()` reports as 0 — forever — against a
--   60,000,000 hard ceiling. Twenty L0 organisers reach the UGX 100,000,000
--   the spec's own §5 opening names, and one L0 organiser runs unlimited
--   concurrent paid gatherings. The soft-line sweep (20260809140000) reads the
--   same blind sum, so the founder alert is blind too.
--
-- The same hole exists without step 1 at all: `_issue_pending_ticket` accepts
-- PUBLISHED/ACTIVE/LIVE, so a gathering that never calls `go_live` sells paid
-- tickets outside the ceiling as well.
--
-- ---------------------------------------------------------------------------
-- THE FIX: register exposure WHERE IT ARISES, not where a status flips
-- ---------------------------------------------------------------------------
-- The chokepoint now CREATES the registration on the FIRST positive delta for
-- an unregistered gathering, freezing the then-current ladder cap and running
-- the concurrency check (gate 4a) and the platform hard-ceiling check (gate 4b)
-- under the level-4 lock it already holds. The alternative — forbidding
-- mid-LIVE paid tiers — would remove a flow the code deliberately supports and
-- would still leave the never-went-live PUBLISHED seller uncovered.
--
-- Consequence, stated plainly rather than discovered later: in production the
-- go-live INSERT branch of `_register_gathering_exposure` is now effectively
-- dead. Paid potential can only become positive through `create_tier`
-- (price > 0) or `amend_tier` (which cannot cross the free/paid boundary, so
-- its tier was already charged at creation) — both of which route through the
-- chokepoint. By the time `go_live` runs, a paid gathering is ALREADY
-- registered. The branch is kept because a tier row can still arrive by a
-- non-RPC write (fixtures, a future path, legacy data), and defence in depth on
-- the money boundary is worth a dead branch.
--
-- ---------------------------------------------------------------------------
-- WHAT `gathering_already_registered` NOW MEANS (the interaction 20260809110000
-- could not have anticipated)
-- ---------------------------------------------------------------------------
-- After this change a gathering is normally ALREADY registered when `go_live`
-- runs — it added a paid tier while DRAFT or PUBLISHED. Raising
-- `gathering_already_registered` there would break every paid go-live on the
-- platform. But the error must survive, because the question 20260809110000
-- refused to answer silently is still unanswered: what does a SECOND
-- registration of an already-selling gathering mean for the frozen cap, the
-- concurrency slot and the domain event?
--
-- The discriminator is the gathering's own status, read under the level-3 row
-- lock `go_live` already holds:
--
--   * status <> 'LIVE' — this is the FIRST go-live of a gathering the
--     chokepoint already registered. ADOPT it: touch nothing, re-run only the
--     gates that can still say something new, return. `go_live` then flips the
--     status and appends exactly one `GatheringExposureRegistered`, reading the
--     row it adopted, so the event carries the real frozen cap.
--   * status = 'LIVE' — a genuine re-registration of a gathering that is
--     already live and already holds a slot. Unreachable through `go_live`
--     (its own status guard refuses PUBLISHED|ACTIVE -> LIVE from LIVE), so
--     this can only be a direct definer-internal call or a future pause/resume
--     transition. RAISE, exactly as 20260809110000 decided, for exactly its
--     reasons.
--
-- Which gates re-run on ADOPT, and why the others must NOT:
--   gate 2 (receivable)  RE-RUN. It is time-varying and organiser-scoped; a
--                        receivable can appear between tier creation and
--                        go-live. (Truthful zero today.)
--   gate 3 (cap)         NOT re-run. The frozen cap is already frozen and
--                        already governed every increase since. Re-resolving
--                        the LIVE ladder here is precisely the retro-bind
--                        [C7]/[D2] forbid.
--   gate 4a (concurrency) NOT re-run. The slot was consumed when the
--                        registration was created. This gathering is IN the
--                        count now, so re-running it would refuse every L0
--                        go-live on the platform.
--   gate 4b (ceiling)    RE-RUN, in its NON-double-counting form. This
--                        gathering's potential is ALREADY inside
--                        `_platform_live_exposure_ugx()`, so the test is
--                        `live > hard`, not `live + potential > hard`. That is
--                        exactly spec §5's rule — "no new paid go-lives until
--                        exposure retires" — a capacity gate on new
--                        commitments, evaluated against the platform's actual
--                        current position.
--
-- ---------------------------------------------------------------------------
-- INVARIANTS PRESERVED (each one asserted in the suite, not assumed here)
-- ---------------------------------------------------------------------------
--   * The FREE path takes NO level-4 lock and creates NO registration. Neither
--     function reaches the lock when paid potential/delta is zero — the
--     60-second Go Live proof is untaxed. ([C4], [C2])
--   * The frozen cap still governs every later increase; a ladder shrink still
--     cannot retro-bind. ([C7], [D2])
--   * `gathering_already_registered` still refuses a genuine double
--     registration. ([D1b])
--   * Lock order 3 -> 4 -> 5 is unchanged. Nothing here adds, moves or removes
--     a lock: the concurrency and ceiling reads and the INSERT all happen
--     inside the level-4 section the chokepoint already held, and the INSERT
--     targets the level-5 relation it already locks with FOR UPDATE.
--   * Money stays BIGINT UGX minor units.
--
-- ---------------------------------------------------------------------------
-- KNOWN CONSERVATIVE BEHAVIOURS, recorded rather than silently inherited
-- ---------------------------------------------------------------------------
--   * A DRAFT gathering with a paid tier now holds a registration, consumes a
--     concurrency slot and counts toward the platform ceiling, even though
--     `_issue_pending_ticket` will not sell for it. Conservative and
--     deliberate: excluding DRAFT would reopen the hole for
--     DRAFT -> create paid tier -> publish -> sell-without-go_live. Narrowing
--     the registration trigger to ticketable statuses is a SPEC decision (it
--     changes what an organiser may hold in draft at L0), not a wiring one.
--   * `amend_tier` does not gate on gathering status, so an increase on an
--     ENDED/CLOSED gathering's tier would create a registration. It contributes
--     0 to `_platform_live_exposure_ugx` (whose live predicate excludes those
--     statuses) and 0 to the concurrency count, so it is inert — but it is a
--     row that exists.
--   * `create_tier`'s converge backstop compensates its charge with an exact
--     negated delta. If the charge CREATED the registration, the compensation
--     zeroes its potential but leaves the row (and its concurrency slot) in
--     place. The branch is unreachable while the level-3 FOR UPDATE stands
--     (see 20260809110000 I2); recorded so the next author does not have to
--     rediscover it.
--   * No new domain event is emitted when the chokepoint creates a
--     registration. `GatheringTierCreated` / `TierAmended` already record the
--     exposure-creating act, `GatheringExposureRegistered` still fires exactly
--     once at the go-live boundary, and minting a new event TYPE is an event
--     vocabulary decision, not a hotfix.
-- ============================================================================


-- ── (1) _apply_paid_exposure_delta — register on first positive delta ──────
-- Body-only CREATE OR REPLACE on the live signature. A DROP+recreate would
-- destroy the exact-signature grants and the teeth pinned to them.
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
    v_live_count INTEGER;
    v_created BOOLEAN := FALSE;
BEGIN
    -- C2 (fix round 1): the single money chokepoint must never fail open on
    -- its own most-likely bad input. `NULL > 0` is NULL (falsy in an IF), so
    -- a NULL delta would otherwise skip every gate below AND wipe the
    -- registration's potential to 0 via GREATEST(0, potential_ugx + NULL).
    IF p_delta_ugx IS NULL THEN
        RAISE EXCEPTION 'exposure_delta_required: paid-exposure delta must not be NULL'
            USING ERRCODE = 'check_violation';
    END IF;

    -- LOCK LEVEL 3 — the gathering row (I3 + I4).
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

    -- LOCK LEVEL 4 — the platform-exposure global lock. Increases only: a
    -- decrease cannot breach a ceiling and cannot create a registration.
    IF p_delta_ugx > 0 THEN
        PERFORM public._lock_platform_exposure();
    END IF;

    -- LOCK LEVEL 5 — registration upkeep happens for ANY delta; gating and
    -- registration-creation only for increases.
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

        -- gate 3: cap ladder (cap frozen at first exposure wins if registered)
        SELECT o_cap_ugx, o_max_concurrent, o_clean_events
          INTO v_cap, v_conc, v_clean FROM public._organiser_cap(p_organiser_id);
        IF v_reg.gathering_id IS NOT NULL THEN
            v_cap := v_reg.cap_ugx_at_golive;
        END IF;
        -- C1 / RULING 1: _gathering_paid_potential_ugx RAISEs its OWN error
        -- (paid_tier_requires_capacity) if a paid tier here has no capacity.
        v_current := public._gathering_paid_potential_ugx(p_gathering_id);
        IF v_current + p_delta_ugx > v_cap THEN
            RAISE EXCEPTION 'organiser_cap_exceeded: paid potential % + % exceeds cap % (clean events: %)',
                v_current, p_delta_ugx, v_cap, v_clean
                USING ERRCODE = 'check_violation';
        END IF;

        IF v_reg.gathering_id IS NULL THEN
            -- ── WHOLE-BRANCH REVIEW C1: FIRST paid exposure on this gathering.
            -- Register it HERE, under the level-4 lock this call already holds,
            -- with the full go-live gate set. Before this, an unregistered
            -- gathering was simply waved through both platform-level gates and
            -- its exposure never existed as far as the ceiling, the
            -- concurrency bound or the soft-line sweep were concerned.

            -- gate 4a — concurrency. Live predicate IDENTICAL to
            -- `_platform_live_exposure_ugx` so the two views of "live" can
            -- never disagree. No self-exclusion is needed or wanted: this
            -- gathering provably has no registration row yet.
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

            -- gate 4b — platform hard ceiling. The whole post-write potential
            -- is new to the platform sum, because there is no registration row
            -- for this gathering yet.
            IF public._platform_live_exposure_ugx() + v_current + p_delta_ugx > v_hard THEN
                RAISE EXCEPTION 'platform_ceiling_reached: live exposure would exceed the hard ceiling'
                    USING ERRCODE = 'check_violation';
            END IF;

            -- Freeze the cap. `cap_ugx_at_golive` keeps its name (renaming it
            -- would be a column rewrite for no behavioural gain) but its
            -- meaning is now "the ladder cap in force when this gathering
            -- FIRST acquired paid exposure" — see the COMMENT below.
            INSERT INTO public.gathering_exposure_registration
                (gathering_id, organiser_id, cap_ugx_at_golive, potential_ugx)
            VALUES (p_gathering_id, p_organiser_id, v_cap,
                    GREATEST(0, v_current + p_delta_ugx));
            v_created := TRUE;

        ELSIF public._platform_live_exposure_ugx() + p_delta_ugx > v_hard THEN
            -- post-registration increase: only the delta is new to the sum.
            RAISE EXCEPTION 'platform_ceiling_reached: live exposure would exceed the hard ceiling'
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- keep the registration's potential current (positive or negative delta).
    -- Skipped when this call just INSERTed the row at its post-write value —
    -- applying the delta again would double-charge it.
    IF NOT v_created AND v_reg.gathering_id IS NOT NULL THEN
        UPDATE public.gathering_exposure_registration
           SET potential_ugx = GREATEST(0, potential_ugx + p_delta_ugx),
               updated_at    = now()
         WHERE gathering_id = p_gathering_id;
    END IF;
END;
$fn$;

REVOKE EXECUTE ON FUNCTION public._apply_paid_exposure_delta(uuid, uuid, bigint) FROM PUBLIC, anon, authenticated, service_role;


-- ── (2) _register_gathering_exposure — adopt, or refuse a genuine double ───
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
    v_reg public.gathering_exposure_registration%ROWTYPE;
    v_status TEXT;
BEGIN
    -- A free / RSVP gathering carries no settlement exposure: no registration,
    -- no gates, nothing to serialise. It must not even take the level-4 lock —
    -- the 60-second Go Live proof covers free gatherings too.
    --
    -- This RAISEs paid_tier_requires_capacity (via
    -- `_gathering_paid_potential_ugx`) if any paid tier on this gathering has
    -- no capacity limit.
    v_potential := public._gathering_paid_potential_ugx(p_gathering_id);
    IF v_potential = 0 THEN
        RETURN;
    END IF;

    -- LOCK LEVEL 4. The caller (go_live) already holds the gathering row lock
    -- (level 3), so this respects the contract in 20260809100000's header.
    PERFORM public._lock_platform_exposure();

    SELECT hard_ceiling_ugx INTO v_hard FROM public.platform_money_config WHERE id;

    -- gate 2 — receivable (seam; truthfully zero until a fronting rail exists).
    -- Runs on BOTH branches: it is time-varying and organiser-scoped, so it can
    -- have something new to say between first exposure and go-live.
    IF public._organiser_receivable_outstanding_ugx(p_organiser_id) > 0 THEN
        RAISE EXCEPTION 'organiser_receivable_overdue: settle the outstanding balance before going live with paid tiers'
            USING ERRCODE = 'check_violation';
    END IF;

    -- LOCK LEVEL 5.
    SELECT * INTO v_reg FROM public.gathering_exposure_registration
     WHERE gathering_id = p_gathering_id FOR UPDATE;

    IF v_reg.gathering_id IS NOT NULL THEN
        -- Defensive: the registration's organiser and the caller's must agree.
        -- They always do today (the chokepoint cross-checks against the
        -- gathering row and go_live reads the organiser off that same row), so
        -- a mismatch means an invariant broke somewhere upstream — fail loud.
        IF v_reg.organiser_id IS DISTINCT FROM p_organiser_id THEN
            RAISE EXCEPTION 'organiser_mismatch: gathering %''s exposure registration belongs to a different organiser than the one going live', p_gathering_id
                USING ERRCODE = 'check_violation';
        END IF;

        SELECT g.status INTO v_status FROM public.gathering g WHERE g.id = p_gathering_id;

        IF v_status = 'LIVE' THEN
            -- A genuine RE-registration: this gathering is already live and
            -- already holds its concurrency slot. Unreachable through go_live
            -- (its status guard refuses a LIVE gathering before it ever gets
            -- here). Refused rather than upserted for the reasons recorded in
            -- 20260809110000: which cap wins, whether the slot is re-consumed
            -- and whether the domain event fires twice are product rulings
            -- that do not exist. Refusing keeps the frozen cap honest and makes
            -- the missing ruling visible the day pause/resume is added.
            RAISE EXCEPTION 'gathering_already_registered: gathering % is already LIVE and already holds an exposure registration; re-registration has no defined cap or concurrency semantics and is refused', p_gathering_id
                USING ERRCODE = 'check_violation';
        END IF;

        -- ADOPT (the normal paid go-live since the C1 fix): the chokepoint
        -- registered this gathering when its first paid tier was created. Gate
        -- 3 and gate 4a already ran then and must NOT run again (see the header
        -- for why each would be actively wrong). Gate 4b re-runs in its
        -- non-double-counting form: this gathering's potential is already
        -- inside the live sum, so the question is spec §5's — is the platform
        -- over its ceiling right now?
        IF public._platform_live_exposure_ugx() > v_hard THEN
            RAISE EXCEPTION 'platform_ceiling_reached: live exposure is at or over the hard ceiling — no new paid go-lives until exposure retires'
                USING ERRCODE = 'check_violation';
        END IF;
        RETURN;
    END IF;

    -- ── UNREGISTERED: the full first-registration path (unchanged). Now only
    -- reachable when paid tier rows arrived by a non-RPC write, because every
    -- RPC route to positive paid potential registers through the chokepoint.
    SELECT o_cap_ugx, o_max_concurrent, o_clean_events
      INTO v_cap, v_conc, v_clean FROM public._organiser_cap(p_organiser_id);

    -- gate 3 — cap (final sigma check at the go-live boundary)
    IF v_potential > v_cap THEN
        RAISE EXCEPTION 'organiser_cap_exceeded: paid potential % exceeds cap % (clean events: %)',
            v_potential, v_cap, v_clean USING ERRCODE = 'check_violation';
    END IF;

    -- gate 4a — concurrency. Live predicate IDENTICAL to
    -- `_platform_live_exposure_ugx`. No self-exclusion: provably unregistered.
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

    -- gate 4b — platform hard ceiling, full-potential form.
    IF public._platform_live_exposure_ugx() + v_potential > v_hard THEN
        RAISE EXCEPTION 'platform_ceiling_reached: live exposure would exceed the hard ceiling'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.gathering_exposure_registration
        (gathering_id, organiser_id, cap_ugx_at_golive, potential_ugx)
    VALUES (p_gathering_id, p_organiser_id, v_cap, v_potential);
END;
$fn$;

REVOKE EXECUTE ON FUNCTION public._register_gathering_exposure(UUID, UUID) FROM PUBLIC, anon, authenticated, service_role;


-- ── (3) the column's meaning changed; say so where a reader will look ──────
COMMENT ON COLUMN public.gathering_exposure_registration.cap_ugx_at_golive IS
'The per-gathering settlement cap (UGX minor units) frozen when this gathering FIRST acquired positive paid exposure — since migration 20260809150000 that is normally the first paid create_tier, not go_live. The name is historical: renaming it would rewrite the column for no behavioural gain. A later ladder change never retro-binds this value.';
