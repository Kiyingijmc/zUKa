---
session_id:    "S005"
date:          "2026-06-30"
slug:          "rls-identity-layer"
parent_session: "S004"
status:        "PLANNED"
task_domain:   "identity"
touches_money: false
touches_trust_or_identity: true
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S005 · 2026-06-30 · "rls-identity-layer"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S004**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/bible-v4/04_Canonical_Data_Model.md` — Vol 04 for entity
   schemas; in particular the TrustProfile entity definition (Ch5).
5. `docs/architecture/bible-v4/11_Trust_Operating_System.md` — Vol 11 for the
   Trust OS, six trust dimensions, trust-state non-exposure invariant, and
   trust_profile schema authority.
6. `docs/architecture/bible-v4/08_Identity_Personas_Verification.md` — Vol 08
   for the Person identity lifecycle, identity levels 0–7, and verification levels.
7. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — confirm
   Supabase-native RLS approach before writing anything.

Read `docs/sessions/archive/S004-2026-06-30-go-live-slice.md` for the watch-outs
section — three critical constraints that S005 must know about.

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
```
> **WSL2 watch-out (from S002–S004):** `supabase start` requires
> `--ignore-health-check` and `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go`.
> Apply migrations via psql directly; `supabase db reset`/`db diff` do not work
> on this machine.

Verify S004 migrations are applied — all 7 files including the security addendum:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT routine_name FROM information_schema.routines WHERE routine_schema='public' ORDER BY routine_name;"
# Expected: create_gathering, discovery_feed, go_live, issue_ticket, publish_gathering
# plus domain_events_append_only, set_updated_at

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT relname, relrowsecurity FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind='r' ORDER BY relname;"
# Expected: domain_events=t, gathering=t; person/ticket/venue=f (RLS policies S005's job)
# After S004 addendum: anon+authenticated have NO grants on person/ticket/venue/domain_events
```

### 1c · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S004-2026-06-30-go-live-slice.md \
  && echo "sessions OK"
```

Report the table. On all-pass (or my explicit waiver), continue.

---

## 2 · THE ONE TASK

**Task title:** RLS + identity layer — row-level security on person, ticket, and venue;
auth.uid() binding in mutating RPCs; trust_profile table seed.

**Why it matters / what it unblocks:**
S004 left three tables (`person`, `ticket`, `venue`) with `REVOKE ALL` from client
roles — correct for safety, but currently unusable via PostgREST. S005 restores
narrow, scoped access through RLS policies so the product can function: a logged-in
Person reads their own profile, their own tickets, and any active venue. It also fixes
the HIGH security finding from S004: mutating RPCs currently trust caller-supplied
organiser_id/owner_id instead of binding to `auth.uid()`. Until that is fixed, any
authenticated session can impersonate any organiser. Finally, it seeds the
`trust_profile` table schema so the Trust OS has a place to land in S006+.

**Exact scope (testable deliverables):**

1. **RLS on `person` table** — `supabase/migrations/<ts>_rls_person.sql`
   - Enable RLS.
   - `authenticated` can SELECT their own row (`auth_user_id = auth.uid()`).
   - `authenticated` can UPDATE their own row (display_name, locale, avatar_url,
     consent fields only — no direct identity_level/verification_level change).
   - `anon` has no access (reads via future RPC).
   - No INSERT/DELETE from client roles (person creation goes through a
     `register_person` RPC in a future session; for now, default-deny).
   - `service_role` retains full access (Supabase Auth callbacks).

2. **RLS on `ticket` table** — `supabase/migrations/<ts>_rls_ticket.sql`
   - Enable RLS.
   - `authenticated` can SELECT tickets WHERE `owner_id` maps to their Person
     (`owner_id IN (SELECT id FROM person WHERE auth_user_id = auth.uid())`).
   - No INSERT/UPDATE/DELETE from client roles (all ticket mutations through
     `issue_ticket` and future RPCs).
   - `anon` has no access.

3. **RLS on `venue` table** — `supabase/migrations/<ts>_rls_venue.sql`
   - Enable RLS.
   - `authenticated` and `anon` can SELECT venues WHERE `is_active = true`
     (venues are public listings; no PII).
   - No INSERT/UPDATE/DELETE from client roles (venue registration is an admin
     flow for now).

