---
session_id:    "S003"
date:          "2026-06-30"
slug:          "canonical-schema-v1"
parent_session: "S002"
status:        "PLANNED"
task_domain:   "infra"
touches_money: false
touches_trust_or_identity: true
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S003 · 2026-06-30 · "canonical-schema-v1"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S002**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/bible-v4/04_Canonical_Data_Model.md` — Vol 04 is the
   primary authority for this task. Read the full canonical entity definitions
   for Person, Gathering, Venue, and Ticket.
5. `docs/architecture/bible-v4/08_Identity_OS.md` — Vol 08 governs Person
   identity lifecycle; read the schema section before writing the Person table.
6. `docs/architecture/bible-v4/13_Gatherings_Events_Hybrid_Presence.md` —
   Vol 13 for Gathering schema detail.
7. `docs/architecture/bible-v4/14_Ticketing_Entry_Commerce.md` — Vol 14 for
   Ticket schema detail.
8. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — confirm
   Supabase-native approach before any implementation.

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
supabase --version
```

### 1b · Local Supabase stack
```bash
supabase status 2>/dev/null || echo "not started"
# If not started:
# supabase start --ignore-health-check
```
The prior migrations (S002) must already be applied. Verify:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT table_name FROM information_schema.tables WHERE table_name = 'domain_events';"
```
> **Watch-out from S002:** `supabase start` requires `--ignore-health-check` on
> this machine (WSL2 Docker Desktop timing quirk — confirmed non-fatal). Use it.
> Also set `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go` if the CLI
> shim can't find the Go binary.

### 1c · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S002-2026-06-25-supabase-extensions-eventstore.md \
  && echo "sessions OK"
```

Report the table. On all-pass (or my explicit waiver), continue.

---

## 2 · THE ONE TASK

**Task title:** Canonical schema v1 — Person, Gathering, Venue, and Ticket
entities as forward-only Supabase migrations.

**Why it matters / what it unblocks:** These four entities are the MVP data
foundation. Nothing else in the stack — Go Live, ticketing, discovery, payments
— can be built until these tables exist with correct columns, constraints, and
relationships. S002 created the infrastructure layer (extensions + Event Store);
S003 builds the domain entities on top of it. S004 (Go Live slice) depends on
this being done and correct.

**Exact scope (testable deliverables):**

1. **Migration: Person** — `supabase/migrations/<ts>_person.sql`
   - `id` (UUID PK, `gen_random_uuid()`), must be the ZUKA identity anchor.
   - `auth_user_id` (UUID, nullable, UNIQUE) — FK to `auth.users(id)` deferred;
     nullable because anonymous discovery (zero-login) is a core MVP proof.
   - Derive the remaining columns (display_name, phone_e164, locale, city,
     country_code, avatar_url, created_at, updated_at) from **Vol 04 + Vol 08**.
     Do not invent columns; cite the volume and section.
   - **DPPA 2019:** add `consent_marketing` (BOOLEAN NOT NULL DEFAULT false) and
     `consent_data_processing` (BOOLEAN NOT NULL DEFAULT false) from day one —
     these are legally required before any data is processed (Vol 23, DPPA §12).
   - **No trust fields on this table.** Trust lives in a separate table (S005+).
   - `updated_at` must auto-update via trigger.
   - After this migration, **also add the `recorded_by` FK** to `domain_events`:
     ```sql
     ALTER TABLE public.domain_events
       ADD CONSTRAINT domain_events_recorded_by_fkey
       FOREIGN KEY (recorded_by) REFERENCES public.person(id);
     ```
     (This FK was deferred from S002; `domain_events.recorded_by` is already
     nullable, so this is additive and safe.)

