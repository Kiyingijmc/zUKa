---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F004"               # promoted 2026-07-11 (founder-directed) —
                                    # the first F-session after the FDES-02/03
                                    # whole-app design arc; builds the reviewed
                                    # §9 shell, the one M0 Flutter surface with
                                    # ZERO backend blockers
date:          "2026-07-11"
slug:          "app-shell-two-doors"
parent_session: "FDES-02"           # the design pass that specced §9 (founder-
                                    # ruled Option B); review RFDES02 = PASS-W-C,
                                    # all findings fixed → §9 is REVIEWED
status:        "PLANNED"            # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ui_ux"              # Flutter BUILD of a reviewed designer spec
touches_money: false                # no purchase flow in scope (that build waits
                                    # on S028/S029/ADR-030)
touches_trust_or_identity: false    # ⋯ sheet reuses the EXISTING auth surface;
                                    # no new identity moment
drl_impact:    "none"
touches_dormant_capability: "none"  # RESERVED slots stay routes-on-paper
model_intent:  "sonnet-5"           # fable-bible 06: "Flutter screens from a
                                    # designer spec → Sonnet 5 (the pattern is
                                    # the spec)"; escalate only on a genuine
                                    # constitutional tension
next_prompt_mode: "founder-directed"
---

# ZUKA — Session F004 · "app-shell-two-doors" (build living-doc §9)
> Paste this whole file as the first message of a fresh Claude Code session.
> **One session = one task: build the §9 "Two Doors" shell. Nothing else.**
>
> **Why this exists:** the app is a two-route vertical slice (`/` City Pulse,
> `/host` Go Live) with no navigation skeleton. FDES-02 specced — and RFDES02
> reviewed — §9 App Shell & Navigation (founder-ruled Option B). It is the ONE
> M0 Flutter surface with zero backend blockers: `StatefulShellRoute.
> indexedStack` is go_router core (RFDES02 verified — no new dependency, no
> ADR needed). Every later attendee build (§6/§7/§8/§10) lands into this
> skeleton; building it now unblocks them all.

## §0 · IDENTITY & CONTEXT LOAD (do first, then confirm in one line)
Load, in order: `SOUL.md` · `CLAUDE.md` · `docs/sessions/_CONTEXT_CAPSULE.md` ·
**`docs/design/ZUKA_DESIGN_LIVING_DOC.md` §9 (THE spec — REVIEWED; build it
exactly, deviations go to the doc first)** + §4.7 (the ⋯ empties you render) +
§9.4 (zero-login postures) · `docs/architecture/ADR-028.md` (Riverpod +
go_router + feature-first — locked) · `docs/flutter/ZUKA_FLUTTER_DESIGN_TOKENS.md`
(ink ramp for tab chrome — information colours are NEVER tab decoration) ·
`docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md`. Confirm ZUKA's identity in one line.

## §1 · PREFLIGHT (hard gate — stop on any fail)
- **WORKTREE ISOLATION IS MANDATORY** (siblings are live): `git worktree add
  .claude/worktrees/F004 -b session/F004 && cd .claude/worktrees/F004`.
  ff-only merge back; explicit-path staging; name every foreign file.
- **CI is green or you stop** (E1a, `254a7ad`: a red CI is a stop-the-line
  signal — and CI now runs `flutter analyze` + unit tests, `c8fcc54`).
- **Memory check** (WSL2 Gradle ceiling): `free -h` — need ~3.5GB+ available
  before any `flutter` build/run; close sibling sessions, not Supabase.
- Read the CURRENT `lib/app/router.dart` (2 routes today) + `lib/features/`
  layout — you are wrapping the existing screens, not rewriting them.
- Confirm §9's Status Index row says REVIEWED (RFDES02/03 flips, 2026-07-11).

## §2 · THE ONE TASK — the §9 shell, exactly as specced

**IN scope (all from §9 — cite the section as you build):**
1. **`StatefulShellRoute.indexedStack` with two branches:** `/` (City Pulse,
   branch 0 — the existing `CityPulseScreen` unchanged) and `/tickets`
   (branch 1, new). Tab bar per §9.2: labels **Pulse · Tickets**, selection in
   neutral ink (`ink5` selected / `ink3` dim) — never gold/coral/forest as
   selection decoration.
2. **`/tickets` states (§9.4):** anon → the direction-giving empty state
   (*"No tickets yet — find something for tonight."* + [Back to Pulse] that
   switches branch); authenticated → the SAME empty state today (no attendee
   issuance path exists until S028 — an honest empty is correct; the §8 list
   build follows the backend). **Badge law wiring is OUT** (needs
   `my_tickets()`, S029) — leave the tab permanently quiet this session and
   log the seam in code where the badge will bind.
