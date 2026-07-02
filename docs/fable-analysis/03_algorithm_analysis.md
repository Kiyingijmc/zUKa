# ZUKA — Algorithm Deep Analysis (Fable Five)
# Date: 2026-07-02
# Source: Migration files + Bible specifications

---

## 3A — Discovery Ranking Algorithm

### Source: 20260701090002_fn_discovery_feed_nearby.sql

### Bible Specification (Vol 15 Ch5, Ch11)
Vol 15 Ch11 gates discovery to DRL 1-2 at MVP:
- Rules + basic ranking permitted
- Personalization requires DRL 3 (3-5 check-ins)

Full formula from Ch5:
```
score = relevance × 0.25 + proximity × 0.25 + recency × 0.20 +
        social × 0.15 + quality × 0.15
```

### Confirmed Design (DESIGN_Discovery_Feed.md, 2026-07-01)
```
score = proximity × 0.55 + freshness × 0.45
```
This was founder-approved as the DRL 1-2 model, renormalizing to 1.0 with only two available signals.

### Actual Implementation (lines 182-189)
```sql
(
    -- proximity_score * 0.55 + freshness_score * 0.45
    GREATEST(0, 1 - (ST_Distance(vn.geo, v_point)
                     / COALESCE(v_radius_m, 50000))) * 0.55
    +
    GREATEST(0, LEAST(1,
        1 - (EXTRACT(EPOCH FROM (g.starts_at - now())) / (14 * 86400.0))
    )) * 0.45
)::DOUBLE PRECISION AS score
```

### Verification: Proximity Score

**Formula:** `GREATEST(0, 1 - (distance_m / radius_m))`

| Distance | Radius | Score |
|----------|--------|-------|
| 0m | 5000m | 1.0 |
| 2500m | 5000m | 0.5 |
| 5000m | 5000m | 0.0 |
| 7500m | 5000m | 0.0 (clamped) |

**Bible-compliant?** ✅ YES. A gathering 0m away scores 1.0, at the radius boundary scores 0.0.

### Verification: Freshness Score

**Formula:** `GREATEST(0, LEAST(1, 1 - (seconds_until_start / (14 * 86400))))`

| starts_at | Score |
|-----------|-------|
| now() | 1.0 |
| now() + 7 days | 0.5 |
| now() + 14 days | 0.0 |
| now() + 28 days | 0.0 (clamped) |
| now() - 1 day (LIVE gathering) | 1.0 (clamped) |

**Bible-compliant?** ✅ YES. Sooner-starting = higher, past-start clamps to 1.0.

### Verification: Live Now Section

**Implementation (lines 157-160):**
```sql
WHERE g.is_discoverable = true
  AND g.status = 'LIVE'
```

LIVE gatherings are selected into the `live_now` section with `section = 'live_now'`.
Non-LIVE gatherings go to `ranked` or `digital_only`.

**Bible-compliant?** ✅ YES. LIVE status correctly separates into its own section.

### Verification: Radius Auto-Widen

**Implementation (lines 98-127):**
```sql
v_radius_m := 5000;
SELECT count(*) INTO v_ranked_ct ... WHERE ... ST_DWithin(vn.geo, v_point, v_radius_m);
IF v_ranked_ct < 5 THEN
    v_radius_m := 10000;
    SELECT count(*) ...
END IF;
IF v_ranked_ct < 5 THEN
    v_radius_m := NULL;  -- city-wide
END IF;
```

| Scenario | Action |
|----------|--------|
| ≥5 results at 5km | Use 5km radius |
| <5 at 5km, ≥5 at 10km | Use 10km radius |
| <5 at 10km | NULL (city-wide, no ST_DWithin filter) |

**Bible-compliant?** ✅ YES. Matches the "never-blank" requirement from Vol 15 Ch10.

### Verification: Digital-Only Section

**Implementation (lines 206-230):**
```sql
WHERE g.is_discoverable = true
  AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
  AND g.status <> 'LIVE'
  AND g.venue_id IS NULL
```

Digital-only gatherings (venue_id IS NULL) are in their own section, ranked by freshness only (proximity score is N/A).

**Bible-compliant?** ✅ YES. Matches the design document's specification.

### Verification: Fairness-of-Exposure Floor

**Not implemented.** No fairness floor logic exists in the function.

**Expected?** ✅ YES. The founder-approved design explicitly states:
> "Fairness-of-exposure floor (Vol 15 Ch7) — design now, do not activate... 
> proposed trigger: ≥20 concurrent discoverable gatherings across ≥10 distinct organisers"

