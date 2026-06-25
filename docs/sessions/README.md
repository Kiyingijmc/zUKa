# docs/sessions — The Session Chain

One Claude Code session = one task, start to finish. Each session ends by
writing the next session's prompt, so development advances as an auditable chain.

## Files
- **NEXT.md** — the prompt to run now. Open this, paste it into a fresh Claude
  Code session, go. (Always a copy of the current archive prompt.)
- **_TEMPLATE.md** — the canonical prompt template; sessions copy it to spawn
  the next prompt.
- **_INDEX.md** — append-only audit ledger; one row per session + a backlog.
- **archive/** — every session prompt, named `S<NNN>-<date>-<slug>.md`,
  sorting chronologically and by ID.

## To start a session
1. Open `NEXT.md`, paste it as the first message in a new Claude Code session.
2. Let it run preflight (location + global arsenal + subagents + dirs).
3. It does the one task, hits the conclusion gate, and waits for your confirm.
4. On "confirmed", it archives itself, updates `_INDEX.md`, writes the next
   prompt, and refreshes `NEXT.md`.

## To audit
Read `_INDEX.md` top to bottom — that's the whole build history. Each row links
by ID to the full prompt in `archive/`. Provenance (`parent_session`) lets you
trace any session back to the one that spawned it.