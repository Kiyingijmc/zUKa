# ZUKA — Maturity Roadmap Analysis (Fable Five)
# Date: 2026-07-02
# Authority: Vol 05 (DRL), Vol 07 (CRL), Vol 24 (Dormant Register)

---

## Phase 1 — Current (DRL 0-1, MVP Proven)

### What Exists (from 01_ground_truth_inventory.md)

**Schema (8 tables):**
- domain_events (append-only event store)
- person (identity, auth binding, DPPA consent)
- venue (geo, PostGIS)
- gathering (7-state lifecycle)
- ticket (13-state lifecycle, 7 implemented)
- trust_profile (6 dimensions, seeded at 0)
- scanner_session (bcrypt PIN)
- gathering_tier (pricing, capacity)

**Functions (15 RPCs):**
- Gathering: create, publish, go_live
- Discovery: discovery_feed, discovery_feed_nearby
- Tickets: initiate_ticket_purchase, confirm_ticket_payment, issue_ticket (bypass), check_in_ticket
- Tiers: create_tier
- Trust: seed_trust_profile
- Scanner: create_scanner_session
- Maintenance: expire_pending_tickets

**Edge Functions (2):**
- flutterwave-webhook
- initiate-flutterwave-payment

**Scheduled Jobs (1):**
- expire-pending-tickets (pg_cron, */5 * * * *)

### What Works

**MVP Proof 1: 60-second Go Live** ✅
- create_gathering() → publish_gathering() → go_live()
- GatheringWentLive event emitted
- is_discoverable = true

**MVP Proof 2: Zero-login discovery** ✅
- discovery_feed() + discovery_feed_nearby()
- Granted to anon
- No auth required

**MVP Proof 3: 3-tap ticket** ✅
- initiate_ticket_purchase() → Flutterwave → confirm_ticket_payment()
- Server-side pricing
- PAYMENT_PENDING → ISSUED

### Known Gaps (Phase 1 debts)

| Gap | Severity | Blocking |
|-----|----------|----------|
| QR token never rotates | HIGH | Security |
| No offline scanner mode | CRITICAL | Operations |
| Webhook field names unverified | MEDIUM | Production |
| ends_at nullable | HIGH | Vendor marketplace |
| No ENDED/CLOSED transitions | MEDIUM | Post-event lifecycle |
| DPPA erasure design | MEDIUM | Compliance |

---

## Phase 2 — Near-term (DRL 1-2, First Real Users)

### Prerequisites
1. Phase 1 gaps resolved (QR rotation, offline mode, webhook verification)
2. ends_at NOT NULL migration applied
3. Flutter application built (currently: ZERO client code exists)

### Trigger
First real user in Kampala booking a real ticket at a real venue.

### What Needs Building

**CRITICAL (blocks launch):**

| Item | Description | Session |
|------|-------------|---------|
| Flutter application | The entire client. Nothing exists. | Multiple dedicated sessions |
| QR rotation | Rotate on state changes, NULL on check-in | S011 or earlier |
| Offline scanner | Bloom filter + hash set + queue | Dedicated session |
| Webhook verification | Test against real Flutterwave sandbox | Pre-production |
| ends_at migration | NOT NULL + grace-window fields | S011 prerequisite |

**HIGH (blocks vendor marketplace):**

| Item | Description | Session |
|------|-------------|---------|
| Vendor marketplace Route A | Per DESIGN_Vendor_Marketplace.md | S011+ |
| vendor_company / vendor_team | Foundation tables | S011 Session A |
| ticket_type 'vendor' | CHECK constraint update | S011 Session B |
| check_in_ticket extension | Vendor activation | S011 Session B |

**MEDIUM (pre-scale):**

| Item | Description | Session |
|------|-------------|---------|
| ACTIVE transition | pg_cron for 24h-before-start | Lifecycle session |
| ENDED transition | pg_cron for post-ends_at | Lifecycle session |
| Test suite hardening | NOTICE-only → RAISE EXCEPTION | Test retrofit session |
| Two-session concurrency test | Advisory lock verification | Test harness session |

### Risk: Building Too Early
- Building Trust scoring before DRL 2 data → meaningless scores
- Building personalization before 3-5 check-ins/user → cold-start disaster
- Building fairness floor before 20+ gatherings → solving non-existent problem

---

## Phase 3 — Growth (DRL 2-3, Trust and Social)

### Prerequisites
1. Phase 2 complete (real users, real events, real check-ins)
2. Data volume: 100+ check-ins, 50+ unique persons, 20+ gatherings
3. At least 3-5 check-ins per median user

### Trigger
Enough real-world data to detect patterns.

### What Activates

**Trust OS Scoring:**
- trust_profile dimensions currently seeded at 0
- Vol 11 defines scoring algorithms per dimension
- Requires check-in history, payment history, social signals
- DRL 2 minimum

| Dimension | Data Source | DRL Required |
|-----------|-------------|--------------|
| Reliability | Check-in punctuality, no-shows | 2 |
| Authenticity | Verified identity level | 1 (built) |
| Professionalism | Organiser reviews (not built) | 2 |
| Safety | Incident reports (not built) | 2 |
| Consistency | Behavioral patterns | 2 |
| Community Standing | Social endorsements | 3 |

