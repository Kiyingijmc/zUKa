# Scanner Pro Phase 3+ — Offline Robustness ("The Door Never Goes Down")

**Date:** 2026-07-27 · **Status:** APPROVED (founder, brainstorm session; adversarial
self-audit amendments folded in)
**Authority:** Design Living Doc §10 (Scanner M0) · `docs/concepts/CONCEPT_Scanner_Pro_Capability_Model.md`
(§5 offline, §9 throttle blast-radius, §11 enforcement boundary) · ADR-015 (append-only) ·
ADR-014 (revocation is human) · ADR-023 (offline manifest hashing contract — **amended by
this spec, see §4**) · ADR-034 (mobile_scanner) · Vol 14 (Ticketing) · Vol 16 (budgets) ·
CLAUDE.md §5 (three proofs) · DPPA 2019 (data minimisation, §10)
**Competitive driver:** `docs/competitive/QUICKET_AUDIT.md` — Quicket's real moat is
offline scanner robustness (manual entry + USB scanners + multi-device sync + true
offline). This spec is the deliberate counter: match the moat, then pass it (SMS-code
admission, signed journals, wave-in honesty — capabilities Quicket does not have).

**Interlocks (live, do not collide):**
- **SB-1 / S081 (Smart Bucket):** `ticket.seats_per_unit` / `admits_count` consumption
  belongs to SB-1's `check_in_bucket` (Phase B). The pgsodium Ed25519 verify foundation
  (`20260723120000`) and S081 device-key registration are the signing substrate §6
  reuses. This spec renders party admission and accrues offline party scans; it does
  not redefine consumption.
- **S070** deactivate RPC (shipped) — §7 wipe-on-deactivate builds on it.
- **Ticket-money / SMS-delivery flows** — separate tracks; §5 only guarantees the
  admit code *exists* to send.

---

## 1. Grounded state (verified in code 2026-07-27)

Built and on main:
- **Client Phase 1 (F027):** session lifecycle, two doors (organiser handoff:
  code+PIN+manifest generate · operator: code+PIN entry), FLAG_SECURE, deep link.
- **Client Phase 2 (F028):** `mobile_scanner` camera screen (ADR-034), five-verdict
  grammar, **live `check_in_ticket` RPC on the hot path** (what this spec replaces).
- **Backend (all shipped, client-unused):** `scanner_manifest` (Bloom pre-filter +
  exact SHA-256 `ticket_hashes[]`, ADR-023), `offline_scan_log` + `sync_offline_scans`
  (outcome taxonomy incl. DUPLICATE, TOKEN_NOT_FOUND), QR-token rotation with
  offline-recognisable fingerprint, S013 PIN throttle, S061 `authorized_kinds`
  default-deny, S070 deactivate.
- **Party columns:** `ticket.seats_per_unit`, `ticket.admits_count` (SB-1 Phase A).

Not built — exactly Quicket's moat surface: local-verdict offline scanning, manual
code entry, USB scanner input, cross-device sync.

