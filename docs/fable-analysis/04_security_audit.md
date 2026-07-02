# ZUKA — Security Audit (Fable Five)
# Date: 2026-07-02
# Source: All 32 migration files, accumulated platform patterns

---

## 4A — Privilege Model Audit

### Every Function in Public Schema

| Function | SECURITY DEFINER | search_path set | REVOKE FROM PUBLIC | REVOKE FROM anon | REVOKE FROM authenticated | Granted to |
|----------|------------------|-----------------|-------------------|------------------|---------------------------|------------|
| set_updated_at() | NO | - | - | - | - | trigger |
| domain_events_append_only() | NO | - | - | - | - | trigger |
| create_gathering | YES | public | ❌ NO | ❌ NO | ❌ NO | authenticated |
| publish_gathering | YES | public | ❌ NO | ❌ NO | ❌ NO | authenticated |
| go_live | YES | public | ❌ NO | ❌ NO | ❌ NO | authenticated |
| discovery_feed | YES | public | ❌ NO | ❌ NO | ❌ NO | anon, authenticated |
| issue_ticket | YES | public | ✅ YES | ✅ YES | ✅ YES | service_role |
| seed_trust_profile | YES | public | ❌ NO | ✅ YES | ✅ YES | service_role |
| create_scanner_session | YES | public, extensions | ✅ YES | ✅ YES | ❌ NO | authenticated |
| check_in_ticket | YES | public, extensions | ❌ NO | ❌ NO | ❌ NO | anon, authenticated |
| initiate_ticket_purchase | YES | public | ✅ YES | ✅ YES | ❌ NO | authenticated |
| confirm_ticket_payment | YES | public | ✅ YES | ✅ YES | ✅ YES | service_role |
| create_tier | YES | public | ✅ YES | ✅ YES | ❌ NO | authenticated |
| discovery_feed_nearby | YES | public, extensions | ❌ NO | ❌ NO | ❌ NO | anon, authenticated |
| expire_pending_tickets | YES | public | ✅ YES | ✅ YES | ✅ YES | none (pg_cron) |

### FINDINGS — Privilege Model

#### FINDING P1: Early functions missing REVOKE FROM PUBLIC
**Severity:** MEDIUM  
**Affected:** create_gathering, publish_gathering, go_live (S004), discovery_feed (S004)

These functions predate the S005/S006 lesson about Supabase's auto-grant. They have `GRANT ... TO authenticated` or `GRANT ... TO anon, authenticated` but no explicit `REVOKE EXECUTE FROM PUBLIC`.

**Impact:** In Supabase, PUBLIC includes anon and authenticated by default, so the GRANT lines effectively cover what we want. However, if a new role were created, it would inherit PUBLIC's implicit grant. This is a hygiene issue, not an active vulnerability.

**Recommendation:** Add `REVOKE EXECUTE ON FUNCTION ... FROM PUBLIC;` before the GRANT on these four functions in a future migration.

#### FINDING P2: seed_trust_profile missing REVOKE FROM PUBLIC
**Severity:** LOW  
**Affected:** seed_trust_profile (S005)

The function has `REVOKE EXECUTE FROM anon, authenticated` but NOT from PUBLIC. However, service_role is the only intended caller, and service_role bypasses grants entirely.

**Impact:** Minimal. No client role can call it (anon and authenticated are revoked), and PUBLIC = {anon, authenticated, service_role} in Supabase. This is a documentation/hygiene issue.

**Recommendation:** Add `REVOKE EXECUTE FROM PUBLIC` for consistency.

#### FINDING P3: check_in_ticket anon grant is intentional
**Severity:** N/A (not a finding)

check_in_ticket is granted to anon intentionally (Vol 14 Ch8: gate operators have no Zuka account, authenticate via PIN). This is documented in the migration header. Not a vulnerability.

#### FINDING P4: discovery_feed_nearby missing REVOKE
**Severity:** LOW  
**Affected:** discovery_feed_nearby (S008)

Same as P1 — no `REVOKE FROM PUBLIC` before the GRANT. Since it's a read-only discovery function granted to anon anyway, no security impact.

---

## 4B — RLS Completeness Audit

| Table | RLS Enabled | Policy Count | anon can read | authenticated can read | authenticated can write | Notes |
|-------|-------------|--------------|---------------|----------------------|------------------------|-------|
| domain_events | YES | 1 (service_role) | ❌ NO | ❌ NO | ❌ NO | Correct: append via DEFINER only |
| person | YES | 2 (select_own, update_own) | ❌ NO | ✅ own row | ✅ profile columns | Correct |
| venue | YES | 1 (select_active) | ✅ active only | ✅ active only | ❌ NO | Correct |
| gathering | YES | 2 (anon_discoverable, auth_all) | ✅ columns only | ✅ YES | ❌ NO | Correct |
| ticket | YES | 1 (select_own) | ❌ NO | ✅ own tickets | ❌ NO | Correct |
| trust_profile | YES | 0 | ❌ NO | ❌ NO | ❌ NO | Correct: trust-state invariant |
| scanner_session | YES + FORCE | 1 (select_own) | ❌ NO | ✅ own (no grant) | ❌ NO | Correct |
| gathering_tier | YES | 2 (anon, auth) | ✅ active+discoverable | ✅ active+discoverable OR own | ❌ NO | Correct |

