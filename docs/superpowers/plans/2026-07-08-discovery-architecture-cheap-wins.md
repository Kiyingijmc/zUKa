# Discovery Architecture Cheap-Wins Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the three approved cheap wins from the F001 discovery architecture triage — parallelize the two discovery RPCs, lock the bug-prone temporal + band-composition logic with focused tests, and centralize the last magic thresholds — plus a durable record of the five deferred triggers.

**Architecture:** Pure client-side refactor of the City Pulse discovery feature (`lib/features/discovery/`). No new dependency, no stack change, no schema/RPC change, no behavior change except a faster feed. Every change is guarded by the existing + new pure-Dart tests. Source spec: `docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md`.

**Tech Stack:** Flutter (Dart SDK ^3.11.5), Riverpod, `flutter_test`. Test runner: `flutter test <path>`.

## Global Constraints

- **No new dependency, no ADR** — pure refactor within the ADR-028 authorised set. Do not add packages.
- **No behavior change** except the feed loading faster (Task 1). Tests exist to prove behavior is unchanged.
- **Follow the established test pattern:** tests are flat files in `test/` (e.g. `test/discovery_edges_test.dart`), NOT a nested `test/features/discovery/` dir. Extend existing files; do not create new test files.
- **DRY:** `applyLens` and the offline STATE branches are already covered (`test/discovery_edges_test.dart`, `test/discovery_logic_test.dart`, `test/city_pulse_states_test.dart`). Do not re-test them.
- **Locked terminology:** Gathering (not Event), Person (not User). Money in UGX integer minor units.
- **Sacred MVP proof:** zero-login discovery must not regress — Task 1 strengthens it.
- All timestamps in new tests use local `DateTime(...)` and `now.add(...)` for determinism (matches the existing suite; avoids TZ-flaky assertions).

---

### Task 1: Parallelize the two discovery RPCs

**Files:**
- Modify: `lib/features/discovery/discovery_repository.dart:33-40`
- Guard (existing, do not edit): `test/discovery_composition_test.dart`

**Interfaces:**
- Consumes: `ZukaRpcClient.call(String fn, {Map<String,dynamic>? params})` → `Future<dynamic>` (a `List` for these table-returning RPCs).
- Produces: no signature change. `loadCityPulse(...)` still returns the identical `CityPulseSnapshot`; only the two RPC round-trips now overlap.

This is a refactor: the guarantee is *behavior-identical, timing-improved*. The existing composition test (`bands compose in priority order, each gathering shown once`) already fires both RPCs through a canned client and asserts rows from **both** appear — so it fails if either RPC is dropped. We use it as the characterization guard.

- [ ] **Step 1: Establish the green baseline**

Run: `flutter test test/discovery_composition_test.dart`
Expected: PASS (1 test). This is the behavior we must preserve.

- [ ] **Step 2: Replace the sequential awaits with `Future.wait`**

In `lib/features/discovery/discovery_repository.dart`, replace lines 33–40 (the two sequential `await _rpc.call(...)` statements) with:

```dart
    // Both RPCs are anon-callable (zero-login) and already bounded server-side
    // (S014). They share no inputs, so fire them together — this halves the
    // network wait on the zero-login discovery path (a sacred MVP proof).
    // Venue enrichment below still awaits both. Error semantics are unchanged:
    // if either RPC throws, Future.wait surfaces it and it propagates to
    // CityPulseController's offline path exactly as before (all-or-nothing is
    // deliberate — a coherent offline state beats a half-populated feed).
    final results = await Future.wait([
      _rpc.call(
        'discovery_feed_nearby',
        params: {'p_lat': lat, 'p_lng': lng, 'p_limit_n': limit},
      ),
      _rpc.call(
        'discovery_feed',
        params: {'p_limit_n': limit, 'p_offset_n': 0},
      ),
    ]);
    final nearbyRaw = results[0] as List<dynamic>;
    final feedRaw = results[1] as List<dynamic>;
```

Leave the following two lines (`final nearby = nearbyRaw.cast<...>()` / `final feed = feedRaw.cast<...>()`) untouched.

- [ ] **Step 3: Verify behavior is preserved**

Run: `flutter test test/discovery_composition_test.dart`
Expected: PASS (1 test), unchanged from Step 1.

