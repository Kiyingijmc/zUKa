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
- **Device binding = a non-exportable device keypair** (Android Keystore / iOS Secure Enclave). The
  presented QR is **device-signed** over `(bucket_id, nonce, monotonic-counter)`; the server holds the
  device public key registered to `(person, device)`. A screenshot is one static frame that goes stale
  on the next state-change rotation; minting *fresh* valid QRs needs the enclave-held private key.
  Device revocation = drop the public key (LRU cap per person, the `person_device_token` idiom). This
  is an **online-only** strengthening.
- **Online lane:** validate the device signature + registered device pubkey + **nonce freshness**
  (kills cross-device replay/pre-play) → resolve `bucket_id` → matching engine → check-in → rotate
  nonce.
- **Offline lane:** the scanner matches on **`bucket_id` membership in the signed manifest hash-set**
  (Bloom + exact SHA-256, per the frozen ADR-023 contract) — exactly as it matches `qr_token` today.
  `bucket_id` is read from the QR's server-issued `bucket_ref` field; **no device/HMAC key material
  ships to the device** (on-device blast radius = zero). **Rotation never breaks it** — `bucket_id`
  is stable; device-signature verification is online-only, so offline degrades to `bucket_id`
  membership + single-use dedup + the *exact* time-shifted-screenshot tolerance Ch 8b already accepts.
- **Manifest re-key:** `generate_scanner_manifest` hashes `ticket.owner_id → person_bucket.bucket_id`
  instead of `qr_token`, **kept kind-scoped** by `authorized_kinds` (Scanner Pro §11 rule 4 — two
  filters, not one; a `{vendor}` scanner must not carry all bucket_ids), and **hashes only, no names**
  (no PII on device — DPPA-clean).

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
  `qr_token`, stays kind-scoped, hashes-only (no names, no key material on device — §7.3).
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

## 7. `zuka-security` items — design-stage resolutions
These were worked at design time (2026-07-23) to de-risk the plan. They are **proposals**; a formal
`zuka-security` agent review remains the **pre-ship gate** (the `guard` gate enforces it when SB-1 is
built). Resolutions:

1. **Device-binding scheme — RESOLVED (proposal).** A **non-exportable device keypair** (Android
   Keystore / iOS Secure Enclave). The QR is **device-signed** over `(bucket_id, nonce,
   monotonic-counter)`; the server registers the device public key to `(person, device)` and verifies
   it **online only**. Screenshot → one stale frame; fresh valid QRs need the enclave key. Revocation =
   drop the pubkey (LRU cap per person). No secret is ever exported or shipped off-device.
2. **Oracle non-pollability — RESOLVED (proposal).** Closes on three legs: a **match is destructive**
   (GREEN atomically checks in — not a free probe); a **non-match is throttled** (S013) + **one bit** +
   **latency-identical** (wrong-kind ≡ not-found, same SQLSTATE); the credential **read is owner-only**
   (not an oracle). Proof = pgTAP (repeated non-match probes hit the throttle · wrong-kind and
   not-found are indistinguishable in code and latency band · a match consumes) + a modified-client
   thought-experiment.
3. **Manifest key material — RESOLVED, and it SIMPLIFIES the design.** The earlier "embed the HMAC
   verification key" idea was wrong and unnecessary. Offline matches **`bucket_id` membership in the
   signed manifest hash-set** (Bloom + exact SHA-256, ADR-023) — `bucket_id` read from the QR's
   server-issued `bucket_ref`. **No device/HMAC key ships to the device** (on-device blast radius =
   zero). Device-signature verification is online-only.
4. **`bucket_id` on scanner devices — RESOLVED (safe by construction).** A 122-bit opaque UUID, no
   PII, no relationship to any person identifier (canon) — the direct analogue of today's `qr_token`
   hashes. Manifest carries **hashes only, no names** → no PII on device (DPPA-clean). Explicit
   `zuka-security` + `zuka-legal` confirmation still recorded at build.

**Residual for the formal review:** ratify the exact HMAC/signature construction + monotonic-counter
anti-replay window, and the device-registration RPC's REVOKE-EXECUTE hygiene (`FROM PUBLIC`, the
auto-grant trap) and `auth.uid()`-not-`current_user` identity binding.