4. **auth.uid() binding in mutating RPCs** — `supabase/migrations/<ts>_fn_rpc_auth_bind.sql`
   - Rewrite `publish_gathering`, `go_live`, and `issue_ticket` to derive the
     actor's Person from `auth.uid()` rather than trusting a caller-supplied parameter:
     - `publish_gathering(p_gathering_id UUID)` — removes `p_organiser_id`; derives
       organiser from `SELECT id FROM person WHERE auth_user_id = auth.uid()`;
       ownership guard remains (`v_person_id = gathering.organiser_id`).
     - `go_live(p_gathering_id UUID)` — same pattern.
     - `issue_ticket(p_gathering_id UUID, p_ticket_type TEXT, p_price_ugx BIGINT,
       p_provenance_origin TEXT)` — removes `p_owner_id`; derives owner from
       `auth.uid()`. `original_purchaser_id` = same derived person.
   - `create_gathering` already takes `p_organiser_id` as a required input (the
     caller must name which of their personas is organising). For S005, keep
     `p_organiser_id` but add a guard: the person whose `auth_user_id = auth.uid()`
     must be the same as `p_organiser_id`. This closes the impersonation hole without
     requiring the Persona layer yet.
   - Update all GRANTs to reflect changed signatures.
   - **Note:** `discovery_feed` is STABLE SECURITY DEFINER with no auth dependency —
     do not change it; it is correctly anonymous.

5. **`trust_profile` table seed** — `supabase/migrations/<ts>_trust_profile.sql`
   - Create `public.trust_profile` table per Vol 11 / Vol 04 Ch5:
     - `id UUID PK`, `subject_id UUID FK→person(id)`, `pyramid_level SMALLINT DEFAULT 1`,
       `reliability NUMERIC(4,3) DEFAULT 0`, `authenticity NUMERIC(4,3) DEFAULT 0`,
       `professionalism NUMERIC(4,3) DEFAULT 0`, `safety NUMERIC(4,3) DEFAULT 0`,
       `consistency NUMERIC(4,3) DEFAULT 0`, `community_standing NUMERIC(4,3) DEFAULT 0`,
       `version INT DEFAULT 1`, `created_at TIMESTAMPTZ DEFAULT now()`,
       `updated_at TIMESTAMPTZ DEFAULT now()`.
   - **Trust-state non-exposure invariant (constitutional):** the six dimension columns
     are readable by NO client role — not anon, not authenticated, not authenticated
     role with RLS. Only `service_role` and SECURITY DEFINER functions may read them.
     The surface for clients is a future computed `trust_state` label (Vol 11).
   - Enable RLS on trust_profile immediately with a default-deny policy — no client
     role reads any row directly.
   - REVOKE ALL on trust_profile from anon, authenticated.
   - Add FK from `person` to `trust_profile` (nullable; populated after first data event).
   - Emit a `TrustProfileSeeded` DomainEvent when a trust_profile row is first created
     (via a `seed_trust_profile(person_id UUID)` SECURITY DEFINER RPC).

6. **RLS on `domain_events` — service_role policy** — add to the same or a separate migration:
   - domain_events already has RLS enabled (S004 addendum). Add an explicit
     `service_role` SELECT policy so the Supabase admin dashboard can inspect events.
     No client INSERT/UPDATE/DELETE — SECURITY DEFINER RPCs still write through as
     postgres.

7. **Verification:** psql/pgTAP test that:
   - `authenticated` (mocked with `SET LOCAL ROLE authenticated; SET LOCAL "request.jwt.claims" TO '{"sub":"<uuid>"}'`) can SELECT their own person row; cannot SELECT another person's row.
   - `authenticated` can SELECT their own ticket; cannot SELECT another person's ticket.
   - `authenticated` can SELECT a LIVE venue; cannot INSERT/UPDATE/DELETE a venue.
   - `anon` cannot SELECT person, ticket, or trust_profile.
   - `authenticated` cannot read trust dimension columns on trust_profile (no SELECT grant, RLS default-deny confirmed).
   - Calling `publish_gathering` without a matching auth.uid() raises `insufficient_privilege`.
   - Calling `issue_ticket` without a matching auth.uid() raises `insufficient_privilege`.
   - `discovery_feed()` still works for anon (MVP Proof 2 not regressed).
   - All three MVP proofs still pass end-to-end (non-regression gate).

**Explicitly OUT of scope this session:**
- No Flutter code, no mobile app.
- No real Supabase Auth JWT flows — mock with `SET LOCAL ROLE` in tests.
- No persona table or persona-to-gathering mapping (S006).
- No scanner / check-in flow (S006).
- No Flutterwave / real payment gate (S007).
- No computed trust_state label or trust scoring logic (requires DRL-1 data flow).
- No trust_profile auto-population from gathering attendance (S006).
- No `register_person` RPC (person creation still done via S003 direct insert for now;
  that RPC belongs to the auth/onboarding session).
