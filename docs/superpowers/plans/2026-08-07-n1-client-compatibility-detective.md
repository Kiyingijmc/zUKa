# N-1 Client Compatibility (detective slice) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let an out-of-date ZUKA client be told to update, in plain language, instead of retrying forever against a generic "Something went wrong" — and refuse it outright on money, entry, and organiser-write paths.

**Architecture:** The Flutter client announces a monotonic integer contract version in one HTTP header set at `Supabase.initialize`. A one-row `client_contract_policy` table holds the server's floor. A shared PL/pgSQL helper `_assert_client_contract()` raises `ZK426` when the caller is below the floor; it is added to guarded function **bodies** via `CREATE OR REPLACE` with **unchanged signatures**, so no grant is disturbed. The client maps `ZK426` to upgrade copy. Discovery and read paths are deliberately left unguarded.

**Tech Stack:** Supabase Postgres (PL/pgSQL, RLS), psql-direct `.sql` test suites, Flutter 3 / Dart, `supabase_flutter ^2.8.0`, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md`
**Register row:** `CONCEPT_Operational_Readiness_Register.md` §2.1

## Global Constraints

- **Forward-only migrations.** No rollback migrations; correct forward.
- **Migration filenames** are `YYYYMMDDHHMMSS_<name>.sql`. The last existing migration is `20260801100002`. This plan uses `20260807100000`–`20260807100003`.
- **The four-grantee REVOKE is mandatory** on every function created or replaced: `REVOKE ... FROM PUBLIC, anon, authenticated, service_role;` then `GRANT` back only what the function's own test asserts. Neither single form is sufficient.
- **`CREATE OR REPLACE` with an unchanged signature preserves grants.** Never `DROP FUNCTION` in this plan — a DROP+recreate destroys exact-signature grants and test teeth.
- **Money is `BIGINT` minor units UGX.** Not touched by this plan, but do not alter any money type.
- **`ZK426` is the new SQLSTATE.** Already in use and reserved: `ZK401 ZK402 ZK403 ZK404 ZK409 ZK410 ZK413 ZK422 ZK423 ZK429`. Do not reuse any of those.
- **Contract floor for this slice is `1`.** `kZukaContractVersion = 1`, `client_contract_policy.min_contract = 1`. Absent header ⇒ contract `0` ⇒ refused on guarded paths.
- **Test DB is psql-direct:** `PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres`. The `supabase` CLI shim is broken on this host.
- **Do NOT run `supabase db reset`** — it trips a WSL2 health-check race. Apply migrations with `psql -f`.
- **The Flutter gate must run in the interactive session.** Headless review cannot execute `flutter analyze` / `flutter test` and has previously reported PASS while red.
- **Never add a pubspec dependency.** ADR-034 constitutionally bounds it. This plan adds none.

---

## File Structure

**Create:**
- `supabase/migrations/20260807100000_client_contract_policy.sql` — the floor table, RLS, seed
- `supabase/migrations/20260807100001_fn_assert_client_contract.sql` — the guard helper
- `supabase/migrations/20260807100002_guard_money_entry_rpcs.sql` — guard on money + entry functions
- `supabase/migrations/20260807100003_guard_organiser_write_rpcs.sql` — guard on organiser writes (+ four-grantee lock repair)
- `supabase/tests/s091_client_contract.sql` — the whole backend suite
- `lib/core/rpc/zuka_contract.dart` — contract version + guarded set
- `test/client_contract_test.dart` — the Dart suite

**Modify:**
- `lib/app/bootstrap.dart:37-44` — add the header to `Supabase.initialize`
- `lib/core/rpc/zuka_rpc_client.dart` — `ZK426` branch in `mapPostgrestError`
- `docs/concepts/CONCEPT_Operational_Readiness_Register.md` §2.1 — discharge the detective half

---

### Task 0: BUILD GATE — confirm `request.headers` is readable

**This task can invalidate the whole design. Do it first and stop if it fails.**

The existing migrations read `request.jwt.claim.sub` — the older **singular** GUC style. Whether PostgREST exposes `request.headers` here is **not assumed**.

**Files:** none (verification only)

**Interfaces:**
- Consumes: nothing
- Produces: a go/no-go decision for Tasks 1–7

- [ ] **Step 1: Confirm the GUC exists at all**

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c \
  "SELECT current_setting('request.headers', true) AS hdrs;"
```

Expected: a JSON string, or NULL. **NULL here is not yet a failure** — a direct psql session sends no PostgREST headers.

- [ ] **Step 2: Confirm PostgREST populates it on a real request**

```bash
# Replace <ANON_KEY> with the value of SUPABASE_ANON_KEY from the local env.
curl -s -X POST 'http://127.0.0.1:54321/rest/v1/rpc/_contract_probe' \
  -H "apikey: <ANON_KEY>" -H "Authorization: Bearer <ANON_KEY>" \
  -H 'Content-Type: application/json' \
  -H 'x-zuka-contract: 7' \
  -d '{}'
```

First create the throwaway probe:

