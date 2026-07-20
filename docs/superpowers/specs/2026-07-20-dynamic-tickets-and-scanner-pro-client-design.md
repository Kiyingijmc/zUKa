# Dynamic Ticket Units + Scanner Pro Client — Design Spec (B → D)

**Date:** 2026-07-20 · **Status:** APPROVED (founder, brainstorm session)
**Authority:** Design Living Doc §5 (Go Live) / §5E (Tiers, F006) · Vol 14
(Ticketing) · ADR-015 (append-only) · ADR-014 (revocation is human) · ADR-027
(scope gate) · CLAUDE.md §5 (three proofs; 60s Go Live must never regress)
**Builds on:**
- `docs/superpowers/specs/2026-07-16-hosting-robustness-design.md` — this spec
  delivers that spec's deferred **`tier-admits-count`** backlog row (its §5 / §7).
- `docs/concepts/CONCEPT_Scanner_Pro_Capability_Model.md` — the Scanner Pro
  *backend/capability* concept. This spec adds the missing **client** surface;
  it does not amend the concept's security model.
**Interlocks with (live, do not collide):** F024 (gathering-poster upload — slice
A, separate), S070 (`scanner-session-deactivate-rpc` — complementary; makes a
mis-scoped session fixable, which D1 relies on).

---

## 1. Scope & framing

Two interlocking slices — **the ticket, from creation to the door**:

- **B — Dynamic ticket units.** A tier gains **how many people one purchase
  admits** (`seats_per_unit`), plus a flexible **tier-name picker** (presets +
  custom). This makes tables (of differing capacities), groups, couples, and
  early-bird tiers first-class instead of name-only conventions.
- **D — Scanner Pro client.** A universal **Scanner Mode** any Person can toggle
  into for a gathering they are authorized on (the host by ownership; anyone else
  via a shared **Scan Code + PIN**), presenting a dedicated **Scanner Pro
  dashboard**. The whole backend already exists and is security-hardened (S061
  `authorized_kinds`); this builds the Flutter surface that consumes it.

**The interlock (one column):** B writes `seats_per_unit` onto the purchased
ticket; D reads it at the door to admit the whole party in one scan. That single
dependency is why the two are specced together.

### Grounded state (verified in code 2026-07-20)

- **`seats_per_unit` does not exist.** `gathering_tier` has no per-unit party-size
  column. `ticket_type` ∈ {standard, group, table, vip, streaming, comp, staff,
  vendor} is a real CHECK on `ticket` but is **derived from the tier name by
  convention** (the documented S007 heuristic gap, `fn_create_tier.sql:26`). The
  *number of people* a ticket admits is captured **nowhere**.
- **Scanner backend is production-grade and unused by the app.**
  `create_scanner_session` (bcrypt PIN, organiser-owned), `check_in_ticket`
  (+ vendor branch), `scanner_manifest` / `download_scanner_manifest`,
  `sync_offline_scans`, QR token rotation, S013 PIN throttle, S061
  `authorized_kinds` default-deny — all shipped. The Flutter app has **zero**
  scanner UI (only attendee-side ticket display).
- **S070** adds the scanner-session **deactivate** RPC (closing RS061-F7). D1
  depends on it existing so a mis-created session can be retired.

### Explicitly out of scope (own tracks)

- **Ticket-money flow** (Flutterwave, payouts, NPS posture) — separate design.
- **Poster/description** (slice A) — F024 + the 2026-07-16 spec's C1.
- **Time-gated early bird** (auto-close at a date / after N sold) — Phase 2;
  MVP early-bird is a manually-managed capped tier (founder decision this
  session).
- **Separate dedicated staff-device scanner** and the full **capability
  delegation** layer (Scanner Pro concept §4/§7 Phase 2) — a host runs the door
  on their own phone at MVP; "assign anyone" is the shared-PIN path, not a
  role/delegation system.
- **Named individual tables + a visual floor map** — heterogeneous tables are
  expressed as one tier per size (Table of 8, Table of 4); a floor plan is a
  richer Phase 2, not built here.
- **Post-event door analytics, multi-scanner shared live count, manual
  name/code lookup** — Scanner Pro Phase 2.

---

## 2. Slice B — Dynamic ticket units

### B1 — `seats_per_unit` on the tier (backend, build first)

- **Column:** `gathering_tier.seats_per_unit INT NOT NULL DEFAULT 1`,
  `CHECK (seats_per_unit BETWEEN 1 AND 50)`. `1` = a normal single-admission
  ticket (every existing tier defaults correctly — backward-compatible). `N` =
  a table/group unit that seats N people per purchased unit.
