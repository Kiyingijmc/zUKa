# ZUKA Orchestrator — Intelligent Backlog Layer (design)

```
Date:     2026-07-15
Status:   DESIGN — approved in brainstorm (founder), pending implementation plan
Author:   founder-directed orchestrator brainstorm (Kiyingi James + Claude)
Scope:    scripts/zuka/zuka  ·  docs/sessions/_BACKLOG.md  ·  new _ADVISOR.md
Governs:  ADR-031 amendment (model-assisted planning) — written alongside
Depends:  ADR-031 (session orchestrator), ADR-014 (systems flag, humans act),
          CLAUDE.md §3 (dev-tooling adoption requires an ADR)
```

## 1. Problem

The `zuka` orchestrator (ADR-031) already captures ideas by slug, mints ids only
at promotion, runs the gated Phase-2 headless loop, and harvests review-carries.
But the **planning brain on top of that backlog is still entirely manual**:

- **Selection is unranked.** `zuka next`/`zuka plan` list READY items in table
  order — no notion of which ready item is most valuable. The founder picks by eye.
- **Cleanliness is a hand-chore.** Rows marked `done` sit in the inbox until
  hand-retired; the last ~5 commits on `main` are all
  `chore(backlog): retire stale item`.
- **The empty-session trap is unguarded at scheduling time.** An `inbox` item
  whose premise was silently delivered by another session (the
  `register-s011-vendor-events` → S034 / F005 no-op case) can still be promoted
  into an empty session. The `id-mint-slug-dedup-before-minting` backlog item is
  this exact gap, still open.
- **Routing is manual.** The `?` track is assigned by hand; `import`/`idea`
  default to `?`.
- **No net-new ideation or prompt drafting.** Nothing proposes candidate sessions
  or drafts prompt prose; the NDS "recommend" step waits on the founder to even
  begin thinking.
- **No founder-facing analytics.** Gate countdowns, throughput, per-track state,
  and backlog health live scattered across files; there is no single digest.

## 2. Approach: a governed hybrid

A **deterministic spine** (bash, no new dependency) does ranking, routing, and
janitorial work and *acts* only where a mistake is git-reversible and certain.
An **opt-in model advisor** (`claude -p`, staging-file-only) does the generative
work and *never* mutates authoritative state.

The design is disciplined by ZUKA's constitution: **ADR-014 — systems flag,
humans act.** Every autonomous write is either (a) mechanically certain and
reversible, or (b) routed through a human-run command.

### Data-flow invariants (the safety spine — never violate)

1. **The model writes only to `_ADVISOR.md`.** It never edits `_BACKLOG.md`, a
   pointer, `_INDEX.md`, or any migration.
2. **Every id-mint / backlog mutation goes through a deterministic command a
   human ran** (`zuka go`, `zuka backlog import/promote`, `zuka triage`'s Cat-1
   sweep).
3. **Category-1 auto-retire is the *only* autonomous backlog write**, and only
   when the row is `done` *and* its cited id is confirmed `DONE` in `_INDEX.md`.
4. **The Category-2 premise gate lives at promotion** and blocks the
   empty-session trap.
5. **Risk (🔒) and NDS keep their existing human gates untouched** — the design
   adds no new autonomy anywhere near money, trust, or founder-directed builds.

## 3. Components

### 3.1 `zuka triage` — the deterministic board brain (model-free)

The everyday command: safe, offline, free. On each run it:

- **Auto-retires Category 1** — every inbox row with `status=done` whose cited
  session id is confirmed `DONE` in `_INDEX.md` is removed from the table, with a
  one-line audit note appended to the promoted/audit log. Reversible via git.
  This is the hand-chore, mechanized.
- **Ranks READY per track** — score, in strict lexicographic priority:
  1. **Leverage** — count of other backlog items whose `needs` names this slug
     (i.e. how many this item `unblocks`). More = higher.
  2. **Source** — `review-carry` / security-flagged > `founder` > `discovered` >
     `brainstorm`.
  3. **Age** — older `added` date rises (anti-staleness pressure, gentle
     tie-breaker).

  Blocked items (unsatisfied `needs`) never rank. Risk-domain items
  (`payment_rails` / `trust_os` / `schema_change` — the Phase-2 no-auto-proceed
  set) rank **on merit** and carry a **🔒** tag so the founder knows they route to
  the security/legal builders and a manual finalize. Priority and risk are
  orthogonal (option A).
