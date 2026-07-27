# Scanner Offline Robustness — Backend (Slices 1–2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Land the backend surface of the Scanner Pro offline-robustness spec — the ADR-023 addendum, per-ticket admit codes with a slow-KDF manifest key, manifest contract v2, and a sync-by-hash `sync_offline_scans` v2 with journal idempotency, party accrual, and wave-in/reversal recording.

**Architecture:** Everything is forward-only Supabase migrations + psql test suites. The client never persists raw tokens (sync-by-hash via a new generated `ticket.qr_token_fp` column); admit codes are minted by a ticket trigger at the ISSUED transition and stretched through an iterated-HMAC KDF so a leaked manifest cannot be brute-forced; `sync_offline_scans` keeps its SQL signature (JSONB payload evolves compatibly) so no grant/drift blast radius.

**Tech Stack:** Postgres (Supabase local), pgcrypto (`digest`, `hmac`, `gen_random_bytes`), plpgsql, psql test suites (repo "demo-skeptic" style), bash two-psql concurrency harness.

**Spec:** `docs/superpowers/specs/2026-07-27-scanner-pro-offline-robustness-design.md` (§4 journal/manifest v2, §5 admit code, §8 party/wave-in, §10 gate agenda, §12 slices 1–2).

## Global Constraints

- **Forward-only migrations. No rollback files.** (CLAUDE.md §5)
- **ADR-027 pre-commit hook:** a migration adding a NEW function is rejected unless the SAME commit contains a test touching it AND a full `REVOKE … FROM PUBLIC`. Always commit the test file together with its migration.
- **Grant discipline:** every new function gets `REVOKE EXECUTE … FROM PUBLIC;` then explicit `GRANT`s. Verify with `has_function_privilege`. Internal helpers get NO grants at all (REVOKE from PUBLIC, anon, authenticated).
- **Locked terminology:** Gathering, Person. Money untouched here.
- **ADR-023 §3 token-hash contract is UNTOUCHED:** `fp(token) = lower(hex(sha256(utf8(lowercase-uuid-text))))`. This plan only ADDS a parallel admit-code contract via Addendum A (Task 1).
- **One-bit rule (S061/RS061-F1):** out-of-scope and wrong-PIN stay indistinguishable; throttle telemetry must not be polluted by scan outcomes.
- **DB access:** local Supabase at `postgresql://postgres:postgres@127.0.0.1:54322/postgres`. First psql after idle can hang ~2 min (WSL2) — warm up with `psql "$DB_URL" -c 'SELECT 1'` first. **NEVER run `supabase db reset`** (WSL2 death-spiral); apply new migrations directly with `psql -f`.
- **Test runner glob is `s0*.sql` / `f0*.sql`** (`supabase/tests/run_all_tests.sh:46`) — test files MUST match, hence the `s090_` prefix below. The s018_concurrency `run_all.sh` is an EXPLICIT array — new harnesses must be registered there or CI skips them.
- **Migration timestamps:** this plan uses `202607271100xx`–`202607271400xx`. Before creating each file, `ls supabase/migrations/ | grep 20260727` to confirm no parallel session took the timestamp (dup timestamps break clean-apply/CI).
- `digest()/hmac()/gen_random_bytes()/crypt()` live in the **extensions** schema → every function sets `search_path = public, extensions`, and generated-column expressions schema-qualify `extensions.digest`.

---

### Task 0: Preflight

**Files:** none (read-only checks)

- [ ] **Step 1: Confirm clean ground**

Run:
```bash
cd /home/kiyingijmc/zuka
git status --short          # expect: no unexpected staged files
ls supabase/tests | grep -c s090 || true   # expect: 0 (prefix free)
ls supabase/migrations | grep 20260727 || true  # expect: empty (timestamps free)
```

- [ ] **Step 2: Warm the DB and confirm migrations are applied**

Run:
```bash
DB_URL="postgresql://postgres:postgres@127.0.0.1:54322/postgres"
psql "$DB_URL" -c "SELECT 1"
psql "$DB_URL" -c "SELECT count(*) FROM public.ticket"   # must not error
psql "$DB_URL" -c "\df public.sync_offline_scans"        # must exist
```
If the DB is not up: `supabase start --ignore-health-check` (the unhealthy-container report is a known WSL2 false alarm — do not re-diagnose).

---

### Task 1: ADR-023 Addendum A (manifest contract v2 — the paper lands first)

**Files:**
- Modify: `docs/architecture/ADR-023.md` (append an Addendum A section at the end, before the closing epigraph)

**Interfaces:**
- Produces: the frozen v2 contract every later task implements — field names `admit_keys`, `seats`, `kdf_salt`, `kdf_iterations`, `session_expires_at`; the ZUKA-KDF-1 definition; the sync-by-hash + journal-event contract.

- [ ] **Step 1: Append Addendum A to ADR-023**

Insert the following immediately BEFORE the final `---` + `*Subordinate to SOUL.md…*` epigraph of `docs/architecture/ADR-023.md`:

```markdown
---

## Addendum A — Manifest contract v2 (2026-07-27, spec: scanner-pro-offline-robustness)

**Status:** PROPOSED (security-gate + founder ratification pending; Tasks 2–6 of
the 2026-07-27 backend plan implement it behind that gate).
**§3 above is UNCHANGED.** This addendum only ADDS fields and one parallel
human-code contract. Everything here is frozen the same way as §3 once ratified.

### A1 · Admit code (the human path)

- `ticket.admit_code`: 8 chars of Crockford base32 (alphabet
  `0123456789ABCDEFGHJKMNPQRSTVWXYZ`, stored UPPERCASE, no 0/O/1/I ambiguity
  after Crockford decode-folding), minted server-side at the ISSUED transition,
  unique per gathering, dead after the event. Display form `ZK-XXXX-XXXX` is
  client formatting only; the stored/canonical form is the bare 8 chars.
- Client input normalisation (Crockford): uppercase; map `O→0`, `I→1`, `L→1`;
  strip `-` and whitespace. The canonical KDF input is the normalised 8-char
  UPPERCASE string, UTF-8 encoded.

### A2 · ZUKA-KDF-1 (admit-code manifest keys)

A 40-bit code space cannot ship as a fast hash (GPU-enumerable in minutes —
spec §5 / V1). Textbook PBKDF2's XOR accumulator is impractical in plpgsql
(no bytea XOR primitive; a byte-loop makes mint cost seconds), so the frozen
KDF is an **iterated HMAC-SHA256 chain** — same sequential-work property,
reproducible in Postgres (`pgcrypto.hmac`) and Dart (`package:crypto` Hmac):

```
pwd  := utf8(normalised admit code)            -- A1 canonical form
U1   := hmac_sha256(key = pwd, data = salt)    -- salt = raw bytes
Ui   := hmac_sha256(key = pwd, data = U(i-1))  -- i = 2 .. n
admit_key := lower(hex(Un))                    -- 64-char hex
```

- `salt` = `gathering.admit_salt` (16 random bytes, per gathering — codes are
  constant across manifests, so a per-manifest salt adds nothing).
- `n` = `gathering.admit_kdf_iterations` (default **10000**; the security gate
  ratifies the final cost against the ~100 ms 2 GB-Android target; Argon2id is
  the named upgrade if memory-hardness is later demanded — dependency ADR).
- Offline manual verify (client) := `zuka_kdf1(input) = ANY(admit_keys)`.
  No Bloom pre-filter on this path — manual entry is human-paced.

### A3 · Manifest v2 fields (scanner_manifest + download_scanner_manifest)

Index-aligned with `ticket_hashes[]` (same ticket at the same position):
- `admit_keys TEXT[]` — ZUKA-KDF-1 outputs ('' when a ticket has no code).
- `seats INT[]` — `ticket.seats_per_unit` snapshot (party admission offline).
Manifest-level: `kdf_salt TEXT` (hex of `gathering.admit_salt`),
`kdf_iterations INT`, `session_expires_at TIMESTAMPTZ` (snapshot of
`scanner_session.expires_at`; NULL = no session expiry). Client hard-stop =
`LEAST(valid_until, session_expires_at)` + a monotonic elapsed-time bound
(spec §3).

### A4 · Sync-by-hash + journal events (sync_offline_scans v2)

The SQL signature `(UUID, TEXT, JSONB)` is unchanged; the JSONB element
contract evolves compatibly. Element fields:

```
scan_hash    TEXT   -- 64-hex ADR-023 fp; PREFERRED. Client never persists
                    -- raw tokens (spec §4 — supersedes the raw-token queue).
qr_token     TEXT   -- LEGACY fallback, still accepted.
event_kind   TEXT   -- 'scan' (default) | 'wave_in' | 'reversal'
device_id    UUID   -- journal identity (spec §4)
journal_seq  BIGINT -- with device_id: idempotency key (device_id, journal_seq)
admitted_n   INT    -- party bodies this scan admits (default 1)
scanned_at   TS     -- display/clamp only; NEVER ordering (spec R2)
local_result TEXT   -- client verdict echo
sig          TEXT   -- Ed25519 over the journal line — SEAM, stored unverified
device_key_id UUID  -- S081 device key — SEAM, stored unverified
reversal_of_device UUID, reversal_of_seq BIGINT  -- for event_kind='reversal'
```

Server rules: a replayed `(device_id, journal_seq)` returns DUPLICATE with no
side effects; `wave_in`/`reversal` record (`sync_result` value `RECORDED`) and
NEVER touch a ticket — a reversal after server burn is surfaced for a human
(ADR-014), not auto-un-burned; party scans accrue `ticket.admits_count` up to
`seats_per_unit` and burn only at the full count; over-asks are clamped and
surfaced (`over_admission`), consistent with the §13 overrun posture.
`offline_scan_log` stores fp/keys only — no raw tokens, no admit codes, no PII.
```

