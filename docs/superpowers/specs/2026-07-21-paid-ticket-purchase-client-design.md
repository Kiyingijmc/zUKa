# Paid Ticket Purchase Client — Design Spec (P0 → P4, dark)

**Date:** 2026-07-21 · **Status:** APPROVED (founder, brainstorm session)
**Authority:** SOUL §Red-Lines 4 (not an aggregator) & 5 (three proofs) · CLAUDE.md
§5 · Design Living Doc §6 (Detail) / §7–§8 (Tickets, PendingMeter) / §9 (checkout
return) · Vol 14 (Ticketing) · ADR-034 (purchase-UI client deps; supersedes
ADR-030, §7.2 external-browser posture intact) · ADR-028 (Flutter state) · ADR-026
(settlement / NPS gate) · ADR-021 (no blanket auto-retry) · ADR-015 (append-only)
**Builds on / derives from:**
- `docs/sessions/2026-07-20-paid-ticket-purchase-client-brainstorm-WRITEUP.md` —
  the converged shape this spec makes executable. Both post-brainstorm contract
  checks are resolved there (§4).
- Backlog row `paid-ticket-purchase-client-brainstorm` (F, promoted).
**Interlocks with (live, do not collide):**
- `S074` — `purchase-idempotency-key` (server double-tap dedup). Complementary;
  this spec's client commit-once is belt-and-braces, not a substitute.
- Backlog `organiser-subaccount-split-fail-closed` and
  `paid-pending-capacity-expiry-sweep` — the two **flag-ON gates** (see §6). This
  spec builds the client **dark**; it does not touch either gate.

---

## 1. Scope & framing

Build the **client half** of paid ticketing — the attendee's purchase surface —
**behind a default-OFF flag**, honouring one posture above all others:

> The client starts a purchase and hands the buyer to a **real external browser**;
> it **never** holds payment truth. The ticket is `PAYMENT_PENDING` until the
> server's webhook confirms it. The client **notifies, it does not spin.**

Everything below serves that. The backend RPCs + Edge Function this consumes are
already shipped (S007); no migration is required for client v1.

### The five slices

- **P0 — Paid-ticketing feature flag (default OFF).** The counsel/settlement gate,
  expressed in code. When OFF, today's disabled "Paid tickets open soon" stub
  stays. Free/RSVP (`price_ugx = 0`) is never gated.
- **P1 — Purchase write path + external-browser handoff.** `initiate_ticket_purchase`
  → `initiate-flutterwave-payment` → `launchUrl(externalApplication)`.
- **P2 — Purchase controller + honest state model.** Riverpod, mirroring the
  free-claim controller; commit-once guard; network-ambiguous branch.
- **P3 — `my_tickets()` client wiring + PendingMeter.** First `my_tickets()`
  consumer; foreground re-query + bounded poll; the resume-PENDING branch.
- **P4 — The Detail seam.** Replace the disabled paid stub with the flag-gated
  CTA, the handoff, and the post-return "payment processing" surface.

### Grounded state (verified in code 2026-07-21)

- **Seam:** `lib/features/discovery/gathering_detail_screen.dart:496–514` renders
  the paid tier as a **disabled** `'Get ticket — UGX …'` button captioned
  *"Paid tickets open soon — free entry works now."*
- **Pattern to mirror:** `lib/features/tickets/ticket_claim_repository.dart` +
  `ticket_claim_providers.dart` (hand-written Riverpod per ADR-028 §1; `ClaimPhase`
  enum + immutable state + **commit-once guard** at `claim()` top).
- **`initiate_ticket_purchase`** (`20260630180001_…sql`) returns
  `(ticket_id, ticket_ref, amount_ugx, tx_ref)`, `authenticated`-only, server-derived
  price. **No dedup** — every call does `tickets_sold + 1` and mints a fresh PENDING.
- **`initiate-flutterwave-payment`** (`index.ts`) takes `{ ticket_id }`, re-verifies
  ownership + `PAYMENT_PENDING`, reconstructs `tx_ref` off the ticket
  (`index.ts:107`), returns `{ link, tx_ref }`. **Sends no `subaccounts` split**
  (see §6). Header comment still says *"opens in a WebView"* — **stale, fix in place**.
- **`my_tickets()`** (`20260711110002_…sql`) returns `ticket_id`, `status` (incl.
  `PAYMENT_PENDING`), `gathering_id/title`, `venue_name`, times, `is_live` —
  `authenticated`-only. **No client caller today**; no client Realtime/poll anywhere.
- **`url_launcher`** declared (`pubspec.yaml:68`), **zero usage** in `lib/`. No
  `app_links`/deep-link config on either platform.

