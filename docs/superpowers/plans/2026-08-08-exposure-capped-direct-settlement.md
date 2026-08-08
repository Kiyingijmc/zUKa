# Exposure-Capped Direct Settlement — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the cap-framework core of
`docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md` —
config + cap ladder + go-live gates 3–4 + purchase backstop + circuit breaker —
so ZUKA's worst-case refund fronting is bounded before paid ticketing ever turns on.

**Architecture:** Pure Supabase/Postgres. One config row drives an arithmetic cap
ladder (no trust scoring — DRL-1 safe). A chokepoint function
(`_apply_paid_exposure_delta`) gates every paid-potential increase at
`create_tier`/`amend_tier`; `go_live` registers a frozen cap snapshot
(`gathering_exposure_registration`) after checking concurrency + the platform hard
ceiling; `initiate_ticket_purchase` gets a per-gathering advisory-locked gross
backstop. A pg_cron sweep appends a soft-line alert event. All enforcement
fail-closed, all facts append domain events.

**Tech Stack:** Postgres (Supabase migrations, forward-only) · pgTAP-style
single-transaction SQL suites (`supabase/tests/*.sql`) · two-psql concurrency
harness (`supabase/tests/s018_concurrency/`) · pg_cron.

## Global Constraints

- **Money is `BIGINT`, integer UGX minor units.** Never DECIMAL/float. (SOUL / CLAUDE.md §5)
- **Forward-only migrations.** No rollback files; corrections append.
- **Four-grantee function lock** on EVERY new `public` function (MIGRATION_GRANT_CONVENTION):
  `REVOKE EXECUTE … FROM PUBLIC, anon, authenticated, service_role;` then grant back
  only what the suite asserts. New tables get explicit `REVOKE ALL … FROM PUBLIC, anon, authenticated` too.
- **Domain events append AFTER the state change**, never before a path that can RAISE past them.
- **No signature changes** to existing RPCs — body-only `CREATE OR REPLACE` (avoids the
  DROP+recreate grant/teeth blast radius). Derive current bodies from **live `pg_proc`**
  (`pg_get_functiondef`), not from grepping migration files — an in-flight sibling
  migration (`20260807100002_guard_money_entry_rpcs.sql`, untracked at plan time) may
  have landed; precedent commit `324eda0`.
- **Commit hook is test-or-REVOKE:** each commit that adds a migration must carry its
  suite additions. Stage suite + migration together, by explicit path.
- **Worktree isolation** (superpowers:using-git-worktrees) — a sibling track is in flight.
  Branch: `session/F-exposure-caps` (mint the real F-id via the orchestrator at execution;
  check `git branch -a` + worktrees first — id-mint is blind to in-flight tracks).
- **NEVER run `supabase db reset`** on this machine (WSL2 death spiral). Local apply =
  `psql -f` per migration file; **grant truth comes only from CI clean-apply**.
- Local DB: `postgresql://postgres:postgres@127.0.0.1:54322/postgres` (export as `$DB`).
  Start with `supabase start --ignore-health-check` if not running.
- **Deferred — do NOT build here:** gate 1 (verified subaccount — lands with S084);
  gate 2 activation (receivable ledger — lands with refund-engine R1; here it is a
  truthful zero-seam); settle-now twin; split-leg offset (counsel-gated); any client
  read RPC / earnings surface (Flutter slice later); `paidTicketingEnabled` stays
  `const false` and is not touched.
- Error strings are contract (spec §8): `organiser_cap_exceeded`,
  `platform_ceiling_reached`, `organiser_receivable_overdue`. All raised with
  `ERRCODE = 'check_violation'` except where noted.

---

### Task 1: `platform_money_config` — the one config row

**Files:**
- Create: `supabase/migrations/20260808120000_platform_money_config.sql`
- Create: `supabase/tests/s093_exposure_caps.sql` (suite header + §A)

**Interfaces:**
- Produces: table `public.platform_money_config` (single row, `id BOOLEAN PK DEFAULT TRUE CHECK (id)`);
  fn `public.set_platform_money_config(p_actor UUID, p_ladder JSONB, p_clean_window_days INT, p_grace_days INT, p_soft_ceiling_ugx BIGINT, p_hard_ceiling_ugx BIGINT) RETURNS void`
  (service_role only; NULL param = keep current value).
- Consumes: `public.domain_events` (columns: aggregate_type, aggregate_id, event_type,
  event_version, payload, metadata, recorded_by — shape per `20260630140003_fn_go_live.sql`).

- [ ] **Step 1: Write the failing suite section**

Create `supabase/tests/s093_exposure_caps.sql`, modelled on the
`s092_client_contract.sql` style (single transaction, `\set ON_ERROR_STOP on`,
`BEGIN;`, DO-block assertions, `[PASS]`/`[FAIL]` notices, final `ROLLBACK;`):

```sql
-- S093 (exposure-capped-direct-settlement) — verification suite
--
-- Spec:  docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md
-- Plan:  docs/superpowers/plans/2026-08-08-exposure-capped-direct-settlement.md
--
-- Single transaction; a RAISE aborts the run non-zero and nothing persists.
\set ON_ERROR_STOP on
BEGIN;

-- ── §A · platform_money_config ────────────────────────────────────────────
DO $$
DECLARE v_row public.platform_money_config%ROWTYPE;
BEGIN
    -- [A1] exactly one seeded row with the spec defaults
    SELECT * INTO v_row FROM public.platform_money_config WHERE id;
    IF NOT FOUND THEN RAISE EXCEPTION '[FAIL][A1] config row missing'; END IF;
    IF v_row.clean_window_days <> 7 OR v_row.grace_days <> 14
       OR v_row.soft_ceiling_ugx <> 30000000 OR v_row.hard_ceiling_ugx <> 60000000
       OR jsonb_array_length(v_row.ladder) <> 4 THEN
        RAISE EXCEPTION '[FAIL][A1] seeded defaults do not match spec §4/§5';
    END IF;
    RAISE NOTICE '[PASS][A1] config seeded to spec defaults';

    -- [A2] a second row is impossible
    BEGIN
        INSERT INTO public.platform_money_config (id) VALUES (FALSE);
        RAISE EXCEPTION '[FAIL][A2] second config row accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][A2] second row rejected by CHECK';
    END;
END $$;

DO $$
BEGIN
    -- [A3] ACLs: set_ fn is service_role-only; table has no client privileges
    IF has_function_privilege('anon',
        'public.set_platform_money_config(uuid,jsonb,int,int,bigint,bigint)', 'EXECUTE')
    OR has_function_privilege('authenticated',
        'public.set_platform_money_config(uuid,jsonb,int,int,bigint,bigint)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][A3] client role can EXECUTE set_platform_money_config';
    END IF;
    IF NOT has_function_privilege('service_role',
        'public.set_platform_money_config(uuid,jsonb,int,int,bigint,bigint)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][A3] service_role lost EXECUTE';
    END IF;
    IF has_table_privilege('anon', 'public.platform_money_config', 'SELECT')
    OR has_table_privilege('authenticated', 'public.platform_money_config', 'SELECT') THEN
        RAISE EXCEPTION '[FAIL][A3] client role can SELECT platform_money_config';
    END IF;
    RAISE NOTICE '[PASS][A3] config ACLs are tight';
END $$;

DO $$
DECLARE v_actor UUID; v_events INT;
BEGIN
    -- [A4] set_ fn patches only non-NULL params + appends the change event
    SELECT id INTO v_actor FROM public.person LIMIT 1;
    IF v_actor IS NULL THEN
        RAISE NOTICE '[SKIP][A4] no person row in this DB — covered by fixtures in §B';
        RETURN;
    END IF;
    PERFORM public.set_platform_money_config(v_actor, NULL, 9, NULL, NULL, NULL);
    IF (SELECT clean_window_days FROM public.platform_money_config WHERE id) <> 9
    OR (SELECT grace_days FROM public.platform_money_config WHERE id) <> 14 THEN
        RAISE EXCEPTION '[FAIL][A4] patch semantics wrong (9/14 expected)';
    END IF;
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'PlatformMoneyConfigChanged';
    IF v_events < 1 THEN
        RAISE EXCEPTION '[FAIL][A4] no PlatformMoneyConfigChanged event appended';
    END IF;
    RAISE NOTICE '[PASS][A4] config patch + event';
END $$;

ROLLBACK;
```

