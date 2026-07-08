---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
review_id:      "RSPEC-discovery-triage"   # spec review, not an S/R-chain session
date:           "2026-07-08"
slug:           "review-of-discovery-architecture-triage-design"
parent_session: "F001"                     # the code under triage is F001's discovery feature
status:         "DONE"
task_domain:    "meta_review"
touches_money:  false
touches_trust_or_identity: false
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md"
resume_of:      "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · discovery-architecture-triage-design spec
### Target = `docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md`

> Persona: ZUKA Master Engineering Reviewer (`_REVIEW_TEMPLATE.md`). This audits a
> **spec/triage document**, not an S-chain session. It does not touch review debt
> (R021 for S021 remains owed on the S-chain). Naming note: the request said "S022
> reviewer," but S022 is `vendor-menu-templates` — unrelated to discovery.

## Ground truth

- Target: a triage decision + change spec over F001's City Pulse discovery
  (`lib/features/discovery/`), anchored to commit `298a427`.
- Verified against **current source** (`discovery_repository.dart`,
  `discovery_providers.dart`) and the **committed** test suite (`test/*.dart`, all
  in `298a427`) — the same commit the spec anchors to.
- Status of the code the spec reasons about: **already ahead of the spec's
  snapshot.** RF001-F1 (soft-degrade venue enrichment) is *already implemented*
  (`discovery_repository.dart:129-159`, `.timeout()` + empty-map on failure).

## Executive verdict

**CONCERNS** · constitutional-conformance **PASS**.

The **triage method and the DEFER / DON'T-DO reasoning are excellent** — a faithful,
correct application of YAGNI, Rule-of-Three, ADR-016, and §0-contract authority
(row 9 rightly overrules the external reviewer with the Bible). The two *code*
cheap wins (§3.1 parallelize, §3.3 centralize the 4am const) are real, safe, and
worth doing. Governance (§6) is correct: no ADR, DRL-neutral, zero-login
strengthened, routing right.

