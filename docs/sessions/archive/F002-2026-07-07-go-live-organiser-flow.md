---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F002"               # FLUTTER TRACK, session 2 — a PARALLEL track,
                                    # NOT part of the vendor S-chain. Flutter work
                                    # touches lib/ (+ minimal auth); the vendor
                                    # chain touches supabase/migrations/ — no
                                    # collision. This track keeps its own F0NN
                                    # numbering and its own FLUTTER_NEXT.md pointer.
date:          "2026-07-07"
slug:          "go-live-organiser-flow"
parent_session: "F001"             # grounded on F001 (city-pulse feed + shell)
status:        "PLANNED"           # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ui_ux"             # frontend organiser flow (Flutter)
touches_money: false               # Go Live is free to create; ticketing/payment
                                   #   is proof #3, a LATER session — not this one
touches_trust_or_identity: true    # organiser identity: create_gathering binds to
                                   #   an organiser — F002 establishes the MINIMUM
                                   #   viable organiser identity (Supabase Auth,
                                   #   native — no new dep). zuka-security gate applies.
drl_impact:    "none"              # creating/publishing a gathering; no prediction/
                                   #   trust scoring
touches_dormant_capability: "none" # Go Live (60s) is a sacred MVP proof, not Appendix J
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Flutter Track · F002 · 2026-07-07 · "go-live-organiser-flow"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written by session **F001** (Flutter shell + City Pulse feed).
>
> **This is the PARALLEL Flutter track, decoupled from the vendor S-chain.**
> Do NOT touch `docs/sessions/NEXT.md` (the vendor chain's pointer) and do NOT
> renumber or reference the S-chain. This track has its own `F0NN` numbering and
> its own `docs/sessions/FLUTTER_NEXT.md` pointer.
>
> **Why this session exists:** F001 proved **sacred proof #2 (zero-login
> discovery)** in a real hand — the Kampala feed renders on a physical Infinix
> with no account. But the feed can only ever show what an organiser has put
> there. F002 builds the *other* end of that loop and the **second** sacred
> proof: **#1 — 60-second Go Live** (organiser taps Go Live → the gathering is
> discoverable in City Pulse ≤ 60s). It closes the create→discover loop end to
> end, in one hand, on real hardware.
>
> **Framework (reach-for):** **RACE** (new feature: organiser flow → publish →
> verify-in-feed) for the build shape; **PACT** for the one genuine trade-off
> (how much organiser identity to introduce — §1a).

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology (**Gathering** not Event,
   **Person** not User), red lines. Note: **the three MVP proofs are sacred** —
   this session *builds* proof #1; it must not regress proof #2 (F001's feed
   stays zero-login) or proof #3.
2. `CLAUDE.md` — operating contract (locked stack; the WSL2
   `--ignore-health-check` + background-adb-server watch-outs from F001).
3. `docs/architecture/ADR-028.md` — the binding Flutter shell (Riverpod ·
   go_router · feature-first). F002 **reuses** it; adds a `features/organiser/`
   folder, does not re-decide the shell.
4. `docs/flutter/README.md` — scope + the dormant/deferred register. **Do not
   re-propose** any NOT-NEEDED/NOT-YET idea. No "constitution" docs.
5. `docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md` + `docs/flutter/ZUKA_FLUTTER_DESIGN_TOKENS.md`
   — the RPC wrapper and tokens F001 already built at `lib/core/rpc/` and
   `lib/core/theme/`. **Reuse them**; do not re-transcribe.
6. `docs/design/ZUKA_DESIGN_LIVING_DOC.md` — §0 (feed contracts) and any
   organiser/Go-Live section. If Go Live has **no** drafted screen yet, the
   FIRST move is a `zuka-designer` pass to draft it into the living doc (F001's
   §1 City Pulse was the drafted target; Go Live needs the same before build).
7. The **F001 archive** `docs/sessions/archive/F001-2026-07-05-flutter-shell-and-city-pulse.md`
   — what already exists (shell, tokens, RPC wrapper, components, City Pulse) so
   you build additively, and the **RF001** follow-ups owed.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard location/repo checks (real project repo at its root, NOT
`migmatNails/zukabible`; nine `.claude/agents/` present; DB reachable per
`_TEMPLATE.md` §1e). Then these **F002-specific hard gates** — report a
pass/fail table:

```bash
# (a) THE blocking decision — organiser identity. Inspect the Go-Live RPCs'
#     security + how the organiser is bound, because it decides how much auth
#     F002 must build:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "
  SELECT proname, prosecdef AS security_definer,
         pg_get_function_arguments(oid) AS args
  FROM pg_proc WHERE proname IN
    ('create_gathering','publish_gathering','go_live') ORDER BY proname;"
# Then read each body (pg_get_functiondef) and answer, IN THE PREFLIGHT REPORT:
#   • Do they bind the organiser to auth.uid(), or trust a passed p_organiser_id?
#   • Are they anon-callable, or authenticated-only (check has_function_privilege
#     for anon vs authenticated)?
#   • Does go_live/publish enforce that the caller OWNS the gathering?
# THE DECISION this surfaces (do not pick for the founder — this is a one-message
# PACT choice, like F001's ADR-028 gate):
#   A) RPCs require auth.uid() → F002 MUST establish a real Supabase Auth
#      organiser session (native, no new dep). Minimal viable sign-in only.
#   B) RPCs trust p_organiser_id (no auth binding) → F002 may use a SELECTED
#      known organiser (from `person`) and DEFER real auth to a later session —
#      lighter, but flag it is not yet a real identity.
#   Surface A-vs-B with your recommendation; wait. Do NOT build auth you don't need.

# (b) F001 shell is present & builds (F002 is additive)
grep -m1 'Status:' docs/architecture/ADR-028.md            # ACCEPTED
ls lib/core/rpc/zuka_rpc_client.dart lib/core/theme/zuka_colors.dart \
   lib/features/discovery/city_pulse_screen.dart            # F001 foundation present
~/development/flutter/bin/flutter analyze lib/              # clean before adding

# (c) The brand asset directory F002 adopts (dep-light) exists
ls assets/brand/android/adaptive-icon-foreground-512.png \
   assets/brand/app-icon/splash-1080x1920.png \
   assets/brand/png/zuka-mark-512-transparent.png

# (d) A discoverable-window baseline: prove the loop's target exists — a freshly
#     created+published gathering shows in discovery_feed. (You'll measure the
#     real ≤60s on-device in the DoD.)
```

Report the preflight table + a one-line ground-truth summary (organiser-identity
verdict A/B, F001 shell present + analyze clean, brand dir present, Go-Live RPCs
present). **If the identity decision (a) is unresolved, mark BLOCKED and stop** —
do not build auth against an unconfirmed model. Only on all-pass (or founder
waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Build the **60-second Go Live** organiser flow in Flutter — an
organiser creates a Gathering and publishes/Go-Lives it, wired to the real
`create_gathering` → `publish_gathering` → `go_live` RPCs, and it becomes
discoverable in **City Pulse ≤ 60s** (sacred proof #1) — reusing F001's shell.

**Why it matters / what it unblocks:** proof #1 is the supply side of ZUKA. F001
proved a hand can *discover*; F002 proves a hand can *create* and see it go live
in the same city feed within a minute. Together they close the create→discover
loop that is the entire MVP heartbeat.

**Exact scope — the concrete deliverables:**
1. **Minimal organiser identity** per the §1a decision — either a real minimal
   Supabase Auth session (native `supabase_flutter`, **no new dep**) or a
   selected known organiser (deferring auth). Whichever, keep it the *minimum*
   the RPCs require; auth UI beyond that is OUT.
2. `lib/features/organiser/` (feature-first, per ADR-028 — no data/domain/
   presentation split): a **Go Live screen/flow** — a create-Gathering form
   (title, venue, start/end, type, medium) → **publish** → **Go Live**, wired
   through F001's `ZukaRpcClient` (reuse the wrapper + error language; no raw
   `supabase.rpc` in widgets). Riverpod providers, hand-written (F001 precedent).
3. The Go-Live screen's **states** (design them into the living doc first via
   `zuka-designer` if undrafted): form / submitting / success (with the live
   confirmation) / validation-error / RPC-error (mapped copy) / offline.
   Africa-first: never a spinner-on-blank; disable-on-submit (no double-create).
