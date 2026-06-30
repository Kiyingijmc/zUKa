---
session_id:    "S004"
date:          "2026-06-30"
slug:          "go-live-slice"
parent_session: "S003"
status:        "PLANNED"
task_domain:   "ticketing"
touches_money: true
touches_trust_or_identity: true
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S004 · 2026-06-30 · "go-live-slice"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S003**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/bible-v4/13_Gatherings_Hybrid_Presence.md` — Vol 13 for
   the Go Live flow, Gathering lifecycle states, and Go Live constitutional proof.
5. `docs/architecture/bible-v4/14_Ticketing_Commerce.md` — Vol 14 for the
   Ticket state machine, 3-tap checkout, and Flutterwave MoMo flow.
6. `docs/architecture/bible-v4/04_Canonical_Data_Model.md` — Vol 04 for the
   canonical entity definitions and domain event registry.
7. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — confirm
   Supabase-native approach (RPC functions, Edge Functions, PostgREST) before any
   implementation.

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
SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go supabase status 2>/dev/null || echo "not started"
# If not started:
# SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go supabase start --ignore-health-check
```
> **WSL2 watch-out (from S002/S003):** `supabase start` requires `--ignore-health-check`
> and `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go`. This is a confirmed
> non-fatal WSL2 Docker Desktop timing quirk.
>
> **`supabase db reset` and `supabase db diff` also fail** on this machine due to
> the same health-check issue. Apply migrations via psql directly:
> ```bash
> psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -f supabase/migrations/<file>.sql
> ```

The S003 migrations must already be applied. Verify:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT table_name FROM information_schema.tables WHERE table_schema='public' ORDER BY table_name;"
# Expected: domain_events, gathering, person, ticket, venue
```

### 1c · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S003-2026-06-30-canonical-schema-v1.md \
  && echo "sessions OK"
```

Report the table. On all-pass (or my explicit waiver), continue.

---

## 2 · THE ONE TASK

**Task title:** Go Live vertical slice — the three MVP proofs end-to-end in the local stack.

**Why it matters / what it unblocks:** S003 created the domain entities. S004
proves that ZUKA actually works as a product by walking the full Go Live path:
organiser creates a Gathering → it becomes discoverable → a guest finds it with
zero login → the guest purchases a ticket via Flutterwave MoMo (simulated in
local dev) → the Gathering status flips to LIVE. This is the S004 gate: if all
three MVP proofs pass end-to-end, the core product works. S005 (trust seeding,
RLS) and S006 (scanner/check-in) depend on S004 being proven.

**Three MVP proofs (all must pass):**
1. **60-second Go Live** — organiser row exists → `UPDATE gathering SET status='LIVE'`
   → Gathering visible in the discoverable feed within 60 seconds (in local dev,
   "within 60s" means the query returns immediately after the update).
2. **Zero-login discovery** — a query against `gathering` with `is_discoverable=true`
   returns results with no `auth_user_id` context required (simulates the anon role
   once RLS is wired in S005).
3. **3-tap ticket** — a `ticket` row can be inserted for a gathering in PUBLISHED or
   LIVE status with `provenance_origin='purchase'` and `status='ISSUED'` (simulating
   a successful Flutterwave MoMo callback); the ticket has a `qr_token` and
   `ticket_ref`.

**Exact scope (testable deliverables):**

1. **RPC function: `create_gathering`** —
   `supabase/migrations/<ts>_fn_create_gathering.sql`
   - Input: `organiser_id UUID, venue_id UUID, title TEXT, starts_at TIMESTAMPTZ,
     gathering_type TEXT, gathering_medium TEXT`
   - Creates a `gathering` row with `status='DRAFT'`, `is_discoverable=false`.
   - Emits a `GatheringCreated` DomainEvent to `domain_events`.
   - Returns the new `gathering.id`.
   - Derive signature and event payload from Vol 04 Ch7 + Vol 13 Ch12.

