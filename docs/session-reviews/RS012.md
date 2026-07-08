---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R012"
date:           "2026-07-04"
slug:           "review-of-S012"
parent_session: "S012"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  true              # audits confirm_ticket_payment's rotation on the ISSUED (payment) transition
touches_trust_or_identity: true   # QR token = identity / anti-fraud core
drl_impact:     "none"            # AttendanceSeedRecord seeds Memory OS at DRL-1; no intelligence realised
model:          "opus-4-8"
review_target:  "S012"
requested_target: "S012"          # debt-queue head after R011 closed S011; founder-confirmed target
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R012** · target **S012**
### offline-scanner-foundation (QR rotation + Bloom manifest + offline sync) · reviewed 2026-07-04

Two-pass, with adversarial scrutiny — this session touches the **QR/identity
anti-fraud core** and ships a **permanently-frozen hashing contract (ADR-023)**,
the maximal-scrutiny surface. Verified against commit **`0230e26`** (reviewed as
working-tree source during S012's conclusion gate; the commit is byte-identical).
This review **builds on** the four build-session gates S012 ran (all named below)
and the N1 fix I verified against source before advising the founder to confirm.

---

## Executive verdict

**PASS** · Constitutional conformance: **PASS** · Confidence: **CONFIRMED**.

S012 is a strong, well-reasoned session and the first to run under the new §4a
Standing DoD — which immediately earned its place: the mandated **`zuka-backend`
gate caught a genuine HIGH (N1)** that the green suite *and* the `zuka-security`
PASS both missed — an offline sync that resolved a live token with **no gathering
binding**, so a foreign gathering's ticket could be burned and its attendance
mis-attributed. It was **fixed, not waived**: both sync lookups are now bound to
the session's gathering (`fn_scanner_manifest.sql:320-321,398-399`), cross-gathering
→ `TOKEN_NOT_FOUND`, proven by test [18]. The **frozen hashing contract is
consistent across all three call sites** — `generate` hashes `qr_token::text`
(`:105,112`), `check_in_ticket` stores `digest(p_qr_token::text)`
(`qr_token_rotation.sql:285`), `sync` computes `digest(v_uuid::text)` (`:311`), all
SHA-256-hex of the canonical lowercase UUID — so ALREADY_IN reconciliation holds
and ADR-023 is honoured. Grant hygiene is correct on all three RPCs (`REVOKE …
FROM PUBLIC` then explicit `GRANT`), identity is `auth.uid()`-bound, `FOR UPDATE`
serialises concurrent syncs of one token (no double-admit), overrun is tolerated +
surfaced with no auto-revoke (ADR-014), the qr_token **never enters an event
payload**, and the S007 MISMATCH-no-rollback fix survives the `CREATE OR REPLACE`.

Three things the build gates under-weighted, which this review surfaces: **(F1)**
`sync` trusts the client's `scanned_at` for the **expiry-admission decision**
(`:325`), not just the attendance seed — a back-dated timestamp admits an *expired*
token offline; the already-planned S013 clamp (W-S012-3) must cover the expiry
comparison, not only the seed. **(F2)** the un-metered 6-digit PIN now gates
**three** anon endpoints, and `download_scanner_manifest` hands the **entire
`ticket_hashes[]` authority set** to any caller who guesses it — the R006-F1
brute-force blast radius grew from "admit one" to "exfiltrate the gathering's
ticket authority." **(F3)** `s006` — the online-scanner test covering the very
`check_in_ticket` S012 modified — is **still NOTICE-only** (0 hard-fail asserts);
s012 hard-fails its own suite but the back-port debt is unpaid.

**The one thing to do next:** land the S013 consolidation with the **PIN velocity/
lockout as a shared primitive** across check-in/download/sync (S010 windowed-count
pattern) — it is the single control that closes both F2 and the standing R006-F1.

---

## Findings register (most-severe first)

### F1 · MEDIUM · lens C/B · CONFIRMED — client `scanned_at` gates the expiry-admission decision, not just the seed
- **Evidence:** `fn_scanner_manifest.sql:295` takes `scanned_at` from the client
  (degrading to `now()` only on parse error), then `:325`
  `IF v_status='ISSUED' AND v_expires IS NOT NULL AND v_expires < v_scanned_at`
  decides admissibility. A client that sends a `scanned_at` **before** the token's
  `expires_at` makes the comparison false → an expired ISSUED token is **admitted**
  (`CHECKED_IN`, capacity consumed, `TicketCheckedIn` emitted with the back-dated
  time). The same value writes `redeemed_at` (`:337`) and the `AttendanceSeedRecord`
  time (`:375`).
- **Failure scenario:** a tampered/buggy PIN-authenticated scanner client back-dates
  `scanned_at`; an expired ticket is admitted offline and reconciled as legitimate,
  and the Memory-OS attendance seed carries a fabricated timestamp.
- **Fix:** the S013 clamp (W-S012-3) must **bound `scanned_at` to `[gathering_start,
  now]`** and apply the clamped value to the **expiry comparison** as well as the
  seed — not clamp the seed alone. (This upgrades the build's LOW-seed framing: it
  is an admission-integrity vector, not only a cosmetic timestamp.)
- **needs-ADR?** No.

### F2 · MEDIUM · lens C/H · CONFIRMED (escalation of R006-F1, the chain's #1 open item) — un-metered PIN now guards the full manifest authority
- **Evidence:** `download_scanner_manifest` (`:224`) and `sync_offline_scans`
  (`:442`) are `GRANT`ed to `anon`, gated only by a **6-digit** operator PIN checked
  with `crypt()` (`:207,270`); nothing meters attempts. `download` returns
  `ticket_hashes[]` — the exact-authority set of **every valid ticket** for the
  gathering — plus `capacity_snapshot` and `valid_until` (`:214-219`).
- **Failure scenario:** 10⁶ combinations, un-throttled, brute-forced in
  minutes-to-hours; success now yields not "check one person in" (R006-F1's original
  scope) but the **whole gathering's ticket-authority set** (enables offline-forgery
  reasoning) and the ability to inject scans via `sync`. The control (PIN) is
  correctly enforced (RLS + REVOKE mean the manifest is reachable *only* via the PIN
  RPC) — the gap is rate-limiting, and the data behind the gate got more valuable.
