---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F007"
date:          "2026-07-15"
slug:          "attendee-gathering-detail-screen"
parent_session: "F006"               # founder-directed 2026-07-15 from the
                                     # FLUTTER_NEXT carry list — PIVOTED off
                                     # "create-form description/poster" after
                                     # research found the description has no
                                     # reader (no detail screen exists yet).
status:        "PLANNED"             # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "flutter_client"      # discovery-flavoured, CLIENT-ONLY (no SQL)
touches_money: false                 # DISPLAYS a listed price; never charges. (cf.
                                     # F006 which SET the price → money-true. Reading
                                     # a price is not a money-path change.)
touches_trust_or_identity: false
drl_impact:    "none"                # no new data class; no intelligence shipped
touches_dormant_capability: "none"
model_intent:  "opus-4.8"
next_prompt_mode: "founder-directed"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session F007 · 2026-07-15 · "attendee-gathering-detail-screen"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: founder-directed 2026-07-15. **Pivoted** from the carry list's
> "create-form description/poster": research (this prompt's author) found that
> nothing in the app renders a gathering's detail — tapping any feed card hits a
> `_detailLater()` snackbar ("Event detail is a later build.",
> `lib/features/discovery/city_pulse_screen.dart:218`). So a description on the
> create form would be **write-only, with no reader**. The real gap — and the
> reader that makes description/poster worth adding later — is this screen. The
> backend for it (`gathering_detail`) has existed since S029 and is unused.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract (note the `flutter_client` routing lane).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` → open **Vol 08
   Discovery** and **Vol 14 Ch2** (ticket tiers — this screen renders them). Do
   not work from memory of them.
4. `docs/flutter/README.md` + `docs/architecture/ADR-028.md` — Flutter task:
   read these FIRST. ADR-028 has already decided state management, navigation,
   and project structure. `docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md` is the
   client's RPC law — it already documents `gathering_detail` (lines ~118–147:
   the 8-cheapest-tier cap, the `is_sold_out`/`remaining` shape, and the
   discoverable-and-not-DRAFT visibility rule). `ZUKA_FLUTTER_DESIGN_TOKENS.md`
   has ready-to-paste Dart tokens.
5. `docs/design/ZUKA_DESIGN_LIVING_DOC.md` — the UX spec. Search it for any
   existing "gathering detail" / "event detail" screen spec before designing;
   `zuka-designer` owns the surface.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the `_TEMPLATE.md` §1 preflight in full and **report a pass/fail table**:
§1a location + **worktree isolation is mandatory if any other session is live**
(`git worktree add .claude/worktrees/F007 -b session/F007`), §1b arsenal global,
§1c the nine subagents present, §1d session dir.

**§1e (DB) applies only lightly.** This session writes **no SQL** and needs no
migration. But you WILL want the local stack up to run the app / an integration
probe against `gathering_detail`. If you exercise the RPC live, probe first
(`PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c
'SELECT 1'`); a non-zero exit there is the DB, not your code. Widget/unit tests
(`flutter test`) need no DB.

Report the preflight table. Only on all-pass (or my explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Build the attendee **gathering-detail screen** — tap a feed card,
see the full gathering (title · venue · time · description · ticket tiers) — by
wiring the existing `gathering_detail` RPC. Zero-login, read-only.

**Why it matters / what it unblocks:** Right now tapping **any** gathering in the
City Pulse feed runs `_detailLater()` → a snackbar reading *"Event detail is a
later build."* (`lib/features/discovery/city_pulse_screen.dart:218`). There is no
detail route, no detail screen, no DTO. Meanwhile the backend has had
`gathering_detail(uuid)` since **S029** — `SECURITY DEFINER`, **granted to `anon,
authenticated`** (zero-login, Proof #2), returning title, **description**,
type/medium, start/end, `status`, `is_live`, venue name/address/lat/lng, and the
**8 cheapest active non-vendor tiers** as JSONB (with `is_sold_out` + a bounded
`remaining`). The client has simply never called it. This screen:
- fills the sharpest hole in the attendee journey (every event tap is a dead end);
- **surfaces F006's ticket tiers to attendees for the first time** — the organiser
  can set tiers, but no attendee can see them anywhere yet;
- is the **reader** that makes the deferred "description on create" and "poster"
  gaps worth building, and the natural home for the future 3-tap claim/buy CTA.

**This is a CLIENT-ONLY session. You write no SQL.** `gathering_detail`
(`supabase/migrations/20260712100000_gathering_detail_draft_floor.sql` is the
live head) ships **unmodified**. If you believe it needs a change (a new field, a
different cap), STOP and say so — that is a different (backend) session.

**Exact scope (what "doing this task" means):**

- **One new route + screen** for a single gathering, addressed by id — e.g.
  `/g/:gatheringId`. This is a **genuine new destination** (unlike F006's in-flow
  tier *phase*), so a route is correct; ADR-028 permits routes, it forbids
  ad-hoc/ungoverned navigation. Decide top-level (chrome-less, like `/host`) vs
  nested in the Pulse `StatefulShellBranch` and justify it against the existing
  `buildRouter` in `lib/app/router.dart`. `ticket-detail` (`/tickets/:ticketId`)
  is your local precedent for an id-param route.
- **Wire the feed tap.** Replace `_detailLater()` in `city_pulse_screen.dart` with
  `context.push('/g/<FeedItem.id>')`. `FeedItem` already carries `id`. **Only real
  gathering cards navigate** — a Signal card (`FeedItemKind`, provenance-derived)
  is not a gathering; leave its tap behaviour unchanged / out of scope, do not
  route it to a detail that would return no row.
- **`DiscoveryRepository.gatheringDetail(String gatheringId)`** (or the
  house-correct repo) wrapping `gathering_detail` **via `ZukaRpcClient`**
  (`lib/core/rpc/zuka_rpc_client.dart`) — never a raw `supabase.rpc(...)` in a
  widget/provider. Map the row into an immutable `GatheringDetail` DTO + a
  `DetailTier` DTO (parse the `tiers` JSONB). Reuse the discovery timeout/error
  mapping the feed already uses (`rpc_timeout` precedent); do not invent a new one.
- **Render, honestly, every state the contract can hand you:**
  - **Loading** — skeleton/spinner consistent with the feed's `FeedSkeleton`.
  - **Loaded** — title, venue (name + address; digital gatherings have no venue),
    a human date/time range (reuse the go-live/`_ReadyView` formatter or the
    discovery `feed_time` helper — do not hand-roll a third), medium/type, and the
    **description** (this is the field with no reader today — when present, show it;
    when NULL/blank, omit gracefully, no empty box).
  - **Ticket tiers** — list the returned tiers with **PriceText law** (a `0` price
    renders **"Free"**, never "UGX 0"), `is_sold_out` → a "Sold out" treatment, and
    `remaining` shown as "N left" **only** when it is a non-null 1..10 count (never
    infer a number from a NULL `remaining`). Respect that only the **8 cheapest**
    come back (RPC contract) — do not imply completeness beyond what you got.
  - **`status` branch** — a returned row is not necessarily purchasable. Render an
    honest banner for `ENDED`/`CANCELLED`; treat `is_live` for the live treatment.
    Do not assume "row returned == on sale".
  - **Empty / not-found** — `gathering_detail` returns **zero rows** for a
    DRAFT/non-discoverable id (RS029-F2 floor) or a stale id. Show a plain
    "This gathering isn't available" state, not a crash or an infinite spinner.
  - **Offline / timeout** — the calm, retry-enabled error posture the feed uses
    (ADR-021: no blanket auto-retry).
- **Zero-login is a hard requirement.** The screen must fully work **signed out**
  (`anon`) — it is a Proof-#2 discovery surface. No auth gate, no sign-in wall.
- **Spec the screen** into `docs/design/ZUKA_DESIGN_LIVING_DOC.md` via
  `zuka-designer` (pixels change; check for an existing spec first and extend it).

**Explicitly OUT of scope (do NOT touch this session):**

- **The 3-tap claim / purchase action.** `claim_free_ticket` /
  `initiate_ticket_purchase` wiring is the **next** session (F008 candidate). This
  screen **displays** tiers and prices; it does not sell or claim. If you show a
  "Get a ticket" affordance at all, it must be honest about being a later build —
  but prefer to simply omit the CTA and record it as the immediate carry, rather
  than ship another dead `_detailLater`-style button.
- **Description/poster on the create form.** Description needs a small
  `create_gathering` `p_description` param (a backend `Sxxx`); poster needs
  Supabase **Storage** (bucket + RLS + image picker + 2GB-Android/3G compression)
  — each its own session, sequenced AFTER this reader exists. Do not add them here.
- **Any change to `gathering_detail` or any migration.** Any new dependency.
- **A map render of `venue_lat`/`venue_lng`.** The RPC returns coordinates; a
  Mapbox mini-map is its own scoped surface. Show the address text; a map is later.
- **Vendor tiers.** `gathering_detail` already excludes them (reader-sweep, law 9);
  do not add any path that could surface a vendor tier here.

**Relevant Bible volume(s) / ADRs:** Vol 08 (Discovery / zero-login) · Vol 14 Ch2
(tiers) · ADR-028 (Flutter state/navigation — a route is fine, ad-hoc nav is not)
· ADR-021 (no blanket retry) · SOUL.md (money is integer minor UGX units;
PriceText "Free" law) · RS029 (the `gathering_detail` cap + DRAFT-floor + no raw
inventory count on the wire).

> Scope discipline: if you discover work you didn't expect, do NOT silently
> expand. Finish the defined scope and record the discovery in the carry list (§6).

### 2a · New-architecture check (ADR-027) — expected: NONE

This is a screen wiring an **existing** RPC through the **existing** repo/RPC-client
pattern. No new subsystem, engine, generic layer, or dormant-capability table is
in scope. If the work tempts you toward one, run `_TEMPLATE.md` §2a and STOP — it
is almost certainly a sign you are over-building a read screen.

### 2b · Premise check (blocking — do BEFORE any edit)

This task asserts "no attendee detail screen exists; the feed tap dead-ends".
**Confirm it against the LIVE tree first**, citing `file:line`:
- `grep -rn "_detailLater\|/g/\|GatheringDetail" lib/` — is the snackbar still the
  tap handler, and is there still no detail route/DTO?
- Confirm `gathering_detail` is still granted to `anon` and returns `description`
  + `tiers` (`supabase/migrations/20260712100000_gathering_detail_draft_floor.sql`).

If a detail screen **already exists** (a later session beat this one), STOP — do
not invert or rebuild it. Mark the session `DONE — no-op` (or `BLOCKED`) with the
`file:line` proving the premise is stale, and report at the §5 gate. A stale
premise is an honest, valid outcome.

---

## 3 · EXECUTION RULES

- Follow `_TEMPLATE.md` §3 in full (locked stack · constitutional rules · small
  reviewable steps · **tree discipline / explicit-path staging** · own uncertainty).
- **Gates for this session** (the `flutter_client` lane, CLAUDE.md — no plan-gate;
  `touches_money`/`touches_trust` are both false):
  - **inline verify** — `flutter analyze` (0 new issues) + `flutter test` (green)
    + **mutation-teeth on the changed invariants** (§4): a test that a `0`-price
    tier renders **"Free"** (mutate → "UGX 0" turns it red), a test that a NULL
    `remaining` renders **no** "N left" (mutate → a number appears turns it red),
    and a test that an empty `gathering_detail` result renders the not-found state
    (mutate → spinner/crash turns it red).
  - **`zuka-designer`** — pixels change; the detail screen is (likely) unspecced.
    Spec it into the living doc; PriceText/sold-out/remaining copy is its call.
  - **`zuka-reviewer`** — ADR-028 conformance (route governance, no raw
    `supabase.rpc` in the UI, state-management shape) + the honest-state coverage.
- **Research before building.** The RPC contract already fixes the read shape —
  build to it, don't re-derive it. Use `zuka-researcher` only if a Vol-08/Vol-14
  question is genuinely open.
- **Africa-first.** 2GB Android / 3G: the screen loads from one RPC round-trip,
  degrades to a calm offline state, and never blocks on a map or an image.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] Tapping a **real gathering** feed card opens the detail screen for that id
      (feed→`context.push('/g/:id')` wired; `_detailLater` gone for gathering cards).
- [ ] The screen renders **title · venue (or Digital) · date-time range · type ·
      medium · description (when present) · ticket tiers** from `gathering_detail`,
      via a `ZukaRpcClient`-wrapped repo call and an immutable DTO — **no raw
      `supabase.rpc` in widget/provider code.**
- [ ] **PriceText law:** a `0`-price tier shows **"Free"**, never "UGX 0" — with a
      test that hard-fails on regression.
- [ ] **Sold-out / remaining honesty:** `is_sold_out` drives the sold-out
      treatment; "N left" appears **only** for a non-null `remaining` in 1..10 —
      with a test that hard-fails if a number is shown for NULL `remaining`.
- [ ] **Every state renders honestly:** loading · loaded · **empty/not-found**
      (zero-row DRAFT/stale id) · **ENDED/CANCELLED banner** (status branch) ·
      offline/timeout (calm, retry, no blanket auto-retry) — the empty-state case
      is covered by a hard-failing test.
- [ ] **Zero-login:** the screen works fully signed-out (`anon`) — verified, not
      assumed (a test or an explicit signed-out run).
- [ ] `flutter analyze` clean (no new issues) and `flutter test` green; **new
      tests committed** and re-runnable (they enforce, they don't narrate).
- [ ] `zuka-designer` spec appended to `ZUKA_DESIGN_LIVING_DOC.md`; `zuka-reviewer`
      verdict recorded (name each agent + verdict in §4a).
- [ ] No out-of-scope files touched (no create-form change, no claim/purchase
      wiring, no migration, no map, no new dependency). No secrets committed.
- [ ] Code committed forward-only, explicit-path staged, clear message (no AI
      trailer). Relevant Bible/RPC-contract docs still accurate (or discrepancy
      logged).

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Premise verified live (§2b) — always applies.** The dead-end tap + absent
      detail screen was confirmed in the LIVE tree (cite `file:line`) before any
      edit; if it proved stale, the session stopped and recorded that instead.
- [ ] **Gates ran** — name each agent (`zuka-designer`, `zuka-reviewer`, inline
      verify) + verdict, or an explicit by-name waiver.
- [ ] **Tests enforce, not narrate** — every verification claim is a committed
      test that hard-fails on regression (the three mutation-teeth above at minimum).
- [ ] **Bounded read is honoured on the client (RS029-F3).** `gathering_detail`
      returns only the **8 cheapest** tiers and **never a raw inventory count** —
      the UI must not imply a 9th tier exists nor reconstruct a count from a NULL
      `remaining`. (Contract already echoed; this session consumes it correctly.)
- [ ] **Anon surface consumed safely.** The screen is `anon`-reachable by design
      (Proof #2) and read-only; it introduces no new anon write and no new
      unbounded read (it calls one bounded, already-audited RPC).
- [ ] **No new `SECURITY DEFINER` fn, no migration, no PII written** — N/A by scope;
      confirm N/A rather than skipping silently.

Present this checklist filled in. **Do not claim done with unchecked boxes.** A
blocked hand-off is honest; a fake completion is not.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

Run `_TEMPLATE.md` §5 in full:

0. **Finalize-or-it-didn't-happen** — `DONE` requires (a) committed forward-only
   with the **final `main` SHA(s)** recorded (verify each is an ancestor of `main`),
   (b) this file's front-matter `status: DONE` **and** the filled §4/§4a + §7
   appended into it, (c) an `_INDEX.md` build row, (d) all of (a)–(c) apply to
   **this** session. This is a founder-directed session finalizing itself — the
   B-session self-finalize clause applies; do not leave it `PLANNED`-with-work.
1. Show the completed DoD checklist.
2. 4–6 line summary: what changed, where, any caveat (esp. the real load latency
   on a 3G-shaped path if you measured it).
3. **Ask me to confirm conclusion explicitly.** Wait for my "confirmed" (or
   "blocked" / "more work"). Do **not** write the next-session prompt until I confirm.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

Follow `_TEMPLATE.md` §6: finalise + archive THIS file to
`docs/sessions/archive/F007-2026-07-15-attendee-gathering-detail-screen.md`
(front-matter `DONE`, filled §4/§4a + §7 appended), add the `_INDEX.md` row, then
write the next F prompt. **This is a founder-directed track** (`next_prompt_mode:
founder-directed`) — do NOT auto-chain a task. Refresh the pointer
(`FLUTTER_NEXT.md`) to the directed-wait schema **and carry the F-track carry list
forward**, with the top candidate now clearly:

- **The 3-tap claim / buy CTA (F008 candidate)** — this screen makes tiers
  visible; the obvious next step is letting an attendee actually claim/buy from it
  (`claim_free_ticket` free path first; `initiate_ticket_purchase` is the paid,
  Flutterwave, `touches_money` path — a heavier session, security-gated).
- Then **description on the create form** (small backend `Sxxx` for the
  `create_gathering` `p_description` param, then the create-form field — now with a
  reader), then **poster** (Supabase Storage foundations first).

Commit the records forward-only (clear message, no AI trailer, explicit path).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION F007 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       founder-directed — open FLUTTER_NEXT.md (top candidate: 3-tap claim/buy CTA)
Audit:      docs/sessions/_INDEX.md updated · review owed: RF007
Watch-outs: <e.g. real detail-load latency on 3G; any status-branch edge; the
            claim CTA is deliberately deferred — the screen is read-only>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