4. The **loop-close proof**: after Go Live, the created Gathering appears in
   City Pulse (F001's feed) — a **route/refresh** back to the feed showing it,
   and the **≤60s** window is real (measured on-device in the DoD).
5. **Brand adoption (dep-light pre-work, no new deps):** wire `assets/` into
   `pubspec.yaml`; set the **launcher icon** (from `assets/brand/android/adaptive-icon-*`
   + `app-icon/ios-app-icon-1024.png`) and **native splash** (`app-icon/splash-1080x1920.png`)
   **manually** (res/mipmap + `launch_background.xml` — no `flutter_launcher_icons`/
   `flutter_native_splash`); use the **PNG** mark (`png/zuka-mark-512-transparent.png`
   / `zuka-flat-64.png`) via `Image.asset` in the City Pulse header and the new
   Go-Live screen. (SVG in-app would need `flutter_svg` → an ADR; not this session.)

**Explicitly OUT of scope (do NOT touch this session):**
- **Any ticketing / payment / money** — proof #3 (3-tap ticket) is a later
  session with ADR-026 + `zuka-security`/`zuka-legal` money gates. Go Live is
  free to create; do not add tiers/pricing/purchase UI.
- **The scanner / check-in** (needs the ADR-023 manifest + the ticket) — later.
- **Full organiser account management** — profiles, org settings, vendor
  marketplace, multi-organiser, edit/delete flows. F002 is create → publish →
  live, nothing more. (Corrections append per ADR-015; no destructive edit UI.)
- **Nearby/Map (§2)** and any second *discovery* screen — F002 reuses City
  Pulse, does not extend it (beyond the loop-close refresh).
- **New dependencies** beyond ADR-028's authorised set (auth is native
  `supabase_flutter`; brand adoption is dep-light). `flutter_svg`,
  `flutter_launcher_icons`, `flutter_native_splash`, geolocation, Mapbox — all
  need an ADR; not here.
- **Every ZMOS / "constitution" / personalization idea** — NOT-NEEDED register.

**Relevant references:** ADR-028 (shell, reused), ADR-015 (append-only —
corrections append, no destructive edits), the three-proof rule (SOUL.md), Vol
14/organiser volume(s) for the Gathering lifecycle, living-doc §0 + the (to-be-
drafted) Go-Live screen. Backend RPCs: `create_gathering(organiser, venue,
title, starts_at, ends_at, type, medium)`, `publish_gathering(id)`,
`go_live(id)` — call them; do NOT modify them (that's a backend session's job).

> Scope discipline (§2a / ADR-027): if you're tempted to build an "organiser
> engine," a generic form framework, or real auth beyond what §1a requires —
> **stop**. Build the one flow against the three real RPCs. Log any discovered
> follow-on as an F003 candidate (§6), don't absorb it.

---

## 3 · EXECUTION RULES (how to do the work)

- **`touches_trust_or_identity: true` → plan before code.** State the auth
  approach (from §1a), the affected volumes/ADRs, and wait for the founder's
  go-ahead before building the identity piece. Keep it minimal.
- **Reuse F001, don't reinvent.** The RPC wrapper, tokens, `StatusPill`,
  `FeedItem`, the go_router config — all exist. Add to them; match their style
  (hand-written Riverpod, semantic colour tokens, `!kReleaseMode` perf markers).
- **Colour-as-information stays literal.** A "LIVE" confirmation on the Go-Live
  success state uses `liveCoral` because it *is* live — never as generic
  "success" (that's `success`/green). Enforce via the tokens, not raw hex.
- **Wire real, not mock.** The flow creates real rows via the real RPCs against
  local Supabase and they must actually appear in the real feed. A mock proves
  nothing about proof #1.
- **Africa-first is a gate.** Disable-on-submit (no double-create), offline
  handling on the create call (the 10s RPC timeout F001 added applies), text-
  first, works on the 2GB Infinix.
- **Small, reviewable steps.** Identity → create form → publish/go_live wiring →
  states → loop-close → brand adoption. Show structure before filling it.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] Organiser identity established per §1a (minimal), plan-gated and founder-approved.
- [ ] `features/organiser/` Go-Live flow builds & runs; create → publish → go_live
      wired through F001's `ZukaRpcClient` (no raw `supabase.rpc` in widgets).
- [ ] **Proof #1 demonstrated in a real hand:** on the physical Android device,
      creating + Go-Live-ing a Gathering makes it appear in City Pulse, and the
      **create→discoverable time is ≤ 60s — measured, not asserted** (state the
      number; artifact in `docs/sessions/artifacts/`).
- [ ] All Go-Live screen states reachable & correct (form/submitting/success/
      validation-error/RPC-error/offline); disable-on-submit prevents double-create.
- [ ] Only ADR-028-authorised deps (auth native; brand dep-light) — no new dep
      without an ADR. Launcher icon + splash + in-app mark wired from `assets/brand/`.