```sql
CREATE OR REPLACE FUNCTION public._contract_probe()
RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(
    nullif(current_setting('request.headers', true)::json ->> 'x-zuka-contract', ''),
    'ABSENT'
  );
$$;
REVOKE EXECUTE ON FUNCTION public._contract_probe() FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public._contract_probe() TO anon;
```

Expected: the response body is `"7"`.

- [ ] **Step 3: Decide**

- Returns `"7"` → **proceed to Task 1.**
- Returns `"ABSENT"` or errors → **STOP. Do not continue.** Report to the founder that the design must fall back to spec §3.3 Option B (boot-time `client_contract_status()` + client-side gating only), which is materially weaker: it cannot catch a client going stale mid-session and is advisory rather than enforced. That is a founder decision, not an implementer's.

- [ ] **Step 4: Drop the probe**

```sql
DROP FUNCTION IF EXISTS public._contract_probe();
```

- [ ] **Step 5: Commit nothing**

This task produces no artifact. Record the result in the session notes.

---

### Task 1: The contract floor table

**Files:**
- Create: `supabase/migrations/20260807100000_client_contract_policy.sql`
- Test: `supabase/tests/s091_client_contract.sql`

**Interfaces:**
- Consumes: nothing
- Produces: table `public.client_contract_policy(id smallint, min_contract integer, notice text, updated_at timestamptz)`, guaranteed single-row, seeded `min_contract = 1`

- [ ] **Step 1: Write the failing test**

Create `supabase/tests/s091_client_contract.sql`:

```sql
-- S091 (n1-client-compatibility) — verification suite
-- Single transaction; a RAISE aborts the run non-zero and nothing persists.
\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE v_min INT;
BEGIN
    -- [1] the policy row exists and is seeded to 1
    SELECT min_contract INTO v_min FROM public.client_contract_policy WHERE id = 1;
    IF v_min IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION '[FAIL][1] min_contract expected 1, got %', v_min;
    END IF;
    RAISE NOTICE '[PASS][1] policy seeded min_contract=1';

    -- [2] a second row is impossible
    BEGIN
        INSERT INTO public.client_contract_policy (id, min_contract, notice)
        VALUES (2, 5, 'nope');
        RAISE EXCEPTION '[FAIL][2] a second policy row was accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][2] second row rejected by CHECK';
    END;
END $$;

ROLLBACK;
```

- [ ] **Step 2: Run it to make sure it fails**

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s091_client_contract.sql
```

Expected: FAIL — `relation "public.client_contract_policy" does not exist`.

- [ ] **Step 3: Write the migration**

Create `supabase/migrations/20260807100000_client_contract_policy.sql`:

```sql
-- Migration: client_contract_policy
-- Spec: docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md §3.4
-- ORR §2.1. The server-side floor for the minimum client contract version.
--
-- Single-row by CHECK: the floor is global, not per-platform, at this slice.
-- Raising the floor is a DATA change, not a schema change — so it does not
-- fight the forward-only rule and can be done without a deploy in an
-- emergency. That reversibility is the mitigation for "floor raised
-- carelessly => mass lockout" (spec §6).

CREATE TABLE IF NOT EXISTS public.client_contract_policy (
    id            SMALLINT     PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    min_contract  INTEGER      NOT NULL CHECK (min_contract >= 0),
    notice        TEXT         NOT NULL,
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT now()
);

INSERT INTO public.client_contract_policy (id, min_contract, notice)
VALUES (1, 1, 'Update ZUKA to continue — this version is out of date.')
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.client_contract_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.client_contract_policy FORCE ROW LEVEL SECURITY;

-- The floor is not a secret: a client must be able to learn it to explain
-- itself to the user. Read-open to client roles, write closed.
DROP POLICY IF EXISTS client_contract_policy_select_all ON public.client_contract_policy;
CREATE POLICY client_contract_policy_select_all
    ON public.client_contract_policy FOR SELECT
    TO anon, authenticated
    USING (true);

-- RLS is not privilege removal — strip table privileges explicitly, then
-- grant back only the column-scoped SELECT the client needs.
REVOKE ALL ON TABLE public.client_contract_policy
    FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT (id, min_contract, notice) ON TABLE public.client_contract_policy
    TO anon, authenticated;
```

- [ ] **Step 4: Apply and re-run the test**

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/migrations/20260807100000_client_contract_policy.sql
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s091_client_contract.sql
```

Expected: `[PASS][1]` and `[PASS][2]`, exit 0.

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20260807100000_client_contract_policy.sql supabase/tests/s091_client_contract.sql
git commit -m "feat(contract): client_contract_policy floor table (ORR §2.1)"
```

---

### Task 2: The guard helper and `ZK426`

**Files:**
- Create: `supabase/migrations/20260807100001_fn_assert_client_contract.sql`
- Modify: `supabase/tests/s091_client_contract.sql`

**Interfaces:**
- Consumes: `public.client_contract_policy` (Task 1)
- Produces:
  - `public._caller_client_contract() RETURNS integer` — absent/blank header ⇒ `0`
  - `public._assert_client_contract() RETURNS void` — raises `ZK426` when below floor

- [ ] **Step 1: Write the failing test**

Append inside `s091_client_contract.sql`, before `ROLLBACK;`:

```sql
DO $$
DECLARE v_got INT;
BEGIN
    -- [3] absent header reads as contract 0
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

    -- [7] a malformed header degrades to 0, it does not error
    PERFORM set_config('request.headers', '{"x-zuka-contract":"banana"}', true);
    v_got := public._caller_client_contract();
    IF v_got <> 0 THEN
        RAISE EXCEPTION '[FAIL][7] malformed header expected 0, got %', v_got;
    END IF;
    RAISE NOTICE '[PASS][7] malformed header => 0';

    PERFORM set_config('request.headers', '', true);