- [ ] **Step 2: Commit**

```bash
cd /home/kiyingijmc/zuka
git add docs/architecture/ADR-023.md
git commit -m "adr(023): Addendum A — manifest v2 contract (admit codes, ZUKA-KDF-1, sync-by-hash, journal events)"
```

---

### Task 2: `ticket.qr_token_fp` — the sync-by-hash substrate

**Files:**
- Create: `supabase/migrations/20260727110000_ticket_qr_token_fp.sql`
- Create: `supabase/tests/s090_scanner_offline_robustness.sql` (suite skeleton + assertions [1]–[3])

**Interfaces:**
- Produces: `public.ticket.qr_token_fp TEXT` (generated, stored) = ADR-023 fp of the LIVE token, NULL when `qr_token` is NULL; index `ticket_qr_token_fp_idx`. Task 6 resolves scans by this column.

- [ ] **Step 1: Write the failing test (suite skeleton + fp assertions)**

Create `supabase/tests/s090_scanner_offline_robustness.sql`:

```sql
-- =====================================================================
-- S090 (scanner-offline-robustness backend) — verification suite
-- =====================================================================
-- Target: postgresql://postgres:postgres@127.0.0.1:54322/postgres
-- Scope: 20260727110000_ticket_qr_token_fp.sql
--        20260727120000_admit_code_foundation.sql
--        20260727130000_scanner_manifest_v2.sql
--        20260727140000_sync_offline_scans_v2.sql
-- Authority: ADR-023 Addendum A · spec 2026-07-27-scanner-pro-offline-robustness
-- Posture: demo-skeptic. Every assertion RAISE EXCEPTIONs on failure.
-- CLEANUP: entire suite in ONE ROLLBACK transaction.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;
SET search_path = public, extensions;

-- Fixtures: one organiser Person + Gathering + tier + two ISSUED tickets
-- (seats 1 and 8) + a scanner session (PIN 123456) reuse the patterns of
-- s012_offline_scanner_foundation.sql. Build them inline:
DO $fix$
DECLARE
    v_auth  UUID := gen_random_uuid();
    v_person UUID; v_gathering UUID; v_tier UUID;
BEGIN
    INSERT INTO public.person (guid, display_name, auth_user_id, consent_given_at)
    VALUES ('ZKA_PERSON_' || gen_random_uuid(), 'S090 Organiser', v_auth, now())
    RETURNING id INTO v_person;

    INSERT INTO public.gathering (guid, organiser_id, title, status, starts_at,
                                  is_discoverable, max_capacity)
    VALUES ('ZKA_GATHERING_' || gen_random_uuid(), v_person, 'S090 Door Night',
            'PUBLISHED', now() - interval '1 hour', true, 500)
    RETURNING id INTO v_gathering;

    INSERT INTO public.gathering_tier (gathering_id, name, price_ugx, capacity, seats_per_unit)
    VALUES (v_gathering, 'S090 Ordinary', 10000, 100, 1)
    RETURNING id INTO v_tier;

    -- Two live ISSUED tickets: a single and an 8-seat table.
    INSERT INTO public.ticket (guid, ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    VALUES ('ZKA_TICKET_' || gen_random_uuid(), 'S090-SINGLE', v_gathering, v_person,
            'ISSUED', 'standard', 10000, gen_random_uuid(), now(), 1),
           ('ZKA_TICKET_' || gen_random_uuid(), 'S090-TABLE', v_gathering, v_person,
            'ISSUED', 'table', 300000, gen_random_uuid(), now(), 8);

    PERFORM set_config('s090.person', v_person::text, false);
    PERFORM set_config('s090.auth', v_auth::text, false);
    PERFORM set_config('s090.gathering', v_gathering::text, false);
END $fix$;

-- [1] qr_token_fp equals the ADR-023 fp of the live token
DO $t$
DECLARE r RECORD;
BEGIN
    FOR r IN SELECT qr_token, qr_token_fp FROM public.ticket
              WHERE gathering_id = current_setting('s090.gathering')::uuid LOOP
        IF r.qr_token_fp IS DISTINCT FROM encode(digest(r.qr_token::text, 'sha256'), 'hex') THEN
            RAISE EXCEPTION '[1] FAIL: qr_token_fp mismatch for token %', r.qr_token;
        END IF;
    END LOOP;
    RAISE NOTICE '[1] PASS qr_token_fp = fp(token)';
END $t$;

-- [2] fp goes NULL when the token is nulled (generated column tracks)
DO $t$
DECLARE v_id UUID; v_fp TEXT;
BEGIN
    SELECT id INTO v_id FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    UPDATE public.ticket SET qr_token = NULL WHERE id = v_id;
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE id = v_id;
    IF v_fp IS NOT NULL THEN RAISE EXCEPTION '[2] FAIL: fp survived token null'; END IF;
    -- restore a live token for later assertions
    UPDATE public.ticket SET qr_token = gen_random_uuid() WHERE id = v_id;
    RAISE NOTICE '[2] PASS fp tracks token nulling';
END $t$;

-- [3] the fp index exists (sync-by-hash lookup path)
DO $t$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_indexes
                    WHERE tablename = 'ticket' AND indexname = 'ticket_qr_token_fp_idx') THEN
        RAISE EXCEPTION '[3] FAIL: ticket_qr_token_fp_idx missing';
    END IF;
    RAISE NOTICE '[3] PASS fp index present';
END $t$;

ROLLBACK;
```

Note: if the `person`/`gathering`/`gathering_tier`/`ticket` INSERTs above fail on a NOT-NULL column this fixture doesn't set, read the table definition (`\d+ public.ticket`) and extend the INSERT with that column's minimal value — the fixture mirrors `s012_offline_scanner_foundation.sql`, which is the reference for working fixtures.

- [ ] **Step 2: Run to verify it fails**

```bash
psql "$DB_URL" -f supabase/tests/s090_scanner_offline_robustness.sql
```
Expected: FAIL — `column "qr_token_fp" does not exist`.

- [ ] **Step 3: Write the migration**

Create `supabase/migrations/20260727110000_ticket_qr_token_fp.sql`:

```sql
-- Migration: ticket_qr_token_fp
-- Spec: 2026-07-27-scanner-pro-offline-robustness §4 (sync-by-hash).
-- Offline manifest hashing contract: see ADR-023 (frozen) + Addendum A.
--
-- Sync-by-hash substrate: the ADR-023 fp of the LIVE qr_token, stored, so
-- sync_offline_scans v2 (20260727140000) can resolve a client-submitted hash
-- without the client ever persisting a raw token. Generated column (not a
-- trigger): the expression IS the ADR-023 §3 fp definition, no drift possible.
-- NULL token -> NULL fp (CHECKED_IN tickets are covered by redeemed_token_fp,
-- 20260703100000). Forward-only.

ALTER TABLE public.ticket
    ADD COLUMN qr_token_fp TEXT GENERATED ALWAYS AS (
        CASE WHEN qr_token IS NULL THEN NULL
             ELSE encode(extensions.digest(qr_token::text, 'sha256'), 'hex')
        END
    ) STORED;

COMMENT ON COLUMN public.ticket.qr_token_fp IS
    'ADR-023 §3 fp of the LIVE qr_token (Addendum A sync-by-hash). NULL when '
    'the token is NULL; redeemed tickets are matched via redeemed_token_fp.';

CREATE INDEX ticket_qr_token_fp_idx
    ON public.ticket (qr_token_fp)
    WHERE qr_token_fp IS NOT NULL;
```

- [ ] **Step 4: Apply + re-run the test**

```bash
psql "$DB_URL" -f supabase/migrations/20260727110000_ticket_qr_token_fp.sql
psql "$DB_URL" -f supabase/tests/s090_scanner_offline_robustness.sql
```
Expected: `[1] PASS`, `[2] PASS`, `[3] PASS`, then `ROLLBACK`.

- [ ] **Step 5: Commit (test + migration together — ADR-027 hook)**

```bash
git add supabase/migrations/20260727110000_ticket_qr_token_fp.sql supabase/tests/s090_scanner_offline_robustness.sql
git commit -m "feat(scanner): ticket.qr_token_fp generated column — sync-by-hash substrate (ADR-023 Addendum A)"
```

---

### Task 3: Admit-code foundation — ZUKA-KDF-1, mint trigger, backfill

**Files:**
- Create: `supabase/migrations/20260727120000_admit_code_foundation.sql`
- Modify: `supabase/tests/s090_scanner_offline_robustness.sql` (add assertions [4]–[9])

**Interfaces:**
- Consumes: nothing from Task 2 (independent columns).
- Produces:
  - `public._zuka_kdf1(p_code TEXT, p_salt BYTEA, p_iterations INT) RETURNS TEXT` — Addendum A2, internal (no client grants).
  - `public._mint_admit_code()` trigger fn + trigger `ticket_mint_admit_code` on `public.ticket`.
  - `gathering.admit_salt BYTEA`, `gathering.admit_kdf_iterations INT DEFAULT 10000`.
  - `ticket.admit_code TEXT` (8-char Crockford), `ticket.admit_key TEXT` (64-hex), unique index `ticket_admit_code_per_gathering_idx`.
  - Task 5 reads `ticket.admit_key`, `ticket.seats_per_unit`, `gathering.admit_salt`, `gathering.admit_kdf_iterations`.

- [ ] **Step 1: Add failing assertions [4]–[9] to the suite**

Append to `supabase/tests/s090_scanner_offline_robustness.sql` BEFORE the final `ROLLBACK;`:

```sql
-- [4] every ISSUED fixture ticket got an admit_code (trigger fired on INSERT)
DO $t$
DECLARE v_bad INT;
BEGIN
    SELECT count(*) INTO v_bad FROM public.ticket
     WHERE gathering_id = current_setting('s090.gathering')::uuid
       AND status = 'ISSUED' AND (admit_code IS NULL OR admit_key IS NULL);
    IF v_bad > 0 THEN RAISE EXCEPTION '[4] FAIL: % ISSUED tickets without admit code/key', v_bad; END IF;
    RAISE NOTICE '[4] PASS mint-on-insert';
END $t$;

-- [5] admit_code format: 8 chars, Crockford alphabet, uppercase
DO $t$
DECLARE v_bad INT;
BEGIN
    SELECT count(*) INTO v_bad FROM public.ticket
     WHERE admit_code IS NOT NULL
       AND admit_code !~ '^[0-9ABCDEFGHJKMNPQRSTVWXYZ]{8}$';
    IF v_bad > 0 THEN RAISE EXCEPTION '[5] FAIL: % malformed admit codes', v_bad; END IF;
    RAISE NOTICE '[5] PASS code format';
END $t$;

-- [6] admit_key = _zuka_kdf1(code, gathering salt, gathering iterations) — the
--     stored key matches an independent recomputation (contract stability)
DO $t$
DECLARE r RECORD; v_expect TEXT;
BEGIN
    FOR r IN SELECT t.admit_code, t.admit_key, g.admit_salt, g.admit_kdf_iterations
               FROM public.ticket t JOIN public.gathering g ON g.id = t.gathering_id
              WHERE t.gathering_id = current_setting('s090.gathering')::uuid
                AND t.admit_code IS NOT NULL LOOP
        v_expect := public._zuka_kdf1(r.admit_code, r.admit_salt, r.admit_kdf_iterations);
        IF v_expect IS DISTINCT FROM r.admit_key THEN
            RAISE EXCEPTION '[6] FAIL: stored admit_key does not recompute';
        END IF;
    END LOOP;
    RAISE NOTICE '[6] PASS KDF recompute';
END $t$;

-- [7] KDF properties: 64-hex output; sensitive to code, salt, AND iterations
DO $t$
DECLARE a TEXT; b TEXT; c TEXT; d TEXT;
BEGIN
    a := public._zuka_kdf1('ABCD2345', '\x00112233445566778899aabbccddeeff'::bytea, 1000);
    b := public._zuka_kdf1('ABCD2346', '\x00112233445566778899aabbccddeeff'::bytea, 1000);
    c := public._zuka_kdf1('ABCD2345', '\xff112233445566778899aabbccddeeff'::bytea, 1000);
    d := public._zuka_kdf1('ABCD2345', '\x00112233445566778899aabbccddeeff'::bytea, 1001);
    IF a !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION '[7] FAIL: output not 64-hex'; END IF;
    IF a = b OR a = c OR a = d THEN RAISE EXCEPTION '[7] FAIL: KDF not sensitive to an input'; END IF;
    RAISE NOTICE '[7] PASS KDF properties';
END $t$;

-- [8] uniqueness: forcing a duplicate code within one gathering is rejected
DO $t$
DECLARE v_g UUID := current_setting('s090.gathering')::uuid; v_code TEXT;
BEGIN
    SELECT admit_code INTO v_code FROM public.ticket
     WHERE gathering_id = v_g AND admit_code IS NOT NULL LIMIT 1;
    BEGIN
        UPDATE public.ticket SET admit_code = v_code
         WHERE gathering_id = v_g AND admit_code <> v_code
           AND id = (SELECT id FROM public.ticket
                      WHERE gathering_id = v_g AND admit_code <> v_code LIMIT 1);
        RAISE EXCEPTION '[8] FAIL: duplicate admit_code accepted';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE '[8] PASS per-gathering uniqueness enforced';
    END;
END $t$;

-- [9] _zuka_kdf1 and _mint_admit_code are NOT client-callable (internal helpers)
DO $t$
BEGIN
    IF has_function_privilege('anon', 'public._zuka_kdf1(text, bytea, int)', 'EXECUTE')
       OR has_function_privilege('authenticated', 'public._zuka_kdf1(text, bytea, int)', 'EXECUTE') THEN
        RAISE EXCEPTION '[9] FAIL: _zuka_kdf1 is client-executable';
    END IF;
    RAISE NOTICE '[9] PASS helper ACLs locked';
END $t$;
```

- [ ] **Step 2: Run to verify the new assertions fail**

```bash
psql "$DB_URL" -f supabase/tests/s090_scanner_offline_robustness.sql
```
Expected: FAIL at `[4]` — `column "admit_code" does not exist`.

- [ ] **Step 3: Write the migration**

Create `supabase/migrations/20260727120000_admit_code_foundation.sql`:

```sql
-- Migration: admit_code_foundation
-- Spec: 2026-07-27-scanner-pro-offline-robustness §5. Contract: ADR-023
-- Addendum A1/A2 (Crockford code, ZUKA-KDF-1 iterated-HMAC chain).
-- Offline manifest hashing contract: see ADR-023 (frozen) + Addendum A.
--
-- The human admission path: every ISSUED ticket carries an 8-char Crockford
-- admit code (speakable, SMS-able) + its slow-KDF key (what manifests ship —
-- a leaked manifest cannot be GPU-enumerated back to codes; spec V1).
-- Mint = ticket trigger at the ISSUED transition, so EVERY issuance site
-- (confirm_ticket_payment, claim_free_ticket, issue_pending_ticket, vendor
-- credential, future paths) is covered without editing any of them.
-- Forward-only.

-- ---------------------------------------------------------------------
-- 1 · Per-gathering KDF parameters
-- ---------------------------------------------------------------------
ALTER TABLE public.gathering
    ADD COLUMN admit_salt BYTEA NOT NULL DEFAULT extensions.gen_random_bytes(16);
ALTER TABLE public.gathering
    ADD COLUMN admit_kdf_iterations INT NOT NULL DEFAULT 10000
        CHECK (admit_kdf_iterations BETWEEN 1000 AND 200000);

COMMENT ON COLUMN public.gathering.admit_salt IS
    'ZUKA-KDF-1 salt (ADR-023 Addendum A2). Per gathering: admit codes are '
    'constant across manifests, so per-manifest salting adds nothing.';
COMMENT ON COLUMN public.gathering.admit_kdf_iterations IS
    'ZUKA-KDF-1 iteration count used for this gathering''s admit keys. '
    'Default 10000 (~100ms on a 2GB Android — security gate ratifies).';

-- ---------------------------------------------------------------------
-- 2 · Ticket columns + per-gathering uniqueness
-- ---------------------------------------------------------------------
ALTER TABLE public.ticket
    ADD COLUMN admit_code TEXT
        CHECK (admit_code IS NULL OR admit_code ~ '^[0-9ABCDEFGHJKMNPQRSTVWXYZ]{8}$');
ALTER TABLE public.ticket
    ADD COLUMN admit_key TEXT
        CHECK (admit_key IS NULL OR admit_key ~ '^[0-9a-f]{64}$');

COMMENT ON COLUMN public.ticket.admit_code IS
    'Addendum A1 human admission code (8-char Crockford, stored uppercase). '
    'Minted at ISSUED; unique per gathering; dies with the event. Display '
    'form ZK-XXXX-XXXX is client formatting.';
COMMENT ON COLUMN public.ticket.admit_key IS
    'ZUKA-KDF-1(admit_code, gathering.admit_salt, gathering.admit_kdf_iterations) '
    '— the key manifests ship (Addendum A2/A3). Derivable from admit_code; '
    'stored so manifest generation is O(1) per ticket.';

CREATE UNIQUE INDEX ticket_admit_code_per_gathering_idx
    ON public.ticket (gathering_id, admit_code)
    WHERE admit_code IS NOT NULL;

-- ---------------------------------------------------------------------
-- 3 · ZUKA-KDF-1 (Addendum A2). Internal helper — no client grants.
-- ---------------------------------------------------------------------
CREATE FUNCTION public._zuka_kdf1(
    p_code       TEXT,
    p_salt       BYTEA,
    p_iterations INT
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_pwd BYTEA := convert_to(upper(p_code), 'UTF8');
    v_u   BYTEA;
    v_i   INT;
BEGIN
    IF p_code IS NULL OR p_salt IS NULL OR p_iterations IS NULL OR p_iterations < 1 THEN
        RAISE EXCEPTION 'zuka_kdf1: invalid input' USING ERRCODE = 'check_violation';
    END IF;
    v_u := extensions.hmac(p_salt, v_pwd, 'sha256');   -- U1 = hmac(key=pwd, data=salt)
    FOR v_i IN 2..p_iterations LOOP
        v_u := extensions.hmac(v_u, v_pwd, 'sha256');  -- Ui = hmac(key=pwd, data=U(i-1))
    END LOOP;
    RETURN encode(v_u, 'hex');
END;
$function$;

REVOKE EXECUTE ON FUNCTION public._zuka_kdf1(TEXT, BYTEA, INT) FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION public._zuka_kdf1(TEXT, BYTEA, INT) IS
    'ADR-023 Addendum A2 iterated-HMAC-SHA256 chain (PBKDF2''s XOR accumulator '
    'is impractical in plpgsql). FROZEN contract — the Dart client reimplements '
    'this byte-for-byte. Changing it invalidates every deployed manual-entry path.';

-- ---------------------------------------------------------------------
-- 4 · Mint trigger — fires wherever a ticket becomes/is inserted ISSUED.
-- ---------------------------------------------------------------------
CREATE FUNCTION public._mint_admit_code()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    c_alphabet CONSTANT TEXT := '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    v_salt  BYTEA;
    v_iter  INT;
    v_raw   BYTEA;
    v_num   BIGINT;
    v_code  TEXT;
    v_i     INT;
    v_try   INT := 0;
BEGIN
    SELECT g.admit_salt, g.admit_kdf_iterations INTO v_salt, v_iter
      FROM public.gathering g WHERE g.id = NEW.gathering_id;
    IF NOT FOUND THEN
        RETURN NEW;   -- orphan ticket row (test fixture edge): mint nothing
    END IF;

    LOOP
        v_try := v_try + 1;
        v_raw := extensions.gen_random_bytes(5);              -- 40 bits
        v_num := (get_byte(v_raw,0)::bigint << 32) | (get_byte(v_raw,1)::bigint << 24)
               | (get_byte(v_raw,2)::bigint << 16) | (get_byte(v_raw,3)::bigint << 8)
               |  get_byte(v_raw,4)::bigint;
        v_code := '';
        FOR v_i IN REVERSE 7..0 LOOP
            v_code := v_code || substr(c_alphabet, (((v_num >> (v_i * 5)) & 31) + 1)::int, 1);
        END LOOP;
        EXIT WHEN NOT EXISTS (
            SELECT 1 FROM public.ticket t
             WHERE t.gathering_id = NEW.gathering_id AND t.admit_code = v_code
        );
        IF v_try >= 5 THEN
            -- 2^40 space vs thousands of codes: this is unreachable in practice.
            -- The unique index is the backstop for the residual race.
            RAISE EXCEPTION 'admit_code mint: could not find a free code after 5 tries'
                USING ERRCODE = 'check_violation';
        END IF;
    END LOOP;

    NEW.admit_code := v_code;
    NEW.admit_key  := public._zuka_kdf1(v_code, v_salt, v_iter);
    RETURN NEW;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public._mint_admit_code() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER ticket_mint_admit_code
    BEFORE INSERT OR UPDATE ON public.ticket
    FOR EACH ROW
    WHEN (NEW.status = 'ISSUED' AND NEW.admit_code IS NULL)
    EXECUTE FUNCTION public._mint_admit_code();

COMMENT ON TRIGGER ticket_mint_admit_code ON public.ticket IS
    'Addendum A1: mint admit_code + admit_key at the ISSUED transition, at '
    'every issuance site uniformly. ~100ms KDF cost lands on the issuance '
    'path (webhook/claim), never the scan hot path.';

-- ---------------------------------------------------------------------
-- 5 · Backfill: existing ISSUED tickets get codes (one-time, forward-only).
-- ---------------------------------------------------------------------
UPDATE public.ticket
   SET admit_code = NULL      -- no-op value change; fires the mint trigger
 WHERE status = 'ISSUED' AND admit_code IS NULL;
```