- [ ] **Step 4: Verify analyzer is clean**

Run: `flutter analyze lib/features/discovery/discovery_repository.dart`
Expected: `No issues found!`

- [ ] **Step 5: Commit**

```bash
git add lib/features/discovery/discovery_repository.dart
git commit -m "perf(discovery): parallelize the two City Pulse RPCs

Fire discovery_feed_nearby and discovery_feed together via Future.wait
instead of sequentially — halves the network wait on zero-login discovery.
Behavior-identical (composition test unchanged); error/offline semantics
preserved (all-or-nothing). Spec: discovery-architecture-triage §3.1."
```

---

### Task 2: Lock `deriveGatheringState` temporal edges with tests

**Files:**
- Modify: `test/discovery_edges_test.dart` (extend the existing `group('deriveGatheringState — boundary + past-start edges', ...)`)

**Interfaces:**
- Consumes: `static GatheringState DiscoveryRepository.deriveGatheringState(String status, DateTime? startsAt, bool isLive, DateTime now)`.

These are **characterization tests** of already-shipped logic — they are expected to PASS on first run and exist to catch future regressions in the bug-prone branches the F001 suite left open (the `LIVE`/`isLive` short-circuit, null start, and the Tonight 4am-across-midnight cutoff). If any test unexpectedly FAILS, stop and treat it as a real latent bug (switch to superpowers:systematic-debugging) — do not adjust the assertion to match.

- [ ] **Step 1: Add the edge tests**

Inside `test/discovery_edges_test.dart`, in the `group('deriveGatheringState — boundary + past-start edges', () { ... })` block, after the existing two tests (before the group's closing `});`), add:

```dart
    test('status LIVE short-circuits even a far-future start', () {
      // Existing rule (repo line ~198): status=="LIVE" forces live before any
      // temporal check. Pin it so the short-circuit can't silently regress.
      expect(
        DiscoveryRepository.deriveGatheringState(
            'LIVE', now.add(const Duration(days: 5)), false, now),
        GatheringState.live,
      );
    });

    test('isLive flag short-circuits regardless of status/start', () {
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', now.add(const Duration(days: 5)), true, now),
        GatheringState.live,
      );
    });

    test('a null start is scheduled, never live/soon/tonight', () {
      expect(
        DiscoveryRepository.deriveGatheringState('PUBLISHED', null, false, now),
        GatheringState.scheduled,
      );
    });

    test('later-today (past the 2h window, before 4am cutoff) is Tonight', () {
      // now is 19:00; +4h = 23:00 same day → outside Starting Soon, inside Tonight.
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', now.add(const Duration(hours: 4)), false, now),
        GatheringState.tonight,
      );
    });

    test('after midnight but before the 4am cutoff is still Tonight', () {
      // 01:00 the next day — the across-midnight case nightlife depends on.
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', DateTime(2026, 7, 7, 1, 0), false, now),
        GatheringState.tonight,
      );
    });

    test('past the 4am cutoff falls back to scheduled', () {
      // 05:00 the next day — beyond Tonight's cutoff → scheduled.
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', DateTime(2026, 7, 7, 5, 0), false, now),
        GatheringState.scheduled,
      );
    });
```

- [ ] **Step 2: Run the tests**

Run: `flutter test test/discovery_edges_test.dart`
Expected: PASS (all tests — the 4 pre-existing + 6 new). If any NEW test fails, stop and debug the repository logic (do not edit the assertion).

- [ ] **Step 3: Commit**

```bash
git add test/discovery_edges_test.dart
git commit -m "test(discovery): pin deriveGatheringState edges (LIVE short-circuit, null start, Tonight 4am-across-midnight)

Characterization tests locking the bug-prone temporal branches the F001
suite left open. Spec: discovery-architecture-triage §3.2."
```

---

### Task 3: Lock the "rejected item is not consumed" composition invariant

**Files:**
- Modify: `test/discovery_composition_test.dart` (add one test to the existing `main()`)

**Interfaces:**
- Consumes: `DiscoveryRepository.loadCityPulse({required double lat, required double lng, int limit, DateTime? nowOverride})`; the file-local `nearby(...)` / `feed(...)` row builders and the `_CannedRpc` class already defined in this file.

This pins the subtle invariant documented at `discovery_repository.dart:59-61`: an item **rejected** by a band's `where` predicate must NOT be added to `placed`, or later bands are starved. We feed a single `feed` item that is *Tonight* (rejected by Starting Soon's `where`) with no nearby counterpart, and assert it still lands in the Tonight band.