END $$;
```

- [ ] **Step 2: Run it to make sure it fails**

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s091_client_contract.sql
```

Expected: FAIL — `function public._caller_client_contract() does not exist`.

- [ ] **Step 3: Write the migration**

Create `supabase/migrations/20260807100001_fn_assert_client_contract.sql`:

```sql
-- Migration: fn_assert_client_contract
-- Spec §3.5. The N-1 guard. ZK426 reads as HTTP 426 Upgrade Required.
--
-- WHY A HEADER AND NOT AN RPC PARAMETER: adding p_client_version to each
-- guarded RPC would change every signature, forcing DROP+recreate, which
-- destroys exact-signature grants and test teeth — precisely the class of
-- breakage this guard exists to prevent. The control must not be the hazard.
--
-- THIS IS A COMPATIBILITY CONTROL, NOT AN AUTHENTICATION ONE. The header is
-- client-supplied and spoofable. Spoofing a NEWER contract only re-exposes the
-- caller to the incompatibility it was being protected from; it grants nothing.
-- Authorisation remains RLS's job.

CREATE OR REPLACE FUNCTION public._caller_client_contract()
RETURNS INTEGER
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_raw TEXT;
BEGIN
    -- Absent, blank, or unparseable all mean "older than anything we know",
    -- which is 0. Every build produced before this slice sends no header and
    -- is correctly treated as ancient.
    BEGIN
        v_raw := nullif(
            current_setting('request.headers', true)::json ->> 'x-zuka-contract',
            ''
        );
    EXCEPTION WHEN others THEN
        RETURN 0;
    END;

    IF v_raw IS NULL OR v_raw !~ '^[0-9]+$' THEN
        RETURN 0;
    END IF;

    RETURN v_raw::INTEGER;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public._caller_client_contract()
    FROM PUBLIC, anon, authenticated, service_role;
-- Internal helper only: called from inside guarded SECURITY DEFINER bodies,
-- which run as owner. No client role needs EXECUTE.

CREATE OR REPLACE FUNCTION public._assert_client_contract()
RETURNS VOID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_caller INTEGER;
    v_min    INTEGER;
    v_notice TEXT;
BEGIN
    SELECT min_contract, notice INTO v_min, v_notice
    FROM public.client_contract_policy WHERE id = 1;

    -- Fail OPEN if the policy row is somehow missing: a broken floor must not
    -- take down every guarded path. The row is seeded by migration and
    -- protected by a single-row CHECK, so this is a belt-and-braces branch.
    IF v_min IS NULL THEN
        RETURN;
    END IF;

    v_caller := public._caller_client_contract();

    IF v_caller < v_min THEN
        RAISE EXCEPTION '%', v_notice USING ERRCODE = 'ZK426';
    END IF;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public._assert_client_contract()
    FROM PUBLIC, anon, authenticated, service_role;
```

- [ ] **Step 4: Apply and re-run**

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/migrations/20260807100001_fn_assert_client_contract.sql
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s091_client_contract.sql
```

Expected: `[PASS][1]` through `[PASS][7]`, exit 0.

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20260807100001_fn_assert_client_contract.sql supabase/tests/s091_client_contract.sql
git commit -m "feat(contract): _assert_client_contract guard + ZK426"
```

---

### Task 3: Guard the money and entry paths

**Files:**
- Create: `supabase/migrations/20260807100002_guard_money_entry_rpcs.sql`
- Modify: `supabase/tests/s091_client_contract.sql`

**Interfaces:**
- Consumes: `public._assert_client_contract()` (Task 2)
- Produces: guarded `initiate_ticket_purchase`, `confirm_ticket_payment`, `claim_free_ticket`, `check_in_ticket`, `create_scanner_session`

**CRITICAL METHOD.** For each function: read its **current** definition out of the database, insert exactly one line — `PERFORM public._assert_client_contract();` — as the first statement of the outermost `BEGIN`, and re-emit it as `CREATE OR REPLACE` with the **byte-identical signature**. Do not retype the body from memory. Do not `DROP`.

Current signatures, **re-verified against live `pg_proc` 2026-08-08** (NOT from
migration files — see the correction note below):

```
initiate_ticket_purchase(uuid, uuid, uuid)     -- p_idempotency_key
confirm_ticket_payment(text, text, text, bigint, text)
claim_free_ticket(uuid, uuid)
check_in_ticket(uuid, text)
create_scanner_session(uuid, text, text[])
```

