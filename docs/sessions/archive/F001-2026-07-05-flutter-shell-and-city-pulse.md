---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F001"               # FLUTTER TRACK, session 1 — a PARALLEL track,
                                    # NOT part of the vendor S-chain (S020→E→F…).
                                    # The two run independently: vendor work touches
                                    # supabase/migrations/, Flutter touches lib/ —
                                    # no collision. Vendor chain keeps its own
                                    # numbering + its own docs/sessions/NEXT.md
                                    # pointer; this track does not touch either.
date:          "2026-07-05"
slug:          "flutter-shell-and-city-pulse"
parent_session: "none"             # new track; grounded on ADR-028 + docs/flutter/
                                   #   (the 2026-07-05 Flutter audit), not on a
                                   #   prior session
status:        "PLANNED"           # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ui_ux"             # first Flutter session — frontend, not backend
touches_money: false               # renders discovery only; no purchase/check-in UI
touches_trust_or_identity: false   # zero-login; no auth, no trust surface rendered
drl_impact:    "none"              # a feed renderer over existing rules-based RPCs
touches_dormant_capability: "none" # City Pulse §1 is DRAFTED + MVP; not Appendix J
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Flutter Track · F001 · 2026-07-05 · "flutter-shell-and-city-pulse"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
>
> **This is a PARALLEL track, deliberately decoupled from the vendor S-chain.**
> The backend/vendor sessions (S020 vendor-organiser-setup and its successors
> E/F) continue on their own — do NOT touch `docs/sessions/NEXT.md` (that
> pointer belongs to the vendor chain) and do NOT renumber or reference the
> S-chain. This track has its own `F0NN` numbering and finishes the Flutter
> app on its own cadence, alongside the vendor chain, not instead of it. The
> founder chose to start Flutter now **without** abandoning unfinished vendor
> work — that separation is the whole point; honour it.
>
> **Why this session exists:** the backend is no longer the bottleneck (20
> sessions, 48+ migrations, all three sacred proofs pass in `psql`) — but the
> Flutter app has **zero code**, and the three proofs have **never run in a
> real hand on a 2GB Android on 3G**. The groundwork to start cleanly is now
> laid: **ADR-028** decided state-management / navigation / structure, and
> `docs/flutter/` holds ready-to-paste design tokens, the RPC contract, and
> the dormant/deferred register of Flutter ideas already ruled out.
>
> **Framework (reach-for):** **RACE** (new feature: scaffold → first screen)
> for the build shape; **CARE** (match-a-style) for fidelity to the living-doc
> §1 spec and Vol 25 brand tokens.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology (**Gathering** not Event,
   **Person** not User), red lines — especially **zero-login discovery is
   sacred** (this screen is that proof made real; it MUST render with no
   account).
2. `CLAUDE.md` — operating contract (locked stack incl. **Flutter · Supabase ·
   Sentry**; the WSL2 `--ignore-health-check` watch-out; the three sacred proofs).
3. `docs/architecture/ADR-028.md` — **the shell decisions you implement**:
   state management (**Riverpod**, with Bloc named as the alternative),
   navigation (**go_router**), and the feature-first project structure. This
   ADR is the reason you are not deciding architecture from scratch.
4. `docs/flutter/README.md` — scope of the Flutter docs **and the
   dormant/deferred register**: 22 Flutter/"ZUKA Mobile OS" ideas already ruled
   NOT-NEEDED or NOT-YET by the 2026-07-05 audit. **Do not re-propose any of
   them.** Do NOT write a "Frontend Constitution" or "Mobile OS Constitution."
5. `docs/flutter/ZUKA_FLUTTER_DESIGN_TOKENS.md` — paste this Dart
   (colours, type scale from Vol 25); do not re-transcribe hex by hand.
6. `docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md` — how every Supabase RPC call
   is wrapped (the `ZK423`/`ZK429` error language, the **ADR-021 NO-CACHE**
   rule, idempotency).