- [ ] **Step 1: Add the invariant test**

In `test/discovery_composition_test.dart`, immediately before the final closing `}` of `void main()` (after the existing `test('bands compose in priority order...')` closes), add:

```dart
  test('an item rejected by Starting Soon is not consumed — Tonight still gets it',
      () async {
    // One feed-only gathering, +6h from now (01:00 next day): outside the 2h
    // Starting Soon window, inside the Tonight cutoff. If the Starting Soon
    // `take` wrongly marked it `placed` on rejection, Tonight would be empty.
    final canned = {
      'discovery_feed_nearby': <Map<String, dynamic>>[],
      'discovery_feed': [feed('T', 'PUBLISHED', const Duration(hours: 6))],
    };

    final repo = DiscoveryRepository(
      _CannedRpc(canned),
      SupabaseClient('http://localhost', 'k'),
    );
    final snap = await repo.loadCityPulse(lat: 0, lng: 0, nowOverride: now);

    expect(snap.bands.map((b) => b.title), ['Tonight']);
    expect(snap.bands.single.items.single.id, 'T');
    expect(snap.totalCount, 1);
  });
```

- [ ] **Step 2: Run the test**

Run: `flutter test test/discovery_composition_test.dart`
Expected: PASS (2 tests). If the new test fails, stop and debug the `take`/`placed` logic (do not edit the assertion).

- [ ] **Step 3: Commit**

```bash
git add test/discovery_composition_test.dart
git commit -m "test(discovery): pin the reject-does-not-consume band invariant

A gathering rejected by Starting Soon's predicate must still reach Tonight
(repo lines 59-61). Spec: discovery-architecture-triage §3.2."
```

---

### Task 4: Centralize the remaining thresholds as named constants

**Files:**
- Modify: `lib/features/discovery/discovery_repository.dart` (the top-of-file const region near line 12, and `_isTonight` near line 211, and the composition site near line 85)

**Interfaces:**
- No public interface change. `deriveGatheringState` / `_isTonight` signatures unchanged; behavior unchanged (guarded by Task 2's Tonight tests + Task 3).

Pure tidy: promote the implicit `Duration(days: 1, hours: 4)` Tonight cutoff to a named constant beside `_startingSoonWindow`, and document the band priority order in one place. No numbers change.

- [ ] **Step 1: Add the named Tonight-cutoff constant**

In `lib/features/discovery/discovery_repository.dart`, directly below the existing `const _startingSoonWindow = Duration(hours: 2);` (and its doc comment), add:

```dart

/// "Tonight" = later today, extending to a 4am next-day cutoff (Kampala
/// nightlife runs past midnight). Tunable client threshold, kept here beside
/// [_startingSoonWindow] so both live in one place (§1.6 client thresholds).
const _tonightCutoff = Duration(days: 1, hours: 4);
```

- [ ] **Step 2: Use the constant in `_isTonight`**

In the `_isTonight` method, replace:

```dart
    final cutoff = DateTime(now.year, now.month, now.day).add(
      const Duration(days: 1, hours: 4),
    );
```

with:

```dart
    final cutoff = DateTime(now.year, now.month, now.day).add(_tonightCutoff);
```

- [ ] **Step 3: Document the band priority order in one place**

In `loadCityPulse`, on the line directly above the `// 1 · Live Now (coral rail).` comment, insert this single documented comment block:

```dart
    // Band priority (§1.6), highest first — the ONE place this order is stated:
    //   Live Now · Starting Soon · Nearby · Tonight · Digital · Signal(floor).
    // Order is enforced by the sequence of addBand calls below; dedup means an
    // item lands in its highest-priority band only.
```

- [ ] **Step 4: Verify nothing changed**

Run: `flutter test test/discovery_edges_test.dart test/discovery_composition_test.dart`
Expected: PASS (all tests — the Tonight cutoff constant is behavior-identical).

- [ ] **Step 5: Verify analyzer is clean**

Run: `flutter analyze lib/features/discovery/discovery_repository.dart`
Expected: `No issues found!`

- [ ] **Step 6: Commit**

```bash
git add lib/features/discovery/discovery_repository.dart
git commit -m "refactor(discovery): centralize Tonight cutoff + document band priority

Promote the 4am Tonight cutoff to a named _tonightCutoff constant beside
_startingSoonWindow, and state the band priority order in one place. No
behavior change. Spec: discovery-architecture-triage §3.3."
```

---

### Task 5: Record the five deferred triggers in-code

**Files:**
- Modify: `lib/features/discovery/discovery_repository.dart` (a doc block above the `class DiscoveryRepository` declaration, near line 17)

**Interfaces:**
- None. Documentation only.

Per spec §4, capture the deferred findings as a decision, not an oversight, so future-you doesn't re-litigate them. Chosen home (resolving the brainstorm's open question): an in-file `DEFERRED` block above the class — most discoverable for the engineer who next grows this file, and consistent with the repo's praised in-code "why" documentation.

