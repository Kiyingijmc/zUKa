---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
review_id:      "RF001"                 # Flutter-track review series (RF), parallel to R-series
date:           "2026-07-07"
slug:           "review-of-F001"
parent_session: "F001"                  # flutter-shell-and-city-pulse
status:         "DONE"
task_domain:    "meta_review"
touches_money:  false
touches_trust_or_identity: false
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "F001"                  # founder-directed (Flutter track has its own RF numbering)
resume_of:      "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · RF001
### Review **RF001** · 2026-07-07 · target = **F001** (`flutter-shell-and-city-pulse`)

## Ground truth

- Repo `~/zuka`, remote `Kiyingijmc/zUKa` (NOT `migmatNails/zukabible`). ✓
- Target commit **`298a427`** `feat(flutter): F001 — Flutter shell + City Pulse feed`.
  36 Dart files + Android/Linux scaffold + 3 fonts + 2 artifacts + `_INDEX.md` row.
- **Debt-gate note:** F001 is explicitly a **parallel Flutter track — NOT an S-chain
  row** (front-matter + `_INDEX.md:46`). The §1a review-debt gate governs the S-chain
  (where **R021** is next owed for S021); it does not block a founder-directed review
  of the Flutter track. F001 carries its own review id **RF001**. Reviewing F001 as
  requested; the S-chain debt (R021) is untouched and still owed.
- **State:** DONE. Audited prompt **and** output against each other.

**Claimed scope:** scaffold the app per ADR-028 + build one screen (City Pulse, zero-login,
live RPCs), all five §1 states, Africa-first budgets, proof #2 in a real hand.
**Shipped:** exactly that. No scope creep, no second screen, no constitution/ZMOS doc,
no unauthorized dependency, no `supabase/migrations/` or `NEXT.md` touch. Prompt↔output
match is high.

---

## Executive verdict

**PASS** · constitutional-conformance **PASS**. This is a disciplined, high-quality first
Flutter session. The sacred proof (#2 zero-login discovery) is **genuinely demonstrated**,
not narrated: no auth call exists anywhere in `lib/` (`grep` clean), the live proof test
constructs a raw `anon` client and asserts a real feed returns, and it ran on a physical
Infinix X6853. Secrets hygiene is correct (`env/*` gitignored, only a placeholder commits,
`String.fromEnvironment` throughout). Deps are exactly the four authorized. RPC params
exact-match the DB signatures. The NO-CACHE guard (ADR-021) is built on day one for a screen
that doesn't yet need it. Test integrity is strong (enforcing `expect`/`throwsA`, an honest
`markTestSkipped` that never no-ops to green, a black-hole-server timeout test, a live anon
proof). No CRITICAL/HIGH; no security, money, or trust exposure.

**The one thing to do next:** fix **RF001-F1** — the venue-name enrichment read bypasses the
RPC wrapper, so it has no timeout and its failure defeats the offline last-cached fallback,
blanking the feed instead of degrading. An *optional* enrichment is currently a *hard*
dependency in the failure path.

---

## Findings register (most-severe first)

### RF001-F1 · MEDIUM · lens B (correctness) + I (Africa-first) · CONFIRMED
**Venue enrichment bypasses the RPC wrapper — no timeout, and its failure defeats the
offline last-cached re-show.**
`discovery_repository.dart:49,126-136` reads `venue` directly via `_supabase.from('venue')`
— **not** through `ZukaRpcClient`. Two consequences:
1. **No timeout.** The whole point of `kDefaultRpcTimeout = 10s`
   (`zuka_rpc_client.dart:45`) is that a REACHABLE-but-wedged gateway never throws a
   `SocketException`. The venue leg has no such bound: a wedged backend on *this* call
   hangs `loadCityPulse` forever — the exact failure the timeout exists to prevent, on the
   one leg that skips it.