7. `docs/design/ZUKA_DESIGN_LIVING_DOC.md` — **§0 (the six feed contracts) and
   §1 (City Pulse — the only DRAFTED screen, your exact build target)**. Also
   skim §2/§3 only enough to know they are OUT of scope this session.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard location/repo checks (real project repo at its root, NOT
`migmatNails/zukabible`; nine `.claude/agents/` present). Then these
**Flutter-specific hard gates** — report a pass/fail table:

```bash
# (a) THE blocking decision: ADR-028 must be ACCEPTED, not PROPOSED.
grep -m1 'Status:' docs/architecture/ADR-028.md   # must read ACCEPTED
# If it still says PROPOSED, STOP: the founder must first confirm the
# state-management choice (Riverpod vs the Bloc alternative ADR-028 names).
# That is a one-message decision — surface it, do not pick for them, do not
# write Dart until it is settled.

# (b) Flutter toolchain is healthy
~/development/flutter/bin/flutter doctor

# (c) No Flutter app exists yet (this session creates it)
ls pubspec.yaml lib/ 2>/dev/null    # expect: absent — this session scaffolds it

# (d) Local Supabase is up so the feed wires against REAL RPCs, not mocks
#     (WSL2: supabase start --ignore-health-check, then verify)
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -c "SELECT proname FROM pg_proc WHERE proname IN ('discovery_feed','discovery_feed_nearby');"
#     expect: both functions present — these are the two RPCs the screen calls.
```

Report the preflight table + a one-line ground-truth summary (ADR-028 status,
`flutter doctor` clean, no `lib/` yet, both discovery RPCs present). **If
ADR-028 is still PROPOSED, mark the session BLOCKED and stop** — do not write
code against an unconfirmed shell decision. Only on all-pass continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Scaffold the ZUKA Flutter app (per ADR-028) and build exactly
one screen — **City Pulse / Home Feed** (living-doc §1) — wired live to the
real `discovery_feed_nearby` / `discovery_feed` RPCs, zero-login.

**Why it matters / what it unblocks:** this is the first line of Flutter code
in ZUKA and the first time **sacred proof #2 (zero-login discovery)** runs in
a real hand instead of `psql`. It also lays every shared foundation the rest
of the app reuses (design tokens, the RPC-client wrapper, the shell), so every
later screen is additive, not a fresh start.

**Exact scope — the concrete deliverables:**
1. `flutter create` + the `lib/` skeleton from **ADR-028 §3** (`app/`, `core/`,
   `features/`). Feature-first; **no `data/domain/presentation` layering** (ADR-028
   Rule-of-Three — that indirection is premature at one screen).
2. Dependencies — **only** `flutter_riverpod` + `riverpod_generator`,
   `go_router`, `supabase_flutter`, `sentry_flutter` (all authorised by ADR-028
   / the locked stack). **No other dependency without a new ADR** (ADR-016).
3. `lib/core/theme/` — the design tokens as real Dart, pasted from
   `ZUKA_FLUTTER_DESIGN_TOKENS.md` (colours, `ZukaTypography`; register the
   three fonts — Space Grotesk / Inter / Space Mono — in `pubspec.yaml`).