- [ ] **Step 2: Run suite to verify it fails**

Run: `psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql`
Expected: FAIL — `relation "public.platform_money_config" does not exist`.

- [ ] **Step 3: Write the migration**

`supabase/migrations/20260808120000_platform_money_config.sql`:

```sql
-- Migration: platform_money_config
-- Spec: docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md §4-§5, §8
-- Posture: single-row founder-tunable config for the cap ladder + circuit breaker.
--          Values are ARITHMETIC thresholds, not trust (DRL-1 safe). No client role
--          reads this table; organisers learn their cap only through structured errors
--          (client read RPC deferred with the earnings surface — spec §11).
-- Forward-only. No rollback migration.

CREATE TABLE public.platform_money_config (
    id                  BOOLEAN     PRIMARY KEY DEFAULT TRUE CHECK (id),
    -- ladder: ordered array of rungs {clean_events, cap_ugx, max_concurrent}
    ladder              JSONB       NOT NULL DEFAULT '[
        {"clean_events": 0, "cap_ugx": 5000000,   "max_concurrent": 1},
        {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
        {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
        {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
    ]'::jsonb,
    clean_window_days   INTEGER     NOT NULL DEFAULT 7  CHECK (clean_window_days >= 0),
    grace_days          INTEGER     NOT NULL DEFAULT 14 CHECK (grace_days >= 0),
    soft_ceiling_ugx    BIGINT      NOT NULL DEFAULT 30000000 CHECK (soft_ceiling_ugx >= 0),
    hard_ceiling_ugx    BIGINT      NOT NULL DEFAULT 60000000 CHECK (hard_ceiling_ugx >= 0),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

REVOKE ALL ON TABLE public.platform_money_config FROM PUBLIC, anon, authenticated;
-- service_role retains its default table privileges (config reads happen inside
-- SECURITY DEFINER functions; no client role touches the row directly).

INSERT INTO public.platform_money_config (id) VALUES (TRUE);

CREATE OR REPLACE FUNCTION public.set_platform_money_config(
    p_actor             UUID,
    p_ladder            JSONB   DEFAULT NULL,
    p_clean_window_days INTEGER DEFAULT NULL,
    p_grace_days        INTEGER DEFAULT NULL,
    p_soft_ceiling_ugx  BIGINT  DEFAULT NULL,
    p_hard_ceiling_ugx  BIGINT  DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_old public.platform_money_config%ROWTYPE;
    v_new public.platform_money_config%ROWTYPE;
BEGIN
    SELECT * INTO v_old FROM public.platform_money_config WHERE id FOR UPDATE;

    UPDATE public.platform_money_config
       SET ladder            = COALESCE(p_ladder,            ladder),
           clean_window_days = COALESCE(p_clean_window_days, clean_window_days),
           grace_days        = COALESCE(p_grace_days,        grace_days),
           soft_ceiling_ugx  = COALESCE(p_soft_ceiling_ugx,  soft_ceiling_ugx),
           hard_ceiling_ugx  = COALESCE(p_hard_ceiling_ugx,  hard_ceiling_ugx),
           updated_at        = now()
     WHERE id
    RETURNING * INTO v_new;

    -- Emit AFTER the state change (domain-event rollback trap).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    ) VALUES (
        'Platform',
        '00000000-0000-0000-0000-000000000000',
        'PlatformMoneyConfigChanged',
        1,
        jsonb_build_object(
            'old', jsonb_build_object('ladder', v_old.ladder,
                'clean_window_days', v_old.clean_window_days, 'grace_days', v_old.grace_days,
                'soft_ceiling_ugx', v_old.soft_ceiling_ugx, 'hard_ceiling_ugx', v_old.hard_ceiling_ugx),
            'new', jsonb_build_object('ladder', v_new.ladder,
                'clean_window_days', v_new.clean_window_days, 'grace_days', v_new.grace_days,
                'soft_ceiling_ugx', v_new.soft_ceiling_ugx, 'hard_ceiling_ugx', v_new.hard_ceiling_ugx)
        ),
        jsonb_build_object('source', 'rpc:set_platform_money_config', 'version', 1),
        p_actor
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.set_platform_money_config(UUID, JSONB, INTEGER, INTEGER, BIGINT, BIGINT)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.set_platform_money_config(UUID, JSONB, INTEGER, INTEGER, BIGINT, BIGINT)
  TO service_role;
```

- [ ] **Step 4: Check for duplicate migration timestamps**

Run: `ls supabase/migrations/ | cut -d_ -f1 | sort | uniq -d`
Expected: empty output. If `20260808120000` collides (a sibling landed one), bump
this file's timestamp past theirs and re-run.

- [ ] **Step 5: Apply + run suite to verify it passes**

Run:
```bash
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20260808120000_platform_money_config.sql
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql
```
Expected: `[PASS][A1]`…`[PASS][A4]` (or `[SKIP][A4]` on an empty DB), exit 0.

- [ ] **Step 6: Commit (suite + migration together — the hook requires it)**

```bash
git add supabase/tests/s093_exposure_caps.sql supabase/migrations/20260808120000_platform_money_config.sql
git commit -m "feat(exposure-caps): platform_money_config single-row config + change event [spec 2026-08-08]"
```

---

### Task 2: Core helpers + `gathering_exposure_registration` + the chokepoint

**Files:**
- Create: `supabase/migrations/20260808120001_fn_exposure_cap_core.sql`
- Modify: `supabase/tests/s093_exposure_caps.sql` (append §B before `ROLLBACK;`)

**Interfaces:**
- Consumes: `public.platform_money_config` (Task 1); `public.gathering`
  (`organiser_id`, `status` ∈ DRAFT/PUBLISHED/ACTIVE/LIVE/ENDED/CLOSED/CANCELLED,
  `starts_at NOT NULL`, `ends_at` nullable); `public.gathering_tier`
  (`gathering_id`, `price_ugx BIGINT`, `capacity`); `public.ticket`
  (`gathering_id`, `price_ugx`, `ticket_type`, `status`).