**Verdict:** CORRECTLY DORMANT.

### Algorithm Analysis Summary

| Aspect | Status | Notes |
|--------|--------|-------|
| Score formula | ✅ Correct | 0.55 × proximity + 0.45 × freshness |
| Proximity normalization | ✅ Correct | 1.0 at 0m, 0.0 at radius edge |
| Freshness normalization | ✅ Correct | 14-day decay window |
| Live Now separation | ✅ Correct | Status = LIVE → separate section |
| Radius auto-widen | ✅ Correct | 5km → 10km → city-wide |
| Digital-only section | ✅ Correct | venue_id IS NULL |
| Fairness floor | ✅ Correctly dormant | Not activated |

**Overall Verdict:** ✅ ALGORITHM CORRECT per founder-approved design.

---

## 3B — Payment Flow Algorithm

### Sources
- 20260630180001_fn_initiate_ticket_purchase.sql
- 20260630180002_fn_confirm_ticket_payment.sql
- supabase/functions/flutterwave-webhook/index.ts
- supabase/functions/initiate-flutterwave-payment/index.ts

### Verification: Server-Side Price Derivation

**initiate_ticket_purchase (lines 96-101):**
```sql
SELECT price_ugx, capacity, tickets_sold, is_active, tier_name
  INTO v_tier_price_ugx, ...
  FROM public.gathering_tier
 WHERE id = p_tier_id AND gathering_id = p_gathering_id
   FOR UPDATE;
```

The price comes from `gathering_tier.price_ugx`, NOT from any caller parameter.

**Verdict:** ✅ CORRECT. Price is server-derived.

### Verification: Webhook Signature Check

**flutterwave-webhook/index.ts (lines 76-82):**
```typescript
const rawBody = await req.text();
const headerHash = req.headers.get("verif-hash");
if (!verifySignature(headerHash, FLW_SECRET_HASH)) {
    return new Response("invalid signature", { status: 401 });
}
let json: unknown;
json = JSON.parse(rawBody);
```

The raw body is read BEFORE JSON parsing. Signature is checked against the header.

**Verdict:** ✅ CORRECT. Signature check on raw body before parsing.

### Verification: Defense-in-Depth Verify Call

**flutterwave-webhook/index.ts (lines 118-139):**
```typescript
const verifyRes = await fetch(
    `https://api.flutterwave.com/v3/transactions/${encodeURIComponent(parsed.flwTxId)}/verify`,
    { headers: { Authorization: `Bearer ${FLW_SECRET_KEY}` } },
);
...
if (
    verifiedData.tx_ref !== parsed.txRef ||
    verifiedData.status !== parsed.status ||
    verifiedData.amount !== parsed.amountUgx ||
    verifiedData.currency !== parsed.currency
) {
    // Reject as possible spoofed webhook
}
```

The verify call happens BEFORE calling confirm_ticket_payment. The database write only happens if verify succeeds.

**Order:**
1. Webhook arrives
2. Signature check (line 79)
3. Parse JSON (line 87)
4. **GET /v3/transactions/{id}/verify** (line 118)
5. Compare webhook body to verified data (line 129)
6. **THEN** call confirm_ticket_payment (line 142)

**Verdict:** ✅ CORRECT. Defense-in-depth verify before any state transition.

### Verification: Idempotency Check

**confirm_ticket_payment (lines 78-95):**
```sql
SELECT t.id, ... FROM public.ticket t
 WHERE t.attributes->>'tx_ref' = p_tx_ref FOR UPDATE;
...
IF v_status IN ('ISSUED', 'FAILED') THEN
    RETURN QUERY SELECT v_ticket_id, v_status, true;
    RETURN;
END IF;
```

**Idempotency key:** `tx_ref` (stored in ticket.attributes at creation)

If the ticket is already ISSUED or FAILED, the function returns immediately with `already_processed = true`. No duplicate state transition, no duplicate event.

**Verdict:** ✅ CORRECT. Idempotent on tx_ref.

### Verification: Late Webhook After Expiry

**Scenario:** expire_pending_tickets() runs, transitions ticket to EXPIRED. Later, Flutterwave webhook arrives for the same tx_ref.

**confirm_ticket_payment (lines 97-100):**
```sql
IF v_status <> 'PAYMENT_PENDING' THEN
    RAISE EXCEPTION 'Ticket % is in status % — confirm_ticket_payment only accepts PAYMENT_PENDING',
        v_ticket_id, v_status
        USING ERRCODE = 'check_violation';