2. **Failure blanks the feed instead of degrading.** `CityPulseController._load` catches
   **only** `ZukaRpcException` (`discovery_providers.dart:87-92`). A raw
   `PostgrestException`/`SocketException` from the venue read is unclassified, so it skips
   the `if (e.isNetwork && _lastGood != null) return _lastGood!.asCached()` path →
   `AsyncValue.guard` → error → `_OfflineEmpty`. On a mid-session blip with a good cached
   view, the user sees a blank "can't reach Kampala" instead of their last feed.

**Failure scenario:** feed loads once (cache populated); network degrades to a wedged
gateway; pull-to-refresh; `nearby`+`feed` succeed or the venue read hangs 10s-less/throws →
screen blanks to `_OfflineEmpty` despite a perfectly good `_lastGood` in memory.
**Why it matters:** enrichment is *non-essential* — `_venueNames` already falls back to
`'Kampala'` for any unresolved id (`:134`). An optional step must not be able to fail the
whole feed.
**Fix:** wrap `_venueNames` in `.timeout(...)` **and** swallow to empty on failure
(`return const {}`), so enrichment degrades to id-less names and never rejects
`loadCityPulse`. (Reusable rule: *optional enrichment fails soft.*)
**needs-ADR?** No.

### RF001-F2 · LOW · lens B (correctness) · CONFIRMED
**A `status='LIVE'` gathering returned only by `discovery_feed` is dropped from every band.**
The two feed-sourced bands filter `state==startingSoon` / `state==tonight`
(`discovery_repository.dart:87-102`); `deriveGatheringState` maps status `'LIVE'` → `live`
(`:175`), which neither band accepts, and Live Now is sourced only from
`discovery_feed_nearby`'s `live_now` section (`:83`). A live gathering present in the
city-wide `feed` but outside `nearby`'s sections is placed nowhere.
**Failure scenario:** a live gathering beyond the `nearby` cap/radius but inside `feed` —
invisible.
**Why it's LOW now:** MVP uses a fixed Kampala-centre point (`discovery_providers.dart:23`),
so `nearby` effectively covers the city; the gap only opens when the Map/radius screen (§2)
narrows `nearby`.
**Fix:** fold un-placed live feed items into Live Now, or add a feed-sourced live fallback
band. **needs-ADR?** No.

### RF001-F3 · LOW / ADVISORY · lens I (Africa-first) · CONFIRMED
**Low-data state is cosmetic.** `lowDataModeProvider` reaches only `CityPulseStrip`
(`city_pulse_screen.dart:26,42`); `_FeedList`/`FeedItemCard` don't consume it. "Text-first"
is satisfied only because the feed currently carries no media. Acceptable at MVP — but the
moment an image/thumbnail enters `FeedItem`, low-data must actually suppress it. Record as a
precedent, not a bug. **needs-ADR?** No.

### RF001-F4 · LOW · lens H (tooling) + G (prompt) · CONFIRMED
**The named LEAD gate `zuka-designer` was founder-waived; RF001 does NOT close the visual
fidelity pass.** The waiver (on-device visual confirm, folded "into RF001") was recorded by
name and is legitimate for a solo founder — but RF001 is an *engineering* review and cannot
substitute for a designer's §1-fidelity pass (band order, spacing, type scale, empty/offline
copy vs the living-doc spec, pixel-level colour). That fidelity check remains **genuinely
owed** — do not mark it closed by this review. **needs-ADR?** No.

### RF001-F5 · ADVISORY · lens F (testing) · CONFIRMED
**Stale test comment.** `live_zero_login_test.dart:7` points at
`city_pulse_render_test.dart` for "the render half," but the committed render tests are
`integration_test/city_pulse_shot_test.dart` + `city_pulse_live_shot_test.dart`. Rename the
reference. Trivial.

---

## What was verified clean (evidence)

