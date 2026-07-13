---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F004"               # FLUTTER TRACK — a PARALLEL track, NOT the
                                    # vendor S-chain. Renumbered F003→F004 to
                                    # deconflict: F003 is organiser-identity-
                                    # provisioning (FLUTTER_NEXT.md), written by
                                    # F002 at its conclusion. This discovery-cheap-
                                    # wins draft takes the next free F-number, F004.
date:          "2026-07-08"
slug:          "discovery-cheap-wins"
parent_session: "F001"             # grounded on F001's discovery feature; consumes
                                   #   the RSPEC-discovery-triage review + RF001-F2
status:        "DONE"              # PLANNED → IN_PROGRESS → DONE | BLOCKED
                                   # Executed on feat/discovery-cheap-wins, merged
                                   # to main f186019; reviewed RF004 (CONCERNS);
                                   # finalized + all RF004 findings closed by F004B
                                   # 2026-07-13 (see §8 Finalization Record).
task_domain:   "event_discovery"   # client refactor + tests over lib/features/discovery/
touches_money: false               # pure client presentation logic; no money
touches_trust_or_identity: false   # no auth/trust/identity surface
drl_impact:    "none"              # thresholds stay client presentation choices; no intelligence
touches_dormant_capability: "none" # City Pulse discovery, a shipped MVP surface
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Flutter Track · F004 · 2026-07-08 · "discovery-cheap-wins"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: **F001** (City Pulse feed) → **RF001** (master review) → the external
> architecture review → **triage spec** (`docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md`)
> → **RSPEC-discovery-triage** (this review: `docs/session-reviews/RSPEC-discovery-triage.md`).
> This session **executes the triage's approved changes, as corrected by that review.**
>
> **This is the PARALLEL Flutter track, decoupled from the vendor S-chain.**
> Do NOT touch `docs/sessions/NEXT.md` (the vendor chain's pointer). Do NOT touch
> `supabase/migrations/`, any RPC, or any schema — this is a **client-only** change.
>
> **Why this, now.** The triage found F001's discovery is 8.5–9/10 for an MVP and
> almost everything is correctly DEFERRED. What remains are **three small, safe
> wins** plus **one real bug guard**. The design is already done — the spec §3 +
> the review are the contract. No brainstorm, no design pass: **build to the
> corrected spec.**
>
> **Framework (reach-for):** **TAG** (tightly-scoped task — the thinking is
> already in the spec + review) with a **SOLVE** only if the §2 test-reconciliation
> surprises you. This is execution, not exploration.
>
> **Do the CORRECTED §3, not the spec verbatim.** The review (RSPEC-discovery-
> triage) found the spec's §3.2 rests on a stale read of the test suite. Where this
> prompt and the spec's §3.2 disagree, **this prompt wins** (it carries the review's
> corrections). §3.1, §3.3, §4 of the spec stand as written (with the small SPEC-F3/
> F4 tweaks below).

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, locked terminology (**Gathering** not Event). The
   three MVP proofs are sacred: this session **strengthens** proof #2 (zero-login
   discovery — faster feed) and must not regress it.
2. `CLAUDE.md` — operating contract (locked stack; WSL2 watch-outs). Note **YAGNI /
   Rule-of-Three / ADR-016** — they are why almost everything here is DEFERRED.
3. The **triage spec** `docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md`
   — the change contract. §2 triage table (verdicts), §3 (the change spec), §4
   (decision record), §5 (out of scope), §6 (governance: **no ADR**).
4. The **review** `docs/session-reviews/RSPEC-discovery-triage.md`
   (RSPEC-discovery-triage) — the corrections you MUST apply: SPEC-F1 (don't
   duplicate existing tests), SPEC-F2 (add the RF001-F2 guard), SPEC-F3 (`eagerError`),
   SPEC-F4 (const only, not order-as-data).
5. `docs/session-reviews/RF001.md` — **RF001-F2** (the open live-drop bug you
   fix here) and RF001-F1 (already fixed in `_venueNames` — do not re-do it).
6. The code: `lib/features/discovery/discovery_repository.dart`,
   `lib/features/discovery/discovery_providers.dart`, and the **existing committed
   test suite** `test/discovery_composition_test.dart`, `test/discovery_edges_test.dart`,
   `test/discovery_logic_test.dart`, `test/rpc_and_state_test.dart` — you EXTEND
   these, you do not create a parallel test tree.

Confirm in one line that context is live + state ZUKA's identity in your own
words. Then PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — report a pass/fail table)