- Do not change `create_gathering` signature beyond adding the auth.uid() guard.
- Do not modify venue data or add venue registration flows.

**Relevant Bible volumes / ADRs:**
- Vol 08 Ch6 — Person identity lifecycle, auth_user_id FK, identity levels 0–7
- Vol 11 Ch3/4/5 — Trust OS, six dimensions, trust-state non-exposure invariant
- Vol 04 Ch5 — TrustProfile canonical schema
- ADR-015 — append-only Event Store
- ADR-016 — Supabase-first; PostgREST RPC + RLS pattern
- SOUL.md red line 1 — "Trust is never a number to the world" (constitutional invariant)

> Scope discipline: auth.uid() binding and trust_profile seed are substantial —
> do not let either expand into a full auth onboarding flow. The gate is:
> existing data paths are secured; the trust schema exists and is default-deny.
> Everything else is a future session.

---

## 3 · EXECUTION RULES

- **Read Vol 11 before touching trust_profile.** The non-exposure invariant is
  constitutional; if anything in the migration would expose a dimension to a client
  role, stop and flag it.
- **auth.uid() in SECURITY DEFINER context:** inside a plpgsql SECURITY DEFINER
  function, `auth.uid()` resolves via the `auth` schema. Verify the function can call
  it: `SELECT auth.uid()` inside a DEFINER block. If `auth` schema is not accessible,
  use `current_setting('request.jwt.claims', true)::json->>'sub'` as the fallback.
- **Forward-only migrations only.** Timestamp filenames `YYYYMMDDHHmmss_<slug>.sql`.
- **SECURITY DEFINER on all mutating RPCs.**
- **Own uncertainty.** If a Vol 11 definition is ambiguous, say so and mark BLOCKED.
- **Use `zuka-security`** before committing the auth.uid() binding changes.
- **Use `zuka-reviewer`** to audit all new migrations for ADR compliance.
- **Use `zuka-tester`** to write and run the verification script.

---

## 4 · DEFINITION OF DONE

- [ ] `<ts>_rls_person.sql` — RLS on person: authenticated reads own row; anon denied; no client writes.
- [ ] `<ts>_rls_ticket.sql` — RLS on ticket: authenticated reads own tickets; anon denied; no client writes.
- [ ] `<ts>_rls_venue.sql` — RLS on venue: anon + authenticated can SELECT active venues; no client writes.
- [ ] `<ts>_fn_rpc_auth_bind.sql` — publish_gathering, go_live, issue_ticket rewritten to bind to auth.uid(); create_gathering guards caller-supplied organiser_id against auth.uid().
- [ ] `<ts>_trust_profile.sql` — trust_profile table exists; REVOKE ALL from anon + authenticated; RLS default-deny; seed_trust_profile RPC creates a row + TrustProfileSeeded event; no client can SELECT dimension columns.
- [ ] domain_events service_role SELECT policy added.
- [ ] All migrations apply cleanly in order via psql.
- [ ] Verification script: person/ticket/venue RLS assertions pass; auth.uid() binding rejections confirmed; trust_profile dimension columns inaccessible to clients.
- [ ] Non-regression: all three MVP proofs still pass (discovery_feed + discovery_feed anon + issue_ticket end-to-end).
- [ ] `zuka-security` review: PASS on auth.uid() binding and trust-state non-exposure.
- [ ] `zuka-reviewer` audit: PASS on all ADR checks.
- [ ] No out-of-scope tables or flows introduced.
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
   `docs/sessions/archive/S005-2026-06-30-rls-identity-layer.md`.
2. Append the S005 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S006**, whose task is:
   *"Scanner + check-in flow — the Smart Bucket QR session binding, check-in RPC
   (ISSUED → CHECKED_IN state transition), gate operator auth via 6-digit SMS PIN,
   and the AttendanceSeedRecord that feeds the Memory prompt. No Flutter yet —
   prove the flow via RPC + pgTAP."*
   Set `session_id: S006`, `parent_session: S005`, today's date, tight scope,
   testable DoD. Save as `docs/sessions/archive/S006-<date>-scanner-checkin.md`.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (print last, then stop)

```
SESSION S005 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S006 — "scanner-checkin" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S006 must know>
```

Then stop. Do not begin S006 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
