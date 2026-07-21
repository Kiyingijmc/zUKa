# Brainstorm writeup — Paid ticket purchase client

> **Companion to:** `2026-07-20-paid-ticket-purchase-client-brainstorm-KICKOFF.md`.
> **What this is:** the converged output of the paid-ticket purchase *client*
> brainstorm. Design directions considered, the recommended shape, and the open
> decisions the founder still owes. **No migrations, no Dart shipped this session.**
> Next step is a spec, then an F-track build session.
> **Backlog row:** `paid-ticket-purchase-client-brainstorm` (F, inbox).

---

## 1. The problem, stated straight

The **backend** made the hard bet already (S007+): server-derived price, `tx_ref`
on a `PAYMENT_PENDING` ticket, the Flutterwave secret isolated in one Edge
Function, and payment truth arriving **only** via `flutterwave-webhook →
confirm_ticket_payment`. The **client** is deliberately the dumb, untrusted half:
it starts a purchase, hands the user out to a real browser, and **must never claim
to know whether payment succeeded**.

So the real design problem is *not* "wire up a payment button." It is: **render
trustworthy UI on top of a truth the client does not hold and cannot hold, on a
device that will be backgrounded / killed / offline when the truth finally arrives
— without lying and without spinning forever.** Everything else (button location,
fail-closed copy, idempotency) is downstream of getting that posture right.

Above all of it sits a regulatory gate that may mean the honest output is a client
we *build but do not light up* yet.

### Grounding confirmed in real files (not assumed)

- **Seam:** `lib/features/discovery/gathering_detail_screen.dart:496–514` — today
  a *disabled* `'Get ticket — UGX …'` button captioned *"Paid tickets open soon —
  free entry works now."*
- **Pattern to mirror:** the free-claim pair —
  `lib/features/tickets/ticket_claim_repository.dart` (RPC via `ZukaRpcClient`,
  never raw `supabase.rpc`) + `ticket_claim_providers.dart` (hand-written Riverpod
  per ADR-028 §1; `ClaimPhase` enum + immutable state + **commit-once guard**).
- **Greenfield confirmed:** `url_launcher` is declared (`pubspec.yaml:68`) but has
  **zero** usage in `lib/`; no `app_links`/deep-link config on either platform;
  no `my_tickets()` client caller; no client Realtime or polling anywhere.
- **`initiate_ticket_purchase` has NO dedup** (`20260630180001_...sql`): every
  call does `tickets_sold = tickets_sold + 1` and mints a fresh PENDING + `tx_ref`;
  the slot is released only by a `pg_cron` expiry sweep the migration itself flags
  as *"not built this session."* Unlike free (server-idempotent via `ZK409`), paid
  has **no server backstop**.
- **ADR-030 is SUPERSEDED by ADR-034 (2026-07-20).** The external-browser posture
  survives intact (ADR-034 T1); the file says *"do not cite this ADR for new
  work — cite ADR-034."*

---

## 2. Directions considered

### The async gap (the product heart) — two directions

- **A. "Notify, don't spin" (CHOSEN).** The `https://zuka.app/checkout/return`
  redirect is a UX courtesy, **never** payment truth. On return the ticket is
  still `PAYMENT_PENDING`; the client says so honestly and discovers the ACTIVE
  transition from the **server** (`my_tickets()` re-query on foreground + a
  *bounded* poll). Survives app-kill / background / offline across a ~90-min MoMo
  settle (R009-F2). Also the *smaller* build.
- **B. Optimistic poll-on-a-return-screen (REJECTED).** Feels snappier when MoMo
  is fast, but structurally invites the "confirming…" lie and collapses the moment
  the app dies mid-wait — the common case on a 2GB/3G phone, not the edge. And it
  would cost App Links / Universal Links infra + an `app_links` dependency (a new
  ADR) *just to make the return trip fire at all*, because Flutterwave redirects to
  an **https** URL that a `zuka://` custom scheme cannot catch.

### The counsel gate — two directions