### 7.1 Task-5 crypto-boundary RULING — `zuka-security` review, 2026-07-23 (S079)
Formal `zuka-security` review during S079 **PASSED** the Phase-A diff (0 Critical, 0 High — ACL leak
confirmed closed live, RLS/identity/DPPA verified against the running DB) and **ruled the crypto
boundary**:

**RULING: Option A — Edge Function + asymmetric Ed25519.** The device holds a non-exportable
Keystore/Secure-Enclave keypair; a thin Supabase **Edge Function verifies the signature via WebCrypto,
then delegates every state change to a `service_role`-only SQL `check_in_bucket_verified(...)`**. The
server stores **public keys only** — a DB leak yields nothing forgeable. Rationale: under assume-breach,
the DB is the layer that falls; symmetric HMAC (Option B) would turn a confidentiality breach into a
**mass integrity breach of the append-only Participation + Trust ledgers** (a forged `AttendanceSeedRecord`
cannot be corrected — ADR-015). B's plpgsql-testability win is moot because device-sig verification is
online-only anyway (§3.2). **ADR-016:** in-bounds — Edge Functions are a locked-stack Supabase primitive
and pgcrypto genuinely lacks Ed25519; requires a **short ADR** recording "Ed25519 verification lives in
an Edge Function because Postgres cannot; it verifies and delegates, nothing more."

> **Update (ADR-036 draft, 2026-07-23):** while drafting that ADR, `pgsodium` (libsodium, Ed25519
> `crypto_sign_verify_detached`) was found **available** on the stack — enabling **native in-Postgres
> asymmetric verification** (Option C), which keeps A's public-keys-only security while removing the
> Edge Function's Deno-CI test gap and ADR-016 compute seam. **`ADR-036` ADOPTS Option C — ACCEPTED
> 2026-07-23** (founder + `zuka-security` re-review = PASS; agent live-verified `crypto_sign_verify_detached`
> against the RFC 8032 Ed25519 vector). **ADR-036 is the authoritative source for the Phase-B conditions**
> — the re-review amended them: condition 4 re-cast to the `check_in_bucket` scanner-session boundary, 5
> strengthened (deny-path latency convergence + a bad-signature oracle probe), +6 (pin `pgsodium` +
> RFC-8032 teeth test), +7 (schema-qualify `pgsodium.crypto_sign_verify_detached`). Edge-Function shim =
> fallback; one blocking BUILD gate: confirm `CREATE EXTENSION pgsodium` on HOSTED Supabase first.

**Mandatory Phase-B conditions (bind into the Phase-B review):**
1. Server stores **public keys only** — a teeth test asserts no secret column on the registration table.
2. **Monotonic-counter replay window:** sign over `(bucket_id, nonce, monotonic-counter)`; reject any
   counter ≤ last-seen for `(person, device)`; bound the window tightly.
3. Device-registration RPC carries the **4-role REVOKE** (proven anon=f), `auth.uid()` identity, LRU
   pubkey cap per Person (the `person_device_token` idiom); effective ACL verified live in its suite.
4. `check_in_bucket_verified` is **`service_role`-only**, reachable **only** via the Edge Function —
   `has_function_privilege` teeth.
5. **Latency-identical one-bit denies** hold on the verified path: bad-sig ≡ wrong-kind ≡ not-found in
   SQLSTATE + latency band (no probing oracle). Keep the WebCrypto shim ~minimal; cover the SQL side
   with full suites so only the ~20 verification lines sit in the Deno test gap.

**Four LOW forward-constraints (from the Phase-A audit) Phase B must satisfy:**
- **Persistent `bucket_id` is a lifelong pseudonymous correlation key** → `generate_scanner_manifest`
  ships **only salted hashes** of `bucket_id` (never the raw UUID), kind-scoped; add a manifest-content
  teeth test asserting no raw `bucket_id` is present.
- **Nonce cadence** must be constant + bucket-independent when Phase B turns rotation on (no coupling to
  any trust/risk transition); test that rotation timing is state-independent.
- **`ensure_person_bucket()` no-op `DO UPDATE`** writes a dead tuple per idempotent call — do **not**
  rate-limit it (3G reload friction); if addressed, switch to a `SELECT…; INSERT…ON CONFLICT DO NOTHING`
  shape. (Accepted as-is for Phase A.)
- **New `ticket` columns inherit the full-column authenticated grant** — benign (owner-scoped RLS,
  operational fields), flagged so the full-column-grant pattern stays visible.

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
