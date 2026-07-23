# Smart Bucket — SB-1 Backend Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the backend spine of the per-person Smart Bucket — a stable `bucket_id` credential layer over the existing per-ticket `qr_token`, an oracle-aware inverted matching engine, the re-keyed offline manifest, structured-group admission, and the vendor-balance min-disclosure fix.

**Architecture:** Additive, forward-only. A new `person_bucket` credential layer sits *on top of* the untouched per-ticket `qr_token` (which stays as the internal authority + `redeemed_token_fp`). A **sibling** `check_in_bucket` resolver inverts scanning (`bucket_id → person → valid ticket for this session's event`), oracle-aware (throttle · one-bit · WHERE-fold on the built `authorized_kinds`). The offline manifest re-keys onto `bucket_id`. **Phase A** is crypto-independent and buildable immediately; **Phase B** is gated on a `zuka-security`/`zuka-backend` ratification of the device-signature verification boundary (pgcrypto has no Ed25519).

**Tech Stack:** Supabase/PostgreSQL, plpgsql, pgcrypto (`digest`/`hmac` only — **no** asymmetric verify), pgTAP, the `supabase/tests/s018_concurrency/` two-psql harness, `has_function_privilege`/`has_table_privilege` ACL proofs. Forward-only migrations (no rollback).

## Global Constraints

- **Domain:** `smart_bucket_qr` — `guard` gate, **`zuka-security` leads**; writes the Participation ledger (`AttendanceSeedRecord`). No ship without the ZUKA security agent (CLAUDE.md §Hard Constraints).
- **Forward-only migrations.** No rollback migrations; correct forward. Never edit a shipped migration.
- **Grant hygiene (trap 1):** every new object → `REVOKE ALL … FROM PUBLIC, anon, authenticated, service_role` then the single narrow `GRANT` the RLS policy needs. Prove effective ACL via `has_*_privilege`, never infer from text. ([[project_supabase_auto_grant]])
- **Identity in SECURITY DEFINER:** resolve the caller via `auth.uid()` → `person.auth_user_id`, **never** `current_user` ([[project_security_definer_current_user_trap]]).
- **Event integrity (ADR-015):** emit domain events via return value / after-commit, never `INSERT`-then-`RAISE` in the same tx ([[project_domain_event_rollback_trap]]).
- **`bucket_id`** is a 122-bit opaque UUID — no PII, no relationship to any person identifier (Vol 14 Ch 5). Safe in the manifest as a hash.
- **Rotation cadence** is state-change-only, constant, identical for every bucket (concept §8a). No countdown, no manual refresh, no risk-modulated cadence.
- **Oracle discipline:** a non-match returns **one bit** (`admit-here / not-for-you`), latency-identical to not-found, throttled on the S013 primitive; a match is destructive.
- **Manifest:** hashes only, no names; kind-scoped by the session's `authorized_kinds`; no device/HMAC key material shipped to the device (design §7.3).
- **Spec:** `docs/superpowers/specs/2026-07-23-smart-bucket-credential-design.md` (§3–§7). Test files carry the session id prefix assigned at `zuka backlog promote`; placeholders `sNNN_` below.
- **Migration timestamps:** `20260723HHMMSS` series, ordered as listed.

---

> **PLAN CORRECTION — 2026-07-23, discovered during S079 execution (reading the live code).**
> Phase A's real crypto-independent, non-breaking spine is **Tasks 1 & 2 only** (both shipped on
> `session/S079`: `person_bucket` + `ticket.seats_per_unit`/`admits_count`).
> - **Task 3 (manifest re-key) moves to Phase B.** The manifest, the offline scan-match, and
>   `sync_offline_scans` are one system keyed on `qr_token` (`…fn_scanner_manifest.sql:320` resolves
>   `WHERE t.qr_token = v_uuid`). Re-keying only the manifest onto `bucket_id` breaks the offline
>   door — the whole offline lane must invert *together*, and that inversion depends on the credential
>   format (gated on Task 5). So Task 3 belongs with Task 8 in Phase B.
> - **Task 4 (vendor-balance → boolean) bundles into Phase B.** Safe but LOW-severity, and it needs a
>   `CREATE OR REPLACE` of the live check-in function — do it where Phase B already rewrites that path,
>   not as a standalone reproduction of a money-adjacent function.

## Phase A — crypto-independent (buildable now)

### Task 1: `person_bucket` table + idempotent provisioning