- [ ] **Step 4: Apply + run the suite**

```bash
psql "$DB_URL" -f supabase/migrations/20260727120000_admit_code_foundation.sql
psql "$DB_URL" -f supabase/tests/s090_scanner_offline_robustness.sql
```
Expected: `[1]`–`[9]` all PASS. If `[4]` fails because the backfill UPDATE was a true no-op (Postgres still fires BEFORE UPDATE triggers on no-op updates, so it should work): change step-5 of the migration to `SET version = version` instead and re-apply just that UPDATE manually, then fix the migration file to match what worked before committing.

- [ ] **Step 5: Measure mint cost (informs the security gate)**

```bash
psql "$DB_URL" -c "\timing on" -c "SELECT public._zuka_kdf1('ABCD2345', extensions.gen_random_bytes(16), 10000);"
```
Record the ms in the commit message. (Server-side cost; the ~100 ms 2 GB-Android target is ratified at the gate.)

- [ ] **Step 6: Commit**

```bash
git add supabase/migrations/20260727120000_admit_code_foundation.sql supabase/tests/s090_scanner_offline_robustness.sql
git commit -m "feat(scanner): admit codes — ZUKA-KDF-1 + mint trigger + backfill (ADR-023 Addendum A1/A2, KDF cost <measured>ms)"
```

---

### Task 4: admit-code exposure audit (RLS/grants)

