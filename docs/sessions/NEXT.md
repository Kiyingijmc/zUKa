---
session_id:    "S002"
date:          "2026-06-25"
slug:          "supabase-extensions-eventstore"
parent_session: "S001"
status:        "PLANNED"
task_domain:   "infra"
touches_money: false
touches_trust_or_identity: false
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S002 · 2026-06-25 · "supabase-extensions-eventstore"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S001**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/bible-v4/20_Infrastructure_Connectors.md` — Vol 20 covers
   the Supabase-first infrastructure; read the extensions section.
5. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — the capability
   map (this is an infra task, section 1 "Capability Map" is directly relevant).

Confirm in one line that you've loaded these and state ZUKA's identity. Then
proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — report pass/fail table; STOP on any fail)

### 1a · Location and repo state
```bash
pwd
git rev-parse --show-toplevel    # must be ~/zuka
git remote -v                    # must NOT be migmatNails/zukabible
ls SOUL.md CLAUDE.md supabase/config.toml >/dev/null 2>&1 && echo "structure OK"
supabase --version               # must be present
```

### 1b · Arsenal (spot-check globals)
```bash
claude plugin list | grep -E "knowledge-work|finance|marketing|legal"
ls .claude/agents/               # expect zuka-reviewer, zuka-researcher, zuka-legal, zuka-designer
```

### 1c · Docker + Supabase local
```bash
docker ps 2>/dev/null | head -5   # Docker must be running
supabase status 2>/dev/null || echo "not started — run supabase start first"
```

> **Watch-out from S001:** `supabase start` pulls ~1 GB of images on first
> run. If Docker is running but containers aren't up yet, run
> `supabase start` and wait for it to complete before proceeding.
> All migration work in this session requires a running local stack.

### 1d · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/_TEMPLATE.md && echo "sessions OK"
```

Report the table. On all-pass (or my explicit waiver), continue.

---

## 2 · THE ONE TASK

**Task title:** Enable the five core Supabase extensions via a forward-only
migration and stand up the append-only Event Store table.

**Why it matters / what it unblocks:** Every ZUKA backend capability depends on
these extensions. `pgmq` gates async job processing; `pg_graphql` gates the API
layer; `postgis` gates geo-discovery; `pg_cron` gates scheduled jobs;
`pg_trgm` gates fuzzy-search. The append-only Event Store (ADR-015) is the
foundation every domain writes to — it must exist before any canonical entity
schemas are created. This session makes S003 (canonical entity schemas) possible.

**Exact scope (testable deliverables):**

1. A single forward-only migration file `supabase/migrations/<timestamp>_enable_extensions.sql`
   that enables all five extensions:
   - `pgmq` — async queue (Supabase Queues)
   - `pg_graphql` — native GraphQL API layer
   - `postgis` — geo/spatial queries
   - `pg_cron` — scheduled Postgres jobs
   - `pg_trgm` — trigram fuzzy-search + GIN index support

2. A second migration `supabase/migrations/<timestamp>_event_store.sql` that
   creates the append-only `domain_events` table per ADR-015:
   - Columns: `id` (UUID PK, gen_random_uuid()), `aggregate_type` (TEXT NOT NULL),
     `aggregate_id` (UUID NOT NULL), `event_type` (TEXT NOT NULL),
     `event_version` (INT NOT NULL DEFAULT 1), `payload` (JSONB NOT NULL DEFAULT '{}'),
     `metadata` (JSONB NOT NULL DEFAULT '{}'), `occurred_at` (TIMESTAMPTZ NOT NULL
     DEFAULT now()), `recorded_at` (TIMESTAMPTZ NOT NULL DEFAULT now()),
     `recorded_by` (UUID) — foreign-keyed to auth.users later.
   - Append-only enforcement: a trigger or rule that raises an exception on
     UPDATE or DELETE — immutability is constitutional (ADR-015).
   - Indexes: on `(aggregate_type, aggregate_id)`, on `occurred_at`.
   - No RLS yet — that comes with the identity layer (S003+). Note this explicitly
     in a comment in the migration.