4. `lib/core/rpc/` — the RPC-client wrapper per `ZUKA_FLUTTER_RPC_CONTRACT.md`
   (error-code → human-copy mapping; the `kNoCacheRpcs` set even though this
   screen doesn't hit one — build it right for when a later screen does).
5. `lib/app/` — bootstrap, `go_router` config, Supabase client init via
   `--dart-define` env (URL/anon key **never hardcoded, never committed**),
   Sentry init, a connectivity check.
6. The Shared Component Library widgets this screen needs, per the living-doc
   component library (do NOT invent shapes): **FeedItem** (polymorphic, incl.
   its **SignalCard** `provenance:external-unverified` variant), **StatusPill**,
   **CityPulseStrip**, **LensControl**.
7. The **City Pulse screen** + its Riverpod providers, wired to the two real
   RPCs, rendering the §1 bands (`Live Now · Starting Soon · Nearby · Tonight ·
   Digital`, Signal band floored beneath) and all §1 **STATES**: default,
   skeleton-loading (never a spinner on blank), empty-relax (nearest-activity
   line), offline-last-cached (quiet ribbon), low-data (text-first).

**Explicitly OUT of scope (do NOT touch this session):**
- **Any second screen** — Nearby/Map (§2), ticket detail, scanner, profile,
  Saved/Following (§4). One screen this session.
- **Auth / login of any kind** — zero-login is the entire point of this screen.
- **Any purchase or check-in flow** — the 3-tap-ticket (proof #3) is a later
  Flutter session; `check_in_ticket` (proof needs the scanner) is later still.
- **Offline SYNC** — the ADR-023 Bloom-filter manifest client is the scanner
  session's job (NOT-YET per the Flutter register). This screen's "offline" is
  only the last-cached-feed **display** fallback (§1), not a sync engine.
- **Notifications, search, i18n, on-device security** — all NOT-YET/NOT-NEEDED
  per `docs/flutter/README.md`.
- **Every ZMOS / "Mobile OS Constitution" / Experience-Engine / Adaptive-
  Interface / Living-Interface / personalization idea** — all recorded
  NOT-NEEDED; re-proposing one fails the §2a checklist at step 1 (DRL-1).
- The vendor S-chain, `docs/sessions/NEXT.md`, and any `supabase/migrations/`
  change — this is a Flutter-only session on a parallel track.

**Relevant references:** ADR-028 (shell), ADR-021 (NO-CACHE — the RPC wrapper
honours it), Vol 25 (brand tokens), living-doc §0/§1. Backend RPCs:
`discovery_feed(INT, INT)` and `discovery_feed_nearby(3 params)` — both
anon-callable (zero-login), both clamped/bounded already (S014). Do NOT modify
them; only call them.

> Scope discipline: if you find yourself wanting a generic "ExperienceEngine",
> a personalization layer, or a repository/use-case split, **stop** — that's
> the §2a checklist firing. Build the one screen against the one RPC. Log any
> discovered follow-on as an F002 candidate (§6), do not absorb it.

---

## 3 · EXECUTION RULES (how to do the work)

- **The ADR-028 acceptance gate is real.** No Dart until ADR-028 is ACCEPTED
  (§1a). If PROPOSED, surface the Riverpod-vs-Bloc choice and wait.
- **Match the spec, don't reinvent it.** The screen's structure/states/copy/
  colour logic are already written in living-doc §1; the tokens in Vol 25.
  Your job is faithful implementation, not new design. Colour-as-information
  is a **hard rule**: coral means LIVE and nothing else (never a success or
  "featured" colour) — enforce it via the semantic tokens, not raw hex.
- **Wire real, not mock.** The feed renders against live local Supabase RPCs.
  A screen that only renders fake data proves nothing about proof #2.
- **Africa-first is a gate, not a nicety.** Skeleton (never spinner-on-blank);
  budgets < 1.5s on 4G, < 3s on 3G; text-first low-data; render *something*
  offline from cache. If a budget isn't met, log the gap honestly.
- **Small, reviewable steps.** Scaffold → tokens → RPC wrapper → components →
  screen → states. Show the structure before filling it.
- **Own uncertainty.** First Flutter code in the repo — if a convention is
  ambiguous, state the choice and why (it sets precedent for every later screen).

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] `flutter create` done; `lib/` matches ADR-028 §3; app **builds and runs**.
- [ ] Only the authorised deps added (Riverpod, go_router, supabase_flutter,
      sentry_flutter); no others without a new ADR.
- [ ] Design tokens + fonts in place; screen visually matches Vol 25 (coral/
      gold/forest/neutral/midnight used per their locked meanings).
- [ ] City Pulse **renders the real feed with NO account** (proof #2) against
      live local Supabase.
- [ ] All five §1 STATES reachable and correct — **force each**: kill the
      network → offline ribbon + last-cached; over-tighten → empty-relax line;
      throttle → low-data; cold → skeleton.
- [ ] Loading budgets met (< 1.5s/4G, < 3s/3G) **or** the gap is logged.
- [ ] Env via `--dart-define`; **no secrets committed** (URL/anon key not in
      source).
- [ ] Forward-only commit(s), clear message, no AI trailer.

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Gates ran — name each + verdict.** **`zuka-designer` leads** (fidelity
      to §1: bands, states, colour-as-information, Africa-first budgets).
      **`zuka-reality-checker` mandatory** (scope held to one screen; proof #2
      genuinely demonstrated; nothing from the NOT-NEEDED register crept in; no
      "constitution" doc written). **`zuka-backend`** confirms the RPC wiring
      calls the real `discovery_feed`/`discovery_feed_nearby` signatures
      correctly and the wrapper honours ADR-021 NO-CACHE for when a
      transactional screen arrives. Or founder waives each by name.
- [ ] **Proof, not narration.** A `zuka-tester` pass: a widget test over the
      five feed states **plus at least one real run on an emulator/device**
      showing the zero-login feed rendering — evidence (screenshot/observation),
      not a claim.
- [ ] **Zero-login intact.** The feed renders with no auth call anywhere in its
      path (proof #2 — the reality-checker confirms).
- [ ] **No secrets on device or in source** (env via dart-define; anon key is
      public-by-design but still not hardcoded).

Present this checklist filled in. **Do not claim done with unchecked boxes.**
If blocked (esp. ADR-028 still PROPOSED), mark `BLOCKED` and say precisely what's
needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

0. **Finalize-or-it-didn't-happen (blocking):** not `DONE` until (a) **committed**
   forward-only (no AI trailer); (b) **recorded** — this file's front-matter
   `status: DONE` + the filled §4/§4a appended; (c) **indexed** — a build row in
   `docs/sessions/_INDEX.md` (mark it clearly as **Flutter track F001**, not an
   S-chain row, so the vendor chain's audit stays clean).
1. Show the completed §4 + §4a checklist.
2. 4–6 line summary: the scaffold + City Pulse, an explicit statement that
   **proof #2 ran in a real hand** (with the evidence), any caveat (e.g. a
   missed budget), and that the Flutter foundation (tokens, RPC wrapper, shell)
   is now reusable by every later screen.
3. **Ask the founder to confirm conclusion explicitly.** Wait for "confirmed"
   (or "blocked"/"more work"). Do not write the next prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm)

Once confirmed:
1. Finalise this record (`status: DONE`, filled §4/§4a + §7 appended into this
   `F001` file).
2. Append a build row to `docs/sessions/_INDEX.md` — **flagged Flutter track**;
   log any discovered follow-on work.
3. Write the **F002** prompt from `docs/sessions/_TEMPLATE.md`. Natural next
   Flutter steps (founder picks): the **3-tap ticket flow** (proof #3 —
   `initiate_ticket_purchase`/`confirm_ticket_payment`, gated by ADR-026's
   paid-vs-free cut-line + its `zuka-security`/`zuka-legal` money gates), the
   **60-second Go Live** organiser flow (proof #1), or **Nearby/Map** (§2, once
   §1 ships). Set `session_id`=F002, `parent_session`=F001, `date`=today.
   **Do NOT touch `docs/sessions/NEXT.md`** — that's the vendor chain's pointer;
   if this track wants its own pointer, use `docs/sessions/FLUTTER_NEXT.md`.
4. Commit the F001 finalisation + the F002 prompt, forward-only.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
FLUTTER F001 — <status>
Did:        <one line — scaffold + City Pulse, zero-login, proof #2 in a real hand>
Changed:    <lib/ areas + pubspec + any docs>
Commit:     <sha>
Next:       FLUTTER F002 — "<slug>"  (open docs/sessions/archive/F002-…, or FLUTTER_NEXT.md)
Audit:      docs/sessions/_INDEX.md updated (Flutter track) · review owed (RF001)
Watch-outs: <esp. whether ADR-028 needed acceptance first; any missed Africa-first budget>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*The vendor chain runs in parallel and untouched. Subordinate to SOUL.md and*
*ZukaBibleV4. The city just came alive — now a real hand finally holds it.*
