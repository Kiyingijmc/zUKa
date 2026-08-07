---
name: zuka-offline-sync
description: >
  Use for ZUKA scanner offline capability — the cached manifest, Bloom
  pre-filter, admit codes, offline scan queue, sync conflict resolution,
  scanner sessions, and staff/gate hierarchy. Offline is a FIRST-CLASS state
  in Kampala venues, not a degraded fallback, and capacity overruns are
  deliberately tolerated over false denials. Triggers: "offline", "scanner",
  "manifest", "Bloom filter", "admit code", "sync", "check-in at the door",
  "connectivity loss", "gate operator".
---

# ZUKA Offline Sync

**Authority:** Vol 14 Ch 6–8 (Scanner Session, Matching Engine, Offline
Capability) · **ADR-023 + Addendum A (ACCEPTED 2026-07-28, FROZEN)**.
**Gate:** `careful`. Route `zuka-backend` (build) + `zuka-security` (this is a
trust surface) + `zuka-tester` (prove the Bloom math).

## Build status — read this before planning anything

**Backend is MERGED, not pending.** The older `docs/skills/offline-sync.md`
said "SPECIFIED, NOT YET BUILT" — that was stale and is superseded by this
file. What exists today:

- `supabase/migrations/20260703100001_scanner_manifest.sql` — the manifest
  table with Bloom fields and the conflict-verdict enum
- `generate_scanner_manifest` · `download_scanner_manifest` ·
  `sync_offline_scans` · `create_scanner_session` · `deactivate_scanner_session`
- **S090** merged the offline robustness backend; **ADR-023 Addendum A is
  ratified and frozen**
- Scanner **client** Phases 1–2 merged; later slices remain unbuilt

## Why offline is first-class

Kampala venues lose connectivity constantly — MTN/Airtel congestion at 6–9 PM,
WiFi overload with crowds, power cuts affecting towers, rain on microwave
backhaul. Without offline capability the first network hiccup means attendees
cannot enter. **Offline is a state, not a failure mode.**

## The two matching paths

**1 · Token path (ADR-023 §3, unchanged).** Bloom pre-filter over Zuka buckets
plus an exact `ticket_hashes[]` set for external tickets.

```
n = expected tickets
p = false-positive rate = 0.001
m = -n·ln(p)/(ln 2)²      # 1,000 tickets → ~14,378 bits ≈ 1.8 KB
k = (m/n)·ln 2 ≈ 10
```

Buildable natively (`BIT VARYING`, `set_bit`, `hashtext`) plus `pgcrypto` — no
new extension, no ADR. The client needs `bloom_m` and `bloom_k` to recompute bit
positions. A Bloom hit is a *maybe*; only the exact set is a yes.

**2 · Admit code path (Addendum A1, the human path).** 12 chars of Crockford
base32 (`0123456789ABCDEFGHJKMNPQRSTVWXYZ`), stored UPPERCASE, minted
server-side at the ISSUED transition, unique per gathering, dead after the
event. Display form `ZK-XXXX-XXXX-XXXX` is **client formatting only** — the
canonical stored form is the bare 12 chars.

Client normalisation before use: uppercase, map `O→0`, `I→1`, `L→1`, strip `-`
and whitespace. The KDF input is the normalised 12-char UPPERCASE string,
UTF-8. **Widened from the original 8-char/40-bit proposal by founder
ratification (2026-07-28, HIGH-2)** — do not "simplify" it back.

## Sync and conflict resolution

Offline scans queue in an encrypted on-device DB and sync on reconnect.
Verdicts: `CONFIRMED · ALREADY_IN · DUPLICATE · INVALID_STATE · TOKEN_NOT_FOUND`.

- **First offline scan wins.**
- Dedupe key for the sync-by-hash journal is `gathering + device + seq`.
- **Capacity overruns are TOLERATED over false denials.** Admit-and-reconcile
  beats deny-at-the-gate. This is policy, not a bug — do not "fix" it.
- Overruns surface to the organiser dashboard. **Revocation stays human
  (ADR-014)** — the system never auto-revokes an admitted attendee.
- `TOKEN_NOT_FOUND` is a possible-fraud signal to **flag**, never to act on.

## Sessions, staff, and the accepted risk

- A scanner session is bound to `gathering_id`, with bounded expiry. MVP auth
  is a bcrypt 6-digit PIN, throttled per session (S013).
- Staff hierarchy: organiser → supervisor (override) → gate_operator (no
  override). Gate operators authenticate by 6-digit SMS PIN and need no ZUKA
  account. Heartbeat every 30 s; suspended roles lock on next heartbeat.
- **Known and ACCEPTED (Addendum A4):** a manifest holder who also knows the
  session id and PIN can burn a listed ticket without the attendee present.
  Mitigations are the PIN throttle, row-gated `ticket` RLS (`ticket_select_own`
  — an fp is never queryable cross-Person), and session/code expiry. Accepted,
  not overlooked. Do not re-raise it as a new finding; do not widen it further.

## Traps

- `SELECT *` on `gathering` now **errors** — the grant is column-scoped
  (Addendum A). Name your columns.
- Manifest generation must run **after** any QR rotation, or it caches stale
  tokens.
- New SECURITY DEFINER RPCs need the four-grantee REVOKE — see
  `zuka-schema-contracts`.
