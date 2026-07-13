---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F004B"              # finalizes F004 + closes RF004's findings —
                                    # mirrors the F003→F003B precedent (a followup
                                    # keeps the target's number + a "B" suffix,
                                    # not a fresh F-number). Teed up 2026-07-13
                                    # by founder direction after F005 close.
date:          "2026-07-13"
slug:          "discovery-offline-fastfail-and-f004-finalize"
parent_session: "RF004"             # executes RF004's "Next build" line
status:        "DONE"               # ran 2026-07-13 (commits dd2d9af + bdb089a);
                                    # SELF-finalized 2026-07-13 per RF004B-F1 —
                                    # the session finalized F004 but not itself
                                    # (this archive move + its _INDEX row were owed)
task_domain:   "event_discovery"    # client Dart over lib/features/discovery/
touches_money: false
touches_trust_or_identity: false
drl_impact:    "none"               # presentation logic; no intelligence
touches_dormant_capability: "none"
model_intent:  "sonnet-5"           # one-line behaviour fix + 2 tests + session
                                    # admin; the pattern is fully specified by RF004
next_prompt_mode: "founder-directed"
review_owed:   "RF004B"             # PAID 2026-07-13 — RF004B DONE (PASS, 12ce286)
---

> **FINALIZATION NOTE (2026-07-13).** F004B executed this prompt in full — the
> session record (DoD, gate verdicts, disposition of RF004 F1–F4) lives in
> `archive/F004-2026-07-08-discovery-cheap-wins.md` **§8 Finalization Record**;
> the build row is in `_INDEX.md`. Reviewed **RF004B (PASS)** —
> `docs/session-reviews/RF004B.md`, teeth independently re-proven by mutation.
> This file was archived by the founder-confirmed RF004B-F1 self-finalize pass
> (the prompt itself omitted a "finalize THIS session" DoD box — since added to
> `_TEMPLATE.md` §5(0)).

# ZUKA — Session F004B · "discovery-offline-fastfail-and-f004-finalize"
> Paste this whole file as the first message of a fresh Claude Code session.
> **One session = one task: close RF004 (F1 fix + the two missing tests) AND
> finalize F004. Nothing else.**
>
> **Why this exists:** F004 ("discovery-cheap-wins") merged to `main`
> (`f186019`/`e1c40e7`) but was **never finalized**, and its review **RF004
> (CONCERNS)** left one real defect **open on `main`**. This session discharges
> RF004 in full — the smallest, highest-leverage F-track debt. Full findings:
> `docs/session-reviews/RF004.md`. Client-only, no new dependency, **no ADR**.

## §0 · IDENTITY & CONTEXT LOAD (do first, then confirm in one line)
Load, in order: `SOUL.md` · `CLAUDE.md` · `docs/sessions/_CONTEXT_CAPSULE.md` ·
**`docs/session-reviews/RF004.md` (THE spec for this session — every deliverable
below is one of its findings; build from it exactly)** · the current
`lib/features/discovery/discovery_repository.dart` (the file all three code
findings live in) · `docs/architecture/ADR-028.md` (Riverpod + go_router — the
locked client stack; this session adds nothing to it). Confirm ZUKA's identity in
one line.

## §1 · PREFLIGHT (hard gate — stop on any fail)
- **WORKTREE ISOLATION IS MANDATORY** (siblings are live — an S030 sitting was
  active at F005 close): `git worktree add .claude/worktrees/F004B -b
  session/F004B && cd .claude/worktrees/F004B`. ff-only merge back; explicit-path
  staging; name every foreign file.
- **CI is green or you stop** (E1a: a red CI is a stop-the-line signal).
- **Memory check** (WSL2 Gradle ceiling): `free -h` — need ~3.5GB+ available
  before any `flutter` build/run; `flutter test`/`analyze` are lighter (no Gradle)
  but still confirm. Close sibling sessions, not Supabase.
- **Re-verify RF004-F1 is still open** before touching it (anti-stale-read):
  `grep -n "eagerError\|Future.wait" lib/features/discovery/discovery_repository.dart`
  — F1 is real only while `eagerError` is absent at the `Future.wait` (~`:59`).
  If a prior session already fixed it, re-scope to finalization-only and say so.

## §2 · THE ONE TASK — discharge RF004 (F1..F4), then finalize F004

**IN scope — each item IS an RF004 finding; cite it as you build:**
1. **RF004-F1 fix (MED — the one open defect).** In
   `discovery_repository.dart`, change `await Future.wait([...])` →
   `await Future.wait([...], eagerError: true)`. **Rewrite the `:54-58` comment**
   to state the TRUE trade-off: `Future.wait` is all-or-nothing under *both*
   modes (it never returns partial data); `eagerError: true` exists only to
   **fast-fail latency on the sacred zero-login offline path** (surface the
   offline last-cached ribbon the moment the first leg errors, instead of waiting
   up to the 10s `kDefaultRpcTimeout` for the slower leg). Delete the false
   "coherent state beats a half-feed" rationale (RF004-F1 secondary defect — it
   teaches a wrong model of `Future.wait`).