- **Flags Category 3** — inbox items whose `added` date is older than
  `ZUKA_STALE_DAYS` (default 21): a soft "still relevant?" nudge. Never touched.
- **Lists ambiguous-track** — `?` items that routing could not confidently
  classify (§3.2), inviting a `--track` fix.

Output is a compact per-track board; `zuka next`/`zuka plan` remain as the
lower-level views they are today.

### 3.2 Routing — deterministic track inference

Keyword signal-sets classify `?` items:

- **S** ← migration, RLS, RPC, schema, event, ledger, REVOKE, GRANT,
  `SECURITY DEFINER`, index, pgTAP, trigger, Edge Function, pgmq…
- **F** ← app, screen, console, UI, flow, widget, `lib/`, Flutter, navigation,
  design token…
- **NDS** ← founder-directed, audit, evaluate, recommend, strategy (usually set
  by hand anyway).

**Confident win → auto-fill the track** on the row. **Tie or no signal → leave
`?` and flag** it in `zuka triage`. Track is trivially reversible and a `?` item
cannot be ranked into any track's queue, so resolving `?` is real, useful work.

### 3.3 `zuka go <track>` — one-command, human-triggered activation (option A)

`zuka triage` *recommends* the top-ranked ready item per track. **`zuka go
<track>`** is a thin wrapper over the existing `promote` / `session new` path
that mints the id and scaffolds the prompt into the pointer. **No auto-promote.**

Promotion stays the single choke point, and it is where the **Category-2
premise-stale gate** lives:

> Before minting an id, `promote` / `session new` compares the candidate slug (and
> a normalized form of its desc) against archived `DONE` sessions in `_INDEX.md` +
> `archive/`. On an exact/near match it **refuses loudly** —
> `"already delivered by <id> — no build"` — and offers to retire the row as
> Category 1 instead. This is the `id-mint-slug-dedup-before-minting` backlog item,
> made real, closing the F004/F005 double-book from the scheduling side.

### 3.4 `zuka brainstorm [track]` — the opt-in model advisor (generative half)

Shells out to `claude -p` via the *same* headless machinery Phase 2 already uses
(`ZUKA_CLAUDE_CMD` / `ZUKA_RUNNER` injectable). It reads repo state + the Bible +
the current backlog and **writes only to `docs/sessions/_ADVISOR.md`**:

- Candidate net-new ideas, each with a one-line rationale and a suggested track.
- For a named slug, a drafted `_TEMPLATE` task-body (prompt prose).

The founder skims `_ADVISOR.md`, then pulls the wanted items through the existing
deterministic gates — `zuka backlog import _ADVISOR.md` (dedup + track) and
`zuka go <slug>` (Cat-2 premise gate + id-mint). The advisor is simply an
**automated producer of the file `zuka backlog import` was already built to
consume.** It touches no authoritative state (invariant 1).

### 3.5 NDS auto-recommend (option a — approval gate preserved)

The orchestrator may **auto-run the NDS *recommend* step** (analyze / audit /
evaluate / recommend) via the advisor and park its analysis + a drafted directed
prompt in `_ADVISOR.md` (or `_NDS_PROPOSED.md`). This removes only the "wait for
the founder to start thinking" delay.

It **never builds NDS unattended.** §6's founder-approval contract is intact: the
drafted prompt becomes `NEXT_DIRECTED.md` only when the founder says go. Because
the founder gate already sits in front of every NDS build, the money/trust
exemption logic needs no re-litigation for this track.

### 3.6 `zuka digest` — founder analytics + optional push

A deterministic reporting view (reads `_INDEX.md`, `.claude/state/`,
`_BACKLOG.md` — computes nothing risky):

- **Armed-gate countdowns** — each armed Phase-2 gate, its remaining seconds (or
  `no-countdown` for the money/trust exemption set), and the manual controls.
