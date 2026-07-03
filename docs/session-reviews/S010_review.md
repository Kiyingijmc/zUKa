---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R010"
date:           "2026-07-03"
slug:           "review-of-S010"
parent_session: "S010"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  true              # audits the purchase-initiation velocity gate (read-only)
touches_trust_or_identity: false
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S010"
requested_target: "S010"          # debt-queue head after R009 closed S009
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R010** · target **S010**
### rate-limiting-purchase-initiation · reviewed 2026-07-03

Two-pass. This review is largely **verification of claimed fixes** — S010 is the
"close the process gaps" session (re-ran all gates; fixed the NOTICE-only tests) —
so the job is to confirm those claims hold against the source, then probe the new
concurrency control.

---

## Executive verdict

**PASS** · Constitutional conformance: **PASS** · Confidence: **CONFIRMED**.

S010 is a strong, corrective session and its headline claims **check out**. The
velocity gate on `initiate_ticket_purchase` counts a Person's own
`PaymentIntentCreated` events over a rolling 10-minute window (index-backed by the new
`(recorded_by, event_type, occurred_at)` index), rejects the 6th with a distinct
`ZK429` SQLSTATE, and is checked **first** (before any gathering/tier lookup) so a flood
is cheap to reject. The `zuka-security`-found **TOCTOU is correctly fixed**:
`pg_advisory_xact_lock(hashtext(person))` is taken **before** the COUNT, serialising a
Person's concurrent initiations so a burst can't all read `count < 5` before any commits.
Grant hygiene is correct (`REVOKE … FROM PUBLIC, anon`), identity is `auth.uid()`-bound,
and `PaymentIntentFailed`/`ScannerSessionCreated` were registered in Vol 14 Ch15 the same
commit. Verified against `f41414a`.

Two claims specifically confirmed: **(1)** S010 re-invoked all three mandated gates —
closing S009-F1's process gap the very next session; **(2)** the `zuka-tester` NOTICE-only
fix is real — `s010_rate_limiting.sql` has **14 `RAISE EXCEPTION`** assertions (vs **0** in
s005/s006/s008/s009). The one caveat: that fix is **forward-only** — the foundational
security tests were not back-ported and still cannot fail.

**The one thing to do next:** back-port the hard-fail assertion style to the foundational
tests (s005 trust non-exposure, s006 scanner) — S010 proved the pattern; the most important
invariants still lack it (F1).

---

## Findings register (most-severe first)

### F1 · MEDIUM · lens F · CONFIRMED (status update on R005-F1) — NOTICE-only fix applied to s010 only, not back-ported
- **Evidence:** `s010_rate_limiting.sql` = **14** `RAISE EXCEPTION` (HEAD) — a genuine fix.
  But s005 = 0, s006 = 0, s008 = 0, s009 = 0 `RAISE EXCEPTION` (all still NOTICE-only). So
  the constitutional trust-non-exposure test (s005), the scanner-security test (s006), the
  geo-feed test (s008), and the expiry-race test (s009) **still cannot fail on a regression.**
- **Failure scenario:** exactly as R005-F1/R006-F3/R008-F2/R009-F3 — the highest-value
  invariant tests are decorative. S010 established the fix and the muscle; the debt is that
  it wasn't paid down backward.
- **Fix:** back-port S010's hard-fail style (ideally as a shared `_assert` include) to
  s005/s006/s008/s009, trust non-exposure first.
- **needs-ADR?** No.

### F2 · LOW · lens D/robustness · CONFIRMED — 32-bit `hashtext` advisory-lock key → rare cross-Person false contention
- **Evidence:** `pg_advisory_xact_lock(hashtext(v_person_id::text))` — `hashtext` returns a
  32-bit `int4`; the migration states this "adds no cross-Person contention."
