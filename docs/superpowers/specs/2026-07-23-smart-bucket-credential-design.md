# Design — The Smart Bucket: per-person credential, inverted matching engine, holder UI

- **Date:** 2026-07-23
- **Status:** DRAFT design (design-space). NOT ratified into ZukaBibleV4. Feeds V4 via ADR.
- **Track:** Backend (Supabase) + Flutter client. `smart_bucket_qr` domain — `guard`-gated,
  **`zuka-security` leads** (writes the Participation ledger via `AttendanceSeedRecord`).
- **Authority:** Subordinate to ZukaBibleV4 Vol 14 (Ticketing/Commerce Ch 4–8). Reconciles with
  `docs/concepts/CONCEPT_Smart_Bucket_Reconciliation.md`, `CONCEPT_Scanner_Pro_Capability_Model.md`
  (§11 enforcement boundary — **BUILT** as `authorized_kinds`, S061/RS061), and
  `CONCEPT_Context_Fusion_Intent_Engine.md` (the Tier-1 jewel; the holder screen is its rule-based face).
- **Framing:** the founder chose **"A-spine, B-sketched"** — build the real per-person bucket
  (SB-1), sketch the operational-wallet extensions (SB-2/3/4) as the forward path.

---

## 1. Why this exists — the canon↔build gap

The Bible defines the Smart Bucket as a **per-person, persistent** QR (`ZUKA:BKT:v1:…`) with **no
relationship to any user identifier** (Vol 14 Ch 5). You raise your phone once; the *server* holds
the lock and matches the *bucket* to whatever valid ticket you hold for *this* gathering. Zero-tap,
lock-screen widget, "the user never searches their wallet."