2. **RPC function: `publish_gathering`** —
   `supabase/migrations/<ts>_fn_publish_gathering.sql`
   - Input: `gathering_id UUID, organiser_id UUID`
   - Sets `status='PUBLISHED'`, `is_discoverable=true`.
   - Emits `GatheringPublished` DomainEvent.
   - Validates: calling organiser_id matches gathering.organiser_id (ownership check).
   - Returns `gathering.id`.

3. **RPC function: `go_live`** —
   `supabase/migrations/<ts>_fn_go_live.sql`
   - Input: `gathering_id UUID, organiser_id UUID`
   - Sets `status='LIVE'`.
   - Emits `GatheringWentLive` DomainEvent.
   - Validates: `status` must be `PUBLISHED` or `ACTIVE` before flip (not DRAFT).
   - Returns `gathering.id`.
   - **MVP Proof 1:** this transition + the discoverable query below constitutes
     the 60-second Go Live proof.

4. **RPC function: `discovery_feed`** —
   `supabase/migrations/<ts>_fn_discovery_feed.sql`
   - Input: `limit_n INT DEFAULT 20, offset_n INT DEFAULT 0`
   - Returns discoverable gatherings (is_discoverable=true, status NOT IN
     ('ENDED','CLOSED','CANCELLED')), ordered by starts_at ASC.
   - **No auth context required** — this is the zero-login path (MVP Proof 2).
   - Columns returned: `id, title, gathering_type, gathering_medium, starts_at,
     ends_at, status, venue_id, max_capacity`.

5. **RPC function: `issue_ticket`** —
   `supabase/migrations/<ts>_fn_issue_ticket.sql`
   - Input: `gathering_id UUID, owner_id UUID, ticket_type TEXT, price_ugx BIGINT,
     provenance_origin TEXT`
   - Validates: gathering must exist and `status IN ('PUBLISHED','ACTIVE','LIVE')`.
   - Inserts a ticket with `status='ISSUED'`, auto-generates `qr_token` and
     `ticket_ref`.
   - Emits `TicketPurchased` DomainEvent.
   - Returns `ticket_id, ticket_ref, qr_token`.
   - **MVP Proof 3:** ticket insertable in ≤3 inputs (gathering_id, owner_id,
     ticket_type) from the caller's perspective.

6. **RLS: `anon` role can call `discovery_feed`** —
   `supabase/migrations/<ts>_rls_discovery.sql`
   - Enable RLS on `gathering`.
   - `anon` role can SELECT rows WHERE `is_discoverable=true`.
   - `authenticated` role can SELECT any gathering (for organiser dashboard).
   - No other INSERT/UPDATE/DELETE from client roles — write paths go through
     RPC functions only (PostgREST/Edge Function calls the SECURITY DEFINER RPC).
   - **Do NOT add RLS to person, ticket, venue yet** — that requires the full
     identity layer (S005). Scope is discovery RLS only.

7. **Verification:** `zuka-tester` runs a test script that:
   - Creates a person (organiser) row directly.
   - Calls `create_gathering` → verify DRAFT row + DomainEvent.
   - Calls `publish_gathering` → verify PUBLISHED + is_discoverable + DomainEvent.
   - Calls `go_live` → verify LIVE + DomainEvent. **(MVP Proof 1 confirmed)**
   - Calls `discovery_feed()` → verify result includes the LIVE gathering. **(MVP Proof 2)**
   - Calls `issue_ticket` → verify ISSUED ticket + DomainEvent. **(MVP Proof 3)**
   - Verifies RLS: `anon` role can query discoverable gatherings; cannot INSERT.

**Explicitly OUT of scope this session:**
- No Flutter code, no mobile app.
- No real Flutterwave integration — `issue_ticket` simulates a successful payment;
  actual MoMo webhook handling is S006.
- No scanner / check-in flow (S006).
- No RLS on person, ticket, or venue tables (S005).
- No trust seeding, no persona table (S005).
- No crowd meter, no heat map, no push notifications.
- No Edge Functions — RPC functions only (PostgREST-callable SQL functions).
- Do not modify or extend existing S003 tables beyond adding the FK relationships
  or index that an RPC function needs.