2. **Migration: Venue** — `supabase/migrations/<ts>_venue.sql`
   - Derive columns from **Vol 04 + Vol 13**. Core fields: `id`, `name`, `slug`
     (TEXT UNIQUE NOT NULL), `address_text`, `geo` (GEOGRAPHY(Point,4326) using
     PostGIS — already enabled in S002), `city`, `country_code` (CHAR(2)),
     `capacity` (INT), `is_active` (BOOLEAN NOT NULL DEFAULT true),
     `created_at`, `updated_at`.
   - `updated_at` auto-update trigger.

3. **Migration: Gathering** — `supabase/migrations/<ts>_gathering.sql`
   - Use `Gathering` throughout (not "Event" — ADR-011 / SOUL.md locked term).
   - Derive columns from **Vol 04 + Vol 13**. Core fields: `id`, `venue_id`
     (FK → `venue`, nullable — online-only Gatherings have no venue),
     `organiser_id` (FK → `person`, NOT NULL),
     `title`, `description`, `starts_at` (TIMESTAMPTZ NOT NULL), `ends_at`
     (TIMESTAMPTZ), `status` (TEXT NOT NULL, constrained to a CHECK of valid
     states — derive from Vol 13 lifecycle; e.g. DRAFT/PUBLISHED/LIVE/ENDED/
     CANCELLED), `is_discoverable` (BOOLEAN NOT NULL DEFAULT false),
     `max_capacity` (INT), `created_at`, `updated_at`.
   - `updated_at` auto-update trigger.

4. **Migration: Ticket** — `supabase/migrations/<ts>_ticket.sql`
   - Derive columns from **Vol 04 + Vol 14**. Core fields: `id`, `gathering_id`
     (FK → `gathering` NOT NULL), `owner_id` (FK → `person`, nullable — a ticket
     can be issued before an owner claims it, e.g. gift flow), `ticket_type`
     (TEXT NOT NULL), `status` (TEXT NOT NULL, CHECK of valid states — derive
     from Vol 14 state machine; e.g. ISSUED/RESERVED/REDEEMED/CANCELLED/EXPIRED),
     `price_ugx` (BIGINT NOT NULL DEFAULT 0 — integer minor UGX units, per
     SOUL.md money posture), `qr_token` (UUID NOT NULL DEFAULT gen_random_uuid(),
     UNIQUE — rotated on scan per Smart Bucket QR), `issued_at` (TIMESTAMPTZ
     NOT NULL DEFAULT now()), `redeemed_at` (TIMESTAMPTZ), `expires_at`
     (TIMESTAMPTZ), `created_at`, `updated_at`.
   - `updated_at` auto-update trigger.

5. **All four migrations apply cleanly via `supabase db reset`** with zero errors.

6. **`supabase db diff` shows no pending changes** after apply.

7. **`zuka-reviewer` audits** all migrations before they are committed — flag any
   ADR deviations, locked-term violations, or DPPA gaps.

**Explicitly OUT of scope this session:**
- No RLS policies — that is S004+ (requires the identity layer to be live).
- No Trust OS tables — those require DRL-1+ data (S005+).
- No application code, no Flutter scaffold.
- No Supabase Edge Functions, no pgmq queues.
- Do not add communities, relationships, or opportunity tables.
- Do not re-implement or modify `domain_events` beyond the one FK addition above.

**Relevant Bible volume(s) / ADRs:**
- Vol 04 — Canonical Data Model & Graph Constitution (PRIMARY)
- Vol 08 — Identity OS & Identity Lifecycle (Person schema)
- Vol 13 — Gatherings, Events & Hybrid Presence (Gathering schema)
- Vol 14 — Ticketing, Entry & Commerce (Ticket schema, state machine)
- ADR-011 — Gathering not Event
- ADR-015 — append-only Event Store (already live; respect it)
- ADR-016 — modular monolith; Supabase-first
- SOUL.md — locked terminology, money posture, DPPA standing flag

> Scope discipline: if the Bible volumes reveal columns or constraints not listed
> above, ADD them — the volumes are authoritative, not this prompt. If you
> discover something that belongs in a separate entity or migration (e.g. a
> ticket_type catalogue table), record it as discovered work for S004 and do not
> silently absorb it.

