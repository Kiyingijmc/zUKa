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

**Phase 2 (designed, not built):** headless `claude -p` build → **independent**
review → remediation, with a 10-minute countdown finalize gate that auto-proceeds on
normal sessions but **holds for an explicit confirm** on `payment_rails`/`trust_os`/
`smart_bucket_qr`/`schema_change`. See ADR-031 for the full design and rulings.