- **Status:** **founder-waived to S013 (W-S012-1), with abuse-case test [17]** — a
  valid §4a deferral. Recorded here as the **#1 open-HEAD item**, now with a larger
  blast radius than R006 assessed. Do not let the MED label understate it: the
  finding did not shrink, the surface grew.
- **Fix:** S013 — reuse S010's `pg_advisory_xact_lock` + windowed-count velocity
  pattern as a **shared PIN-attempt primitive** for check-in/download/sync, plus a
  Cloudflare edge clamp. Consider raising PIN entropy or bcrypt cost.
- **needs-ADR?** No.

### F3 · MEDIUM · lens F · CONFIRMED (carries R010-F1 / §4a back-port clause) — s006 still NOTICE-only for the function S012 modified
- **Evidence:** `s006_scanner_checkin.sql` = **0 `RAISE EXCEPTION`, 59 `RAISE
  NOTICE`** (working tree). S012 modified `check_in_ticket` to null `qr_token` and
  write `redeemed_token_fp` atomically on `CHECKED_IN` — an identity/anti-fraud
  behaviour change — but its foundational test still only prints `[FAIL]` and exits 0.
  s012's own suite **does** hard-fail (36 `RAISE EXCEPTION` across 22 tests — a real
  step up and the first hard-failing scanner suite), so the **offline** path is
  enforced; the **online** null/fp behaviour is not.
- **Failure scenario:** a regression that stops `check_in_ticket` nulling the token
  (re-enabling token replay) passes s006 green — the exact class §4a's back-port
  clause exists to prevent.
- **Fix:** convert s006's null/fp/replay assertions to `RAISE EXCEPTION` (ideally a
  shared `_assert` include); this is in-scope whenever a session modifies the tested
  function. (Two `zuka-tester` gaps already route to S013 — fold this in explicitly.)
- **needs-ADR?** No.

### F4 · LOW · lens C · CONFIRMED (= W-S012-2) — offline_scan_log stores the raw token; DUPLICATE disambiguation matches on it
- **Evidence:** `:424` logs `COALESCE(v_token,'')` (the raw client string); the
  DUPLICATE-vs-ALREADY_IN split (`:405-407`) matches `l.qr_token = v_token AND
  server_result='CONFIRMED'`. A re-scan of the same ticket in **different UUID
  casing** fp-matches the redeemed ticket (`:311` normalises) but string-misses the
  log → reports `ALREADY_IN` instead of `DUPLICATE`.