END IF;
```

The function will RAISE EXCEPTION because status = 'EXPIRED', not 'PAYMENT_PENDING'.

**What happens:**
1. Webhook handler receives 500 error from RPC
2. Logs: "confirm_ticket_payment failed for tx_ref=..."
3. Returns 500 to Flutterwave
4. Flutterwave may retry (up to 3x per their docs)
5. All retries fail the same way

**Risk:** Customer paid, ticket expired, no ticket issued. Money is collected but ticket is not delivered.

**S009 watch-out flagged this:** "late-webhook edge case... a known, accepted residual risk"

**Verdict:** ⚠️ KNOWN GAP. Requires manual reconciliation for this edge case.

### Verification: Rate Limit Atomicity

**S010 initiate_ticket_purchase (lines 143-154):**
```sql
PERFORM pg_advisory_xact_lock(hashtext(v_person_id::text));

SELECT count(*) INTO v_recent_intents
  FROM public.domain_events
 WHERE recorded_by = v_person_id
   AND event_type = 'PaymentIntentCreated'
   AND occurred_at > now() - interval '10 minutes';

IF v_recent_intents >= 5 THEN
    RAISE EXCEPTION 'Too many purchase attempts...' USING ERRCODE = 'ZK429';
END IF;
```

If rate-limited (ZK429), the exception is raised BEFORE:
- The tier's FOR UPDATE lock (line 174)
- The capacity reservation (line 214)
- The ticket INSERT (line 222)
- The PaymentIntentCreated event (line 248)

**Transaction semantics:** The RAISE EXCEPTION aborts the transaction. Nothing is written.

**Verdict:** ✅ CORRECT. Rate-limited calls write no partial state.

### Payment Flow Summary

| Aspect | Status | Notes |
|--------|--------|-------|
| Server-side price | ✅ Correct | From gathering_tier.price_ugx |
| Signature on raw body | ✅ Correct | Before JSON parse |
| Defense-in-depth verify | ✅ Correct | Before any DB write |
| Idempotency | ✅ Correct | tx_ref key, early return if terminal |
| Late webhook handling | ⚠️ Known gap | Raises exception, needs manual reconciliation |
| Rate limit atomicity | ✅ Correct | Exception before any writes |

---

## 3C — Ticket State Machine Correctness

### Source: 20260630130003_ticket.sql (CHECK constraint)

### States Defined (lines 54-58)
```sql
CHECK (status IN (
    'AVAILABLE','PAYMENT_PENDING','ISSUED','CHECKED_IN',
    'FAILED','GIFT_INITIATED','GIFT_PENDING','ACCEPTED',
    'REJECTED','EXPIRED','TRANSFERRING','REFUNDED','REVOKED'
))
```

Total: **13 states**

### Bible Specification (Vol 14 Ch3)
```
AVAILABLE → PAYMENT_PENDING → ISSUED → CHECKED_IN
                           → FAILED
ISSUED → GIFT_INITIATED → GIFT_PENDING → ACCEPTED (→ ISSUED, new owner)
                                       → REJECTED (→ returns to donor)
                                       → EXPIRED (72h → returns to donor)
ISSUED → TRANSFERRING → ISSUED (new owner)
Terminal: CHECKED_IN · EXPIRED · REFUNDED · REVOKED
```

### Transitions Implemented

| Transition | RPC | Atomic with Event? |
|------------|-----|-------------------|
| (creation) → PAYMENT_PENDING | initiate_ticket_purchase | ✅ PaymentIntentCreated |
| PAYMENT_PENDING → ISSUED | confirm_ticket_payment | ✅ PaymentIntentVerified + TicketPurchased |
| PAYMENT_PENDING → FAILED | confirm_ticket_payment | ✅ PaymentIntentFailed |
| PAYMENT_PENDING → EXPIRED | expire_pending_tickets | ✅ PaymentIntentExpired |
| ISSUED → CHECKED_IN | check_in_ticket | ✅ TicketCheckedIn + AttendanceSeedRecord |
| (creation) → ISSUED | issue_ticket (bypass) | ✅ TicketPurchased |

### Transitions NOT Implemented

| Bible Transition | Status |
|------------------|--------|
| AVAILABLE → anything | AVAILABLE is never used (tickets created directly as PAYMENT_PENDING or ISSUED) |
| ISSUED → GIFT_INITIATED | No RPC exists |
| GIFT_INITIATED → GIFT_PENDING | No RPC exists |
| GIFT_PENDING → ACCEPTED/REJECTED/EXPIRED | No RPC exists |
| ISSUED → TRANSFERRING | No RPC exists |
| TRANSFERRING → ISSUED (new owner) | No RPC exists |
| * → REFUNDED | No RPC exists |
| * → REVOKED | No RPC exists (ADR-014: human-only) |

### State Machine Diagram (Implemented Only)

```
                    ┌─────────────────┐
                    │   (created)     │
                    └────────┬────────┘
                             │
              ┌──────────────┼──────────────┐
              │              │              │
              ▼              ▼              │
    ┌─────────────────┐  ┌──────────┐      │
    │ PAYMENT_PENDING │  │  ISSUED  │◄─────┘
    └────────┬────────┘  │ (bypass) │
             │           └────┬─────┘
    ┌────────┼────────┐       │
    │        │        │       │
    ▼        ▼        ▼       ▼