Standard checks (real repo at root, NOT `migmatNails/zukabible`; nine
`.claude/agents/`; `docs/sessions/_INDEX.md` present). Then these **F003-specific
ground-truth gates** — the review's central finding was a stale read of the test
suite, so PROVE the current state before writing a line:

```bash
# (a) The three cheap-win anchors are where the spec says:
sed -n '33,40p'   lib/features/discovery/discovery_repository.dart   # sequential awaits (§3.1)
sed -n '12p'      lib/features/discovery/discovery_repository.dart   # _startingSoonWindow const (§3.3 home)
sed -n '211,217p' lib/features/discovery/discovery_repository.dart   # inline 4am cutoff (§3.3)

# (b) RF001-F2 still open — feed-only LIVE lands in no band:
sed -n '85,109p'  lib/features/discovery/discovery_repository.dart   # Live Now sourced only from nearby 'live_now'
sed -n '198p'     lib/features/discovery/discovery_repository.dart   # deriveGatheringState: 'LIVE' → live

# (c) WHAT ALREADY EXISTS (the SPEC-F1 correction — do NOT duplicate these):
grep -n "deriveGatheringState\|applyLens\|asCached\|priority\|dedup\|Tonight\|toLocal\|hours: 4" \
  test/discovery_composition_test.dart test/discovery_edges_test.dart \
  test/discovery_logic_test.dart test/rpc_and_state_test.dart

# (d) Baseline green before you touch anything:
~/development/flutter/bin/flutter analyze lib/ test/
~/development/flutter/bin/flutter test test/discovery_composition_test.dart \
  test/discovery_edges_test.dart test/discovery_logic_test.dart test/rpc_and_state_test.dart
```

