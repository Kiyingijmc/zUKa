---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S012"
date:          "2026-07-03"
slug:          "offline-scanner-foundation"
parent_session: "S011"
status:        "DONE"
task_domain:   "offline_sync"
touches_money: false
touches_trust_or_identity: false
drl_impact:    "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S012 · 2026-07-03 · "offline-scanner-foundation"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S011**, per a founder redirect
> away from vendor Session B (2026-07-03) — Scanner Pro / offline capability
> was identified as a CRITICAL operational blocker (Kampala connectivity
> reality) ahead of continuing the vendor marketplace sequence.

---

## ⚠️ SCANNER PRO ANALYSIS — READ FIRST

**CRITICAL:** Before writing any code this session, read:
- `docs/fable-analysis/08_scanner_pro_deep_analysis.md` — the full
  specification for this session, already designed. **Do not re-run the
  design pass** — this document reconciled the Bible spec (Vol 14 Ch 6-8)
  against the actual current schema (`scanner_session`, `check_in_ticket`)
  and produced a phased roadmap. This session builds Phase 1 only (§4/§10).
- `docs/fable-analysis/02_qr_code_deep_analysis.md` — QR security findings;
  this session's Prerequisite (QR rotation) comes from here.
- `docs/fable-analysis/07_patches_and_improvements.md` Finding C2 — the
  exact SQL for the QR rotation fix.

| Finding | Severity | Impact on S012 |
|---------|----------|-----------------|
| O1: No offline manifest | **CRITICAL** | Main scope — `scanner_manifest` + Bloom filter |
| O2: No offline scan queue | **CRITICAL** | Main scope — `offline_scan_log` + `sync_offline_scans()` |
| C2: QR token never rotates | **HIGH** | **This session's Prerequisite** (doc 08 §10: "the manifest must contain post-rotation tokens, not stale ones") |
| O3/O4: Gate/time binding | MEDIUM | Explicitly OUT of scope — Phase 3 (a future S013) |
| O5/O8: Staff hierarchy + override | MEDIUM | Explicitly OUT of scope — Phase 3 |
| O6: Heartbeat | LOW | Explicitly OUT of scope — Phase 3 |
| O7: PIN vs JWT | LOW | Explicitly OUT of scope — Phase 4, PIN is fine for MVP |

**These findings have Bible-level authority.** Any deviation requires an ADR.

**Why QR rotation is folded in here, not left deferred:** S011's own Fable
Five annotation scoped QR rotation to "vendor Session B" (because Session B
is the session that next touches `check_in_ticket()`). The founder's
redirect means S012 — not vendor Session B — is now the next session to
touch `check_in_ticket()` (for the offline check-in extension) and
`confirm_ticket_payment()` is the other half of the rotation pair. Doc 08
§10 independently names QR rotation as *this* session's prerequisite for an
unrelated reason: a Bloom filter manifest generated from stale (pre-scan)
`qr_token` values would validate screenshotted/leaked tokens offline just as
well as live ones, defeating the rotation fix's whole purpose. Both reasons
point the same direction — do the rotation first, then build the manifest
from post-rotation tokens.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines (Africa-first:
   2GB-RAM Android on 3G, offline + SMS fallback are first-class — this
   session **is** that red line, not just subject to it).
2. `CLAUDE.md` — the operating contract. Note the `offline_sync` domain
   routing: `careful` gate, `zuka-backend.md` leads.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. **`docs/fable-analysis/08_scanner_pro_deep_analysis.md`** — the
   specification for this session, in full. Already designed and phased;
   do not re-derive it. Read §2 (current implementation gap analysis) and
   §7 (Bloom filter technical spec) closely — they contain the actual SQL
   shapes this session builds from.
5. `docs/fable-analysis/02_qr_code_deep_analysis.md` and
   `docs/fable-analysis/07_patches_and_improvements.md` Finding C2 — the
   Prerequisite's exact spec.
6. `docs/architecture/bible-v4/14_Ticketing_Commerce.md` Ch 4 (QR Token
   Architecture), Ch 6 (Scanner Session Binding), Ch 7 (Matching Engine),
   Ch 8 (Offline Capability) — read these, not just the Fable Five summary
   of them; the analysis cites them but doesn't reproduce them in full.
