---
session_id:    "S006"
date:          "2026-06-30"
slug:          "scanner-checkin"
parent_session: "S005"
status:        "PLANNED"
task_domain:   "ticketing"
touches_money: false
touches_trust_or_identity: true
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S006 · 2026-06-30 · "scanner-checkin"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S005**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/bible-v4/14_Ticketing_Commerce.md` — Vol 14 for the
   Ticket lifecycle state machine (ISSUED → CHECKED_IN), Smart Bucket QR
   session binding, and the closed-provenance doctrine.
5. `docs/architecture/bible-v4/08_Identity_OS.md` — Vol 08 for gate operator
   personas and identity levels.
6. `docs/architecture/bible-v4/10_Memory_OS.md` — Vol 10 for the
   AttendanceSeedRecord / Memory prompt that check-in feeds.
7. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — confirm the
   Supabase-native approach (Africa's Talking SMS via Edge Function; RPC for
   state transitions) before writing anything.

Read `docs/sessions/archive/S005-2026-06-30-rls-identity-layer.md` for the
watch-outs section — three critical constraints S006 must know (auth.uid() JWT
claim name, auth.users FK in tests, domain_events recorded_by NO ACTION FK).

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
> **WSL2 watch-out (S002–S005):** `supabase start` requires
> `--ignore-health-check` and `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go`.
> Apply migrations via psql directly.

Verify S005 is applied — all expected tables and functions:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT relname, relrowsecurity FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind='r' ORDER BY relname;"
# Expected: domain_events=t, gathering=t, person=t, ticket=t, trust_profile=t, venue=t

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT routine_name FROM information_schema.routines WHERE routine_schema='public' ORDER BY routine_name;"
# Expected: create_gathering, discovery_feed, domain_events_append_only, go_live,
#           issue_ticket, publish_gathering, seed_trust_profile, set_updated_at

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT proacl FROM pg_proc WHERE proname='seed_trust_profile' AND pronamespace='public'::regnamespace;"
# Expected: {postgres=X/postgres,service_role=X/postgres}
# (anon and authenticated must NOT appear — S005 security fix)
```

### 1c · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S005-2026-06-30-rls-identity-layer.md \
  && echo "sessions OK"