- **Zero-login (proof #2):** no `.auth/signIn/currentUser/onAuthStateChange` anywhere in
  `lib/` (grep clean); `live_zero_login_test.dart` builds a raw `anon` client and asserts
  `totalCount > 0` + a `Live Now` band; ran on real hardware. Genuine, not narrated.
- **Secrets:** `.gitignore:49-51` ignores `/env/*` except `local.example.json` (placeholder
  only, no key); `env.dart` is `String.fromEnvironment` throughout; `git ls-files env/`
  shows only the example. Clean.
- **Deps:** exactly `flutter_riverpod` / `go_router` / `supabase_flutter` / `sentry_flutter`
  (+ standard `flutter_lints`/`integration_test` dev-deps). `sentry_flutter ^8→^9` is a
  version bump of an already-locked dep (toolchain-forced, defensible, no ADR). No
  unauthorized runtime dependency.
- **RPC signatures exact-match:** repo calls `discovery_feed_nearby(p_lat,p_lng,p_limit_n)`
  and `discovery_feed(p_limit_n,p_offset_n)` — byte-match the live sigs in
  `20260704110000_discovery_feed_anon_caps.sql`. `venue` is anon-readable
  (`GRANT SELECT ... TO anon` + `venue_select_active` policy in `20260630160003_rls_venue.sql`),
  so the direct read does not break zero-login.
- **NO-CACHE (ADR-021):** `kNoCacheRpcs={check_in_ticket}` built day-one; `call()` debug-asserts
  on a cached NO-CACHE fn.
- **Terminology:** internal code uses `Gathering*` (ADR-011); the only "Event" strings are UI
  SnackBar copy ("Event detail is a later build") — allowed by CLAUDE.md §4 (UI may label
  Events; semantics use Gathering).
- **Colour-as-information:** `colourFor()` (`models.dart:23-35`) is the single state→colour
  map; coral is reserved to `GatheringState.live`; `_FeedList` gates the coral rail to
  `band.id=='live_now'`. Enforced via tokens, not raw hex.
- **Test integrity:** enforcing assertions (`expect`/`expectLater`/`throwsA`), honest
  `markTestSkipped` (never no-ops to green), a black-hole-server timeout test
  (`rpc_timeout_test.dart`), real composition coverage of dedup/section-routing/priority.
  No NOTICE-only-equivalent weakness. Strong.
- **ADR-028 gate:** Status ACCEPTED (2026-07-05) — the §1a preflight gate legitimately passed.
  Hand-written providers instead of the ADR-named `riverpod_generator` is a **subtractive**
  deviation (a named dep *not added* because `build_runner` is broken on this WSL2 host),
  flagged in-code for one-line ADR ratification. Safe.

---

## Prompt-hardening (lens G)

The F001 prompt is strong: hard ADR-028 acceptance gate, explicit out-of-scope list, the §2a
NOT-NEEDED register guard against ZMOS/ExperienceEngine creep, a testable DoD, honest
Africa-first budgets. Two small, adoptable diffs (would have caught F1):

1. **DoD §4 — add:** *"Every network leg in the feed path (including any direct table read
   for enrichment) goes through the timeout/error wrapper, or degrades soft on failure —
   no un-bounded, un-classified network call in the render path."* (Directly prevents F1.)
2. **§7 hand-off — add:** the review id (`RF001`) is created as `docs/session-reviews/F001_review.md`
   at finalize, mirroring the S-chain convention, so the Flutter track's audit trail is
   discoverable.

## Tooling optimization report (lens H)

- **Gates:** `zuka-designer` (the named lead for a UI session) waived; `reality-checker` /
  `zuka-backend` / `zuka-tester` run **inline** rather than dispatched as subagents. Inline is
  acceptable for a solo founder, but the backend gate's "RPC params exact-match" claim is the
  kind of check worth an actual `zuka-backend` invocation on a first-of-its-kind wiring — it
  would also have surfaced F1 (the un-wrapped venue read is exactly a backend-wiring concern).
- **Owed, not closed:** the `zuka-designer` §1-fidelity pass (F4). Schedule it against the
  living-doc §1 + the two artifacts before RF002.