> **CORRECTION (2026-08-08).** The first version of this plan read signatures
> out of migration FILES and got two wrong:
> `initiate_ticket_purchase` was listed as `(uuid, uuid)` but is actually
> `(uuid, uuid, uuid)` — a later migration added `p_idempotency_key`; and
> `amend_tier` (Task 4) was listed as 4 args but has 5.
>
> Using the wrong arity in `CREATE OR REPLACE` does not error — **it creates an
> OVERLOAD.** The original function stays live and granted, the guard lands on a
> new function nothing calls, and the migration reports success. A green build
> with zero protection.
>
> This is exactly why Step 1 of this task dumps `pg_get_functiondef` from the
> live database. **Trust the dump, never this list** — the list is a
> cross-check, and it has already been wrong once.

- [ ] **Step 1: Extract each current definition**

```bash
for fn in initiate_ticket_purchase confirm_ticket_payment claim_free_ticket check_in_ticket create_scanner_session; do
  echo "-- ===== $fn ====="
  PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -At -c \
    "SELECT pg_get_functiondef(p.oid) FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname='public' AND p.proname='$fn';"
done > /tmp/claude-1000/-home-kiyingijmc-zuka/4c9e0a3c-b179-48a7-a494-d0b93ea23749/scratchpad/current_money_fns.sql
```

- [ ] **Step 2: Write the failing test**

Append inside `s091_client_contract.sql`, before `ROLLBACK;`:

```sql
DO $$
BEGIN
    -- [8] a below-floor client is refused on a money path with ZK426,
    -- NOT with 42501 and NOT with success. This is the whole point of the
    -- slice: moving that one outcome.
    PERFORM set_config('request.headers', '{"x-zuka-contract":"0"}', true);
    BEGIN
        PERFORM public.initiate_ticket_purchase(
            '00000000-0000-0000-0000-000000000000'::uuid,
            '00000000-0000-0000-0000-000000000000'::uuid
        );
        RAISE EXCEPTION '[FAIL][8] below-floor client reached initiate_ticket_purchase';
    EXCEPTION
        WHEN SQLSTATE 'ZK426' THEN
            RAISE NOTICE '[PASS][8] money path refuses below-floor with ZK426';
        WHEN SQLSTATE '42501' THEN
            RAISE EXCEPTION '[FAIL][8] got 42501 — the guard did not fire first';
    END;

    -- [9] the entry path is guarded too
    BEGIN
        PERFORM public.check_in_ticket(
            '00000000-0000-0000-0000-000000000000'::uuid, '000000'
        );
        RAISE EXCEPTION '[FAIL][9] below-floor client reached check_in_ticket';
    EXCEPTION WHEN SQLSTATE 'ZK426' THEN
        RAISE NOTICE '[PASS][9] entry path refuses below-floor with ZK426';
    END;

    PERFORM set_config('request.headers', '', true);
END $$;
```

- [ ] **Step 3: Run it to make sure it fails**

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s091_client_contract.sql
```

Expected: FAIL at `[8]` — the call proceeds past the (absent) guard.

- [ ] **Step 4: Write the migration**

Create `supabase/migrations/20260807100002_guard_money_entry_rpcs.sql`. Header, then the five bodies taken from Step 1's dump with the guard line inserted:

```sql
-- Migration: guard_money_entry_rpcs
-- Spec §3.6 — the FAILS CLOSED half of the per-path posture (founder decision).
-- Money, entry, and scanner-session paths refuse a below-floor client, because
-- proceeding against a contract the client does not understand is dangerous.
--
-- Each function below is CREATE OR REPLACE with a BYTE-IDENTICAL SIGNATURE.
-- No DROP. Grants and exact-signature test teeth are therefore untouched, and
-- s018_concurrency/run_all.sh needs no new entry.
--
-- The only change to each body is one line, first inside the outermost BEGIN:
--     PERFORM public._assert_client_contract();