- **Impact:** reporting-only — no double-admit (the ticket is `CHECKED_IN` either
  way and the fp path performs no UPDATE). Storing the **fp** in `offline_scan_log`
  (already routed to S013) fixes both the disambiguation and the raw-token-at-rest
  PII-minimisation nit.
- **needs-ADR?** No.

### F5 · LOW/ADVISORY · lens D · PLAUSIBLE — new tables ENABLE but do not FORCE row-level security
- **Evidence:** `scanner_manifest.sql` `ENABLE ROW LEVEL SECURITY` on both tables
  with organiser-only SELECT policies and `REVOKE ALL FROM anon, authenticated`, but
  **no `FORCE ROW LEVEL SECURITY`**. No client exposure today (reads go through
  SECURITY DEFINER RPCs; the only client grant is `authenticated` SELECT filtered by
  the organiser policy; `anon` has none). Flagged because S011's Tier-1 tables set
  `FORCE`, and the manifest holds the compact ticket-authority index — worth matching
  the convention as defense-in-depth before any future direct-grant path is added.
- **Fix (optional):** add `FORCE ROW LEVEL SECURITY` to both, or record the
  ENABLE-only choice as the deliberate codebase convention.
- **needs-ADR?** No.

### F6 · ADVISORY · positive — what S012 did notably well
- **N1 caught-and-fixed by the gate you insisted on** — the reference case (cf. S010):
  running *all* mandated gates, not just security, caught what tests + a security PASS
  missed. Fixed, retested [18], verified against source.
- **Frozen contract consistent** across generate/check-in/sync (SHA-256-hex of
  `uuid::text`); **qr_token never enters the event store** (no token leak into the
  append-only log); **R007 MISMATCH-no-rollback fix preserved** through the rewrite;
  **`FOR UPDATE`** serialises concurrent syncs of one token; **grant hygiene correct**
  on all three RPCs; **ADR-014** overrun-tolerated / no auto-revoke; **ADR-023**
  authored as the permanent client==server contract; honest disclosure of the
  interrupted gates and their post-reset re-run.

### F7 · ADVISORY · RECURRING — AI `Co-Authored-By` trailer (R001-F4)
- S012's commit was still pending at review time. The standing item applies: the
  S012 commit should carry **no** AI co-author trailer (founder's repo, stored
  preference). Cited, not re-litigated.

---

## Prompt-hardening (lens G)

S012's archive is a session record, not a runnable prompt — but S012 is the **first
session governed by the §4a Standing DoD I committed at `25073dc`**, so the review
of interest is how §4a performed:

- **Worked:** the "gates ran — name each + verdict" box forced all four gates to run
  post-reset, which is what surfaced N1; and the "anon surface … abuse control **or**
  an explicit justified deferral **with a test**" clause was satisfied exactly by
  W-S012-1 + abuse-case test [17]. §4a proved itself on first contact.
- **Gap (drives F3):** §4a's back-port clause is phrased as guidance, so it did not
  bind when S012 modified `check_in_ticket` yet left `s006` NOTICE-only. **Proposed
  tightening:** make it a hard box — *"if this session modifies a function whose
  foundational test is NOTICE-only, converting that test's core assertions to
  hard-fail is in-scope, not deferrable."* That single line converts F3 from a
  recurring slip into a checked box.

## Tooling / agent / skill / framework optimization (lens H)

- **All four gates ran and the correctness gate paid for itself** — `zuka-backend`
  found N1 (HIGH) that `zuka-security` + a green suite both cleared. This is the
  second reference case (after S010) for "run the whole routing-table set, not just
  the security lens." The interruption was handled with honest resume discipline.
- **PIN velocity belongs as a shared primitive** (F2): S013 should build the S010
  windowed-count/advisory-lock throttle **once** and apply it to check-in, download,
  and sync — not three bespoke clamps. This is the highest-leverage tooling move.
- **Ranked:** (1) tighten §4a back-port clause to a hard box (fixes F3-class slips);
  (2) shared PIN-attempt throttle primitive (closes F2 + R006-F1); (3) a `scanned_at`
  clamp helper reused by any offline-time path (F1).

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now:** F1 (`scanned_at` expiry clamp), F3 (back-port s006 hard-fail),
F2/W-S012-1 (PIN throttle — S013).
**Innovate-when-ready (post-MVP, DRL-gated):**
- An **offline-reconciliation view** over `offline_scan_log` (CONFIRMED/DUPLICATE/
  overrun) vs online `TicketCheckedIn` for the organiser dashboard — the operational
  backstop that makes overrun-tolerance legible. DRL-agnostic; build with the
  organiser dashboard work.
