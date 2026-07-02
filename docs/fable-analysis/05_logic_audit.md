# ZUKA — Logic and Business Rules Audit (Fable Five)
# Date: 2026-07-02
# Source: Migration files, Bible specifications, DPPA 2019

---

## 5A — Gathering Lifecycle Correctness

### Bible Specification (Vol 13 Ch5)
```
DRAFT → PUBLISHED → ACTIVE → LIVE → ENDED → CLOSED
                                  ↓
                             CANCELLED (from any state before ENDED)
```

7 states total.

### Current Implementation (20260630130002_gathering.sql:44-47)
```sql
CHECK (status IN (
    'DRAFT','PUBLISHED','ACTIVE','LIVE','ENDED','CLOSED','CANCELLED'
))
```

All 7 states are defined. ✅

### Transitions Implemented

| From | To | RPC | is_discoverable |
|------|----|-----|-----------------|
| (creation) | DRAFT | create_gathering | false |
| DRAFT | PUBLISHED | publish_gathering | → true |
| PUBLISHED | LIVE | go_live | unchanged |
| ACTIVE | LIVE | go_live | unchanged |

### Transitions NOT Implemented

| Transition | Status |
|------------|--------|
| PUBLISHED → ACTIVE | No RPC (time-based transition, Vol 13 Ch5 "24h before start") |
| LIVE → ENDED | No RPC |
| ENDED → CLOSED | No RPC |
| * → CANCELLED | No RPC |

### FINDING L1: No ACTIVE Transition
**Severity:** MEDIUM (missing feature)

Vol 13 Ch5 specifies ACTIVE = "within 24h of start; heightened discovery ranking". There is no RPC or pg_cron job that transitions PUBLISHED → ACTIVE.

**Impact:** Gatherings jump from PUBLISHED → LIVE without the ACTIVE phase.

**Recommendation:** Either:
1. Add a pg_cron job that transitions PUBLISHED → ACTIVE when `starts_at - now() < 24h`
2. Or: treat ACTIVE as a pseudo-state computed at query time

### FINDING L2: No ENDED/CLOSED Transitions
**Severity:** LOW (deferred feature)

Gatherings never transition to ENDED or CLOSED. They remain LIVE indefinitely.

**Impact:** No post-event lifecycle. affects Memory OS seeding, payout timing, etc.

**Recommendation:** Implement end_gathering() RPC or pg_cron job based on ends_at.

### FINDING L3: gathering.ends_at is NULLABLE
**Severity:** HIGH (blocks vendor marketplace)

The DESIGN_Vendor_Marketplace.md (§0) explicitly flags:
> "gathering.ends_at is NULLABLE today, not required... This blocks the grace-window / dynamic-disabling logic every vendor lifecycle transition depends on."

**Impact:** Vendor marketplace cannot be built until ends_at is NOT NULL.

**Recommendation:** Migration to add `NOT NULL` constraint on ends_at (with backfill strategy for existing rows). This is S011 prerequisite per the design doc.

### is_discoverable Transitions

| State | is_discoverable |
|-------|-----------------|
| DRAFT | false (set at creation) |
| PUBLISHED | true (set by publish_gathering) |
| LIVE | unchanged from PUBLISHED |
| ENDED | should be false (not implemented) |
| CLOSED | should be false (not implemented) |
| CANCELLED | should be false (not implemented) |

**FINDING L4:** Cancelled/ended gatherings remain discoverable

If a gathering is manually updated to CANCELLED (no RPC), is_discoverable stays true. The discovery_feed excludes them via `status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')`, so they don't appear, but the column is semantically wrong.

**Severity:** LOW. Correct behavior achieved via query filter, not column.

---

## 5B — Ticket Lifecycle Correctness

### Bible Specification (Vol 14 Ch3)
```
AVAILABLE → PAYMENT_PENDING → ISSUED → CHECKED_IN
                           → FAILED
ISSUED → GIFT_INITIATED → GIFT_PENDING → ACCEPTED → ISSUED (new owner)
                                       → REJECTED → ISSUED (donor)
                                       → EXPIRED → ISSUED (donor)
ISSUED → TRANSFERRING → ISSUED (new owner)
Terminal: CHECKED_IN · EXPIRED · REFUNDED · REVOKED
```

