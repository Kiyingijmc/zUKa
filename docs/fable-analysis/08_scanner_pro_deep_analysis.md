# ZUKA — Scanner Pro / Offline Capability Deep Analysis (Fable Five)
# Date: 2026-07-02
# Authority: Vol 14 Ch 6-8 (Scanner Session, Matching Engine, Offline Capability)

---

## Executive Summary

**Finding Severity:** CRITICAL (operational)

Scanner Pro (offline capability) is the feature that allows gate scanners to
continue admitting attendees when network connectivity fails. Vol 14 Ch8
specifies this in detail. **Zero** of it has been implemented.

This is not a missing feature — it is a **production blocker for Kampala**.
Kampala venues regularly experience MTN/Airtel congestion at peak hours, WiFi
overload with crowds, and power outages affecting cell towers. Without offline
capability, the first network hiccup at the first real event means attendees
cannot enter.

---

## 1 · Bible Specification (Vol 14 Ch 8)

### Complete Offline Capability Specification

```
On connectivity loss, the scanner operates against a local cached manifest:
  Zuka buckets:     Bloom filter (1,000 attendees ≈ 2KB, 0.1% false positive)
  External tickets: SHA-256 hash set (exact match)
  Capacity:         last known count + local increment

Offline scans queue in an encrypted on-device DB, sync on reconnect.
Capacity overruns are tolerated over false denials — deliberate trade-off.

Staff hierarchy: organiser → supervisor (override) → gate_operator (no override).
Gate operators authenticate via 6-digit SMS PIN — no Zuka account needed.
Heartbeat every 30s; suspended roles lock on next heartbeat.
```

### Related Chapter Specifications

**Vol 14 Ch 6 (Scanner Session Binding):**
```
Every scanner session is bound at creation to a specific event_id, gate_id, and
time window via a signed JWT (RS256, short-lived). The scanner is BLIND outside
its session scope.
```

**Vol 14 Ch 7 (Matching Engine):**
```
Display states:
  GREEN   ADMITTED      name, ticket type, entry zone, timestamp
  RED     NOT VALID     "No ticket for this event." No detail.
  AMBER   ALREADY IN    gate + time of previous scan → escalate to supervisor
```

---

## 2 · Current Implementation Analysis

### Source Files Reviewed
- `20260630170000_scanner_session.sql` — scanner_session table, create_scanner_session RPC
- `20260630170001_fn_check_in_ticket.sql` — check_in_ticket RPC

### What Exists

| Component | Bible Spec | Current State |
|-----------|------------|---------------|
| scanner_session table | ✅ | ✅ EXISTS |
| bcrypt PIN auth | ✅ | ✅ EXISTS (6-digit, gen_salt('bf')) |
| Session binding to gathering | ✅ | ✅ EXISTS (gathering_id FK) |
| check_in_ticket RPC | ✅ | ✅ EXISTS |
| FOR UPDATE row locking | ✅ | ✅ EXISTS |
| TicketCheckedIn event | ✅ | ✅ EXISTS |
| AttendanceSeedRecord event | ✅ | ✅ EXISTS |

### What Does NOT Exist

| Component | Bible Spec | Current State | Gap |
|-----------|------------|---------------|-----|
| gate_id binding | Ch 6: "bound to... gate_id" | ❌ NONE | No gate awareness |
| time_window binding | Ch 6: "time window" | ❌ NONE | Session has no time bounds |
| JWT session token | Ch 6: "signed JWT (RS256)" | ❌ PIN only | No JWT |
| Bloom filter manifest | Ch 8: "1,000 attendees ≈ 2KB" | ❌ NONE | No offline data |
| SHA-256 hash set | Ch 8: "external tickets" | ❌ NONE | No offline data |
| Offline scan queue | Ch 8: "encrypted on-device DB" | ❌ NONE | No queue |
| Sync on reconnect | Ch 8: "sync on reconnect" | ❌ NONE | No sync |
| Capacity snapshot | Ch 8: "last known count" | ❌ NONE | No offline capacity |
| Staff hierarchy | Ch 8: "organiser → supervisor → gate_operator" | ❌ NONE | No roles |
| Supervisor override | Ch 8: "(override)" | ❌ NONE | No override |
| Heartbeat | Ch 8: "every 30s" | ❌ NONE | No heartbeat |
| Role suspension | Ch 8: "suspended roles lock" | ❌ NONE | No suspension |