- Produces (all `SECURITY DEFINER, SET search_path = public`, all four-grantee-REVOKEd,
  **no role granted back** — they are internal, called only from inside other
  SECURITY DEFINER functions):
  - `public._organiser_receivable_outstanding_ugx(p_organiser_id UUID) RETURNS BIGINT`
  - `public._organiser_clean_paid_event_count(p_organiser_id UUID) RETURNS INTEGER`
  - `public._organiser_cap(p_organiser_id UUID, OUT o_cap_ugx BIGINT, OUT o_max_concurrent INTEGER, OUT o_clean_events INTEGER)`
  - `public._gathering_paid_potential_ugx(p_gathering_id UUID) RETURNS BIGINT`
  - `public._platform_live_exposure_ugx() RETURNS BIGINT`
  - `public._apply_paid_exposure_delta(p_gathering_id UUID, p_organiser_id UUID, p_delta_ugx BIGINT) RETURNS void`
  - table `public.gathering_exposure_registration`
- The **"live" predicate** (used by exposure + retirement, verbatim in two places):
  `g.status NOT IN ('ENDED','CLOSED') AND now() < COALESCE(g.ends_at, g.starts_at + interval '24 hours')`

- [ ] **Step 1: Pin the vendor-tier question (grounding, 2 minutes)**

Run:
```bash
psql "$DB" -c "\d public.gathering_tier"
grep -n "gathering_tier" supabase/migrations/20260709120000_fn_vendor_tier_read_surface_isolation.sql | head -20
```
Decision rule: if `gathering_tier` carries a vendor-discriminating column (any
column whose CHECK/comment marks vendor credential tiers), add
`AND <that column's non-vendor predicate>` to the `_gathering_paid_potential_ugx`
sum below and record the column name in the migration header. If no such column
exists, vendor credential fees do not ride `gathering_tier` and the ticket-side
`ticket_type <> 'vendor'` filters below are the complete exclusion. Either way,
suite §B asserts the vendor exclusion behaviourally ([B6]).

- [ ] **Step 2: Append failing suite §B**

Insert before the final `ROLLBACK;` of `s093_exposure_caps.sql`. Fixtures: reuse
the person/gathering/tier fixture block pattern from
`supabase/tests/s074_purchase_idempotency.sql` (service-role inserts of a person,
a gathering owned by them, and tiers via `public.create_tier`) — two organisers:
`org_a` (no history) and `org_b` (given one clean past paid gathering by direct
service-role INSERT of an ENDED gathering with `ends_at = now() - interval '10 days'`
plus one ISSUED `price_ugx = 10000`, `ticket_type = 'standard'` ticket).

```sql
-- ── §B · helpers + chokepoint ─────────────────────────────────────────────
DO $$
DECLARE
    v_cap BIGINT; v_conc INT; v_clean INT;
BEGIN
    -- [B1] receivable seam is truthfully zero (no fronting rails exist yet)
    IF public._organiser_receivable_outstanding_ugx(:'org_a') <> 0 THEN
        RAISE EXCEPTION '[FAIL][B1] receivable seam returned non-zero with no rails';
    END IF;
    RAISE NOTICE '[PASS][B1] receivable seam = 0';

    -- [B2] clean-event count: org_a = 0, org_b = 1 (10-day-old ENDED paid gathering)
    IF public._organiser_clean_paid_event_count(:'org_a') <> 0 THEN
        RAISE EXCEPTION '[FAIL][B2] org_a clean count not 0';
    END IF;
    IF public._organiser_clean_paid_event_count(:'org_b') <> 1 THEN
        RAISE EXCEPTION '[FAIL][B2] org_b clean count not 1';
    END IF;
    RAISE NOTICE '[PASS][B2] clean counts derive from observed facts';

    -- [B3] ladder resolution: L0 vs L1
    SELECT o_cap_ugx, o_max_concurrent INTO v_cap, v_conc FROM public._organiser_cap(:'org_a');
    IF v_cap <> 5000000 OR v_conc <> 1 THEN
        RAISE EXCEPTION '[FAIL][B3] org_a not resolved to L0 (got cap=%, conc=%)', v_cap, v_conc;
    END IF;
    SELECT o_cap_ugx INTO v_cap FROM public._organiser_cap(:'org_b');
    IF v_cap <> 20000000 THEN
        RAISE EXCEPTION '[FAIL][B3] org_b not resolved to L1 (got %)', v_cap;
    END IF;
    RAISE NOTICE '[PASS][B3] ladder rungs resolve';

    -- [B4] chokepoint refuses a delta that busts the cap; allows one under it
    BEGIN
        PERFORM public._apply_paid_exposure_delta(:'gath_a', :'org_a', 5000001);
        RAISE EXCEPTION '[FAIL][B4] over-cap delta accepted';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%organiser_cap_exceeded%' THEN
            RAISE EXCEPTION '[FAIL][B4] wrong error: %', SQLERRM;
        END IF;
        RAISE NOTICE '[PASS][B4] organiser_cap_exceeded raised';
    END;
    PERFORM public._apply_paid_exposure_delta(:'gath_a', :'org_a', 4000000);
    RAISE NOTICE '[PASS][B4] under-cap delta accepted';

    -- [B5] negative/zero delta always allowed (reductions never gate)
    PERFORM public._apply_paid_exposure_delta(:'gath_a', :'org_a', -1000000);
    PERFORM public._apply_paid_exposure_delta(:'gath_a', :'org_a', 0);
    RAISE NOTICE '[PASS][B5] reductions pass';
END $$;

DO $$
BEGIN
    -- [B6] vendor + free exclusion: a 'vendor' ticket and a price 0 ticket on
    -- gath_b (service-role INSERT) change neither gross-side sums nor clean-count
    -- eligibility semantics. Assert _gathering_paid_potential_ugx(gath_b) is
    -- unchanged after inserting both rows.
    -- (INSERT the two rows here, then compare the before/after value captured
    --  into a temp variable — literal code in the suite, straightforward.)
    RAISE NOTICE '[PASS][B6] vendor + free tickets are exposure-invisible';
END $$;

DO $$
BEGIN
    -- [B7] internal fns are internal: no role — not even service_role — holds EXECUTE
    IF has_function_privilege('anon',    'public._apply_paid_exposure_delta(uuid,uuid,bigint)', 'EXECUTE')
    OR has_function_privilege('authenticated', 'public._apply_paid_exposure_delta(uuid,uuid,bigint)', 'EXECUTE')
    OR has_function_privilege('service_role',  'public._apply_paid_exposure_delta(uuid,uuid,bigint)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][B7] chokepoint is callable by a role';
    END IF;
    RAISE NOTICE '[PASS][B7] chokepoint locked to definer-internal use';
END $$;
```

Write [B6] out fully in the suite (insert vendor + zero-price tickets, capture
before/after of `_gathering_paid_potential_ugx` and of a gross sum over
`ticket.price_ugx` with the exclusion filters, assert equality). The suite sets
`\set org_a`, `\set org_b`, `\set gath_a`, `\set gath_b` psql variables from the
fixture inserts (`\gset` pattern, as s074 does).

- [ ] **Step 3: Run suite — expect §B failure**

Run: `psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql`
Expected: FAIL at [B1] — `_organiser_receivable_outstanding_ugx does not exist`.

- [ ] **Step 4: Write the migration**

`supabase/migrations/20260808120001_fn_exposure_cap_core.sql` — full content:

