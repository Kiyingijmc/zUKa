---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F005"               # RENUMBERED F004→F005 at the close gate
                                    # (founder ruling 2026-07-13): the F004 slot
                                    # was already held by the unfinalized
                                    # "discovery-cheap-wins" draft + its RF004
                                    # review. The FLUTTER_NEXT.md prompt that
                                    # authored this session (promoted 2026-07-11,
                                    # parent FDES-02) reused F004 without noticing
                                    # the never-archived draft still held it.
date:          "2026-07-13"         # build/close date (prompt authored 2026-07-11)
slug:          "app-shell-two-doors"
parent_session: "FDES-02"           # the design pass that specced §9 (founder-
                                    # ruled Option B); review RFDES02 = PASS-W-C,
                                    # all findings fixed → §9 is REVIEWED
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ui_ux"              # Flutter BUILD of a reviewed designer spec
touches_money: false
touches_trust_or_identity: false
drl_impact:    "none"
touches_dormant_capability: "none"
model_intent:  "sonnet-5"
next_prompt_mode: "founder-directed"
review_owed:   "RF005"
---

# ZUKA — Session F005 (was F004) · "app-shell-two-doors" (build living-doc §9)

> Archived record. The shell was built by a prior F004 sitting that died with
> uncommitted work; this sitting recovered that work, rebased it clean onto
> `main`, verified it end-to-end, ran the three gates, and finalized it — under
> a renumbered id (F005) after the F004 collision surfaced at the close gate.

## CLOSE — SESSION RECORD (filled 2026-07-13)

### §5 · DoD
- [x] **Shell live: 2 branches, §9.2 chrome, §9.4 states, §9.6 back-stack** —
      `router.dart` (`StatefulShellRoute.indexedStack`, branches `/` + `/tickets`,
      `/tickets/:ticketId` nested); `app_shell.dart` (tab colour law ink5/ink3 +
      PopScope→Pulse); `tickets_screen.dart` (§9.4 anon+authed honest empty +
      [Back to Pulse]); `ticket_detail_screen.dart` (§9.5 honest placeholder);
      `overflow_sheet.dart` (§9.2 ⋯ Saved·Following·Account); `shelf_screen.dart`
      (§4.7 empties); ⋯ button added to `city_pulse_screen.dart`.
- [x] **Zero pubspec changes** — `git diff pubspec.yaml` empty (verified).
- [x] **Proof-2 regression green** — `app_shell_test.dart` asserts no sign-in
      wall on anon Pulse AND anon /tickets (chrome level); the live-data half
      `live_zero_login_test.dart` self-skips without local Supabase and runs in
      CI (95 pass / 1 skip locally).
- [x] **Existing organiser flow untouched** — `/host` route unchanged;
      `lib/features/organiser/` byte-untouched (verified via `git status`).
- [x] **Gates named with verdicts** — `zuka-reviewer` **PASS** · `zuka-tester`
      **PASS** (mutation-proven teeth) · `zuka-reality-checker` **CLEAN**.
      §9 Status Index row flipped REVIEWED → **BUILT (F005)** (shell only;
      §4/§6/§7/§8/§10 unchanged).
- [x] **Worktree merged ff-only; explicit-path commits; no AI trailer;
      `_INDEX` row + archived record; review owed: RF005.**

### §6 · Close (4-line summary)
1. **What the shell unblocks:** every later attendee build (§6 Gathering Detail,
   §7 Purchase/PendingMeter, §8 My Tickets, §10 Scanner) now lands into a real
   `StatefulShellRoute` skeleton with a registered `/tickets/:ticketId` seam and
   the §9.6 back-stack — no router rework needed to add them.
2. **What stays blocked:** the Tickets list + badge wait on `my_tickets()`
   (S029); any purchase/claim UI waits on S028/S029/ADR-030; Gathering Detail
   `/g/:id` waits on `gathering_detail` (S029); the scanner is its own §10 build.
3. **Discipline held:** zero new dependencies, no RESERVED route registered, no
   count/badge/engagement bait in chrome (Vol 16), reveal-discipline respected.
4. **Provenance note:** built by a prior sitting that died uncommitted; recovered
   + rebased + verified here. Renumbered F004→F005 (F004 held by the unfinalized
   discovery-cheap-wins draft/RF004). RF004-F1 (`eagerError:true` missing on the
   zero-login offline path, `discovery_repository.dart:59`) remains OPEN on main —
   flagged as a separate F-track carry, NOT this session's scope.

---

## §0 · IDENTITY & CONTEXT LOAD
Load, in order: `SOUL.md` · `CLAUDE.md` · `docs/sessions/_CONTEXT_CAPSULE.md` ·
`docs/design/ZUKA_DESIGN_LIVING_DOC.md` §9 (THE spec — REVIEWED) + §4.7 + §9.4 ·
`docs/architecture/ADR-028.md` (Riverpod + go_router + feature-first — locked) ·
`docs/flutter/ZUKA_FLUTTER_DESIGN_TOKENS.md` (ink ramp) ·
`docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md`.

## §2 · THE ONE TASK — the §9 shell, exactly as specced
1. `StatefulShellRoute.indexedStack` with two branches: `/` (City Pulse) and
   `/tickets`. Tab bar Pulse · Tickets, selection in neutral ink (ink5/ink3).
2. `/tickets` anon + authed → the §9.4 direction-giving empty. Badge wiring OUT.
3. `/tickets/:ticketId` registered, honest placeholder only.
4. ⋯ overflow sheet (Saved · Following · Account) over §4.7 / existing auth.
5. §9.6 back-stack: cold deep link seeds Pulse beneath; branch state preserved.
6. RESERVED routes NOT registered; card-tap keeps the "later build" snackbar.

OUT of scope: Gathering Detail, purchase/claim UI, §4 real lists, scanner, badge
wiring, push/FCM, any new dependency.

## §3 · GATES (verdicts recorded above)
`zuka-reviewer` PASS · `zuka-tester` PASS · `zuka-reality-checker` CLEAN.

---
*Prior F-track state: F001 shell+City-Pulse · F002 go-live flow · F003/F003B
organiser identity (RF003B CLEARED) · F004 discovery-cheap-wins (unfinalized;
RF004 CONCERNS, RF004-F1 open on main). Open F-track carries: RF003B-F2
(s018_07 onto the master runner) · RF003B-F3 (consent-recovery screen) ·
RF004-F1 (`eagerError:true` on the zero-login offline path) · RF004 finalize.
One session, one task. Subordinate to SOUL.md and ZukaBibleV4.*