---

## 3 · Gap Analysis by Component

### 3A — Manifest Download

**Bible Specification:**
The scanner downloads a manifest before the event containing:
- Bloom filter of valid Zuka bucket tokens (~2KB for 1000 attendees)
- SHA-256 hash set for external tickets (exact match required)
- Current capacity count

**Current State:** NONE.

**What's needed:**

```sql
-- New table: scanner_manifest
CREATE TABLE scanner_manifest (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    gathering_id    UUID NOT NULL REFERENCES gathering(id),
    scanner_session_id UUID REFERENCES scanner_session(id),
    
    -- Bloom filter parameters
    bloom_filter    BYTEA,              -- Serialized Bloom filter
    bloom_n         INT,                -- Expected elements
    bloom_p         NUMERIC(5,4),       -- False positive rate (0.001 = 0.1%)
    bloom_k         INT,                -- Number of hash functions
    
    -- Hash set for non-Zuka tickets (if any)
    ticket_hashes   TEXT[],             -- SHA-256 hashes
    
    -- Capacity snapshot
    capacity_snapshot INT,
    admitted_count    INT DEFAULT 0,
    
    -- Temporal
    generated_at    TIMESTAMPTZ DEFAULT now(),
    valid_until     TIMESTAMPTZ,
    
    CONSTRAINT scanner_manifest_gathering_session_unique 
        UNIQUE (gathering_id, scanner_session_id)
);

-- New RPC: generate_scanner_manifest(gathering_id, scanner_session_id)
-- Called before the event, generates Bloom filter from valid tickets
```

**Bloom Filter Math (Vol 14 Ch 8 spec):**
- n = 1000 attendees
- p = 0.001 (0.1% false positive rate)
- m = -n × ln(p) / (ln(2)²) ≈ 14,378 bits ≈ 1,797 bytes ≈ **~2KB** ✓
- k = m/n × ln(2) ≈ 10 hash functions

### 3B — Offline Validation Logic

**Bible Specification:**
When offline, check the Bloom filter (Zuka tickets) or hash set (external).

**Current State:** check_in_ticket requires a live database connection.

**What's needed:**

The offline validation happens **client-side** (Flutter scanner app), not in
the database. The database provides:
1. `generate_scanner_manifest()` — creates the Bloom filter
2. `download_scanner_manifest()` — returns the manifest for caching
3. `sync_offline_scans()` — processes queued scans on reconnect

```sql
-- New RPC: download_scanner_manifest(scanner_session_id)
-- Returns the manifest for the scanner app to cache locally
CREATE FUNCTION download_scanner_manifest(p_session_id UUID)
RETURNS TABLE (
    bloom_filter    BYTEA,
    bloom_k         INT,
    ticket_hashes   TEXT[],
    capacity_snapshot INT,
    admitted_count  INT,
    valid_until     TIMESTAMPTZ
) ...

-- New RPC: sync_offline_scans(scans JSONB)
-- Processes an array of offline scans: [{qr_token, scanned_at, local_result}, ...]
-- For each scan:
--   1. Verify the ticket exists and was ISSUED at scan time
--   2. If already CHECKED_IN (by another scanner), log as conflict
--   3. If still ISSUED, transition to CHECKED_IN with offline provenance
--   4. Return reconciliation results
```

### 3C — Offline Scan Queue

**Bible Specification:**
> "Offline scans queue in an encrypted on-device DB, sync on reconnect."

**Current State:** NONE.

**What's needed:**