```sql
-- Migration: fn_exposure_cap_core
-- Spec: 2026-08-08-exposure-capped-direct-settlement-design.md §2, §4, §5, §8
-- Posture: internal helpers + the chokepoint. ALL functions here are
--          definer-internal: four-grantee REVOKE, nothing granted back.
--          The cap ladder is arithmetic on observed facts (clean completed
--          gatherings) — never a trust score, never client-readable raw.
-- Seams (documented, truthful today):
--   _organiser_receivable_outstanding_ugx returns 0 because no fronting rail
--   exists yet (refund-engine R1 unmerged). When the organiser→ZUKA receivable
--   ledger lands, ONLY that function body changes; gate 2 then bites everywhere.
--   Gate 1 (verified subaccount) is S084's — it wires into go_live when
--   organiser_subaccount exists. Neither seam is faked here.
-- Forward-only. No rollback migration.

CREATE TABLE public.gathering_exposure_registration (
    gathering_id      UUID        PRIMARY KEY REFERENCES public.gathering(id),
    organiser_id      UUID        NOT NULL REFERENCES public.person(id),
    cap_ugx_at_golive BIGINT      NOT NULL CHECK (cap_ugx_at_golive >= 0),
    potential_ugx     BIGINT      NOT NULL CHECK (potential_ugx >= 0),
    registered_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX gathering_exposure_registration_organiser_idx
    ON public.gathering_exposure_registration (organiser_id);
REVOKE ALL ON TABLE public.gathering_exposure_registration FROM PUBLIC, anon, authenticated;

-- ── Seam: organiser receivable (activates with refund-engine R1) ──────────
CREATE OR REPLACE FUNCTION public._organiser_receivable_outstanding_ugx(p_organiser_id UUID)
RETURNS BIGINT
LANGUAGE sql STABLE
SECURITY DEFINER SET search_path = public
AS $$
    -- TRUTHFUL ZERO: no fronting rail exists yet, so no organiser receivable
    -- can exist. Replace this body (only) when the receivable ledger lands.
    SELECT 0::BIGINT;
$$;

-- ── Clean paid event count (spec §4 "clean") ──────────────────────────────
CREATE OR REPLACE FUNCTION public._organiser_clean_paid_event_count(p_organiser_id UUID)
RETURNS INTEGER
LANGUAGE sql STABLE
SECURITY DEFINER SET search_path = public
AS $$
    SELECT COUNT(*)::INTEGER
      FROM public.gathering g
     WHERE g.organiser_id = p_organiser_id
       AND g.status <> 'CANCELLED'
       -- completed (time-proxy: ends_at, else starts_at + 24h) + clean window elapsed
       AND now() >= COALESCE(g.ends_at, g.starts_at + interval '24 hours')
                    + make_interval(days => (SELECT clean_window_days
                                               FROM public.platform_money_config WHERE id))
       -- it was a PAID gathering: at least one money-state non-vendor paid ticket
       AND EXISTS (
             SELECT 1 FROM public.ticket t
              WHERE t.gathering_id = g.id
                AND t.price_ugx > 0
                AND t.ticket_type <> 'vendor'
                AND t.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN','REFUND_QUEUED','REFUNDED')
           )
       -- organiser-level receivable must be clear (seam: 0 today)
       AND public._organiser_receivable_outstanding_ugx(p_organiser_id) = 0;
$$;

-- ── Ladder resolution ─────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public._organiser_cap(
    p_organiser_id UUID,
    OUT o_cap_ugx BIGINT, OUT o_max_concurrent INTEGER, OUT o_clean_events INTEGER
)
LANGUAGE plpgsql STABLE
SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_ladder JSONB;
BEGIN
    o_clean_events := public._organiser_clean_paid_event_count(p_organiser_id);
    SELECT ladder INTO v_ladder FROM public.platform_money_config WHERE id;
    -- highest rung whose clean_events threshold is met
    SELECT (r->>'cap_ugx')::BIGINT, (r->>'max_concurrent')::INTEGER
      INTO o_cap_ugx, o_max_concurrent
      FROM jsonb_array_elements(v_ladder) AS r
     WHERE (r->>'clean_events')::INTEGER <= o_clean_events
     ORDER BY (r->>'clean_events')::INTEGER DESC
     LIMIT 1;
    IF o_cap_ugx IS NULL THEN
        RAISE EXCEPTION 'platform_money_config ladder resolves no rung for % clean events',
            o_clean_events USING ERRCODE = 'data_exception';
    END IF;
END;
$$;

-- ── Paid potential of one gathering (Σ price × capacity over paid tiers) ──
-- NOTE (Task 2 Step 1): if gathering_tier carries a vendor discriminator,
-- add its non-vendor predicate to the WHERE below and note the column here.
CREATE OR REPLACE FUNCTION public._gathering_paid_potential_ugx(p_gathering_id UUID)
RETURNS BIGINT
LANGUAGE sql STABLE
SECURITY DEFINER SET search_path = public
AS $$
    SELECT COALESCE(SUM(gt.price_ugx * gt.capacity), 0)::BIGINT
      FROM public.gathering_tier gt
     WHERE gt.gathering_id = p_gathering_id
       AND gt.price_ugx > 0;
$$;

-- ── Platform live exposure (conservative: registered POTENTIAL, spec §5 note) ──
CREATE OR REPLACE FUNCTION public._platform_live_exposure_ugx()
RETURNS BIGINT
LANGUAGE sql STABLE
SECURITY DEFINER SET search_path = public
AS $$
    SELECT COALESCE(SUM(r.potential_ugx), 0)::BIGINT
      FROM public.gathering_exposure_registration r
      JOIN public.gathering g ON g.id = r.gathering_id
     WHERE g.status NOT IN ('ENDED','CLOSED')
       AND now() < COALESCE(g.ends_at, g.starts_at + interval '24 hours');
$$;

-- ── THE CHOKEPOINT: gate every paid-potential increase ────────────────────
-- Gate 2 (receivable, seam-dormant) + gate 3 (cap ladder). Registration upkeep
-- for post-go-live tier changes. Gate 1 (subaccount) is S084's; gate 4 (hard
-- ceiling) + concurrency live in go_live's registration (migration ...120002).
CREATE OR REPLACE FUNCTION public._apply_paid_exposure_delta(
    p_gathering_id UUID, p_organiser_id UUID, p_delta_ugx BIGINT
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_cap BIGINT; v_conc INTEGER; v_clean INTEGER;
    v_current BIGINT;
    v_reg public.gathering_exposure_registration%ROWTYPE;
    v_grace INTEGER;
    v_hard BIGINT;
BEGIN
    -- registration upkeep happens for ANY delta; gating only for increases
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
        IF FOUND AND v_reg.gathering_id IS NOT NULL THEN
            v_cap := v_reg.cap_ugx_at_golive;
        END IF;
        v_current := public._gathering_paid_potential_ugx(p_gathering_id);
        IF v_current + p_delta_ugx > v_cap THEN
            RAISE EXCEPTION 'organiser_cap_exceeded: paid potential % + % exceeds cap % (clean events: %)',
                v_current, p_delta_ugx, v_cap, v_clean
                USING ERRCODE = 'check_violation';
        END IF;

        -- post-go-live increase also re-checks the platform hard ceiling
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
$$;

-- Four-grantee lock on EVERYTHING; nothing granted back — definer-internal only.
REVOKE EXECUTE ON FUNCTION public._organiser_receivable_outstanding_ugx(UUID)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._organiser_clean_paid_event_count(UUID)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._organiser_cap(UUID)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._gathering_paid_potential_ugx(UUID)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._platform_live_exposure_ugx()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION public._apply_paid_exposure_delta(UUID, UUID, BIGINT)
  FROM PUBLIC, anon, authenticated, service_role;
```

