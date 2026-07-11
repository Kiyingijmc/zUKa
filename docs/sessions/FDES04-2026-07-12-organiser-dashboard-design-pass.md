---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "FDES-04"
date:          "2026-07-12"
slug:          "organiser-dashboard-design-pass"
parent_session: "none"               # founder-directed design pass — scoped from a
                                     # 2026-07-12 brainstorm (day-of organiser dashboard)
status:        "PLANNED"             # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ui_ux"              # zuka-designer LEADS (specs only, no code)
touches_money: true                 # dashboard surfaces derived ticket revenue (read-only)
touches_trust_or_identity: true     # organiser ownership signal; "trust never a number" guard
drl_impact:    "none"               # facts-only read surface; no DRL advance
touches_dormant_capability: "Digital Twin Engine"  # Appendix J — live capacity/queue visibility
model_intent:  "fable-5"            # founder-directed interactive design pass
next_prompt_mode: "founder-directed"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Design Pass FDES-04 · Day-of-Event Organiser Dashboard

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task: a **design pass**, specs only, no code.
> `zuka-designer` LEADS; output APPENDS to `docs/design/ZUKA_DESIGN_LIVING_DOC.md`.
> Lineage: scoped from a founder brainstorm (2026-07-12). Review owed: **RFDES04**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines (esp. red line 1
   "trust is never a number" and red line 5 "the three sacred proofs").
2. `CLAUDE.md` — the operating contract.
3. `docs/design/ZUKA_DESIGN_LIVING_DOC.md` — **the doc you will amend.** Read §5
   (Go Live), §6 (attendee `/g/:id` detail), and §9 (App Shell & Navigation /
   route map). Your new section slots near §5 and registers a route in §9.
4. `docs/flutter/README.md` + `docs/architecture/ADR-028.md` — the frozen shell
   (Riverpod + go_router, zero new deps). `ZUKA_FLUTTER_DESIGN_TOKENS.md`
   (Colour-as-Information: coral = LIVE only, neutral ink for chrome) and
   `ZUKA_FLUTTER_RPC_CONTRACT.md` (NO-CACHE for live/authority reads; ZK4xx codes).
5. `docs/architecture/ADR-027.md` + `docs/architecture/books-appendices/ZUKA_Appendix_J_Dormant_Capability_Registry.md`
   — this feature's activation trigger IS the **Digital Twin Engine** row
   ("organisers requesting live capacity/queue visibility mid-event"). Read the
   trigger; the *predictive* twin stays dormant — only a **live raw-count read
   surface** is in scope.
6. `docs/architecture/canonical-volumes/ZUKA_Architecture_Bible_Volume_XX_Data_Readiness_Assessment.md`
   (DRL ladder) — confirm DRL 0–1 **forbids** predictions/forecasts/scoring.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip)

Report a pass/fail table. This is a **specs-only** pass, so no DB probe is needed
(skip the SQL reachability check).

- **1a · Location:** `pwd` is the ZUKA repo root; `git remote -v` is NOT the
  `zukabible` planning repo; `ls SOUL.md CLAUDE.md docs/ .claude/agents/` OK.
- **1a · Worktree isolation (mandatory if any sibling session is live —
  ratified 2026-07-10 after shared-index collisions):** if any other track is
  running, create a worktree before touching a file:
  ```bash
  git worktree add .claude/worktrees/FDES-04 -b session/FDES-04
  cd .claude/worktrees/FDES-04
  ```
  ff-only merge back at the conclusion gate. Solo-at-root is fine.
- **1c · Subagents present:** `ls .claude/agents/` — need `zuka-designer`
  (leads), `zuka-reality-checker` (mandatory gate — dormant capability),
  `zuka-legal` (attendance/PII on a display surface).
- **1d · Session dir + index exist.** (Do NOT append an `_INDEX.md` row now — the
  row is added only at the conclusion gate, §6, when this is DONE.)

