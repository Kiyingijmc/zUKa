# VS-3 — Vendor Sybil Fingerprint Match Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Detect the new-account dodge — when a vendor abandons a debt-carrying company and opens a fresh one — by matching MoMo-number fingerprints across companies, and **flag + trigger KYC** on a match (never auto-lock), so a locked debt can follow a real identity across accounts.

**Architecture:** A cross-company match reads VS-1's `vendor_payment_number` fingerprint set: an exact normalized-MSISDN shared with a *different* company that carries an unsettled commission balance is a same-operator signal. Confidence is derived from the matched numbers' `source` (a `payment_verified` number is strong; a `declared` number is weak). A match writes a durable, internal-only `vendor_sybil_flag` and, above a confidence/debt threshold, sets a `kyc_required` flag + emits an event. **Nothing is auto-locked and no debt is auto-attached** — a human (or a later KYC result) acts (ADR-014).

**Tech Stack:** Supabase/PostgreSQL forward-only migrations + pgTAP-style `.sql` suites. All logic is SQL (pgTAP-testable); no Deno.

## Global Constraints

- **DARK BUILD (identity + trust domain, counsel-gated).** Build and test **locally** only; do NOT deploy or merge until counsel clearance (`vendor-settlement-counsel-dppa-clearance`) and a `zuka-security` review. `zuka-security` **LEADS** this domain.
- **Branch off `session/VS-1`, NOT main.** VS-3 consumes VS-1's `vendor_payment_number`/`vendor_payment_profile` tables, which are unmerged on `session/VS-1`. VS-3 stacks on them (Task 0). The local DB already has VS-1's tables applied.
- **ADR-014 — systems flag, humans act.** A match MUST NOT auto-lock a company or auto-attach another company's debt. It writes a flag + (above threshold) sets `kyc_required` + emits an event. Enforcement is a separate human/KYC step.
- **Trust-state non-exposure is an RLS invariant.** `vendor_sybil_flag` and the raw match reasoning are readable by **no client role** — only the owner-facing boolean "verification required" may surface (it is actionable, not sensitive). Match/suspicion detail stays internal.
- **HARD key = exact normalized number; NAME = soft corroborator only.** Never hard-block or flag on a name match alone (fuzzy → false positives → wrongly punishes an honest vendor; Ch 3G proportionality). Name may only *raise confidence* on an existing number match.
- **Confidence by source (zuka-security VS-1 carry):** a `payment_verified` matched number outweighs a `declared_*` one. A `declared`↔`declared` match is LOW confidence (a vendor can declare an arbitrary number to try to flag a rival) → flag only, no KYC trigger. Any side `payment_verified` → HIGH.
- **Smile Identity is NOT integrated** (no code exists). VS-3 sets a `kyc_required` flag and emits `VendorKycRequired`; the actual verification flow is a separate future piece. Do not build a Smile Identity client here.
- **Supabase default-ACL trap (VS-1 lesson):** new tables → `REVOKE ALL … FROM anon, authenticated`; new functions → `REVOKE … FROM PUBLIC, anon, authenticated, service_role` then `GRANT` only the intended role. Assert in the suite.
- **ADR-027 hook:** commit the pgTAP suite before/with the RPC migrations. Forward-only migrations.
- **Append-only Event Store (ADR-015):** emit events (`VendorSybilFlagged`, `VendorKycRequired`) via the existing append path; never UPDATE/DELETE them.

---

## Design decisions baked into this plan (confirm before building)

