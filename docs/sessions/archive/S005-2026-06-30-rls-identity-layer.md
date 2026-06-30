---
session_id:    "S005"
date:          "2026-06-30"
slug:          "rls-identity-layer"
parent_session: "S004"
status:        "DONE"
task_domain:   "identity"
touches_money: false
touches_trust_or_identity: true
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Record
### Session S005 · 2026-06-30 · "rls-identity-layer"

> Lineage: prompt written by session **S004**. Confirmed DONE by founder.

---

## Task

RLS + identity layer — row-level security on person, ticket, and venue;
auth.uid() binding in mutating RPCs; trust_profile table seed.

---

## Outcome

**DONE.** All migrations apply cleanly. 19/19 verification assertions pass.
zuka-reviewer PASS. zuka-security BLOCK → resolved. Trust-state non-exposure
invariant confirmed via DB-level tests.

### Migrations shipped (forward-only, in order)

| File | What it does |
|---|---|
| `20260630160001_rls_person.sql` | RLS on person: authenticated reads/updates own row (column-scoped UPDATE grant excludes identity_level, verification_level, auth_user_id, phone_e164); anon denied; no client INSERT/DELETE |
| `20260630160002_rls_ticket.sql` | RLS on ticket: authenticated reads own tickets (joins through person table); anon denied; all mutations through SECURITY DEFINER RPCs |
| `20260630160003_rls_venue.sql` | RLS on venue: anon + authenticated SELECT active venues (is_active=true); no client INSERT/UPDATE/DELETE |
| `20260630160004_fn_rpc_auth_bind.sql` | Rewrites publish_gathering(UUID), go_live(UUID), issue_ticket(UUID,TEXT,BIGINT,TEXT) to derive actor from auth.uid() not caller-supplied param; adds auth.uid() impersonation guard to create_gathering; drops old two-param signatures |
| `20260630160005_trust_profile.sql` | trust_profile table (six dimensions NUMERIC(4,3), pyramid_level 1-5); REVOKE ALL from anon+authenticated; RLS enabled default-deny; seed_trust_profile(UUID) SECURITY DEFINER RPC; trust_profile_id nullable FK added to person; domain_events service_role SELECT policy; REVOKE EXECUTE on seed_trust_profile from anon+authenticated (HIGH security finding fix) |

### Test file shipped

| File | What it does |
|---|---|
| `supabase/tests/s005_rls_verification.sql` | 19-assertion suite: person/ticket/venue RLS (positive + negative), auth.uid() impersonation rejections, trust-state non-exposure, discovery_feed non-regression; runs inside a ROLLBACK for clean teardown |

### Verification — all 19/19 PASS

| Assertion | Result |
|---|---|
| person_a reads own row (authenticated) | PASS |
| person_a sees 0 rows for person_b | PASS |
| anon denied on person table | PASS |
| person_a updates own display_name | PASS |
| person_a UPDATE on person_b affects 0 rows | PASS |
| person_a reads own ticket | PASS |
| person_b sees 0 tickets (owns none) | PASS |
| anon sees active venue | PASS |
| anon does NOT see inactive venue | PASS |
| authenticated sees active venue | PASS |
| authenticated INSERT venue denied | PASS |
| anon denied on trust_profile | PASS |
| authenticated denied on trust_profile (row exists, still 0) | PASS |
| authenticated cannot SELECT raw reliability column | PASS |
| publish_gathering by person_b on person_a's gathering → insufficient_privilege | PASS |
| issue_ticket with no auth (NULL jwt) → insufficient_privilege | PASS |
| create_gathering with p_organiser_id=person_a.id as person_b → insufficient_privilege | PASS |
| discovery_feed() returns 1 row for anon | PASS |
| discovery_feed() serves PUBLISHED gathering without auth | PASS |

### Reviews

| Gate | Verdict |
|---|---|
| zuka-reviewer (11 ADR checks) | **PASS** |
| zuka-security | BLOCK → resolved via REVOKE EXECUTE on seed_trust_profile |
| zuka-tester (19 assertions) | **ALL PASS** |

