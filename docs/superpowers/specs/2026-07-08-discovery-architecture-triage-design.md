# Design & Triage — Discovery architecture review → cheap-wins triage

> **Date:** 2026-07-08 · **Type:** Brainstorm output (triage decision + change spec)
> **Status:** Triage approved + cheap-wins SHIPPED (2026-07-08). Deferred rows 4–8 recorded in-code (see discovery_repository.dart DEFERRED block).
> **Authority:** Subordinate to SOUL.md + ZukaBibleV4. This spec proposes; it does
> **not** amend the Bible. No new dependency and no stack change is introduced, so
> no ADR is required — see §6.
> **Provenance:** External architecture review of the F001 City Pulse discovery
> feature (pasted this session). Rating: 8.5–9/10 for an MVP; every finding was a
> *scaling* concern, not a bug. Method: triage-against-the-constitution, then do
> only the cheap wins.
> **Anchors:** `lib/features/discovery/` (F001, commit `298a427`); RF001 review
> (`7ff039b`); CLAUDE.md §5 three-axis readiness + YAGNI / Rule-of-Three /
> ADR-016; `models.dart` §0 contracts; ADR-028 (Flutter shell / Riverpod).

---

## 1. Frame & method

The review was strong and fair. Crucially, **none of its findings is a defect** —
they are all "this will be harder to maintain as the app grows" observations. That
puts the review in direct tension with ZUKA's constitution: *Reality before
vision*, YAGNI, Rule-of-Three, ADR-016 ("modular monolith first — extract only on a
trigger"), and "do not build the dormant parts unless explicitly asked."

Method: each finding was read against the actual code and sorted into **do-now**
(cheap, safe, real value), **defer-with-a-recorded-trigger** (real future work, but
the seam already exists), or **don't-do** (the code or the Bible already answers it).
In several places the review is overruled by ZUKA's own spec.

## 2. Triage verdicts

| # | Finding (from review) | Verdict | Rationale / trigger |
|---|---|---|---|
| 1 | Parallelize the two independent discovery RPCs | **DO NOW** | Independent params; venue enrichment already awaits both. Halves the network wait on **zero-login discovery — a sacred MVP proof**. |
| 2 | Expand test coverage on the business rules | **DO NOW** (focused) | `deriveGatheringState` / `applyLens` / band priority are pure & already isolated. Midnight/4am/timezone edges are genuinely bug-prone. Tests are what make any later refactor safe. |
| 3 | Static thresholds hard-coded | **DO NOW** (minor tidy only) | Centralize the `4am` Tonight cutoff and band priority order as named constants beside `_startingSoonWindow`. **No** server/config mechanism (that is the deferred half — row 6). |
| 4 | Split `DiscoveryRepository` (God object) | **DEFER** | One feed, one caller — Rule-of-Three. `deriveGatheringState` is already `static`+pure (half-extracted). **Trigger:** a 2nd feed surface reuses band composition or state derivation. |
| 5 | Introduce DTOs (`NearbyRow` → `FeedItem`) | **DEFER** | `_toItem` is already the single chokepoint that touches raw rows — the seam exists. **Trigger:** backend field names churn, or a 2nd consumer needs the same rows. |
| 6 | Business rules → server/app config | **DEFER** | Needs a config-delivery + caching mechanism + an ADR. Premature at MVP. **Trigger:** you want to tune density without shipping an app update. |
| 7 | Immutable controller state class | **DEFER** | Controller holds only `loading` today; lens is already its own provider. **Trigger:** controller gains pagination / filters / optimistic updates. |
| 8 | Abstract fixed location behind a service | **DEFER** | Already deliberately parked in-code (geolocation pkg not in ADR-028's set). **Trigger:** the Nearby/Map screen + its geolocation ADR lands. |
| 9 | UI concepts (`BandLayout.rail/stack`) leak into repository | **DON'T DO** | ZUKA's own spec (§0 contract 2, `models.dart:101`) models a band as declarative data `{id,title,layout,items}` — layout **is** band config here. The review fights the Bible. |
| 10 | Reorganize into feature modules | **DON'T DO** | Already implemented — `lib/features/discovery/` owns its models/repo/providers/UI over shared `core/`. New features follow the pattern. |
| 11 | Isolates for mapping | **DON'T DO** | The review itself calls this unnecessary at current volume. |
| 12 | Memoize venue lookups | **DON'T DO** | Micro-opt needing a cache-invalidation story; not worth it at this data volume. |

**Net:** three small, safe code changes (§3) plus one decision record (§4). No new
files of abstraction, no new dependency, no behavior change except a faster feed.

## 3. The cheap wins — change spec

### 3.1 Parallelize the discovery RPCs
`discovery_repository.dart:33–40`. Replace the two sequential `await`s with a single
`Future.wait([...])`, then cast the results as today. Everything downstream (venue
enrichment, band composition) is unchanged.

- **Independence:** `discovery_feed_nearby` and `discovery_feed` share no inputs.
- **Error semantics preserved:** if either RPC throws, `Future.wait` surfaces the
  error and it propagates to `CityPulseController._load` exactly as now → the
  existing offline path. **All-or-nothing is retained deliberately** — a coherent
  offline state beats a half-populated feed. (Partial-degrade is explicitly *out of
  scope*; note it as a future question, not this change.)
- **Verify:** the `[ZUKA-PERF]` marker in `_load` should show a lower feed-load ms;
  item/band counts unchanged.

### 3.2 Lock the sacred temporal + composition logic with tests
New test file under `test/features/discovery/`. Focused set (approved scope):

1. **`deriveGatheringState` temporal edges** — live/LIVE short-circuit; `startsAt`
   null → scheduled; inside vs. outside the 2h Starting-Soon window; the **Tonight
   4am cutoff** across a midnight boundary; `toLocal()` timezone correctness.
2. **Band priority + dedup** — an item qualifying for several bands appears once, in
   its highest-priority band; a `where`-rejected item is **not** consumed (later
   bands still see it) — the subtle invariant documented at
   `discovery_repository.dart:59–61`.
3. **`applyLens`** — each lens narrows correctly; a lens never invents `live`; bands
   emptied by a lens are dropped.
4. **Offline fallback** — `CityPulseController` returns `_lastGood.asCached()` on a
   network `ZukaRpcException` when a prior good snapshot exists, and rethrows when
   cold (no prior snapshot).

Pure functions need no widget harness. The controller test uses a fake repository.

### 3.3 Centralize the remaining thresholds
`discovery_repository.dart`. Promote the implicit `Duration(days:1, hours:4)` Tonight
cutoff and (as a documented comment/const list) the band priority order to named
constants beside `_startingSoonWindow`, tagged as tunable client thresholds. **No
behavior change** — this is the "single place" the code already claims, made true.

## 4. Decision record — the five deferred triggers

Capture rows 4–8 above as a short, durable note so the deferrals are a decision, not
an oversight, and future-you doesn't re-litigate. Home: a `DEFERRED:` block at the
top of `discovery_repository.dart` (or a sibling `DECISIONS.md` in the feature dir —
pick during planning). Each entry = *finding → trigger → first step when triggered*.

## 5. Explicitly out of scope

Partial-RPC-degrade (show feed if only nearby fails, or vice-versa); any server-side
config channel; real geolocation; broader widget tests. All are legitimate later —
they belong to a triggered ADR/feature, not this cleanup.

## 6. Governance

- **No ADR needed:** no new dependency, no stack change, no schema/RPC change, no
  money/trust/identity surface. Pure client refactor + tests within the ADR-028
  authorised set.
- **Three-axis readiness:** untouched — no new intelligence shipped; thresholds stay
  client-side presentation choices (DRL-neutral).
- **MVP proofs:** zero-login discovery is *strengthened* (faster), not regressed;
  reality-checker confirms before ship per CLAUDE.md.
- **Domain routing:** `event_discovery` → `zuka-backend` leads; `zuka-tester`
  co-owns §3.2.