- `AttendanceSeedRecord` is a correct **DRL-1 seed** (Vol 10 Ch11) — Memory OS
  realisation stays dormant until its gate; no intelligence realised here. Exemplary
  restraint.

## Durable docs authored

**None new.** ADR-023 (the frozen hashing contract) was authored by S012 itself and
is sound. The PII-by-reference and settlement concepts already exist
([[CONCEPT_EventStore_PII_Erasure]]; ADR-026 drafted this session). Declined per the
low-value-doc guardrail.

## ADRs this implies

- **ADR-023** — authored by S012 (frozen offline hashing contract). Sound; no change.
- (Carried) **ADR-024** (governed tooling), **ADR-025** (event-store PII),
  **ADR-026** (ticket settlement — **drafted this session**, PROPOSED, awaiting
  founder + counsel). None new from R012.

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **PASS** — ADR-015 append-only (INSERT-only events); ADR-014 overrun no-auto-revoke; forward-only ALTER/CREATE-OR-REPLACE; qr_token never in event payload; terminology intact. |
| B · Correctness & logic | **PASS w/ F1** — frozen contract consistent; N1 fixed; FOR UPDATE serialises; idempotent replay ([21]); the one edge is client-time trust (F1). |
| C · Security & data-trust | **PASS w/ F2/F4** — grants + identity correct; the un-metered PIN over a bigger authority surface (F2) is the standing risk; raw-token-at-rest (F4). |
| D · Architecture & stack fit | **PASS w/ F5** — pure Postgres + pgcrypto, no new dep; Bloom-in-BYTEA per ADR-023; ENABLE-not-FORCE RLS the only nit. |
| E · Scope & readiness | **PASS** — scope held (QR-rotation prereq + O1/O2 only; no Phase 3/4 fields, no vendor Session B, no Flutter); deferrals explicitly routed to S013. |
| F · Testing & verification | **CONCERNS (F3)** — s012 hard-fails (36 asserts, a real step up); s006 for the modified `check_in_ticket` still NOTICE-only. |
| G · Prompt quality | **N/A→note** — §4a performed on first use; one hard-box tightening proposed (drives F3). |
| H · Tooling/agent/framework | **POSITIVE** — all four gates ran; the correctness gate caught the HIGH; shared PIN-throttle primitive is the top optimization. |
| I · Reality & Africa-first | **PASS** — the offline scanner *is* the Africa-first control (Kampala connectivity); Bloom pre-filter keeps the manifest small for a 2GB device; overrun tolerated so a congested venue never blocks entry. |
| J · Innovation & forward advice | **DONE** — reconciliation view + clamp/throttle primitives logged, DRL-tagged. |

## Review-debt reconciliation

- S012 **was** the head of the debt queue (R001–R011 closed S001–S011 in order);
  founder-confirmed target, no waiver used.
- **Remaining debt:** **none** — every DONE build session S001–S012 is now reviewed.
  **Review debt: CLEAR.** R013 becomes due when **S013** (the consolidation/security
  session) reaches DONE.
- **Carry-forward for R013:** F1 (scanned_at expiry clamp), F2/W-S012-1 (PIN throttle
  — top item), F3 (back-port s006), F4/W-S012-2 (fp in offline_scan_log), plus the
  standing open items from R011's cross-cutting summary (R007-F1 settlement/ADR-026,
  R004 DRAFT visibility, unbounded anon feeds, tx_ref index). S013's spine is now
  well-defined.

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F7): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening — §4a first-use assessment + hard-box tightening proposed.
- [x] Tooling optimization report (lens H), ranked.
- [x] Innovation register, DRL-tagged.
- [x] Durable docs — assessed; none new (ADR-023 already authored by S012).
- [x] ADRs implied — none new; ADR-023 sound; ADR-024/025/026 carried.
- [x] Coverage statement (A–J), two-pass.
- [x] Review-debt reconciliation — S012 was head; debt now CLEAR; R013 carry-forwards listed.
- [x] RESUME STATE — n/a (single sitting).

---

*R012 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Two-pass complete; every finding anchors to a sha or `file:line`.
Verified against commit `0230e26` (byte-identical to the reviewed working tree).*
