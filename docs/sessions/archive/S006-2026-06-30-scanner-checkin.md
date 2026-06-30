---
session_id:    "S006"
date:          "2026-06-30"
slug:          "scanner-checkin"
parent_session: "S005"
status:        "DONE"
task_domain:   "ticketing"
touches_money: false
touches_trust_or_identity: true
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Record
### Session S006 · 2026-06-30 · "scanner-checkin"

> Lineage: prompt written by session **S005**. Confirmed DONE.

---

## Task

Scanner + check-in flow — Smart Bucket QR session binding, ISSUED → CHECKED_IN RPC,
gate operator PIN auth, and AttendanceSeedRecord domain event.

---

## Outcome

**DONE.** All migrations apply cleanly. 12/12 verification assertions pass.
zuka-security PASS. zuka-reviewer PASS (2 advisory flags, non-blocking).
All three MVP proofs pass end-to-end.

### Migrations shipped (forward-only, in order)

| File | What it does |
|---|---|
| `20260630170000_scanner_session.sql` | scanner_session table: bcrypt PIN hash (pgcrypto crypt/gen_salt), REVOKE ALL from anon+authenticated, RLS default-deny, organiser SELECT policy; create_scanner_session(gathering_id, pin) SECURITY DEFINER RPC (organiser-only: ownership guard + REVOKE EXECUTE FROM PUBLIC+anon); ScannerSessionCreated domain event co-commits |
| `20260630170001_fn_check_in_ticket.sql` | check_in_ticket(qr_token, operator_pin) SECURITY DEFINER RPC: double-check-in guard (FOR UPDATE + CHECKED_IN check), expiry guard, contextual-blind PIN validation (gathering_id from ticket), ISSUED→CHECKED_IN transition, TicketCheckedIn + AttendanceSeedRecord co-commit; GRANT to anon intentional (Vol 14 Ch8) |

### Test file shipped

| File | What it does |
|---|---|
| `supabase/tests/s006_scanner_checkin.sql` | 12-assertion ROLLBACK-wrapped suite covering happy-path check-in, double check-in, expired QR, wrong PIN, contextual-blind wrong-gathering, anon-no-JWT callable, non-organiser block, table non-exposure, discovery_feed non-regression, MVP Proofs 1+2+3 end-to-end |

### Verification — all 12/12 PASS

| Assertion | Result |
|---|---|
| [1] create_scanner_session by organiser returns UUID | PASS |
| [1b] scanner_session row + ScannerSessionCreated event | PASS |
| [2] check_in_ticket (anon, valid QR + correct PIN) → CHECKED_IN | PASS |
| [2b] ticket status=CHECKED_IN; TicketCheckedIn=1; AttendanceSeedRecord=1 | PASS |
| [3] double check-in → unique_violation (23505) | PASS |
| [4] expired QR token → check_violation | PASS |
| [5] wrong PIN → insufficient_privilege | PASS |
| [6] valid PIN for wrong gathering → insufficient_privilege (contextual-blind ✓) | PASS |
| [7] check_in_ticket callable by anon with no JWT | PASS |
| [8] non-organiser create_scanner_session → insufficient_privilege | PASS |
| [9] anon denied on scanner_session (REVOKE ALL) | PASS |
| [10] authenticated non-owner denied on scanner_session | PASS |
| [11] discovery_feed() returns rows for anon (MVP Proof 2) | PASS |
| [12] go_live + issue_ticket + check_in_ticket end-to-end (MVP Proofs 1+2+3) | PASS |

### Reviews

| Gate | Verdict |
|---|---|
| zuka-security | **PASS** |
| zuka-reviewer | **PASS** (2 advisory flags — non-blocking) |
| zuka-tester (12 assertions) | **ALL PASS** |

---

## Security posture confirmed

| Check | Confirmed |
|---|---|
| create_scanner_session: anon callable | FALSE — `has_function_privilege('anon',...) = f` |
| create_scanner_session: proacl | `{postgres=X, authenticated=X, service_role=X}` — no PUBLIC |
| check_in_ticket: anon callable | TRUE — intentional (Vol 14 Ch8) |
| scanner_session: RLS enabled | TRUE |
| scanner_session: anon has SELECT | FALSE — REVOKE ALL |
| scanner_session: authenticated has SELECT | FALSE — REVOKE ALL |
| Both functions SECURITY DEFINER | TRUE |
| search_path includes extensions (pgcrypto) | TRUE — `SET search_path = public, extensions` |

**search_path fix:** Initial migration used `SET search_path = public` but `gen_salt`/`crypt`
live in the `extensions` schema. Fixed to `SET search_path = public, extensions`.

**RLS policy syntax fix:** `CREATE POLICY name FOR SELECT ON table` is incorrect PostgreSQL
syntax. Correct form is `CREATE POLICY name ON table FOR SELECT`. Fixed in migration 20260630170000.

---

## Advisory notes from zuka-reviewer (non-blocking)

1. `ScannerSessionCreated` not yet in Vol 14 Ch15 Master Event Registry.
   Same class as S005's `TrustProfileSeeded` advisory — add before S008.
2. `scanner_session.operator_person_id → person(id)` FK is `ON DELETE RESTRICT`.
   Future DPPA 2019 erasure flow must handle persons who own active scanner sessions
   — same class as S005's `domain_events.recorded_by` FK advisory.

---

## Tester watch-outs discovered

1. **pgcrypto is in `extensions` schema.** SECURITY DEFINER functions using `gen_salt()`
   or `crypt()` must declare `SET search_path = public, extensions`. Plain `SET search_path = public`
   causes `gen_salt(unknown) does not exist` at runtime.
2. **`CREATE FUNCTION` auto-grants EXECUTE to PUBLIC** on this Supabase/PG17 setup.
   `REVOKE EXECUTE FROM anon` removes the anon-specific grant but leaves the PUBLIC grant.
   To fully lock: `REVOKE EXECUTE FROM PUBLIC, anon`. Note: S005 left PUBLIC on most functions
   (only `seed_trust_profile` was fully locked).
3. **Temp tables in multi-role ROLLBACK tests** are not accessible by switched roles
   (anon can't SELECT from a postgres-created temp table). Use `set_config(key, value, true)`
   / `current_setting(key)` to pass values across DO block role boundaries.
4. **auth.users FK** — same as S005: person inserts require auth.users rows first.

---

## Discovered work for S007 / beyond

- **S007:** Payments integration — split `issue_ticket` into PAYMENT_PENDING → Flutterwave
  webhook → ISSUED; server-side price derivation from a `gathering_tier` table; MoMo mobile
  money collection via Flutterwave API; webhook Edge Function validates signature and transitions
  ticket state. `touches_money: true` → extra plan-gate required before code.
- **Future:** Add `ScannerSessionCreated` to Vol 14 Ch15 Master Event Registry.
- **Future:** PIN deactivation RPC (`deactivate_scanner_session`) for post-event cleanup.
- **Future:** Persona table (Vol 08 Ch6) — gate_operator as a Persona type.
- **Future:** `gathering_tier` table (Vol 14 Ch2) — per-tier pricing (needed by S007).
- **Future:** DPPA erasure consideration for persons with scanner_session rows (ON DELETE RESTRICT).

---

*One session, one task. Honest gates. The city just came alive.*