- **Deferred-with-cause to ratify:** when `build_runner` is fixed on this host, add the
  one-line ADR-028 note re-authorizing `riverpod_generator` (as the code itself requests).
- **Reusable pattern to bank:** the black-hole-server timeout test and the day-one NO-CACHE
  set are good precedents for every later screen — keep them as the reference shape.

## Innovation register (lens J)

- *Harden-now:* RF001-F1 (fail-soft enrichment) — a general rule worth one line in
  `docs/flutter/` when RF002 touches enrichment again; **not** a full concept doc (per §6:
  author only what will be reused across sessions — this is an implementation rule, kept in
  this report).
- *Innovate-when-ready (DRL-gated, §2 screen):* automatic offline / low-data / geolocation
  detection needs a connectivity + location dependency → its own ADR + the Nearby/Map screen.
  Correctly deferred by F001; do not build now.

## Durable docs authored

**None.** Per the §6 discipline ("author only what will genuinely be reused; everything else
stays in the review report"), F001's forward ideas are implementation rules and DRL-gated
deferrals, not new mechanics/entities — no concept doc warranted. No `docs/concepts/` churn.

## ADRs this implies

None. (Standing: ratify the `riverpod_generator` codegen deviation via a one-line ADR-028
amendment once `build_runner` works — founder action, not a new ADR.)

## Coverage statement

- **A** Constitutional — PASS (terminology, zero-login sacred proof, no money/trust/identity,
  deps gated, ADR-028 honored, DRL none). ✓
- **B** Correctness — F1 (MEDIUM), F2 (LOW). ✓
- **C** Security & data-trust — clean (no auth surface; secrets hygiene correct; venue read is
  anon-public-by-design). No new tables/RLS. ✓
- **D** Architecture & stack fit — Supabase-native, no premature infra, deps gated. ✓
- **E** Scope & readiness — one screen, no creep, no dormant build. ✓
- **F** Testing integrity — strong; F5 (ADVISORY, stale comment). ✓
- **G** Prompt quality — strong; 2 small hardening diffs. ✓
- **H** Tooling/agent — F4 (designer fidelity owed); inline-gate note. ✓
- **I** Africa-first — budgets honest, skeleton-not-spinner, offline last-cached (but F1 can
  defeat it); F3 low-data cosmetic. ✓
- **J** Innovation — harden-now vs deferred split recorded. ✓

## Review-debt reconciliation

F001 is a **parallel Flutter-track** session (not an S-chain row); reviewed on founder
direction as **RF001**. It was the only un-reviewed Flutter-track session. **S-chain debt is
unaffected: R021 (review of S021) remains owed**, oldest-first, for the next S-chain review.

## Definition of Done

- [x] Executive verdict + PASS/CONCERNS/FAIL + single most-important next step.
- [x] Findings register (5: 1 MED / 3 LOW / 1 ADVISORY), evidence-anchored, most-severe first.
- [x] Prompt-hardening (2 diffs).
- [x] Tooling optimization report.
- [x] Innovation register (harden-now vs when-ready).
- [x] Durable docs — justified none (no reusable concept/entity).
- [x] ADRs implied — none new.
- [x] Coverage statement (A–J).
- [x] Review-debt reconciliation.
- [ ] RESUME STATE — N/A (completed in one sitting).

---

```
REVIEW RF001 — DONE  (target F001)
Verdict:    PASS · zero-login proof genuine; disciplined first Flutter session
Findings:   0 CRIT / 0 HIGH / 1 MED / 3 LOW  (+1 advisory)  → docs/session-reviews/F001_review.md
Prompt:     ok as-is (2 small hardening diffs offered)
Tooling:    schedule the owed zuka-designer §1-fidelity pass; run backend gate as a real invocation next time
Authored:   none (no reusable concept warranted)
Next build: RF001-F1 fix folded into F002/RF001 follow-ups (fail-soft venue enrichment) — no standalone session needed
Debt:       Flutter track caught up; S-chain R021 (S021) still owed
Resume:     none
```