---

## 3 · EXECUTION RULES

- **Read the Bible volumes before writing any SQL.** Vol 04 is the schema
  authority; if there is a conflict between this prompt and Vol 04, Vol 04 wins
  — note the discrepancy.
- **Forward-only migrations only.** No `DROP`, no rollback. Timestamp filenames
  `YYYYMMDDHHmmss_<slug>.sql`. Migrations must be ordered so FKs resolve
  (person → venue → gathering → ticket, with domain_events FK last).
- **Honour locked terminology.** `Gathering` not "Event"; `Person` not "User".
  Column names in code may differ from UI labels, but the table name and ADR-011
  semantics must be respected.
- **Honour the money posture.** `price_ugx` is `BIGINT` integer minor units. No
  DECIMAL, no FLOAT for money (SOUL.md / NPS Act 2020 posture).
- **DPPA 2019 standing flag.** The `person` table must include the two consent
  columns. Surface any other DPPA implications to the founder.
- **Use `zuka-reviewer`** before apply. Use `zuka-tester`** to verify FK
  integrity and at least the Ticket state-machine CHECK constraint.
- **Use `zuka-researcher`** if a Vol 04/08/13/14 definition is ambiguous or the
  file is missing — do not invent schema from memory.
- **Own uncertainty.** If a volume is missing or a column definition is unclear,
  say so and mark the sub-item BLOCKED.

---

## 4 · DEFINITION OF DONE

- [ ] `supabase/migrations/<ts>_person.sql` — Person table with all Bible-grounded
      columns, DPPA consent fields, `updated_at` trigger, and `domain_events`
      recorded_by FK.
- [ ] `supabase/migrations/<ts>_venue.sql` — Venue table with PostGIS `geo` column
      and `updated_at` trigger.
- [ ] `supabase/migrations/<ts>_gathering.sql` — Gathering table (not "events"),
      status CHECK, FKs to Person and Venue, `updated_at` trigger.
- [ ] `supabase/migrations/<ts>_ticket.sql` — Ticket table with status CHECK,
      `price_ugx` as BIGINT, `qr_token` UNIQUE, FKs to Gathering and Person.
- [ ] `supabase db reset` applies all S002 + S003 migrations cleanly (zero errors).
- [ ] `supabase db diff` shows no pending drift.
- [ ] `zuka-reviewer` audit: no ADR deviations, no locked-term violations,
      no DPPA gaps — PASS on all counts.
- [ ] `zuka-tester` verifies: FK integrity holds; Ticket status CHECK rejects
      invalid states; Person consent columns default correctly.
- [ ] No out-of-scope tables introduced.
- [ ] All migrations committed with clear, forward-only messages.
- [ ] No locked-stack drift; no secrets committed.

Present the checklist filled in. Do not claim done with unchecked boxes.

---

## 5 · CONCLUSION GATE

Show the checklist, give a 4–6 line summary, and **ask me to confirm conclusion
explicitly.** Wait for "confirmed" / "blocked" / "more work" before writing
the next-session prompt.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

1. Set this file's `status:` to DONE (or BLOCKED); save at
   `docs/sessions/archive/S003-2026-06-30-canonical-schema-v1.md`.
2. Append the S003 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S004**, whose task is:
   *"Go Live vertical slice — organiser creates a Gathering, it becomes
   discoverable, and a guest purchases a ticket (3-tap checkout) via Flutterwave
   MoMo, proving the three MVP proofs end-to-end in the local stack."*
   Set `session_id: S004`, `parent_session: S003`, today's date, tight scope,
   testable DoD. Save as `docs/sessions/archive/S004-<date>-go-live-slice.md`.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (print last, then stop)

```
SESSION S003 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S004 — "go-live-slice" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S004 must know>
```

Then stop. Do not begin S004 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