Only on all-pass (or explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Design pass — the day-of-event organiser dashboard, reached by an
organiser tapping their own Gathering listing.

**Why it matters / what it unblocks:** Today tapping a gathering hits a
`_detailLater()` stub; an organiser has **no view of their own live event** and
the go-live flow drops them back on the public feed with nothing to return to.
The data an organiser most wants on the night — *how many people are actually in
the door* — already exists (`check_in_ticket`, `TicketCheckedIn` +
`AttendanceSeedRecord`, `gathering_tier.tickets_sold`) but is never surfaced.
This pass writes the screen spec so the S-track (read RPC) and F-track (Flutter
build) can follow.

**Exact scope — amend `docs/design/ZUKA_DESIGN_LIVING_DOC.md`:**

- **New section (near §5 Go Live): "Organiser Dashboard (`/manage/:id`)."** Spec
  the **calm reassurance glance**, top → bottom, with all states:
  1. **Hero — "In the door":** `CHECKED_IN` count vs `capacity`, large, with a
     quiet fill bar. The single dominant number.
  2. **Status line:** LIVE now · starts in Xh · ended — from `gathering.status` /
     `starts_at`. **Coral only when genuinely LIVE** (Colour-as-Information).
  3. **Expected vs arrived:** `tickets issued` (claimed + sold) as the
     denominator of intent ("142 in · 210 tickets out"). No no-show *prediction*.
  4. **Arrival pulse:** check-ins in the last ~15 min — an *observed count*, not a
     forecast (permitted at DRL 0–1).
  5. **Live activity feed:** a quiet scroll of recent `TicketCheckedIn` /
     `TicketClaimed` / `TicketPurchased`, relative timestamps.
  6. **Quiet `[Set up gate / scanner]` door:** a low-emphasis row — the seam
     toward operational gate-control (already anticipated at living-doc §1183).
  - **Revenue:** a **collapsible "Sales" block shown only when non-zero** (ticket
     `price_ugx` only). Under free-first (ADR-026) most tiers are 0 → attendance
     is the signal, not money. Never surface `commission_debt_ledger` or
     vendor-order money here (vendor-direct; NPS-Act posture).
  - **States to draft:** pre-event (not started) · live · ended · empty (no
     check-ins yet) · error/stale-poll (hold last-good data, degrade gracefully —
     never flash-to-error). State the **~10–15s poll cadence** and its offline
     tolerance; note the contract is **push-ready** so Realtime can be layered in
     later with no redesign.
- **Route registration in §9:** register **`/manage/:id`** as the organiser door
  (a distinct surface, NOT a branch of the attendee `/g/:id` detail). Specify the
  **tap fork**: an organiser tapping their own listing routes to `/manage/:id`;
  everyone else keeps the attendee `/g/:id` path. The fork needs an `is_owner`
  signal from the backend feed read model (default false — **zero-login discovery
  must not regress**); the client flag is for routing only, and the server RPC
  enforces ownership independently. Back-stack: `/manage/:id` seeds Pulse beneath
  so Back never exits the app.
- **Backend contract note (for the S-track, not built here):** the screen is fed
  by ONE read RPC `gathering_live_snapshot(p_gathering_id)` returning a single
  JSON payload with a `schema_version` seam. Enumerate the fields the design needs
  so the S-track builds exactly that shape. Log every field as a backend gap —
  **invent no RPC that doesn't exist.**

**Explicitly OUT of scope (do NOT touch this session):**
- No Dart/SQL/migrations — **specs only.** No RPC built, no route wired.
- No operational gate-control screen (per-gate throughput, staff status, remote
  controls) — that is the *future* B surface; only its quiet door is specced.
- No predictive/analytics content: no revenue forecast, no-show rate, vibe score,
  retention cohorts, demographics, heat maps (DRL-forbidden and/or dormant).
- No attendee `/g/:id` redesign; no "my gatherings" list (out of scope, §500).

**Relevant Bible / ADRs:** Appendix J (Digital Twin Engine, dormant); ADR-027
(pre-proposal gate); ADR-028 (shell); ADR-026 (free-first); Vol XX (DRL); Vol IV
Gatherings Engine §1282 (real-time operational intelligence — the data model);
`CONCEPT_Unspecced_Features_Register.md:145` (Organiser Analytics Dashboard).

### 2a · ADR-027 pre-proposal gate (mandatory — this touches a dormant capability)
1. **DRL/CRL floor:** the *predictive* Digital Twin fails the floor (DRL 0) → it
   stays dormant. A **live raw-count read surface** reports facts the platform
   already emits — build-eligible as a read, not an engine. State this explicitly.
2. **Rule-of-Three + zero-cost seam:** the dashboard is ONE read RPC + ONE
   screen behind an isolated `/manage/:id` route; gate-control (B) and reporting
   (C) attach later as sub-tabs. Reserve the seam, don't build B/C.
3. **`zuka-reality-checker` is a mandatory gate** (front-matter
   `touches_dormant_capability` is non-none): it must confirm the three sacred
   proofs don't regress, the predictive twin stays dormant, no backend is invented.

---

## 3 · EXECUTION RULES

- **`zuka-designer` leads**; output APPENDS to the living doc (specs only, no code).
- **Facts only.** Every number on the screen is an observed count/rate the
  platform already emits. If a proposed element requires a prediction or a score,
  cut it and log it as DRL-gated future work.
- **Honour the constitutional rules:** three sacred proofs (60s Go Live ·
  zero-login discovery · 3-tap ticket) don't regress; trust is never a number;
  Africa-first (2GB/3G — the poll cadence and stale-tolerance must reflect this).
- **Money semantics (`touches_money`):** state that revenue = SUM of ticket
  `price_ugx` only, settling nowhere new; ZUKA stays out of aggregator status;
  vendor/commission money never appears on this surface.
- **DPPA (`zuka-legal` gate):** an attendance display is personal-data-adjacent
  (who's in the room). Confirm the activity feed carries **no raw PII** and state
  the data-subject-rights posture for what the organiser sees.
- **Tree discipline:** worktree if siblings live (§1a); commit by explicit path;
  no AI co-author trailer; do NOT edit `_INDEX.md` until the conclusion gate.
- **Own uncertainty.** If a fact isn't actually emitted yet, log it as a gap —
  don't spec a screen around data that doesn't exist.

---

## 4 · DEFINITION OF DONE (testable)

- [ ] Living doc has a new **Organiser Dashboard (`/manage/:id`)** section: all
      six content blocks + revenue-when-non-zero, all five states, poll cadence +
      stale-tolerance, push-ready note.
- [ ] §9 registers `/manage/:id` and specifies the `is_owner` tap-fork; zero-login
      discovery posture on the feed explicitly preserved (default false).
- [ ] Every backend field the design needs is logged as an S-track gap under a
      named RPC contract (`gathering_live_snapshot`, `schema_version` seam); **no
      RPC or field invented as if it exists.**
- [ ] All facts-only: no forecast/score/cohort/demographic content present
      (reality-checker verified); predictive twin stays dormant.
- [ ] Money framing correct: ticket-`price_ugx`-only, never commission/vendor.
- [ ] Gates ran, named with verdicts: **zuka-designer** (led), **zuka-reality-
      checker** (dormant-capability gate), **zuka-legal** (attendance/PII).
- [ ] Three sacred proofs confirmed non-regressed.
- [ ] Specs only — no `.dart`/`.sql` changed. Living-doc Status Index bumped.
- [ ] Committed forward-only (explicit path, no AI trailer); worktree ff-merged if
      used; review owed: **RFDES04**.

**Do not claim done with unchecked boxes.** If blocked, mark `BLOCKED` and say why.

---

## 5 · CONCLUSION GATE

0. **Finalize-or-it-didn't-happen:** not `DONE` until (a) committed forward-only,
   (b) this file's front-matter is `status: DONE` with the filled §4 + §7 appended,
   (c) an `_INDEX.md` row exists. State the commit sha in §7.
1. Show the completed DoD checklist.
2. Give a 4–6 line summary: what was specced, where, any caveat.
3. **Ask the founder to confirm conclusion explicitly.** Do not write the next
   prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after founder confirms)

1. Finalise this record: front-matter `status: DONE`, append filled §4 + §7,
   move to `docs/sessions/archive/FDES04-2026-07-12-organiser-dashboard-design-pass.md`.
2. Append one row to `docs/sessions/_INDEX.md`.
3. **Write the next prompt — the S-track backend read-RPC session** (copy
   `_TEMPLATE.md`): build `gathering_live_snapshot(p_gathering_id)` +
   the `is_owner` feed signal, to the contract this design pass logged.
   Frontmatter: `task_domain: ticketing`, `touches_money: true`,
   `touches_trust_or_identity: true`, gates = `zuka-backend` + `zuka-tester` +
   **independent** `zuka-security` (reads ticket money). Save to
   `docs/sessions/archive/S0NN-...` and refresh `NEXT.md`.
   (The F-track `/manage/:id` Flutter build follows the S-track — note it in §7.)

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION FDES-04 — <status>
Did:        <one line>
Changed:    docs/design/ZUKA_DESIGN_LIVING_DOC.md (+ Status Index)
Next:       S0NN — "gathering-live-snapshot" (backend read RPC + is_owner signal)
            then F0NN — "/manage/:id organiser dashboard" (Flutter build)
Audit:      _INDEX.md updated · review owed: RFDES04
Watch-outs: dormant-capability seam (Digital Twin stays dormant); facts-only;
            free-first → attendance is the signal, not revenue
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