**But the single largest work item, §3.2 ("lock the composition logic with
tests"), rests on a stale ground-truth read.** Three of its four proposed test
areas already exist in the F001-committed suite; it proposes a *new* location that
fragments that suite; and it omits the one genuinely valuable test — a regression
guard for the still-open correctness bug **RF001-F2** in exactly the logic it
claims to "lock." **The one thing to do next: rework §3.2** to reconcile with the
existing suite and cover only what's actually missing (incl. RF001-F2).

---

## Findings register (most-severe first)

### SPEC-F1 · HIGH · lens F (testing) + E (scope/ground-truth) · CONFIRMED
**§3.2's "focused set (approved scope)" is ~75% redundant — the tests already exist,
committed in the very commit the spec anchors to (`298a427`).**
Mapping each §3.2 item to committed coverage:

| §3.2 item | Existing coverage | Verdict |
|---|---|---|
| 1 · `deriveGatheringState` edges (2h boundary, past-not-live, LIVE short-circuit) | `discovery_edges_test.dart:81-99`; LIVE short-circuit exercised in `discovery_composition_test.dart` | **covered** — except the **4am/midnight cutoff** + `toLocal()` timezone + explicit `startsAt==null` (genuinely missing) |
| 2 · band priority + dedup | `discovery_composition_test.dart` (full priority order, dedup-by-id, "B under Nearby not Tonight") | **covered** — except the "`where`-rejected item is not consumed" micro-invariant (`:59-61`) |
| 3 · `applyLens` (narrows, never invents live, empties drop) | `discovery_edges_test.dart:42-79` + `discovery_logic_test.dart:65-82` | **fully covered — redundant** |
| 4 · offline fallback (`asCached` on net error, cold rethrow) | `rpc_and_state_test.dart:108-133` | **fully covered — redundant** |

**Failure scenario (of the spec, not the code):** a build session executes §3.2 as
written → duplicates ~4 existing tests, and lands them under a *new*
`test/features/discovery/` tree that diverges from the established **flat `test/`**
layout — two parallel homes for discovery tests, coverage double-counted, the real
gap still open.
**Fix:** rewrite §3.2 to (a) name the existing files as the home, (b) add **only**
the genuinely-uncovered cases — the **4am Tonight cutoff across a midnight
boundary**, `toLocal()` correctness, `startsAt==null → scheduled`, and the
`where`-reject-does-not-consume invariant — and (c) SPEC-F2 below. Keep them in
`test/` (flat), not a new subtree.
**needs-ADR?** No.

### SPEC-F2 · MEDIUM · lens B (correctness) + F (testing) · CONFIRMED
**§3.2 claims to "lock the sacred composition logic" but omits the one open
correctness defect in that logic: RF001-F2.**
A gathering with `status='LIVE'` returned **only** by `discovery_feed` (not
`discovery_feed_nearby`) is placed in **no band**: Live Now is sourced solely from
`nearby`'s `live_now` section (`discovery_repository.dart:86`); the two
feed-sourced bands filter to `startingSoon`/`tonight` (`:90-104`) and
`deriveGatheringState` maps `'LIVE' → live` (`:198`), which neither band accepts.
Still true in current source; RF001-F2 (LOW-now, opens when the Map/radius screen
narrows `nearby`) is unclosed.
**Failure scenario:** a live gathering beyond `nearby`'s cap/radius but inside the
city-wide `feed` → invisible. A test-hardening pass that "locks" this logic without
a regression guard **cements the bug**.
**Fix:** §3.2 must add a composition test asserting a feed-only LIVE item lands in a
band (fold into Live Now, or a feed-sourced live fallback), *or* the spec must
explicitly sequence the RF001-F2 fix before/with the lock. This is the single
highest-value test the spec is missing.
**needs-ADR?** No.

### SPEC-F3 · LOW / ADVISORY · lens B (correctness) + I (Africa-first) · CONFIRMED
**§3.1's "error semantics preserved" holds for correctness but slightly regresses
the offline error *latency* — the sacred path.**
Today the two RPCs are sequential (`:33-40`); a `nearby` network failure throws
**immediately** → `CityPulseController._load` offline path. `Future.wait([...])`
with the default `eagerError: false` waits for the *slower* leg (up to the 10s
`kDefaultRpcTimeout`) before surfacing the error — so on a half-down backend the
"showing last-cached" ribbon appears later than it does now.
**Fix:** use `Future.wait([...], eagerError: true)` to preserve fast-fail on the
offline path (Dart discards the trailing error safely). Add this nuance to §3.1's
"error semantics preserved" bullet — the claim is true for *which* error
propagates, not for *how fast*.
**needs-ADR?** No.

### SPEC-F4 · LOW · lens B (correctness of the spec's own claim) · CONFIRMED
**§3.3 over-states what becomes a "named constant."** Band priority *order* is
imperative — the sequence of `addBand(...)` calls (`:85-109`) — and cannot become a
single named constant without restructuring composition. Only the
`Duration(days:1, hours:4)` 4am cutoff (`:213-215`) cleanly promotes to a const
beside `_startingSoonWindow` (`:12`). The spec already hedges ("as a documented
comment/const list") — tighten it so a build session doesn't over-engineer an
order-as-data refactor that §3.3 doesn't actually want (that's the row-4 DEFER).
**needs-ADR?** No.

### SPEC-F5 · ADVISORY · lens A/provenance (staleness) · CONFIRMED
**The framing "none of its findings is a defect … every finding was a *scaling*
concern, not a bug" (§1, provenance) inherits the external reviewer's summary
without reconciling RF001's own register.** RF001 recorded **two real correctness
findings** on this exact code: F1 (MEDIUM — venue enrichment could blank the feed;
*already fixed*) and F2 (LOW — the live-drop above; *still open*). The triage
neither cites nor absorbs them. A triage of a feature should reconcile against its
*own* prior master review, not only the pasted external one.
**Fix:** add one provenance line acknowledging RF001-F1 (closed) and RF001-F2
(open → folds into §3.2 per SPEC-F2).

---

## What is right (credit — do not re-litigate)

- **Rows 4–12 DEFER/DON'T-DO reasoning is constitutionally exemplary.** Rule-of-Three
  on the God-object split (row 4), the "seam already exists" test for DTOs (row 5),
  and especially **row 9** — correctly overruling the external reviewer because
  `models.dart:101` §0-contract 2 models a band's `layout` as declarative data, so
  "layout leaks into the repository" fights the Bible. This is the review doing its
  job: triage-against-the-constitution, not cargo-cult refactoring.
- **§3.1 and §3.3 are valid, safe cheap wins** (sequential awaits at `:33-40`
  confirmed; the 4am const is genuinely inline). Real, small, no behaviour change.
- **§4 decision-record discipline** (finding → trigger → first step) is a good,
  durable pattern — turns deferrals into decisions, not oversights.
- **§6 governance is correct:** no ADR (pure client refactor, no dep/schema/RPC/
  money/trust surface), DRL-neutral, zero-login *strengthened*, routing
  `event_discovery → zuka-backend` + `zuka-tester` per CLAUDE.md.

## Coverage statement (A–J)

- **A** Constitutional — PASS (no dep/stack/schema drift; DRL-neutral; zero-login
  strengthened; terminology clean). ✓
- **B** Correctness — SPEC-F2 (MED), SPEC-F3/F4 (LOW). ✓
- **C** Security & data-trust — N/A (no new surface; venue read already anon-public,
  soft-degrading). ✓
- **D** Architecture & stack fit — PASS (Supabase-native untouched; no premature
  infra; no new dep). ✓
- **E** Scope & readiness — the DEFER discipline is the spec's strength; SPEC-F1 is
  a *ground-truth* (not scope) miss. ✓
- **F** Testing integrity — SPEC-F1 (HIGH, redundancy + wrong home), SPEC-F2 (MED,
  missing the one bug-regression test). ✓
- **G** Prompt/spec quality — solid structure; the fixes above tighten §3.2/§3.3. ✓
- **H** Tooling/agent — routing correct; recommend the actual `zuka-tester`
  invocation reconcile against `test/*.dart` before writing §3.2 (would have caught
  SPEC-F1). ✓
- **I** Africa-first — zero-login strengthened; SPEC-F3 guards the offline latency. ✓
- **J** Innovation — none warranted; correctly all-defer. ✓

## Verdict & next step

**CONCERNS.** Approve and build **§3.1** (with `eagerError: true`, SPEC-F3),
**§3.3** (const-only, SPEC-F4), and the **§4 decision record** as-is. **Rework
§3.2** before building: reconcile with the committed `test/*.dart` suite, add only
the genuinely-missing edges (4am/midnight, `toLocal`, null-start,
where-reject-non-consumption), and add the **RF001-F2 regression guard** (SPEC-F2).
No ADR implied. Candidate build session: a small F-track cleanup (`Fxxx
discovery-cheap-wins`) — founder to schedule; do not start here.

```
REVIEW (spec) — DONE  (target discovery-architecture-triage-design)
Verdict:    CONCERNS · method excellent; §3.2 rests on stale ground truth
Findings:   0 CRIT / 1 HIGH / 1 MED / 2 LOW (+1 advisory)
Do-now:     §3.1 (eagerError:true) · §3.3 (const only) · §4 record
Rework:     §3.2 — dedupe vs committed test/*.dart; add 4am/midnight + RF001-F2 guard
Debt:       S-chain R021 (S021) still owed — untouched by this spec review
```