**What is actually built is per-ticket, not per-person.** `check_in_ticket(p_qr_token)` does
`WHERE t.qr_token = p_qr_token` (`20260630170001_fn_check_in_ticket.sql:55`), nulls the token on
admit, keeps a one-way `redeemed_token_fp` (`20260703100000_qr_token_rotation.sql`). The offline
manifest is likewise per-ticket — its Bloom filter + exact-hash authority are built from
`t.qr_token` (`20260703100002_fn_scanner_manifest.sql:105`). And the holder UI **does not exist**:
`lib/features/tickets/ticket_detail_screen.dart` is a deliberate honest placeholder ("no token, no
QR" by reveal-discipline).

So the Smart Bucket *as canonically defined* is unbuilt at the identity and presentation layers.
The per-ticket QR plumbing (rotation, offline manifest, scanner session, `authorized_kinds`,
offline log, deactivate RPC) is solid and stays — it becomes the **internal authority** beneath a
new per-person credential layer. This design builds that layer.

## 2. Grounding — what already exists (and is reused, not rebuilt)

- **Scanner stack:** `scanner_session` (gathering + operator + pin_hash + optional expiry,
  `20260630170000`), `create_scanner_session`, `deactivate_scanner_session` (S070,
  `20260720120000`), staff/PIN model, S013 PIN-attempt throttle
  (`20260704100000_pin_throttle_primitive.sql`).
- **`authorized_kinds` (S061, `20260719160000`, hardened RS061):** the **context-isolation
  enforcement boundary is already built** — `text[] ⊆ ticket_type`, NULL=all at the main gate, a
  delegated sub-scanner carries an explicit array; WHERE-fold default-deny; kind-scoped manifest;
  immutable + audited; PIN-uniqueness-within-gathering precondition. **This is the seam every
  reveal-discipline claim rests on, and the bucket resolver inherits it verbatim.**
- **QR rotation:** state-change rotation (`20260703100000`), offline-safe, `redeemed_token_fp`
  fingerprint for online-checked-in recognition during offline sync.
- **Offline:** `scanner_manifest` (Bloom + exact-hash, `20260703100001`/`…100002`),
  `offline_scan_log_fp` (`20260704100001`), `sync_offline_scans`.
- **`person_device_token` (S049, `20260717110000`):** an FCM address book (per-device,
  DPPA-erasable) — **not** a bucket, but the device-binding idiom (owner-only RLS, definer-RPC
  writes, per-person cap) is the pattern the bucket's device binding follows.
- **NOT built:** any per-person bucket entity, the inverted matching engine, `seats_per_unit`
  check-in inheritance (authoring-only today, `20260721110000`), transfer/resale path, `bucket_item`.

---

## 3. Settled decisions (the brainstorm record)

### 3.1 Token & identity model — **bucket-on-top, per-person + device-bound**
- Add a **`person_bucket`** credential layer: a stable, opaque per-person **`bucket_id`** (UUID,
  never rotates, no relationship to any user identifier — canon holds). This is what the matching
  engine resolves and what the offline manifest is keyed on.
- The **presented QR** = `ZUKA:BKT:v1:[bucket_ref]:[nonce]:[HMAC(bucket_id, device, nonce, key)]`.
  The **nonce rotates**; `bucket_id` underneath does not. Device-bound HMAC so a screenshot replayed
  on another phone fails. **Net-new vs the concepts** — device binding is ours; `zuka-security`
  must bless it (see §7).
- Per-ticket `qr_token` **stays** as the internal authority + `redeemed_token_fp`. Bucket-replaces
  and permanent dual-present were rejected.

### 3.2 Rotation + the offline door — **split identity from presentation**
- **Rotation cadence:** state-change-only, **constant, identical for every bucket** (concept §8a).
  No risk-modulated cadence (would leak trust-state past RLS), no countdown, no next-rotation time,
  no manual refresh. Interval/TOTP rotation stays Phase-3, online-only (§8b) — never degrades the
  offline door. Rotation triggers: check-in, new-ticket ISSUED, gift-escrow in/out, revocation, and
  **transfer/resale (reserved — SB-4)**.
- **Online lane:** validate HMAC + device binding + **nonce freshness** (kills replay/pre-play) →
  resolve `bucket_id` → matching engine → check-in → rotate nonce.
- **Offline lane:** the scanner holds the HMAC verification key **inside the signed manifest**,
  decodes to the stable `bucket_id`, checks `bucket_id ∈ manifest`. **Rotation never breaks it** —
  `bucket_id` is stable. Offline cannot check nonce freshness — the *exact* time-shifted-screenshot
  tolerance Ch 8 already accepts (single-use dedup + capacity-overrun-over-false-denial).
- **Manifest re-key:** `generate_scanner_manifest` hashes `ticket.owner_id → person_bucket.bucket_id`
  instead of `qr_token`, **and remains kind-scoped** by `authorized_kinds` (Scanner Pro §11 rule 4 —
  two filters, not one; a `{vendor}` scanner must not carry all bucket_ids).

### 3.3 Matching engine — **oracle-aware from line one**
The inverted scan ("does this bucket hold a valid ticket for this event?") is a **read-before-consume**
— a pollable enumeration oracle (Scanner Pro §11). Today's per-ticket scan is enumeration-resistant
only because it is *destructive*. The bucket resolver must therefore:
1. **Throttle per session** on the S013 primitive (inherits the `gathering_id`-keyed blast radius
   until the Phase-3 `gate_id` re-key — §9 of Scanner Pro).
2. **Return one bit** — *admit-here / not-for-you* — **never the taxonomy**. Out-of-context ≡
   not-found, **same latency** (RS061-F1 timing discipline).
3. **Kind-scope in the `WHERE` clause** off the server-set session `authorized_kinds` (built).
- **Algorithm (extends Vol 14 Ch 7):** verify scanner JWT/PIN → verify window → verify HMAC + device
  + nonce freshness → resolve `bucket_id → person` → `SELECT valid ISSUED ticket WHERE
  gathering_id = session.gathering AND ticket_type = ANY(session.authorized_kinds)` → atomic
  check-in (null `qr_token`, write `redeemed_token_fp`, decrement capacity) + rotate nonce + log →
  GREEN (name/type/zone) · RED ("no ticket for this event", no detail) · AMBER (already in,
  gate+time, escalate). ≤400 ms envelope.
- **Multi-body:** **one admission per bucket per event** by default (re-scan = AMBER even if more are
  held). **Structured groups** admit N-in-one via `seats_per_unit` — wire the missing
  `ticket.seats_per_unit` inheritance + record `admits_count` + decrement capacity by N. **Loose
  multi-tickets** (one person holding 3 GA) must be **gifted/transferred** (Ch 9) so each body
  arrives with its own bucket — preserves one-bucket-one-body integrity, blocks the lend-my-phone
  abuse. **Supervisor multi-admit override deferred** (Phase-2 pressure valve).

### 3.4 Credential screen — **rule-based holder face of Context Fusion**
- **DRL-1: rule-based only**, hard signals (time · gathering phase · ticket status · venue geo ·
  your own upcoming ticket). No inference. **Never initiates.**
- The holder **never picks a ticket** — one bucket, one QR; the server disambiguates by the scanner
  session's event. "Also in your bucket" is **informational, never a selector**.
- **Primary-card states:** READY (rotating QR, auto max-brightness, cosmetic constant-rate shimmer
  only) · CHECKED-IN (dimmed check + time) · UPCOMING (**QR present but quieter** — decided) ·
  PENDING (the existing §7 PendingMeter, *not* a bucket QR) · EMPTY (**no prominent QR** — decided;
  a dead QR that returns RED is confusing).
- **FLAG_SECURE on** (decided — defense-in-depth; device-binding already defeats replay, so it costs
  nothing). Accessibility fallback = existing supervisor manual-lookup-by-name; NFC-tap is Phase-3.

### 3.5 Minimum-disclosure hardening (fold into SB-1)
The gate scanner currently receives a vendor's **exact outstanding UGX balance**
(`fn_check_in_ticket_vendor_branch.sql:299-302`). Return a **boolean/lock-reason** instead; keep the
figure on the vendor's authenticated console (`VendorPresenceBlocked` may retain it server-side).

---

## 4. SB-1 — the buildable spine (this spec's implementation target)

**Backend**
- **`person_bucket`** table: `(bucket_id UUID PK, person_id UNIQUE FK ON DELETE CASCADE, nonce,
  nonce_rotated_at, created_at)`. RLS owner-only SELECT (the `person_device_token` idiom); writes only
  via definer RPCs; `REVOKE ALL … FROM PUBLIC` then narrow GRANT (auto-grant trap). `bucket_id` is
  opaque and carries no PII → safe in the manifest.
- **Bucket provisioning:** idempotent, self-provisioned on first credential fetch (mirrors
  `register_person`/device-token provisioning). One bucket per Person, lifelong.
- **Presented-token RPC:** `get_bucket_credential()` returns the current `ZUKA:BKT:v1:…` string for
  the authenticated caller's own bucket, device-bound. SECURITY DEFINER, owner-only, REVOKE-hygiene
  verified via `has_function_privilege`.
- **Matching engine:** new resolver path in `check_in_ticket` (or a sibling `check_in_bucket`)
  implementing §3.3 — oracle-aware trio, HMAC/device/nonce verification, `bucket_id → person →
  ticket` with the `authorized_kinds` WHERE-fold. Emits `AttendanceSeedRecord` **only** on a scanned
  signed credential (never proximity — concept §8c). Reuses the S013 throttle.
- **Manifest re-key:** `generate_scanner_manifest` hashes `bucket_id` (via `owner_id`) instead of
  `qr_token`, embeds the HMAC verification key in the signed manifest, stays kind-scoped.
- **`seats_per_unit` check-in inheritance:** `ticket.seats_per_unit` set at issue; `admits_count`
  recorded; capacity decremented by N.
- **Vendor-balance → boolean** (§3.5).

**Flutter**
- Replace the `ticket_detail_screen` placeholder with the **credential screen** (§3.4 states),
  consuming `get_bucket_credential()` + a rule-based context resolver over `my_tickets`.
- Rotating-QR widget with cosmetic constant-rate shimmer, auto-brightness, FLAG_SECURE, **no**
  countdown/refresh affordance. Reuse the `qr_flutter` surface already present in
  `lib/features/scanner/scan_screen.dart` for rendering.

**Verification (inline, per the flutter_client gate):** `flutter analyze` + full `flutter test`;
pgTAP for the resolver (oracle non-pollability, one-bit-no-taxonomy, latency-identical denies,
kind-scope, HMAC/device/nonce, `AttendanceSeedRecord`-only-on-scan); s018-style concurrency proof for
the atomic check-in + capacity; manifest re-key clean-apply. `zuka-security` review before ship.

---

## 5. SB-2/3/4 — the forward path (sketched, not this spec)

- **SB-2 — Lock-Screen Widget** (fast-follow). **Android** App Widget/Glance renders a real
  scannable bucket QR (true zero-tap). **iOS 16+** WidgetKit lock-screen widgets are too small for a
  reliable QR → a **tap-to-reveal shortcut** (tap → Face ID → credential screen). Renders offline
  from locally-cached credential material; last-known nonce still validates offline on stable
  `bucket_id`. **Platform split accepted** (decided). flutter_client + zuka-security.
- **SB-3 — Extension 1: order tokens** (money-domain; `zuka-legal` + `zuka-security` session; gated
  on vendor ordering live). `bucket_item` as a **thin generalized index over existing domain rows**
  (`kind`, `scope=gathering_id`, `sub_type`, `provenance_ref`) — authoritative state stays in
  `ticket`/`vendor_order`; the bucket holds by reference. `authorized_kinds` widens `text[] ⊆
  ticket_type → (item_kind, sub_type)` (Scanner Pro §11 predicts this exactly). `FULFILMENT`
  capability + vendor-team **delegation** (schema gaps: `vendor_team.gathering_id`,
  `vendor_team_member` role; single-level operate-only first). Order token is a **proof, never
  money** (NPS-Act posture).
- **SB-4 — Transfer-triggered regen** (reserved; coupled to the unbuilt transfer/resale path). Online
  self-enforces via live `person → ticket` lookup; the residual is offline manifest staleness —
  accept the existing tolerance window or force a refresh before resale settles.

---

## 6. Invariants & DRL/CRL

- **Trust-state non-exposure:** rotation cadence constant/identical; no client-rendered freshness
  channel; risk engine (dormant) may act only on invisible server-side / human-in-loop levers
  (ADR-014).
- **Never initiates** (concept §4); **one scan, one answer** (one bit); **least privilege + context
  isolation** (via built `authorized_kinds`); **provenance** (ADR-015 append-only); **RLS** at the DB.
- **Presence is value-bearing** — only a scanned signed credential on an authenticated scanner emits
  `AttendanceSeedRecord`; proximity is never sufficient (concept §8c).
- **DRL-1:** the credential screen is rule-based only — no inference, no prediction, no trust scoring.
- **Money posture:** vendor money stays vendor-direct; the bucket holds proof tokens, never money.

## 7. Open items for `zuka-security` before build
1. **Device-binding scheme** — how the device secret is provisioned/rotated, the HMAC construction,
   and the key that ships inside the signed offline manifest (blast radius if a scanner device leaks
   the manifest key).
2. **Oracle non-pollability proof** — the read-before-consume resolver must be demonstrably
   throttled + one-bit + latency-identical; pgTAP + a modified-client thought-experiment.
3. **Manifest key material on-device** — accept the verification key inside the manifest vs a dumber
   offline path (settled: embed the key, but security signs off).
4. **`bucket_id` in the manifest** — confirm the opaque, PII-free `bucket_id` is safe to distribute
   to authorised scanner devices (it is by construction; get the explicit ruling).

## 8. Sequencing
**SB-1 is the spec/build target.** SB-2 is the fast-follow. SB-3 is gated on vendor ordering going
live (marketplace Phase-2). SB-4 is reserved until a transfer/resale path exists. The vendor-balance
hardening folds into SB-1.

---

> **The Smart Bucket — Design (DRAFT, design-space)**
> Turn a documented-but-fictional per-person mechanic into a real one: a stable `bucket_id` credential
> presented as a device-bound rotating QR, an oracle-aware inverted matching engine on the built
> scanner + `authorized_kinds` spine, and a rule-based holder screen that never makes the attendee
> search their wallet. Extensions (wallet, order tokens, transfer) sketched, gated per feature — the
> same bucket, extended over time, never a rival.
