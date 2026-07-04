---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S013"
date:          "2026-07-04"
slug:          "offline-scanner-security-hardening"
parent_session: "S012"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "smart_bucket_qr"    # primary; also offline_sync + ticketing (check-in surface)
touches_money: false                # check-in/identity surface, not payment settlement
touches_trust_or_identity: true     # QR token + operator PIN = identity / anti-fraud core → plan-gate
drl_impact:    "none"               # hardening only; no new intelligence, no DRL change
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S013 · 2026-07-04 · "offline-scanner-security-hardening"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S012** (via review **R012**).

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract (locked stack, routing table, prompt
   security, WSL2 watch-out).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — then open
   **Vol 14 Ch 4** (QR Token Architecture), **Ch 6** (contextual-blind scanning),
   **Ch 8** (Offline Capability / Scanner Pro). Do not work from memory of them.
4. `docs/architecture/ADR-023.md` — the **frozen** SHA-256 offline hashing
   contract. This session MUST NOT break it (see §3).
5. `docs/session-reviews/S012_review.md` — the review that scoped this session.
   Findings F1/F2/F3 and waivers W-S012-1/-2/-3 are your work list.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard preflight and **report a pass/fail table** (location is the real
project repo at its root, NOT `migmatNails/zukabible`; arsenal global; the nine
`.claude/agents/` present; `docs/sessions/_INDEX.md` present). If ANY check fails,
STOP, show the exact fix, and wait.