7. `docs/architecture/ADR-022.md` — if this session's RLS design for the
   two new tables (`scanner_manifest`, `offline_scan_log`) turns out to
   need cross-table visibility checks, consult this before writing a
   naive mutually-recursive policy.

Confirm in one line that you've loaded these and state ZUKA's identity in
your own words, so we both know context is live. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

### 1a · Location and repo state
```bash
pwd
git rev-parse --show-toplevel    # must be ~/zuka
git remote -v                    # must NOT be migmatNails/zukabible
ls SOUL.md CLAUDE.md supabase/config.toml >/dev/null 2>&1 && echo "structure OK"
supabase --version
git log --oneline -5             # confirm S011's three commits are the tip
```

### 1b · Local Supabase stack
```bash
SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go supabase status 2>/dev/null || echo "not started"
```
> **WSL2 watch-out (S002–S011):** `supabase start` requires
> `--ignore-health-check` and `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go`.
> Apply migrations via psql directly — `supabase db push`/`diff` are not
> reliably usable on this machine.

### 1c · Verify S011 is applied
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "\d gathering" | grep grace_window_minutes
# Expected: grace_window_minutes column present

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT proname FROM pg_proc WHERE proname IN ('get_vendor_company','create_vendor_company','create_vendor_team');"
# Expected: all three present

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT proargtypes::regtype[] FROM pg_proc WHERE proname='create_gathering';"
# Sanity-check: should show 7 args now (p_ends_at added in S011's fix), not 6
```

### 1d · Current QR/scanner schema (read before writing the Prerequisite)
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -c "\d ticket" | grep qr_token
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -c "\d scanner_session"
```
Confirm `ticket.qr_token` is `UUID` (not yet the 256-bit TEXT upgrade — that's
Fable Five Finding M1, MEDIUM, explicitly out of scope this session too).

### 1e · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S011-2026-07-02-vendor-marketplace-foundation.md \
  && echo "sessions OK"