- **Build now, dark (CHOSEN, refinement-pending).** The subaccount/hosted-checkout
  bet is already placed in the shipped backend; the client is the thin consuming
  layer, so building it now adds ~no new regulatory exposure. Ship *live* stays
  blocked on counsel.
- **Spec-only, don't build (REJECTED, "posture-might-collapse").** Correct only if
  we believed counsel might reject the whole subaccount/aggregator posture rather
  than refine it — in which case even the backend bet is provisional. Founder's
  read: refinement-pending, so build.

---

## 3. Recommended shape (v1)

**Two gates, both must hold before a real buyer pays:**
1. **Global paid-ticketing feature flag, default OFF** — the *counsel gate*. Flips
   ON only on qualified-Ugandan-counsel sign-off recorded in ADR-026 (SOUL #4,
   CLAUDE.md §8).
2. **Per-gathering fail-closed** on a missing organiser Flutterwave subaccount
   (ADR-026). Free/RSVP (`price_ugx=0`) is untouched by either gate.

**The client, concretely:**

1. **Cite ADR-034**, not ADR-030. External browser via `url_launcher`
   `LaunchMode.externalApplication` — **never a webview** (anti-phishing, §7.2).
   **Fix in-place** the Edge Function's stale `"WebView"` comment.
2. **Seam + pattern:** replace the disabled stub at `gathering_detail_screen.dart:496–514`;
   mirror the free-claim repository + hand-written-Riverpod pair.
3. **New surfaces:**
   - `paid_purchase_repository.dart` — `initiate_ticket_purchase` (→ ticket_id,
     ticket_ref, amount_ugx, tx_ref) → `initiate-flutterwave-payment` Edge Function
     with that ticket_id (→ checkout link) → `launchUrl(external)`.
   - `paid_purchase_providers.dart` — phases mirroring `ClaimState`:
     `idle → initiating → handedOff` (browser open, PENDING) → `active`
     (server-discovered) / `failed` / `abandoned`, plus the network-ambiguous
     branch (offline mid-initiate → "check Tickets", no auto-retry — ADR-021).
   - **First `my_tickets()` client wiring** — repository + provider; this flow is
     its first consumer.
4. **Async-gap resolution:** on foreground/return, re-query `my_tickets()`. Still
   PENDING → calm *"Payment processing — we'll let you know the moment your
   ticket's ready"* + a **bounded** PendingMeter poll (a few tries over a short
   window, then rest on the notify posture — never spin forever). ACTIVE flips the
   UI. **No deep link, no `app_links`, no new ADR, no FCM/Realtime for v1.**
5. **Idempotency:** because the RPC has no dedup —
   - **Client commit-once guard is load-bearing** (mirror the free-claim guard) —
     kills same-session double-mint.
   - **On return, RESUME an existing PENDING** rather than mint again: detect via
     `my_tickets()` and re-call the Edge Function with the *existing* ticket_id
     (same `tx_ref`; Flutterwave dedups). Show "resume checkout", not "Get ticket".
   - The `purchase-idempotency-key` backlog item is **NOT a client prerequisite**.
