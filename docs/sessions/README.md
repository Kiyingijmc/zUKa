# docs/sessions — The Session Chain

One Claude Code session = one task, start to finish. Each session ends by
writing the next session's prompt, so development advances as an auditable chain.

## The three tracks

Work runs on three parallel, independently-numbered tracks. Each has its own
"run-next" pointer and its own review series; they never share a number line.

| Track | Session ID | Run-next pointer | Reviews | Purpose |
|-------|-----------|------------------|---------|---------|
| **Backend** | `S0--` | `NEXT.md` | `RS0--` | Supabase/Postgres — schema, RLS, RPCs, migrations, tests |
| **Flutter** | `F0--` | `FLUTTER_NEXT.md` | `RF0--` | the app — `lib/` (F003 is a founder-directed exception that also touches migrations) |
| **Directed** | `NDS0--` | `NEXT_DIRECTED.md` | `RNDS0--` | founder-directed — §6 stops and waits for direction instead of auto-chaining |

All three spawn build prompts from the same **`_TEMPLATE.md`** and archive to the
same **`archive/`**; the only per-track differences are the ID prefix, the
run-next pointer, and (for `NDS0--`) the founder-directed conclusion (`§6`).

## Files
- **NEXT.md** — the backend (`S0--`) prompt to run now. Open it, paste it into a
  fresh Claude Code session, go. (Always a copy of the current archive prompt.)
- **FLUTTER_NEXT.md** — the same, for the Flutter (`F0--`) track.
- **NEXT_DIRECTED.md** — the same, for the founder-directed (`NDS0--`) track; its
  `§6` does **not** auto-generate — it stops, waits for the founder to name a
  target (or asks for a recommendation), then analyzes/audits/evaluates/
  recommends, and only writes the next prompt on approval.
- **_TEMPLATE.md** — the canonical *build* prompt template; sessions copy it to
  spawn the next prompt (any track).
- **_REVIEW_TEMPLATE.md** — the *review* prompt template. A master-engineer audit
  pass over any session's prompt, results, and output; runs on Opus 4.8 (primary)
  or Fable 5. Track-aware: set `review_track` (`S`/`F`/`NDS`) and its `session_id`
  becomes `R`+the target (`S013→RS013`, `F002→RF002`, `NDS001→RNDS001`). It
  carries a self-resume protocol (§7): when context grows large it rewrites itself
  to `_REVIEW_RESUME.md` so a fresh session continues with no context loss.
- **_INDEX.md** — append-only audit ledger; one row per session + the R-series
  ledger + a backlog. Spans all three tracks (the **Track** column names which).
