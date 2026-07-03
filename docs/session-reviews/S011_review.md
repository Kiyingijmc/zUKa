---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R011"
date:           "2026-07-03"
slug:           "review-of-S011"
parent_session: "S011"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  true              # audits vendor payout PII + money posture (read-only)
touches_trust_or_identity: true   # audits vendor reputation vs trust red line (read-only)
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S011"
requested_target: "S011"          # debt-queue tail — last DONE build session
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R011** · target **S011**
### vendor-marketplace-foundation · reviewed 2026-07-03
### + CROSS-CUTTING SUMMARY of the S001–S011 review chain (this closes the debt queue)

Two-pass. S011 is the **last** DONE build session; this review both audits it and
synthesises the whole chain, since R011 clears the review-debt queue.

---

## Executive verdict (S011)

**PASS** · Constitutional conformance: **PASS (one reconciliation flag)** · Confidence: **CONFIRMED**.

S011 is the **security-maturity peak** of the chain. It introduced three
mutually-referential vendor tables and solved the resulting RLS recursion the right
way — **ADR-022**, a `SECURITY DEFINER STABLE` helper that computes cross-table
visibility once (bypassing RLS) so the policies never query each other — generalised
as a reusable primitive with a proper paper trail. Its `zuka-security` PII fix is the
most sophisticated code in the repo: `get_vendor_company()` returns `momo_number`
(payout PII) and `owner_person_id` (Identity-Graph join key) **only to the company
owner**, NULL to mere team members, after the session *tried and rejected* two wrong
approaches (`security_invoker` view; owner-view) with documented Postgres reasoning
verified on PG 17.6. Both gates ran and each caught a real bug — `zuka-reviewer` the
`create_gathering` `ends_at` NOT-NULL regression (an MVP-Proof-1 breaker), `zuka-security`
the momo/owner leak. `momo_number` is correctly kept **out** of the `VendorCompanyCreated`
event payload (PII-by-reference — the exact posture R002's `CONCEPT_EventStore_PII_Erasure`
recommends), and s011 **hard-fails** (23 `RAISE EXCEPTION`). Verified against `bcfc8cf`.

The one thing worth a ruling: `vendor_company.reputation NUMERIC(3,2)` is a numeric
reputation exposed to callers — reconcile it against SOUL red line 1 before it is ever
populated (F1). Dormant (NULL) at DRL-0, so no live issue.

**The one thing to do next (S011):** get a founder/Bible ruling on whether **vendor
reputation** is governed by the Person "trust is never a number" non-exposure rule or is
a distinct exposable marketplace metric — before reputation is computed (F1).

---

## Findings register — S011 (most-severe first)

### F1 · MEDIUM (conformance) · lens A · CONFIRMED (dormant) — numeric vendor reputation vs "trust is never a number"
- **Evidence:** `vendor_company.reputation NUMERIC(3,2)` (0.00–5.00, `…_vendor_company_team.sql:63`),
  returned by `get_vendor_company()` to owner **and** team members. SOUL red line 1 / Vol 11:
  trust is a *state*, never a number to the world; Person trust dimensions are non-exposable.
- **Failure scenario:** when reputation is actually computed and shown as a number, ZUKA is
  exposing a numeric reputation on an entity — brushing the spirit of the trust red line. It
  is *company* reputation (not Person trust) and only owner/members see it, so it may be a
  legitimately distinct metric — but **no ruling exists**. At DRL-0 it is NULL (dormant), so
  there is no live breach today.
- **Fix:** a founder/Bible ruling (does the trust-non-exposure invariant extend to vendor
  reputation?), captured in the vendor concept doc / an ADR, **before** any reputation
  computation session activates the column.
- **needs-ADR?** Possibly — when reputation is activated. Flag for `zuka-reality-checker`.

### F2 · LOW · lens D (DRY) · CONFIRMED — visibility logic computed in two places
- **Evidence:** `_vendor_company_ids_for_caller()` (ADR-022 helper, used by RLS) and
  `get_vendor_company()` both compute owner-or-member visibility, inline and independently.
- **Failure scenario:** the two can drift — a future change to "who can see a company" must
  be made in both or they disagree (a subtle authorization inconsistency).
- **Fix:** have `get_vendor_company()` reuse the helper (or a shared internal), so visibility
  is defined once.
- **needs-ADR?** No.

### F3 · ADVISORY · positive — what S011 did exceptionally well
- **ADR-022** — correct, generalised circular-RLS primitive with a paper trail; will pay off
  as more relationship entities (Vol 08/09) arrive.