6. **Fail-closed UX:** a calm, explanatory state ("This organiser isn't set up to
   take payments yet — free entry still works"), never a red error. Prefer a
   read-side signal so the button renders informational *before* a dead-end tap.
7. **Tap budget:** feed → detail → tier select → "Get ticket" (browser handoff).
   Within the 3-tap proof spirit; the browser round-trip is the payment rail, not
   extra taps in ZUKA's chrome.

---

## 4. Post-brainstorm contract checks (resolved 2026-07-21)

The two owed backend-contract checks were run against the real migrations/Edge
Function. Both resolved — one favourably, one into a **major finding**.

- **`my_tickets()` content — RESOLVED FAVOURABLY.**
  `20260711110002_fn_my_tickets.sql` returns `ticket_id`, `status` (its WHERE
  includes `PAYMENT_PENDING`), `gathering_id`, `gathering_title`, etc. It does
  **not** return `tx_ref` — but the resume-PENDING branch does **not need it**:
  resume re-calls `initiate-flutterwave-payment` with the **ticket_id**, and the
  Edge Function reconstructs the checkout from the `tx_ref` it reads off the ticket
  server-side (confirmed in `index.ts:107`). So the resume branch is buildable with
  **no change to `my_tickets()`**. (Caveat: it returns no `amount_ugx` for a PENDING
  row — that display need is the separate `my-ticket-receipt-rpc` backlog item, not
  this flow's blocker.)

- **`gathering_detail` fail-closed pre-check — RESOLVED, but blocked upstream.**
  `20260711110001_fn_gathering_detail.sql` exposes **no** subaccount/settlement
  field (gathering + venue + attendee tiers only). A pre-tap informational
  fail-closed state would need a new derived boolean — **but there is nothing to
  derive it from** (see the major finding). So client v1 can only fail-closed
  **post-tap** (map the Edge Function's failure to calm copy); a pre-tap state
  waits on the settlement layer.

### ⚠ Major finding — the ADR-026 subaccount split is NOT built

The kickoff treated the backend as "fully built (S007)" and the *"fail closed if
the organiser has no Flutterwave subaccount"* rule as an existing contract. Direct
read of the code says otherwise:

- **No subaccount schema** anywhere (`grep -ril subaccount supabase/migrations` →
  nothing).
- **The live Edge Function sends no `subaccounts` split** (`index.ts:126–134`) and
  has **no fail-closed-on-missing-subaccount guard** — it fails closed only on
  non-owner / non-PENDING / missing-tx_ref. Its `vendor_exclusion.test.ts` even
  documents *"there are ZERO `subaccounts` keys today"*.

So the ADR-026 **Alt-A organiser-direct split — the very mechanism that makes ZUKA
not a payment aggregator — is unbuilt.** In the current backend a paid charge would
route to **ZUKA's own** Flutterwave account with no split. Consequences:

1. **flag-ON is gated on building a whole settlement layer**, not just on counsel:
   subaccount schema + onboarding + the split in the Edge Function + the
   fail-closed guard. This is large backend work, not a small guard.
2. **The default-OFF flag is load-bearing against a red line:** if it ever flipped
   ON in today's state, buyer money → ZUKA = the aggregator posture SOUL #4 and
   ADR-026 forbid. The flag is not merely a compliance courtesy; it is the thing
   standing between the current code and a red-line breach.
3. The client fail-closed UX has nothing real to fail-closed against until this
   lands — reinforcing "client v1 fails closed post-tap only."

This does **not** block building the client dark. It sharpens the reality check:
the binding constraint on *earning a shilling from paid tickets* is **counsel +
the unbuilt settlement layer**, not the Flutter client.

## 5. Open decisions / gates the founder still owes

1. **Counsel go/no-go to FLIP THE FLAG** (ADR-026 sign-off recorded).
2. **Build the ADR-026 organiser-subaccount split + fail-closed guard + onboarding**
   — the not-an-aggregator mechanism, currently unbuilt (major finding above). A
   hard flag-ON gate; payment_rails-domain (careful + zuka-security + zuka-legal).
   *No backlog row exists yet* — recommend filing one; not filed unilaterally
   because it is a payment-rails architectural sequencing call.
3. **Capacity-slot expiry sweep** — filed 2026-07-21 as
   `paid-pending-capacity-expiry-sweep` (flag-ON gate; distinct from S074
   idempotency).
4. **Fail-closed pre-check** — deferred: client v1 fails closed post-tap; a pre-tap
   state waits on gate #2's settlement layer.

---

## 6. Next steps

1. **Spec** — DONE: `docs/superpowers/specs/2026-07-21-paid-ticket-purchase-client-design.md`
   (P0 flag → P1 write path → P2 controller → P3 `my_tickets`/PendingMeter → P4
   seam; both contract checks resolved; two flag-ON gates encoded in its §6).
2. **F-track build session** off the spec — flag defaults OFF; free path untouched.
3. **Founder decision** on the two flag-ON gates in §5: (a) file/sequence the
   ADR-026 subaccount-split + fail-closed build (unbuilt, red-line-adjacent), and
   (b) counsel sign-off. The `paid-pending-capacity-expiry-sweep` gate is filed.