Report the table + a one-paragraph ground-truth summary that **explicitly states,
per §3.2 area, what is ALREADY covered vs genuinely missing** (that reconciliation
IS the task's hard part). Continue only on all-pass baseline.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Ship the discovery **cheap wins** from the triage — parallelize the
two feed RPCs, centralize the 4am threshold, record the deferred triggers, and
**close the test gaps that actually exist** (incl. the RF001-F2 regression guard) —
all client-only, no behaviour change except a faster feed + one bug fixed.

**Why it matters / what it unblocks:** it makes the sacred zero-login feed faster
on 3G and hardens the composition/temporal logic against future refactors — without
building any of the (correctly deferred) abstraction the external review pushed.

**Exact scope — four deliverables:**

1. **§3.1 · Parallelize the two RPCs.** `discovery_repository.dart:33-40`: replace
   the two sequential `await`s with **`Future.wait([...], eagerError: true)`**, then
   cast as today. Venue enrichment still awaits both (it needs ids from both).
   - **SPEC-F3 correction — `eagerError: true` is mandatory**, not the default. It
     preserves *fast-fail* on the sacred offline path: a `nearby` network failure
     surfaces its `ZukaRpcException` immediately (→ `CityPulseController._load`
     offline last-cached path) instead of waiting out the slower leg's 10s timeout.
   - All-or-nothing is retained deliberately (a coherent offline state beats a
     half-feed). Partial-degrade stays OUT (§5).
   - **Verify:** the `[ZUKA-PERF]` marker in `_load` shows a lower feed-load ms;
     item/band counts unchanged.

2. **§3.3 · Centralize the 4am cutoff — const only (SPEC-F4).** Promote the inline
   `Duration(days:1, hours:4)` (`:213-215`) to a named const beside
   `_startingSoonWindow` (`:12`), tagged as a tunable client threshold. **No
   behaviour change.** Band priority *order* stays imperative (the sequence of
   `addBand` at `:85-109`) with one clarifying comment — **do NOT** refactor it into
   an order-as-data structure (that is the row-4 God-object DEFER; building it here
   is scope creep).

3. **§4 · Decision record.** Capture triage rows **4–8** (the five deferred
   triggers) as a durable `DEFERRED:` block at the top of
   `discovery_repository.dart` (or a sibling `test`-free `lib/features/discovery/DECISIONS.md`
   — pick one, state why). Each entry = *finding → trigger → first step when
   triggered*. So the deferrals are a decision, not an oversight.

4. **§3.2 (REWORKED per SPEC-F1 + SPEC-F2) · Close only the REAL test gaps, in the
   EXISTING files.** Do NOT create `test/features/discovery/`; extend the flat
   `test/` suite. Add ONLY what the preflight proved missing:
   - **Temporal edges not yet covered** (into `test/discovery_edges_test.dart`'s
     `deriveGatheringState` group): the **Tonight 4am cutoff across a midnight
     boundary**; **`toLocal()` timezone** correctness; **`startsAt == null →
     scheduled`**. (The 2h boundary + past-not-live are already covered — do not
     re-add.)
   - **The `where`-reject-does-not-consume invariant** (`:59-61`) — a composition
     test where an item rejected by a band's `where` is still available to a later
     band. (Priority order + dedup are already covered by
     `discovery_composition_test.dart` — do not re-add.)
   - **RF001-F2 fix + regression guard (SPEC-F2 — the one high-value item):** fix
     the live-drop — fold a `status='LIVE'` item present only in `discovery_feed`
     (not `nearby`) into **Live Now** (or a feed-sourced live fallback band) so it
     is placed in a band. Then add a composition test asserting a feed-only LIVE
     item appears. **Fix first, then the test passes** (a guard alone would fail on
     the live bug).
   - `applyLens` and offline-fallback (`asCached`/cold-rethrow) are **already fully
     covered** — add nothing there.

**Explicitly OUT of scope (do NOT touch — these are the triage's DEFER / DON'T-DO):**
- Splitting `DiscoveryRepository`, DTOs (`NearbyRow`→`FeedItem`), server/app config
  for thresholds, an immutable controller-state class, a location service
  abstraction (triage rows **4–8**, DEFERRED with triggers — not now).
- `BandLayout` out of the repo, feature-module reorg, isolates, venue memoization
  (rows **9–12**, DON'T-DO — the code/Bible already answers them).
- **Partial-RPC-degrade** (show feed if only one leg fails), any server-side config
  channel, real geolocation, broader widget tests (spec §5).
- **Any** backend/RPC/schema/migration change; any new dependency; any second
  discovery screen; anything touching money/trust/identity.

> Scope discipline (ADR-027): the deliverable is **one `Future.wait` edit + one
> const + one decision block + a fix + ~4-5 focused tests in existing files.** If
> you find yourself adding an abstraction, a new table, a config channel, or a new
> test directory — stop; that's a DEFER row. Log any discovered follow-on for a
> later session (§6), don't absorb it.

**Relevant references:** the spec (§3/§4/§6), the review (SPEC-F1..F4), RF001-F2,
ADR-016 (modular monolith — extract only on a trigger), ADR-028 (the shell, reused),
ADR-015 (corrections append — but this session writes no events).

---

## 3 · EXECUTION RULES

- **Build to the corrected spec — no re-design.** The thinking is done; where this
  prompt and the spec's §3.2 differ, this prompt (the review's corrections) wins.
- **Ground-truth the tests before writing any.** The whole point of SPEC-F1 is that
  three of the spec's four test areas already exist. A test you add that duplicates
  a committed one is a defect in THIS session.
- **`eagerError: true`** on the `Future.wait` — this is the SPEC-F3 correctness
  point, not a style choice.
- **No behaviour change except (a) faster feed and (b) the RF001-F2 fix.** Item/band
  counts on the existing composition test must be unchanged except where the F2 fix
  intentionally places a previously-dropped item (update that test's expectation
  with a comment citing RF001-F2).
- **Reuse F001 patterns** — pure/`static` functions unit-tested directly, fake RPC
  client (`_CannedRpc` in `discovery_composition_test.dart`), enforcing `expect`.
- **Africa-first** — the change must lower, never raise, feed latency; prove it with
  the `[ZUKA-PERF]` marker.

---

## 4 · DEFINITION OF DONE (fill in; do not claim done with unchecked boxes)

- [ ] **§3.1** — `Future.wait([...], eagerError: true)` in `loadCityPulse`; venue
      enrichment still awaits both; offline path (`ZukaRpcException`→last-cached)
      unchanged; `[ZUKA-PERF]` shows a lower feed-load ms; counts unchanged.
- [ ] **§3.3** — 4am cutoff is a named const beside `_startingSoonWindow`; no
      behaviour change; band order left imperative (comment only, NOT order-as-data).
- [ ] **§4** — the five deferred triggers recorded (`DEFERRED:` block or DECISIONS.md),
      each finding→trigger→first-step.
- [ ] **§3.2 reworked** — ONLY the genuinely-missing tests added, in the EXISTING
      flat `test/` files (no `test/features/discovery/` tree); no duplication of the
      already-covered `applyLens`/offline/2h-boundary/priority/dedup cases.
- [ ] **RF001-F2 CLOSED** — feed-only LIVE item now placed in a band; a regression
      test asserts it; the composition test's counts updated with an RF001-F2 comment.
- [ ] **Green with teeth** — `flutter analyze` clean; the full discovery test set
      passes; new assertions are enforcing (`expect`, not a log); show one deliberate
      break → red to prove the F2 guard has teeth, then revert.
- [ ] **proof #2 not regressed** — City Pulse still renders zero-login; grep shows no
      `.auth`/sign-in introduced.
- [ ] Forward-only commit(s), no AI trailer, **Flutter/test/docs paths
      explicit-staged** (do NOT sweep in `assets/brand/` regenerations or vendor-chain
      files).

### 4a · Standing DoD (apply what this task triggers)
- [ ] **Gates ran — name each + verdict** (or founder-waived by name): **`zuka-backend`**
      LEAD (the `Future.wait`/`eagerError` error-semantics + no RPC/signature change),
      **`zuka-tester`** co-lead (the dedupe-vs-existing reconciliation + F2 teeth),
      **`zuka-reality-checker`** (no DEFER-row creep, no new dep/screen/table).
      **`zuka-designer` N/A** (no visual change). **`zuka-security` light/N/A** (no new
      surface; confirm no auth/secret introduced).
- [ ] **Tests enforce, not narrate** — every new claim hard-asserts.
- [ ] **No out-of-scope files** — git diff is `lib/features/discovery/**` + `test/**`
      (+ this doc + `_INDEX.md`); no `supabase/`, no RPC, no new dep, no money/trust.

---

## 5 · CONCLUSION GATE

0. **Finalize-or-it-didn't-happen (blocking):** (a) committed forward-only, no AI
   trailer, explicit-path staged; (b) recorded — this file `status: DONE` + filled
   §4/§4a + §7 appended; (c) indexed — a build row in `_INDEX.md`, flagged
   **Flutter track F003**.
1. Show the filled §4/§4a.
2. 4–6 line summary: parallelized feed (measured ms delta), the 4am const, the
   decision record, the test gaps closed, and **RF001-F2 closed** — plus that proof
   #2 still holds.
3. **Ask the founder to confirm explicitly.** Wait for "confirmed" before writing
   the next prompt.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm)