### Explicitly out of scope (own tracks / gates)

- **The settlement layer** — organiser subaccount split, onboarding, and the
  fail-closed-on-missing-subaccount guard (backlog `organiser-subaccount-split-fail-closed`).
  A **flag-ON gate**, not client work. See §6.
- **Capacity-slot expiry sweep** (backlog `paid-pending-capacity-expiry-sweep`) —
  backend, flag-ON gate.
- **Server idempotency key** — S074.
- **Deep links / App Links / Universal Links** (`app_links`, `assetlinks.json`,
  AASA, entitlements) — a v2 enhancement; "notify, don't spin" removes the v1 need
  and adding them requires a dependency ADR.
- **FCM push / Realtime** confirmation — v2 enhancement over the v1 poll.
- **Receipts** (amount/method/paid_at post-purchase) — backlog `my-ticket-receipt-rpc`
  / A-04/05/06.
- **Counsel sign-off** — founder action (ADR-026).

---

## 2. P0 — Paid-ticketing feature flag (default OFF)

- **Mechanism:** a single compile-time constant, e.g.
  `const kPaidTicketsEnabled = false;` in a `core/flags/` (or existing config)
  location, documented as *the counsel + settlement gate — do not flip to `true`
  until BOTH §6 gates clear.* **Compile-time, not remote-toggleable, on purpose:**
  flipping paid live must be a reviewed code change, never an accidental remote
  switch (SOUL §4 is one misconfigured toggle away otherwise).
- **When OFF (shipped default):** the paid branch renders exactly today's disabled
  stub. No purchase surface reachable. Free/RSVP untouched.
- **When ON (dev/test only in v1):** the P1–P4 paid surface activates.
- **Testing note:** the build session verifies the full round-trip with the flag
  **locally** ON against **Flutterwave sandbox keys** (Edge Function `FLW_SECRET_KEY`
  = test key). Sandbox charges route to ZUKA's own test account — acceptable *in
  test only*; it is exactly why the shipped default stays OFF until the split exists.
- **DoD:** grep-proof the shipped default is `false`; free-claim path unchanged
  (regression test).

---

## 3. P1 — Purchase write path + external-browser handoff

`lib/features/tickets/paid_purchase_repository.dart` — mirror `TicketClaimRepository`.

- **Step 1 — mint the intent:** `_rpc.call('initiate_ticket_purchase', { p_gathering_id, p_tier_id })`
  → `(ticket_id, ticket_ref, amount_ugx, tx_ref)`. Server derives price; the client
  **never sends a price** (the closed S004/S005 vuln — do not reintroduce).
- **Step 2 — get the checkout link:** call the `initiate-flutterwave-payment` Edge
  Function with `{ ticket_id }` (via the Supabase functions client; carries the
  caller JWT). Returns `{ link, tx_ref }`. Map its typed failures:
  `ticket_not_payable` (409, already resolved) · `forbidden` (403) · `flutterwave_request_failed`
  / `flutterwave_unexpected_response` (502) · `server_misconfigured` (500).
- **Step 3 — hand off:** `launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication)`
  — the device's **real browser**, **never** a webview (ADR-034 §7.2, anti-phishing).
  Handle `launchUrl` returning `false` (no browser) as a mapped error, not a silent
  swallow.
- **Rider (in-place tidy):** correct the stale *"opens in a WebView"* comment in
  `supabase/functions/initiate-flutterwave-payment/index.ts:8` to *"opens in the
  device's external browser (ADR-034 §7.2 — never a webview)."* Comment-only.
- **Gate:** zuka-security reviews this slice (money-touching surface even while
  dark): JWT flows to the Edge Function, no price trust, no secret in the client,
  no PII logged client-side.

---

## 4. P2 — Purchase controller + honest state model

`lib/features/tickets/paid_purchase_providers.dart` — mirror `ticket_claim_providers.dart`
(hand-written Riverpod; `autoDispose.family` keyed by gathering id).

- **`enum PaidPhase { idle, initiating, handedOff, active, failed, abandoned }`.**
  - `initiating` — RPC + Edge Function in flight.
  - `handedOff` — browser launched; ticket is `PAYMENT_PENDING`; **this is the
    honest waiting state, not a success.**
  - `active` — discovered from the **server** (P3), never from the return redirect.
  - `failed` — a mapped, actionable failure (declined, Flutterwave error).
  - `abandoned` — buyer returned without paying; the PENDING ticket persists and is
    **resumable** (P3).
- **Commit-once guard (load-bearing — paid has no server backstop):** an in-flight
  or already-handed-off purchase is **never** resubmitted. This is the sole client
  defence against a double-mint (each mint also burns a capacity slot — §6 gate 2).
