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
status:        "DONE"              # PLANNED → IN_PROGRESS → DONE | BLOCKED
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

---

## ✅ COMPLETION RECORD (appended at finalize · 2026-07-08)

Built the **60-second Go Live** organiser flow in Flutter (`lib/features/organiser/`),
wired to the three real, unmodified backend RPCs `create_gathering` →
`publish_gathering` → `go_live`, reusing F001's shell (RPC wrapper, tokens,
Riverpod, go_router). Organiser identity is **A-minimal** (founder-confirmed):
native `supabase_flutter` **sign-IN only** against a committed **dev seed**
(`supabase/dev_seed/`), because the shipped schema has no Person-provisioning
path (no `auth.users` trigger, no signup RPC, no `person` INSERT RLS). Real
self-serve sign-up + provisioning is deliberately **deferred to F003**.

**Sacred proof #1 ran on the real handset — Infinix X6853 (2 GB-class, Android
15):** create → publish → go_live → discoverable in **1.7 s (1716 ms)**, gathering
surfaces **LIVE**, far inside the 60 s window. Also measured **3.0 s (3013 ms)**
end-to-end on `-d linux` against live local Supabase. Honest caveat: device
compute + rendering are real; the network leg is `adb reverse` to local Supabase
(fast localhost forward), **not a real 3 G cell** — true on-3G timing is a field
measurement (RF002). Given the loop is ~4 sequential round-trips, even at 3 G
(~200 ms/RTT) the budget has vast headroom.

### §4 · Definition of Done

- [x] Organiser identity established per §1a (A-minimal), plan-gated and
      founder-approved. `zuka-security` audited the surface (below).
- [x] `features/organiser/` Go-Live flow builds & runs; create → publish →
      go_live wired through F001's `ZukaRpcClient` (no raw `supabase.rpc` in
      widgets). `flutter analyze` clean (lib + test + integration_test).
- [x] **Proof #1 demonstrated on the physical Android device (Infinix X6853):
      create → discoverable = 1.7 s, measured, not asserted.** Artifact:
      `docs/sessions/artifacts/F002_go_live_loop.png` (City Pulse rendered while
      signed in). Network leg is local (`adb reverse`); true-3G timing owed → RF002.
- [x] All Go-Live states reachable & correct (form / submitting / success=LIVE
      (coral) / validation-error / RPC-error (mapped) / offline / partial-chain);
      disable-on-submit prevents double-create (no idempotency key server-side).
- [x] Only ADR-028-authorised deps — no new pub dependency (assets/brand/png/
      glob only). Launcher icon + adaptive icon + native splash + in-app marks
      wired dep-light from `assets/brand/` (manual `android/res`, no
      `flutter_launcher_icons`/`flutter_native_splash`/`flutter_svg`).
- [x] Env via `--dart-define(-from-file)`; no secrets committed (`env/*`
      gitignored; anon key read at runtime; seed reads keys at runtime, no
      service_role committed).
- [x] Proof #2 not regressed — and **extended**: City Pulse renders zero-login
      AND while signed in (`authenticated` role) — verified on-device
      (`liveNow=true`) and at the RPC level (0.47 s / 0.016 s).
- [x] **RF001-F1 closed:** venue-name enrichment now degrades soft (10 s bound +
      catch → `{}` + Sentry breadcrumb) so a venue read can never blank City
      Pulse — the exact path the loop-close refresh exercises.
- [x] Forward-only commit, clear message, no AI trailer, Flutter/F002 paths
      explicit-staged (no `assets/brand/` source-regen sweep, no vendor-chain files).

### §4a · Standing DoD — gates

- [x] **`zuka-designer`** — drafted the Go-Live screen into the living doc as §5
      (sign-in / create / ready / LiveConfirmation, all states, colour logic:
      `liveCoral` appears exactly once, on the LIVE confirmation) BEFORE build.
- [x] **`zuka-security` (MANDATORY — `touches_trust_or_identity`)** —
      **PASS-WITH-NOTES**, 0 Critical / 0 High. Client is not an identity-trust
      boundary (impersonation blocked server-side, S005); no secret/token
      committed or logged; PII-clean domain events; sign-in-only surface. One
      in-lane LOW closed here (added symmetric `SUPABASE_URL` guard to the seed).
      Two MED notes are backend/pre-hosted-deploy and out of this Flutter lane:
      `config.toml` auth is signup-open + no email confirmation by default; sign-in
      throttle is per-IP only (needs Cloudflare edge). Both → F003 / pre-launch.
- [x] **`zuka-reviewer`** — **PASS** (with the must-fix being this record's
      cleanliness, now regenerated). All constitutional/ADR invariants hold:
      terminology, ADR-015 append-only, ADR-016 monolith, DRL-1 (no
      prediction/trust), trust-state non-exposure, RPC discipline, secret
      hygiene. Flag C (uncancelled loop-close `Timer`) — **fixed** (cancelled in
      `dispose()`).
- [x] **`zuka-reality-checker`** — **PASS**, no scope creep, no new deps, proof
      #2 intact; auth genuinely minimal; provisioning correctly deferred to F003.
- [x] **`zuka-backend`** (verified inline) — RPC params exact-match the real
      signatures; ownership/impersonation semantics honoured; the full curl loop
      (sign-in → create → publish → go_live → discovery_feed = LIVE) confirms wiring.
- [x] **`zuka-tester`** — 15 F002 tests (flow state machine incl. partial-chain
      idempotent-by-state retry, validation, widget states) + the real on-device
      loop run; full suite 54 passing, 1 skipped (integration test self-skips
      without the env file — honest).

### Carried follow-ups (→ F003 / RF002) — not blockers

1. **RF002:** on-real-3G-network timing for proof #1 (device execution proven;
   cellular RTT is a field measurement, not reproducible over `adb reverse`).
2. **F003 candidate (the honest next feature):** real `auth.users` → `person`
   provisioning (an `AFTER INSERT` trigger on `auth.users`, or a
   `SECURITY DEFINER ensure_person_for_current_user()` signup RPC) + the config/
   auth hardening from the security MED notes (disable open email signup on
   hosted, email confirmation, password policy, Cloudflare edge throttle on
   `/auth/v1/token`) — all gated through `zuka-security`.
3. RF001 (F001) remaining review items still tracked separately.

### §7 · Hand-off

```
FLUTTER F002 — DONE
Did:        Organiser Go Live flow (create→publish→go_live), proof #1 on real Infinix X6853 = 1.7s
Changed:    lib/features/organiser/ · lib/app/router.dart · lib/features/discovery/{city_pulse_screen,discovery_repository}.dart (RF001-F1) · pubspec + android/res brand adoption · supabase/dev_seed/ · test + integration_test · docs/design §5 · artifact
Commit:     <this finalize commit>
Next:       FLUTTER F003 — real Person provisioning + auth hardening (zuka-security gated) · docs/sessions/FLUTTER_NEXT.md
Audit:      docs/sessions/_INDEX.md updated (Flutter track F002) · review owed (RF002 on-3G timing)
Watch-outs: A-minimal identity uses a DEV SEED (not a migration); config.toml auth signup-open (harden pre-hosted-deploy); network leg in the on-device proof is adb-reverse-local, not real 3G
```
