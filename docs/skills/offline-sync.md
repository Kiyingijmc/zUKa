# offline-sync — domain skill

> **Source of truth:** ZukaBibleV4 Vol 14 Ch 6-8 (Scanner Session, Matching
> Engine, Offline Capability). **Deep analysis:** `docs/fable-analysis/08_scanner_pro_deep_analysis.md`.
> **Build status (2026-07-03):** SPECIFIED, NOT YET BUILT. Fable Five findings
> O1-O2 rate offline capability **CRITICAL** — a production blocker for the
> first real Kampala event, not a nice-to-have.

---

## Why this exists

Kampala venues lose connectivity constantly — MTN/Airtel congestion at peak
hours (6-9 PM), WiFi overload with crowds, power outages affecting cell towers,
rain interference on microwave backhaul. Without offline capability the first
network hiccup means attendees cannot enter. Offline is a **first-class state**,
not a degraded fallback.

## The doctrine (Vol 14 Ch 8)

- **On connectivity loss, the scanner validates against a local cached manifest:**
  - Zuka buckets → **Bloom filter** (~2KB per 1,000 attendees, 0.1% false positive)
  - External tickets → **SHA-256 hash set** (exact match)
  - Capacity → last known count + local increment
- **Offline scans queue in an encrypted on-device DB, sync on reconnect.**
- **Capacity overruns are tolerated over false denials** — a deliberate trade-off.
  Admit-and-reconcile beats deny-at-the-gate. This is policy, not a bug.
- **Revocation stays human (ADR-014):** overruns surface to the organiser
  dashboard; the system never auto-revokes an admitted attendee.

## Bloom filter parameters (must match the spec)

```
n = expected tickets
p = false-positive rate = 0.001 (0.1%)
m = bit array = -n·ln(p)/(ln 2)²      # 1,000 → ~14,378 bits ≈ 1.8KB
k = hash functions = (m/n)·ln 2 ≈ 10
```
Buildable in Postgres natively (`BIT VARYING`, `set_bit`, `hashtext`) plus
`pgcrypto` (already in the stack for bcrypt) — **no new extension, no ADR needed**.

## What the database owns vs. the client

| Backend (Supabase RPCs) | Client (Flutter) |
|---|---|
| `generate_scanner_manifest()` — build Bloom filter from ISSUED tickets | detect connectivity loss (Realtime disconnect / RPC timeout) |
| `download_scanner_manifest()` — return manifest to cache | cache manifest in encrypted SQLite |
| `sync_offline_scans(scans jsonb)` — reconcile queued scans | run Bloom check locally, queue scans, show offline/sync UI |
| `offline_scan_log` table — audit + conflict trail | sync on reconnect, display conflicts |

## Sync conflict resolution

`CONFIRMED · ALREADY_IN · DUPLICATE · INVALID_STATE · TOKEN_NOT_FOUND`. First
offline scan wins; capacity-exceeded still admits (Bible: "tolerated over
denial"); `TOKEN_NOT_FOUND` is a possible-fraud signal to flag, never to act on
automatically.

## Session binding & staff (adjacent, Vol 14 Ch 6/8)

- A scanner session is **contextually blind** — bound to `gathering_id` today;
  spec also wants `gate_id` + time window (`valid_from`/`valid_until`) and,
  at scale, a signed RS256 JWT. MVP uses a bcrypt 6-digit PIN — acceptable, not
  a security failure (finding O7).
- **Staff hierarchy:** organiser → supervisor (override) → gate_operator (no
  override). Gate operators auth via 6-digit SMS PIN, no Zuka account needed.
- **Heartbeat every 30s;** suspended roles lock on next heartbeat.

## Build sequence (from the deep analysis)

1. **Phase 1 (CRITICAL, backend — proposed S012):** `scanner_manifest` +
   `generate/download_scanner_manifest()` + `offline_scan_log` +
   `sync_offline_scans()`. **Prerequisite:** QR rotation fix (finding C2) lands
   first, so the manifest holds post-rotation tokens, not stale ones.
2. **Phase 2 (Flutter):** connectivity detection, manifest cache, Dart Bloom
   check, offline queue, offline/sync UI.
3. **Phase 3 (S013):** `gate_id`, time-bound sessions, `operator_role` +
   `supervisor_override()`, heartbeat + stale detection.
4. **Phase 4 (post-MVP):** RS256 JWT for multi-gate / large venues.

## Guardrails

- Not before S011 (vendor marketplace doesn't touch the scanner) — but **before
  the first real event with real attendees.**
- Forward-only migrations; new `SECURITY DEFINER` RPCs need an explicit
  REVOKE/GRANT decision (Supabase auto-grants EXECUTE to anon/authenticated).
- Route through `zuka-backend` (build) + `zuka-security` (offline trust surface)
  + `zuka-tester` (prove the Bloom math). This is `offline_sync` domain →
  `careful` gate.