```

Report the preflight table. Only on all-pass (or founder's explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Offline Scanner Mode, Phase 1 — QR Token Rotation
(Prerequisite) + Offline Manifest/Sync Foundation (Main scope), per
`docs/fable-analysis/08_scanner_pro_deep_analysis.md` §4 Phase 1 / §10.

**Why it matters / what it unblocks:** Kampala venues regularly lose
connectivity at peak hours (MTN/Airtel congestion, WiFi overload, power
outages affecting cell towers — doc 08 §5). Without offline capability, the
first network hiccup at the first real event means attendees cannot enter.
This is rated CRITICAL (operational), not a nice-to-have, and the founder
explicitly prioritized it ahead of continuing the vendor marketplace
sequence (2026-07-03).

**Exact scope (what "doing this task" means):**

1. **PREREQUISITE — QR Token Rotation (Finding C2, HIGH):**
   - In `confirm_ticket_payment()`: add `qr_token = gen_random_uuid()` to
     the `ISSUED` transition `UPDATE` statement (rotates on payment
     confirmation — the token a fresh screenshot would leak becomes
     invalid the moment the real ticket is used).
   - In `check_in_ticket()`: add `qr_token = NULL` to the `CHECKED_IN`
     transition `UPDATE` statement (Vol 14 Ch4: a checked-in ticket has no
     live token to clone).
   - This is a deliberate, in-scope touch of both functions — unlike S011,
     which was explicitly forbidden from touching them. State the
     `version` bump and event-payload implications of the edit; do not
     silently change unrelated behavior in either function.
   - One migration.

2. **MAIN SCOPE — Offline Foundation (Findings O1+O2, CRITICAL), per doc 08
   §4 Phase 1 table:**
   ```
   scanner_manifest table       Bloom filter storage, capacity snapshot,
                                 valid_until (doc 08 §3A)
   generate_scanner_manifest()  Build the Bloom filter from ISSUED tickets
                                 for a gathering (doc 08 §7 has the exact
                                 bit-array math and a reference plpgsql
                                 implementation — read it, don't reinvent
                                 the hashing scheme)
   download_scanner_manifest()  RETURNS the manifest for client caching
                                 (doc 08 §3B)
   offline_scan_log table       Audit trail for offline scans, sync status
                                 (doc 08 §3C)
   sync_offline_scans()         Reconciles queued offline scans on
                                 reconnect; returns per-scan CONFIRMED /
                                 ALREADY_IN / DUPLICATE / INVALID_STATE /
                                 TOKEN_NOT_FOUND (doc 08 §8 has the exact
                                 enum and conflict-resolution table)
   ```
   Capacity-overrun policy (doc 08 §3D): offline admission that exceeds
   the cached capacity snapshot is **tolerated, not blocked** — this is an
   explicit Bible trade-off ("tolerated over false denials"), not a bug to
   fix. `sync_offline_scans()` reconciles the true count on sync; it does
   not retroactively revoke admissions (ADR-014: revocation is human).

3. **Tests proving the Bloom filter math is correct** (doc 08 §7's size
   table: n=1000, p=0.001 → ~1,797 bytes, k≈10 hash functions) — not just
   that the function runs, but that the actual false-positive-rate math
   holds for at least one concrete n/p pair.

**Explicitly OUT of scope this session:**
- **Flutter/client implementation** (doc 08 Phase 2) — connectivity
  detection, local Bloom filter validation in Dart, encrypted SQLite queue,
  offline UI states. This is backend-only; the client consumes what this
  session produces in a separate Flutter session.
- **Phase 3** (gate_id/time binding on `scanner_session`, `operator_role`
  + `supervisor_override()`, heartbeat) — doc 08 explicitly phases this
  after Phase 1; a future S013 (or later), not this session.
- **Phase 4** (JWT session tokens, RS256) — doc 08 explicitly says PIN is
  acceptable for MVP; JWT is a scale-stage migration target.
- **QR entropy upgrade** (Fable Five Finding M1 — UUID → 256-bit TEXT) —
  MEDIUM, pre-scale, not this session.
- **Vendor Session B** (`ticket.ticket_type`/`provenance_origin` CHECK
  updates, `check_in_ticket()` vendor branch) — resequenced after S012 by
  the founder's redirect, not cancelled. Do NOT pull vendor-domain changes
  into this session; the QR rotation touch to `check_in_ticket()` in item 1
  above is unrelated to the vendor branch and must not be conflated with it.
- Any UI/design work (`zuka-designer`'s lane, a separate session).

**Relevant Bible volume(s) / ADRs:** `docs/architecture/bible-v4/14_Ticketing_Commerce.md`
Ch 4/6/7/8 · `docs/fable-analysis/08_scanner_pro_deep_analysis.md` (the
specification) · `docs/fable-analysis/02_qr_code_deep_analysis.md` and
`07_patches_and_improvements.md` Finding C2 (Prerequisite) · ADR-014
(human-only revocation — governs capacity-overrun handling) · ADR-015
(append-only events) · ADR-016 (Supabase-first, modular monolith) ·
ADR-022 (if cross-table RLS recursion comes up for the two new tables).

> Scope discipline: if you discover the task needs work you didn't expect, do
> NOT silently expand. Finish the defined scope, and record the discovered
> work as a candidate for a future session (it goes in the next-session
> prompt, §6). One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **Research before building.** Read the actual current schema (`\d ticket`,
  `\d scanner_session`, the live `confirm_ticket_payment()` and
  `check_in_ticket()` function bodies via `\sf`) before writing migrations —
  do not assume doc 08's description of "current state" is still 100%
  accurate without checking (it was written 2026-07-02, one day before S011
  landed the `ends_at` prerequisite — unrelated to scanner, but confirms the
  general discipline of re-verifying).
- **Honour the locked stack** (Supabase-first; the Bloom filter is pure
  Postgres `BIT VARYING` + `hashtext()`, no new dependency — doc 08 §7
  already designed it this way; do not reach for a Postgres extension or
  external library without an ADR).
- **Honour the constitutional rules:** forward-only migrations, RLS as the
  access-control mechanism, the three MVP proofs (don't regress them —
  re-run the S006-S011 non-regression suites at the end, including S011's
  own suite which now exercises `create_gathering()`'s `p_ends_at` param
  and `get_vendor_company()` — both must stay green), Africa-first
  (this session's entire purpose).
- **S005/S006 lesson:** any new `SECURITY DEFINER` function needs an
  explicit grant decision stated, not assumed — `REVOKE`/`GRANT` explicitly,
  verify via `has_function_privilege`.
- **S007 lesson:** inside `SECURITY DEFINER`, `current_user` is the function
  owner, never the caller — use `auth.uid()` for identity where the caller's
  identity matters (note: `check_in_ticket()` is anon-callable via PIN, not
  `auth.uid()`-bound — don't introduce an auth requirement that breaks the
  contextual-blind scanner posture, Vol 14 Ch 6).
- **S008 lesson:** if a `RETURNS TABLE` column name is also referenced
  inside a `CASE`/expression in the function body, qualify it through a
  wrapping subquery.
- **S011 lesson:** before adding a `NOT NULL` or otherwise tightening an
  existing column/function signature, grep for every existing caller (RPCs,
  other migrations, test fixtures) — S011 shipped a schema change that
  silently broke `create_gathering()` until `zuka-reviewer` caught it.
  `qr_token` going from a live UUID to `NULL` on check-in is exactly this
  kind of change — grep for every place that reads `ticket.qr_token` (the
  scanner path, any future manifest-regeneration path) before assuming
  nothing downstream depends on it staying non-null post-check-in.
- **S011 lesson (RLS):** if `scanner_manifest` or `offline_scan_log`'s RLS
  ends up needing to check visibility through another RLS-enabled table
  (e.g. "can this scanner session's operator see this manifest"), consult
  ADR-022 before writing the policy — don't rediscover the recursion error.
- **Actually invoke the named subagents.** This session touches the QR
  security surface (Crown Jewel, per `zuka-security`'s own Crown Jewel
  priority ranking) and introduces two new tables — use `zuka-backend`
  (leads, per the `offline_sync` domain routing), `zuka-security` (QR
  rotation + manifest data exposure — a Bloom filter is a compact encoding
  of every valid ticket for an event; treat it as sensitive, not public),
  `zuka-reviewer` (architecture audit), and `zuka-tester` (Bloom filter math
  correctness, sync conflict-resolution correctness).
- **Own uncertainty.** If the Bloom filter parameters, the manifest's RLS
  shape, or the sync conflict-resolution edge cases feel ambiguous, say so
  and state your reasoning for the call you make.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] `confirm_ticket_payment()` rotates `qr_token` to a fresh value on the
      `ISSUED` transition; `check_in_ticket()` sets `qr_token = NULL` on the
      `CHECKED_IN` transition — both verified by a live before/after test,
      not just by reading the diff.
- [ ] `scanner_manifest` table exists; `generate_scanner_manifest()`
      produces a Bloom filter whose size/false-positive-rate matches doc
      08 §7's math for at least one concrete n/p case, proven by test, not
      assumed from the formula alone.
- [ ] `download_scanner_manifest()` returns the manifest in a shape a
      client could actually cache and use (bloom filter bytes + k + hash
      set + capacity + validity window).
- [ ] `offline_scan_log` table exists; `sync_offline_scans()` correctly
      resolves all five conflict cases from doc 08 §8 (CONFIRMED,
      ALREADY_IN, DUPLICATE, INVALID_STATE, TOKEN_NOT_FOUND) — each proven
      by a dedicated test case, not just the happy path.
- [ ] Capacity-overrun-tolerated behavior is proven: an offline admission
      that would exceed the cached snapshot succeeds, not fails, and is
      surfaced (not silently dropped) for organiser visibility.
- [ ] Verification suite (`supabase/tests/s012_*.sql`) proves all of the
      above; RAISE EXCEPTION on failure (hard-fail), matching the S010+
      convention.
- [ ] All prior suites (S006-S011) still pass — non-regression, including
      S011's own suite (which now depends on `create_gathering()`'s
      `p_ends_at` param and `get_vendor_company()`'s column-masking).
- [ ] `zuka-backend`, `zuka-security`, `zuka-reviewer`, `zuka-tester`
      reviews actually run — verdicts recorded, not skipped.
- [ ] Code/docs changed are committed with a clear message (forward-only).
- [ ] No out-of-scope files modified (Phase 3/4 scanner fields, vendor
      Session B's `ticket_type`/`provenance_origin` CHECK, any Flutter
      code — verified with a diff/grep, not assumed).
- [ ] No locked-stack drift introduced; no secrets committed.

Present this checklist filled in. **Do not claim done with unchecked boxes.**

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

After you believe the task is done:
1. Show the completed Definition-of-Done checklist.
2. Give a 4–6 line summary: what changed, where, and any caveat.
3. **Ask the founder to confirm conclusion explicitly.** Wait for "confirmed"
   (or "blocked" / "more work"). Do not write the next-session prompt until
   confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after founder confirms)

1. Set this file's `status:` to `DONE` (or `BLOCKED`); it's already saved at
   `docs/sessions/archive/S012-2026-07-03-offline-scanner-foundation.md`.
2. Append the S012 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S013**: the natural next
   step is either doc 08's Phase 3 (gate/role/heartbeat enhancements) or
   resuming vendor Session B — check with the founder which priority holds,
   don't assume. Doc 08 §9 has its own priority ordering (Phase 3 items are
   "before multi-gate events," not immediately CRITICAL) if a default is
   needed.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S012 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S013 — "<slug>" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S013 must know>
Fable refs: docs/fable-analysis/08_scanner_pro_deep_analysis.md (Phase 1 built this session; Phase 3/4 remain)
```

