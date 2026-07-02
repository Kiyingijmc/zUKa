# ZUKA — Patches and Improvements (Fable Five)
# Date: 2026-07-02
# Synthesized from sections 2-6 of this analysis

---

## CRITICAL (Production blockers — fix before any real users)

### C1: Offline Scanner Mode
**Finding:** No offline capability exists. Scanner fails on connectivity loss.
**File:** check_in_ticket (20260630170001_fn_check_in_ticket.sql)
**Bible Reference:** Vol 14 Ch6-8

**Deep Analysis:** See [08_scanner_pro_deep_analysis.md](08_scanner_pro_deep_analysis.md) for complete specification including:
- Bloom filter implementation (~2KB for 1000 attendees, 0.1% false positive)
- PostgreSQL-native bit array implementation (no extensions)
- 4-phase implementation roadmap
- Offline queue sync protocol
- Gate binding architecture
- Staff hierarchy model

**Recommended Fix:** Full offline scanner infrastructure:
```sql
-- scanner_manifest table: Bloom filter + hash storage
-- generate_scanner_manifest(gathering_id, scanner_session_id) RPC
-- sync_offline_scans(offline_queue JSONB) RPC
-- Client-side: SQLite queue, background sync, degraded UI
```

**Estimated Cost:** 1 full session (S012-offline-scanner)
**DRL Stage:** Pre-production (Kampala reality)

---

### C2: QR Token Rotation
**Finding:** QR token is set once at creation and never rotates.
**Files:**
- confirm_ticket_payment (20260630180002)
- check_in_ticket (20260630170001)
**Bible Reference:** Vol 14 Ch4

**Recommended Fix:**
```sql
-- In confirm_ticket_payment, after UPDATE ticket SET status = 'ISSUED':
UPDATE public.ticket
   SET status    = 'ISSUED',
       qr_token  = gen_random_uuid(),  -- ROTATE
       issued_at = v_now,
       version   = version + 1
 WHERE id = v_ticket_id;

-- In check_in_ticket, after UPDATE ticket SET status = 'CHECKED_IN':
UPDATE public.ticket
   SET status      = 'CHECKED_IN',
       qr_token    = NULL,  -- NULL per Vol 14 Ch4
       redeemed_at = v_now,
       version     = version + 1
 WHERE id = v_ticket_id;
```

**Estimated Cost:** 0.5 session (include in S011 or dedicated)
**DRL Stage:** Pre-production (security)

---

### C3: gathering.ends_at NOT NULL
**Finding:** ends_at is nullable, blocking vendor marketplace lifecycle.
**File:** gathering (20260630130002_gathering.sql:34)
**Bible Reference:** DESIGN_Vendor_Marketplace.md §0

**Recommended Fix:**
```sql
-- Backfill strategy for existing rows
UPDATE gathering
   SET ends_at = starts_at + interval '4 hours'
 WHERE ends_at IS NULL;

-- Add NOT NULL constraint
ALTER TABLE gathering
    ALTER COLUMN ends_at SET NOT NULL;

-- Add grace-window fields for vendor lifecycle
ALTER TABLE gathering
    ADD COLUMN vendor_close_grace_minutes INT DEFAULT 60,
    ADD COLUMN vendor_visible_until TIMESTAMPTZ 
        GENERATED ALWAYS AS (ends_at + make_interval(mins => vendor_close_grace_minutes)) STORED;
```

**Estimated Cost:** S011 Prerequisite (per design doc)
**DRL Stage:** Pre-vendor-marketplace

---

## HIGH (Significant gaps — fix before scale)

### H1: Webhook Field Name Verification
**Finding:** Flutterwave webhook parser built against docs, never verified against live sandbox.
**File:** flutterwave-webhook/verify.ts
**Bible Reference:** S007 watch-out

**Recommended Fix:**
1. Obtain Flutterwave sandbox credentials
2. Trigger a test payment
3. Capture raw webhook body
4. Compare field names against parseChargeCompletedPayload()
5. Fix any mismatches

**Estimated Cost:** 0.25 session (verification task)
**DRL Stage:** Pre-production

---

### H2: REVOKE FROM PUBLIC on Early Functions
**Finding:** create_gathering, publish_gathering, go_live, discovery_feed_nearby missing REVOKE FROM PUBLIC.
**Files:** 
- 20260630140001_fn_create_gathering.sql
- 20260630140002_fn_publish_gathering.sql
- 20260630140003_fn_go_live.sql
- 20260701090002_fn_discovery_feed_nearby.sql

**Recommended Fix:**
```sql
-- Single migration to add REVOKEs
REVOKE EXECUTE ON FUNCTION public.create_gathering(UUID, UUID, TEXT, TIMESTAMPTZ, TEXT, TEXT) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.publish_gathering(UUID) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.go_live(UUID) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.discovery_feed_nearby(DOUBLE PRECISION, DOUBLE PRECISION, INT) FROM PUBLIC;
```

**Estimated Cost:** 0.1 session (hygiene migration)
**DRL Stage:** Pre-production

---