- **Network-ambiguous branch** (mirror `ClaimState.errorIsNetwork`): if
  `initiate_ticket_purchase`/the Edge Function call fails offline, the mint **may**
  have landed → copy is *"We couldn't confirm — check Tickets"*, **no auto-retry**
  (ADR-021); P3's `my_tickets()` re-query reconciles it safely.
- **Gate:** zuka-reviewer (ADR-028 conformance) + flutter verify (analyze + test +
  mutation-teeth on the commit-once invariant).

---

## 5. P3 — `my_tickets()` client wiring + PendingMeter

The truth-source after handoff. **First `my_tickets()` consumer.**

- **`lib/features/tickets/my_tickets_repository.dart`** + provider — wraps
  `my_tickets()` via `ZukaRpcClient`; retires the direct ticket read the RPC was
  built to replace. Lights up `tickets_screen.dart` (today an empty state).
- **Foreground reconciliation:** on app resume / Tickets-tab focus, re-query
  `my_tickets()`. A ticket that flipped `PAYMENT_PENDING → ISSUED` renders as a live
  ticket; the purchase controller's phase follows the server.
- **PendingMeter (bounded poll):** for a `PAYMENT_PENDING` row, show
  *"Payment processing — we'll let you know the moment your ticket's ready"* and
  poll `my_tickets()` a **bounded** number of times over a short window (e.g. ~6
  tries backing off across ~2 min), then **stop** and rest on the notify posture.
  **Never an unbounded spin** — MoMo can take ~90 min and the app will be gone.
- **Resume-PENDING branch (idempotency, client side):** if `my_tickets()` shows an
  existing `PAYMENT_PENDING` ticket for this gathering, the Detail CTA offers
  **"Resume checkout"** (re-call the Edge Function with the **existing `ticket_id`**
  → same `tx_ref`, Flutterwave dedups) rather than a fresh "Get ticket" that would
  mint again. Confirmed buildable: `my_tickets()` returns `ticket_id` + status;
  `tx_ref` is **not needed client-side** (Edge Function reconstructs it).
  - *Staleness:* with no expiry sweep yet (§6 gate 2), a lingering PENDING may
    re-open an expired Flutterwave link → handle the Edge Function's failure
    gracefully ("this checkout expired — start again"), don't crash.
- **Gate:** zuka-security (caller-scoping — `my_tickets()` is `auth.uid()`-bound;
  the client must not leak across Persons) + flutter verify.

---

## 6. Flag-ON gates (hard blockers — NOT built here)

The client is built **dark**. It must never ship *live* until **both** clear.
The default-OFF flag (P0) is the single guard between the current code and a red
line — treat it as load-bearing.

1. **Counsel sign-off** (ADR-026, NPS Act 2020) — founder action.
2. **The settlement layer** (`organiser-subaccount-split-fail-closed`) — the
   ADR-026 Alt-A organiser-direct split + fail-closed guard + subaccount schema/
   onboarding. **Currently UNBUILT**: `index.ts` sends no `subaccounts` split and
   no subaccount table exists, so today a paid charge would route to **ZUKA's own**
   account = the aggregator posture SOUL §4 forbids. Flag-ON without this is a
   red-line breach.
   - **Consequence for this spec:** the client's fail-closed UX has nothing real to
     fail against yet ⇒ **v1 fails closed POST-tap only** (map the Edge Function's
     future missing-subaccount error to the calm copy below). A **pre-tap**
     informational state needs a `gathering_detail` boolean derived from subaccount
     presence — deferred until the settlement layer exists.
3. **Capacity-slot expiry sweep** (`paid-pending-capacity-expiry-sweep`) — so
   abandoned PENDING checkouts stop permanently burning inventory. Should land
   *before/with* flag-ON.

**Fail-closed copy (post-tap, v1):** *"This organiser isn't set up to take payments
yet — free entry still works."* Calm and explanatory, **never** a red error/bug.

---

## 7. Acceptance narrative — a Kampala buyer, sandbox flag ON

1. Amina opens a gathering with a UGX 30,000 tier. Detail shows the tier and an
   armed **"Get ticket — UGX 30,000"** (flag ON in test). *(feed → detail → tier →
   CTA — the 3-tap budget; the browser is the payment rail, not a ZUKA tap.)*
2. She taps once. Commit-once arms; `initiating`. Her **real browser** opens the
   Flutterwave MoMo page (external, not a webview). She enters her Airtel number.
3. She switches back to ZUKA before approving the MoMo prompt. The app shows
   **"Payment processing — we'll let you know…"** with a bounded meter. Ticket is
   `PAYMENT_PENDING`. **The app claims nothing.**