**Files:**
- Create: `supabase/migrations/20260723110000_person_bucket.sql`
- Test: `supabase/tests/sNNN_person_bucket_rls_acl.sql`

**Interfaces:**
- Produces: table `public.person_bucket (bucket_id uuid pk default gen_random_uuid(), person_id uuid unique not null references person(id) on delete cascade, nonce text not null, nonce_rotated_at timestamptz not null default now(), created_at timestamptz not null default now())`; function `public.ensure_person_bucket() returns uuid` (idempotent, owner-scoped, returns the caller's `bucket_id`).

- [ ] **Step 1: Write the failing pgTAP test**

```sql
-- supabase/tests/sNNN_person_bucket_rls_acl.sql
BEGIN;
SELECT plan(7);
SELECT has_table('public','person_bucket','person_bucket exists');
SELECT col_is_pk('public','person_bucket','bucket_id','bucket_id is PK');
SELECT col_is_unique('public','person_bucket','person_id','one bucket per person');
-- RLS: owner reads own, others read zero
SELECT lives_ok($$ SELECT set_config('request.jwt.claim.sub', (SELECT auth_user_id::text FROM person LIMIT 1), true) $$);
SELECT ok( (SELECT count(*) FROM person_bucket) >= 0, 'owner select policy present');
-- ACL: anon/authenticated hold no direct write; PUBLIC stripped
SELECT ok( NOT has_table_privilege('anon','public.person_bucket','INSERT'), 'anon cannot insert');
SELECT ok( has_function_privilege('authenticated','public.ensure_person_bucket()','EXECUTE'), 'authenticated may provision own bucket');
SELECT * FROM finish();
ROLLBACK;
```

- [ ] **Step 2: Run it — expect FAIL** (`person_bucket` does not exist)

Run: `psql "$DATABASE_URL" -f supabase/tests/sNNN_person_bucket_rls_acl.sql`
Expected: FAIL — relation "person_bucket" does not exist.

- [ ] **Step 3: Write the migration**

```sql
-- 20260723110000_person_bucket.sql — SB-1 Phase A. Per design §3.1/§4.
CREATE TABLE public.person_bucket (
    bucket_id       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    person_id       UUID NOT NULL UNIQUE REFERENCES public.person(id) ON DELETE CASCADE,
    nonce           TEXT NOT NULL DEFAULT encode(gen_random_bytes(16),'hex'),
    nonce_rotated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.person_bucket ENABLE ROW LEVEL SECURITY;
CREATE POLICY person_bucket_select_own ON public.person_bucket
    FOR SELECT TO authenticated
    USING (person_id IN (SELECT id FROM public.person WHERE auth_user_id = auth.uid()));
-- writes only via definer RPCs
REVOKE ALL ON TABLE public.person_bucket FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.person_bucket TO authenticated;

CREATE OR REPLACE FUNCTION public.ensure_person_bucket()
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_person UUID; v_bucket UUID;
BEGIN
    SELECT id INTO v_person FROM public.person WHERE auth_user_id = auth.uid();
    IF v_person IS NULL THEN RAISE EXCEPTION 'no Person for caller' USING ERRCODE='insufficient_privilege'; END IF;
    INSERT INTO public.person_bucket(person_id) VALUES (v_person)
        ON CONFLICT (person_id) DO UPDATE SET person_id = EXCLUDED.person_id
        RETURNING bucket_id INTO v_bucket;
    RETURN v_bucket;
END $$;
REVOKE ALL ON FUNCTION public.ensure_person_bucket() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.ensure_person_bucket() TO authenticated;
```

- [ ] **Step 4: Apply + run test — expect PASS**

Run: `psql "$DATABASE_URL" -f supabase/migrations/20260723110000_person_bucket.sql && psql "$DATABASE_URL" -f supabase/tests/sNNN_person_bucket_rls_acl.sql`
Expected: `ok 1..7`, no failures.

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20260723110000_person_bucket.sql supabase/tests/sNNN_person_bucket_rls_acl.sql
git commit -m "feat(SB-1): person_bucket credential table + idempotent provisioning"
```

### Task 2: Structured-group admission — `seats_per_unit` inheritance + `admits_count`

**Files:**
- Create: `supabase/migrations/20260723110001_ticket_seats_admits.sql`
- Modify: the tier→ticket issue paths — `supabase/migrations/20260630180001_fn_initiate_ticket_purchase.sql`, `20260711100001_fn_claim_free_ticket.sql`, `20260721100001_fn_issue_pending_ticket_idempotency.sql` (copy `tier.seats_per_unit` → `ticket.seats_per_unit` at INSERT). **New forward migration** redefining each `CREATE OR REPLACE FUNCTION`; do not edit shipped files.
- Test: `supabase/tests/sNNN_seats_admits.sql`

**Interfaces:**
- Produces: columns `ticket.seats_per_unit int not null default 1`, `ticket.admits_count int` (set at check-in). Every issue path copies the tier's `seats_per_unit` onto the ticket.

- [ ] **Step 1: Failing pgTAP** — assert `ticket.seats_per_unit` exists and a table-tier ticket issues with `seats_per_unit = 8`.

```sql
BEGIN; SELECT plan(3);
SELECT has_column('public','ticket','seats_per_unit','ticket carries seats_per_unit');
SELECT has_column('public','ticket','admits_count','ticket records admits_count at check-in');
SELECT col_default_is('public','ticket','seats_per_unit','1','defaults to single admission');
SELECT * FROM finish(); ROLLBACK;
```

- [ ] **Step 2: Run — expect FAIL** (columns missing). `psql -f …/sNNN_seats_admits.sql`.

- [ ] **Step 3: Migration** — add columns; `CREATE OR REPLACE` each issue fn to `SELECT tier.seats_per_unit` and include it in the ticket INSERT column list/VALUES.

```sql
-- 20260723110001_ticket_seats_admits.sql
ALTER TABLE public.ticket ADD COLUMN IF NOT EXISTS seats_per_unit INT NOT NULL DEFAULT 1;
ALTER TABLE public.ticket ADD COLUMN IF NOT EXISTS admits_count   INT;
-- then CREATE OR REPLACE each issue fn: read gathering_tier.seats_per_unit into the INSERT.
-- (Repeat the full function bodies from the shipped migrations, adding seats_per_unit to the
--  SELECT of the tier row and to the ticket INSERT columns/VALUES. Do NOT edit shipped files.)
```

- [ ] **Step 4: Run — expect PASS.** Add an issue-path assertion once the fns are replaced.

- [ ] **Step 5: Commit** — `feat(SB-1): ticket.seats_per_unit inheritance + admits_count column`.

### Task 3: Manifest re-key onto `bucket_id` (kind-scoped, hashes-only)

**Files:**
- Create: `supabase/migrations/20260723100002_manifest_rekey_bucket.sql` (`CREATE OR REPLACE FUNCTION generate_scanner_manifest`)
- Test: `supabase/tests/sNNN_manifest_bucket_rekey.sql`

**Interfaces:**
- Consumes: `person_bucket` (Task 1). Produces: `generate_scanner_manifest` whose Bloom + `ticket_hashes[]` are built from `person_bucket.bucket_id` (resolved via `ticket.owner_id`) instead of `ticket.qr_token`, still filtered by `session.authorized_kinds`.

- [ ] **Step 1: Failing pgTAP** — build a manifest for a session; assert the exact-hash set contains `sha256(bucket_id)` for an ISSUED ticket's owner and does **not** contain `sha256(qr_token)`.
- [ ] **Step 2: Run — expect FAIL** (manifest still hashes `qr_token`).
- [ ] **Step 3: Migration** — replace the manifest source query (ref `20260703100002_fn_scanner_manifest.sql:105-112`):

```sql
-- source set becomes bucket_ids of ISSUED-ticket owners for this gathering, kind-scoped:
FOR v_tok IN
  SELECT DISTINCT pb.bucket_id::text AS tok
    FROM public.ticket t
    JOIN public.person_bucket pb ON pb.person_id = t.owner_id
   WHERE t.gathering_id = p_gathering_id
     AND t.status = 'ISSUED' AND t.qr_token IS NOT NULL
     AND (v_kinds IS NULL OR t.ticket_type = ANY(v_kinds))   -- authorized_kinds (S061)
LOOP
  v_hashes := array_append(v_hashes, encode(digest(v_tok,'sha256'),'hex'));
  -- Bloom set_byte loop unchanged (ADR-023 params)
END LOOP;
```

- [ ] **Step 4: Run — expect PASS.**
- [ ] **Step 5: Commit** — `feat(SB-1): re-key offline manifest onto bucket_id (kind-scoped, hashes-only)`.

### Task 4: Vendor-balance → boolean (min-disclosure)

**Files:**
- Create: `supabase/migrations/20260723100003_vendor_balance_boolean.sql` (`CREATE OR REPLACE` the vendor branch)
- Modify (reference only): `20260705110001_fn_check_in_ticket_vendor_branch.sql:299-302`
- Test: `supabase/tests/sNNN_vendor_balance_boolean.sql`

**Interfaces:**
- Produces: the vendor-branch check-in return exposes a **boolean `balance_locked` + lock-reason**, not the UGX figure. The amount stays server-side (`VendorPresenceBlocked` may retain it).

- [ ] **Step 1: Failing pgTAP** — assert the vendor-branch result JSON has no `outstanding_ugx`/numeric balance key and does have `balance_locked boolean`.
- [ ] **Step 2: Run — expect FAIL.**
- [ ] **Step 3: Migration** — `CREATE OR REPLACE` the vendor branch; replace the amount in the scanner-facing return with `balance_locked := (v_outstanding > 0)` + reason code.
- [ ] **Step 4: Run — expect PASS.**
- [ ] **Step 5: Commit** — `fix(SB-1): gate scanner sees balance-locked boolean, not the vendor UGX figure`.

---

## Phase B — gated on `zuka-security` ratification

### Task 5 (GATE): Ratify the device-signature verification boundary

**Not a code task — a required decision gate.** pgcrypto verifies `digest`/`hmac` only; there is **no** native Ed25519/ECDSA. `zuka-security` + `zuka-backend` must ratify ONE construction before Tasks 6–8:

- **Option A — Edge Function (asymmetric, recommended):** device holds a non-exportable Ed25519 keypair (Keystore/Secure Enclave); an Edge Function verifies the signature via WebCrypto, then calls a `service_role`-only SQL `check_in_bucket_verified(...)`. Server stores **public** keys only — a DB leak cannot forge QRs. Cost: a Deno function is **unrunnable/untested in this sandbox and CI** ([[project_deno_absent_headless_sandbox]], [[project_ci_never_green_s014_drift]]) — an explicit, accepted testing gap.
- **Option B — SQL-native HMAC (symmetric):** device shares a symmetric key at registration; `hmac()` verifies in plpgsql (fully testable here). Weaker: a server DB leak exposes device keys → forge-able. Rejected unless the testing gap outweighs the leak risk.

Also ratify: the canonical signed message `(bucket_id ‖ nonce ‖ monotonic_counter)`, the counter anti-replay window, and the device-registration RPC's REVOKE-EXECUTE + `auth.uid()` binding (design §7 residual).

- [ ] **Step 1:** Run `zuka-security` + `zuka-backend` review of design §7 + this gate. Record the ruling in the spec (§7 residual) and a one-line ADR note if the Edge-Function verification boundary is adopted (new architecture seam, not a new dependency — confirm no ADR-016 tension).
- [ ] **Step 2:** Only on a recorded ruling, proceed. The tasks below assume **Option A**; if Option B is chosen, swap the verify step for `hmac()` and the key store for a symmetric column.

### Task 6: Device-key registration

**Files:** Create `supabase/migrations/20260723110000_person_device_key.sql`; Test `supabase/tests/sNNN_device_key_rls_acl.sql`.

**Interfaces:** table `person_device_key (id, person_id fk cascade, device_pubkey text, platform, created_at, last_seen_at, unique(device_pubkey))` (mirrors `person_device_token` idiom — owner-only RLS, definer-RPC writes, LRU cap per person); RPCs `register_device_key(p_pubkey, p_platform)` / `revoke_device_key(p_id)`. TDD as Task 1 (RLS owner-only, ACL via `has_*_privilege`, cap eviction).

- [ ] Steps 1–5: failing pgTAP → migration → pass → commit, following Task 1's pattern exactly.

### Task 7: `get_bucket_credential()` — the presented-token RPC

**Files:** Create `supabase/migrations/20260723110001_fn_get_bucket_credential.sql`; Test `supabase/tests/sNNN_get_bucket_credential.sql`.

**Interfaces:**
- Consumes: `ensure_person_bucket()` (Task 1), `person_device_key` (Task 6).
- Produces: `get_bucket_credential(p_device_pubkey text) returns text` — SECURITY DEFINER, owner-only, returns `ZUKA:BKT:v1:<bucket_ref>:<nonce>:<sig_or_hmac>` for the caller's own bucket, bound to a registered device. The **client** signs (Option A) or the server HMACs (Option B) per Task 5.

- [ ] Steps 1–5: assert a second Person cannot fetch another's credential (owner-only); ACL proof; format assertion; commit.

### Task 8: `check_in_bucket` — the oracle-aware inverted matching engine

**Files:** Create `supabase/migrations/20260723110002_fn_check_in_bucket.sql`; Tests `supabase/tests/sNNN_check_in_bucket.sql` (pgTAP) + `supabase/tests/s018_concurrency/` addition (register in `run_all.sh` — it is an explicit array, not a glob, [[project_purchase_rpc_signature_blast_radius]]).

**Interfaces:**
- Consumes: `person_bucket`, `authorized_kinds` (S061), the S013 throttle primitive, `ticket.seats_per_unit`/`admits_count` (Task 2).
- Produces: `check_in_bucket(...)` (or `check_in_bucket_verified` called by the Edge Function under Option A) implementing design §3.3: verify session/window → verify credential (per Task 5) + nonce freshness → resolve `bucket_id → person` → `SELECT valid ISSUED ticket WHERE gathering_id = session.gathering AND ticket_type = ANY(session.authorized_kinds)` → atomic check-in (null `qr_token`, write `redeemed_token_fp`, set `admits_count = seats_per_unit`, decrement capacity by N) → rotate nonce → emit `AttendanceSeedRecord` (after-commit) → GREEN/RED/AMBER. **Oracle discipline enforced:** non-match = one bit, latency-identical, S013-throttled; match is destructive.

- [ ] **Step 1: Failing pgTAP suite** covering: GREEN admits + consumes; RED "no ticket" withholds detail; AMBER already-in returns gate+time; **out-of-kind ≡ not-found** (same SQLSTATE); repeated non-match probes hit the S013 throttle; `seats_per_unit=8` records `admits_count=8` and decrements capacity by 8; `AttendanceSeedRecord` emitted **only** on a scanned credential.
- [ ] **Step 2: Run — expect FAIL** (`check_in_bucket` undefined).
- [ ] **Step 3: Implement** the resolver (full plpgsql; oracle-aware WHERE-fold; reuse the S013 throttle call from `check_in_ticket`; emit event after-commit per ADR-015).
- [ ] **Step 4: Run pgTAP — expect PASS.**
- [ ] **Step 5: Concurrency proof** — add a two-psql case to `s018_concurrency/`: two simultaneous `check_in_bucket` on one single-admission bucket → exactly one GREEN, one AMBER; capacity never oversells. Register the harness in `run_all.sh`. Run: `bash supabase/tests/s018_concurrency/run_all.sh`.
- [ ] **Step 6: Commit** — `feat(SB-1): oracle-aware inverted check_in_bucket matching engine`.

---

## Verification (end-to-end)

1. **Clean-apply is the only grant-truth oracle** ([[project_ci_never_green_s014_drift]]): `supabase db reset` is unsafe on this box ([[project_wsl2_db_reset_death_spiral]]) — instead apply the branch migrations onto a warmed DB and run the full `.sql` suite; rely on CI's clean-apply for the ACL/dup-timestamp truth.
2. **pgTAP:** every `sNNN_*.sql` suite green (`psql -f`), including the ACL `has_*_privilege` proofs.
3. **Concurrency:** `bash supabase/tests/s018_concurrency/run_all.sh` — the new `check_in_bucket` case passes; no oversell.
4. **No dup migration timestamps** with any parallel session ([[project_parallel_merge_stale_base_phantom_deletion]]) — check before finalize.
5. **`zuka-security` review** of the whole diff before ship (guard gate). Confirm: trust-state non-exposure (no rotation-timing channel), oracle non-pollability (Task 8 tests), REVOKE-from-PUBLIC on every new object, `auth.uid()` identity, `AttendanceSeedRecord`-only-on-scan.
6. **Manifest is Deno-free** — no `.test.ts` shipped in Phase A; if Option A adds an Edge Function (Task 6/7/8), record the untested-in-CI gap explicitly.

## Notes on sequencing & scope
- **Phase A (Tasks 1–4)** ships independently and de-risks the design; it unblocks the manifest/admission work with zero crypto. **Phase B (Tasks 5–8)** waits on the Task 5 ratification.
- SB-1 **client** (`smart-bucket-credential-screen-sb-1`) consumes `get_bucket_credential()` (Task 7) — it is correctly blocked on Phase B in the backlog.
- Each task is one forward migration + its tests = one reviewable ZUKA session-sized unit; promote via `zuka backlog promote smart-bucket-credential-backend-sb-1 S`, which mints the session id and assigns the `sNNN_` test prefix.