### H3: Late Webhook After Expiry Handling
**Finding:** If expire_pending_tickets runs before a late Flutterwave webhook, customer paid but ticket is EXPIRED.
**File:** confirm_ticket_payment (20260630180002)

**Recommended Fix (Option A — longer TTL):**
```sql
-- In schedule_expire_pending_tickets_cron.sql
-- Change from 30 min default to 120 min (longer than Flutterwave's 90 min max retry)
SELECT public.expire_pending_tickets(120);
```

**Recommended Fix (Option B — graceful handling):**
```sql
-- In confirm_ticket_payment, handle EXPIRED status
IF v_status = 'EXPIRED' AND p_status = 'successful' THEN
    -- Payment arrived after expiry, but customer paid
    -- Reactivate: EXPIRED → ISSUED
    UPDATE public.ticket SET status = 'ISSUED', ...;
    -- Re-reserve capacity
    UPDATE public.gathering_tier SET tickets_sold = tickets_sold + 1 WHERE id = v_tier_id;
    -- Emit PaymentIntentRevived event
    INSERT INTO domain_events ...;
    RETURN QUERY SELECT v_ticket_id, 'ISSUED'::text, false;
    RETURN;
END IF;
```

**Estimated Cost:** 0.25 session
**DRL Stage:** Pre-production

---

## MEDIUM (Design debt — fix before Phase 2)

### M1: QR Token Entropy Upgrade
**Finding:** UUID (122 bits) vs Bible spec (256 bits).
**File:** ticket (20260630130003_ticket.sql:74)

**Recommended Fix:**
```sql
-- Change column type
ALTER TABLE ticket ALTER COLUMN qr_token TYPE TEXT;
-- New default
ALTER TABLE ticket ALTER COLUMN qr_token SET DEFAULT encode(gen_random_bytes(32), 'hex');
-- Regenerate existing tokens
UPDATE ticket SET qr_token = encode(gen_random_bytes(32), 'hex');
```

**Estimated Cost:** 0.25 session
**DRL Stage:** Pre-scale

---

### M2: DPPA Erasure Pseudonymization Design
**Finding:** domain_events.recorded_by FK blocks person deletion.
**File:** domain_events (20260630120001_event_store.sql)

**Recommended Fix:**
```sql
-- New RPC: erase_person_data(person_id)
CREATE FUNCTION erase_person_data(p_person_id UUID) RETURNS VOID AS $$
BEGIN
    -- Pseudonymize person record
    UPDATE person SET
        display_name = 'Erased User',
        phone_e164 = NULL,
        email = NULL,
        avatar_url = NULL,
        auth_user_id = NULL,
        consent_marketing = false,
        consent_data_processing = false
    WHERE id = p_person_id;
    
    -- domain_events.recorded_by remains pointing to the pseudonymized row
    -- ADR-015 append-only is preserved
    
    -- Emit ErasureCompleted event
    INSERT INTO domain_events (...) VALUES ('Person', p_person_id, 'ErasureCompleted', ...);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
```

**Estimated Cost:** 0.5 session
**DRL Stage:** Pre-scale (DPPA compliance)

---

### M3: Gathering ACTIVE Transition
**Finding:** No transition from PUBLISHED → ACTIVE (24h before start).
**File:** Needs new migration

**Recommended Fix:**
```sql
-- New pg_cron job
CREATE OR REPLACE FUNCTION activate_upcoming_gatherings() RETURNS INT AS $$
DECLARE
    v_count INT := 0;
BEGIN
    UPDATE gathering
       SET status = 'ACTIVE', version = version + 1
     WHERE status = 'PUBLISHED'
       AND starts_at <= now() + interval '24 hours'
       AND starts_at > now();
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$ LANGUAGE plpgsql;

SELECT cron.schedule('activate-gatherings', '0 * * * *', 'SELECT activate_upcoming_gatherings();');
```

**Estimated Cost:** 0.25 session
**DRL Stage:** Pre-production (lifecycle completeness)

---

### M4: Test Suite Hardening
**Finding:** S006-S009 tests use NOTICE-only ([PASS]/[FAIL] logged but not enforced).
**Files:** All test migrations S006-S009

**Recommended Fix:**
Retrofit each test to use:
```sql
IF NOT v_condition THEN
    RAISE EXCEPTION '[FAIL] Test name: expected X, got Y';
END IF;
```
Instead of:
```sql
IF NOT v_condition THEN
    RAISE NOTICE '[FAIL] Test name: expected X, got Y';
END IF;
```

**Estimated Cost:** 0.5 session
**DRL Stage:** Pre-production (test reliability)

---

## LOW (Future enhancements — track, don't rush)

### L1: Smart Bucket QR
**Finding:** Not implemented. Traditional per-ticket QR works for MVP.
**Bible Reference:** Vol 14 Ch5

**Track for:** Post-MVP, DRL 2

---

### L2: bcrypt Cost Factor
**Finding:** gen_salt('bf') default (cost 6) is below OWASP recommendation.
**File:** create_scanner_session (20260630170000)

**When to fix:** Pre-scale, alongside other security hardening