- **The PII column-scoping fix** — SECURITY DEFINER curated read after rejecting two wrong
  approaches with live-verified Postgres reasoning; `momo_number` kept out of the event store.
- **Both gates caught real bugs** (ends_at regression; momo leak); grant hygiene correct
  throughout; s011 hard-fails. This is the maturity peak.

### F4 · ADVISORY · cross-ref R007-F1 — vendor money IS vendor-direct (contrast with tickets)
- S011 stores the vendor's `momo_number` for **direct payout** and tracks ZUKA's cut via
  `fee_cleared` — i.e. vendor money is **vendor-direct**, exactly the NPS-Act posture. This
  *sharpens* R007-F1: the codebase handles vendor settlement correctly but ticket settlement
  (into ZUKA's account) incorrectly — the ticket path is the outlier, reinforcing ADR-026.

### F5 · ADVISORY · cross-cutting — R004-F1 residual persists through S011
- This session's `create_gathering` redefinition (`fn_create_gathering_ends_at`) still does
  not `REVOKE EXECUTE … FROM PUBLIC` (consistent with R004-F1). Confirmed still open at the
  final build session; carried into the summary.

### F6 · ADVISORY · RECURRING — AI `Co-Authored-By` trailer (R001-F4). Cited, not re-litigated.

---

# ══════════════════════════════════════════════════════════════════
# CROSS-CUTTING SUMMARY — the S001–S011 review chain (R001–R011)
# ══════════════════════════════════════════════════════════════════

With R011 the review-debt queue is **clear**: S001–S011 all reviewed in order
(R001–R011). S012 remains un-reviewed only because it is still in progress (not DONE).

## 1 · The engineering maturity curve is steeply positive
The codebase visibly *learns*. Grant hygiene: S004 shipped the function-EXECUTE
"PUBLIC" trap (R004-F1, HIGH) → S005 *discovered* it → S006 onward apply
`REVOKE … FROM PUBLIC` consistently → S011 perfects curated-read PII scoping. Trap
awareness compounds the same way: `SET search_path`, Outbox RAISE-before-event (trap #3,
fixed & later verified in S007), RETURNS TABLE ambiguity (trap #4, S008), TOCTOU
advisory-lock (S010), circular-RLS (ADR-022, S011). **S007 (payments) and S011 (vendor
PII) are the two strongest sessions.**

## 2 · The one persistent weakness: test enforcement
Security tests were **NOTICE-only** (`0 RAISE EXCEPTION`) from **s005 through s009** —
so the constitutional trust-non-exposure test (s005) and the scanner-security test (s006)
**cannot fail on a regression**. Fixed at **s010/s011** (hard-fail, 14/23 exceptions) but
**forward-only** — never back-ported. **This is the single highest-leverage remaining fix**
(R005-F1 → R010-F1).

## 3 · Standing open items on HEAD (ranked)
| # | Item | Origin | Severity |
|---|------|--------|----------|
| 1 | Anon **check-in PIN brute-forceable** (no rate-limit/lockout, low bcrypt cost) | R006-F1 | **HIGH** |
| 2 | **Ticket settlement into ZUKA's account** (NPS-Act aggregator) → ADR-026 | R007-F1 | HIGH-conformance |
| 3 | **30-min expiry TTL** < MoMo confirm window → paid-but-expired tickets | R009-F2 | MED |
| 4 | Foundational **NOTICE-only tests** not back-ported (s005/6/8/9) | R005-F1/R010-F1 | MED |
| 5 | `gathering` **DRAFT visibility** — authenticated sees all organisers' drafts | R004-F3 | MED |
| 6 | `seed_trust_profile` **REVOKE not FROM PUBLIC** (verify PUBLIC ACL) | R005-F2 | MED (PLAUSIBLE) |
| 7 | **Unbounded anon feeds** (discovery_feed + _nearby) | R004-F4/R008-F1 | MED |
| 8 | `create/publish/go_live` **never REVOKE'd FROM PUBLIC** (mitigated by auth.uid) | R004-F1 resid | LOW |
| 9 | **Vendor reputation** vs "trust never a number" ruling | R011-F1 | MED (dormant) |
| 10 | Payment lookups **full-scan** `ticket` (no `tx_ref` index) | R007-F2 | MED |

## 4 · ADRs the chain review proposes
- **ADR-024** — ratify/remove governed dev-tooling (gstack/Superpowers/agency-agents/Ruflo),
  adopted un-ADR'd in `2c22cee` (R001-F5).
- **ADR-025** — event-store PII handling / erasure (append-only ⋂ DPPA); concept authored
  `CONCEPT_EventStore_PII_Erasure.md` (R002-F2).
- **ADR-026** — ticket-payment settlement & NPS-Act posture (subaccounts vs aggregator) (R007-F1).

## 5 · Tooling / process signal (lens H, chain-wide)
- The routing-table gates **work when run** — S010 is the reference case (all three caught
  real bugs). The lone lapse (S009, no gates) produced an unreviewed money-timing bug (R009-F2)
  and was self-corrected the next session. **`zuka-security` blind spots** the chain revealed:
  function-EXECUTE grants (S004), anon-endpoint abuse posture (S006), and the **`zuka-legal`
  money-routing lens** that never ran on payments (S007-F1). These three belong on the
  security/legal checklists.
- **Recommended standing DoD block** (the "anon/edge/money surface" additions proposed across
  R004–R009): gates-ran checkbox · tests hard-fail · every SECURITY DEFINER fn REVOKEs FROM
  PUBLIC + has an anon-denied test · every anon read is bounded · every money session states
  where funds settle · persist the filled checklist into the archive (R001-F2).

## 6 · Constitutional health
Append-only (ADR-015), forward-only migrations, DRL discipline (S008's explicit refusal of
DRL-3 ranking is exemplary), and locked terminology are **consistently honoured**. The two
constitutional CONCERNS are both money/trust-posture, not code: **ticket settlement** (F/R007)
and the **vendor-reputation-as-number** question (R011-F1). Neither is a live breach today.

## 7 · Recommended next moves (for the founder to schedule — not started here)
1. **One consolidation/security session**: back-port hard-fail tests (#4) + check-in throttle
   (#1) + REVOKE residuals (#8) + anon-feed clamps (#7) + `tx_ref` index (#10). Mechanical, high-value.
2. **ADR-026** (ticket settlement) + **ADR-024/025** — the constitutional decisions.
3. **R012** once S012 (offline-scanner-foundation) reaches DONE — the queue is otherwise clear.

---

## Coverage statement (S011, every lens A–J)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **PASS w/ F1** — append-only/forward-only honoured; vendor-reputation-number needs a ruling (dormant). |
| B · Correctness & logic | **PASS** — ends_at regression fixed w/ guard; circular RLS resolved; curated read correct. |
| C · Security & data-trust | **PASS (peak)** — momo/owner scoped to owner; momo out of event store; correct grants. |
| D · Architecture & stack fit | **PASS w/ F2** — ADR-022 primitive; only nit is duplicated visibility logic. |
| E · Scope & readiness | **PASS** — Session-A scope held; QR rotation (C2) correctly deferred. |
| F · Testing & verification | **PASS** — s011 hard-fails (23 exceptions); the debt is the un-back-ported foundational tests. |
| G · Prompt quality | **N/A→note** — the standing DoD block (§5 summary) is the template outcome. |
| H · Tooling/agent/framework | **POSITIVE** — both gates caught real bugs; chain-wide signal in §5. |
| I · Reality & Africa-first | **PASS** — vendor momo payout is MoMo-direct; no regression. |
| J · Innovation & forward advice | **DONE** — reputation ruling + settlement + back-port logged. |

## Review-debt reconciliation

- S011 **was** the tail of the debt queue; R001–R011 have now reviewed **every DONE build
  session S001–S011 in order**. **Review debt: CLEAR.**
- **Remaining:** only **S012** (offline-scanner-foundation), currently **in progress / not
  DONE** — it enters the queue when it reaches DONE (→ R012). No other debt.

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (S011 F1–F6): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening — standing DoD block synthesised (cross-cutting §5).
- [x] Tooling optimization report (lens H) — chain-wide signal.
- [x] Innovation register — reputation ruling / settlement / back-port (in summary).
- [x] Durable docs — assessed; none new (F1 → vendor concept/ADR when activated).
- [x] ADRs implied — ADR-024/025/026 consolidated in the summary.
- [x] Coverage statement (A–J), two-pass.
- [x] Review-debt reconciliation — **queue CLEAR**; only S012 remains (not DONE).
- [x] Cross-cutting S001–S011 summary authored.
- [x] RESUME STATE — n/a (single sitting).

---

*R011 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and ADRs
decide. Two-pass complete; the S001–S011 review chain is closed. Every finding anchors to
a sha or `file:line`.*