3. **`/tickets/:ticketId` route registered** but rendering an honest
   placeholder state only (the PendingMeter/QRCard renders are the §7/§8
   builds). Route exists so `zuka://payment-return` wiring lands later
   without a router change.
4. **⋯ overflow sheet** in Pulse top chrome (§9.2): rows *Saved · Following ·
   Account*. Saved/Following → §4.7's soft-wall/anon empties (copy verbatim
   from §4.7 — they need ZERO backend; the real lists are the §4 build).
   Account → the existing auth surface (sign-in state / sign-out), nothing
   new. The **[Hosting?]** affordance stays exactly where §5.2 put it.
5. **Back-stack rules (§9.6):** cold deep link seeds Pulse beneath (Back →
   Pulse, never app-exit); `zuka://host` still works; branch switch preserves
   each branch's state (`indexedStack`).
6. **RESERVED routes:** do NOT register /inbox, /gift/:token, /g/:id/vendors,
   /scan — they stay §9.5 paper stubs (a registered dead route is dormant
   surface). Card-tap keeps today's "later build" snackbar until §6 builds.

**OUT of scope (resist — each is its own session):** Gathering Detail /g/:id
(blocked on S029 `gathering_detail`) · any purchase/claim UI (S028/S029/
ADR-030) · §4 real lists (no backend) · scanner (§10 build, own security
gate) · badge wiring (`my_tickets`) · push/FCM · any new dependency
(pubspec is constitutionally bounded — this build needs NOTHING new; if you
think you need a package, you are off-spec, stop).

**Reveal-discipline carry (F003 §6):** any future ticket/QR surface follows
`CONCEPT_Smart_Bucket_Reconciliation.md §8` — not this session's problem, but
do not scaffold anything that would violate it.

## §3 · EXECUTION RULES
Build from the spec; `zuka-designer` is consulted only if §9 is ambiguous
(then the doc gets amended FIRST, build second). Gates (name each + verdict):
`zuka-reviewer` (ADR-028 conformance · zero new deps · §9 fidelity — tab
colour law, back-stack rules) · `zuka-tester` (widget tests below + **proof-2
regression: `live_zero_login_test` must stay green** — the shell must not
add any wall) · `zuka-reality-checker` (no detail/purchase/scanner creep; no
RESERVED route registered). Vol 16: no badge, no count, no engagement bait
anywhere in the chrome.

## §4 · TESTS (hard-fail, per the existing test layout)
- Router: two branches exist; branch switch preserves Pulse scroll state;
  cold deep link to `/tickets/:id` seeds Pulse beneath (Back → Pulse);
  `zuka://host` unaffected.
- `/tickets` anon empty renders with NO account and [Back to Pulse] switches
  branch (proof 2 extended to the new chrome).
- ⋯ sheet renders all three rows anon; Saved/Following show §4.7 empties.
- Tab bar: selection colour asserts ink-ramp tokens (never `emberGold`/
  `liveCoral`).
- `flutter analyze` clean + full existing unit/widget suite green (CI gate).

## §5 · DoD (fill at close — no unchecked box may be called DONE)
- [ ] Shell live: 2 branches, §9.2 chrome, §9.4 states, §9.6 back-stack —
      each traced to its §9 line in the session record
- [ ] Zero pubspec changes (`git diff pubspec.yaml` empty — state it)
- [ ] Proof-2 regression green (`live_zero_login_test` + the new anon tests)
- [ ] Existing organiser flow untouched (`/host` byte-diff empty or justified)
- [ ] Gates named with verdicts; §9 Status Index row flipped REVIEWED → BUILT
      (shell only; §4/§6/§7/§8/§10 stay as they are)
- [ ] Worktree merged ff-only; explicit-path commits; no AI trailer;
      `_INDEX` row + archived record; **review owed: RF004**

## §6 · CLOSE
Fill DoD → 4-line summary (what the shell unblocks, what stays blocked on
S028/S029/ADR-030) → founder confirms DONE → stop (founder-directed next).

---
*Prior F-track state (for the record): F001 shell+City-Pulse · F002 go-live
flow · F003/F003B organiser identity (RF003B CLEARED). Open F-track carries:
RF003B-F2 (s018_07 onto the master runner) · RF003B-F3 (consent-recovery
screen before hosted email-confirmation launch — harmless to defer while the
no-stashed-consent population is empty). One session, one task. Subordinate
to SOUL.md and ZukaBibleV4.*