Then stop. Do not begin S013 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*

---
---

## SESSION RESULT — FOUNDER WAIVER (recorded 2026-07-03, per §4a)

> This block is the honest record of a **deliberate, founder-approved deferral**.
> It is not a silent skip. It exists so R013's review, and S013's build, inherit
> the gap with full context.

### Waiver W-S012-1 — Unmetered PIN brute-force on anon manifest endpoints

- **Finding lineage:** **R006-F1** (anon-endpoint abuse posture, first surfaced
  reviewing S006's PIN-gated `check_in_ticket`) → re-raised and **widened** by
  the S012 `zuka-security` review as **[MED]** → **escalated to S013.**
- **What it is:** `download_scanner_manifest()` and `sync_offline_scans()` are
  `anon`-callable and gated only by a 6-digit operator PIN (10^6 space). A wrong
  PIN just `RAISE EXCEPTION insufficient_privilege` — **no attempt is metered,
  logged, or locked out.** An attacker who learns a `scanner_session_id` (a UUID,
  not a secret) can brute the PIN. On success `download` returns the whole
  `ticket_hashes[]` authority set (a manifest harvest — one-way SHA-256, does not
  reverse to tokens, but is a bulk index of every valid ticket), and `sync`
  becomes a bulk write-reconcile surface. S012 **widened** the pre-existing S006
  surface from one-ticket-at-a-time (`check_in_ticket`) to a bulk read + bulk
  write.
- **Why it is NOT a bypass:** with a *correct* PIN, RLS + `REVOKE ALL` mean the
  manifest is reachable *only* via the PIN RPC — `anon` holds no table grant
  (proven by test [15c]). The gap is that the PIN itself is brute-forceable
  because nothing rate-limits the attempt; bcrypt slows but does not stop an
  unmetered online guess against a weak 6-digit secret.
- **Why deferred (founder waiver):** the fix is a cross-cutting velocity/lockout
  control (reuse the **S010 windowed-COUNT-on-`domain_events`** pattern, keyed on
  `scanner_session_id`, + the intended **Cloudflare edge rate-limit** on
  `/scan`,`/download`,`/sync` per CLAUDE.md §5). It is the *same* control the
  pre-existing `check_in_ticket` needs, so it belongs in one dedicated pass
  (S013), not bolted onto S012's offline foundation. `zuka-security` verdict was
  **PASS-WITH-NOTES: safe to ship the migrations as written; 0 Critical, 0 High.**
- **§4a satisfied by:** an explicit justified deferral **WITH a test exercising
  the abuse case** — `s012` assertion **[17]** proves 12 consecutive wrong PINs
  are accepted with no lockout and a correct PIN still works. **S013 must FLIP
  [17]** to expect a lockout error after N attempts once the control lands.
- **Routing:** S013 — offline scanner Phase 3 candidate set, **priority item**.
  Do before any real-event load (gate revenue integrity — Crown Jewel:
  Opportunity Graph).

### Deferred LOWs (zuka-security, routed to S013)
- **W-S012-2 [LOW]:** `offline_scan_log.qr_token` stores the raw scanned token in
  cleartext (organiser-RLS-protected). Consider storing `fp(token)` to match the
  `redeemed_token_fp` discipline used everywhere else in S012.
- **W-S012-3 [LOW]:** `sync_offline_scans` trusts client-supplied `scanned_at`
  (writes it to `redeemed_at` / the `AttendanceSeedRecord` seed). Clamp to a sane
  window around the gathering / `generated_at` and flag out-of-window scans for a
  human (ADR-014), so the Participation Ledger record cannot be back-dated.

### Review-agent verdicts (all four ran; folded into the DoD)
- `zuka-security` — **PASS-WITH-NOTES** (0 Crit / 0 High; W-S012-1 [MED] + two [LOW]s above).
- `zuka-backend` — **PASS-WITH-NOTES**. Found **N1 (HIGH)** + four notes. **N1–N4 FIXED
  in-session and re-verified** (see below). N5 deferred.
- `zuka-reviewer` (architecture) — **PASS-WITH-NOTES**. **No ADR deviations** beyond the
  known list. Two process notes (one folded into W-S012-2 below; status reconciled at §6).
- `zuka-tester` — **PASS-WITH-NOTES**. Test-adequacy confirmed for all in-scope claims;
  6 coverage gaps — **4 closed in-session** (tests [18]–[22]), 2 deferred.

### R012 backend findings — disposition
- **N1 (HIGH) — FIXED.** `sync_offline_scans` looked tickets up by `qr_token`
  globally; a live token from another gathering could be admitted/burned and
  attendance mis-attributed. Now both the live-token and fp lookups are bound to
  `gathering_id = v_gathering` (contextual-blind, Vol 14 Ch 6); cross-gathering →
  `TOKEN_NOT_FOUND`. Proven by test **[18]**.
- **N2 (MED) — FIXED.** Offline sync now rejects an expired token (parity with
  online `check_in_ticket`) → `INVALID_STATE` (reason `expired`).
- **N3 (MED) — FIXED.** A single malformed `scanned_at` no longer aborts the whole
  batch (guarded cast → `v_now`), matching the token path's graceful degradation.
- **N4 (LOW) — FIXED.** fp now computed from canonical `v_uuid::text` (ADR-023 §3),
  so an uppercase-cased token hashes identically to the stored lowercase form.
- **N5 (LOW) — DEFERRED → S013 (W-S012-4).** `valid_until` (manifest) and session
  `expires_at` are not enforced server-side on `download`/`sync`; enforcement is
  client-side for the foundation. Add server-side manifest-expiry enforcement +
  a test in S013 (also covers tester gap 5).

### Additional deferrals recorded
- **W-S012-4 [LOW]** — server-side manifest/session validity-window enforcement (N5 above).
- **Tester gap 6 [LOW]** — assert `scanner_manifest.admitted_count` reconciliation
  read-back after sync (dashboard advisory). S013.
- **Reviewer coupling note** — if **W-S012-2** is actioned by storing `fp(token)` in
  `offline_scan_log.qr_token`, the DUPLICATE-detection `EXISTS` query in
  `sync_offline_scans` must change in lockstep (it matches on that column). Do both
  together in S013 or DUPLICATE detection silently breaks.

### Post-fix verification (re-run after N1–N4)
- `s012` suite: **21 hard-fail asserts + 1 waived abuse case — PASS** (exit 0), incl.
  [18] N1 fix, [19] malformed, [20] event trail, [21] cross-batch replay, [22] NULL-cap.
- `s006` scanner non-regression re-run: **PASS** (0 FAIL / 20 PASS). S007–S011 unaffected
  (migration-1 functions unchanged since their last green run; sync is not on their path).

*Waivers are how an honest chain carries known debt forward on purpose. The city
just came alive.*
