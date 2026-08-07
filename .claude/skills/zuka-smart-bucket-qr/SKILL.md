---
name: zuka-smart-bucket-qr
description: >
  Use for ZUKA's entry mechanic — Smart Bucket, QR tokens and rotation, device
  credentials and signature verification, and the check-in path. Carries the
  hardest caching rule in the codebase (check_in_ticket is never cached at any
  layer — a cached "valid" is a ticket-cloning attack), the ADR-036 Ed25519
  decision and its unmet build gate, and the security posture that makes this
  a guard-gated domain. Triggers: "QR", "check in", "scan", "smart bucket",
  "device credential", "signature", "rotation", "entry", "door".
---

# ZUKA Smart Bucket & QR

**Authority:** Vol 14 Ch 5–7 (Smart Bucket entry mechanic) · **ADR-021**
(caching) · **ADR-023 + Addendum A** (offline manifest, FROZEN) · **ADR-036**
(device-signature verification) · ADR-015.
**Gate:** `guard`. **`zuka-security` LEADS this domain** — not assists. Do not
ship an entry-path change without it.

## The rule that has no exceptions

**`check_in_ticket` is NEVER cached — at any layer.** Not at the edge, not in
Redis, not in-process, not "just the negative results."

ADR-021 gives this constitutional weight and names the failure for what it is:
**a cached "valid" response is a ticket-cloning attack.** Two attendees present
the same ticket, both are admitted, and the cache — not the attacker — did it.

This gets proposed regularly because it looks like good engineering. The most
recent instance ("Redis-first membership check with async database
write-behind") is rejected on the record at
`docs/superpowers/specs/2026-08-07-event-platform-braindump-adjudication-design.md`
§4.3. **Cite it rather than re-arguing.**

**ZUKA already solves the same problem, better.** ADR-023 Addendum A gives the
scanner a *signed offline manifest*. Door throughput is decoupled from database
load by **verifying a signature the device can check itself** — which is not a
cached authorisation decision. That distinction is the whole security argument.

## Real surface

`check_in_ticket` · `ensure_person_bucket` · `create_scanner_session` ·
`deactivate_scanner_session` · `generate_scanner_manifest` ·
`download_scanner_manifest`

For manifest internals, Bloom parameters, admit codes, and sync conflict
resolution see **`zuka-offline-sync`**.

## ADR-036 — device signature verification

**ACCEPTED 2026-07-23, Option C: pgsodium-native Ed25519, in-Postgres.** Chosen
over an Edge-Function shim. `zuka-security` re-reviewed and passed, having
live-verified `crypto_sign_verify_detached` against the RFC 8032 Ed25519 vector
(good→`t`, tampered→`f`) and confirmed the key-management surface is already
permission-fenced.

**One BUILD gate remains unmet** (an acceptance gate it is not): the Phase-B
session's first action must confirm `CREATE EXTENSION pgsodium` **and** the
verify primitive **on ZUKA's HOSTED Supabase**. On failure, fall back to Option
A. pgsodium 3.1.8 is *available but not installed* — do not assume it is there.

Adopting the extension is a stack change; that is why it has an ADR at all.

## Working rules

- **Rotation before manifest.** Generating a manifest before a QR rotation
  caches stale tokens. Order matters.
- **`SELECT *` on `gathering` errors** — the grant is column-scoped
  (Addendum A). Name your columns.
- **Fail closed.** An unverifiable credential, an expired session, or an
  unreachable signature check denies — it does not degrade to "allow".
  The one deliberate exception lives in offline sync: *capacity* overruns are
  tolerated over false denials. That is a capacity policy, never an
  authenticity one.
- **Flag, never act** (ADR-014). A suspicious scan surfaces to a human; the
  system does not revoke an admitted attendee.
- New SECURITY DEFINER RPCs need the four-grantee REVOKE — see
  `zuka-schema-contracts`.