- [ ] **Step 1: Add the deferred-triggers block**

In `lib/features/discovery/discovery_repository.dart`, directly above the line `class DiscoveryRepository {` (and below its existing doc comment), insert:

```dart
// DEFERRED — post-review triage 2026-07-08 (do NOT re-open without the trigger).
// Full rationale: docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md
//   1. Split this repo into FeedMapper/BandComposer/StateCalculator
//      → trigger: a 2nd feed surface (Nearby/Map, organiser tools) reuses
//        band composition or state derivation. (deriveGatheringState is already
//        static+pure — extract it first when the trigger fires.)
//   2. Introduce row DTOs (NearbyRow/FeedRow → FeedItem)
//      → trigger: backend field names churn, or a 2nd consumer needs the rows.
//        (_toItem is already the single chokepoint that touches raw rows.)
//   3. Move client thresholds to server/app config
//      → trigger: you want to tune density without shipping an app update.
//   4. Immutable controller state class (in discovery_providers.dart)
//      → trigger: controller gains pagination / filters / optimistic updates.
//   5. Abstract fixed location behind a LocationService
//      → trigger: the Nearby/Map screen + its geolocation ADR lands.
```

- [ ] **Step 2: Verify analyzer is clean**

Run: `flutter analyze lib/features/discovery/discovery_repository.dart`
Expected: `No issues found!`

- [ ] **Step 3: Commit**

```bash
git add lib/features/discovery/discovery_repository.dart
git commit -m "docs(discovery): record the 5 deferred triage triggers in-code

Each deferred finding paired with the trigger that flips it to do-now, so
the deferrals are a decision not an oversight. Spec:
discovery-architecture-triage §4."
```

---

### Task 6: Full-suite green + spec status update

**Files:**
- Modify: `docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md` (Status line)

- [ ] **Step 1: Run the entire test suite**

Run: `flutter test`
Expected: PASS (all suites). Confirms nothing outside discovery regressed.

- [ ] **Step 2: Run the full analyzer**

Run: `flutter analyze`
Expected: `No issues found!` (or no NEW issues vs. the pre-existing baseline).

- [ ] **Step 3: Mark the spec built**

In `docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md`, change the Status line from:

```
> **Status:** Triage approved (founder, this session). Cheap-wins **not yet built**.
```

to:

```
> **Status:** Triage approved + cheap-wins SHIPPED (2026-07-08). Deferred rows 4–8 recorded in-code (see discovery_repository.dart DEFERRED block).
```

- [ ] **Step 4: Commit**

```bash
git add docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md
git commit -m "docs(specs): mark discovery cheap-wins triage as shipped"
```

---

## Notes for the implementer

- **`zuka-tester` co-owns Tasks 2–3; `zuka-backend` leads Tasks 1, 4, 5** (domain: `event_discovery`).
- If Task 2 or Task 3 tests FAIL unexpectedly, that is a *real finding* — a latent bug the review didn't catch. Stop, switch to superpowers:systematic-debugging, and surface it. Do not weaken the assertion.
- Do not create `test/features/discovery/` — this repo keeps tests flat in `test/`.
- The reality-checker confirms zero-login discovery still works before any ship (CLAUDE.md).
