# Design — Attendee Vendor Feed + Ordering (Sub-project B)

- **Date:** 2026-07-21
- **Status:** DRAFT design (design-space). NOT ratified into ZukaBibleV4.
- **Track:** Flutter client + one thin read RPC. Vendor domain.
- **Part of:** the vendor UI map — see
  `docs/superpowers/specs/2026-07-21-vendor-onboarding-multi-template-account-design.md` §3
  and memory `project_vendor_ui_five_subprojects`. This is sub-project **B**.
- **Supersedes (this turn's earlier tentative picks):** the "full in-app order **+ pay** loop"
  and "Flutterwave subaccount-split for vendor orders" were **dropped** after grounding: the
  S025 vendor-order backend is **deliberately payment-blind** (SOUL red line 4). B is
  **order-in-app, pay-at-booth**. No vendor-order money-ADR is needed.

---

## 1. Why this exists

The attendee-facing vendor experience has **zero Flutter**, though the backend is complete:
- `vendor_feed(p_gathering_id, …)` — attendance-gated live-booth discovery
  (`supabase/migrations/20260708110002_fn_vendor_feed_console.sql:51`) — exists, no screen.
- The full order state machine + RPCs (S025) + offline collection (S027) exist, no screen.
- `gathering_detail.dart` deliberately hides vendor tiers from attendees, so today an
  attendee at a live event has no way to see or order from booths.

B is therefore **almost entirely a Flutter build on a finished backend**, plus one thin read
RPC (§6). No new money surface.

## 2. Grounding — the built backend is payment-blind (do not re-open)

From `supabase/migrations/20260710100000_vendor_order.sql` + `_fn_vendor_order.sql` (S025),
`20260710120000_vendor_order_offline.sql` (S027), `20260708110002_fn_vendor_feed_console.sql`:

- **State machine** (`vendor_order.status` CHECK): `PLACED → PREPARING → READY → COLLECTED`,
  terminals `REJECTED · CANCELLED · EXPIRED`. **There is no `PAID` state** — header: *"NO 'PAID'
  — ZUKA is blind to the money (SOUL red line 4). Do not add it."*
- **Payment is off-platform, direct to the vendor.** The buyer pays the vendor's MoMo/cash at
  the booth; ZUKA never initiates or splits it. No refund path exists on purpose (*"disputes are
  off-rail — ZUKA isn't in the money"*).
- **RPCs** (all SECURITY DEFINER, `auth.uid()`-bound, REVOKE anon):
  `place_vendor_order(p_gathering_id, p_vendor_team_id, p_items)` → `(order_id, order_qr_token,
  listed_value_ugx, status)` — **gated on holding a `CHECKED_IN` ticket**; prices from the frozen
  `vendor_event_menu` snapshot, server-computed; caps 50 line items / qty 99.
  `accept_vendor_order` (PLACED→PREPARING, vendor), `ready_vendor_order` (→READY),
  `reject_vendor_order(p_order_id, p_reason)` (reason ∈ `sold_out|closing|cannot_fulfil|other`),
  `cancel_vendor_order` (**buyer, PLACED-only** → CANCELLED), `collect_vendor_order(p_order_qr_token,
  …)` (vendor scans buyer QR, READY→COLLECTED), `expire_vendor_orders` (pg_cron, READY→EXPIRED
  after 4h).
- **Line items** are an embedded JSONB array on `vendor_order.items` (`{name, unit_price_ugx,
  quantity, line_value_ugx}`) — no separate item table.
- **Collection token**: `vendor_order.order_qr_token` (UUID, UNIQUE) — the pickup QR.
- **Reads**: attendee reads own orders **only via base-table RLS** `vendor_order_select_buyer`
  (no `my_vendor_orders` RPC exists). Vendor reads its team's via `vendor_order_select_team`.
- **Offline**: vendor-side collection manifest + `sync_vendor_order_collections` (S027);
  attendee side needs connectivity to place an order.
- **Fee**: an inert B2B software fee accrues to the vendor **company** on COLLECTED (dormant at
  launch — threshold ∞, rate 0). Not attendee-facing.

## 3. Locked decisions

1. **Payment-blind, pay-at-booth.** Order is placed in-app; the attendee pays the vendor
   directly (MoMo/cash) at pickup. No `PAID` state, no in-app payment, no refund rail. (SOUL #4;
   matches the built backend.)
2. **Attendance-gated, live-only feed.** Only a holder of a `CHECKED_IN` ticket to the gathering
   sees its vendor feed, and only while the event is live. (Matches `vendor_feed` + `place_vendor_order`
   gating.)
3. **QR collection.** The attendee's `order_qr_token` is shown as a code/QR; the vendor scans it
   to mark COLLECTED. Payment happens in person at that same moment.
4. **No in-app refunds.** Disputes are off-platform. In-app the buyer may `cancel` **only while
   PLACED**; the vendor may `reject` (PLACED/PREPARING). No money moves in-app on any terminal.
5. **Reads via a thin RPC, not raw table.** B adds `my_vendor_orders` (§6) rather than exposing a
   raw PostgREST SELECT on `vendor_order` (consistent with ZUKA's no-raw-client-reads posture).

## 4. Screen inventory (attendee-facing, Flutter)

1. **Vendor feed** — booths at the live gathering. Entry: from the attendee's **checked-in
   ticket** (and/or the live gathering detail once checked in). Calls `vendor_feed`; cards show
   company name · logo · category · presence status (live / paused / sold-out) · location. Gated:
   hidden unless the caller holds a CHECKED_IN ticket.
2. **Vendor listing / detail** — one booth: the menu (`menu_items` from `vendor_feed`), status,
   location. "Order" CTA disabled if the booth is paused/sold-out.
3. **Order composer** — pick items + quantities (respect the 50/99 caps) → shows **listed value
   ("Pay UGX X to the vendor at pickup")** → `place_vendor_order` → PLACED. Copy must make clear
   payment is **at the booth**, not in-app.
4. **My order** — live status (PLACED → PREPARING → READY), the **pickup QR** (`order_qr_token`),
   and a **Cancel** action shown only while PLACED. On READY: prompt to collect + pay at the
   booth. Reads via `my_vendor_orders` (§6).
5. **Notifications** (FCM): order **READY**; order **REJECTED** (with the bounded reason).

## 5. Order lifecycle (attendee's view, grounded)

```
browse feed (CHECKED_IN) → compose order → place_vendor_order ─► PLACED
                                                                  │  (buyer may Cancel)
                                        vendor accepts ─► PREPARING
                                        vendor marks ready ─► READY ──► show pickup QR
                                                                  │
                    attendee goes to booth, PAYS VENDOR DIRECTLY, vendor scans QR
                                        collect_vendor_order ─► COLLECTED ✓
   terminals: REJECTED (vendor) · CANCELLED (buyer, PLACED-only) · EXPIRED (4h past READY)
```

## 6. The one backend addition — `my_vendor_orders` read RPC

Attendees currently read orders only through base-table RLS. B needs a clean list for screen 4.
Add a thin SECURITY DEFINER read RPC:

- `my_vendor_orders(p_gathering_id UUID DEFAULT NULL)` → the caller's orders (id, vendor/company
  name, status, `listed_value_ugx`, `order_qr_token`, items summary, timestamps), `auth.uid()`-bound
  to `buyer_person_id`, REVOKE anon / GRANT authenticated. Optional gathering filter. Read-only;
  no new state. (zuka-backend detailed design; small.)

Everything else (place / cancel / collect / feed) already exists — B **consumes** it.

## 7. States & edge cases

- **Not checked in** → no feed access (honest "check in to see vendors" state).
- **Booth paused / sold-out** → visible but order CTA disabled.
- **Order REJECTED** → show the bounded reason (`sold_out|closing|cannot_fulfil|other`), allow re-order.
- **Order EXPIRED** (didn't collect within 4h of READY) → terminal; explain.
- **Offline** → placing an order needs connectivity; the pickup QR, once issued, is a stored UUID
  the vendor can verify offline via their S027 manifest.
- **Payment** never appears as an in-app step; the listed value is framed as "pay at the booth."

## 8. Governance flags

- **No money-ADR needed.** Payment-blind = ZUKA is not in the vendor-order money flow (SOUL #4).
  This is the reason B stays small; do **not** reintroduce in-app payment without a separate ADR
  that revisits the S025 payment-blind decision + security + legal.
- **Attendance-gating is an RLS/authorization invariant** — the feed and order-place must remain
  CHECKED_IN-gated; verify it isn't bypassable from the client.
- **DPPA**: order data is personal; rejection reasons are bounded (no free text) by design — keep it.
- **The dormant B2B fee** stays dormant; B must not surface or depend on it.

## 9. Build slices

- **B1 — Discovery.** Vendor feed + vendor listing/detail (read-only, `vendor_feed`). Ships alone;
  attendees can *see* booths. No ordering yet.
- **B2 — Ordering.** Order composer + `place_vendor_order` + My-order status + `my_vendor_orders`
  RPC + cancel + READY/REJECTED notifications + the pickup QR.
- (Collection is the **vendor's** scan action — sub-project **C**'s dashboard, not B.)

## 10. Out of scope

- In-app payment / refunds (payment-blind; would need its own ADR).
- The vendor's side of the order queue (accept/ready/collect) — that's **C**.
- Sub-projects A, C, D, E.

## 11. Next steps

1. Founder reviews this spec.
2. On approval → backlog rows in ZUKA's workflow: the `my_vendor_orders` RPC (S, zuka-backend) →
   B1 feed (F) → B2 ordering (F). Attendance-gating verified by zuka-security.
3. High-fidelity visual pass via `zuka-designer` (feed cards, listing, order status, pickup QR).