- **Failure scenario:** two *different* Persons whose ids hash-collide (birthday ≈ 65k
  distinct Persons for a first collision) serialise against each other's lock — a rare,
  brief, unnecessary wait. **Not** a correctness or security bug (the COUNT still filters by
  `recorded_by = v_person_id`, so each Person's count is their own); the "no cross-Person
  contention" claim is just slightly optimistic.
- **Fix:** optional — use the two-argument `pg_advisory_xact_lock(namespace_int, person_int)`
  form, or accept it as immaterial at MVP scale.
- **needs-ADR?** No.

### F3 · ADVISORY · positive — verified claims (this is S010's real value)
- **S009-F1 process gap CLOSED:** the record + migration comments show `zuka-security`
  (found the TOCTOU), `zuka-tester` (found NOTICE-only + an untested filter), and
  `zuka-reviewer` (PASS) all ran — the immediate corrective to S009's skipped gates. The
  review chain's own finding was resolved one session later; the loop works.
- **TOCTOU fix correct** — advisory lock before COUNT, transaction-scoped, per-Person.
- **Reject-early** velocity check + index; distinct `ZK429` SQLSTATE for a clean 429 mapping.
- **Enforcement at the right layer** — the limit lives in the RPC (the chokepoint), so a
  direct PostgREST call to `initiate_ticket_purchase` is limited too; "Edge Function not
  separately gated" is correct reasoning, not a gap.

### F4 · ADVISORY · product — 5/10-min per-Person threshold may pinch legitimate group buys
- A Person buying for ~5 friends in one sitting reaches the cap at the 6th initiation.
  Founder-chosen/deferred, and defensible (per-Person key is sound given phone-gated
  one-account-per-person). Flagged only as a product/UX consideration to revisit with real
  usage, not a defect. (Per-IP was considered and deferred — reasonable.)

### F5 · ADVISORY · RECURRING — AI `Co-Authored-By` trailer (R001-F4). Cited, not re-litigated.

---

## Prompt-hardening (lens G)

Archive is a session record. S010 is itself the argument for two template lines already
proposed (gates-ran DoD; hard-fail tests) — it did both voluntarily. The remaining line:
**"when you fix a systemic test weakness, back-port it to existing foundational tests, or
log the back-port as explicit debt"** — so a forward-only fix (F1) doesn't quietly leave the
most important tests behind.

## Tooling / agent / skill / framework optimization (lens H)

- **All three gates fired and each found something real** (TOCTOU, NOTICE-only, untested
  filter) — the routing table working as intended, in direct contrast to S009. This is the
  reference example of the gates paying for themselves.
- **The forward-only-fix gap (F1)** is a `zuka-tester` habit to codify: fixing a test smell
  should include a repo-wide sweep for the same smell.
- **Ranked:** (1) shared hard-fail `_assert` include + back-port sweep; (2) two-arg advisory
  lock (optional); nothing else — this session was clean.

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now:** F1 (back-port hard-fail tests) — the single highest-leverage test fix left.
**Innovate-when-ready (post-MVP):**
- **Per-IP / device velocity** as a second dimension alongside per-Person, once abuse
  telemetry justifies it (the migration already reasons about this). Config/metric-triggered.

## Durable docs authored
**None new.** All findings are test/robustness fixes. Declined per the low-value-doc guardrail.

## ADRs this implies
- (Carried) ADR-024, ADR-025, ADR-026. None new.

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **PASS** — ADR-015 read-only consumer (no mutable counter), auth.uid-bound, forward-only. |
| B · Correctness & logic | **PASS** — TOCTOU closed correctly; reject-early; index-backed COUNT. |
| C · Security & data-trust | **PASS** — grant hygiene correct; velocity gate is the intended abuse control. |
| D · Architecture & stack fit | **PASS w/ F2** — advisory-lock pattern apt; 32-bit key the only nit. |
| E · Scope & readiness | **PASS** — tight scope; per-IP deferred with reasoning. |
| F · Testing & verification | **CONCERNS (F1)** — s010 hard-fails (fixed!), but the fix wasn't back-ported. |
| G · Prompt quality | **N/A→note** — back-port-the-fix DoD line proposed. |
| H · Tooling/agent/framework | **POSITIVE** — all three gates ran and each caught something; reference example. |
| I · Reality & Africa-first | **PASS** — per-Person throttle sound (phone-gated accounts); F4 group-buy nuance is minor. |
| J · Innovation & forward advice | **DONE** — per-IP dimension logged. |

## Review-debt reconciliation

- S010 **was** the head of the debt queue after R009 closed S009. No waiver used.
- **Remaining debt:** **S011** — then S012 (the only two left).
- **Carry-forward for R011:** (a) F1 back-port of hard-fail tests (OPEN across s005/6/8/9);
  (b) the standing open items unchanged — R007-F1 settlement/ADR-026, R009-F2 expiry TTL,
  R006-F1 scanner PIN, R004-F3 DRAFT visibility, unbounded anon reads. S011 is the last
  build session in the queue; R011 should also assemble the **cross-cutting summary**.

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F5): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening — back-port DoD line proposed.
- [x] Tooling optimization report (lens H) — the positive reference case.
- [x] Innovation register, DRL-tagged.
- [x] Durable docs — assessed; none warranted.
- [x] ADRs implied — none new; carried.
- [x] Coverage statement (A–J), two-pass.
- [x] Review-debt reconciliation + carry-forwards for R011.
- [x] RESUME STATE — n/a (single sitting).

---

*R010 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Two-pass complete; every finding anchors to a sha or `file:line`.*