**Relationship Graph (Vol 09):**
- Not built: no relationship table
- Requires: gift flow, check-in co-occurrence, explicit connections
- DRL 2-3

**Fairness-of-Exposure Floor (Vol 15 Ch7):**
- Currently dormant (correctly)
- Trigger: ≥20 concurrent discoverable gatherings / ≥10 organisers
- Activates proportional exposure for long-tail organisers

**Personalized Discovery:**
- Currently: proximity + freshness only
- DRL 3: Add relevance (taste profile) + social (friends attending)
- Requires 3-5 check-ins per user

**Memory OS Consuming AttendanceSeedRecord:**
- AttendanceSeedRecord events are emitted by check_in_ticket
- Memory table not built
- DRL 2: Realize events into Memory entities

### Risk: Building Too Early
- Trust scores without data → meaningless numbers, false confidence
- Personalization without history → worse than no personalization
- Fairness floor at 5 gatherings → over-complication for no benefit

---

## Phase 4 — Scale (DRL 3+, East Africa)

### Prerequisites
1. Kampala proven (1000+ users, 100+ events, 50+ venues)
2. DRL 2 features stable
3. Infrastructure triggers hit (Vol 24 Dormant Register)

### Trigger
Specific metric milestones, not time-based:
- Query latency >100ms P95 → consider read replicas
- Queue depth >1000 → consider dedicated message broker
- Storage >100GB → consider object storage tier

### What Requires Scale Before Building

**AI Twin Architecture (Vol 17):**
- DRL 4+ (full behavioral data)
- Requires: years of user data, preference history, prediction capability
- **NOT MVP, NOT Phase 2, NOT Phase 3**

**Opportunity Infrastructure (Vol 19):**
- Requires: mature Trust OS, verified skills, employment history
- DRL 4+
- **Beyond entertainment MVP**

**Community OS Full Governance (Vol 12):**
- Community recognition (DRL 2)
- Community governance (DRL 3+)
- Federation (DRL 4+)

**Federation (Vol 24):**
- Multi-region deployment
- Data sovereignty compliance
- Inter-instance trust
- **Post Africa-wide scale**

### Dormant Capability Doctrine (Vol 24)

> "Capability ≠ activation. That the architecture CAN do something is not a reason to build it now."

The schema seeds many structures that won't activate for years:
- trust_profile dimensions → await real data
- pyramid_level → await scoring algorithm
- 13 ticket states → 7 implemented, 6 await product need
- domain_events → audit trail for future replay, not current use

---

## Maturity Map Summary

| Phase | DRL | Trigger | Key Deliverables |
|-------|-----|---------|------------------|
| **1 (Current)** | 0-1 | Built | 8 tables, 15 RPCs, 3 MVP proofs |
| **2 (Near-term)** | 1-2 | First real user | Flutter app, offline scanner, vendor marketplace Route A |
| **3 (Growth)** | 2-3 | 100+ check-ins, 3-5 per user | Trust scoring, relationship graph, personalized discovery |
| **4 (Scale)** | 3+ | Infrastructure triggers | AI Twin, Opportunity OS, federation |

### Per-Phase Requirements

**Phase 1 → Phase 2:**
- Prerequisite: QR rotation fixed, offline scanner built, Flutter app exists
- Trigger: Decision to launch with real users
- Risk if skipped: Security vulnerabilities, operational failures at first event

**Phase 2 → Phase 3:**
- Prerequisite: Real usage data (check-ins, purchases, social signals)
- Trigger: Statistical significance in user behavior patterns
- Risk if premature: Cold-start problems, meaningless scores, user distrust

**Phase 3 → Phase 4:**
- Prerequisite: Kampala market proven, regional expansion demand
- Trigger: Infrastructure metrics hit scale thresholds
- Risk if premature: Over-engineering, wasted resources, distraction from product-market fit

---

## Session Planning Implications

### Before S011 (Vendor Marketplace)
1. **QR rotation** — HIGH security finding, should be S011 or a dedicated pre-S011 session
2. **ends_at NOT NULL** — S011 prerequisite per design doc

### S011 (Vendor Marketplace Route A)
Per DESIGN_Vendor_Marketplace.md §7:
- Prerequisite: gathering.ends_at NOT NULL
- Session A: vendor_company, vendor_team tables
- Session B: ticket_type update, check_in_ticket extension
- Session C: commission_debt_ledger
- Sessions D-F: Organiser setup, menus, feed

### Post-S011 (before first real event)
1. **Offline scanner mode** — CRITICAL for Kampala
2. **Webhook field verification** — production blocker
3. **Flutter application** — the entire client

### Post-launch (Phase 2 → 3 transition)
1. **Trust scoring algorithms** — only when DRL 2 data exists
2. **Relationship graph** — only when social signals exist
3. **Fairness floor activation** — only when organiser diversity exists

---

> Maturity roadmap established. Build sequence is clear:
> Fix HIGH/CRITICAL gaps → S011 vendor foundation → Flutter app →
> Launch → Earn DRL 2 data → Phase 3 features.
> The city just came alive, but it can't run without a client app.