- **Recently DONE** — last N finalized sessions across all tracks, from `_INDEX`.
- **Per-track state** — S / F / NDS: current pointer id + slug + status (as
  `zuka status` shows), plus each track's ranked next (from §3.1).
- **Backlog health** — counts of inbox / blocked / ready / Cat-3-stale /
  ambiguous-track, and how many Cat-1 rows the last `triage` retired.
- **Throughput** — sessions finalized per week per track (simple `_INDEX` scan).

Delivery: **pull by default** (`zuka digest`), with **opt-in push** — the
existing background ticker (`zuka start`) may, every `ZUKA_DIGEST_INTERVAL`
(default off), write the digest to `.claude/state/DIGEST.md` and print a one-line
heartbeat, so a glance at the dashboard pane keeps the founder current without a
new notification dependency. No new stack surface; push is off unless enabled.

## 4. Governance — ADR-031 amendment

The deterministic spine (§3.1–3.3, §3.6) is a **pure extension of ADR-031's
existing file-based commands** — no new dependency, no new model surface — so it
needs no separate ADR.

Putting a model in the **planning** layer (§3.4 `zuka brainstorm` + §3.5
auto-running the NDS recommend step via `claude -p`) is a genuine Adaptive-Zone
move. Per CLAUDE.md §3 it is recorded as an **ADR-031 amendment**, written
alongside the code:

> **ADR-031 Amendment — model-assisted planning (2026-07-15).** The orchestrator
> may invoke a model (`claude -p`) in the planning layer under three binding
> constraints: (1) model output lands only in the `_ADVISOR.md` staging file and
> never in authoritative state; (2) every backlog/pointer/id mutation remains a
> deterministic command a human ran; (3) the NDS founder-approval gate and the
> money/trust Phase-2 exemption are untouched. Reversible: disabling
> `zuka brainstorm` and the NDS auto-recommend leaves the deterministic spine
> fully functional.

## 5. Testing

Extends the existing mock-runner pattern (no live model call in CI):

- **Scoring** — fixture backlogs → assert ranked order (Leverage > Source > Age),
  incl. 🔒-tag presence and blocked-item exclusion.
- **Category 1** — fixture with a `done` row + matching `_INDEX` `DONE` → assert
  the row is retired with an audit line; a `done` row *without* an `_INDEX` match
  → assert it is **not** retired.
- **Category 2** — promote a slug matching an archived `DONE` session → assert the
  loud refusal and no id minted.
- **Routing** — `?` fixtures with clear S/F/NDS signals → assert auto-fill;
  tie/no-signal fixtures → assert left `?` and flagged.
- **Advisor boundary** — run `zuka brainstorm` with `ZUKA_RUNNER` mock → assert it
  writes only `_ADVISOR.md` and mutates no authoritative file (invariant 1).
- **Digest** — fixture state → assert countdowns, DONE list, health counts render;
  push writes `.claude/state/DIGEST.md` only when the interval is enabled.

## 6. Out of scope (YAGNI)

- No auto-promote and no self-directed NDS builds.
- No model in the Cat-2 gate (deterministic slug/desc match only; the advisor may
  *offer a second opinion* into `_ADVISOR.md`, but the gate itself is rules-only).
- No new notification stack — push is a file + heartbeat line in the existing
  ticker, nothing more.
- No risk-based deprioritization — the Phase-2 exemption is the sole money/trust
  safety mechanism (option A).

## 7. Command surface (summary)

| Command | Engine | Acts? | Purpose |
|---|---|---|---|
| `zuka triage` | deterministic | Cat-1 retire only | board brain: retire, rank, flag, route |
| `zuka go <track>` | deterministic | mints id (human-run) | activate top-ranked ready item; Cat-2 gate |
| `zuka brainstorm [track]` | model | writes `_ADVISOR.md` only | net-new ideas + drafted prompts |
| `zuka digest` | deterministic | no | founder analytics; opt-in ticker push |

Existing `next` / `plan` / `deps` / `status` / `backlog` / `run` / `tick` /
`confirm` are unchanged.