1. **A match FLAGS, it never auto-locks or auto-attaches debt.** Rationale: ADR-014 + false-positive risk + a declared number can be adversarially planted. The debt-attachment/enforcement is a downstream human/KYC decision, out of VS-3 scope.
2. **KYC trigger = (a HIGH-confidence cross-company match with a debt-carrier) OR (a company's own accrued debt exceeds `VS3_KYC_DEBT_THRESHOLD_UGX`).** Threshold is a documented constant, founder-tunable; default proposed **50000** UGX. LOW-confidence matches flag only.
3. **`kyc_required` is a flag + event, not a Smile Identity integration** (which does not exist yet).
4. **Scope = the engine + records + trigger + the VS-1 `number_count` carry.** NOT in scope: live wiring into `create_vendor_company` / `register_vendor_credential` (blast radius — deferred to VS-3b, which just calls `run_vendor_sybil_check`), and the real KYC verification flow.
5. **`payment_verified` numbers** come from VS-4's paid-from capture (not built yet). VS-3's confidence logic is ready for them; until VS-4, matches will be `declared`-only (LOW). That is correct and safe.

---

### Task 0: Pre-flight — branch off VS-1

- [ ] **Step 1: Confirm free slots + VS-1 base**
```bash
cd /home/kiyingijmc/zuka
ls supabase/tests/ | grep -oE '^s[0-9]+' | sort -u | tail -3   # pick next free suite (>= s084; s083 = VS-2)
git -C .claude/worktrees/VS-1 log --oneline -1                  # VS-1 tip = the base
git branch -a | grep -E 'session/(VS|S08)'; ls .claude/worktrees/
```
This plan uses migration prefix `20260724130000..2` and suite `s084` — bump if taken (parallel sessions active). VS-1 tip is the base.

- [ ] **Step 2: Create the worktree off VS-1**
```bash
git worktree add .claude/worktrees/VS-3 -b session/VS-3 session/VS-1
git -C .claude/worktrees/VS-3 rev-parse HEAD   # record as review base
```
Verify VS-1's tables are present on the branch: `ls .claude/worktrees/VS-3/supabase/migrations/ | grep 2026072410`.

---

### Task 1: Sybil-flag table + `kyc_required` flag + events convention

**Files:** Create `supabase/migrations/20260724130000_vendor_sybil_flag.sql`

**Interfaces:**
- Consumes: `vendor_company(id)`, VS-1 `vendor_payment_number`.
- Produces: table `vendor_sybil_flag`; `vendor_company.kyc_required BOOLEAN`.

- [ ] **Step 1: Write the migration**
```sql
-- Migration: vendor_sybil_flag
-- Session: VS-3 (vendor-sybil-fingerprint-match-engine). Base: session/VS-1.
-- Capability: the durable, INTERNAL-ONLY record of a same-operator suspicion
--   (a fingerprint number shared with a different debt-carrying company) + a
--   kyc_required flag on the company. Trust/identity state: readable by NO
--   client role (RLS invariant). A match FLAGS; a human/KYC acts (ADR-014).
-- Authority: spec 2026-07-23-...-antidodge-design.md §5. ADR-014, ADR-015.
-- Forward-only. No rollback migration.

CREATE TABLE IF NOT EXISTS public.vendor_sybil_flag (
    id                 UUID        NOT NULL DEFAULT gen_random_uuid(),
    subject_company_id UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,
    matched_company_id UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,
    matched_msisdn     TEXT        NOT NULL,
    confidence         TEXT        NOT NULL,
    matched_sources    TEXT        NOT NULL,   -- e.g. 'declared_primary|payment_verified'
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT vendor_sybil_flag_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_sybil_flag_confidence_chk CHECK (confidence IN ('high', 'low')),
    CONSTRAINT vendor_sybil_flag_not_self CHECK (subject_company_id <> matched_company_id),
    CONSTRAINT vendor_sybil_flag_uq UNIQUE (subject_company_id, matched_company_id, matched_msisdn)
);
CREATE INDEX IF NOT EXISTS vendor_sybil_flag_subject_idx
    ON public.vendor_sybil_flag (subject_company_id);

-- Trust-state non-exposure: no client role may read this. No GRANT + explicit REVOKE.
REVOKE ALL ON TABLE public.vendor_sybil_flag FROM PUBLIC, anon, authenticated;
ALTER TABLE public.vendor_sybil_flag ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_sybil_flag FORCE  ROW LEVEL SECURITY;
-- No policy at all → default-deny for every client role. Only SECURITY DEFINER
-- functions (as owner) read/write it.

-- The KYC-required flag on the company. Owner-facing ("you must verify"), but the
-- match REASONING stays in vendor_sybil_flag (hidden). Default false.
ALTER TABLE public.vendor_company
    ADD COLUMN IF NOT EXISTS kyc_required BOOLEAN NOT NULL DEFAULT false;
```

- [ ] **Step 2: Apply + verify no client access**
```bash
DB="postgresql://postgres:postgres@127.0.0.1:54322/postgres"
psql "$DB" -tAc 'SELECT 1' >/dev/null
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20260724130000_vendor_sybil_flag.sql
psql "$DB" -tAc "SELECT has_table_privilege('authenticated','public.vendor_sybil_flag','SELECT') AS leaked, relforcerowsecurity FROM pg_class WHERE relname='vendor_sybil_flag';"
```
Expected: applies clean; `leaked = f`, RLS forced.

- [ ] **Step 3: Commit** (after the Task 3 suite exists — no new function here, so the hook passes regardless, but keep the suite-first habit):
```bash
git add supabase/migrations/20260724130000_vendor_sybil_flag.sql
git commit -m "feat(VS-3): vendor_sybil_flag (internal-only) + vendor_company.kyc_required"
```

---

### Task 2: The match engine + the Sybil-check RPC

**Files:** Create `supabase/migrations/20260724130001_fn_vendor_sybil_check.sql`

**Interfaces:**
- Consumes: `vendor_payment_number`, `commission_debt_ledger`, `vendor_company`, `vendor_sybil_flag`, the append-only event emitter used elsewhere (match the existing convention, e.g. the `emit_event`/`domain_events` insert used by `settle_commission_debt`'s trigger — read one existing emitter first and copy its exact call).
- Produces:
  - `_vendor_fingerprint_matches(p_company_id UUID) RETURNS TABLE(matched_company_id UUID, matched_msisdn TEXT, confidence TEXT, matched_sources TEXT)` — SECURITY DEFINER internal helper (REVOKE from all client roles).
  - `run_vendor_sybil_check(p_company_id UUID) RETURNS TABLE(flags_written INT, kyc_required BOOLEAN)` — SECURITY DEFINER, `service_role`-only. Idempotent (re-run overwrites nothing; flag UNIQUE dedupes).

- [ ] **Step 1: Read the existing event-emit convention** (do not invent one)
```bash
grep -rn "domain_events\|VendorCompanyUnlocked\|INSERT INTO public.domain_events\|emit" supabase/migrations/20260705100001_fn_commission_debt_ledger.sql | head
```
Use the exact same insert/args for the two new events. If the emit is a trigger side-effect elsewhere, emit `VendorSybilFlagged` / `VendorKycRequired` the same way. Record the chosen call in the migration header.

- [ ] **Step 2: Write the migration** (match engine + check RPC). The match: another company sharing an exact `msisdn_norm` AND carrying an unsettled balance (`SUM(accrual)-SUM(settlement) > 0`) OR `fee_cleared = false`. Confidence = `high` if EITHER side's matched row is `payment_verified`, else `low`.
```sql
-- Migration: fn_vendor_sybil_check. Session: VS-3. Base: session/VS-1.
-- The anti-dodge matcher. Exact normalized-number match across companies; a
-- shared number with a DIFFERENT debt-carrying company is a same-operator
-- signal. Confidence from the matched rows' source (payment_verified > declared).
-- FLAGS + (HIGH confidence, or own-debt over threshold) sets kyc_required + emits
-- an event. NEVER auto-locks or auto-attaches debt (ADR-014).
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public._vendor_fingerprint_matches(p_company_id UUID)
RETURNS TABLE (matched_company_id UUID, matched_msisdn TEXT, confidence TEXT, matched_sources TEXT)
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
    SELECT other.vendor_company_id,
           other.msisdn_norm,
           CASE WHEN mine.source = 'payment_verified' OR other.source = 'payment_verified'
                THEN 'high' ELSE 'low' END,
           mine.source || '|' || other.source
      FROM public.vendor_payment_number mine
      JOIN public.vendor_payment_number other
        ON other.msisdn_norm = mine.msisdn_norm
       AND other.vendor_company_id <> mine.vendor_company_id
     WHERE mine.vendor_company_id = p_company_id
       AND (
            -- the OTHER company still owes ZUKA (debt-carrier / recently locked)
            (SELECT COALESCE(SUM(CASE WHEN cdl.entry_type='accrual'
                                      THEN cdl.amount_ugx ELSE -cdl.amount_ugx END),0)
               FROM public.commission_debt_ledger cdl
              WHERE cdl.vendor_company_id = other.vendor_company_id) > 0
            OR (SELECT NOT vc.fee_cleared FROM public.vendor_company vc
                 WHERE vc.id = other.vendor_company_id)
       );
$$;
REVOKE EXECUTE ON FUNCTION public._vendor_fingerprint_matches(UUID)
    FROM PUBLIC, anon, authenticated, service_role;
-- Called only by run_vendor_sybil_check (same owner) — no client grant.

CREATE OR REPLACE FUNCTION public.run_vendor_sybil_check(p_company_id UUID)
RETURNS TABLE (flags_written INT, kyc_required BOOLEAN)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_written  INT := 0;
    v_high     INT := 0;
    v_debt     BIGINT;
    v_kyc      BOOLEAN;
    v_threshold CONSTANT BIGINT := 50000;  -- VS3_KYC_DEBT_THRESHOLD_UGX (founder-tunable)
    r          RECORD;
BEGIN
    FOR r IN SELECT * FROM public._vendor_fingerprint_matches(p_company_id) LOOP
        INSERT INTO public.vendor_sybil_flag
            (subject_company_id, matched_company_id, matched_msisdn, confidence, matched_sources)
        VALUES (p_company_id, r.matched_company_id, r.matched_msisdn, r.confidence, r.matched_sources)
        ON CONFLICT (subject_company_id, matched_company_id, matched_msisdn) DO NOTHING;
        IF FOUND THEN v_written := v_written + 1; END IF;
        IF r.confidence = 'high' THEN v_high := v_high + 1; END IF;
    END LOOP;

    SELECT COALESCE(SUM(CASE WHEN cdl.entry_type='accrual'
                             THEN cdl.amount_ugx ELSE -cdl.amount_ugx END),0)
      INTO v_debt
      FROM public.commission_debt_ledger cdl
     WHERE cdl.vendor_company_id = p_company_id;

    v_kyc := (v_high > 0) OR (v_debt > v_threshold);

    IF v_kyc THEN
        UPDATE public.vendor_company
           SET kyc_required = true
         WHERE id = p_company_id AND kyc_required = false;
        -- emit VendorKycRequired via the convention read in Step 1 (only if flipped).
    END IF;

    -- emit VendorSybilFlagged if v_written > 0 (same convention).

    RETURN QUERY SELECT v_written, v_kyc;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.run_vendor_sybil_check(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.run_vendor_sybil_check(UUID) TO service_role;
```
> Replace the two `-- emit …` comments with the actual event-insert calls from Step 1. Emit only on the state transition (kyc flipped / a new flag written), never on a no-op re-run (trap 3: no RAISE after a successful insert).

- [ ] **Step 3: Apply + ACL check**
```bash
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20260724130001_fn_vendor_sybil_check.sql
psql "$DB" -tAc "SELECT has_function_privilege('service_role','public.run_vendor_sybil_check(uuid)','EXECUTE') AS svc,
 has_function_privilege('authenticated','public.run_vendor_sybil_check(uuid)','EXECUTE') AS auth,
 has_function_privilege('authenticated','public._vendor_fingerprint_matches(uuid)','EXECUTE') AS helper_auth;"
```
Expected: `svc=t auth=f helper_auth=f`.

- [ ] **Step 4: Commit** (after the suite exists):
```bash
git add supabase/migrations/20260724130001_fn_vendor_sybil_check.sql
git commit -m "feat(VS-3): fingerprint match engine + run_vendor_sybil_check (flag + KYC-trigger, never auto-lock)"
```

---

### Task 3: VS-1 carry — fix `number_count` over-count + stale source

**Files:** Create `supabase/migrations/20260724130002_fn_upsert_payment_profile_count_fix.sql`

**Interface:** `CREATE OR REPLACE public.upsert_vendor_payment_profile(...)` (VS-1's signature, unchanged) — de-dupe input msisdns before the loop and recompute `number_count` from the stored rows.

- [ ] **Step 1:** Read VS-1's current function (`.claude/worktrees/VS-3/supabase/migrations/20260724100002_fn_vendor_payment_profile.sql`), copy it, and change only: (a) normalize+dedupe the combined primary+secondary msisdn list before inserting; (b) return `number_count = (SELECT count(*) FROM vendor_payment_number WHERE vendor_company_id = p_company_id)` instead of the running `v_count`. Keep the signature, REVOKE/GRANT, and consent gate identical.
- [ ] **Step 2:** Apply; confirm the ACL unchanged (`authenticated` only).
- [ ] **Step 3: Commit:** `git commit -m "fix(VS-3): upsert_vendor_payment_profile number_count recomputed + input dedupe (zuka-security VS-1 carry)"`

---

### Task 4: pgTAP suite (the teeth) — write before committing Tasks 1–3

**Files:** Create `supabase/tests/s084_vendor_sybil_match.sql`

- [ ] **Step 1: Write the suite** (demo-skeptic; `SET LOCAL ROLE service_role` for the check RPC). Assertions:
  - [1] A NEW company sharing a declared number with a DIFFERENT debt-carrying company → `run_vendor_sybil_check` writes 1 flag, `confidence='low'`, and (no payment_verified, debt under threshold) `kyc_required=false`.
  - [2] Same but the matched number is `payment_verified` on one side → `confidence='high'` → `kyc_required=true`, `vendor_company.kyc_required` flipped, one `VendorKycRequired` event emitted.
  - [3] Idempotent re-run → 0 new flags, no duplicate event.
  - [4] A company whose OWN debt exceeds the threshold, no match → `kyc_required=true` (debt-threshold branch).
  - [5] No match + under threshold → 0 flags, `kyc_required=false`, nothing emitted.
  - [6] A shared number with a company that is DEBT-FREE (fee_cleared, zero balance) → NO flag (only debt-carriers matched).
  - [7] Self is never matched (same company's own numbers don't flag it).
  - [8] NAME-only similarity with NO shared number → NO flag (name never triggers alone).
  - [9] The VS-1 count fix: upsert with a duplicate msisdn in primary+secondary → `number_count` counts stored rows (no over-count); re-declare doesn't leave a stale source.
  - [10] ACL: `run_vendor_sybil_check` service_role-only; `_vendor_fingerprint_matches` + `vendor_sybil_flag` reachable by no client role.
- [ ] **Step 2:** Run green. **Step 3:** Teeth — neuter the confidence rule (force `'low'`) → [2] must FAIL; revert. Also neuter the debt-carrier `WHERE` (match everyone) → [6] must FAIL; revert.
- [ ] **Step 4: Commit the suite**, then commit Tasks 1–3 migrations.

---

### Task 5: Register + hand to `zuka-security`

- [ ] Confirm `s084` auto-discovered; no dup migration timestamps.
- [ ] Update the backlog `vendor-sybil-fingerprint-match-engine` row → BUILT DARK on `session/VS-3` (stacked on VS-1), s084 green, scope note (engine + flag + KYC-trigger; wiring into create/purchase = VS-3b; Smile Identity verification deferred). Note the confidence-by-source + `number_count` carries are closed.
- [ ] Commit, then route `session/VS-3` through `zuka-security` (identity/trust domain — it LEADS). Emphasise: the flag-not-lock posture (ADR-014), trust-state non-exposure of `vendor_sybil_flag` (RLS invariant), the declared-vs-payment_verified confidence, and that a declared number cannot by itself trigger KYC against a rival.

---

## Deferred (not in this plan)
- **VS-3b:** wire `run_vendor_sybil_check` into `create_vendor_company` + `register_vendor_credential` (live blast radius; call the tested RPC).
- **The real KYC flow:** Smile Identity verification + the debt-attachment decision after a confirmed same-identity (needs its own ADR + legal — biometric, dossier `CL-DPPA-09`).
- **Paid-from capture** (`payment_verified` promotion) = VS-4.

## Notes for the executor
- Do not deploy/merge. Local build + test only; gated on counsel + `zuka-security` (which leads).
- A match never locks or attaches debt here — if you find yourself writing an UPDATE that locks a company or moves a debt row, STOP: that is a separate human/KYC step, not VS-3.
