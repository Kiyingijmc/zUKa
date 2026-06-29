---
session_id:    "S001"
date:          "2026-06-25"
slug:          "project-repo-init"
parent_session: "seed"
status:        "DONE"
task_domain:   "infra"
touches_money: false
touches_trust_or_identity: false
drl_impact:    "none"
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S001 · 2026-06-25 · "project-repo-init"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by **seed** (the first in the chain).

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — the Supabase-
   first capability map (this is an infra task, so this matters).

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — report a pass/fail table; STOP on any fail)

### 1a · Location
```bash
pwd
git rev-parse --show-toplevel 2>/dev/null || echo "no git repo yet"
git remote -v 2>/dev/null
ls SOUL.md CLAUDE.md docs/ .claude/agents/ >/dev/null 2>&1 && echo "structure OK"
```
- Expected here: you ARE in `~/zuka`, the docs/SOUL/CLAUDE structure exists, but
  **there may be no git repo yet** — initialising it is part of THIS task, so
  "no git repo yet" is acceptable this once. Confirm the folder is `~/zuka` and
  is NOT a clone of `migmatNails/zukabible`.

### 1b · Arsenal installed GLOBALLY (user scope, not project)
```bash
claude plugin list
claude plugin marketplace list
```
Verify each is present **and global**:

| Type | Item | Source |
|---|---|---|
| marketplace | knowledge-work-plugins | anthropics |
| marketplace | financial-services-plugins | anthropics |
| marketplace | Claude-Code-Plugins | danielrosehill |
| plugin | finance / marketing / product-management / legal | knowledge-work-plugins |
| plugin | claude-for-legal | anthropics |
| plugin | legal-investigative / security-checkup | danielrosehill |
| skill | frontend-design | built-in |
| skill (npx) | marketingskills (pricing, monetization, referral, revenue-operations) | coreyhaines31 |

Missing or project-scoped → print the fix and STOP:
```bash
claude plugin install <name>@<marketplace>
npx skills add coreyhaines31/marketingskills --skill pricing monetization referral revenue-operations
```
If the arsenal was never installed, the fix is to run
`scripts/zuka_arsenal_install.sh` first — tell me, and stop.

### 1c · Subagents
```bash
ls .claude/agents/   # expect 9: reality-checker, researcher, backend, designer,
                     # tester, security, reviewer, legal, growth
```

### 1d · Session directory
```bash
ls docs/sessions/_INDEX.md && ls docs/sessions/_TEMPLATE.md && echo "sessions OK"
```

Report the table. On all-pass (or my waiver), continue.

---

## 2 · THE ONE TASK

**Task title:** Initialise the real ZUKA project git repository and confirm the
Supabase project skeleton is reachable.

**Why it matters / what it unblocks:** Every future session assumes a real repo
with forward-only migrations and a reachable Supabase project. This establishes
that foundation — and cleanly separates this code repo from the `zukabible`
planning repo.

**Exact scope (testable deliverables):**
- `git init` this `~/zuka` workspace (if not already a repo); first commit of the
  existing docs/architecture/tooling tree with a clear message.
- Add a project `.gitignore` (secrets, `.env`, `.claude/cache/`, build artifacts)
  — confirm none already-committed secrets exist.
- Create a `supabase/` project scaffold via the Supabase CLI
  (`supabase init`) so migrations have a home. Do NOT create schema yet.
- Add a one-paragraph note to the top-level `README.md` (or create one) stating
  this repo is the project code repo, distinct from `migmatNails/zukabible`.
- Confirm the Supabase CLI is installed and a project can be linked/started
  locally (`supabase start` reachable) — or, if not installed, report the exact
  install step and mark that sub-item BLOCKED rather than faking it.

**Explicitly OUT of scope this session:**
- No database schema / canonical entities (that is S002).
- No enabling of extensions yet.
- No application code, no Flutter scaffold.
- No remote push / GitHub repo creation unless I ask.

**Relevant Bible volume(s) / ADRs:** Vol 20 (Infrastructure & Connectors);
forward-only migration discipline; Supabase-first stack law (CLAUDE.md §3).

> Scope discipline: schema is the very next session. If you're tempted to define
> a table, stop — record it for S002 in the next-session prompt.

---

## 3 · EXECUTION RULES

Research before acting. Honour the Supabase-first stack (no Node/MySQL/Mongo).
Forward-only migrations. No secrets committed. Small, reviewable steps with
reasoning shown. Use `zuka-reviewer` to sanity-check the .gitignore and commit
contents before committing. Own any uncertainty.

---

## 4 · DEFINITION OF DONE

- [ ] `~/zuka` is a git repo; `git rev-parse --show-toplevel` == the workspace root.
- [ ] First commit exists with the docs/tooling tree; commit message is clear.
- [ ] `.gitignore` present and correct; `git status` shows no secrets/.env staged.
- [ ] `supabase/` scaffold exists (`supabase init` done); no schema created.
- [ ] Supabase CLI reachable (`supabase --version`); local start verified OR the
      blocker is precisely reported.
- [ ] `README.md` states this is the code repo, separate from `zukabible`.
- [ ] No out-of-scope files (no schema, no app code) introduced.

Present the filled checklist. Do not claim done with unchecked boxes; if the
Supabase CLI isn't installed, mark the session BLOCKED with the exact fix.

---

## 5 · CONCLUSION GATE

Show the checklist, give a 4–6 line summary, and **ask me to confirm conclusion
explicitly.** Wait for "confirmed" / "blocked" / "more work" before writing the
next prompt.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

1. Set this file's `status:` to DONE (or BLOCKED); ensure it's saved at
   `docs/sessions/archive/S001-2026-06-25-project-repo-init.md`.
2. Append the S001 row to `docs/sessions/_INDEX.md` with the real outcome.
3. Copy `docs/sessions/_TEMPLATE.md` → fill it for **S002**, whose task is:
   *"Enable Supabase extensions (pgmq, pg_graphql, postgis, pg_cron, pg_trgm) via
   a forward-only migration, and stand up the append-only Event Store table per
   ADR-015"* — set `session_id: S002`, `parent_session: S001`, today's date,
   a tight scope, and a testable Definition of Done.
   Save as `docs/sessions/archive/S002-<date>-supabase-extensions-eventstore.md`.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (print last, then stop)

```
SESSION S001 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S002 — "supabase-extensions-eventstore" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S002 must know>
```

Then stop. Do not begin S002 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*