- [ ] Env via `--dart-define`; no secrets committed (`env/*` stays gitignored).
- [ ] proof #2 not regressed — City Pulse still renders zero-login.
- [ ] Forward-only commit(s), clear message, no AI trailer, Flutter paths
      explicit-staged (do NOT sweep in `assets/brand/` regenerations or vendor-chain files).

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Gates ran — name each + verdict.** **`zuka-designer`** (draft + fidelity
      of the Go-Live screen into the living doc — it has no drafted screen yet).
      **`zuka-security` MANDATORY** (`touches_trust_or_identity`): audit the
      organiser identity surface — is the auth minimal and correct, does
      create/publish/go_live enforce ownership, is any anon path bounded, no
      token/secret leak. **`zuka-backend`** confirms the RPC wiring matches the
      real signatures + ownership semantics. **`zuka-reality-checker`** (scope:
      create→publish→live only; no ticketing/auth-sprawl/second screen; nothing
      from the NOT-NEEDED register). **`zuka-tester`** (below). Or founder waives
      each by name.
- [ ] **Tests enforce, not narrate.** Widget tests over the Go-Live states +
      the create→publish→go_live provider path (fake RPC client, F001 pattern) +
      **at least one real on-device run** proving the ≤60s loop — evidence, not a claim.
- [ ] **Privileged/identity surface defended.** If F002 introduces auth: the
      organiser session is scoped minimally; create/publish/go_live are proven to
      reject a caller who does not own the gathering (or the deferral is explicit
      with a test). No raw PII into `domain_events` (carry by reference).
- [ ] **No secrets on device or in source** (env via dart-define).

Present this checklist filled in. **Do not claim done with unchecked boxes.**
If blocked (esp. the §1a identity decision unresolved), mark `BLOCKED` and say
precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

0. **Finalize-or-it-didn't-happen (blocking):** not `DONE` until (a) **committed**
   forward-only (no AI trailer, Flutter paths explicit-staged); (b) **recorded** —
   this file's front-matter `status: DONE` + the filled §4/§4a appended;
   (c) **indexed** — a build row in `docs/sessions/_INDEX.md`, flagged **Flutter
   track F002** (not an S-chain row).
1. Show the completed §4 + §4a checklist.
2. 4–6 line summary: the organiser Go-Live flow, an explicit statement that
   **proof #1 ran in a real hand** with the measured ≤60s number, the identity
   approach taken (§1a), brand assets now wired, and that proof #2 still holds.
3. **Ask the founder to confirm conclusion explicitly.** Wait for "confirmed"
   (or "blocked"/"more work"). Do not write the next prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm)

Once confirmed:
1. Finalise this record (`status: DONE`, filled §4/§4a + §7 appended into this
   `F002` file).
2. Append a build row to `docs/sessions/_INDEX.md` — **flagged Flutter track**;
   log discovered follow-on work (incl. any RF001 items not yet closed).
3. Write the **F003** prompt from `docs/sessions/_TEMPLATE.md`. Natural next
   Flutter steps (founder picks): the **3-tap ticket** (proof #3 — the last
   sacred proof, `initiate_ticket_purchase`/`confirm_ticket_payment`, ADR-026
   paid-vs-free + `zuka-security`/`zuka-legal` money gates), **Nearby/Map** (§2,
   needs a Mapbox/geolocation ADR), or **organiser account depth** (edit/manage,
   append-only). Set `session_id`=F003, `parent_session`=F002, `date`=today.
   **Do NOT touch `docs/sessions/NEXT.md`** (vendor chain's). Use
   `docs/sessions/FLUTTER_NEXT.md` for this track's pointer.
4. Commit the F002 finalisation + the F003 prompt, forward-only.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
FLUTTER F002 — <status>
Did:        <one line — organiser Go Live flow, proof #1 ≤60s in a real hand>
Changed:    <lib/features/organiser + brand wiring + any docs>
Commit:     <sha>
Next:       FLUTTER F003 — "<slug>"  (docs/sessions/FLUTTER_NEXT.md)
Audit:      docs/sessions/_INDEX.md updated (Flutter track) · review owed (RF002)
Watch-outs: <esp. the §1a identity decision taken; any missed ≤60s budget; RF001 still owed>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*The vendor chain runs in parallel and untouched. Subordinate to SOUL.md and*
*ZukaBibleV4. F001 proved a hand can discover; F002 proves a hand can make the*
*city come alive in sixty seconds.*