This is primarily **client-side** (Flutter):
1. Detect connectivity loss (Supabase Realtime disconnect or RPC timeout)
2. Switch to offline mode
3. Validate against cached manifest (Bloom filter)
4. Queue scans locally (SQLite, encrypted)
5. On reconnect, call `sync_offline_scans()`

**Database support:**

```sql
-- New table: offline_scan_log (for audit/reconciliation)
CREATE TABLE offline_scan_log (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    scanner_session_id  UUID NOT NULL REFERENCES scanner_session(id),
    qr_token            TEXT NOT NULL,  -- The scanned token
    scanned_at          TIMESTAMPTZ NOT NULL,
    local_result        TEXT NOT NULL,  -- ADMITTED, DENIED, UNKNOWN
    synced_at           TIMESTAMPTZ,
    server_result       TEXT,           -- CONFIRMED, CONFLICT, INVALID
    conflict_details    JSONB,
    
    created_at          TIMESTAMPTZ DEFAULT now()
);

-- Index for sync processing
CREATE INDEX offline_scan_log_session_synced_idx 
    ON offline_scan_log (scanner_session_id, synced_at);
```

### 3D — Capacity Overrun Handling

**Bible Specification:**
> "Capacity overruns are tolerated over false denials — deliberate trade-off."

**Current State:** Online mode enforces capacity via `gathering_tier.tickets_sold`.