---

### L3: Session Gate/Time Binding
**Finding:** Scanner PIN has no gate_id or time_window scope.
**Bible Reference:** Vol 14 Ch6

**Track for:** Pre-multi-gate events

---

### L4: Two-Session Concurrency Test
**Finding:** Advisory lock logic is untested under real concurrency.
**File:** initiate_ticket_purchase rate limiting

**Track for:** Test harness session

---

### L5: Gift Ticket Flow
**Finding:** 6 gift-related states exist but no RPC implements them.
**Bible Reference:** Vol 14 Ch9

**Track for:** Post-launch feature session

---

### L6: Transfer Flow
**Finding:** TRANSFERRING state exists but no RPC implements it.
**Bible Reference:** Vol 14 Ch3

**Track for:** Post-launch feature session

---

## ADVISORY (Patterns to watch — not actionable now)

### A1: Gathering Type Open Enum
The gathering_type column has no CHECK constraint (40+ types, per Vol 13 Ch4). This is intentional flexibility. Watch for data quality issues as usage grows.

### A2: ticket.attributes JSONB Structure
Unstructured JSONB (tx_ref, tier_id stored here). Consider a typed schema if attributes grow complex.

### A3: domain_events Volume
At high scale, the append-only event store will grow large. Watch occurred_at index performance. Consider partitioning at 10M+ rows.

---

## ADRs That Should Exist

| Number | Topic | Status |
|--------|-------|--------|
| ADR-021 | Flutterwave v3 pinning + RPC/Edge-Function split | Draft exists (S007), needs formal registration |
| ADR-022 | QR token rotation specification | Not written |
| ADR-023 | Offline scanner mode design | Not written |
| ADR-024 | DPPA erasure pseudonymization | Not written |

---

## Bible Volumes Needing Updates

| Volume | Section | Update Needed |
|--------|---------|---------------|
| Vol 14 Ch4 | QR Token | Document that MVP uses UUID, 256-bit upgrade is Phase 2 |
| Vol 14 Ch6 | Scanner Session | Document that MVP uses PIN only, JWT is Phase 3 |
| Vol 14 Ch8 | Offline Capability | Mark as "required pre-production, not MVP schema" |
| Vol 14 Ch15 | Event Registry | Add GatheringCreated, GatheringPublished, GatheringWentLive |

---

## Session Prompts to Generate

### Pre-S011 (if QR rotation split out)
**S010.5 — QR Token Rotation**
- Scope: Add qr_token rotation to confirm_ticket_payment, NULL to check_in_ticket
- Prerequisite: None
- Duration: 0.5 session

### S011 — Vendor Marketplace Foundation
**Already documented in DESIGN_Vendor_Marketplace.md §7**
- Prerequisite: gathering.ends_at NOT NULL migration
- Session A: vendor_company, vendor_team tables
- Session B: ticket_type update, check_in_ticket extension

### S012 — Offline Scanner Mode
- Scope: Implement Vol 14 Ch8 offline capability
- Prerequisite: S011 complete (gathering lifecycle stable)
- Duration: 1 full session

### S013 — Gathering Lifecycle Completion
- Scope: ACTIVE transition (pg_cron), ENDED transition, CANCELLED transition
- Prerequisite: None
- Duration: 0.5 session

### S014 — Test Suite Hardening
- Scope: Retrofit S006-S009 tests to RAISE EXCEPTION
- Prerequisite: None
- Duration: 0.5 session

### S015 — DPPA Erasure Implementation
- Scope: erase_person_data() RPC, pseudonymization
- Prerequisite: None
- Duration: 0.5 session

---

## Priority Matrix

| Priority | Finding | Fix | Session |
|----------|---------|-----|---------|
| 1 | C2 QR rotation | Add rotation in confirm/NULL in check_in | S011 or S010.5 |
| 2 | C3 ends_at NOT NULL | Migration + grace-window | S011 Prerequisite |
| 3 | C1 Offline scanner | Full implementation | S012 |
| 4 | H1 Webhook verify | Test against sandbox | Pre-production task |
| 5 | H2 REVOKE hygiene | Single migration | S011 or S012 |
| 6 | H3 Late webhook | TTL extension or graceful handling | S012 or S013 |

---

## Top 3 Findings Requiring Immediate Action Before S011

1. **C2 — QR Token Rotation** (HIGH security)
   The QR token never rotates, enabling screenshot attacks. Either include in S011 or create a dedicated S010.5 session.

2. **C3 — gathering.ends_at NOT NULL** (blocks vendor)
   The vendor marketplace design document explicitly lists this as a prerequisite for Session A. Must be a migration in S011's first commit.

3. **H1 — Webhook Field Verification** (production blocker)
   The payment flow cannot be trusted until a real Flutterwave sandbox webhook is captured and compared. This is a task, not a session — requires sandbox credentials.

---

> Patches and improvements cataloged. Three items require immediate action.
> The path to production is clear: fix QR rotation, add ends_at constraint,
> verify webhook fields, then proceed with S011 vendor marketplace.