### Current Implementation (20260630130003_ticket.sql:54-58)
```sql
CHECK (status IN (
    'AVAILABLE','PAYMENT_PENDING','ISSUED','CHECKED_IN',
    'FAILED','GIFT_INITIATED','GIFT_PENDING','ACCEPTED',
    'REJECTED','EXPIRED','TRANSFERRING','REFUNDED','REVOKED'
))
```

All 13 states are defined. ✅

### State Machine Diagram

```
              ┌─────────────────────────────────────────┐
              │            Gift Flow (NOT BUILT)        │
              │ ┌──────────────────────────────────────┐│
              │ │ ISSUED → GIFT_INITIATED →            ││
              │ │   GIFT_PENDING → ACCEPTED/REJECTED/  ││
              │ │                  EXPIRED             ││
              │ └──────────────────────────────────────┘│
              └─────────────────────────────────────────┘
                                   ↑
                                   │ (not connected)
                                   │
    ┌──────────────────────────────┼──────────────────────────────┐
    │                              │                              │
    │                         ┌────┴─────┐                        │
    │                         │  ISSUED  │                        │
    │                         └────┬─────┘                        │
    │                              │                              │
    │            ┌─────────────────┼─────────────────┐            │
    │            │                 │                 │            │
    │            ▼                 │                 ▼            │
    │    ┌─────────────┐           │         ┌───────────┐        │
    │    │ CHECKED_IN  │           │         │TRANSFERRING│       │
    │    │  (terminal) │           │         │ (not built)│       │
    │    └─────────────┘           │         └───────────┘        │
    │                              │                              │
    ├──────────────────────────────┼──────────────────────────────┤
    │      Built (MVP)             │      Not Built               │
    └──────────────────────────────┴──────────────────────────────┘

    PAYMENT FLOW (BUILT):
    ┌─────────────────┐     ┌────────┐     ┌───────┐
    │ PAYMENT_PENDING │ ──► │ ISSUED │ ──► │CHECKED│
    │                 │     │        │     │  _IN  │
    └────────┬────────┘     └────────┘     └───────┘
             │
             ├──► FAILED
             │
             └──► EXPIRED (via pg_cron)
```

### Transitions with Domain Events

| Transition | RPC | Domain Event | Atomic? |
|------------|-----|--------------|---------|
| (new) → PAYMENT_PENDING | initiate_ticket_purchase | PaymentIntentCreated | ✅ |
| PAYMENT_PENDING → ISSUED | confirm_ticket_payment | PaymentIntentVerified + TicketPurchased | ✅ |
| PAYMENT_PENDING → FAILED | confirm_ticket_payment | PaymentIntentFailed | ✅ |
| PAYMENT_PENDING → EXPIRED | expire_pending_tickets | PaymentIntentExpired | ✅ |
| ISSUED → CHECKED_IN | check_in_ticket | TicketCheckedIn + AttendanceSeedRecord | ✅ |
| (new) → ISSUED | issue_ticket (bypass) | TicketPurchased | ✅ |

### Transitions NOT Implemented

| Bible Transition | Required For |
|------------------|--------------|
| ISSUED → GIFT_INITIATED | Gift tickets |
| GIFT_INITIATED → GIFT_PENDING | Gift escrow |
| GIFT_PENDING → ACCEPTED/REJECTED/EXPIRED | Gift resolution |
| ISSUED → TRANSFERRING → ISSUED | P2P transfer |
| * → REFUNDED | Refunds |
| * → REVOKED | Human revocation (ADR-014) |

**Verdict:** The IMPLEMENTED transitions are complete and correct. The UNIMPLEMENTED transitions are known scope exclusions.

---

## 5C — DRL Gate Verification