- **archive/** — every session prompt, named `<ID>-<date>-<slug>.md`
  (`S<NNN>`/`F<NNN>`/`NDS<NNN>`), sorting chronologically and by ID.
- **artifacts/** — on-device screenshots and other evidence a session produced.
- **../session-reviews/** — durable audit reports, one per reviewed session,
  named by the review's own id: **`R<ID>.md`** (`RS013.md`, `RF001.md`,
  `RNDS001.md`); the review's memory lives here, not in chat. Spec/design reviews
  that are **not** a session review use the `RSPEC-<slug>.md` prefix so they never
  collide with the per-session series.

## To start a session
1. Open the right pointer for your track (`NEXT.md` / `FLUTTER_NEXT.md` /
   `NEXT_DIRECTED.md`) and paste it as the first message in a new session.
2. Let it run preflight (location + global arsenal + subagents + dirs).
3. It does the one task, hits the conclusion gate, and waits for your confirm.
4. On "confirmed", it archives itself, updates `_INDEX.md`, writes the next
   prompt (or, for `NDS0--`, waits for direction), and refreshes its pointer.

## To review a session
Copy `_REVIEW_TEMPLATE.md`, set `review_track` + the target id (or leave
`review_target: auto`). The **§1 debt gate** pays down the oldest un-reviewed
session **in that track first** — the three tracks have independent debt queues,
so an un-reviewed `F0--` session never blocks an `S0--` review. The report lands
at `../session-reviews/R<ID>.md`.

## To audit
Read `_INDEX.md` top to bottom — that's the whole build history across all tracks.
Each row links by ID to the full prompt in `archive/` and (via the R-series
ledger) to its review. Provenance (`parent_session`) lets you trace any session
back to the one that spawned it.

## The `zuka` orchestrator (ADR-031 — PROPOSED)

`scripts/zuka/zuka` is a thin, file-based CLI over this chain (Bash + `jq` + `tmux`
+ `git`; no new dependency). It does not replace any file here — it *moves* the
state these files already hold, and preserves every gate. Adoption is pending the
founder marking **ADR-031 ACCEPTED**.

**Phase 1 (available now — no model runs autonomously):**
- **Capture ideas without claiming a number** — `zuka backlog add "<desc>" --track F`.
  Ideas live in `_BACKLOG.md` under a permanent **slug**; a real `S###`/`F###`/`NDS###`
  id is minted **only at promotion**, from the true high-water mark across `_INDEX` +
  `archive/` + pointer frontmatter + **live worktree drafts** + `session/*` branches.
  This is the structural fix for the F004 id-collision trap.
- **Promote** — `zuka backlog promote <slug>` (or `zuka session new <track> --slug …`)
  mints the id, scaffolds the prompt from `_TEMPLATE.md`, and refreshes the pointer.
- **See the board** — `zuka status` · `zuka backlog ls` · `zuka deps` (advisory
  cross-track `needs`/`unblocks`) · `zuka next <track>`.
- **tmux** — `zuka up` builds the `zuka-app` session (`0:supabase 1:flutter
  2:brainstorming`, 3 panes each); `zuka down`/`attach`. Idempotent; `up` no-ops on an
  existing session, so it never disturbs a running one. `ZUKA_TMUX_SESSION` overrides
  the session name.

**Phase 2 (built — gated headless loop):**
- `zuka run <track>` runs the track's current pointer as a **headless `claude -p`**
  job in an isolated worktree, then launches an **independent** review job
  (`_REVIEW_TEMPLATE.md` → `docs/session-reviews/R<ID>.md`, ending `ZUKA-VERDICT: PASS|
  CHANGES`); a `CHANGES` verdict triggers a **remediation** job in the same worktree.
  It then **arms the finalize gate and returns** (non-blocking — the countdown lives
  in state, so a closed pane never loses it).
- `zuka tick` drives armed gates once — auto-proceeding the **due, non-risky** ones;
  run it on a timer in the dashboard pane: `watch -n 30 'scripts/zuka/zuka tick'` (or
  pg_cron). `zuka confirm/pause/reject <ID>` are the manual controls.
- **The exemption is enforced:** `task_domain ∈ {payment_rails, trust_os,
  smart_bucket_qr, schema_change}` arms with **no countdown** — `tick` skips it; only
  an explicit `zuka confirm` finalizes. Everything else auto-proceeds after
  `ZUKA_GATE_SECONDS` (default 600).
- **Finalize** mechanizes `_TEMPLATE §5`: ff-merge the session branch (rebase-if-needed,
  never a merge commit), set the archive `status: DONE`, append the `_INDEX` row,
  commit those by **explicit path** (no AI trailer), remove the worktree, record the
  final `main` SHA.
- **Runner is injectable:** real mode uses `claude` (`ZUKA_CLAUDE_CMD` /
  `ZUKA_CLAUDE_FLAGS`, default `-p --permission-mode acceptEdits`); tests/custom
  drivers set `ZUKA_RUNNER`. A `.claude/state/PAUSE_ALL` sentinel blocks all runs.

> **Live-shakeout caveat:** the loop's orchestration (state machine, gate, exemption,
> finalize/merge) is verified deterministically via a mock runner. The real
> model-driven build/review/remediate legs need **one supervised low-risk live run**
> (a docs/test-only `S` session) before the auto-proceed is trusted unattended.

**Phase 3 (feeders):**
- **Brainstorm intake** — `zuka idea "<desc>" --track F`, or bulk `zuka backlog import
  <file>` (one idea per line, optional leading `[S|F|NDS]`, `#` comments skipped). Point
  the brainstorming window's output at a file and import it.
- **Review-carry harvest** — a review report may emit `ZUKA-CARRY: <track> <desc>`
  lines; at finalize they are appended to `_BACKLOG.md` (`source: review-carry`, deduped),
  so a review's "future session" items become durable backlog rows automatically.
  **Emission contract (RF044-1):** a carry counts only when the line **begins with**
  `ZUKA-CARRY:` (not merely starts at column 0 — a bullet or bolded lead-in at
  column 0 does not qualify) and sits outside any fenced code block, on one line.
  Quoting a carry inside prose (e.g. *"close the carry `` `ZUKA-CARRY: F RF037-F` ``
  from …"*) or showing the shape inside a fenced template is *not* an emission and
  is skipped — an earlier unanchored match minted five phantom `inbox` rows from
  exactly that, one of which burned a whole session (F044) on work already closed.
  Carries are also deduped by their `RF0xx-<letter>` marker, so re-naming an
  already-tracked carry id never mints a second row.
- **Dep-aware `zuka plan <track>`** — suggested order (ready-first, then blocked with
  their blockers), honoring `needs`/`unblocks` — advisory, override freely.

**Operations (WSL + crash/reboot):**
- **Start after opening a WSL terminal:** `zuka start` — heals anything a prior
  shutdown interrupted, then launches a **background ticker** (`zuka tick` every
  `ZUKA_TICK_INTERVAL`s, default 30) that drives due gates. `zuka up` (optional) builds
  the managed tmux layout; `zuka stop` stops the ticker. There is no true "boot" in WSL —
  re-run `zuka start` after `wsl --shutdown` / a Windows restart. (To automate, add
  `cd ~/zuka && scripts/zuka/zuka start >/dev/null` to `~/.bashrc`.)
- **What survives a shutdown:** all on-disk state — backlog, minted ids, `_INDEX`,
  worktrees/branches, and any **armed gate** (the countdown lives in state, so `tick`
  resumes it). A job killed mid-`build`/`review`/`remediate` is detected on the next
  `zuka recover`/`tick` (via the Linux `boot_id`) and marked **`interrupted`** —
  re-runnable with `zuka run <track>` (its worktree is kept); a job killed mid-`finalize`
  is marked **`blocked`** for manual inspection (a partial merge may exist). `zuka status`
  flags stale jobs. The ticker only touches git when a gate actually finalizes, so it is
  idle-cheap; a finalize that races a manual commit fails ff-only and keeps the worktree.

### Intelligent backlog (ADR-031 amendment, 2026-07-15)
- `zuka triage [track]` — the board brain: auto-retires delivered rows (Cat-1),
  ranks READY (leverage > source > age), flags stale (Cat-3) and 🔒 risk items,
  lists ambiguous-track (`?`) rows. Model-free, safe to run anytime.
- `zuka go <track>` — activate the top-ranked ready item (mints id + scaffolds
  the prompt); runs the Category-2 premise gate first.
- `zuka route <slug> <track>` — set a `?` row's track by hand.
- `zuka digest` — founder analytics: armed-gate countdowns, recently DONE,
  per-track state, backlog health, 7-day throughput. Opt-in ticker push via
  `ZUKA_DIGEST_INTERVAL`.
- `zuka brainstorm [track]` — opt-in model advisor; proposes candidate ideas into
  `docs/sessions/_ADVISOR.md` (staging only — never authoritative state). Accept
  via `zuka backlog import docs/sessions/_ADVISOR.md`.

See ADR-031 for the full design and rulings, including the amendment governing
`zuka brainstorm`'s model-in-the-planning-layer invariants.