3. Both migrations apply cleanly via `supabase db reset` on the local stack.

4. `supabase db diff` (after apply) shows no pending changes.

**Explicitly OUT of scope this session:**
- No canonical entity schemas (Person, Gathering, Venue, Ticket) — that is S003.
- No RLS policies on `domain_events` — that requires the identity layer.
- No application code, no Flutter scaffold.
- No Supabase project linking to a remote (cloud) project.
- Do not enable extensions not listed above — each new dependency needs an ADR.

**Relevant Bible volume(s) / ADRs:**
- Vol 20 — Infrastructure & Connectors (extensions capability map)
- ADR-015 — append-only Event Store; corrections append, never UPDATE/DELETE
- ADR-016 — modular monolith; extract only on trigger
- Infrastructure Technology Guide §1 (Capability Map), §4 (Async/Background),
  §5 (Immutable Event Log), §9 (API Layer)

> Scope discipline: canonical entity schemas (Person, Gathering, etc.) are
> S003. If you find yourself writing a `persons` or `gatherings` table, stop —
> record it as discovered work for S003.

---

## 3 · EXECUTION RULES

- **Research before writing SQL.** Confirm the exact Supabase extension names
  (`pgmq` vs `supabase_queue`, etc.) against Supabase docs before `CREATE
  EXTENSION`. Use `zuka-researcher` if uncertain.
- **Forward-only migrations only.** No `DROP`, no rollback — corrections append.
  Migration filenames must be timestamped (`YYYYMMDDHHmmss_<slug>.sql`).
- **Honour the locked stack.** These five extensions are the only new
  dependencies; everything else is already Supabase-native.
- **Honour ADR-015 (append-only).** The immutability trigger on `domain_events`
  is constitutional — do not omit it, do not make it conditional.
- **Use `zuka-reviewer`** to audit the migrations before applying.
- **Use `zuka-tester`** to verify the append-only invariant actually holds
  (i.e. attempt an UPDATE/DELETE and confirm it raises an exception).
- **Own uncertainty.** If `supabase start` won't come up, or an extension
  isn't available in your local Supabase version, say so plainly and mark the
  sub-item BLOCKED rather than faking it.

---

## 4 · DEFINITION OF DONE

- [ ] `supabase/migrations/<ts>_enable_extensions.sql` exists and enables all
      five extensions with no errors.
- [ ] `supabase/migrations/<ts>_event_store.sql` exists; `domain_events` table
      created with all required columns, append-only trigger, and two indexes.
- [ ] `supabase db reset` applies both migrations cleanly (zero errors).
- [ ] `supabase db diff` shows no pending drift after apply.
- [ ] Append-only invariant verified: `zuka-tester` confirms an attempted UPDATE
      or DELETE on `domain_events` raises an exception.
- [ ] No out-of-scope tables or schemas introduced.
- [ ] Both migrations committed with a clear, forward-only message.
- [ ] No locked-stack drift; no secrets committed.

Present the checklist filled in. Do not claim done with unchecked boxes.

---

## 5 · CONCLUSION GATE

Show the checklist, give a 4–6 line summary, and **ask me to confirm conclusion
explicitly.** Wait for "confirmed" / "blocked" / "more work" before writing
the next-session prompt.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

1. Set this file's `status:` to DONE (or BLOCKED); ensure it's saved at
   `docs/sessions/archive/S002-2026-06-25-supabase-extensions-eventstore.md`.
2. Append the S002 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill it for **S003**, whose task is:
   *"Canonical schema v1 — Person, Gathering, Venue, and Ticket entities as
   forward-only Supabase migrations, grounded in Vol 04 (Canonical Data Model)
   and Vol 08 (Identity OS)"* — set `session_id: S003`, `parent_session: S002`,
   today's date, a tight scope, and a testable Definition of Done.
   Save as `docs/sessions/archive/S003-<date>-canonical-schema-v1.md`.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (print last, then stop)

```
SESSION S002 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S003 — "canonical-schema-v1" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S003 must know>
```

Then stop. Do not begin S003 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