### Bible Specification (Vol 05)
```
manifestation_depth ≤ min(DRL_permits, BRL_built, CRL_earned)

DRL 0: Schemas only
DRL 1: Collection (FORBIDDEN: predictions, trust scoring)
DRL 2: Pattern detection
DRL 3: Confidence / explainable scoring
DRL 4: Automation
DRL 5: Intelligence
```

### Current DRL Level Assessment

**DRL 0-1:** Schema + basic collection. No predictions, no trust scoring.

| Feature | DRL Required | Current DRL | Status |
|---------|--------------|-------------|--------|
| Discovery feed (time-ordered) | 0 | 0 | ✅ Available |
| Discovery ranking (proximity + freshness) | 1-2 | 1 | ✅ Correctly gated |
| Personalized ranking (taste + social) | 3 | - | ✅ Not built |
| Trust scoring | 2+ | - | ✅ Not built |
| AI recommendations | 4+ | - | ✅ Not built |

### Feature Gate Verification

#### Discovery Ranking (discovery_feed_nearby)
**Current:** `score = proximity × 0.55 + freshness × 0.45`

Only uses:
- Proximity (venue distance from user) — observable, no ML
- Freshness (time until starts_at) — observable, no ML

**Does NOT use:**
- User taste profile
- Social graph connections
- Historical check-in patterns
- Trust signals

**DRL Verdict:** ✅ DRL 1-2 compliant. Rules-based ranking only.

#### Fairness-of-Exposure Floor (Vol 15 Ch7)
**Current:** Not implemented.

**Expected:** The design doc confirms this is intentionally dormant:
> "proposed trigger: ≥20 concurrent discoverable gatherings across ≥10 distinct organisers"

**DRL Verdict:** ✅ Correctly dormant. Would require DRL 2+ data to tune.

#### Trust Profile (trust_profile table)
**Current state:**
- Table exists with 6 dimensions
- All dimensions default to 0
- pyramid_level defaults to 1
- seed_trust_profile() creates rows but assigns no scores

**Does it score?** NO. The only modification is creating a default-0 profile.

**DRL Verdict:** ✅ DRL 0. Schema seeded, no scoring.

#### Personalized Discovery
**Current:** Not implemented.

**Evidence:** discovery_feed_nearby has no:
- User ID parameter
- Taste profile lookup
- Social graph query
- Check-in history correlation

**DRL Verdict:** ✅ Correctly absent. DRL 3+ feature.

---

## 5D — DPPA 2019 Compliance Gaps

### Consent Fields Audit

| Table | Personal Data | Consent Columns | Status |
|-------|---------------|-----------------|--------|
| person | phone_e164, email, display_name, avatar_url | consent_marketing, consent_data_processing | ✅ Present |
| ticket | owner_id (FK to person) | None (inherits from person) | ✅ FK-based |
| trust_profile | subject_id (FK to person) | None (inherits from person) | ✅ FK-based |
| scanner_session | operator_person_id (FK) | None | ✅ FK-based |
| domain_events | recorded_by (FK to person) | None | ⚠️ See below |
| venue | address_text, geo | None | ✅ Not personal data |
| gathering | title, description | None | ✅ Not personal data |
| gathering_tier | tier_name, price | None | ✅ Not personal data |

### FINDING D1: domain_events.recorded_by and DPPA Erasure

**The tension (S005 watch-out):**
- DPPA 2019: Data subjects have right to erasure
- ADR-015: Event store is append-only (no DELETE)

**Current state:**
- domain_events.recorded_by is a FK to person.id
- person.auth_user_id FK is ON DELETE SET NULL
- But domain_events.recorded_by FK is NOT ON DELETE CASCADE/SET NULL

**What happens on person deletion request:**
1. Person requests erasure
2. We want to delete person row
3. domain_events.recorded_by FK blocks deletion (RESTRICT by default)
4. Person cannot be deleted without violating FK

**Proposed pseudonymisation design:**

Option A: Soft-delete person + nullify identifiers
```sql
UPDATE person SET
    display_name = 'Deleted User',
    phone_e164 = NULL,
    email = NULL,
    avatar_url = NULL,
    auth_user_id = NULL
WHERE id = :erasure_request_id;
```
The person row remains (satisfies FK), but all PII is erased. Events retain structural integrity.