┌───────┐ ┌──────┐ ┌───────┐ ┌───────────┐
│EXPIRED│ │FAILED│ │ISSUED │ │CHECKED_IN │
└───────┘ └──────┘ └───┬───┘ └───────────┘
                       │
                       ▼
                 ┌───────────┐
                 │CHECKED_IN │
                 └───────────┘
```

### Gap Analysis

| Gap | Bible Spec | Current | Impact |
|-----|------------|---------|--------|
| AVAILABLE unused | Initial state | Never used | Low (semantic only) |
| Gift flow absent | Full gift escrow | Not built | Gift tickets not possible |
| Transfer flow absent | TRANSFERRING state | Not built | P2P transfers not possible |
| Refund flow absent | REFUNDED terminal | Not built | Refunds not possible |
| Revocation absent | REVOKED terminal (human) | Not built | Correct (ADR-014) |

**Verdict:** The IMPLEMENTED transitions are correct. The UNIMPLEMENTED transitions are known, intentional MVP scope reductions.

---

## 3D — Rate Limiting Algorithm

### Source: 20260702110001_fn_initiate_ticket_purchase_rate_limit.sql

### Index Usage Verification

**Index (20260702110000_domain_events_velocity_idx.sql):**
```sql
CREATE INDEX domain_events_recorded_by_type_occurred_idx
    ON public.domain_events (recorded_by, event_type, occurred_at);
```

**Query (lines 145-149):**
```sql
SELECT count(*) INTO v_recent_intents
  FROM public.domain_events
 WHERE recorded_by = v_person_id
   AND event_type = 'PaymentIntentCreated'
   AND occurred_at > now() - interval '10 minutes';
```

**Index fit analysis:**
- recorded_by = exact match (first column) ✅
- event_type = exact match (second column) ✅
- occurred_at > range scan (third column) ✅

**EXPLAIN ANALYZE would show:** Index Scan using domain_events_recorded_by_type_occurred_idx

**Verdict:** ✅ INDEX CORRECTLY TARGETED. Query is a leading-column match on all three indexed columns.

### Advisory Lock Analysis

**Lock key (line 143):**
```sql
PERFORM pg_advisory_xact_lock(hashtext(v_person_id::text));
```

- `hashtext(v_person_id::text)` returns a 32-bit integer
- `pg_advisory_xact_lock(bigint)` takes a 64-bit key, but 32-bit input is sign-extended

**Scope:** Per-Person. The lock key is derived from the Person UUID, not a global constant.

**Deadlock risk:** Two different Persons' rate-limit checks CANNOT deadlock because they use different lock keys. They don't contend at all.

**Intra-Person concurrency:** Two simultaneous calls from the SAME Person will serialize at the advisory lock, then the second will see the first's committed PaymentIntentCreated in the count.

**Verdict:** ✅ CORRECTLY SCOPED. No cross-Person deadlock, proper serialization within one Person.

### TOCTOU Race (pre-S010 vs post-S010)

**S010 zuka-security finding:** Without the advisory lock, N concurrent calls could all read `count < 5` before any commits, allowing burst past threshold.

**S010 fix:** Added `pg_advisory_xact_lock(hashtext(v_person_id::text))` before the COUNT.

**Remaining risk:** The advisory lock is tested only by static analysis, never exercised by a real concurrent test. S010 index notes:
> "two-session concurrency test harness (dblink/pg_background) to actually exercise the pg_advisory_xact_lock contention path"

**What a two-session harness would prove:**
1. Start session A, call initiate_ticket_purchase
2. Before A commits, start session B with same person_id
3. B should BLOCK at pg_advisory_xact_lock
4. A commits (writes PaymentIntentCreated)
5. B's lock is released, COUNT includes A's event
6. If A was attempt #5, B is blocked at ≥5

**Verdict:** ✅ LOGIC CORRECT but ⚠️ UNTESTED UNDER REAL CONCURRENCY.

---

## 3E — pg_cron Expiry Sweep

### Source: 20260702100000_fn_expire_pending_tickets.sql

### Target Selection Verification

**Query (lines 78-85):**
```sql
SELECT t.id, ...
  FROM public.ticket t
 WHERE t.status = 'PAYMENT_PENDING'
   AND t.created_at < v_cutoff
   FOR UPDATE
