# Fable Five Analysis — 2026-07-02

> **Model:** Claude Opus 4.5 (Fable Five)  
> **Purpose:** Deep audit of ZUKA architecture before vendor marketplace (S011)  
> **Authority:** These findings have the same standing as a Bible volume for session planning

---

## Documents Produced

| # | Document | Purpose |
|---|----------|---------|
| 01 | [Ground Truth Inventory](01_ground_truth_inventory.md) | What actually exists — 8 tables, 15 functions, verified from migrations |
| 02 | [QR Code Deep Analysis](02_qr_code_deep_analysis.md) | Crown jewel security surface — token structure, rotation, fraud vectors |
| 03 | [Algorithm Analysis](03_algorithm_analysis.md) | Discovery ranking, payment flow, state machines, rate limiting |
| 04 | [Security Audit](04_security_audit.md) | Privilege model, RLS, platform traps, money posture |
| 05 | [Logic Audit](05_logic_audit.md) | Gathering/ticket lifecycle, DRL gates, DPPA compliance |
| 06 | [Maturity Roadmap](06_maturity_roadmap.md) | Phase 1-4 capability map with triggers |
| 07 | [Patches and Improvements](07_patches_and_improvements.md) | Prioritized fix list with SQL and session assignments |
| 08 | [Scanner Pro Deep Analysis](08_scanner_pro_deep_analysis.md) | Offline capability — Bloom filter, sync, gate binding, staff hierarchy |

---

## Finding Summary

| Severity | Count | Key Items |
|----------|-------|-----------|
| **CRITICAL** | 1 | Offline scanner mode (Kampala operational reality) |
| **HIGH** | 2 | QR token rotation, webhook field verification |
| **MEDIUM** | 5 | ends_at nullable, REVOKE hygiene, late webhook, entropy, DPPA erasure |
| **LOW** | 6 | Smart Bucket, bcrypt cost, session binding, concurrency test, gift/transfer flows |

---

## Top 3 Immediate Actions Before S011

1. **QR Token Rotation** — Add `qr_token = gen_random_uuid()` on payment confirmation, `qr_token = NULL` on check-in. Security HIGH.

2. **gathering.ends_at NOT NULL** — Migration with backfill. Blocks vendor marketplace Session A.

3. **Webhook Field Verification** — Test against real Flutterwave sandbox before production traffic.

---

## Critical: Offline Scanner Before First Real Event

**Finding O1-O2 (CRITICAL):** Scanner Pro / offline capability is completely absent.
See [08_scanner_pro_deep_analysis.md](08_scanner_pro_deep_analysis.md) for full specification.

Kampala reality: MTN/Airtel congestion, venue WiFi overload, power outages.
Without offline mode, the first network hiccup = attendees cannot enter.

**Required before production:**
- scanner_manifest table (Bloom filter storage)
- generate_scanner_manifest() RPC
- sync_offline_scans() RPC
- Flutter offline mode implementation

---

## How to Use This Analysis

**For S011 Session:**
1. Read `07_patches_and_improvements.md` first
2. Apply the ends_at NOT NULL migration as the prerequisite
3. Include QR rotation fix in Session B (check_in_ticket extension)

**For Future Sessions:**
- Any session that contradicts these findings requires an explicit ADR explaining the deviation
- The maturity roadmap (06) governs feature activation timing
- DRL gates in the logic audit (05) must be respected

---

## Verification Note

This analysis was built from reading all 32 migration files in `/supabase/migrations/`. The database container was not running during analysis, so no live psql queries were executed. All findings are derived from the migration source code, which IS the ground truth of what exists.

---

> The city just came alive. Now it needs to run safely.