### FINDINGS — RLS

#### FINDING R1: trust_profile has RLS but no policies
**Severity:** N/A (intentional)

trust_profile has zero client policies — this is the trust-state non-exposure invariant (SOUL.md red line 1). All access is via service_role (bypasses RLS) or future internal RPCs. Correct by design.

#### FINDING R2: scanner_session has policy but no grant
**Severity:** LOW

scanner_session has `person_select_own` policy but authenticated has no SELECT grant on the table (REVOKE ALL was applied). The policy is dormant — it exists for a future admin RPC, currently has no effect.

**Impact:** None. But if someone adds a SELECT grant later, the policy will activate. Document this in the migration.

---

## 4C — Known Platform Trap Verification

### TRAP 1: Supabase auto-grants EXECUTE to PUBLIC

**Verification:** grep all migrations for `CREATE FUNCTION`:
- S004: 5 functions created, none have REVOKE FROM PUBLIC ❌
- S005: 1 function (seed_trust_profile), REVOKE FROM anon, authenticated (not PUBLIC) ⚠️
- S006: 2 functions, REVOKE FROM PUBLIC on create_scanner_session ✅, none on check_in_ticket (intentional anon grant) ✅
- S007: 3 functions, all have REVOKE FROM PUBLIC ✅
- S008: 2 functions, create_tier has REVOKE FROM PUBLIC ✅, discovery_feed_nearby does not ❌
- S009: 1 function, REVOKE FROM PUBLIC ✅
- S010: 1 function (replaces S007), REVOKE FROM PUBLIC ✅

**Verdict:** 4 functions missing REVOKE FROM PUBLIC (create_gathering, publish_gathering, go_live, discovery_feed_nearby). See P1, P4 above.

### TRAP 2: SECURITY DEFINER — current_user = owner, not caller

**Verification:** grep all migrations for `current_user`:
```
20260630180003_fn_deprecate_issue_ticket.sql:78:
  IF coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' THEN
```

This is the CORRECT pattern — it reads the JWT GUC, not current_user. The S007 migration explicitly documents the trap in comments (lines 74-78).

**Verdict:** ✅ TRAP AVOIDED. No misuse of current_user found.

### TRAP 3: auth.uid() reads request.jwt.claim.sub (not .claims)

**Verification:** auth.uid() is a Supabase-provided function. All migrations use `auth.uid()` for identity, which internally reads `request.jwt.claim.sub`.

grep for `.claims`:
- No occurrences of `.claims` in migrations

**Verdict:** ✅ CORRECT. Only auth.uid() used.

### TRAP 4: Domain events in same transaction — rollback eats audit

**Verification:** Pattern to avoid: `INSERT INTO domain_events ... ; RAISE EXCEPTION ...`

grep for RAISE EXCEPTION after INSERT INTO domain_events:
- confirm_ticket_payment (S007): Fixed. MISMATCH case inserts event then RETURNS, not RAISE.
- All other functions: Event insert is followed by RETURN, not RAISE.

**Verdict:** ✅ TRAP FIXED. S007 zuka-security finding addressed.

### TRAP 5: PL/pgSQL RETURNS TABLE — bare column refs ambiguous

**Verification:** Functions with RETURNS TABLE:
- discovery_feed: SQL function ($$SELECT...$), no PL/pgSQL block
- discovery_feed_nearby: Wraps sections in subquery with alias (lines 135, 231)
- check_in_ticket: RETURNS TABLE but no ambiguous refs (uses v_ prefix for all locals)
- initiate_ticket_purchase: RETURNS TABLE, uses v_ prefix
- confirm_ticket_payment: RETURNS TABLE, uses v_ prefix
- issue_ticket: RETURNS TABLE, uses v_ prefix

grep for `section` in discovery_feed_nearby:
- Line 233: `CASE feed.section` — qualified with subquery alias ✅

**Verdict:** ✅ TRAP FIXED. S008 zuka-reviewer finding addressed.

### TRAP 6: REVOKE from PUBLIC+anon, not just anon

**Verification:** All REVOKEs after S005:
- S006 create_scanner_session: `REVOKE ... FROM PUBLIC, anon` ✅
- S007 initiate_ticket_purchase: `REVOKE ... FROM PUBLIC, anon` ✅
- S007 confirm_ticket_payment: `REVOKE ... FROM PUBLIC, anon, authenticated` ✅
- S007 issue_ticket: `REVOKE ... FROM PUBLIC, anon, authenticated` ✅
- S008 create_tier: `REVOKE ... FROM PUBLIC, anon` ✅
- S009 expire_pending_tickets: `REVOKE ... FROM PUBLIC, anon, authenticated` ✅
- S010 initiate_ticket_purchase: `REVOKE ... FROM PUBLIC, anon` ✅

**Verdict:** ✅ CONSISTENTLY APPLIED from S006 onwards.

---

## 4D — Money Posture Audit