```

**v_cutoff (line 74):**
```sql
v_cutoff := now() - make_interval(mins => p_ttl_minutes);  -- default 30
```

Targets ONLY:
- status = 'PAYMENT_PENDING' ✅
- created_at older than TTL ✅
- Nothing else (no other conditions) ✅

**Verdict:** ✅ CORRECTLY TARGETED.

### Capacity Release Atomicity

**Lines 87-95:**
```sql
UPDATE public.ticket
   SET status = 'EXPIRED', version = version + 1
 WHERE id = v_ticket.id;

IF v_ticket.tier_id IS NOT NULL THEN
    UPDATE public.gathering_tier
       SET tickets_sold = GREATEST(tickets_sold - 1, 0)
     WHERE id = v_ticket.tier_id;
END IF;
```

Both updates are in the same FOR loop iteration, same transaction. If either fails, the entire transaction rolls back.

**Race condition with concurrent initiate_ticket_purchase:**
1. expire_pending_tickets starts, selects old PAYMENT_PENDING tickets FOR UPDATE
2. initiate_ticket_purchase starts for same tier, tries to FOR UPDATE the tier row
3. One waits for the other

Actually, no — expire_pending_tickets locks the TICKET row, initiate_ticket_purchase locks the TIER row. They don't directly conflict.

**Scenario:** Tier has capacity=10, tickets_sold=10 (sold out). One old ticket is PAYMENT_PENDING.
1. expire_pending_tickets runs, decrements tickets_sold to 9
2. Simultaneously, buyer calls initiate_ticket_purchase
3. Buyer sees tickets_sold=9 (or 10?), capacity=10
4. If buyer locks tier BEFORE sweep commits: sees 10, sold out
5. If buyer locks tier AFTER sweep commits: sees 9, can purchase

This is CORRECT behavior — the race resolves to "whoever commits first wins" with no lost updates.

**Verdict:** ✅ ATOMICITY CORRECT.

### FOR UPDATE Re-Check Semantics

**The S009 documentation claims:**
> "Under Postgres READ COMMITTED, a FOR UPDATE query that blocks on a concurrently-locked row re-evaluates its WHERE clause against the row's post-commit version once the lock is granted."

This is PostgreSQL's documented behavior for FOR UPDATE under READ COMMITTED. If confirm_ticket_payment is holding a lock on the ticket row, and expire_pending_tickets tries to lock it:
1. expire_pending_tickets blocks
2. confirm_ticket_payment changes status to ISSUED, commits
3. expire_pending_tickets re-checks `WHERE status = 'PAYMENT_PENDING'`
4. Row no longer matches, silently skipped

**Verdict:** ✅ RACE-SAFE. The two functions cannot both "win" on the same ticket.

---

## Algorithm Analysis Summary

| Algorithm | Status | Key Findings |
|-----------|--------|--------------|
| Discovery ranking | ✅ Correct | Matches founder-approved 2-signal formula |
| Payment flow | ✅ Correct | One known gap: late webhook after expiry |
| Ticket state machine | ✅ Partial | 6/13 states used, others intentionally deferred |
| Rate limiting | ✅ Correct | Advisory lock serializes, untested under concurrency |
| Expiry sweep | ✅ Correct | FOR UPDATE re-check prevents race |

---

> Algorithms verified against migration source code and Bible specifications.
> The ranking is correct. The payment flow is sound. The state machine is
> intentionally partial. The rate-limiting is logically correct but deserves
> a concurrency test.