---

## Security findings and resolutions

**[HIGH — RESOLVED]** `seed_trust_profile` was callable by anon and authenticated because
Supabase init scripts set default privileges that grant EXECUTE on all public-schema
functions to anon, authenticated, and service_role automatically. Without an explicit
REVOKE, any caller could forge trust_profile rows for arbitrary persons and inject forged
`TrustProfileSeeded` events into the append-only Event Store. Fixed by
`REVOKE EXECUTE ON FUNCTION public.seed_trust_profile(UUID) FROM anon, authenticated;`
in migration 20260630160005. Verified via `pg_proc.proacl`: only `postgres` and
`service_role` retain EXECUTE.

**[MEDIUM — DEFERRED, KNOWN]** `issue_ticket` accepts caller-supplied `p_price_ugx`
and `p_provenance_origin` with no server-side validation. Inherited from S004, self-flagged
in the migration header. Fix requires server-side price derivation from gathering/tier
schema and provenance assertion. Routes to the payments session (S007+), gated on
zuka-security + zuka-legal review.

**[LOW — RESOLVED]** `person_update_own` policy lacked explicit `WITH CHECK`. Fixed to
explicitly declare `WITH CHECK (auth_user_id = auth.uid())` matching the USING clause.

---

## Advisory notes from zuka-reviewer (non-blocking)

1. Six trust dimension columns are NUMERIC(4,3) — permits up to 9.999; recommend adding
   `CHECK (col BETWEEN 0 AND 1)` before the first signal-collection session writes real values.
2. `pyramid_level` defaults to 1 at seed; minor sequencing optimism (Level 1 = "after phone
   verification"). Acceptable at DRL-0.
3. `TrustProfileSeeded` event is not yet in the Vol 11 Ch15 Master Event Registry. Recommend
   adding before S006.
4. `attributes` JSONB is in the authenticated UPDATE grant — keep it non-authoritative;
   no identity/trust/verification-derived data should ever live in this column.

---

## Tester watch-outs discovered

1. `domain_events.recorded_by → person(id)` FK is NO ACTION. Once a person emits an event,
   they cannot be deleted. A future DPPA 2019 erasure flow (right to deletion) must handle
   pseudonymisation or event-archiving rather than row DELETE. Flag for legal counsel.
2. `person.auth_user_id` FK to `auth.users` means direct person inserts in tests require
   matching `auth.users` rows first. Use ROLLBACK-wrapped transactions for clean teardown.
3. `auth.uid()` on this local Supabase stack reads `request.jwt.claim.sub` (not
   `request.jwt.claims`). Always set `SET LOCAL "request.jwt.claim.sub" TO '<uuid>'`.

---

## Discovered work for S006 / beyond

- **S006 must:** Smart Bucket QR session binding + check-in RPC (ISSUED → CHECKED_IN) +
  gate operator auth (6-digit SMS PIN via Africa's Talking) + AttendanceSeedRecord that
  feeds the Memory prompt. Prove via RPC + pgTAP.
- **Future:** split `issue_ticket` into PAYMENT_PENDING → Flutterwave webhook → ISSUED.
- **Future:** price + provenance server-side validation for `issue_ticket` (MEDIUM, deferred to payments session).
- **Future:** add CHECK constraints on trust dimension columns (0–1 range) before DRL-1.
- **Future:** add `TrustProfileSeeded` to Vol 11 Ch15 Master Event Registry.
- **Future:** DPPA 2019 erasure flow design (event-store FK pin means row DELETE won't work).
- **Future:** `register_person` RPC (person creation currently done via direct insert in tests).
- **Future:** venue admin RPC (venue INSERT/UPDATE still admin-only).
- **Supabase default privilege note (critical pattern):** Supabase init scripts auto-grant
  EXECUTE on all public-schema functions to anon, authenticated, service_role. Any future
  SECURITY DEFINER function not intended for client roles MUST include:
  `REVOKE EXECUTE ON FUNCTION public.<name>(...) FROM anon, authenticated;`

---

*One session, one task. Honest gates. The city just came alive.*