2. **The offline-fast-fail test (RF004-H — the highest-leverage missing test;
   would have caught F1).** Stub a **fast-failing** `discovery_feed_nearby` + a
   **slow / timing-out** `discovery_feed` through the RPC client, and assert the
   offline path surfaces **before** the slow leg's 10s timeout. This pins the
   exact invariant `eagerError: true` exists for. **Give it teeth:** reverting the
   F1 fix must fail this test.
3. **RF004-F4 toLocal test (ADVISORY).** One test: a **UTC** start (`…Z`) ~3h
   before the local 4am cutoff asserts it buckets as `tonight` by **Kampala local
   (UTC+3)** time — every existing `deriveGatheringState` edge test passes a naive
   local `DateTime` where `.toLocal()` (`:243`) is a no-op, so this edge is
   currently unguarded.
4. **Watch (RF004-F1 verify note).** With `eagerError: true`, a *trailing* leg
   that errors after the wait already completed routes to the Zone error handler —
   confirm it adds no Sentry noise in the one-fails-one-succeeds-late window
   (Flutter's zone typically swallows it). Pin behaviour with the §2.2 test; do
   not add error-swallowing you can't justify.

**FINALIZE F004 (session-admin — RF004-F2/F3):**
5. **RF004-F3:** flip `docs/sessions/F004-DRAFT-discovery-cheap-wins.md` →
   `status: DONE`, move it to
   `docs/sessions/archive/F004-2026-07-08-discovery-cheap-wins.md`, and **add the
   `F004` build row** to `_INDEX.md`'s main table (in F-number order — between
   F003B and F005). **The `RF004` ledger row already exists** — do NOT duplicate
   it; only the build row is missing.
6. **RF004-F2 (LOW, no code):** in the F004 finalization record, state honestly
   that the RF001-F2 live-drop fold-in + its guard were authored **on `main`
   (`e1c40e7`)**, NOT by F004 — provenance honesty, so no future session assumes
   F004 owns that fix.

**OUT of scope (resist — each is its own session):** any §9 shell change (F005
shipped it) · any new discovery feature/lens · the RESERVED routes · Gathering
Detail/purchase/scanner · any new dependency · any ADR (RF004 explicitly implies
none). If you think you need a package, you are off-spec — stop.

## §3 · EXECUTION RULES & GATES
Build from `RF004.md`. Gates (name each + verdict): **`zuka-tester`** (the two new
tests have teeth — reverting the F1 fix reddens the fast-fail test; the toLocal
test asserts UTC→Kampala bucketing; full suite green) · **`zuka-reviewer`**
(offline-path correctness of the one-line fix + the corrected comment; ADR-028
untouched; finalization bookkeeping correct) · **`zuka-reality-checker`** (no
scope creep beyond RF004; client-only; no dep/ADR). RF004-H noted the routing gap
that SQL-first gates can't catch a Dart offline-path defect — the fast-fail test
IS the closure of that gap; make it the centre of the tester gate.

## §4 · TESTS (hard-fail)
- **Offline-fast-fail:** fast-fail nearby + slow feed ⇒ offline surfaces well
  under the 10s timeout (assert elapsed ≪ 10s, or drive via a controllable
  completer). Teeth: revert `eagerError: true` ⇒ this test fails.
- **toLocal edge:** `…Z` UTC start ~3h before local 4am ⇒ `tonight`.
- Existing discovery/temporal suite stays green; `flutter analyze` clean; full
  `flutter test` green (1 self-skip = Supabase-only `live_zero_login`, CI-run).

## §5 · DoD (fill at close — no unchecked box may be called DONE)
- [ ] RF004-F1 fixed (`eagerError: true` + comment corrected) — traced to the line
- [ ] Offline-fast-fail test present WITH teeth (revert-the-fix reddens it)
- [ ] toLocal UTC→Kampala test present
- [ ] Zero pubspec changes (`git diff pubspec.yaml` empty — state it); no ADR
- [ ] F004 finalized: draft→DONE, archived `archive/F004-2026-07-08-…`, `_INDEX`
      F004 build row added (RF004 ledger row already present — not duplicated);
      RF004-F2 provenance noted in the record
- [ ] Gates named with verdicts (tester/reviewer/reality-checker)
- [ ] Worktree merged ff-only; explicit-path commits; no AI trailer;
      **review owed: RF004B**

## §6 · CLOSE
Fill DoD → 3–4-line summary (F1 closed + the two tests + F004 finalized; what
stays open on the F-track = RF003B-F2/F3, RF005) → founder confirms DONE → stop
(founder-directed next).

---
*Prior F-track state: F001 shell+City-Pulse · F002 go-live flow · F003/F003B
organiser identity (RF003B CLEARED) · F004 discovery-cheap-wins (this session
finalizes it) · F005 app-shell-two-doors (DONE 2026-07-13; RF005 owed). One
session, one task. Subordinate to SOUL.md and ZukaBibleV4.*