- **Founder vocabulary → schema (this is the source of truth):**
  - **"Capacity" = seats per table** → the new `seats_per_unit` column. A "Gold
    Table" with 8 seats per table seats 8 people; a scan admits all 8 (D0). UI
    label: **"Seats per table."**
  - **"Units" = number of tables in the tier** → the **existing `capacity`
    column** (unchanged meaning: how many purchasable units the tier holds). UI
    label: **"Number of tables."** `tickets_sold` counts **units sold** ("4 of 6
    tables left"). `NULL` = unlimited units (unchanged).
  - **Total seats = `capacity` (units) × `seats_per_unit` (seats/unit).**
  - A single-admission tier is the trivial case: `seats_per_unit = 1`, so units =
    tickets = people and all three coincide (today's behaviour, unchanged).
- **Naming decision (deliberate, migration-safety):** the live DB column stays
  named `capacity` and keeps meaning **units** — it is wired into sold-out math,
  `tier_is_open`, ZK410, purchase/claim, and discovery (`max_capacity`);
  repurposing or renaming it is a wide, risky forward migration. So **the schema
  keeps `capacity` = units while the app shows the founder's words** ("Seats per
  table" / "Number of tables"). The bare word "capacity" is avoided in the UI to
  prevent the collision. An optional future rename `capacity → unit_count` is a
  separate cleanup, **not** this spec.
- **RPC threading:** `create_tier` and `amend_tier` each gain
  `p_seats_per_unit INT` (default 1). Signature change ⇒ DROP + recreate,
  forward-only; **re-assert grants** after recreate (`REVOKE … FROM PUBLIC`,
  verify via `has_function_privilege` — [[project_supabase_auto_grant]]).
  `amend_tier` may raise `seats_per_unit`; lowering below already-sold implications
  follows the S059 capacity-floor guard posture (cannot strand sold units).
- **Ticket carries it at purchase:** the purchase/claim path
  (`initiate_ticket_purchase`, `claim_free_ticket`) copies the tier's
  `seats_per_unit` onto the issued `ticket` row (new `ticket.seats_per_unit`, same
  default/backfill = 1) so the scanner reads party size off the **token**, not a
  live tier lookup (offline-manifest safe — the door must work with no network).
- **Append-only discipline:** no new domain-event *type* is required; the
  existing `GatheringTierCreated` / tier-amend payloads gain `seats_per_unit`
  (bump `event_version` where the payload shape changes, per the S061 precedent).
- **Tests (pgTAP):** default-1 backfill; create/amend round-trip; `capacity ×
  seats_per_unit` seat math; CHECK bounds (0 and 51 rejected); ticket inherits
  tier `seats_per_unit` at purchase; cross-tier isolation.

### B2 — TierEditor: Seats-per-table field + tier-name combobox (client)

- **"Seats per table" field:** one optional numeric stepper in `TierEditor`
  (`lib/features/organiser/widgets/tier_editor.dart`) bound to `seats_per_unit`,
  default 1, shown with a hint (*"1 for a normal ticket; 8 for a table of 8"*).
  The existing capacity input is relabelled **"Number of tables"** (units) for a
  table tier / stays "Tickets available" for a single-admission tier. Both
  optional and defaulting ⇒ **the 60s Go-Live proof holds** (zuka-reality-checker
  re-verifies).
- **Tier-name combobox (pick *or* type):** replace the current name suggestions
  with a proper picker fed by an expanded `my_tier_name_suggestions`, grouped:
  - *Admission:* Ordinary · Advance · VIP · VVIP · Backstage · Student · Couple
  - *Early bird:* Early Bird Ordinary · Early Bird VIP (capped tier, manual)
  - *Tables / groups:* Table · Bronze Table · Gold Table · Platinum Table ·
    Table of 4 / 6 / 8 / 12 · Group of 5
  - *Comp:* Complimentary · Staff (already mint zero-price comp/staff tickets)
  - **+ Custom** — free text, always available. The list guides; it never cages.
  - Selecting a "Table of N" / "Group of N" preset **pre-fills "Seats per table"**
    (`seats_per_unit`) with N as a convenience (still editable). Prestige names
    (Bronze/Gold) leave seats-per-table for the host to set.
- **Mapping check (all founder examples must express cleanly):** VIP → 1 seat/unit;
  Early Bird VIP → 1 seat/unit, few units; Table of 5 @ 200k → 5 seats/table;
  Table of 8 @ 300k → a second tier, 8 seats/table; same-price different-size
  tables → two tiers ("Table of 8", "Table of 4"). Verified against §1 of the
  brainstorm.
- **Render:** Detail + purchase sheet show *"Gold Table · 8 seats · 6 tables"* so a
  buyer knows what a unit is **before** the 3-tap purchase.
- **Tests:** widget/golden for the picker + the seats-per-table / number-of-tables
  fields; analyze/test/mutation on the changed draft invariant.

---

## 3. Slice D — Scanner Pro client

> **Reconciliation (added 2026-07-20 during backlog intake — read before building
> D1/D2):** the scanner **client is already designed** in
> `docs/design/ZUKA_DESIGN_LIVING_DOC.md §10 — Scanner (M0 check-in)`: the
> hand-off screen (session code + PIN), the operator PIN-entry screen, *"anyone
> with both can scan tickets,"* screenshot-blocking, and `[Close this gate]` all
> exist there, and the build is **underway** — S070 shipped the deactivate RPC,
> RF070 wires its button, and the camera/QR dependency is drafted as **ADR-034**
> (`adr-030-client-dependency-pile`, T2). So **D1 (Scanner Mode + assign) and D2
> (dashboard) are NOT greenfield — they are §10.** This spec does **not** re-open
> that design; treat D1/D2 below as a *cross-reference* to the §10 build, not a
> new mandate. The genuinely-new client work this spec adds is **D0's client
> half** — rendering party/table admission ("Gold Table — 8 seats · Admit all ·
> 5 of 8") in the §10 scanner, tracked as the `scanner-party-admission-render`
> backlog row. §10's current M0 verdict UI is single-admission only.

### D0 — `check_in_ticket` party admission (backend; the B↔D seam)

- One scan of a ticket with `seats_per_unit = N` **admits the whole party**. The
  scanner UI shows *"Gold Table — admits 8 → [Admit all]"*.
- **Partial admission (people trickle in):** support counting a party in over
  several scans/taps — `admitted_count` accrues on the ticket toward
  `seats_per_unit` (e.g. "5 of 8 admitted"), the token only fully burns
  (CHECKED_IN) when `admitted_count = seats_per_unit`. Design so an interrupted
  partial is resumable and idempotent under the offline-sync path (a re-synced
  duplicate scan must not double-count — key on scan idempotency, not wall time).
- **Security (guard gate, zuka-security leads — smart_bucket_qr crown jewel):**
  preserve every S061 invariant. `seats_per_unit` / `admitted_count` are read off
  the **server-verified ticket row after** auth resolves on PIN + `authorized_kinds`;
  the one-bit response rule holds (admit-here / not-for-you, never a taxonomy);
  the S013 throttle accounting is **not** polluted by party/partial logic
  (RS061-F1 lesson — out-of-scope ≠ wrong-PIN telemetry). No new pollable oracle.
- **Manifest:** the offline scanner must know a token's `seats_per_unit` without
  the network → include it (kind-scoped, per §11 rule 4) in the downloaded
  manifest so party admission works fully offline and reconciles on sync.
- **Tests (pgTAP + concurrency):** admit-all burns exactly N; partial accrues and
  only closes at N; double-scan / re-synced-offline scan is idempotent (no
  double-count) — prove with the `supabase/tests/s018_concurrency` two-psql
  harness [[project_concurrency_harness]]; throttle telemetry unpolluted.

### D1 — Scanner Mode + assign-anyone (client)

- **Universal toggle.** Scanner Mode is available to **any** ZUKA Person (concept
  §3 Layer 0 — "every account contains the same scanner"). Entry point: a
  "Scan tickets" affordance (host lands here in one tap from their gathering;
  everyone else reaches it from a top-level Scanner entry).
- **Authorization is what varies, not the app:**
  - **Host** on their own gathering → authorized by ownership (`auth.uid()` =
    organiser), no code needed; the client bootstraps a scanner session via the
    existing `create_scanner_session`.
  - **Anyone else** ("assign a guy at the door") → the host shares a **Scan Code**
    (identifies the gathering/session) **+ PIN**; the assignee toggles Scanner
    Mode, enters code + PIN, and is in. No account binding, no staff role — the
    already-built `scanner_session` + bcrypt PIN + S013 throttle is exactly this.
- **Session lifecycle in the client:** create (host) / join (PIN); show which
  gathering + who's scanning; **retire** via the S070 deactivate RPC when done or
  mis-created (ADR-014 — human-initiated).
- **Security (zuka-security):** PIN entry respects the S013 throttle + its
  documented blast-radius (concept §9); the client never holds authority in the
  APK — the server session row is the sole authority (§11); wrong-PIN and
  out-of-scope stay indistinguishable to the operator.
- **Tests:** host-ownership bootstrap; PIN join happy + wrong/expired/throttled
  paths; retire; every state named and reachable (hosting-robustness §1 rigour).

### D2 — Scanner Pro dashboard (client; **ADR-gated — new dependency**)

> **GATE:** D2 needs a camera/QR-scan Flutter package (e.g. `mobile_scanner`).
> Per CLAUDE.md, **any new dependency requires a formal ADR** (camera-permission
> posture, 2 GB-Android weight, package trust/maintenance, offline behaviour).
> **The ADR lands before D2 starts.** B1/B2/D0/D1 need no new dependency.

- **Viewfinder + instant verdict:** ✅ ADMIT (green + haptic) · ⛔ already used ·
  ⛔ wrong gathering · ⛔ invalid — one clear signal, sub-400ms (Vol 14/16 budget;
  the check is a local manifest lookup where possible, concept §5).
- **Party admission (from D0):** table/group tickets show *"admits N"* with
  **[Admit all]** or a trickle-in counter (5 now, 3 later).
- **Live counters:** admitted / remaining / capacity, with a per-tier breakdown
  (VIP 40/120 · Tables 4/6 · Ordinary 210/400). People vs units read correctly
  off the B1 semantics.
- **Recent-scans strip with undo** for a mis-scan (bounded, human correction).
- **Works offline** (the headline Africa-first feature, already backed): download
  the kind-scoped manifest on entry, scan against the local hash-set when the
  venue network drops, queue via the offline scan log, `sync_offline_scans` on
  reconnect. Surface sync state honestly (pending count, last-synced).
- **Tests:** goldens for verdict states, party admission, counters, offline
  banner; a scripted offline→online reconcile; mutation-teeth on the
  admit/burn invariant.

---

## 4. Acceptance narrative — a table night at a Kampala lounge

A host runs "Afrobeat Fridays" and sets up:
- *Ordinary* — 1 seat/unit — 30,000 — 400 tickets
- *Early Bird VIP* — 1 seat/unit — 80,000 — 50 tickets (capped; sells out → gone)
- *Gold Table* — 8 seats/table — 1,200,000 — 6 tables
- *Bronze Table* — 4 seats/table — 500,000 — 10 tables

On the night the host toggles **Scanner Mode** (owner, no code) and hands a
friend a **Scan Code + PIN** so two phones work the door. A Gold Table party
arrives: one scan → *"Gold Table — admits 8"* → six friends are here now →
**count 6 of 8**; two more arrive later → **8 of 8**, token closes. The WiFi
dies mid-rush; scanning continues against the manifest and reconciles when it's
back. The dashboard reads *Gold Tables 5/6 · Ordinary 180/400* throughout.

This narrative is the end-to-end acceptance test for B+D once all five slices
land.

---

## 5. Sequencing & gates

| # | Slice | Track | Domain / gate |
|---|---|---|---|
| 1 | **B1** `seats_per_unit` column + `create_tier`/`amend_tier` param + ticket inheritance + pgTAP | S | schema_change · zuka-reviewer + zuka-backend |
| 2 | **B2** TierEditor "Seats per table" + "Number of tables" fields + tier-name combobox (expanded suggestions) | F | flutter gate · zuka-designer · 60s-proof re-verify (zuka-reality-checker) |
| 3 | **D0** `check_in_ticket` party + partial admission (offline-idempotent) | S | **guard** · zuka-security (smart_bucket_qr) · concurrency harness |
| 4 | **D1** Scanner Mode toggle + Scan Code + PIN assign + session lifecycle | F | flutter gate · zuka-security (auth surface) |
| 5 | **ADR** camera/QR-scan Flutter dependency (permission posture, weight, trust) | — | founder ratifies; zuka-reviewer records |
| 6 | **D2** Scanner Pro dashboard (camera + verdict + counters + offline + undo) | F | flutter gate · zuka-designer · zuka-security (offline scan path) |

Sequence rationale: the model (B1), its capture (B2), and the door semantics
(D0) land before the assignment flow (D1); the camera ADR + dashboard (D2) come
last so the one dependency decision is isolated and nothing else waits on it.

---

## 6. Constitutional check

- **Three proofs:** Seats-per-table defaults to 1 and is optional ⇒ 60s Go-Live intact
  (re-verified at B2). Scanner is new surface; zero-login discovery and 3-tap
  ticket untouched.
- **Three-axis readiness:** `seats_per_unit` is data capture; check-in is an
  operation. No prediction, no trust scoring ⇒ DRL-safe (no DRL gate tripped).
- **Append-only (ADR-015):** tier/ticket changes append; no event UPDATE/DELETE.
- **Revocation is human (ADR-014):** session retire (D1) and undo (D2) are
  human-initiated; nothing auto-escalates.
- **Trust non-exposure:** the door reads ticket validity, never raw trust
  dimensions. Scanner responses stay one-bit (concept §11).
- **Locked terms:** Gathering (not Event), Person (not User); money in UGX
  integer minor units.

---

## 7. Open items carried

- Camera/QR-scan package **ADR** (blocks D2 only).
- Partial-admission **idempotency key** shape under offline re-sync — pin the
  exact scan-identity key during D0 design (must survive manifest replay).
- `amend_tier` raising `seats_per_unit` after units are sold — confirm the S059
  capacity-floor interaction during B1 (cannot strand a sold table).
- Phase 2 (not this spec): time-gated early bird; capability delegation +
  separate staff device (concept §4/§7); visual floor map for named tables;
  multi-scanner shared live count; door analytics.