Option B: Redirect FK to a tombstone row
```sql
INSERT INTO person (id, display_name) VALUES ('00000000-0000-0000-0000-000000000000', 'Erased');
UPDATE domain_events SET recorded_by = '00000000-...' WHERE recorded_by = :erasure_request_id;
DELETE FROM person WHERE id = :erasure_request_id;
```
This requires an UPDATE on domain_events, violating ADR-015.

**Recommendation:** Option A (soft-delete pseudonymisation) preserves ADR-015 while satisfying DPPA right to erasure.

### FINDING D2: New PII Fields S006-S010

| Session | New PII | DPPA Coverage |
|---------|---------|---------------|
| S006 | scanner_session.operator_person_id | FK to person ✅ |
| S007 | ticket.attributes may contain tx_ref | Not personal (transaction ID) ✅ |
| S007 | Edge Function logs customer email/phone | DPPA flag in code ✅ |
| S008-S010 | None | N/A |

**No new PII gaps found in S006-S010.**

---

## 5E — Commission and NPS Act Posture

### Vendor Marketplace Design Check

The DESIGN_Vendor_Marketplace.md specifies two routes:

**Route A (paid events):**
- Vendor buys a vendor ticket (ticket_type = 'vendor')
- Commission baked into vendor ticket price
- Flows through existing Flutterwave rail

**Route B (free events):**
- Vendor pays a listing fee directly to ZUKA
- Uses Flutterwave PaymentIntent (same rail)

### Current Payment Infrastructure (S007)

| Component | Status | Compatible? |
|-----------|--------|-------------|
| Flutterwave v3 integration | Built | ✅ |
| PaymentIntent → ticket flow | Built | ✅ Route A can use this |
| gathering_tier pricing | Built | ✅ Vendor tier = higher price |
| ticket_type CHECK constraint | 7 values | ⚠️ Needs 'vendor' value |

### Gap Analysis

**For Route A to work:**
1. Add 'vendor' to ticket_type CHECK ❌ Not done
2. Add 'vendor_listing_fee' to provenance_origin CHECK ❌ Not done
3. Extend check_in_ticket for vendor activation ❌ Not done
4. Add vendor_company, vendor_team, vendor_presence tables ❌ Not done

**For Route B to work:**
All of Route A, plus:
5. Poster Acquisition Engine (AttendancePresence) ❌ External dependency

### NPS Act Compliance Check

**Question:** Will the vendor marketplace make ZUKA a payment aggregator?

**Route A:** NO. Vendor pays ZUKA for a vendor ticket (ZUKA is the seller). This is B2B service fee, not buyer→vendor intermediation.

**Route B:** NO. Vendor pays ZUKA a listing fee (ZUKA is the seller). Same as Route A.

**Vendor order money (Phase 2):** The design explicitly states:
> "Attendee-to-vendor order money is vendor-direct (MoMo, cash) and Zuka never touches it"

**Verdict:** ✅ VENDOR MARKETPLACE DESIGN IS NPS-COMPLIANT.

---

## Logic Audit Summary

| Area | Status | Key Findings |
|------|--------|--------------|
| Gathering lifecycle | ⚠️ Partial | Missing ACTIVE transition, ends_at nullable (blocks vendor) |
| Ticket lifecycle | ✅ Correct (MVP) | 6/13 states implemented, gift/transfer deferred |
| DRL gates | ✅ Compliant | No DRL 2+ features active |
| DPPA 2019 | ⚠️ One gap | Erasure design needed for domain_events FK |
| NPS Act / commission | ✅ Compliant | Vendor design doesn't make ZUKA an aggregator |

---

> Logic audit complete. The gathering lifecycle needs ends_at NOT NULL
> before vendor marketplace (confirmed prerequisite). The ticket state
> machine is intentionally partial. DRL gates are correctly enforced.
> DPPA erasure design is the one open compliance debt.