**Offline behavior needed:**
- Scanner tracks local admission count against cached capacity
- If local_count > capacity_snapshot, **still admit** (warn, don't block)
- On sync, reconcile actual count with sold tickets
- Surface overruns to organiser dashboard, don't auto-revoke (ADR-014)

**This is a POLICY decision, not a code gap.** The Bible explicitly says
"tolerated over false denials." The implementation must honor this.

### 3E — Staff Hierarchy

**Bible Specification:**
```
Staff hierarchy: organiser → supervisor (override) → gate_operator (no override).
Gate operators authenticate via 6-digit SMS PIN — no Zuka account needed.
```

**Current State:**
- scanner_session.operator_person_id → person.id (must be authenticated organiser)
- No supervisor role
- No override capability

**What's needed:**

```sql
-- Add role to scanner_session
ALTER TABLE scanner_session
    ADD COLUMN operator_role TEXT NOT NULL DEFAULT 'gate_operator'
    CHECK (operator_role IN ('organiser', 'supervisor', 'gate_operator'));

-- New RPC: supervisor_override(scanner_session_id, qr_token, override_reason)
-- Only callable by sessions with operator_role IN ('organiser', 'supervisor')
-- Allows forcing admission for edge cases (e.g., known VIP, system error)
-- Emits TicketCheckedIn with override provenance
```

### 3F — Gate and Time Binding

**Bible Specification (Vol 14 Ch 6):**
> "bound at creation to a specific event_id, gate_id, and time window"

**Current State:**
- gathering_id: ✅ EXISTS
- gate_id: ❌ NONE
- time_window: expires_at column exists but nullable, no start time

**What's needed:**

```sql
ALTER TABLE scanner_session
    ADD COLUMN gate_id TEXT,  -- e.g., "GATE-A", "VIP-ENTRANCE"
    ADD COLUMN valid_from TIMESTAMPTZ,
    ADD COLUMN valid_until TIMESTAMPTZ;  -- already exists as expires_at, rename for clarity

-- check_in_ticket must verify:
-- 1. now() BETWEEN session.valid_from AND session.valid_until
-- 2. (gate_id check is informational, not a hard block — attendee can enter any gate)
```

### 3G — Heartbeat and Role Suspension

**Bible Specification:**
> "Heartbeat every 30s; suspended roles lock on next heartbeat."

**Current State:** NONE.

**What's needed:**

```sql
ALTER TABLE scanner_session
    ADD COLUMN last_heartbeat TIMESTAMPTZ,
    ADD COLUMN is_suspended BOOLEAN NOT NULL DEFAULT false;

-- New RPC: scanner_heartbeat(scanner_session_id)
-- Updates last_heartbeat, returns current is_suspended status
-- If is_suspended = true, scanner must lock immediately

-- pg_cron job: check for sessions where
-- last_heartbeat < now() - interval '60 seconds' AND is_active = true
-- Mark as stale (different from suspended — stale means lost contact)
```

### 3H — Session JWT (vs PIN)

**Bible Specification (Vol 14 Ch 6):**
> "signed JWT (RS256, short-lived)"

**Current State:** 6-digit PIN only.

**Gap Assessment:**

The current PIN-based approach is an **MVP simplification**, not a security
failure. The PIN provides:
- Authentication (bcrypt, verified server-side)
- Session binding (PIN → session → gathering_id)
- Contextual-blind (can't probe other gatherings)

What PIN lacks vs JWT:
- Cryptographic non-repudiation (RS256 signature)
- Client-verifiable expiry (JWT exp claim)
- Gate/time binding in the token itself

**Recommendation:** PIN is acceptable for MVP. Add JWT for:
- Multi-gate events (token carries gate claim)
- Offline validation (JWT can be verified without DB)
- Audit (signed token proves which session admitted)

**Implementation order:**
1. Phase 1 (MVP): Keep PIN, add gate_id/time columns to session table
2. Phase 2 (Scale): Add JWT generation, keep PIN as fallback
3. Phase 3 (Enterprise): JWT-only for large venues

---

## 4 · Implementation Roadmap

### Phase 1: Offline Foundation (CRITICAL — pre-production)

**Session: S012-offline-scanner-foundation**

| Item | Description | Complexity |
|------|-------------|------------|
| scanner_manifest table | Bloom filter storage, capacity snapshot | Medium |
| generate_scanner_manifest() | Build Bloom filter from valid tickets | High |
| download_scanner_manifest() | Return manifest for client caching | Low |
| offline_scan_log table | Audit trail for offline scans | Low |
| sync_offline_scans() | Reconcile queued scans on reconnect | High |

**Estimated effort:** 1 full session

### Phase 2: Client Implementation (Flutter)

**Not a backend session — Flutter work**

| Item | Description |
|------|-------------|
| Connectivity detection | Monitor Supabase Realtime / RPC timeouts |
| Manifest caching | Download and store locally (encrypted SQLite) |
| Bloom filter validation | Implement Bloom filter check in Dart |
| Offline scan queue | Store scans locally, sync on reconnect |
| UI states | Offline indicator, sync progress, conflict display |

**Estimated effort:** 2-3 Flutter sessions

### Phase 3: Gate and Role Enhancement

**Session: S013-scanner-roles-gates**

| Item | Description | Complexity |
|------|-------------|------------|
| gate_id column | Add to scanner_session | Low |
| valid_from/valid_until | Time-bound sessions | Low |
| operator_role column | organiser/supervisor/gate_operator | Low |
| supervisor_override() | Force admission RPC | Medium |
| heartbeat mechanism | last_heartbeat column, scanner_heartbeat() | Medium |
| pg_cron stale detection | Mark inactive sessions | Low |

**Estimated effort:** 0.5 session

### Phase 4: JWT Enhancement (Post-MVP)

**Session: S0XX-scanner-jwt**

| Item | Description | Complexity |
|------|-------------|------------|
| RS256 key management | Generate/store signing keys | Medium |
| JWT generation | Issue JWT on session creation | Medium |
| JWT validation | Verify in check_in_ticket (optional path) | Medium |
| Offline JWT verification | Client-side signature check | High (Flutter) |

**Estimated effort:** 1 session (backend) + Flutter work

---

## 5 · Kampala Connectivity Reality Check

### Network Conditions

| Scenario | Frequency | Impact Without Offline |
|----------|-----------|------------------------|
| MTN/Airtel congestion at peak hours | Daily, 6-9 PM | Scans fail, queues build |
| Venue WiFi overload (100+ devices) | Every large event | Same as above |
| Power outage affecting cell tower | Weekly in some areas | Total scanner failure |
| Venue in network dead zone | Some venues | Permanent offline mode needed |
| Rain interference (microwave backhaul) | Seasonal | Intermittent failures |

### Failure Modes Without Offline

1. **Total failure:** Scanner shows "Network Error," attendee cannot enter
2. **Timeout:** Scan takes 30+ seconds, queue backs up
3. **Partial failure:** Some scans succeed, some fail (inconsistent experience)
4. **Race condition:** Two scanners, one online, one offline-but-not-aware — duplicate scans

### Business Impact

- **First event failure:** Reputation damage, refund demands
- **Word of mouth:** "ZUKA doesn't work when the network is bad"
- **Organiser trust:** "We can't rely on this for our venue"

---

## 6 · Recommendations Matrix

| # | Finding | Severity | Current | Bible Spec | Fix | Phase |
|---|---------|----------|---------|------------|-----|-------|
| O1 | No offline manifest | **CRITICAL** | None | Bloom filter + hash set | scanner_manifest table + generate RPC | 1 |
| O2 | No offline scan queue | **CRITICAL** | None | Encrypted on-device DB | offline_scan_log + sync_offline_scans | 1 |
| O3 | No gate binding | MEDIUM | None | gate_id in session | Add column to scanner_session | 3 |
| O4 | No time binding | MEDIUM | expires_at only | valid_from + valid_until | Add columns | 3 |
| O5 | No staff hierarchy | MEDIUM | None | 3 roles with override | operator_role column + override RPC | 3 |
| O6 | No heartbeat | LOW | None | 30s heartbeat | last_heartbeat + pg_cron | 3 |
| O7 | PIN vs JWT | LOW | PIN only | RS256 JWT | Keep PIN for MVP, add JWT at scale | 4 |
| O8 | No supervisor override | MEDIUM | None | Supervisor can force admit | supervisor_override() RPC | 3 |

---

## 7 · Bloom Filter Technical Specification

### Parameters (matching Vol 14 Ch 8)

```
n = expected elements (tickets)
p = false positive probability (0.001 = 0.1%)
m = bit array size = -n × ln(p) / (ln(2)²)
k = number of hash functions = (m/n) × ln(2)
```

### Size Calculations

| Attendees (n) | False Positive (p) | Bits (m) | Bytes | Hash Functions (k) |
|---------------|-------------------|----------|-------|-------------------|
| 100 | 0.001 | 1,438 | 180 | 10 |
| 500 | 0.001 | 7,189 | 899 | 10 |
| 1,000 | 0.001 | 14,378 | **1,797** | 10 |
| 5,000 | 0.001 | 71,888 | 8,986 | 10 |
| 10,000 | 0.001 | 143,776 | 17,972 | 10 |

### Hash Functions

Use double hashing with MurmurHash3:
```
h1 = murmur3(token)
h2 = murmur3(token || salt)
For i in 0..k-1:
    bit_position = (h1 + i × h2) mod m
```

### PostgreSQL Implementation

```sql
-- Extension needed
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Generate Bloom filter for a gathering's tickets
CREATE FUNCTION generate_bloom_filter(
    p_gathering_id UUID,
    p_expected_n INT DEFAULT 1000,
    p_false_positive NUMERIC DEFAULT 0.001
) RETURNS TABLE (
    bloom_filter BYTEA,
    bloom_m INT,
    bloom_k INT,
    actual_n INT
) AS $$
DECLARE
    v_m INT;
    v_k INT;
    v_filter BIT VARYING;
    v_n INT;
    v_token RECORD;
BEGIN
    -- Calculate parameters
    v_m := CEIL(-p_expected_n * LN(p_false_positive) / (LN(2) ^ 2));
    v_k := CEIL((v_m::NUMERIC / p_expected_n) * LN(2));
    v_filter := repeat('0', v_m)::BIT VARYING;
    
    -- Add each valid ticket's qr_token to the filter
    FOR v_token IN
        SELECT t.qr_token::TEXT AS token
          FROM ticket t
         WHERE t.gathering_id = p_gathering_id
           AND t.status = 'ISSUED'
    LOOP
        -- Set k bits using double hashing
        FOR i IN 0..v_k-1 LOOP
            v_filter := set_bit(
                v_filter,
                ABS(hashtext(v_token.token || i::TEXT)) % v_m,
                1
            );
        END LOOP;
        v_n := v_n + 1;
    END LOOP;
    
    RETURN QUERY SELECT 
        v_filter::BYTEA,
        v_m,
        v_k,
        COALESCE(v_n, 0);
END;
$$ LANGUAGE plpgsql STABLE;
```

---

## 8 · Sync Conflict Resolution

### Conflict Scenarios

| Scenario | Resolution |
|----------|------------|
| Offline scan, ticket already CHECKED_IN online | Log as conflict, already admitted |
| Offline scan, ticket now EXPIRED | Log as conflict, investigate |
| Offline scan, ticket now REFUNDED | Log as conflict, investigate |
| Two offline scans for same ticket | First wins, second is duplicate |
| Offline admit, capacity exceeded | Admit anyway (Bible: "tolerated over denial") |

### Resolution Strategy

```sql
CREATE TYPE sync_result AS ENUM (
    'CONFIRMED',      -- Offline scan confirmed, ticket transitioned
    'ALREADY_IN',     -- Ticket was already checked in (by another scan)
    'DUPLICATE',      -- Same token scanned twice offline
    'INVALID_STATE',  -- Ticket not in ISSUED state at sync time
    'TOKEN_NOT_FOUND' -- QR token doesn't exist (possible fraud)
);

CREATE FUNCTION sync_offline_scans(
    p_session_id UUID,
    p_scans JSONB  -- [{qr_token, scanned_at, local_result}, ...]
) RETURNS TABLE (
    qr_token TEXT,
    result sync_result,
    details JSONB
) ...
```

---

## 9 · Priority Order for Implementation

### CRITICAL (before first real event)

1. **O1 + O2: Manifest + Queue** — Core offline capability
   - Without this, network failure = event failure
   - Estimated: 1 full backend session + Flutter work

### HIGH (before multi-gate events)

2. **O3 + O4: Gate and Time Binding**
   - Required when an event has multiple entry points
   - Required for time-limited sessions (shift changes)

3. **O5 + O8: Staff Hierarchy + Override**
   - Required when organisers delegate to gate staff
   - Required for handling edge cases (VIP, system error)

### MEDIUM (before scale)

4. **O6: Heartbeat**
   - Nice-to-have for session lifecycle management
   - Helps identify abandoned/stale sessions

### LOW (post-MVP)

5. **O7: JWT Enhancement**
   - PIN works for MVP
   - JWT adds cryptographic non-repudiation

---

## 10 · Session Prompt Recommendations

### Recommended: Dedicated S012-offline-scanner Session

**Before S011 (vendor marketplace)?** No — vendor marketplace doesn't touch
the scanner. But before the **first real event with real attendees**.

**Scope:**
1. scanner_manifest table
2. generate_scanner_manifest() RPC
3. download_scanner_manifest() RPC
4. offline_scan_log table
5. sync_offline_scans() RPC
6. Tests proving the Bloom filter math is correct

**Does NOT include:**
- Flutter implementation (separate session)
- JWT (Phase 4)
- Gate/role enhancements (Phase 3)

**Prerequisite:** QR rotation fix (Finding C2) should land first, so the
manifest contains post-rotation tokens, not stale ones.

---

> Scanner Pro is the difference between "ZUKA works" and "ZUKA failed at our
> first event." Kampala's network reality demands offline capability before
> any real user scans a real ticket at a real venue.