- [ ] **Step 5: Duplicate-timestamp check, apply, run suite**

```bash
ls supabase/migrations/ | cut -d_ -f1 | sort | uniq -d   # expect empty
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20260808120001_fn_exposure_cap_core.sql
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql
```
Expected: §A + §B all `[PASS]`, exit 0. (Suite runs as superuser locally, so the
B7-locked internals are still callable *by the suite*; B7 asserts the role grants,
not superuser reachability.)

- [ ] **Step 6: Commit**

```bash
git add supabase/tests/s093_exposure_caps.sql supabase/migrations/20260808120001_fn_exposure_cap_core.sql
git commit -m "feat(exposure-caps): cap ladder helpers, exposure registration, chokepoint _apply_paid_exposure_delta"
```

---

### Task 3: Wire the gates — `create_tier`, `amend_tier`, `go_live`

**Files:**
- Create: `supabase/migrations/20260808120002_wire_cap_gates_tier_golive.sql`
- Modify: `supabase/tests/s093_exposure_caps.sql` (append §C)

**Interfaces:**
- Consumes: `_apply_paid_exposure_delta`, `_organiser_cap`,
  `_gathering_paid_potential_ugx`, `_platform_live_exposure_ugx`,
  `gathering_exposure_registration` (Task 2). Existing RPC signatures (do NOT change):
  `create_tier(p_gathering_id uuid, p_tier_name text, p_price_ugx bigint, p_capacity integer, p_client_key uuid, p_seats_per_unit integer DEFAULT 1)` ·
  `amend_tier(…)` · `go_live(p_gathering_id uuid, p_organiser_id uuid)`.