Then establish **task-specific ground truth** before touching anything:
```bash
# The three PIN-gated RPCs this session hardens + their current grants:
grep -nE 'FUNCTION public\.(check_in_ticket|download_scanner_manifest|sync_offline_scans)|REVOKE|GRANT|crypt\(' \
  supabase/migrations/20260703100002_fn_scanner_manifest.sql \
  supabase/migrations/20260703100000_qr_token_rotation.sql
# The S010 velocity pattern you will generalise (the reference implementation):
grep -nE 'advisory_xact_lock|windowed|COUNT|occurred_at|ZK429' \
  supabase/migrations/20260702110001_fn_initiate_ticket_purchase_rate_limit.sql
# Current assertion style of the test you must convert (expect 0 EXCEPTION today):
grep -c 'RAISE EXCEPTION' supabase/tests/s006_scanner_checkin.sql
```
Report the preflight table + a one-paragraph ground-truth summary. Only on
all-pass (or my explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Harden the offline-scanner + PIN check-in surface — velocity/lockout,
scan-time clamp, offline-log fingerprint, and pay its test-debt.

**Why it matters / what it unblocks:** The offline scanner is a **Crown Jewel**, and
S012 left its PIN surface brute-forceable — now guarding not just check-in but the
full `ticket_hashes[]` authority via `download_scanner_manifest` (R012-F2, the escalated
R006-F1). This is the #1 open security item on HEAD. Closing it unblocks running real
Kampala events on the offline scanner without a live brute-force gap.

**Exact scope (what "doing this task" means) — FOUR fixes on ONE surface:**

1. **PIN velocity/lockout as a shared primitive (W-S012-1 / R006-F1 / R012-F2).**
   Generalise S010's `pg_advisory_xact_lock` + windowed-COUNT pattern into a single
   PIN-attempt throttle, and apply it to all three PIN-gated RPCs:
   `check_in_ticket`, `download_scanner_manifest`, `sync_offline_scans`. After N
   failed PIN attempts in a rolling window (choose + justify N/window against real
   scanner-operator behaviour), further attempts are rejected with a distinct
   SQLSTATE until the window clears.
   - **Constitutional care (ADR-014):** this is a **time-boxed attempt throttle**,
     NOT revocation. It must **auto-clear** — never permanently disable a scanner
     session (that would be a human-only revocation). State this explicitly.
   - **Flip the waived abuse-case test [17]** in `s012_...` from waived to a
     hard-fail assertion proving a wrong-PIN burst is locked out.

2. **Clamp `scanned_at` (F1 / W-S012-3).** In `sync_offline_scans`, bound the
   client-supplied `scanned_at` to **`[gathering.starts_at, now()]`** and use the
   **clamped** value for the **expiry-admission decision** (currently
   `fn_scanner_manifest.sql:325`) as well as `redeemed_at` and the
   `AttendanceSeedRecord` timestamp. A back-dated `scanned_at` must NOT admit an
   expired token.

3. **Back-port `s006` to hard-fail (F3).** Convert the core assertions of
   `s006_scanner_checkin.sql` — token nulled on check-in, `redeemed_token_fp`
   written, replay of a nulled token rejected — from `RAISE NOTICE` to
   `RAISE EXCEPTION` so a regression fails CI. Prefer a shared `_assert` include if
   you introduce one.

4. **Store the fingerprint, not the raw token, in `offline_scan_log` (W-S012-2).**
   Replace the raw `qr_token` at rest with its ADR-023 fp (or add an `fp` column and
   stop persisting the raw token), and change the DUPLICATE-vs-ALREADY_IN
   disambiguation (`fn_scanner_manifest.sql:405-407`) to match on the fp — so a
   re-scan in different UUID casing resolves to DUPLICATE, and no raw token sits at
   rest.

**Explicitly OUT of scope (do NOT touch this session):**
- **Offline Phase 3** — `gate_id`/time binding, `operator_role`, `supervisor_override()`,
  heartbeat (doc 08 §9: "before multi-gate events" — not yet; dormant-ahead-of-gate).
- **Offline Phase 4** — per-scanner JWT.
- **Vendor Session B** — credential/activation extending `check_in_ticket` for vendors.
- **`tx_ref` index (R007-F2)** and **anon discovery-feed caps (R004-F4/R008-F1)** —
  real, but different surfaces (payments / discovery). Separate consolidation.
- **ADR-026 / ticket settlement** — its own counsel track; does not gate this session.
- **Any Flutter/client work.**

**Relevant Bible volume(s) / ADRs:** Vol 14 Ch 4/6/8; **ADR-023** (frozen hash —
do not break); **ADR-014** (revocation is human — throttle ≠ revoke); **ADR-015**
(append-only — any lockout signal appends, never mutates); the **S010** velocity
pattern (`20260702110001_fn_initiate_ticket_purchase_rate_limit.sql`).

> Scope discipline: four fixes, ONE surface (scanner + PIN check-in). If you find
> more, record it for a future session (§6) — do not expand. One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **Plan before building — this task `touches_trust_or_identity`.** State the plan
  (the throttle design + N/window choice, the clamp, the fp migration, the s006
  conversion), the affected volumes/ADRs, and confirm **ADR-023 is preserved** and
  **ADR-014 is honoured** (throttle auto-clears). Wait for my go-ahead before code.
- **Do NOT break the frozen ADR-023 hash.** The fp must remain
  `encode(digest(<canonical lowercase uuid text>, 'sha256'), 'hex')`, identical in
  `generate` / `check_in_ticket` / `sync`. Add a regression check that the three
  agree. A deployed offline scanner disagreeing on one bit is broken in the field.
- **Forward-only migrations.** `offline_scan_log` is a new S012 table with no
  production data, but still migrate forward (alter/replace), never rollback.
- **Honour the locked stack** (pure Postgres + pgcrypto; no new dependency). Any new
  dependency needs an ADR — propose, don't add.
- **Small, reviewable steps.** Show reasoning and trade-offs.
- **Own uncertainty.** If unsure or something's wrong, say so plainly.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

The task is done only when every box is genuinely checkable:

- [ ] **PIN throttle live on all three RPCs** — a wrong-PIN burst against
      `check_in_ticket`, `download_scanner_manifest`, and `sync_offline_scans` is
      rejected after N/window with a distinct SQLSTATE, then auto-clears (ADR-014:
      no permanent disable). Proven by the **flipped hard-fail test [17]**.
- [ ] **`scanned_at` clamped** to `[gathering.starts_at, now()]` in `sync`, applied
      to the expiry check + `redeemed_at` + seed; a back-dated `scanned_at` cannot
      admit an expired token (hard-fail test).
- [ ] **`s006` hard-fails** — token-null, fp-write, and replay-reject assertions are
      `RAISE EXCEPTION`; `grep -c 'RAISE EXCEPTION' s006 > 0` and a seeded regression
      makes the suite exit non-zero.
- [ ] **`offline_scan_log` stores the fp, not the raw token**; DUPLICATE/ALREADY_IN
      disambiguation matches on fp; a casing-variant re-scan → DUPLICATE (hard-fail test).
- [ ] **ADR-023 preserved** — the three call sites still produce identical fps; a
      regression check asserts it.
- [ ] Full **S006–S012 non-regression** green.
- [ ] Code/docs changed are committed with a clear message (forward-only).
- [ ] No out-of-scope files were modified (no Phase 3/4, no vendor, no payments/discovery surface).
- [ ] No locked-stack drift introduced; no secrets committed.
- [ ] Relevant Bible volume still accurate (or a discrepancy is logged).

### 4a · Standing DoD — the surface guards (check every line this task's domain triggers)

> Synthesised from the R001–R011 review chain (lens G). Apply the ones this task
> touches — but if it touches one and the box is unchecked, the session is **not done**.

- [ ] **Gates ran.** The routing-table gates for this domain ran — **name each +
      verdict**: `zuka-security` (leads — smart_bucket_qr guard), `zuka-backend`
      (offline_sync/check-in build), `zuka-tester` (verification). Or I explicitly
      waived each by name. (No silent skip — the R009 failure.)
- [ ] **Tests enforce, not narrate.** Every verification is a committed test that
      hard-fails (`RAISE EXCEPTION`); the s006 back-port (scope item 3) pays exactly
      this debt for the modified function.
- [ ] **Privileged functions locked.** The three RPCs keep `REVOKE EXECUTE … FROM
      PUBLIC` + explicit grant; a test proves the throttle rejects a brute-force
      caller. (`generate_scanner_manifest` stays organiser-only.)
- [ ] **Anon surface defended (closes the S012 §4a deferral).** The PIN throttle IS
      the abuse control that W-S012-1 deferred; the abuse-case test [17] now proves it.
- [ ] **Money settles cleanly** — N/A (`touches_money=false`).
- [ ] **No raw PII in the immutable store** — any lockout/attempt signal carries no
      PII; the scanned token is stored by-fingerprint (scope item 4), not raw.

Present this checklist filled in. **Do not claim done with unchecked boxes.**
If blocked, mark the session `BLOCKED` and explain precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

After you believe the task is done:
1. Show the completed §4 + §4a checklist.
2. Give a 4–6 line summary: what changed, where, any caveat.
3. **Ask me to confirm conclusion explicitly.** Wait for my "confirmed" (or
   "blocked" / "more work"). Do **not** write the next-session prompt until I confirm.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

Once I confirm conclusion:
1. **Finalise this session's record.** Set this file's `status:` to `DONE` (or
   `BLOCKED`), **append the filled §4/§4a checklist and the §7 hand-off into this
   file**, and save it to `docs/sessions/archive/S013-2026-07-04-offline-scanner-security-hardening.md`.
   The archive, not the chat, is the durable record a future review reads (R001-F2).
2. **Append to `docs/sessions/_INDEX.md`** — one build-session row.
3. **Write the next-session prompt** by copying `docs/sessions/_TEMPLATE.md` and
   filling it for the next task. Candidates now queued: **Vendor Session B**,
   **Offline Phase 3** (once multi-gate events are near), the **payments/discovery
   consolidation** (`tx_ref` index + anon-feed caps), or whatever this session
   discovers. Ask me which priority if genuinely ambiguous. Set `session_id`=S014,
   `parent_session`=S013, `date`=today; tight single-task scope + testable DoD.
4. **Refresh the pointer:** `cp` the new archive file to `docs/sessions/NEXT.md`.
5. **Commit** the session records and next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S013 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S014 — "<slug>"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything the next session must know>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*

---

# ✅ SESSION RECORD — filled at the conclusion gate (founder-confirmed 2026-07-04)

## §4 · Definition of Done (all boxes checked)

- [x] **PIN throttle live on all three RPCs** — shared `_pin_throttle_assert` +
      `_pin_throttle_note_failure` primitive (advisory-lock + windowed COUNT over
      new `scanner_pin_attempt` telemetry table). Placement is **per-RPC** (S013-F0):
      `download`/`sync` = **assert-before-crypt** (a locked session refuses every
      guess incl. the winning one → real brute-force bound on `ticket_hashes[]`);
      `check_in` = **crypt-first** (correct PIN never gated → no venue-wide
      denial-of-entry on the public `gathering_id` key). ZK423, auto-clears (ADR-014).
      Proven by `s012[17]` + `s013[1][3][4]`.
- [x] **`scanned_at` clamped** to `[starts_at, now]`, applied to the expiry decision +
      `redeemed_at` + AttendanceSeedRecord. NULL-`starts_at`-safe (now-cap unconditional).
      Honest residual: `expires_at > starts_at` back-dating within the event window is
      not fully closed (needs a Phase-4 signed scan time). `s013[6][7]`.
- [x] **`s006` hard-fails** — token-null, `redeemed_token_fp`-write, replay-reject are
      `RAISE EXCEPTION` (`grep -c` 0 → 6); `[2c]/[3]` seeded regressions exit non-zero.
- [x] **`offline_scan_log` stores the fp, not the raw token** — raw `qr_token` column
      dropped, `qr_token_fp` added; DUPLICATE/ALREADY_IN matches on fp; casing-variant
      re-scan → DUPLICATE (`s013[8]`).
- [x] **ADR-023 preserved** — generate / check_in / sync produce identical fps
      (`encode(digest(uuid::text,'sha256'),'hex')`); regression `s013[9]` (3-site).
- [x] **Full S006–S012 non-regression green** + new `s013` (11 hard asserts).
      s004/s005 fail on **pre-existing S011 drift** (`create_gathering` 7-arg / `ends_at
      NOT NULL`) — confirmed unrelated to S013.
- [x] **Committed** forward-only, clear message, **no AI co-author trailer** (R001-F4).
      ADR-026 (R007's) and `*.tmp.*` scratch kept out of the commit.
- [x] **No out-of-scope files touched** — no Phase 3/4, vendor, payments/discovery.
- [x] **No locked-stack drift / no secrets** — pure Postgres + pgcrypto.
- [x] **Bible still accurate** — Vol 14 Ch 4/6/8 hold; no discrepancy.

## §4a · Standing DoD (surface guards)

- [x] **Gates ran — named + verdict:** `zuka-security` **CONCERNS** (caught HIGH
      check_in door-DoS + MED hot-key → PIN-first fix) · `zuka-backend` **CONCERNS**
      (same HIGH; clamp-partial + NULL-safety → addressed; pruner noted future) ·
      `zuka-tester` **PASS** (all S013 asserts hard + non-vacuous). Founder review then
      caught **S013-F0 (CRITICAL)** — the PIN-first reorder, applied uniformly, made the
      throttle cosmetic on the two authority endpoints (a correct guess always
      evaluates) — corrected in-session to the **per-RPC split** above; re-verified green.
- [x] **Tests enforce, not narrate** — every S013 verification `RAISE EXCEPTION`;
      s006 back-port paid (R012-F3).
- [x] **Privileged functions locked** — 3 RPCs keep `REVOKE…FROM PUBLIC` + narrow grant;
      2 helpers revoked from all client roles; `scanner_pin_attempt` ENABLE+FORCE RLS,
      default-deny; `generate` stays organiser-only.
- [x] **Anon surface bounded & defended** — the throttle IS the W-S012-1 abuse control;
      `s012[17]` hard-proves the lockout halts evaluation.
- [x] **Money settles cleanly** — N/A (`touches_money=false`).
- [x] **No raw PII in immutable store** — `scanner_pin_attempt` = key+timestamp only;
      scanned token stored by fp; PIN only bcrypt-compared in-memory (cost 6 → 10).

### Deferred / discovered (routed to future sessions)
- `scanner_pin_attempt` pg_cron prune sweep — self-capping today; schedule before
  high-volume season (zuka-security/backend LOW).
- Clamp residual (`expires_at > starts_at` back-dating) — needs Phase-4 signed scan time.
- s006 residual **NOTICE-only** assertions ([1],[4],[8],[11]…) — pre-existing, outside
  S013's edited surface; the codebase-wide NOTICE→hard-fail back-port remains open.
- s004/s005 broken by S011 `ends_at`/`create_gathering` drift — fixture repair owed.

## §7 · HAND-OFF

```
SESSION S013 — DONE (founder-confirmed 2026-07-04)
Did:        Hardened the offline-scanner PIN surface — per-RPC PIN throttle
            (assert-before-crypt on download/sync, crypt-first on check_in),
            scanned_at clamp, fp-at-rest in offline_scan_log, s006 hard-fail,
            bcrypt cost 6→10. Closes R006-F1/R012-F2 + F1/F3/F4.
Changed:    supabase/migrations/20260704100000_pin_throttle_primitive.sql (new),
            ...100001_offline_scan_log_fp.sql (new), ...100002_pin_hardening_functions.sql (new),
            supabase/tests/s013_offline_scanner_hardening.sql (new),
            supabase/tests/s006_scanner_checkin.sql + s012_offline_scanner_foundation.sql (hard-fail + flipped [17]/[7])
Next:       SESSION S014 — "discovery-feed-anon-caps"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated; R013 due when S013 reviewed
Watch-outs: throttle placement is per-RPC and LOAD-BEARING — assert-before-crypt is
            the real brute-force guard (a correct PIN must be refused while locked on
            download/sync); check_in is crypt-first ONLY because its key is public.
            Do not "unify" the ordering. scanner_pin_attempt has no prune sweep yet.
            The scanned_at clamp is a partial mitigation by design.
```