```

Report the table. On all-pass (or my explicit waiver), continue.

---

## 2 · THE ONE TASK

**Task title:** Scanner + check-in flow — Smart Bucket QR session binding,
ISSUED → CHECKED_IN RPC, gate operator PIN auth, and AttendanceSeedRecord.

**Why it matters / what it unblocks:**
The ticket exists (S004/S005) but cannot be redeemed. Without a check-in flow,
the 60-second Go Live proof has no physical entry gate, the Memory OS has no
attendance signal to seed from, and the trust pipeline has no behavioural event
(attendance ≠ ticket purchase). This session closes the loop: scan QR → redeem
ticket → emit AttendanceSeedRecord. It also introduces gate operator auth (PIN)
so organisers can delegate scanning to staff without sharing their main account.

**Exact scope (testable deliverables):**

1. **`check_in_ticket` RPC** — `supabase/migrations/<ts>_fn_check_in_ticket.sql`
   - Signature: `check_in_ticket(p_qr_token UUID, p_operator_pin TEXT) RETURNS TABLE (ticket_id UUID, person_id UUID, gathering_id UUID, checked_in_at TIMESTAMPTZ)`
   - Validates `qr_token` matches a ticket in ISSUED state.
   - Validates the `p_operator_pin` is a valid active gate-operator PIN for the
     gathering (see item 2 below for the scanner_session table).
   - Transitions ticket: `status = 'CHECKED_IN'`, sets `redeemed_at = now()`.
   - Emits `TicketCheckedIn` DomainEvent (ADR-015, co-committed).
   - Emits `AttendanceSeedRecord` DomainEvent containing
     `{ ticket_id, person_id, gathering_id, checked_in_at, operator_session_id }`
     — this is the seed signal for the Memory OS (Vol 10).
   - SECURITY DEFINER, SET search_path = public.
   - Callable by anon and authenticated (the scanner device may not be logged
     in as the organiser — it authenticates via PIN only). Explicit REVOKE
     pattern from S005 does NOT apply here; explicit GRANT to anon is correct.
   - Rejects double check-in (ticket already CHECKED_IN → RAISE with
     ERRCODE = 'unique_violation' or custom 'already_checked_in').
   - Rejects expired QR token (if `expires_at` is set and in the past).

2. **`scanner_session` table** — `supabase/migrations/<ts>_scanner_session.sql`
   - Columns: `id UUID PK`, `gathering_id UUID FK→gathering(id)`,
     `operator_person_id UUID FK→person(id)`, `pin_hash TEXT NOT NULL`,
     `is_active BOOLEAN NOT NULL DEFAULT true`,
     `created_at TIMESTAMPTZ DEFAULT now()`, `expires_at TIMESTAMPTZ`.
   - The PIN is a 6-digit code: plain-text PIN supplied by organiser; stored as
     `crypt(pin, gen_salt('bf'))` (pgcrypto, already available in Supabase).
   - `pin_hash` is NEVER returned to client roles. RLS enabled with default-deny;
     REVOKE ALL from anon, authenticated (read path goes through the RPC only).
   - Index on `(gathering_id, is_active)` for fast operator lookup.
   - `create_scanner_session` RPC: takes `p_gathering_id UUID, p_pin TEXT` →
     creates a scanner_session row for the calling organiser (derived via
     `auth.uid()`); returns `session_id`. Emits `ScannerSessionCreated` event.
     Validates p_pin is exactly 6 digits. Callable by `authenticated` only.

3. **RLS on `scanner_session`** — in the same or sibling migration:
   - Authenticated organiser (auth.uid() matches `operator_person_id`) can SELECT
     their own sessions (to see if active).
   - Anon has no direct read access (reads nothing; auth is via the RPC PIN check).
   - No client INSERT/UPDATE/DELETE (all mutations through SECURITY DEFINER RPCs).

4. **`attendance_seed_records` view or event extraction** — no new table needed:
   The `AttendanceSeedRecord` event lives in `domain_events`
   (`event_type = 'AttendanceSeedRecord'`). Confirm the payload shape is
   correct and document it. No separate table in S006 (Vol 10 Memory OS
   fully realised in a future session).

5. **Verification** — `supabase/tests/s006_scanner_checkin.sql`:
   - ROLLBACK-wrapped suite (pattern from S005 — insert auth.users fixtures first).
   - A scanner can check in a valid ISSUED ticket → CHECKED_IN; `TicketCheckedIn`
     and `AttendanceSeedRecord` events appended.
   - Double check-in on the same ticket → raises correct error.
   - Expired QR token → raises correct error (if expires_at is in the past).
   - Wrong PIN → raises `insufficient_privilege`.
   - Valid PIN for wrong gathering → raises `insufficient_privilege`.
   - `check_in_ticket` callable by anon (no JWT required).
   - `create_scanner_session` by non-organiser (different auth.uid()) → raises error.
   - discovery_feed() still works for anon (MVP Proof 2 non-regression).
   - All three MVP proofs still pass end-to-end.

**Explicitly OUT of scope this session:**
- No Flutter code, no mobile QR scanner.
- No real Africa's Talking SMS integration (PIN delivery is out-of-band; just
  the DB layer for PIN validation).
- No Memory row creation (AttendanceSeedRecord is a DomainEvent seed only).
- No persona table or persona-to-gathering mapping.
- No Flutterwave / real payment gate.
- No trust scoring from attendance (DRL-1+ work).
- No QR image generation (qr_token UUID exists; rendering is Flutter-layer work).
- Do not modify `issue_ticket`, `publish_gathering`, `go_live`, or `create_gathering`.
- Do not add venue registration flows.

**Relevant Bible volumes / ADRs:**
- Vol 14 Ch3/4 — Ticket lifecycle (ISSUED → CHECKED_IN); Smart Bucket QR token
- Vol 14 Ch10 — Gate operator auth pattern
- Vol 10 Ch3 — Memory OS seed signals; AttendanceSeedRecord concept
- Vol 08 Ch6 — Multi-persona architecture (gate operator as Persona)
- ADR-015 — append-only Event Store
- ADR-016 — Supabase-first; SECURITY DEFINER RPC pattern
- SOUL.md red line 5 — Three MVP proofs are sacred

> Scope discipline: the check-in flow and scanner session are the atomic
> minimum. Do not build attendance aggregation, trust scoring, or Memory rows.
> The gate is: a valid QR token redeems a ticket and emits two events. Stop there.

---

## 3 · EXECUTION RULES

- **Read Vol 14 before touching ticket state.** The Smart Bucket doctrine and
  the ISSUED → CHECKED_IN guard are canonical; do not invent a different path.
- **pgcrypto for PIN hashing.** pgcrypto extension is already enabled (S002).
  Use `crypt(pin, gen_salt('bf'))` for storage, `crypt(input, stored_hash)` for
  verification. Never store or log a plain PIN.
- **Supabase default privilege trap (S005 lesson):** every new function in
  `public` schema gets EXECUTE granted to anon/authenticated/service_role by
  Supabase init. For privileged functions (`create_scanner_session`), add
  `REVOKE EXECUTE ... FROM anon` after creation. For `check_in_ticket`, anon
  access is intentional — leave it in place, but add a comment explaining why.
- **auth.uid() JWT claim:** reads `request.jwt.claim.sub` on this stack (not
  `request.jwt.claims`). Set accordingly in tests.
- **auth.users FK in tests:** insert `auth.users` rows first before inserting
  person rows (S005 lesson).
- **Forward-only migrations only.** Timestamp filenames `YYYYMMDDHHmmss_<slug>.sql`.
- **SECURITY DEFINER on all mutating RPCs.**
- **Use `zuka-security`** before committing — especially the PIN hash storage
  and the anon-callable check_in_ticket.
- **Use `zuka-reviewer`** to audit ADR compliance.
- **Use `zuka-tester`** to write and run the verification script.
- **Own uncertainty.** If Vol 14 Smart Bucket spec is ambiguous, say so and flag BLOCKED.

---

## 4 · DEFINITION OF DONE

- [ ] `<ts>_scanner_session.sql` — scanner_session table: pin_hash stored with bcrypt; REVOKE ALL on table; RLS default-deny; index on (gathering_id, is_active).
- [ ] `<ts>_scanner_session.sql` — `create_scanner_session(p_gathering_id UUID, p_pin TEXT)` RPC: validates PIN is 6 digits; auth.uid() guard; `ScannerSessionCreated` event; REVOKE EXECUTE from anon; GRANT to authenticated.
- [ ] `<ts>_fn_check_in_ticket.sql` — `check_in_ticket(p_qr_token UUID, p_operator_pin TEXT)` RPC: rejects double check-in; rejects expired token; rejects wrong/invalid PIN; transitions to CHECKED_IN; emits TicketCheckedIn + AttendanceSeedRecord events; GRANT to anon (explicit, with comment).
- [ ] All migrations apply cleanly in order via psql.
- [ ] Verification script: all assertions pass; zero pollution after ROLLBACK teardown.
- [ ] `zuka-security` review: PASS on PIN storage (no plain PIN), anon-callable check_in posture, scanner_session non-exposure.
- [ ] `zuka-reviewer` audit: PASS on all ADR checks.
- [ ] Non-regression: all three MVP proofs still pass (discovery_feed + go_live + issue_ticket end-to-end).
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
   `docs/sessions/archive/S006-2026-06-30-scanner-checkin.md`.
2. Append the S006 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S007**, whose task is:
   *"Payments integration — split `issue_ticket` into PAYMENT_PENDING → Flutterwave
   webhook → ISSUED; server-side price derivation from a `gathering_tier` table;
   MoMo mobile money collection via Flutterwave API; webhook Edge Function that
   validates signature and transitions ticket state. Prove the payment-to-ticket
   flow via RPC + Edge Function test."*
   Set `session_id: S007`, `parent_session: S006`, today's date, tight scope,
   testable DoD. Note: `touches_money: true` → extra plan-gate required before code.
   Save as `docs/sessions/archive/S007-<date>-payments-flutterwave.md`.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (print last, then stop)

```
SESSION S006 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S007 — "payments-flutterwave" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S007 must know>
```

Then stop. Do not begin S007 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