-- <paste each pg_get_functiondef output here, guard line inserted>
```

For each of the five, the edit looks exactly like this (shown for `claim_free_ticket`):

```sql
CREATE OR REPLACE FUNCTION public.claim_free_ticket(
    p_gathering_id  UUID,
    p_tier_id       UUID
)
RETURNS TABLE (
    ticket_id   UUID,
    ticket_ref  TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    -- ... existing DECLARE block verbatim from the dump ...
BEGIN
    PERFORM public._assert_client_contract();   -- <<< N-1 guard, ORR §2.1
    -- ... existing body verbatim from the dump ...
END;
$function$;
```

- [ ] **Step 5: Apply and re-run**

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/migrations/20260807100002_guard_money_entry_rpcs.sql
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s091_client_contract.sql
```

Expected: `[PASS][1]`–`[PASS][9]`, exit 0.

- [ ] **Step 6: Prove no grant regressed**

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c \
"SELECT p.proname, r.rolname,
        has_function_privilege(r.rolname, p.oid, 'EXECUTE') AS can_exec
   FROM pg_proc p
   JOIN pg_namespace n ON n.oid = p.pronamespace
  CROSS JOIN (VALUES ('anon'),('authenticated'),('service_role')) AS r(rolname)
  WHERE n.nspname='public'
    AND p.proname IN ('initiate_ticket_purchase','confirm_ticket_payment',
                      'claim_free_ticket','check_in_ticket','create_scanner_session')
  ORDER BY 1,2;"
```

Expected: identical to the same query run before Step 5. Capture both outputs and diff them. **A changed row means a signature drifted — stop and fix.**

- [ ] **Step 7: Run the full existing suite for regressions**

```bash
bash supabase/tests/run_all_tests.sh
```

Expected: all suites pass. Exit 2 means the DB is down (not a regression); exit 1 is a real failure.

- [ ] **Step 8: Commit**

```bash
git add supabase/migrations/20260807100002_guard_money_entry_rpcs.sql supabase/tests/s091_client_contract.sql
git commit -m "feat(contract): guard money + entry RPCs with ZK426 (spec §3.6)"
```

---

### Task 4: Guard the organiser writes, and repair two grant forms

**Files:**
- Create: `supabase/migrations/20260807100003_guard_organiser_write_rpcs.sql`
- Modify: `supabase/tests/s091_client_contract.sql`

**Interfaces:**
- Consumes: `public._assert_client_contract()` (Task 2)
- Produces: guarded `create_gathering`, `create_tier`, `amend_tier`, `go_live`, `attach_gathering_poster`

Current signatures, **re-verified against live `pg_proc` 2026-08-08**:

```
create_gathering(uuid, uuid, text, timestamptz, timestamptz, text[], text, uuid)
create_tier(uuid, text, bigint, integer, uuid, integer)
amend_tier(uuid, text, bigint, integer, integer)   -- p_seats_per_unit (was WRONG in v1)
go_live(uuid)
attach_gathering_poster(uuid, text)
```

> `amend_tier` was listed with 4 args in the first version of this plan; it has
> **5**. See the correction note in Task 3 — a wrong arity silently creates an
> overload rather than erroring. Trust the `pg_get_functiondef` dump.

**Also in scope, deliberately:** `create_gathering` and `create_tier` currently carry the **two-grantee** REVOKE form (`FROM PUBLIC, anon`), which `MIGRATION_GRANT_CONVENTION.md` names as insufficient — `service_role`'s explicit auto-grant survives it. Both migrations post-date the `20260717113000` fix, so this is a convention regression. Since this task replaces those exact functions anyway, re-assert the four-grantee lock in the same migration. It is free inside this blast radius and leaving it would be knowingly shipping past a known defect.

- [ ] **Step 1: Extract current definitions**

```bash
for fn in create_gathering create_tier amend_tier go_live attach_gathering_poster; do
  echo "-- ===== $fn ====="
  PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -At -c \
    "SELECT pg_get_functiondef(p.oid) FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname='public' AND p.proname='$fn';"
done > /tmp/claude-1000/-home-kiyingijmc-zuka/4c9e0a3c-b179-48a7-a494-d0b93ea23749/scratchpad/current_organiser_fns.sql
```

- [ ] **Step 2: Write the failing test**

Append inside `s091_client_contract.sql`, before `ROLLBACK;`:

```sql
DO $$
BEGIN
    -- [10] organiser writes refuse a below-floor client
    PERFORM set_config('request.headers', '{"x-zuka-contract":"0"}', true);
    BEGIN
        PERFORM public.go_live('00000000-0000-0000-0000-000000000000'::uuid);
        RAISE EXCEPTION '[FAIL][10] below-floor client reached go_live';
    EXCEPTION WHEN SQLSTATE 'ZK426' THEN
        RAISE NOTICE '[PASS][10] organiser write refuses below-floor with ZK426';
    END;

    -- [11] OPEN PATHS STAY OPEN. A below-floor client must still browse:
    -- zero-login discovery is a sacred MVP proof and takes no version wall.
    PERFORM public.discovery_feed(NULL);
    RAISE NOTICE '[PASS][11] discovery_feed still serves a below-floor client';

    -- [12] my_tickets stays open deliberately — blocking someone from seeing
    -- their own ticket AT THE GATE because their app is one version behind is
    -- worse than a stale render. Read paths degrade, they do not block.
    PERFORM public.my_tickets();
    RAISE NOTICE '[PASS][12] my_tickets still serves a below-floor client';

    PERFORM set_config('request.headers', '', true);
END $$;
```

> If `discovery_feed` or `my_tickets` require different argument shapes than shown, take the exact signature from `\df public.discovery_feed` and adjust the call — the assertion is that it **does not raise ZK426**, nothing more.

- [ ] **Step 3: Run it to make sure it fails**

Expected: FAIL at `[10]` — `go_live` proceeds past the absent guard.

- [ ] **Step 4: Write the migration**

Create `supabase/migrations/20260807100003_guard_organiser_write_rpcs.sql` with the five bodies from Step 1, guard line inserted as in Task 3, then the grant repair:

```sql
-- Grant-form repair (MIGRATION_GRANT_CONVENTION.md). These two shipped with
-- the two-grantee form `FROM PUBLIC, anon`, which leaves service_role's
-- explicit create-time grant in place. Re-assert the definitive four-grantee
-- lock. Free here because this migration already replaces both functions.

REVOKE EXECUTE ON FUNCTION public.create_gathering(
    uuid, uuid, text, timestamptz, timestamptz, text[], text, uuid
) FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.create_gathering(
    uuid, uuid, text, timestamptz, timestamptz, text[], text, uuid
) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.create_tier(
    uuid, text, bigint, integer, uuid, integer
) FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.create_tier(
    uuid, text, bigint, integer, uuid, integer
) TO authenticated;
```

- [ ] **Step 5: Apply, re-run, verify grants**

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/migrations/20260807100003_guard_organiser_write_rpcs.sql
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s091_client_contract.sql
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c \
"SELECT has_function_privilege('service_role',
   'public.create_tier(uuid,text,bigint,integer,uuid,integer)', 'EXECUTE') AS svc,
        has_function_privilege('authenticated',
   'public.create_tier(uuid,text,bigint,integer,uuid,integer)', 'EXECUTE') AS auth;"
```

Expected: `[PASS][1]`–`[PASS][12]`; `svc = f`, `auth = t`.

- [ ] **Step 6: Full suite**

```bash
bash supabase/tests/run_all_tests.sh
```

Expected: all pass.

- [ ] **Step 7: Commit**

```bash
git add supabase/migrations/20260807100003_guard_organiser_write_rpcs.sql supabase/tests/s091_client_contract.sql
git commit -m "feat(contract): guard organiser writes; repair two-grantee REVOKE on create_gathering/create_tier"
```

---

### Task 5: Client contract constant and guarded set

**Files:**
- Create: `lib/core/rpc/zuka_contract.dart`
- Create: `test/client_contract_test.dart`

**Interfaces:**
- Consumes: nothing
- Produces: `const int kZukaContractVersion`, `const Set<String> kContractGuardedRpcs`, `const Set<String> kContractOpenRpcs`

- [ ] **Step 1: Write the failing test**

Create `test/client_contract_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/rpc/zuka_contract.dart';

void main() {
  group('contract version', () {
    test('is a positive monotonic integer', () {
      expect(kZukaContractVersion, greaterThanOrEqualTo(1));
    });
  });

  group('guarded set', () {
    test('contains the money and entry paths', () {
      expect(kContractGuardedRpcs, contains('initiate_ticket_purchase'));
      expect(kContractGuardedRpcs, contains('confirm_ticket_payment'));
      expect(kContractGuardedRpcs, contains('claim_free_ticket'));
      expect(kContractGuardedRpcs, contains('check_in_ticket'));
      expect(kContractGuardedRpcs, contains('go_live'));
    });

    test('never guards an open path — zero-login discovery is a sacred proof',
        () {
      for (final fn in kContractOpenRpcs) {
        expect(kContractGuardedRpcs, isNot(contains(fn)),
            reason: '$fn is an open path and must never be version-walled');
      }
    });

    test('my_tickets stays open — a stale ticket beats no ticket at the gate',
        () {
      expect(kContractOpenRpcs, contains('my_tickets'));
      expect(kContractGuardedRpcs, isNot(contains('my_tickets')));
    });
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

```bash
flutter test test/client_contract_test.dart
```

Expected: FAIL — `Target of URI doesn't exist: 'package:zuka/core/rpc/zuka_contract.dart'`.

- [ ] **Step 3: Write the implementation**

Create `lib/core/rpc/zuka_contract.dart`:

```dart
/// The RPC CONTRACT version this build targets — deliberately NOT the app's
/// marketing version (`pubspec.yaml` `version:`).
///
/// Three app releases can share one contract, and a contract can change with no
/// user-visible release, so the two are genuinely different numbers. Integer
/// comparison is also the only sane thing to do in PL/pgSQL; semver comparison
/// there is error-prone. Reading the real app version would need
/// `package_info_plus`, and ADR-034 constitutionally bounds pubspec.
///
/// Bump this ONLY together with a guarded-surface change, and raise
/// `client_contract_policy.min_contract` separately and deliberately — never in
/// the same breath. See spec §3.1.
const int kZukaContractVersion = 1;

/// RPCs that FAIL CLOSED for an out-of-date client (spec §3.6, founder
/// decision). Money, entry, and organiser writes: proceeding against a contract
/// the client does not understand is dangerous.
///
/// This mirrors `kNoCacheRpcs` in zuka_rpc_client.dart — a named set enforced
/// structurally at the single wrapper, never by convention at call sites.
const Set<String> kContractGuardedRpcs = <String>{
  // money
  'initiate_ticket_purchase',
  'confirm_ticket_payment',
  'claim_free_ticket',
  // entry
  'check_in_ticket',
  'create_scanner_session',
  // organiser writes
  'create_gathering',
  'create_tier',
  'amend_tier',
  'go_live',
  'attach_gathering_poster',
};

/// RPCs that STAY OPEN for an out-of-date client.
///
/// Zero-login discovery is a sacred MVP proof — a version wall in front of
/// browsing is a regression of a constitutional invariant, not a safety
/// measure. And `my_tickets` stays open deliberately: blocking a person from
/// seeing their own ticket AT THE GATE because their app is one version behind
/// is worse than rendering it slightly stale. Read paths degrade; they do not
/// block.
const Set<String> kContractOpenRpcs = <String>{
  'discovery_feed',
  'discovery_feed_nearby',
  'gathering_detail',
  'my_tickets',
  'list_my_gatherings',
};
```

- [ ] **Step 4: Run the test to verify it passes**

```bash
flutter test test/client_contract_test.dart
```

Expected: PASS, 4 tests.

- [ ] **Step 5: Commit**

```bash
git add lib/core/rpc/zuka_contract.dart test/client_contract_test.dart
git commit -m "feat(contract): kZukaContractVersion + guarded/open RPC sets"
```

---

### Task 6: Send the header, and map `ZK426`

**Files:**
- Modify: `lib/app/bootstrap.dart:37-44`
- Modify: `lib/core/rpc/zuka_rpc_client.dart` (`mapPostgrestError`)
- Modify: `test/client_contract_test.dart`

**Interfaces:**
- Consumes: `kZukaContractVersion` (Task 5); `ZK426` (Task 2)
- Produces: `ZukaRpcException` with upgrade copy for `ZK426`

- [ ] **Step 1: Write the failing test**

Append to `test/client_contract_test.dart`:

```dart
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';

// ... inside main(), add:

  group('ZK426 mapping', () {
    test('maps to upgrade copy, not the generic line', () {
      final e = PostgrestException(
        message: 'Update ZUKA to continue — this version is out of date.',
        code: 'ZK426',
      );
      final mapped = ZukaRpcClient.mapPostgrestError(
        'go_live', e, StackTrace.empty);

      expect(mapped.rawCode, 'ZK426');
      expect(mapped.userMessage, contains('Update'));
      expect(mapped.userMessage, isNot(contains('Something went wrong')));
      expect(mapped.isNetwork, isFalse);
    });

    test('falls back to default copy when the server sends no message', () {
      final e = PostgrestException(message: '', code: 'ZK426');
      final mapped = ZukaRpcClient.mapPostgrestError(
        'go_live', e, StackTrace.empty);

      expect(mapped.userMessage, contains('Update ZUKA to continue'));
    });
  });
```

- [ ] **Step 2: Run it to verify it fails**

```bash
flutter test test/client_contract_test.dart
```

Expected: FAIL — `ZK426` hits the `default:` branch and returns "Something went wrong — try again."

- [ ] **Step 3: Add the `ZK426` branch**

In `lib/core/rpc/zuka_rpc_client.dart`, inside `mapPostgrestError`'s `switch`, immediately **before** `case 'P0001'`:

```dart
      case 'ZK426': // Client contract below the server floor (ORR §2.1).
        // The one case where the user CAN act, so tell them plainly instead of
        // the generic line. Before this existed the same condition surfaced as
        // 42501 -> "Something went wrong — try again", and the user retried
        // forever while Sentry logged something indistinguishable from a bug.
        // The server's `notice` is operator-editable and preferred.
        return ZukaRpcException(
          userMessage: e.message.isNotEmpty
              ? e.message
              : 'Update ZUKA to continue — this version is out of date.',
          rawCode: e.code,
        );
```

- [ ] **Step 4: Send the header**

In `lib/app/bootstrap.dart`, change the `Supabase.initialize` call to:

```dart
      await Supabase.initialize(
        url: Env.supabaseUrl,
        // The value is an anon JWT (public-by-design). `anonKey` is the correct
        // slot for a JWT-format key; the newer `publishableKey` slot expects the
        // sb_publishable_* format. Deprecation is expected here.
        // ignore: deprecated_member_use
        anonKey: Env.supabaseAnonKey,
        // N-1 client compatibility (ORR §2.1, spec §3.2). One header, set once,
        // forwarded by supabase_flutter as `customHeaders`. Deliberately NOT an
        // RPC parameter: adding one to each guarded RPC would change every
        // signature, forcing DROP+recreate — precisely the breakage this guards.
        headers: {'x-zuka-contract': '$kZukaContractVersion'},
      );
```

Add the import at the top of `bootstrap.dart`:

```dart
import '../core/rpc/zuka_contract.dart';
```

- [ ] **Step 5: Run the tests to verify they pass**

```bash
flutter test test/client_contract_test.dart
```

Expected: PASS, 6 tests.

- [ ] **Step 6: Run the full Flutter gate IN THE INTERACTIVE SESSION**

```bash
flutter analyze
flutter test
```

Expected: `No issues found.` and all tests pass — including `test/live_zero_login_test.dart`, which must stay green because zero-login discovery is a sacred proof.

**Do not accept a headless PASS here.** Headless review cannot execute the Flutter gate and has previously reported PASS while it was red. Also do not judge by `flutter test | tail` — read the summary line.

- [ ] **Step 7: Commit**

```bash
git add lib/app/bootstrap.dart lib/core/rpc/zuka_rpc_client.dart test/client_contract_test.dart
git commit -m "feat(contract): send x-zuka-contract header; map ZK426 to upgrade copy"
```

---

### Task 7: End-to-end proof and register discharge

**Files:**
- Modify: `docs/concepts/CONCEPT_Operational_Readiness_Register.md` §2.1
- Modify: `supabase/tests/README.md` (suite provenance table)

**Interfaces:**
- Consumes: everything above
- Produces: the discharged register row

- [ ] **Step 1: Prove the moved outcome over real HTTP**

An old client is one that sends no header. A current one sends `1`.

```bash
# OLD client -> must be refused with ZK426
curl -s -X POST 'http://127.0.0.1:54321/rest/v1/rpc/go_live' \
  -H "apikey: <ANON_KEY>" -H "Authorization: Bearer <USER_JWT>" \
  -H 'Content-Type: application/json' \
  -d '{"p_gathering_id":"00000000-0000-0000-0000-000000000000"}'

# CURRENT client -> must get past the guard (any later error is fine,
# it just must NOT be ZK426)
curl -s -X POST 'http://127.0.0.1:54321/rest/v1/rpc/go_live' \
  -H "apikey: <ANON_KEY>" -H "Authorization: Bearer <USER_JWT>" \
  -H 'Content-Type: application/json' \
  -H 'x-zuka-contract: 1' \
  -d '{"p_gathering_id":"00000000-0000-0000-0000-000000000000"}'
```

Expected: first response carries `"code":"ZK426"`; second does not.

- [ ] **Step 2: Prove discovery is untouched over real HTTP**

```bash
curl -s -X POST 'http://127.0.0.1:54321/rest/v1/rpc/discovery_feed' \
  -H "apikey: <ANON_KEY>" -H "Authorization: Bearer <ANON_KEY>" \
  -H 'Content-Type: application/json' -d '{}'
```

Expected: a normal feed payload, **no** `ZK426`. This is the zero-login proof holding.

- [ ] **Step 3: Register the suite**

In `supabase/tests/README.md`, add to the suite→session provenance table:

```
s091_client_contract.sql   N-1 client compatibility, detective slice (ORR §2.1)
```

- [ ] **Step 4: Discharge the register row**

In `CONCEPT_Operational_Readiness_Register.md` §2.1, change `STATUS` to:

```
STATUS      DOCTRINE-ONLY (detective half DISCHARGED 2026-08-07) -> PRE-LAUNCH
            for the preventive half
```

and append to that row:

```
DISCHARGED  Detective half built 2026-08-07 (migrations 20260807100000-3,
            suite s091_client_contract.sql, lib/core/rpc/zuka_contract.dart).
            An out-of-date client is now REFUSED with ZK426 on money, entry and
            organiser-write paths and TOLD to update, instead of retrying
            forever against a generic error. Discovery and read paths stay open
            by design.
STILL OWED  The PREVENTIVE half — ADR-039 contract rules plus the committed
            baseline snapshot of guarded signatures and grants, with a test
            that fails when they change without a contract bump. Until that
            lands, nothing STOPS a breaking migration; it is only reported
            honestly when it reaches a user.
```

Also update the summary matrix line for 2.1 and priority action #1 to point at the remaining preventive half.

- [ ] **Step 5: Final full gate**

```bash
bash supabase/tests/run_all_tests.sh
flutter analyze
flutter test
```

Expected: all green. Report the actual output; do not assert success without it.

- [ ] **Step 6: Commit**

```bash
git add docs/concepts/CONCEPT_Operational_Readiness_Register.md supabase/tests/README.md
git commit -m "docs(orr): discharge §2.1 detective half; preventive half still owed"
```

---

## Self-Review

**Spec coverage.** §3.1 → Task 5. §3.2 → Task 6 Step 4. §3.3 build gate → Task 0. §3.4 → Task 1. §3.5 → Task 2. §3.6 guarded set → Tasks 3, 4, 5. §3.7 client handling → Task 6. §4 error contract → Tasks 2, 6. §5 testing → every task, plus Task 7. §8 definition of done → items 1–10 map to Tasks 0–7.

**Deliberate deferrals, restated so they are not mistaken for gaps.** The client-side *fast path* of spec §3.7 item 2 is **not** built here: the server check is authoritative and sufficient for the detective outcome, and a client-side pre-check adds a second place for the guarded set to drift. Add it only if a round-trip cost is measured. `client_contract_status()` is likewise unbuilt — it exists in the spec only as part of the §3.3 fallback, which Task 0 either avoids or escalates.

**Type consistency.** `_caller_client_contract()` returns `integer` and is used only by `_assert_client_contract()`. `kZukaContractVersion` is `int`, interpolated to `String` in the header. `kContractGuardedRpcs` / `kContractOpenRpcs` are `Set<String>` in both the source and the tests. `ZukaRpcClient.mapPostgrestError` is `static` and called as such in Task 6's test — matching its existing declaration at `zuka_rpc_client.dart:99`.