**Relevant Bible volumes / ADRs:**
- Vol 13 Ch5/6/12 — Gathering lifecycle, Go Live, domain events
- Vol 14 Ch3/10/11/15 — Ticket state machine, commerce rules, checkout, events
- Vol 04 Ch7 — Event Sourcing Doctrine (canonical event envelope)
- ADR-015 — append-only Event Store (domain_events)
- ADR-016 — Supabase-first; PostgREST RPC pattern
- SOUL.md — three MVP proofs, money posture (BIGINT UGX), DPPA standing flag

> Scope discipline: if discovery feed needs a PostGIS proximity filter, note it
> as discovered work for S005. Don't build the heat map — build the proof.

---

## 3 · EXECUTION RULES

- **Read the Bible volumes before writing any SQL.** Vol 13 and Vol 14 are the
  authority for state transitions and domain events.
- **Forward-only migrations only.** Timestamp filenames `YYYYMMDDHHmmss_<slug>.sql`.
- **SECURITY DEFINER on all RPC functions** — they mutate data; `anon` and
  `authenticated` call them but must not directly UPDATE/DELETE tables.
- **Honour the money posture.** `price_ugx` is `BIGINT` integer minor units.
- **Emit DomainEvents for every state change.** Every RPC that mutates a
  Gathering or Ticket must write to `domain_events`.
- **Own uncertainty.** If a Vol 13/14 definition is ambiguous, say so and mark
  the sub-item BLOCKED.
- **Use `zuka-security` before committing** anything that touches payment flows or
  identity data — even simulated ones.
- **Use `zuka-reviewer`** to audit all migrations for ADR compliance.
- **Use `zuka-tester`** to write and run the verification script.

---

## 4 · DEFINITION OF DONE

- [ ] `supabase/migrations/<ts>_fn_create_gathering.sql` — RPC creates DRAFT gathering + DomainEvent.
- [ ] `supabase/migrations/<ts>_fn_publish_gathering.sql` — RPC sets PUBLISHED + is_discoverable=true + DomainEvent; rejects wrong organiser.
- [ ] `supabase/migrations/<ts>_fn_go_live.sql` — RPC sets LIVE + DomainEvent; rejects DRAFT input.
- [ ] `supabase/migrations/<ts>_fn_discovery_feed.sql` — RPC returns discoverable gatherings with no auth required.
- [ ] `supabase/migrations/<ts>_fn_issue_ticket.sql` — RPC issues ISSUED ticket with qr_token + DomainEvent; rejects non-discoverable gathering.
- [ ] `supabase/migrations/<ts>_rls_discovery.sql` — RLS on gathering table: anon=SELECT discoverable only; authenticated=SELECT all; writes via RPC only.
- [ ] All migrations apply cleanly in order via psql on a fresh post-reset DB.
- [ ] `zuka-tester` verification: all three MVP proofs confirmed with passing assertions.
- [ ] `zuka-security` review: no data leakage, no privilege escalation, no secret in SQL.
- [ ] `zuka-reviewer` audit: PASS on all ADR checks.
- [ ] No out-of-scope tables, RLS rules, or triggers introduced.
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
   `docs/sessions/archive/S004-2026-06-30-go-live-slice.md`.
2. Append the S004 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S005**, whose task is:
   *"RLS + identity layer — add Row Level Security policies to person, ticket,
   and venue tables; wire the authenticated/anon/service_role permissions;
   enforce the trust-state non-exposure invariant (raw trust dimensions readable
   by no client role); seed the trust_profile table schema."*
   Set `session_id: S005`, `parent_session: S004`, today's date, tight scope,
   testable DoD. Save as `docs/sessions/archive/S005-<date>-rls-identity-layer.md`.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (print last, then stop)

```
SESSION S004 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S005 — "rls-identity-layer" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S005 must know>
```

Then stop. Do not begin S005 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