**Gate reality assumption (founder-ratified):** 1–3 operator phones (cheap Android,
often the operator's own), venue network absent or dying at peak, USB HID scanners as
optional organiser-bought accessories (~$20–40), no venue-supplied hardware.

---

## 2. Architecture — offline-first (Option A, founder-ratified)

**Every scan verdicts locally. Always. Even when online.** The verdict pipeline never
touches the network; the network's only jobs are *freshness* (manifest refresh, gossip)
and *reconciliation* (journal drain). There is no "fallback mode" — network death
changes nothing at the door, because there is nothing for it to change.

```
inputs                    one engine                        outputs
──────                    ──────────                        ───────
camera QR   ─┐                                          ┌─ verdict UI (<400ms)
USB wedge   ─┼─ ScanInput ─▶ GateVerdictEngine ─▶ ─────┼─ scan journal (append)
typed code  ─┘             (pure Dart, no I/O)          └─ gossip publish (if online)

background, network-opportunistic:
journal ─▶ drainer ─▶ sync_offline_scans   (reconciliation authority, unchanged)
manifest ◀─ refresher ◀─ Realtime nudge     (freshness)
peers   ◀─▶ Realtime gossip ─▶ 2P-set merge (cross-device burned-state)
```

Consequences accepted with eyes open:
- A cross-device duplicate admit during a network gap is possible; it is **bounded,
  reconciled, and flagged to a human** (§8), never silently swallowed.
- The server ticket state lags the door by the drain latency (~1s online; the offline
  gap otherwise). `sync_offline_scans` remains the only server-side burn authority
  for this path.

---

## 3. The Verdict Engine (client core)

`GateVerdictEngine` — pure Dart, no I/O, unit-testable in isolation.

- **Input:** `ScanInput(source: camera | usb | manual, raw: String)`.
- **Pipeline:** normalize → classify by format (QR token vs `ZK-XXXX-XXXX` admit code)
  → derive lookup key (SHA-256 for tokens; PBKDF2 for admit codes, §5) → Bloom
  pre-filter (tokens only) → exact hash-set membership → burned-state check (local
  journal ∪ merged remote set) → `GateVerdict`.
- **Verdict grammar** (Phase 2's five verdicts, locally derived): ADMIT (+ party
  "admits N") · ALREADY USED (here / at Device X · attributed if signed, §6) ·
  NOT ON LIST · MALFORMED · SESSION CLOSED (new, from expiry below).
- **One-bit rule holds structurally:** the manifest is kind-scoped (S061), so an
  out-of-kind token is simply absent from the hash set → plain NOT ON LIST. No
  taxonomy is derivable from any input path (camera, USB, or typed).
- **Budget:** sub-400ms by construction (Vol 14/16); no RPC on the hot path, ever.
- **Session expiry hard-stop (V3 fix):** the manifest carries `session_expires_at`;
  past expiry + grace the engine refuses to verdict (SESSION CLOSED) and demands
  re-auth. Clock-rollback is countered by a secondary bound: monotonic elapsed time
  since manifest download. A stolen operator phone is a *time-boxed* oracle, not a
  forever one.

---

## 4. The Scan Journal (append-only at the edge) + manifest contract v2

**Journal.** A durable JSONL file in the app documents dir (`path_provider`, already a
direct dep — zero new dependencies):

```
(device_id, journal_seq, session_id, ticket_hash, source, admitted_n,
 verdict, client_ts, line_checksum [, signature — §6])
```

- **Idempotency key = `(device_id, journal_seq)`** — deterministic, survives manifest
  replay and double-drain. This pins the 2026-07-20 spec's carried open item.
- **Causality is `(device_id, journal_seq)` exclusively (R2 fix).** `client_ts` is
  display-only and labelled approximate everywhere it appears — cheap-Android wall
  clocks are never trusted for ordering or dedupe.
- **Torn-write safety (R3 fix):** per-line checksum; fsync on append; replay skips a
  corrupt tail line instead of dying.
- **Misses are journaled too** (NOT ON LIST attempts, all sources) — the server sees
  guessing patterns at sync; throttle telemetry stays unpolluted (RS061-F1 lesson:
  these are scan outcomes, not PIN outcomes).
- **Undo (R1 fix)** is a *reversal event* referencing the `(device_id, seq)` it
  reverses — same-device only, bounded window, appended never deleted (ADR-015 at the
  edge). State is a **2P-set**: grow-only events ∪ grow-only reversals; a reversal
  cannot be un-reversed, so merge stays convergent.
- **Drainer:** background loop pushes pending lines to `sync_offline_scans` whenever
  any network exists — "online mode" is just offline mode with ~1s drain lag.
- **No raw tokens at rest — sync-by-hash (V4 fix, §10.5 reconciliation).** The
  Design Living Doc §10.5 (security-gate-ratified) requires Keystore-backed at-rest
  encryption because the current `offline_scan_log.qr_token` contract makes the
  offline queue hold **raw tokens**. This spec instead amends the sync contract
  (inside the ADR-023 addendum): the client submits the SHA-256 **hash**; the server
  resolves it against the manifest's `ticket_hashes[]` / fingerprint index. The
  journal then never persists anything replayable — attacking §10.5's root concern
  rather than encrypting around it. The manifest's hash list remains a validity
  *oracle* only (no preimages), time-boxed by §3 expiry + §9 wipe. Whether
  Keystore-backed encryption is still layered on top is an explicit security-gate
  decision (§10); `flutter_secure_storage` is the named dependency ADR if demanded.

**Manifest contract v2 (formal ADR-023 addendum — security-gated).** Per-ticket
entries gain: admit-code lookup key (§5), `seats_per_unit`, and the manifest row gains
`session_expires_at` + per-manifest KDF salt + cost parameters. The existing
Bloom + `ticket_hashes[]` token authority is unchanged. Kind-scoping rule 4 of concept
§11 governs what a kind-scoped manifest may include.

---

## 5. Admit code — the human path (and the SMS seam)

**Backend.**
- `ticket.admit_code` minted server-side at issue: 8 chars Crockford base32 (no
  0/O/1/I), displayed `ZK-XXXX-XXXX`, unique per gathering (retry-on-collision),
  CHECK-constrained format. One-time backfill for existing tickets.
- Exposed only to the ticket owner's view and the organiser — never in public
  projections (RLS/grant review at build).
- **Codes die with the event:** invalid after the gathering ends; the manifest's
  `session_expires_at` bounds the offline window to match.
- **SMS seam:** the code is speakable and SMS-deliverable (*"Your ZUKA ticket:
  ZK-7Q4M-2XR9"*) — a feature-phone admission path Quicket does not have. The
  `send-sms` Edge Function exists; actual ticket-SMS delivery is its own track. This
  spec only guarantees the code exists to send.

**Offline verification — the V1 fix (supersedes the naive salted-SHA-256 idea).**
A 40-bit code space against fast hashes is ~minutes of GPU work, and a per-manifest
salt would let one enumeration recover *every* code in a leaked manifest. Therefore:
- Manifest lookup keys are **PBKDF2-HMAC-SHA256(code, per-manifest salt, cost)** with
  cost tuned to **~100ms on a 2GB Android** — implemented in-repo over
  `package:crypto` (zero new dependencies). Manual entry is human-paced; 100ms is
  invisible at the door. Enumeration cost rises from minutes to weeks-per-manifest —
  longer than any code lives (codes expire at event end).
- The security gate ratifies the cost parameter; **Argon2id is the named upgrade path
  if memory-hardness is later demanded** (would require a dependency ADR).
- QR-token hashes stay plain SHA-256 — tokens are high-entropy; brute force is
  infeasible there.

**Client.** Manual-entry sheet: large keypad, auto-grouping (`ZK-XXXX-XXXX`),
ambiguity-forgiving normalization (accepts o→0, i/l→1, case-insensitive — Crockford's
decode rules), verdicts through the same engine. **Offline miss-throttle:** rising
client-side cooldown after consecutive not-on-list manual entries; every miss
journaled, so the server sees the attempt pattern at sync.

**Math:** ~40 bits ≈ 1.1×10¹² codes vs ≤ a few thousand valid per gathering →
~10⁻⁹ hit chance per guess before throttling.

---

## 6. Multi-device sync — Realtime gossip over a convergent merge

**The sync unit is the journal event; state is the §4 2P-set; union-merge is
idempotent and order-independent** — devices converge from any transport in any
order. ADR-015's append-only philosophy, pushed to the edge.

**Tier 1 (build now): server-mediated gossip.**
- One Supabase **Realtime** broadcast channel per scanner session (channel name
  derived from the unguessable session UUID — capability-style). Each device
  publishes its journal events as they commit and merges peers' events into the
  `remoteBurned` set the engine consults.
- Cross-device double-admit window collapses to ~1–2s while any network exists;
  degrades to pure Option-A offline exactly when it dies. Presence gives *"3 devices
  on this gate."*
- **Payload discipline:** hashes, counts, seqs only — the manifest's existing
  currency. No raw tokens, no admit codes, no PII, ever, on the channel.
- **Realtime is gossip, not authority.** `sync_offline_scans` remains the only
  reconciler; a gossip outage costs freshness, never correctness.

**Gossip integrity — the V2 fix (hostile-operator poisoning).**
Any code+PIN device holds the manifest, hence every ticket hash — an insider could
broadcast fake burns for all of them ("ALREADY USED" DoS). Counter, in order of
strength:
1. **Signed journal (target posture — S081 interlock):** each device registers an
   Ed25519 keypair at session join (S081 device-key registration); every journal
   entry is signed; peers fetch co-device public keys when online and **reject
   unsigned/mis-signed gossip**; `sync_offline_scans` verifies signatures natively
   in Postgres (pgsodium `crypto_sign_verify_detached`, foundation already merged).
   The journal becomes tamper-evident and per-device non-repudiable.
2. **Until signatures land:** gossip is **advisory-only** — a remote-burn hit renders
   *"reported used at Device 2 — confirm?"*, never an authoritative refusal. Local
   journal + manifest remain the only verdict authorities.
- Session deactivation (S070) must also retire the channel client-side; an
  ex-operator's device stops receiving at expiry regardless (§3 hard-stop).

**Tier 2 (seam only, explicitly deferred):** BLE / WiFi-Direct peer gossip. The merge
function accepts scan-sets from any transport, so this is a pluggable transport
later, behind its own ADR. **Documented field bridge meanwhile:** one phone shares a
hotspot → all gate devices sync through Supabase over it (ops runbook, zero code).

---

## 7. USB scanner — the keyboard wedge

USB-OTG / Bluetooth barcode scanners present as HID keyboards. A hidden focus node
scoped to the scan screen captures keystroke bursts (inter-key < ~50ms heuristic
distinguishes wedge from human typing) terminated by Enter/CR/LF →
`ScanInput(source: usb)` → the same engine. Handles common scanner prefix/suffix
configs by normalization. Coexists with the live camera; scoped so an open dialog
releases capture. **Zero dependencies.** Reads both QR payloads and (later, via the
resource-template seam) printed barcode formats. Hostile input from a fake "scanner"
is just manual-miss traffic: throttled, journaled, one-bit.

---

## 8. Door reality: freshness, party, wave-in, honesty

**Door-sales freshness.** Kampala sells at the gate; a manifest downloaded at 20:00
doesn't know the 22:30 buyer. While online, the manifest **auto-refreshes** (Realtime
nudge on ticket issuance for the gathering; full re-download — ~64KB per 1k tickets,
fine on 3G; delta downloads rejected as needless complexity). The scan screen always
shows its own honesty line: *"List as of 21:14 · 412 tickets · 3 devices."* Offline,
a just-bought ticket verdicts NOT ON LIST with operator guidance copy (*check the
buyer's purchase screen; list refreshes when network returns*) — never a silent
wrong answer.

**Party admission render (SB-1 interlock).** A `seats_per_unit = N` ticket renders
*"Gold Table — admits 8 → [Admit all] / count in"*; partial admissions accrue as
distinct journal events up to N. Consumption authority stays with SB-1's
`check_in_bucket`; the shared backend work item is `sync_offline_scans` accruing
party events idempotently (proved on the s018 two-psql harness). **Over-admission
honesty (R4):** two devices partial-admitting the same table offline can jointly
exceed N (4+5 of 8). No offline protocol prevents this; the reconcile report flags
it — *"Gold Table T3: 9 of 8 counted — over-admission"* — for human resolution
(ADR-014).

**Wave-in counter (I1).** Bouncers wave people in — VIP guests, the DJ's crew —
and today that silently corrupts every count. Give it a button: an explicit
`wave_in` journal event (no ticket burned, count honest). The reconcile report
gains *"Waved in: 12"*. The system's biggest real-world data-integrity leak becomes
an owned, honest number. Zero security surface.

**Gate pulse (I2).** Scans/minute per device from the journal → a live throughput
strip (*"~4/min · Gate 2 quiet"*). Operational aggregates only, no prediction —
DRL-safe.

**Reconcile report (organiser-facing, post-drain):** *"312 admitted · Waved in 12 ·
2 cross-device duplicates flagged · 1 unknown token · Device 2 admitted 141"*
(attributed when signed, §6). Duplicates and over-admissions go to a human, never
swallowed.

**Ops hardening:** keep-screen-on during scan mode; near-black AMOLED scan UI;
low-battery warning; journal + manifest survive process death; FLAG_SECURE holds.

---

## 9. Lifecycle & data minimisation

- **Auto-purge (I3/V3):** manifest + journal are wiped client-side best-effort at
  session deactivate (S070), at expiry, and automatically once reconcile is
  confirmed drained. DPPA minimisation as default behaviour, not a setting.
- Operator devices hold **hashes, tier labels, counts — zero attendee PII.**
  Guest-name/phone search (Quicket's other manual path) stays **deferred** for
  exactly this reason; if ever built it is organiser-only, never shared-PIN
  operator, and gets its own DPPA review.

---

## 10. Security gate agenda (guard · zuka-security leads · smart_bucket_qr crown jewel)

1. ADR-023 addendum (manifest v2): fields, kind-scoping, salt + PBKDF2 cost
   parameter ratification (~100ms target on 2GB Android).
2. Admit-code end-to-end: mint entropy source, RLS/grant exposure of
   `ticket.admit_code`, expiry semantics, backfill.
3. Realtime channel exposure: name derivation, join surface, payload discipline,
   whether anonymous-auth + channel RLS is additionally required.
4. Gossip integrity posture: signed-journal (S081 keys) vs advisory-only interim;
   signature verification path in `sync_offline_scans`.
5. Session expiry hard-stop + monotonic bound + wipe-on-deactivate (stolen-phone
   window).
6. One-bit preservation across all three input paths; throttle telemetry purity
   (RS061-F1); miss-journal privacy.
7. USB/manual input injection surface (hostile wedge = miss traffic).
8. At-rest posture vs Design Living Doc §10.5: ratify sync-by-hash (§4) as
   satisfying the "lost gate phone leaks neither" requirement — or demand
   Keystore-backed encryption on top (→ `flutter_secure_storage` dependency ADR).

---

## 11. Testing

- **Engine:** pure-Dart verdict-table tests (every verdict × every source); Bloom
  false-positive caught by exact set; malformed/ambiguous admit-code normalization;
  expiry hard-stop incl. clock-rollback.
- **Journal:** kill-restart replay; torn-tail-line recovery; idempotent double-drain
  (server answers DUPLICATE, no double count); reversal (undo) semantics.
- **Merge:** property-style CRDT tests — order-independence, idempotence,
  convergence of events ∪ reversals across simulated devices.
- **Backend:** pgTAP for admit_code mint/backfill/uniqueness/expiry + manifest v2
  shape; **s018 two-psql concurrency harness** for party accrual and duplicate
  resolution under parallel sync.
- **Goldens:** verdict states (incl. attributed "used at Device 2 · ~21:40"),
  counters, reconcile report, offline banner, wave-in.
- **E2E:** scripted airplane-mode admission → reconnect → reconcile in
  `integration_test`.
- Flutter gate discipline per routing table: `flutter analyze` + full `flutter test`
  (grep the log, never trust `| tail`) + mutation-teeth on the burn/idempotency
  invariant.

---

## 12. Sequencing

| # | Slice | Track | Gate |
|---|---|---|---|
| 1 | ADR-023 addendum ratified (manifest v2 contract on paper first) | — | founder + zuka-security |
| 2 | `admit_code` mint + backfill + RLS · manifest v2 · `sync_offline_scans` party accrual + signature-verify seam (SB-1/S081 interlock) | S | **guard** · zuka-security + zuka-backend |
| 3 | Verdict engine + journal + offline scanning replaces live-RPC hot path (Phase 3 core) | F | flutter gate · zuka-security |
| 4 | Manual-entry sheet + USB wedge | F | flutter gate · zuka-designer |
| 5 | Realtime gossip (advisory until signatures) + counters + party render + wave-in + reconcile report + auto-purge | F | flutter gate · zuka-security (channel exposure) |
| 6 | Ops runbook: hotspot bridge · BLE Tier-2 seam · SMS-delivery seam handoff | — | — |

Rationale: the contract (1) precedes everything; backend surface (2) precedes the
client that consumes it (3); input methods (4) and the sync/reporting layer (5) land
on a working offline core; docs close (6). Slices 3–5 each leave the app shippable.

---

## 13. Constitutional check

- **Three proofs:** scanner-side only — 60s Go Live, zero-login discovery, 3-tap
  ticket untouched (re-verified at each F gate).
- **Three-axis readiness:** all operational data capture + counts; no prediction, no
  trust scoring → DRL-safe. Gate pulse is aggregate throughput, not intelligence.
- **Append-only (ADR-015):** journal appends; undo is a compensating event; server
  events unchanged.
- **Revocation is human (ADR-014):** undo, wave-in, duplicate/over-admission
  resolution, session retire — all human-initiated.
- **Trust non-exposure:** the door reads ticket validity only; one-bit responses on
  every path.
- **Locked stack, zero new dependencies:** `path_provider` (existing, ADR-033),
  Realtime + pgsodium (in-stack), PBKDF2 in-repo. The only ADR work is the ADR-023
  addendum — a contract amendment, not a dependency.
- **Locked terms:** Gathering · Person · money untouched.
- **Africa-first:** offline is the default posture, not a mode; SMS-code seam;
  2GB-Android budgets named (KDF cost, 64KB manifests, AMOLED/battery posture).

---

## 14. Open items carried

- S081 device-key registration lands → flip gossip from advisory to
  signature-gated (tracked; do not build delegation).
- SMS ticket delivery (own track) — consumes `admit_code`.
- BLE/WiFi-Direct peer transport (Tier-2, own ADR, behind the merge seam).
- Guest-name search (deferred; organiser-only + DPPA review if ever).
- Argon2id upgrade for admit-code KDF (only if security gate demands
  memory-hardness; dependency ADR).
- `flutter_secure_storage` at-rest encryption (only if the security gate rules
  sync-by-hash insufficient against §10.5; dependency ADR).
- Backend follow-ups the admit code partially supersedes: the deferred typed
  `ticket_ref` fallback and verdict-card `ticket_ref` return (F028 deferrals) —
  revisit once admit codes exist (the human path may cover both).
- Optional future: printed-barcode door assets via resource templates (must not
  print admit codes).