On confirm: finalize this record to
`docs/sessions/archive/F003-2026-07-08-discovery-cheap-wins.md`; append a build row
to `_INDEX.md` (**Flutter track**; carry any discovered follow-on — e.g. the DEFER
rows' triggers, or a `zuka-designer` §1-fidelity pass still owed from RF001-F4);
write the next **F0NN** prompt from `docs/sessions/_TEMPLATE.md` and refresh
`docs/sessions/FLUTTER_NEXT.md`. **Deconflict the number with F002's own next-id
first** (F002 is IN_PROGRESS; if it has minted F003/F004, take the next free one).
**Do NOT touch `docs/sessions/NEXT.md`** (the vendor chain's). Record that **RF003**
is owed. Commit forward-only.

Natural next Flutter steps (founder picks): resume/finish **F002** (Go Live, proof
#1) if still in progress; the **3-tap ticket** (proof #3); or **Nearby/Map** (needs
a Mapbox/geolocation ADR — and it is the trigger that promotes triage rows 5/8).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
FLUTTER F003 — <status>
Did:        <one line — discovery cheap wins: parallel feed + 4am const + decision record + real test gaps + RF001-F2 closed>
Changed:    lib/features/discovery/** · test/** · this doc · _INDEX.md
Commit:     <sha>
Perf:       feed-load <before>ms → <after>ms (measured, [ZUKA-PERF])
Next:       FLUTTER F0NN — "<slug>"  (docs/sessions/FLUTTER_NEXT.md; deconflict vs F002)
Audit:      _INDEX.md updated (Flutter track) · RF003 owed · RF001-F2 now closed
Watch-outs: <eagerError kept fast-fail? · any DEFER-row temptation logged not built>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. The design was already done — this executes it faithfully,*
*including the review's corrections. Subordinate to SOUL.md and ZukaBibleV4.*
*The vendor S-chain runs in parallel and untouched. The city just came alive —*
*this keeps its heartbeat fast.*

---

## 8 · FINALIZATION RECORD — appended by F004B (2026-07-13)

> F004 shipped its code to `main` but was never finalized, and its review **RF004
> (CONCERNS)** left one real defect open on `main`. Session **F004B**
> (`discovery-offline-fastfail-and-f004-finalize`) discharges RF004 in full and
> finalizes F004. This record is the honest close.

### What F004 actually shipped (verified in RF004 against source)
- **§3.1** parallelized the two feed RPCs with `Future.wait`
  (`discovery_repository.dart`).
- **§3.3** centralized the 4am cutoff as the `_tonightCutoff` const; band priority
  left imperative (no order-as-data creep).
- **§4** the five deferred triggers as an in-code `DEFERRED:` decision block.
- **§3.2** temporal-edge + where-reject-consumption tests (enforcing, not NOTICE).
- Merged to `main` at `f186019` (hand-resolved 8-commit merge); `flutter analyze`
  clean, suite 62/1/0 at review time.

### RF004 findings — disposition (all closed by F004B)
- **RF004-F1 (MED) — CLOSED by F004B.** F004 shipped deliverable 1 **without** the
  mandatory `eagerError: true`, so on a half-down backend the sacred zero-login
  offline path could wait up to the full 10s `kDefaultRpcTimeout` before failing
  over. F004B added `eagerError: true` at the `Future.wait` and **rewrote the
  `:51-69` comment** to state the true trade-off (`Future.wait` is all-or-nothing
  under *both* modes — it never returns partial data; `eagerError: true` exists
  only to **fast-fail the offline-path latency**). The old "a coherent offline
  state beats a half-populated feed" rationale was a non-sequitur and was deleted.
  Pinned by a new **offline-fast-fail** test with teeth (see below).
- **RF004-F2 (LOW) — provenance recorded here.** F004's deliverable 4 (fix the
  RF001-F2 live-drop + add a regression guard) was **not authored by F004**. The
  fold-in (`discovery_repository.dart` Live-Now composition) and its guard
  (`discovery_composition_test.dart`, "feed-only LIVE folds into Live Now") were
  authored **on `main` by `e1c40e7`** (an F-track cleanup) and only *united* with
  F004 by the review session's merge. The merged tree is correct and RF001-F2 is
  closed and guarded — but **F004 does not own that fix**. No future session should
  assume it does. No code action required.
- **RF004-F3 (LOW) — CLOSED by F004B.** This draft is flipped `status: DONE`,
  archived as `archive/F004-2026-07-08-discovery-cheap-wins.md`, and given a build
  row in `_INDEX.md` (the `RF004` ledger row already existed and was not
  duplicated).
- **RF004-F4 (ADVISORY) — CLOSED by F004B, with a correction to its premise.** The
  review asked for a test proving a `…Z` UTC start ~3h before the local 4am cutoff
  buckets as `tonight` by Kampala (UTC+3) time. On close analysis, **`.toLocal()`
  at `deriveGatheringState` (`:243`) is effectively a no-op for output**: every
  downstream use of the converted value goes through `DateTime.difference` and
  `DateTime.isBefore`, both of which Dart computes on the absolute instant
  (independent of the `isUtc` flag), and the only wall-clock boundary (the 4am
  `cutoff`) is derived from `now`, not from `startsAt`. A literal "UTC 3h before
  4am ⇒ tonight" assertion is therefore **host-timezone-dependent** (passes on a
  UTC CI box, fails on a Kampala box) and has no teeth against removing
  `.toLocal()`. F004B instead added a **deterministic, host-independent** test
  (`discovery_edges_test.dart`) asserting a `…Z` UTC start and the same instant
  expressed as local bucket **identically** (and as `tonight`) — the real invariant
  that protects Kampala users, and one that has teeth against a refactor that
  starts reading wall-clock components instead of instants. `.toLocal()` was left
  in place (harmless; documents intent) — removing it is unrequested scope.

### F004B verification (2026-07-13)
- `flutter analyze` on the touched files — **clean** (No issues found).
- Two new tests added: **offline-fast-fail** (`discovery_composition_test.dart`) —
  fast-failing `discovery_feed_nearby` + a never-completing `discovery_feed`,
  asserting the network exception surfaces under a 2s bound; **teeth proven** —
  reverting `eagerError: true` reddens it with the predicted `TimeoutException`.
  Plus the **UTC≡local** toLocal test (`discovery_edges_test.dart`).
- Full suite: **97 passed / 1 skipped** (skip = Supabase-only `live_zero_login`,
  CI-run). Zero `pubspec.yaml` change; no ADR.
- Gates (F004B): **`zuka-reviewer` PASS** (real subagent — independently confirmed
  the offline-path fix + corrected comment are truthful about `Future.wait`
  semantics, ADR-028 untouched, finalization bookkeeping correct, and re-derived
  the `.toLocal()` no-op reasoning from source; 2 non-blocking advisories, A1 folded
  in), **`zuka-reality-checker` CLEAN** (real subagent — no scope creep, client-only,
  resisted both temptations: removing `.toLocal()` and touching the F005 shell;
  endorsed the RF004-F4 substitution as narrowing-toward-correctness),
  **`zuka-tester` MET inline** (the RF004-H Flutter-aware verification the SQL-first
  gates can't give: mutation-proven teeth — reverting `eagerError` reddens the
  offline-fast-fail test with the predicted `TimeoutException`; restored → green;
  full suite **97 pass / 1 skip**). **Review owed: RF004B.**