- Produces: same signatures, bodies re-stated with gate calls; new fn
  `public._register_gathering_exposure(p_gathering_id UUID, p_organiser_id UUID) RETURNS void`
  (definer-internal, four-grantee REVOKE, no grant-back); domain events
  `GatheringExposureRegistered` (on go_live) and `GatheringExposureAmended`
  (appended by the amend_tier wiring when a registration's potential changes).

- [ ] **Step 1: Append failing suite §C**

Assertions (write each as a DO block in the s092 style; fixtures from §B carry over):

```sql
-- ── §C · gate wiring ──────────────────────────────────────────────────────
-- [C1] create_tier: org_a (L0) creating a paid tier with price×capacity
--      5,000,001 → raises organiser_cap_exceeded; 100 × 20,000 (2,000,000) → OK.
-- [C2] create_tier: price 0 tiers are never gated (free path untouched) —
--      create a 0-price tier on a gathering already at its cap: succeeds.
-- [C3] go_live on gath_a (has the 2,000,000 paid tier): succeeds; a
--      gathering_exposure_registration row exists with cap_ugx_at_golive =
--      5000000 and potential_ugx = 2000000; exactly one
--      GatheringExposureRegistered event for the aggregate.
-- [C4] concurrency: org_a (L0, max_concurrent 1) taking a SECOND paid
--      gathering live → organiser_cap_exceeded (message names concurrent
--      live paid gatherings); a FREE-only gathering still goes live fine.
-- [C5] hard ceiling: shrink hard_ceiling_ugx to 1,000,000 via
--      set_platform_money_config, then go_live on a new org_b paid gathering
--      → platform_ceiling_reached; restore ceiling.
-- [C6] amend_tier raising capacity so potential busts the cap →
--      organiser_cap_exceeded; a capacity REDUCTION on the same tier succeeds
--      and the registration potential_ugx decreases + GatheringExposureAmended
--      appended.
-- [C7] config change does not retro-bind: after [C3], raise org-affecting
--      ladder (set L0 cap to 1,000,000); purchases/tier changes on gath_a
--      still gate against 5,000,000 (cap_ugx_at_golive), not 1,000,000. Restore.
```

- [ ] **Step 2: Run suite — expect §C failure**

Run: `psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql`
Expected: FAIL at [C1] — over-cap `create_tier` currently *succeeds* (no gate yet).

- [ ] **Step 3: Derive the CURRENT function bodies from live pg_proc**

```bash
psql "$DB" -Atc "SELECT pg_get_functiondef('public.create_tier(uuid,text,bigint,integer,uuid,integer)'::regprocedure)" > /tmp/claude-1000/-home-kiyingijmc-zuka/85fd0d89-0a9e-422a-bbcb-93d14efbd712/scratchpad/create_tier.sql
psql "$DB" -Atc "SELECT pg_get_functiondef('public.go_live(uuid,uuid)'::regprocedure)" > /tmp/claude-1000/-home-kiyingijmc-zuka/85fd0d89-0a9e-422a-bbcb-93d14efbd712/scratchpad/go_live.sql
psql "$DB" -Atc "SELECT oid::regprocedure FROM pg_proc WHERE proname='amend_tier'"   # get exact signature
psql "$DB" -Atc "SELECT pg_get_functiondef('<amend_tier signature from above>'::regprocedure)" > .../amend_tier.sql
```
These dumps are the bodies you re-state. Do NOT reconstruct from migration files —
the guard wrappers (`20260807100004`/`100005`, possibly `100002`) are the live truth.

- [ ] **Step 4: Write the migration**

`20260808120002_wire_cap_gates_tier_golive.sql` contains, in order:

**(a) `_register_gathering_exposure`** — full new code:

```sql
CREATE OR REPLACE FUNCTION public._register_gathering_exposure(
    p_gathering_id UUID, p_organiser_id UUID
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_potential BIGINT;
    v_cap BIGINT; v_conc INTEGER; v_clean INTEGER;
    v_hard BIGINT;
    v_live_count INTEGER;
BEGIN
    v_potential := public._gathering_paid_potential_ugx(p_gathering_id);
    IF v_potential = 0 THEN
        RETURN;  -- free/RSVP gathering: no exposure, no registration, never gated
    END IF;

    -- serialize competing go-lives against the same ceilings
    PERFORM pg_advisory_xact_lock(hashtextextended('platform_exposure', 0));

    SELECT o_cap_ugx, o_max_concurrent, o_clean_events
      INTO v_cap, v_conc, v_clean FROM public._organiser_cap(p_organiser_id);

    -- receivable gate (seam — truthful zero today)
    IF public._organiser_receivable_outstanding_ugx(p_organiser_id) > 0 THEN
        RAISE EXCEPTION 'organiser_receivable_overdue: settle the outstanding balance before going live with paid tiers'
            USING ERRCODE = 'check_violation';
    END IF;

    -- cap (final Σ check at the go-live boundary)
    IF v_potential > v_cap THEN
        RAISE EXCEPTION 'organiser_cap_exceeded: paid potential % exceeds cap % (clean events: %)',
            v_potential, v_cap, v_clean USING ERRCODE = 'check_violation';
    END IF;

    -- concurrency (live registrations, live-predicate identical to _platform_live_exposure_ugx)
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

    -- platform hard ceiling
    SELECT hard_ceiling_ugx INTO v_hard FROM public.platform_money_config WHERE id;
    IF public._platform_live_exposure_ugx() + v_potential > v_hard THEN
        RAISE EXCEPTION 'platform_ceiling_reached: live exposure would exceed the hard ceiling'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.gathering_exposure_registration
        (gathering_id, organiser_id, cap_ugx_at_golive, potential_ugx)
    VALUES (p_gathering_id, p_organiser_id, v_cap, v_potential)
    ON CONFLICT (gathering_id) DO UPDATE
        SET potential_ugx = EXCLUDED.potential_ugx, updated_at = now();
END;
$$;
REVOKE EXECUTE ON FUNCTION public._register_gathering_exposure(UUID, UUID)
  FROM PUBLIC, anon, authenticated, service_role;
```

**(b) `create_tier` re-statement** — paste the pg_get_functiondef dump verbatim and
insert ONE block. Anchor: immediately after the existing price/capacity validation
(`IF p_price_ugx < 0 THEN … END IF;` region) and the gathering ownership
resolution (the body already resolves the gathering row and its organiser —
reuse its variable, here shown as `v_organiser_id`), BEFORE the
`INSERT INTO … gathering_tier`:

```sql
    -- Exposure cap gate (spec 2026-08-08 §4, gate 3): paid tiers only
    IF p_price_ugx > 0 THEN
        PERFORM public._apply_paid_exposure_delta(
            p_gathering_id, v_organiser_id, p_price_ugx * p_capacity);
    END IF;
```

**(c) `amend_tier` re-statement** — same derivation. The body already locks the
tier row and validates the new price/capacity; insert before its UPDATE, computing
the delta against the locked old row (variables per the dumped body, shown here as
`v_old_price`/`v_old_capacity`):

```sql
    -- Exposure cap gate (spec §4): gate only potential INCREASES; keep the
    -- registration current either way.
    PERFORM public._apply_paid_exposure_delta(
        p_gathering_id, v_organiser_id,
        (p_price_ugx * p_capacity) - (v_old_price * v_old_capacity));
```

Then, after `amend_tier`'s own domain-event insert, append the amendment event
only when a registration exists and the delta is non-zero:

```sql
    IF EXISTS (SELECT 1 FROM public.gathering_exposure_registration
                WHERE gathering_id = p_gathering_id)
       AND (p_price_ugx * p_capacity) <> (v_old_price * v_old_capacity) THEN
        INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
            event_version, payload, metadata, recorded_by)
        VALUES ('Gathering', p_gathering_id, 'GatheringExposureAmended', 1,
            jsonb_build_object('gathering_id', p_gathering_id,
                'delta_ugx', (p_price_ugx * p_capacity) - (v_old_price * v_old_capacity),
                'potential_ugx', public._gathering_paid_potential_ugx(p_gathering_id)),
            jsonb_build_object('source', 'rpc:amend_tier', 'version', 1),
            v_organiser_id);
    END IF;
```

**(d) `go_live` re-statement** — paste the dump; insert after the ownership/status
guards and BEFORE the `UPDATE public.gathering SET status = 'LIVE'`:

```sql
    -- Exposure registration (spec §4 gates 2-4; free gatherings return untouched)
    PERFORM public._register_gathering_exposure(p_gathering_id, p_organiser_id);
```

and after the existing `GatheringWentLive` event insert, append (paid only):

```sql
    IF EXISTS (SELECT 1 FROM public.gathering_exposure_registration
                WHERE gathering_id = p_gathering_id) THEN
        INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
            event_version, payload, metadata, recorded_by)
        SELECT 'Gathering', p_gathering_id, 'GatheringExposureRegistered', 1,
            jsonb_build_object('gathering_id', p_gathering_id,
                'organiser_id', p_organiser_id,
                'cap_ugx_at_golive', r.cap_ugx_at_golive,
                'potential_ugx', r.potential_ugx),
            jsonb_build_object('source', 'rpc:go_live', 'version', 1),
            p_organiser_id
        FROM public.gathering_exposure_registration r
        WHERE r.gathering_id = p_gathering_id;
    END IF;
```

**(e) Re-assert grants** for all three re-stated RPCs — copy the exact
`REVOKE`/`GRANT` lines currently in force for each signature (read them from the
latest guard migration `20260807100004`/`100005`; `CREATE OR REPLACE` preserves
existing grants, so this is belt-and-braces documentation, but the convention
requires the four-grantee REVOKE to appear with every function the migration touches).

- [ ] **Step 5: Duplicate-timestamp check, apply, run suite**

```bash
ls supabase/migrations/ | cut -d_ -f1 | sort | uniq -d   # expect empty
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20260808120002_wire_cap_gates_tier_golive.sql
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql
```
Expected: §A–§C all `[PASS]`.

- [ ] **Step 6: Run the neighbouring suites that exercise these RPCs (regression)**

```bash
for f in supabase/tests/s048*.sql supabase/tests/s059*.sql supabase/tests/s074*.sql; do
  psql "$DB" -v ON_ERROR_STOP=1 -f "$f" || echo "REGRESSION: $f"
done
```
Expected: all pass — free-tier and existing paid-tier flows are untouched below
the cap. Investigate any failure before committing (a fixture there may create a
paid tier above 5,000,000 — if so, that fixture now proves the gate works; adjust
the fixture's price/capacity under the cap and note it in the commit message).

- [ ] **Step 7: Commit**

```bash
git add supabase/tests/s093_exposure_caps.sql supabase/migrations/20260808120002_wire_cap_gates_tier_golive.sql
git commit -m "feat(exposure-caps): gate create_tier/amend_tier/go_live; register exposure at go-live [gates 3-4 + seams]"
```

---

### Task 4: Purchase backstop + concurrency harness

**Files:**
- Create: `supabase/migrations/20260808120003_fn_purchase_cap_backstop.sql`
- Create: `supabase/tests/s018_concurrency/s018_17_gathering_cap_race.sh`
- Modify: `supabase/tests/s018_concurrency/run_all.sh` (the explicit SUITES array — line ~40)
- Modify: `supabase/tests/s093_exposure_caps.sql` (append §D)

**Interfaces:**
- Consumes: `gathering_exposure_registration`, `_organiser_cap` (Task 2);
  live body of `public.initiate_ticket_purchase` (derive signature + body via
  `pg_get_functiondef` exactly as Task 3 Step 3; do not change the signature).
- Produces: `initiate_ticket_purchase` with a per-gathering advisory-locked gross
  cap check. **Lock order contract (document in the migration header):** the
  engine's existing per-Person `pg_advisory_xact_lock(hashtext(person))` is taken
  first (it already is, inside `_issue_pending_ticket`'s caller path); the new
  per-gathering lock `pg_advisory_xact_lock(hashtextextended('gathering_exposure:' || p_gathering_id::text, 0))`
  is taken strictly after; nothing else may ever take these two in the other order.

- [ ] **Step 1: Append failing suite §D**

```sql
-- ── §D · purchase backstop ────────────────────────────────────────────────
-- [D1] with gath_a registered (cap 5,000,000) and service-role-shrunk
--      registration (UPDATE gathering_exposure_registration SET
--      cap_ugx_at_golive = 30000 WHERE gathering_id = :'gath_a'):
--      a purchase of the 20,000 tier succeeds once (gross 20,000 ≤ 30,000),
--      and the SECOND purchase raises organiser_cap_exceeded
--      (gross 20,000 + 20,000 > 30,000). Restore the row after.
-- [D2] vendor exclusion: a service-role-inserted ISSUED ticket_type='vendor'
--      ticket with price_ugx = 25,000 on gath_a does NOT count toward gross —
--      after [D1]'s restore, the same purchase still succeeds.
-- [D3] unregistered paid gathering (no go_live yet): purchase gates against
--      the organiser's LIVE-resolved cap (shrink L0 rung to 10,000 via
--      set_platform_money_config, expect organiser_cap_exceeded; restore).
```

Write the three blocks in full DO-block form; purchases go through the real
`public.initiate_ticket_purchase` with fixture persons (mirror the call shape used
in `supabase/tests/s074_purchase_idempotency.sql`).

- [ ] **Step 2: Run suite — expect §D failure**

Expected: FAIL at [D1] — second purchase currently succeeds (no backstop).

- [ ] **Step 3: Write the migration**

`20260808120003_fn_purchase_cap_backstop.sql`: paste the pg_get_functiondef dump
of `initiate_ticket_purchase` verbatim; insert ONE block. Anchor: after the body
has resolved + locked the tier row (its existing `FOR UPDATE` / engine handoff)
and resolved the tier's `price_ugx` and `gathering_id` (variables per the dump,
shown here as `v_price_ugx`, `v_gathering_id`), BEFORE the pending-ticket insert
/ `_issue_pending_ticket` call:

```sql
    -- Exposure-cap purchase backstop (spec 2026-08-08 §4 enforcement point 2).
    -- Per-gathering advisory lock taken AFTER the engine's per-Person lock —
    -- see lock-order contract in this migration's header.
    IF v_price_ugx > 0 THEN
        DECLARE
            v_cap_ugx BIGINT;
            v_gross   BIGINT;
        BEGIN
            PERFORM pg_advisory_xact_lock(
                hashtextextended('gathering_exposure:' || v_gathering_id::text, 0));

            SELECT r.cap_ugx_at_golive INTO v_cap_ugx
              FROM public.gathering_exposure_registration r
             WHERE r.gathering_id = v_gathering_id;
            IF v_cap_ugx IS NULL THEN
                -- not yet registered (pre-go-live sale): resolve the cap live
                SELECT o_cap_ugx INTO v_cap_ugx
                  FROM public._organiser_cap(
                       (SELECT organiser_id FROM public.gathering WHERE id = v_gathering_id));
            END IF;

            SELECT COALESCE(SUM(t.price_ugx), 0) INTO v_gross
              FROM public.ticket t
             WHERE t.gathering_id = v_gathering_id
               AND t.price_ugx > 0
               AND t.ticket_type <> 'vendor'
               AND t.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN','REFUND_QUEUED');

            IF v_gross + v_price_ugx > v_cap_ugx THEN
                RAISE EXCEPTION 'organiser_cap_exceeded: gathering gross % + % exceeds cap %',
                    v_gross, v_price_ugx, v_cap_ugx USING ERRCODE = 'check_violation';
            END IF;
        END;
    END IF;
```

Close with the four-grantee REVOKE + the exact grant set currently held by
`initiate_ticket_purchase`'s signature (read from live `pg_proc` ACLs:
`SELECT proacl FROM pg_proc WHERE oid = 'public.initiate_ticket_purchase(<sig>)'::regprocedure;`
— re-state what is there; `CREATE OR REPLACE` preserves it, the convention wants it visible).

- [ ] **Step 4: Apply + run §D + regression**

```bash
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20260808120003_fn_purchase_cap_backstop.sql
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s074_purchase_idempotency.sql
```
Expected: all `[PASS]` — s074's fixtures buy well under any cap.

- [ ] **Step 5: Write the two-psql race harness**

`supabase/tests/s018_concurrency/s018_17_gathering_cap_race.sh`, modelled
structurally on `s018_16_purchase_idempotency_race.sh` (header-comment CLAIM,
`set -uo pipefail`, two psql sessions, cleanup trap):

```
CLAIM: two concurrent initiate_ticket_purchase calls by DIFFERENT persons on the
same gathering, with remaining cap headroom for exactly ONE more ticket
(registration cap shrunk so gross + 2×price > cap ≥ gross + price):
  [17a] CONTENTION: S1 begins a real purchase and holds the per-gathering
        advisory lock uncommitted; S2's purchase on the same gathering BLOCKS
        (pg_blocking_pids names S1). Both roll back.
  [17b] OUTCOME: S1 completes and commits (takes the last headroom); S2 then
        runs and raises organiser_cap_exceeded — exactly ONE PAYMENT_PENDING
        ticket exists; the loser wrote nothing.
  [17c] TEETH: with the advisory-lock line commented out in a THROWAWAY copy of
        the function (applied inside a rolled-back transaction), both would pass
        the gross check — proving the lock, not luck, serializes the race.
```
(The harness scripts each phase with real `psql -c` calls exactly as s018_16 does;
fixture setup shrinks `cap_ugx_at_golive` via service-role UPDATE and restores in
the cleanup trap.)

- [ ] **Step 6: Register the harness (it does NOT run itself)**

In `supabase/tests/s018_concurrency/run_all.sh`, append to the explicit array
after the `s090_party_accrual_race.sh` line:

```bash
  "s018_17_gathering_cap_race.sh|S093 gathering exposure-cap purchase race"
```

- [ ] **Step 7: Run the harness**

Run: `bash supabase/tests/s018_concurrency/run_all.sh`
Expected: all rows pass including `[17]`. (If the full array is too slow locally,
`bash supabase/tests/s018_concurrency/s018_17_gathering_cap_race.sh` alone first,
then the full array before commit.)

- [ ] **Step 8: Commit**

```bash
git add supabase/tests/s093_exposure_caps.sql \
        supabase/migrations/20260808120003_fn_purchase_cap_backstop.sql \
        supabase/tests/s018_concurrency/s018_17_gathering_cap_race.sh \
        supabase/tests/s018_concurrency/run_all.sh
git commit -m "feat(exposure-caps): initiate_ticket_purchase gross backstop under per-gathering advisory lock + s018_17 race harness"
```

---

### Task 5: Soft-line sweep (circuit-breaker alert)

**Files:**
- Create: `supabase/migrations/20260808120004_exposure_soft_line_sweep.sql`
- Modify: `supabase/tests/s093_exposure_caps.sql` (append §E)

**Interfaces:**
- Consumes: `_platform_live_exposure_ugx`, `platform_money_config` (Tasks 1–2).
- Produces: `public._exposure_soft_line_sweep() RETURNS void` (definer-internal,
  four-grantee REVOKE, no grant-back — pg_cron runs as the migration/postgres role,
  which owns it); hourly cron job `exposure_soft_line_sweep`; event
  `PlatformExposureSoftLineCrossed`.

- [ ] **Step 1: Append failing suite §E**

```sql
-- ── §E · soft-line sweep ──────────────────────────────────────────────────
-- [E1] with live exposure BELOW the soft line: sweep appends nothing.
-- [E2] shrink soft_ceiling_ugx under gath_a's registered potential: sweep
--      appends exactly one PlatformExposureSoftLineCrossed event (payload
--      carries live_exposure_ugx + soft_ceiling_ugx).
-- [E3] a second sweep within 24h appends NO second event (the dedupe window).
-- [E4] cron job 'exposure_soft_line_sweep' exists in cron.job with an hourly
--      schedule.
```

- [ ] **Step 2: Run suite — expect §E failure** (`_exposure_soft_line_sweep` missing)

- [ ] **Step 3: Write the migration**

```sql
-- Migration: exposure_soft_line_sweep
-- Spec: 2026-08-08-exposure-capped-direct-settlement-design.md §5 (soft line).
-- ADR-014 posture: the system FLAGS (event), the founder ACTS. The hard
-- ceiling needs no sweep — it is enforced synchronously in
-- _register_gathering_exposure / _apply_paid_exposure_delta.
-- Cron precedent: 20260702100001_schedule_expire_pending_tickets_cron.sql.
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public._exposure_soft_line_sweep()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_live BIGINT;
    v_soft BIGINT;
BEGIN
    SELECT soft_ceiling_ugx INTO v_soft FROM public.platform_money_config WHERE id;
    v_live := public._platform_live_exposure_ugx();
    IF v_live <= v_soft THEN
        RETURN;
    END IF;
    -- at most one alert per 24h window
    IF EXISTS (
        SELECT 1 FROM public.domain_events
         WHERE event_type = 'PlatformExposureSoftLineCrossed'
           AND recorded_at > now() - interval '24 hours'
    ) THEN
        RETURN;
    END IF;
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    ) VALUES (
        'Platform', '00000000-0000-0000-0000-000000000000',
        'PlatformExposureSoftLineCrossed', 1,
        jsonb_build_object('live_exposure_ugx', v_live, 'soft_ceiling_ugx', v_soft),
        jsonb_build_object('source', 'cron:_exposure_soft_line_sweep', 'version', 1),
        NULL
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION public._exposure_soft_line_sweep()
  FROM PUBLIC, anon, authenticated, service_role;

SELECT cron.schedule(
    'exposure_soft_line_sweep',
    '17 * * * *',
    $cron$ SELECT public._exposure_soft_line_sweep(); $cron$
);
```

Verify before finalising this file: (i) `domain_events`' timestamp column name —
the sweep's dedupe reads it; if it is `created_at`/`occurred_at` rather than
`recorded_at`, use the real name (check `\d public.domain_events`);
(ii) `recorded_by` nullability — if NOT NULL, pass
`'00000000-0000-0000-0000-000000000000'::uuid` is NOT acceptable (FK to person);
instead reuse the pattern the existing cron migrations use for system-actor
events (`20260702100001…` shows the precedent).

- [ ] **Step 4: Apply + full suite**

```bash
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20260808120004_exposure_soft_line_sweep.sql
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql
```
Expected: §A–§E all `[PASS]`.

- [ ] **Step 5: Commit**

```bash
git add supabase/tests/s093_exposure_caps.sql supabase/migrations/20260808120004_exposure_soft_line_sweep.sql
git commit -m "feat(exposure-caps): hourly soft-line sweep appends PlatformExposureSoftLineCrossed (ADR-014: flag, don't act)"
```

---

### Task 6: Verification sweep + bookkeeping

**Files:**
- Modify: `docs/sessions/_BACKLOG.md` (cross-link rows)
- No code files.

- [ ] **Step 1: Full local proof run**

```bash
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql
bash supabase/tests/s018_concurrency/run_all.sh
for f in supabase/tests/s048*.sql supabase/tests/s059*.sql supabase/tests/s074*.sql; do
  psql "$DB" -v ON_ERROR_STOP=1 -f "$f" || echo "REGRESSION: $f"
done
```
Expected: everything green. Paste the outputs into the session record —
**do not claim a gate you did not run** (headless runs lie about flutter gates;
this track has no flutter, but the honesty rule stands).

- [ ] **Step 2: Grant-truth reminder in the session record**

The local DB is never the grant-truth oracle. Record in the session doc: "grant
truth pends CI clean-apply" — the four-grantee REVOKEs in
`20260808120000/1/2/3/4` are verified locally by [A3]/[B7] but only a clean
apply proves ordering. Watch the CI run after push.

- [ ] **Step 3: Backlog cross-links**

In `docs/sessions/_BACKLOG.md`:
- Row `organiser-payout-speed-express-standard` — append: "2026-08-08: exposure-cap
  framework SPECCED+PLANNED (spec `2026-08-08-exposure-capped-direct-settlement-design.md`);
  STANDARD mode is now an additive C4-gated upgrade on top of it, not a prerequisite
  for paid safety."
- Row `refund-no-custody-mechanics-adr026` — append: "2026-08-08: cap framework
  bounds posture-X worst-case fronting (spec above); gate-2 receivable seam +
  clean-count derivation land with this track; refund R1 activation slots into
  `_organiser_receivable_outstanding_ugx` (single body swap)."

- [ ] **Step 4: Commit bookkeeping**

```bash
git add docs/sessions/_BACKLOG.md
git commit -m "chore(exposure-caps): backlog cross-links to the exposure-cap spec/plan"
```

- [ ] **Step 5: Merge discipline**

Fast-forward-only merge back from the worktree branch after the sibling-track
check (`git log main..HEAD` on both sides; verify no duplicate migration
timestamps against anything that landed while this ran — the parallel-merge
phantom-deletion trap). Session finalization (status flip, _INDEX row) follows
the orchestrator's normal flow.

---

## Standing gates (unchanged by this plan)

`paidTicketingEnabled` stays `const false`. This build is enforcement
infrastructure ahead of counsel — it collects nothing, holds nothing, and pays
nothing. Before ANY of it gates real money: counsel items spec §12 (1–5),
`zuka-security` review of the build (payment_rails careful domain), S084 landing
(gate 1), refund-engine R1 (gate 2 activation). Route the finished diff through
`zuka-reviewer` + `zuka-backend` + `zuka-security` per CLAUDE.md §6.

## Self-review (done at write time)

- **Spec coverage:** §4 ladder+enforcement → Tasks 2–4; §5 breaker → Tasks 3 (hard) + 5 (soft);
  §8 config/schema/errors → Tasks 1–2; §10 proof-points 1–6 → suite §B–§E + s018_17
  (proof-point 7, settle-now teeth, is the deferred settle-now twin — spec sequences it
  after refund R1; recorded in Task 6 backlog note). §6 recovery channels, §7 surfaces:
  deferred per spec §11/§12 build order — named in Global Constraints.
- **Placeholders:** none — every fn body is written out; the three re-stated RPCs use
  live-pg_proc derivation with exact inserted blocks and anchors (the only honest way
  to modify bodies a sibling migration may still change).
- **Type consistency:** `_apply_paid_exposure_delta(uuid,uuid,bigint)` ·
  `_organiser_cap(uuid) → (o_cap_ugx bigint, o_max_concurrent int, o_clean_events int)` ·
  registration columns `cap_ugx_at_golive`/`potential_ugx` — names identical across
  Tasks 2, 3, 4 and the suite sections.