**Files:**
- Modify: `supabase/tests/s090_scanner_offline_robustness.sql` (add assertions [10]–[11])
- Possibly create: `supabase/migrations/20260727123000_admit_code_grants.sql` (ONLY if step 1's audit shows a leak)

**Interfaces:**
- Consumes: `ticket.admit_code`, `ticket.admit_key` (Task 3).
- Produces: proven exposure posture — anon can never read admit columns; an authenticated non-owner cannot read another Person's admit_code.

- [ ] **Step 1: Audit the current ticket grants**

```bash
psql "$DB_URL" -c "
SELECT grantee, privilege_type, column_name
  FROM information_schema.column_privileges
 WHERE table_name = 'ticket' AND grantee IN ('anon','authenticated')
 ORDER BY grantee, column_name;"
psql "$DB_URL" -c "
SELECT grantee, privilege_type FROM information_schema.role_table_grants
 WHERE table_name = 'ticket' AND grantee IN ('anon','authenticated');"
psql "$DB_URL" -c "SELECT polname, polcmd, pg_get_expr(polqual, polrelid) FROM pg_policy WHERE polrelid = 'public.ticket'::regclass;"
```

Decision rule (from the spec §5 "owner + organiser only" and the auto-grant trap memory):
- If `anon` has any SELECT on `ticket` (table-wide or on the new columns): write `20260727123000_admit_code_grants.sql` containing `REVOKE SELECT (admit_code, admit_key) ON public.ticket FROM anon;` (column-scoped — never touch other columns' grants; see the RLS-policy-subquery memory for why table-wide changes break things).
- If `authenticated` grants are table-wide AND the ticket RLS SELECT policy is owner-or-organiser rows only: no migration needed — the row gate already scopes the audience to exactly the intended readers (owner + organiser), and `admit_key` is derivable from `admit_code` so same-audience exposure of both is acceptable. Record this reasoning in the test comment.

- [ ] **Step 2: Add the exposure assertions**

Append to the suite before `ROLLBACK;` (adjust the expected outcome per step 1's finding — the assertions below encode the REQUIRED posture either way):

```sql
-- [10] anon can never read admit columns (SET ROLE proof, not policy-reading)
DO $t$
DECLARE v_ok BOOLEAN := false;
BEGIN
    SET LOCAL ROLE anon;
    BEGIN
        PERFORM admit_code FROM public.ticket LIMIT 1;
        v_ok := true;      -- a permission error is the PASS path
    EXCEPTION WHEN insufficient_privilege THEN
        v_ok := false;
    END;
    RESET ROLE;
    -- If anon holds NO ticket grant at all the SELECT errors (pass). If anon
    -- holds a row-gated grant, the SELECT succeeds but must return 0 rows:
    IF v_ok THEN
        SET LOCAL ROLE anon;
        IF EXISTS (SELECT 1 FROM public.ticket WHERE admit_code IS NOT NULL) THEN
            RESET ROLE;
            RAISE EXCEPTION '[10] FAIL: anon can read admit_code rows';
        END IF;
        RESET ROLE;
    END IF;
    RAISE NOTICE '[10] PASS anon blind to admit codes';
END $t$;

-- [11] an authenticated NON-owner cannot read another person''s admit_code
DO $t$
DECLARE v_stranger UUID := gen_random_uuid();
BEGIN
    PERFORM set_config('request.jwt.claim.sub', v_stranger::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    SET LOCAL ROLE authenticated;
    IF EXISTS (SELECT 1 FROM public.ticket
                WHERE gathering_id = current_setting('s090.gathering')::uuid
                  AND admit_code IS NOT NULL) THEN
        RESET ROLE;
        RAISE EXCEPTION '[11] FAIL: a stranger reads another owner''s admit_code';
    END IF;
    RESET ROLE;
    RAISE NOTICE '[11] PASS stranger blind to admit codes';
END $t$;
```

- [ ] **Step 3: Run the suite; fix per the decision rule**

```bash
psql "$DB_URL" -f supabase/tests/s090_scanner_offline_robustness.sql
```
If `[10]`/`[11]` FAIL: create `20260727123000_admit_code_grants.sql` with the column-scoped REVOKE(s) that make them pass, apply, re-run.

- [ ] **Step 4: Commit**

```bash
git add supabase/tests/s090_scanner_offline_robustness.sql
git add supabase/migrations/20260727123000_admit_code_grants.sql 2>/dev/null || true
git commit -m "test(scanner): admit-code exposure posture — anon blind, non-owner blind (spec §5/§10-2)"
```

---

### Task 5: Manifest contract v2 — generate + download

**Files:**
- Create: `supabase/migrations/20260727130000_scanner_manifest_v2.sql`
- Modify: `supabase/tests/s090_scanner_offline_robustness.sql` (add assertions [12]–[15])

**Interfaces:**
- Consumes: `ticket.admit_key`, `ticket.seats_per_unit` (Task 3 / SB-1 Phase A), `gathering.admit_salt`, `gathering.admit_kdf_iterations`.
- Produces: `scanner_manifest.admit_keys TEXT[]`, `.seats INT[]`, `.kdf_salt TEXT`, `.kdf_iterations INT`, `.session_expires_at TIMESTAMPTZ`; `download_scanner_manifest(UUID, TEXT)` returning five extra columns (same arg signature — client repo updates in slice 3).

- [ ] **Step 1: Add failing assertions [12]–[15]**

Append to the suite before `ROLLBACK;`:

```sql
-- Fixture: an unscoped scanner session + manifest for the s090 gathering.
DO $fix$
DECLARE v_sid UUID; v_mid UUID;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', current_setting('s090.auth'), true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    v_sid := public.create_scanner_session(current_setting('s090.gathering')::uuid, '654321');
    v_mid := public.generate_scanner_manifest(current_setting('s090.gathering')::uuid, v_sid);
    PERFORM set_config('s090.session', v_sid::text, false);
    PERFORM set_config('s090.manifest', v_mid::text, false);
END $fix$;

-- [12] v2 arrays are index-aligned with ticket_hashes and carry real values
DO $t$
DECLARE m RECORD;
BEGIN
    SELECT ticket_hashes, admit_keys, seats, kdf_salt, kdf_iterations, session_expires_at
      INTO m FROM public.scanner_manifest
     WHERE id = current_setting('s090.manifest')::uuid;
    IF array_length(m.ticket_hashes,1) IS DISTINCT FROM array_length(m.admit_keys,1)
       OR array_length(m.ticket_hashes,1) IS DISTINCT FROM array_length(m.seats,1) THEN
        RAISE EXCEPTION '[12] FAIL: v2 arrays not aligned with ticket_hashes';
    END IF;
    IF m.kdf_salt !~ '^[0-9a-f]{32}$' OR m.kdf_iterations < 1000 THEN
        RAISE EXCEPTION '[12] FAIL: kdf params missing/malformed';
    END IF;
    RAISE NOTICE '[12] PASS manifest v2 shape';
END $t$;

-- [13] the table ticket''s manifest entry carries seats_per_unit = 8 and the
--      SAME index position holds its admit_key
DO $t$
DECLARE m RECORD; v_fp TEXT; v_key TEXT; v_idx INT;
BEGIN
    SELECT t.qr_token_fp, t.admit_key INTO v_fp, v_key
      FROM public.ticket t WHERE t.ticket_ref = 'S090-TABLE';
    SELECT ticket_hashes, admit_keys, seats INTO m
      FROM public.scanner_manifest WHERE id = current_setting('s090.manifest')::uuid;
    v_idx := array_position(m.ticket_hashes, v_fp);
    IF v_idx IS NULL THEN RAISE EXCEPTION '[13] FAIL: table ticket not in manifest'; END IF;
    IF m.seats[v_idx] <> 8 THEN RAISE EXCEPTION '[13] FAIL: seats[] misaligned'; END IF;
    IF m.admit_keys[v_idx] <> v_key THEN RAISE EXCEPTION '[13] FAIL: admit_keys[] misaligned'; END IF;
    RAISE NOTICE '[13] PASS index alignment';
END $t$;

-- [14] download_scanner_manifest returns the v2 fields on a valid PIN
DO $t$
DECLARE r RECORD;
BEGIN
    SELECT * INTO r FROM public.download_scanner_manifest(
        current_setting('s090.session')::uuid, '654321');
    IF r.admit_keys IS NULL OR r.seats IS NULL OR r.kdf_salt IS NULL
       OR r.kdf_iterations IS NULL THEN
        RAISE EXCEPTION '[14] FAIL: download missing v2 fields';
    END IF;
    RAISE NOTICE '[14] PASS download v2';
END $t$;

-- [15] download grants survived the DROP+recreate (auto-grant trap)
DO $t$
BEGIN
    IF NOT has_function_privilege('anon', 'public.download_scanner_manifest(uuid, text)', 'EXECUTE')
       OR NOT has_function_privilege('authenticated', 'public.download_scanner_manifest(uuid, text)', 'EXECUTE') THEN
        RAISE EXCEPTION '[15] FAIL: download grants lost';
    END IF;
    RAISE NOTICE '[15] PASS download ACL';
END $t$;
```

- [ ] **Step 2: Run to verify failure** (`[12]` fails: `column "admit_keys" does not exist`)

- [ ] **Step 3: Write the migration**

Create `supabase/migrations/20260727130000_scanner_manifest_v2.sql`. Contents:

**(a) Columns:**

```sql
-- Migration: scanner_manifest_v2
-- Contract: ADR-023 Addendum A3 (index-aligned admit_keys/seats + kdf params
-- + session_expires_at). Offline manifest hashing contract: see ADR-023
-- (frozen) + Addendum A. Spec: 2026-07-27 offline robustness §4/§5.
-- Forward-only.

ALTER TABLE public.scanner_manifest
    ADD COLUMN admit_keys         TEXT[] NOT NULL DEFAULT '{}',
    ADD COLUMN seats              INT[]  NOT NULL DEFAULT '{}',
    ADD COLUMN kdf_salt           TEXT,
    ADD COLUMN kdf_iterations     INT,
    ADD COLUMN session_expires_at TIMESTAMPTZ;

COMMENT ON COLUMN public.scanner_manifest.admit_keys IS
    'Addendum A3: ZUKA-KDF-1 admit-code keys, index-aligned with ticket_hashes '
    '('''' when a ticket has no code). Offline manual-entry authority.';
COMMENT ON COLUMN public.scanner_manifest.seats IS
    'Addendum A3: ticket.seats_per_unit snapshot, index-aligned with '
    'ticket_hashes — offline party admission.';
COMMENT ON COLUMN public.scanner_manifest.session_expires_at IS
    'Snapshot of scanner_session.expires_at at generation. Client hard-stop = '
    'LEAST(valid_until, session_expires_at) (spec §3, stolen-phone bound).';
```

**(b) `generate_scanner_manifest`:** `CREATE OR REPLACE` (same signature) the FULL current body from `supabase/migrations/20260719160000_scanner_authorized_kinds.sql:588-737` — copy it verbatim (it is the live definition; confirm with `psql "$DB_URL" -c "\sf public.generate_scanner_manifest"` and diff against the file first) — with EXACTLY these edits:

1. New DECLARE locals:
```sql
    v_admit_keys TEXT[] := '{}';
    v_seats      INT[]  := '{}';
    v_kdf_salt   TEXT;
    v_kdf_iter   INT;
    v_sess_exp   TIMESTAMPTZ;
```
2. Extend the gathering SELECT to also fetch the KDF params:
```sql
    SELECT organiser_id, max_capacity, encode(admit_salt, 'hex'), admit_kdf_iterations
      INTO v_organiser, v_capacity, v_kdf_salt, v_kdf_iter
      FROM public.gathering WHERE id = p_gathering_id;
```
3. Extend the session SELECT to also fetch expiry:
```sql
    SELECT gathering_id, authorized_kinds, expires_at
      INTO v_session_g, v_session_kinds, v_sess_exp
      FROM public.scanner_session WHERE id = p_scanner_session_id;
```
4. The token loop SELECT gains the two per-ticket fields and the loop body appends them (keep the kind predicate and everything else identical):
```sql
    FOR r IN
        SELECT t.qr_token::text AS tok,
               COALESCE(t.admit_key, '') AS akey,
               t.seats_per_unit AS seats
          FROM public.ticket t
         WHERE t.gathering_id = p_gathering_id
           AND t.status = 'ISSUED'
           AND t.qr_token IS NOT NULL
           AND (v_session_kinds IS NULL OR t.ticket_type = ANY(v_session_kinds))
    LOOP
        v_tok := r.tok;
        v_hashes     := array_append(v_hashes, encode(digest(v_tok, 'sha256'), 'hex'));
        v_admit_keys := array_append(v_admit_keys, r.akey);
        v_seats      := array_append(v_seats, r.seats);
        -- (Bloom inner loop unchanged)
```
5. The INSERT column list + VALUES + `ON CONFLICT … DO UPDATE SET` each gain the five new fields (`admit_keys`, `seats`, `kdf_salt`, `kdf_iterations`, `session_expires_at` ← `v_admit_keys, v_seats, v_kdf_salt, v_kdf_iter, v_sess_exp`, and `EXCLUDED.…` in the update arm).
6. After the function body, re-assert the existing grants verbatim:
```sql
REVOKE EXECUTE ON FUNCTION public.generate_scanner_manifest(UUID, UUID, INT, NUMERIC, INT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.generate_scanner_manifest(UUID, UUID, INT, NUMERIC, INT) TO authenticated;
```

**(c) `download_scanner_manifest`:** its RETURNS TABLE changes, so `CREATE OR REPLACE` is impossible — DROP + recreate + re-assert grants:

```sql
DROP FUNCTION public.download_scanner_manifest(UUID, TEXT);

CREATE FUNCTION public.download_scanner_manifest(
    p_session_id   UUID,
    p_operator_pin TEXT
)
RETURNS TABLE (
    manifest_id        UUID,
    gathering_id       UUID,
    bloom_filter       BYTEA,
    bloom_m            INT,
    bloom_k            INT,
    ticket_hashes      TEXT[],
    admit_keys         TEXT[],
    seats              INT[],
    kdf_salt           TEXT,
    kdf_iterations     INT,
    capacity_snapshot  INT,
    admitted_count     INT,
    generated_at       TIMESTAMPTZ,
    valid_until        TIMESTAMPTZ,
    session_expires_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
```
For the body: reproduce the CURRENT live body byte-for-byte (`psql "$DB_URL" -c "\sf public.download_scanner_manifest"` — it is the 20260704100002 pin-hardening version with the session-keyed `_pin_throttle_assert` + deny-by-return; do NOT rebuild from the older 20260703100002 body) with the ONLY change being the final `RETURN QUERY SELECT` gaining the new columns:
```sql
    RETURN QUERY
    SELECT m.id, m.gathering_id, m.bloom_filter, m.bloom_m, m.bloom_k,
           m.ticket_hashes, m.admit_keys, m.seats, m.kdf_salt, m.kdf_iterations,
           m.capacity_snapshot, m.admitted_count,
           m.generated_at, m.valid_until, m.session_expires_at
      FROM public.scanner_manifest m
     WHERE m.scanner_session_id = p_session_id;
```
Then re-assert:
```sql
REVOKE EXECUTE ON FUNCTION public.download_scanner_manifest(UUID, TEXT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.download_scanner_manifest(UUID, TEXT) TO anon, authenticated;
```

- [ ] **Step 4: Sweep signature references**

```bash
grep -rn "download_scanner_manifest" supabase/tests/ supabase/tests/fn_drift_guard.sh .github/ 2>/dev/null
```
The arg signature `(uuid, text)` is unchanged, so `has_function_privilege` checks keep working — but any drift-guard that pins the full `pg_get_functiondef` or the RETURNS shape must be refreshed. Update whatever the grep surfaces; if it surfaces nothing beyond the s012/s013 suites (which call the function and read named columns — unaffected by ADDED columns), note that in the commit message.

- [ ] **Step 5: Apply + run the suite** (expect [1]–[15] PASS)

```bash
psql "$DB_URL" -f supabase/migrations/20260727130000_scanner_manifest_v2.sql
psql "$DB_URL" -f supabase/tests/s090_scanner_offline_robustness.sql
psql "$DB_URL" -f supabase/tests/s012_offline_scanner_foundation.sql   # regression: v1 suite still green
psql "$DB_URL" -f supabase/tests/s013_offline_scanner_hardening.sql    # regression
```

- [ ] **Step 6: Commit**

```bash
git add supabase/migrations/20260727130000_scanner_manifest_v2.sql supabase/tests/s090_scanner_offline_robustness.sql
git commit -m "feat(scanner): manifest contract v2 — admit_keys/seats arrays + kdf params + session expiry (ADR-023 Addendum A3)"
```

---

### Task 6: `sync_offline_scans` v2 — sync-by-hash, journal idempotency, party accrual, wave-in/reversal

**Files:**
- Create: `supabase/migrations/20260727140000_sync_offline_scans_v2.sql`
- Modify: `supabase/tests/s090_scanner_offline_robustness.sql` (add assertions [16]–[23])

**Interfaces:**
- Consumes: `ticket.qr_token_fp` (Task 2), `ticket.seats_per_unit`/`admits_count` (SB-1 Phase A), Addendum A4 element contract (Task 1).
- Produces: `sync_offline_scans(UUID, TEXT, JSONB)` — signature UNCHANGED — honoring the A4 element contract; `offline_scan_log` journal columns; `sync_result` value `'RECORDED'`; event type `TicketPartiallyAdmitted` v1.

- [ ] **Step 1: Add failing assertions [16]–[23]**

Append to the suite before `ROLLBACK;`:

```sql
-- [16] sync-by-hash: a scan element carrying ONLY scan_hash admits (CONFIRMED)
DO $t$
DECLARE v_fp TEXT; r RECORD;
BEGIN
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp,
            'device_id', '11111111-1111-1111-1111-111111111111',
            'journal_seq', 1))) LIMIT 1;
    IF r.result::text <> 'CONFIRMED' THEN
        RAISE EXCEPTION '[16] FAIL: hash-only scan gave %', r.result;
    END IF;
    IF (SELECT status FROM public.ticket WHERE ticket_ref = 'S090-SINGLE') <> 'CHECKED_IN' THEN
        RAISE EXCEPTION '[16] FAIL: ticket not burned';
    END IF;
    RAISE NOTICE '[16] PASS sync-by-hash admit';
END $t$;

-- [17] journal idempotency: replaying (device_id, journal_seq) is DUPLICATE
--      with NO side effects (version unchanged)
DO $t$
DECLARE v_fp TEXT; v_ver_before INT; v_ver_after INT; r RECORD;
BEGIN
    SELECT redeemed_token_fp, version INTO v_fp, v_ver_before
      FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp,
            'device_id', '11111111-1111-1111-1111-111111111111',
            'journal_seq', 1))) LIMIT 1;
    SELECT version INTO v_ver_after FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    IF r.result::text <> 'DUPLICATE' OR v_ver_after <> v_ver_before THEN
        RAISE EXCEPTION '[17] FAIL: replay result % / version % -> %', r.result, v_ver_before, v_ver_after;
    END IF;
    RAISE NOTICE '[17] PASS journal replay idempotent';
END $t$;

-- [18] party accrual: 8-seat table admits 5 then 3; burns only at 8
DO $t$
DECLARE v_fp TEXT; v_status TEXT; v_admits INT; r RECORD;
BEGIN
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp, 'admitted_n', 5,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 2))) LIMIT 1;
    SELECT status, admits_count INTO v_status, v_admits
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    IF r.result::text <> 'CONFIRMED' OR v_status <> 'ISSUED' OR v_admits <> 5 THEN
        RAISE EXCEPTION '[18a] FAIL: partial gave %/%/%', r.result, v_status, v_admits;
    END IF;
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp, 'admitted_n', 3,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 3))) LIMIT 1;
    SELECT status, admits_count INTO v_status, v_admits
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    IF v_status <> 'CHECKED_IN' OR v_admits <> 8 THEN
        RAISE EXCEPTION '[18b] FAIL: close gave %/%', v_status, v_admits;
    END IF;
    -- partial emitted the audit event
    IF NOT EXISTS (SELECT 1 FROM public.domain_events
                    WHERE event_type = 'TicketPartiallyAdmitted') THEN
        RAISE EXCEPTION '[18c] FAIL: no TicketPartiallyAdmitted event';
    END IF;
    RAISE NOTICE '[18] PASS party accrual + burn-at-full';
END $t$;

-- [19] over-ask is clamped + surfaced, never blocked (spec §8 / ADR-023 §13
--      overrun posture): a fresh 4-seat table asked for 9 admits 4 and flags it
DO $t$
DECLARE v_fp TEXT; r RECORD; v_admits INT;
BEGIN
    INSERT INTO public.ticket (guid, ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'ZKA_TICKET_' || gen_random_uuid(), 'S090-TABLE4', gathering_id, owner_id,
           'ISSUED', 'table', 100000, gen_random_uuid(), now(), 4
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    -- regenerate so the manifest knows it (not strictly needed by sync, which
    -- reads the live ticket, but keeps the fixture honest)
    PERFORM set_config('request.jwt.claim.sub', current_setting('s090.auth'), true);
    PERFORM public.generate_scanner_manifest(
        current_setting('s090.gathering')::uuid, current_setting('s090.session')::uuid);
    SELECT qr_token_fp INTO v_fp FROM public.ticket WHERE ticket_ref = 'S090-TABLE4';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'scan_hash', v_fp, 'admitted_n', 9,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 4))) LIMIT 1;
    SELECT admits_count INTO v_admits FROM public.ticket WHERE ticket_ref = 'S090-TABLE4';
    IF r.result::text <> 'CONFIRMED' OR v_admits <> 4
       OR COALESCE((r.details->>'over_admission')::boolean, false) = false THEN
        RAISE EXCEPTION '[19] FAIL: over-ask gave % admits=% details=%', r.result, v_admits, r.details;
    END IF;
    RAISE NOTICE '[19] PASS over-ask clamped + surfaced';
END $t$;

-- [20] wave_in is RECORDED and touches no ticket
DO $t$
DECLARE r RECORD; v_burned_before INT; v_burned_after INT;
BEGIN
    SELECT count(*) INTO v_burned_before FROM public.ticket
     WHERE gathering_id = current_setting('s090.gathering')::uuid AND status = 'CHECKED_IN';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'event_kind', 'wave_in', 'admitted_n', 3,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 5))) LIMIT 1;
    SELECT count(*) INTO v_burned_after FROM public.ticket
     WHERE gathering_id = current_setting('s090.gathering')::uuid AND status = 'CHECKED_IN';
    IF r.result::text <> 'RECORDED' OR v_burned_after <> v_burned_before THEN
        RAISE EXCEPTION '[20] FAIL: wave_in gave % (burned % -> %)', r.result, v_burned_before, v_burned_after;
    END IF;
    RAISE NOTICE '[20] PASS wave_in recorded, no ticket touched';
END $t$;

-- [21] reversal is RECORDED, never auto-un-burns (ADR-014)
DO $t$
DECLARE r RECORD; v_status TEXT;
BEGIN
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object(
            'event_kind', 'reversal',
            'reversal_of_device', '11111111-1111-1111-1111-111111111111',
            'reversal_of_seq', 1,
            'device_id', '11111111-1111-1111-1111-111111111111', 'journal_seq', 6))) LIMIT 1;
    SELECT status INTO v_status FROM public.ticket WHERE ticket_ref = 'S090-SINGLE';
    IF r.result::text <> 'RECORDED' OR v_status <> 'CHECKED_IN' THEN
        RAISE EXCEPTION '[21] FAIL: reversal gave % status %', r.result, v_status;
    END IF;
    RAISE NOTICE '[21] PASS reversal recorded, burn stands (human resolves)';
END $t$;

-- [22] legacy element shape (bare qr_token, no device) still works end-to-end
DO $t$
DECLARE v_tok TEXT; r RECORD;
BEGIN
    INSERT INTO public.ticket (guid, ticket_ref, gathering_id, owner_id, status,
                               ticket_type, price_ugx, qr_token, issued_at, seats_per_unit)
    SELECT 'ZKA_TICKET_' || gen_random_uuid(), 'S090-LEGACY', gathering_id, owner_id,
           'ISSUED', 'standard', 10000, gen_random_uuid(), now(), 1
      FROM public.ticket WHERE ticket_ref = 'S090-TABLE';
    SELECT qr_token::text INTO v_tok FROM public.ticket WHERE ticket_ref = 'S090-LEGACY';
    SELECT * INTO r FROM public.sync_offline_scans(
        current_setting('s090.session')::uuid, '654321',
        jsonb_build_array(jsonb_build_object('qr_token', v_tok))) LIMIT 1;
    IF r.result::text <> 'CONFIRMED' THEN
        RAISE EXCEPTION '[22] FAIL: legacy element gave %', r.result;
    END IF;
    RAISE NOTICE '[22] PASS legacy element compatible';
END $t$;

-- [23] offline_scan_log journal columns persisted (device, seq, kind, sig seam)
DO $t$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.offline_scan_log
         WHERE device_id = '11111111-1111-1111-1111-111111111111'
           AND journal_seq = 5 AND event_kind = 'wave_in'
    ) THEN
        RAISE EXCEPTION '[23] FAIL: journal columns not persisted';
    END IF;
    RAISE NOTICE '[23] PASS journal persistence';
END $t$;
```

- [ ] **Step 2: Run to verify failure** (`[16]` fails — current sync ignores `scan_hash`, returns TOKEN_NOT_FOUND/malformed)

- [ ] **Step 3: Write the migration**

Create `supabase/migrations/20260727140000_sync_offline_scans_v2.sql`:

**(a) Enum + journal columns:**

```sql
-- Migration: sync_offline_scans_v2
-- Contract: ADR-023 Addendum A4 (sync-by-hash + journal events). Spec:
-- 2026-07-27 offline robustness §4/§8. Offline manifest hashing contract:
-- see ADR-023 (frozen) + Addendum A. SQL signature UNCHANGED (no grant /
-- drift blast radius); the JSONB element contract evolves compatibly.
-- Forward-only.

ALTER TYPE public.sync_result ADD VALUE IF NOT EXISTS 'RECORDED';

ALTER TABLE public.offline_scan_log
    ADD COLUMN device_id     UUID,
    ADD COLUMN journal_seq   BIGINT,
    ADD COLUMN event_kind    TEXT NOT NULL DEFAULT 'scan'
        CHECK (event_kind IN ('scan', 'wave_in', 'reversal')),
    ADD COLUMN admitted_n    INT  NOT NULL DEFAULT 1 CHECK (admitted_n >= 1),
    ADD COLUMN sig           TEXT,
    ADD COLUMN device_key_id UUID;

COMMENT ON COLUMN public.offline_scan_log.device_id IS
    'Addendum A4 journal identity. With journal_seq: the idempotency key.';
COMMENT ON COLUMN public.offline_scan_log.sig IS
    'S081 SEAM: Ed25519 signature over the journal line, stored UNVERIFIED '
    'until device-key registration lands (spec §6 — gossip stays advisory).';

CREATE UNIQUE INDEX offline_scan_log_journal_idx
    ON public.offline_scan_log (scanner_session_id, device_id, journal_seq)
    WHERE device_id IS NOT NULL AND journal_seq IS NOT NULL;

COMMENT ON COLUMN public.ticket.admits_count IS
    'Bodies actually admitted (1..seats_per_unit); NULL until any admission. '
    'Writers: sync_offline_scans v2 (offline accrual, 20260727140000) and '
    'check_in_bucket (SB-1 Phase B, online path — interlock, keep semantics aligned).';
```

**(b) `sync_offline_scans` v2 — `CREATE OR REPLACE`:** start from the FULL live body (verify with `psql "$DB_URL" -c "\sf public.sync_offline_scans"`; it is the S061 version at `supabase/migrations/20260719160000_scanner_authorized_kinds.sql:756-1005`) and apply EXACTLY these changes, keeping the PIN gate, throttle, clamp, kind scope, capacity logic, event inserts, and grants byte-identical:

1. New DECLARE locals:
```sql
    v_scan_hash  TEXT;
    v_kind       TEXT;
    v_device     UUID;
    v_seq        BIGINT;
    v_adm_n      INT;
    v_sig        TEXT;
    v_dkey       UUID;
    v_seats      INT;
    v_admits     INT;
    v_remaining  INT;
    v_new_admits INT;
    v_existing   public.sync_result;
    c_hash_re CONSTANT TEXT := '^[0-9a-f]{64}$';
```
2. At the TOP of the per-element loop (before the existing `v_token :=` line), parse the A4 fields and short-circuit replays and non-scan kinds:
```sql
        v_kind := COALESCE(v_scan->>'event_kind', 'scan');
        BEGIN v_device := NULLIF(v_scan->>'device_id','')::uuid;
        EXCEPTION WHEN data_exception THEN v_device := NULL; END;
        BEGIN v_seq := (v_scan->>'journal_seq')::bigint;
        EXCEPTION WHEN data_exception THEN v_seq := NULL; END;
        BEGIN v_adm_n := GREATEST(COALESCE((v_scan->>'admitted_n')::int, 1), 1);
        EXCEPTION WHEN data_exception THEN v_adm_n := 1; END;
        v_sig  := v_scan->>'sig';
        BEGIN v_dkey := NULLIF(v_scan->>'device_key_id','')::uuid;
        EXCEPTION WHEN data_exception THEN v_dkey := NULL; END;

        -- A4 idempotency: a replayed (device, seq) is DUPLICATE, zero effects.
        IF v_device IS NOT NULL AND v_seq IS NOT NULL THEN
            SELECT l.server_result INTO v_existing
              FROM public.offline_scan_log l
             WHERE l.scanner_session_id = p_session_id
               AND l.device_id = v_device AND l.journal_seq = v_seq;
            IF FOUND THEN
                qr_token := NULL;
                result   := 'DUPLICATE';
                details  := jsonb_build_object('replay', true,
                                               'original_result', v_existing);
                RETURN NEXT;
                CONTINUE;
            END IF;
        END IF;

        -- A4 non-scan journal events: record, touch nothing (ADR-014 — a
        -- reversal after a server burn is a human matter, surfaced not applied).
        IF v_kind <> 'scan' THEN
            v_result := 'RECORDED';
            v_details := CASE v_kind
                WHEN 'wave_in' THEN jsonb_build_object('wave_in', true, 'count', v_adm_n)
                ELSE jsonb_build_object('reversal', true,
                        'reversal_of_device', v_scan->>'reversal_of_device',
                        'reversal_of_seq',    v_scan->>'reversal_of_seq')
            END;
            INSERT INTO public.offline_scan_log (
                scanner_session_id, gathering_id, qr_token_fp, scanned_at,
                local_result, synced_at, server_result, conflict_details,
                device_id, journal_seq, event_kind, admitted_n, sig, device_key_id
            ) VALUES (
                p_session_id, v_gathering, NULL, v_now,
                COALESCE(v_scan->>'local_result',''), v_now, v_result, v_details,
                v_device, v_seq, v_kind, v_adm_n, v_sig, v_dkey
            );
            qr_token := NULL; result := v_result; details := v_details;
            RETURN NEXT;
            CONTINUE;
        END IF;
```
3. Replace the token-parsing block (`IF v_token IS NULL OR v_token !~ c_uuid_re THEN … ELSE v_uuid := …; v_fp := …`) with a dual-input resolver — `scan_hash` preferred, legacy `qr_token` still accepted:
```sql
        v_token     := v_scan->>'qr_token';
        v_scan_hash := lower(COALESCE(v_scan->>'scan_hash', ''));

        IF v_scan_hash ~ c_hash_re THEN
            v_fp := v_scan_hash;                     -- A4 sync-by-hash
        ELSIF v_token IS NOT NULL AND v_token ~ c_uuid_re THEN
            v_uuid := v_token::uuid;
            v_fp   := encode(digest(v_uuid::text, 'sha256'), 'hex');
        ELSE
            v_fp := NULL;
        END IF;

        IF v_fp IS NULL THEN
            v_result  := 'TOKEN_NOT_FOUND';
            v_details := jsonb_build_object('reason', 'malformed_token');
        ELSE
```
4. The live-ticket lookup switches from `t.qr_token = v_uuid` to the fp column (Task 2) and also fetches the party fields:
```sql
            SELECT t.id, t.status, t.owner_id, t.ticket_ref, t.expires_at,
                   t.seats_per_unit, COALESCE(t.admits_count, 0)
              INTO v_ticket_id, v_status, v_owner, v_ref, v_expires,
                   v_seats, v_admits
              FROM public.ticket t
             WHERE t.qr_token_fp = v_fp
               AND t.gathering_id = v_gathering
               AND (v_session_kinds IS NULL OR t.ticket_type = ANY(v_session_kinds))
               FOR UPDATE;
```
5. The `ELSIF v_status = 'ISSUED' THEN` CONFIRMED branch becomes the party-aware accrual (replacing the single UPDATE + keeping the two event INSERTs for the full-burn arm; the capacity-overrun detail merge stays):
```sql
                ELSIF v_status = 'ISSUED' THEN
                    v_remaining := v_seats - v_admits;
                    v_details   := NULL;
                    IF v_adm_n > v_remaining THEN
                        v_details := jsonb_build_object(
                            'over_admission', true,
                            'requested', v_adm_n, 'remaining', v_remaining,
                            'seats_per_unit', v_seats);
                        v_adm_n := v_remaining;   -- clamp; tolerated + surfaced
                    END IF;
                    v_new_admits := v_admits + v_adm_n;
                    v_result     := 'CONFIRMED';

                    IF v_new_admits >= v_seats THEN
                        -- full: burn exactly as before, admits_count closed
                        UPDATE public.ticket
                           SET status            = 'CHECKED_IN',
                               qr_token          = NULL,
                               redeemed_token_fp = v_fp,
                               redeemed_at       = v_scanned_at,
                               admits_count      = v_new_admits,
                               version           = version + 1
                         WHERE id = v_ticket_id;
                        -- (TicketCheckedIn + AttendanceSeedRecord INSERTs:
                        --  keep the existing two event inserts here verbatim)
                    ELSE
                        -- partial: accrue, token stays live for the trickle-in
                        UPDATE public.ticket
                           SET admits_count = v_new_admits,
                               version      = version + 1
                         WHERE id = v_ticket_id;
                        v_details := COALESCE(v_details, '{}'::jsonb) || jsonb_build_object(
                            'party', true, 'admits_count', v_new_admits,
                            'seats_per_unit', v_seats);
                        INSERT INTO public.domain_events (
                            aggregate_type, aggregate_id, event_type, event_version,
                            payload, metadata, recorded_by
                        ) VALUES (
                            'Ticket', v_ticket_id, 'TicketPartiallyAdmitted', 1,
                            jsonb_build_object(
                                'ticket_id', v_ticket_id, 'ticket_ref', v_ref,
                                'gathering_id', v_gathering, 'person_id', v_owner,
                                'admitted_n', v_adm_n, 'admits_count', v_new_admits,
                                'seats_per_unit', v_seats,
                                'checked_in_at', v_scanned_at,
                                'operator_session_id', p_session_id
                            ),
                            jsonb_build_object('source', 'rpc:sync_offline_scans',
                                               'version', 1, 'offline', true,
                                               'synced_at', v_now),
                            NULL
                        );
                    END IF;

                    IF v_new_admits >= v_seats THEN
                        v_admitted := v_admitted + 1;   -- ticket-count semantics unchanged
                        IF v_capacity IS NOT NULL AND v_admitted > v_capacity THEN
                            v_details := COALESCE(v_details, '{}'::jsonb) || jsonb_build_object(
                                'capacity_overrun', true,
                                'capacity_snapshot', v_capacity,
                                'admitted_count', v_admitted);
                        END IF;
                    END IF;
```
6. The final log INSERT gains the journal columns (all element kinds funnel here for `'scan'`):
```sql
        INSERT INTO public.offline_scan_log (
            scanner_session_id, gathering_id, qr_token_fp, scanned_at,
            local_result, synced_at, server_result, conflict_details,
            device_id, journal_seq, event_kind, admitted_n, sig, device_key_id
        ) VALUES (
            p_session_id, v_gathering, v_fp, v_scanned_at,
            v_local, v_now, v_result, v_details,
            v_device, v_seq, 'scan', v_adm_n, v_sig, v_dkey
        );
```
7. The output echo becomes `qr_token := COALESCE(v_token, v_scan_hash);` (client correlates by whatever it sent).
8. Re-assert grants verbatim at the end:
```sql
REVOKE EXECUTE ON FUNCTION public.sync_offline_scans(UUID, TEXT, JSONB) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.sync_offline_scans(UUID, TEXT, JSONB) TO anon, authenticated;
```

- [ ] **Step 4: Apply + run all scanner suites**

```bash
psql "$DB_URL" -f supabase/migrations/20260727140000_sync_offline_scans_v2.sql
psql "$DB_URL" -f supabase/tests/s090_scanner_offline_robustness.sql   # [1]–[23] PASS
psql "$DB_URL" -f supabase/tests/s012_offline_scanner_foundation.sql   # regression
psql "$DB_URL" -f supabase/tests/s013_offline_scanner_hardening.sql    # regression
psql "$DB_URL" -f supabase/tests/s006_scanner_checkin.sql              # regression
```
The s012 suite exercises the LEGACY element shape throughout — it green-lighting is the backward-compatibility proof.

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20260727140000_sync_offline_scans_v2.sql supabase/tests/s090_scanner_offline_robustness.sql
git commit -m "feat(scanner): sync_offline_scans v2 — sync-by-hash, journal idempotency, party accrual, wave-in/reversal RECORDED (ADR-023 Addendum A4)"
```

---

### Task 7: Concurrency proof — parallel party accrual

**Files:**
- Create: `supabase/tests/s018_concurrency/s090_party_accrual_race.sh` (+ its per-session .sql files, following the directory's existing harness pattern)
- Modify: `supabase/tests/s018_concurrency/run_all.sh` (register the new harness in the EXPLICIT array — it is not a glob; unregistered = silently skipped)

**Interfaces:**
- Consumes: `sync_offline_scans` v2 (Task 6).
- Proves: two sessions partial-admitting the SAME table ticket concurrently serialise on the `FOR UPDATE` row lock — final `admits_count` is exactly the sum (clamped at `seats_per_unit`), never a lost update; and the same `(device, seq)` submitted by two racing batches produces exactly ONE effect.

- [ ] **Step 1: Read the existing harness pattern**

```bash
ls supabase/tests/s018_concurrency/
cat supabase/tests/s018_concurrency/run_all.sh
```
Pick the simplest existing two-psql harness as the template (barrier via the harness's established mechanism — do not invent a new one).

- [ ] **Step 2: Build the race**

Scenario A (accrual race): fixture = one gathering + scanner session (PIN `654321`) + one ISSUED ticket `seats_per_unit = 8`, `qr_token_fp` known. Session 1 syncs `{scan_hash, admitted_n: 5, device_id: <D1>, journal_seq: 1}`; session 2 concurrently syncs `{scan_hash, admitted_n: 3, device_id: <D2>, journal_seq: 1}`. Assert after both commit: `admits_count = 8`, `status = 'CHECKED_IN'`, exactly one of the two result sets carries the burn (the other was the accrual), and NO over-admission flag (5+3 = 8 exactly).

Scenario B (idempotency race): both sessions submit the IDENTICAL element `{scan_hash, admitted_n: 2, device_id: <D1>, journal_seq: 7}` concurrently. Assert: `admits_count` increased by exactly 2 (not 4); one result CONFIRMED, the other DUPLICATE **or** a unique-violation-absorbing retry per the harness's convention — if the unique index abort kills the second batch instead, that is a FINDING to fix in Task 6 (catch `unique_violation` around the log INSERT and convert to the DUPLICATE result) — record which behavior you observed.

- [ ] **Step 3: Register + run**

Add the new harness to the `run_all.sh` array, then:
```bash
bash supabase/tests/s018_concurrency/s090_party_accrual_race.sh
bash supabase/tests/s018_concurrency/run_all.sh
```
Expected: both scenarios PASS (fix Task 6 per Scenario B's finding if needed, re-run).

- [ ] **Step 4: Commit**

```bash
git add supabase/tests/s018_concurrency/
git commit -m "test(scanner): two-psql party-accrual + journal-idempotency race proofs (registered in run_all.sh)"
```

---

### Task 8: Full verification + handoff notes

**Files:** none new

- [ ] **Step 1: Full test sweep (non-destructive — no db reset)**

```bash
bash supabase/tests/run_all_tests.sh 2>&1 | tail -30
```
Expected: every suite PASS including `s090_*`. If any pre-existing suite regressed, fix before proceeding — do not rationalise.

- [ ] **Step 2: ACL sweep for every new function**

```bash
psql "$DB_URL" -c "
SELECT p.proname,
       has_function_privilege('anon', p.oid, 'EXECUTE')          AS anon,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN ('_zuka_kdf1', '_mint_admit_code',
                     'generate_scanner_manifest', 'download_scanner_manifest',
                     'sync_offline_scans');"
```
Expected: `_zuka_kdf1` f/f · `_mint_admit_code` f/f · `generate` f/t · `download` t/t · `sync` t/t.

- [ ] **Step 3: Record the gate agenda state**

The following are NOT closed by this plan and go to the gates:
- **Security gate (spec §10):** KDF cost ratification (Task 3's measured ms), ZUKA-KDF-1-instead-of-PBKDF2 deviation, admit-code exposure posture (Task 4 finding), at-rest posture vs Living Doc §10.5 (sync-by-hash sufficiency), Addendum A ratification (Task 1 is PROPOSED until then).
- **SB-1 interlock:** `admits_count` now has two writers (comment updated in Task 6); `check_in_bucket` Phase B must keep the burn-at-full semantics aligned.
- **CI truth:** clean-apply (CI / hosted staging `db push`) is the only grant/migration-order oracle — local `psql -f` application does not prove a fresh-database apply. Confirm CI green after push.

- [ ] **Step 4: Done check**

All s090 assertions pass · all regressions green · concurrency proofs pass · every commit contains its migration+test pair · no `db reset` was run · gate agenda recorded.

---

## Self-Review Notes (performed at authoring)

- **Spec coverage (slices 1–2):** ADR-023 addendum → Task 1; admit_code mint + backfill + RLS → Tasks 3–4; manifest v2 → Task 5; sync party accrual + journal idempotency + wave-in/reversal + signature seam → Task 6; s018 proof → Task 7. Realtime gossip, client engine, USB, manual-entry UI = slices 3–5 (own plans).
- **Deviation recorded:** spec §5 says "PBKDF2"; the implemented KDF is the iterated-HMAC chain (ZUKA-KDF-1) because plpgsql has no bytea XOR — documented in Addendum A2 and flagged to the security gate. Same sequential-work property; Dart-reproducible.
- **Type consistency:** `_zuka_kdf1(TEXT, BYTEA, INT)` used identically in Tasks 3 (mint/tests) and 5 (manifest copies stored keys — no re-derivation); fp regex/`qr_token_fp` names match Tasks 2/6; `654321` PIN and `s090.*` config keys consistent across fixtures.
- **Known fixture risk:** the Task 2 fixture INSERT column lists are derived from migration reading, not a live `\d+` — the step includes the fix-forward instruction if a NOT-NULL column is missed.