4. **She force-kills the app** (the 2GB/3G reality). Ten minutes later the MoMo
   webhook confirms → `confirm_ticket_payment` flips the ticket to ISSUED
   server-side.
5. She reopens ZUKA → Tickets. Foreground re-query of `my_tickets()` shows a **live
   ISSUED ticket** with its ref. No lie was ever told; truth arrived from the server.
6. *Abandon path:* had she never paid, Tickets shows the PENDING with **"Resume
   checkout"** (same `tx_ref`, no second mint). Double-tapping "Get ticket" at any
   point mints nothing extra (commit-once).
7. *Fail-closed path (post-settlement-layer):* a not-onboarded organiser's tier
   returns the calm "not set up to take payments yet" copy — never a crash.

---

## 8. Sequencing & gates

| # | Slice | Track | Domain / gate |
|---|---|---|---|
| 1 | **P0** Paid-ticketing flag (default OFF) + free-path regression | F | flutter gate · zuka-reviewer (flag discipline) |
| 2 | **P1** Purchase repo → Edge Function → `launchUrl(external)` + WebView-comment fix | F | **careful** · zuka-security (money surface, JWT/secret/PII) · zuka-reviewer (ADR-034) |
| 3 | **P2** Purchase controller + `PaidPhase` state + commit-once + network-ambiguous | F | flutter gate · zuka-reviewer (ADR-028) · mutation-teeth on commit-once |
| 4 | **P3** `my_tickets()` repo/provider + PendingMeter bounded poll + resume-PENDING | F | zuka-security (caller-scoping) · flutter gate |
| 5 | **P4** Detail seam: flag-gated CTA + handoff + processing surface (+ fail-closed copy) | F | flutter gate · zuka-designer (pixels) · zuka-reality-checker (3-tap re-verify) |

Sequence rationale: the flag (P0) fences everything before any surface exists; the
write path (P1) and its honest state (P2) precede the truth-source (P3, which the
`handedOff → active` transition depends on); the visible seam (P4) lands last so
the CTA never appears before the machinery behind it is real.

**Domain routing:** primarily `flutter_client`, but the purchase surface
**touches money** — so despite being dark, P1–P4's money-touching slices carry an
explicit **zuka-security** review (the orchestrator's auto-gate ignores the
`touches_money` frontmatter flag today — backlog `orchestrator-gate-honor-money-identity-flags`
— so route it by hand, do not rely on auto-HOLD).

---

## 9. Constitutional check

- **Three proofs:** 3-tap ticket preserved (feed → detail → tier → CTA → external
  browser; re-verified at P4 by zuka-reality-checker). Zero-login discovery intact
  — the auth wall stays at the write moment, exactly as the free claim. 60s Go-Live
  untouched (organiser side).
- **SOUL §4 (not an aggregator):** the client **cannot** move money; it only opens
  a link. Flag-ON is hard-gated on the settlement split (§6). Default OFF, verified.
- **Africa-first:** "notify, don't spin" **is** the Africa-first choice — it is the
  only posture that survives app-kill / background / offline across a ~90-min MoMo
  settle (R009-F2).
- **ADR-034 §7.2:** external browser via `LaunchMode.externalApplication`, never a
  webview. Stale Edge Function comment corrected.
- **Append-only (ADR-015):** the client writes no events; state changes are the
  RPC/Edge Function/webhook's job.
- **No auto-retry (ADR-021):** network-ambiguous and failed states are
  human-re-tappable; the client never blind-retries a money call.
- **Trust non-exposure:** N/A — no trust dimensions read or shown.
- **Locked terms:** Gathering (not Event), Person (not User); money in UGX integer
  minor units.

---

## 10. Open items carried

- **Pre-tap fail-closed state** — deferred to when the settlement layer exposes
  subaccount presence via `gathering_detail` (a derived boolean); v1 is post-tap.
- **PENDING amount display** in the Tickets tab — `my_tickets()` returns no
  `amount_ugx`; the PendingMeter shows status without the figure until
  `my-ticket-receipt-rpc` (or a `my_tickets` amend) lands.
- **Resume-PENDING staleness** — a lingering PENDING with no expiry sweep may
  re-open an expired Flutterwave link; v1 handles the failure gracefully, the sweep
  (§6 gate 3) is the real fix.
- **Flag mechanism** — compile-time const recommended; if the founder later wants a
  remote kill-switch, that is a separate, reviewed change (not v1).
- **v2 enhancements (not this spec):** deep-link return (`app_links` + App Links/
  Universal Links, dependency ADR); FCM push confirmation; Realtime over the poll.
