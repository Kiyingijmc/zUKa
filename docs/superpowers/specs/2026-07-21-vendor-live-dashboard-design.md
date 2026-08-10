# Design — Live Vendor Dashboard / Hub (Sub-project C)

- **Date:** 2026-07-21
- **Status:** DRAFT design (design-space). NOT ratified into ZukaBibleV4.
- **Track:** Flutter (`/vendor` mode) + one thin read RPC. Vendor domain.
- **Part of:** the vendor UI map — `docs/superpowers/specs/2026-07-21-vendor-onboarding-multi-template-account-design.md` §3.
  This is sub-project **C**, the last of the five. Pairs with **B** (C's *collect* is the other
  side of B's pickup QR) and consumes **A** (templates/menu) + **ADR-035 O1** (push-to-live).

---

## 1. Why this exists

F009 built a vendor **console** (`/g/:id/vendors`) but it is (a) reachable only by deep link and
(b) only a **presence toggle** — its own header says it "does NOT build the terms/team/fee/payment
flows" and it is "NOT the attendee feed." There is no place a live vendor takes orders, edits their
live menu, or sees their events. C turns that console into the vendor's **live command centre**: a
per-event **balanced hub** reached from an events list, growing the existing Status control into a
three-tab surface.

## 2. Grounding — what exists

From `lib/features/vendor/vendor_console_screen.dart` (F009), `20260705110000_vendor_credential_presence.sql`,
S025 order RPCs, `20260710120000_vendor_order_offline.sql` (S027):

- **Presence machine**: `vendor_presence.status ∈ DORMANT · ACTIVATING · LIVE · PAUSED · CLOSED`;
  **CLOSED is terminal** (no reopen RPC). F009's `_LiveStatusSection` already renders three shapes:
  presence exists → toggle commands; **registered-but-not-checked-in → calm action-free note**;
  unresolved → calm note. "Close for today" is a confirmed, irreversible action.
- **Vendor-side order RPCs** (S025): `accept_vendor_order` (PLACED→PREPARING), `ready_vendor_order`
  (→READY), `reject_vendor_order(reason ∈ sold_out|closing|cannot_fulfil|other)`,
  `collect_vendor_order(p_order_qr_token, …)` (**scan the buyer's pickup QR**, READY→COLLECTED).
  `expire_vendor_orders` is a cron sweep.
- **No vendor-side order-LIST read RPC exists** — the vendor reads its team's orders only via
  base-table RLS `vendor_order_select_team`.
- **Offline collection** (S027): `download_vendor_fulfilment_manifest` (caches the team's READY
  orders as a Bloom filter of QR fingerprints) + `sync_vendor_order_collections` (buffers offline
  collection scans, syncs by wrapping `collect_vendor_order`). Africa-first, works with no signal.
- **Menu**: the live listing is the per-event snapshot `vendor_event_menu` (from A); editing the
  durable library template + the **ADR-035 O1 "push updates to live event"** action refreshes it.
- **Money-blind** (B/§2): no PAID state; the vendor is paid directly at pickup. The dashboard shows
  the order's `listed_value_ugx`, never a confirmed payment.

## 3. Locked decisions

1. **Balanced hub, three tabs: Status · Menu · Orders** (per the 2026-07-21 drill).
2. **Per-event home from an events list** — `/vendor` lists the vendor's events (upcoming · live ·
   past); tapping one opens *that* event's hub. `/vendor` is the same mode as A: **A = "My booths"**
   (durable templates), **C = "My events"** (per-event hubs).
3. **C extends F009's console** into the hub — it does not replace it; the existing `_LiveStatusSection`
   becomes the Status tab.
4. **Push-to-live lives in the Menu tab** (ADR-035 O1): edit reflects on the attendee listing only on
   an explicit push.
5. **Collection is a scan** of the buyer's pickup QR (`collect_vendor_order`), online or via the S027
   offline manifest — the other side of B's QR.
6. **State-evolving** — the hub's shape follows the credential/presence state: registered → not-checked-in
   (calm "check in at the gate") → LIVE.

## 4. Navigation

```
/vendor  (mode, entered from Account — same mode as A)
 ├─ My booths     → A: durable template manager
 └─ My events     → C: list of the vendor's events (upcoming · live · past)
                      └─ tap an event → PER-EVENT HUB (this spec)
                            [ Status ] [ Menu ] [ Orders ]
```

## 5. The per-event hub — three tabs

**Status tab** (extends F009 `_LiveStatusSection`)
- Presence control: go LIVE / PAUSE / "Close for today" (CLOSED terminal, confirmed).
- Pre-scan state: "Registered ✓ — check in at the gate to go live" (no presence yet → no toggle).
- Simple, money-blind counts (orders today, collected, remaining) — DRL-safe glance, no analytics.

**Menu tab**
- The event's live menu (`vendor_event_menu`), items grouped by category, each showing its
  frozen `available` flag **read-only** (a sold-out item shows "Sold out," no toggle).
- Edit the durable template (deep-link into A's editor) and a **"Push updates to this event"** action
  (ADR-035 O1) that refreshes the snapshot. **One writable surface, no divergent truth:**
  availability, structural, and price edits ALL happen on the booth template and land on the
  live event only via a push — there is no separate live-only availability write path.
  > **Corrected 2026-08-10** (founder ruling, `ZUKA_DESIGN_LIVING_DOC.md` §24 register,
  > row logged 2026-08-09): this spec originally promised "availability toggles may flow
  > live," but the shipped backend (S022/S075) REVOKEs INSERT/UPDATE/DELETE on
  > `vendor_event_menu` from `anon, authenticated` and ships no per-item availability RPC —
  > F045 correctly built `available` as display-only. Ruled: amend the spec to match the
  > build (this edit) rather than add a second writable surface for one field.

**Orders tab** (the heartbeat when live)
- The live queue read from the team's orders (via the new read RPC, §7): PLACED → accept
  (`accept_vendor_order`) → mark ready (`ready_vendor_order`) → **collect by scanning the buyer's QR**
  (`collect_vendor_order`); `reject_vendor_order` with a bounded reason.
- **Offline-first** (S027): download the fulfilment manifest, validate/collect buyer QRs offline,
  sync later. Must work at a 3G venue with no signal.
- Money-blind: shows `listed_value_ugx` as "collect UGX X at pickup," never a payment state.

## 6. State evolution

```
credential issued (A) ─► "Registered — check in at the gate"  (Status: note, no toggle)
        │  (gate scan → vendor_presence LIVE)
        ▼
   LIVE hub: Status (toggle) · Menu (push-to-live) · Orders (queue)
        │  ("Close for today" → CLOSED, terminal)
        ▼
   past event (read-only history in "My events")
```

## 7. Backend addition C needs

- **`my_team_vendor_orders(p_gathering_id, p_status?)`** — a thin SECURITY DEFINER read RPC returning
  the caller's team's orders for the hub queue (id, buyer display, status, items, `listed_value_ugx`,
  `order_qr_token`-derived, timestamps), authorized via `_vendor_team_ids_for_caller()`, REVOKE anon.
  Mirrors B's `my_vendor_orders` (no raw-table client reads). zuka-backend; small.
- Everything else (presence toggle, accept/ready/reject/collect, offline manifest/sync, event menu)
  already exists — C **consumes** it.

## 8. Dependencies (named, not blockers to design)

- **Camera / QR scanner capability** — `collect_vendor_order` requires scanning the buyer's pickup
  QR, i.e. `mobile_scanner` (camera), the **same client capability + camera-dep ADR as the entry
  scanner** (F027 scanner client / `project_dynamic_tickets_scanner_client_spec`). C's *collect*
  is blocked on that capability existing; the rest of the Orders queue (accept/ready/reject) is not.
- **A** (templates / `vendor_event_menu`) — the Menu tab consumes it; Menu is fullest once A ships.
- **B** — C's collect scans the QR B issues; the two are the two halves of the fulfilment loop.

## 9. States & edge cases

- **Not checked in** → Status shows the calm note; Menu/Orders read-only or empty ("go live to take
  orders").
- **PAUSED** → visible to attendees as paused; new orders blocked or queued (match the feed's
  paused semantics).
- **CLOSED** → terminal; hub goes read-only for that event.
- **Offline** → Orders tab operates on the cached manifest; a scanned-but-unsynced collection shows
  "pending sync."
- **Concurrent team members** → two members working the same queue; rely on the server RPCs'
  state-machine guards (an order already PREPARING can't be re-accepted).

## 10. Governance flags

- **Money-blind carries over** (SOUL #4): the hub never shows a payment state; collection ≠ payment.
- **DRL-safe:** counts only, no predictions/analytics on immature data.
- **Presence CLOSED is terminal** — the UI must confirm and not imply a reopen.
- **Team-scoped reads** — a vendor sees only its team's orders (RLS invariant); never another team's,
  never organiser-readable.

## 11. Build slices

- **C1 — Events list + per-event hub shell + Status tab.** Wire `/vendor` "My events," the hub
  scaffold, and lift F009's presence control in as the Status tab. Gives the console a door.
- **C2 — Menu tab.** Live event menu + availability + push-to-live (needs A).
- **C3 — Orders tab (online).** The queue + `my_team_vendor_orders` RPC + accept/ready/reject +
  collect **by manual/typed token** (unblocks before the camera dep).
- **C4 — Orders offline + camera scan.** S027 offline manifest + `mobile_scanner` camera collection
  (rides the scanner-client camera-dep ADR).

## 12. Out of scope

- The attendee side (B), the template manager + onboarding (A), the organiser door (D), plans (E).
- Any in-app payment (money-blind).
- The camera/scanner client dependency itself (its own ADR/build; C4 consumes it).

## 13. Next steps

1. Founder reviews this spec (closes the A–D set).
2. On approval → backlog rows: `my_team_vendor_orders` RPC (S) → C1 hub+Status (F) → C2 Menu (F, needs
   A) → C3 Orders-online (F) → C4 Orders-offline+scan (F, needs the scanner camera dep).
3. High-fidelity visual pass via `zuka-designer` (the hub, the three tabs, the live order queue).