### Functions Touching UGX or Payment State

| Function | Price Source | Auth Required | ZUKA holds money? | Rate-limited? |
|----------|--------------|---------------|-------------------|---------------|
| initiate_ticket_purchase | gathering_tier.price_ugx | YES | NO | YES (S010) |
| confirm_ticket_payment | ticket.price_ugx (verify match) | service_role | NO | N/A |
| expire_pending_tickets | N/A | pg_cron | NO | N/A |
| create_tier | p_price_ugx (organiser input) | YES | NO | NO |
| issue_ticket (bypass) | p_price_ugx (admin input) | service_role | NO | NO |

### FINDINGS — Money Posture

#### FINDING M1: create_tier accepts arbitrary price_ugx
**Severity:** LOW (not a vulnerability)

create_tier accepts p_price_ugx from the caller (authenticated organiser). This is intentional — organisers set their own prices. No validation beyond `>= 0`.

**Not a bug:** Organiser-supplied pricing is the correct business model. ZUKA doesn't dictate event pricing.

#### FINDING M2: issue_ticket bypass accepts arbitrary price
**Severity:** LOW (by design)

issue_ticket with p_bypass_payment=true accepts p_price_ugx from service_role. This is for comp/staff tickets and test fixtures. The bypass path is rate-limited by role (service_role only).

**Not a bug:** Comp tickets legitimately have any price (usually 0).

#### NPS Act Verification

**Question:** Does ZUKA ever sit in the buyer→seller money flow?

**Answer:** NO.

- Buyer pays → Flutterwave (PSP) → ZUKA receives webhook → ticket issued
- Vendor order money: Not implemented (Phase 2)
- Zuka Wallet: Frozen pending regulatory clearance

The only money ZUKA touches is:
1. Commission to ZUKA from vendor listing fees (Route B, not built)
2. Platform fees (not built)

**Verdict:** ✅ NPS ACT COMPLIANT at current implementation.

---

## 4E — New Security Findings

### FINDING S1: QR Token Not Rotated
**Severity:** HIGH  
**Location:** All ticket state transitions

The qr_token is set once at creation and never rotated. A photographed QR remains valid until check-in.

**Impact:** Enables screenshot/shoulder-surfing attacks.

**Recommendation:** Add rotation to confirm_ticket_payment, NULL on check_in_ticket. See `02_qr_code_deep_analysis.md`.

### FINDING S2: No Offline Scanner Mode
**Severity:** CRITICAL (operational)  
**Location:** check_in_ticket

No offline capability exists. Scanner fails on connectivity loss.

**Impact:** Kampala venues with poor connectivity cannot admit attendees.

**Recommendation:** Implement Vol 14 Ch8 offline mode. See `02_qr_code_deep_analysis.md`.

### FINDING S3: Late Webhook After Expiry Not Handled
**Severity:** MEDIUM  
**Location:** confirm_ticket_payment

If expire_pending_tickets runs before a late Flutterwave webhook arrives, the webhook will fail with an exception. Customer paid, ticket expired.

**Impact:** Money collected without ticket delivery in edge case.

**Recommendation:** Either:
1. confirm_ticket_payment should reactivate EXPIRED→ISSUED if payment is verified
2. Or: pg_cron sweep should be longer than Flutterwave's max retry window (90 min)

### FINDING S4: Webhook Field Names Unverified
**Severity:** MEDIUM  
**Location:** flutterwave-webhook/verify.ts

The webhook parser was built against Flutterwave's documented payload, never verified against a live sandbox event.

**Impact:** First real webhook may fail to parse.

**Recommendation:** Verify against real sandbox event before production traffic.

### FINDING S5: bcrypt Cost Factor Low
**Severity:** LOW  
**Location:** create_scanner_session

Uses gen_salt('bf') default (cost 6). OWASP recommends 10+.

**Impact:** PIN hash is faster to brute-force than necessary.

**Recommendation:** Use gen_salt('bf', 10) in a future hardening pass.

### FINDING S6: Advisory Lock Concurrency Untested
**Severity:** LOW  
**Location:** initiate_ticket_purchase

The pg_advisory_xact_lock serialization is correct by analysis but never exercised by a concurrent test.

**Impact:** Theoretical risk of undiscovered bug in the lock logic.

**Recommendation:** Build a two-session test harness (dblink or pg_background).

---

## Security Audit Summary

### By Severity

| Severity | Count | Findings |
|----------|-------|----------|
| CRITICAL | 1 | S2 (offline mode) |
| HIGH | 1 | S1 (QR rotation) |
| MEDIUM | 3 | P1 (REVOKE hygiene), S3 (late webhook), S4 (field names) |
| LOW | 5 | P2, P4, R2, S5, S6 |

### Critical Path to Production

1. **S1 + S2 must be fixed before real users.**
2. **S4 must be verified before real payments.**
3. **S3 should be mitigated (longer TTL or graceful handling).**

---

> Security audit complete. Two findings (QR rotation, offline mode) are
> production blockers. The privilege model is sound with minor hygiene
> gaps. RLS is correctly enforced. Money posture is NPS-compliant.
