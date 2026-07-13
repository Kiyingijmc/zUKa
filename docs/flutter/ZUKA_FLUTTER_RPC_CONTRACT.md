# ZUKA — Flutter RPC Client Contract

**Purpose:** every Supabase RPC call from Flutter goes through one wrapper,
never a raw `supabase.rpc(...)` scattered in widget/provider code. This is
the client-side mirror of the backend's own "one policy resolver, checked
once" discipline (`ZUKA_DESIGN_LIVING_DOC.md` §0 contract 4). It exists so
the NO-CACHE rule, the error-language mapping, and idempotency handling are
each correct in exactly one place, not re-implemented per screen.
**Status:** Living reference — grows as new RPCs and error codes ship.
**Depends on:** ADR-028 (the wrapper lives at `lib/core/rpc/`), ADR-021
(the NO-CACHE rule this wrapper enforces).

---

## 1. The one rule that must never be violated: NO-CACHE

Per **ADR-021 Rule 2** (verbatim scope): `check_in_ticket()` **and any future
admission-verification RPC** must never be cached, at any layer, ever —
"All layers — Cloudflare, CDN, application, client." This is a fraud control,
not a performance preference: the rotating `qr_token` only protects against
ticket cloning if every scan reads live database state.

```dart
// lib/core/rpc/zuka_rpc_client.dart
const kNoCacheRpcs = {
  'check_in_ticket',
  // any future admission-verification RPC gets added here on day one of
  // the migration that introduces it — not discovered later.
};
```

**What this means concretely in Flutter:** no `FutureProvider` wrapping a
`kNoCacheRpcs` call may use `.family` result memoization beyond the single
in-flight call, no local Hive/SharedPreferences persistence of its response,
and no Riverpod `keepAlive`/cache-lifetime tuning that would let a stale
result be reused. Every call is a fresh network hit or it fails loud
(offline → explicit "can't verify offline" state, never a stale "looks
valid" cached response — the reality-checker's own read of the offline
scanner problem, ADR-023, is that offline admission uses the **manifest**,
a different, explicitly-designed-for-offline-use mechanism, not a cache of
`check_in_ticket()`'s own response).

**Discovery is the opposite case, and both are correct:** `discovery_feed()`
is cached at the **Cloudflare edge** in production (ADR-021 Rule 1, 30s TTL)
— the Flutter client does *not* need its own network-level cache on top of
that. The client *does* need a **last-successful-response store** purely for
the offline fallback UI `ZUKA_DESIGN_LIVING_DOC.md` §1 mandates ("Offline:
render last-cached feed from storage with a quiet... ribbon"). Keep these
conceptually separate: one is a performance cache (Cloudflare's job, not
Flutter's), the other is an offline-display fallback (Flutter's job,
explicitly required by the design doc, not a stale-data risk since it's
visually marked as last-known-good, never presented as live).

## 2. Error language — the `ZK4xx` convention + standard Postgres codes

The backend already uses a real, established custom-SQLSTATE convention —
document it here so the client maps it correctly instead of falling through
to a generic error:

| SQLSTATE | Meaning (real, from the backend) | Human copy (Part IV "Unified Error Language") |
|---|---|---|
| `ZK429` | Velocity/rate-limit rejection (HTTP-429-flavoured) — e.g. `initiate_ticket_purchase`'s purchase-rate limit (S010) | "You're going a bit fast — try again in a moment." |
| `ZK423` | Locked out (HTTP-423-flavoured) — the PIN-throttle primitive (S013), e.g. scanner PIN entry | "Locked for a few minutes after too many tries — wait and try again." |
| `ZK409` | Already claimed (HTTP-409-flavoured) — one free ticket per Person per gathering (`claim_free_ticket` dedupe, S028) | "You already have a free ticket for this gathering." |
| `ZK410` | Sold out (HTTP-410-flavoured) — a tier's capacity is exhausted; raised by BOTH `claim_free_ticket` and the paid engine behind `initiate_ticket_purchase` (S029). The backend message carries no raw count — render this copy, never the message. | "That ticket type just sold out." |

Standard Postgres/PostgREST codes that will show up regardless of ZUKA-
specific ones — map these generically, don't invent ZUKA-flavoured meaning
for them:

| SQLSTATE | Meaning | Human copy pattern |
|---|---|---|
| `P0001` | Generic `RAISE EXCEPTION` — the message text itself is usually already human-relevant (backend authors write these deliberately) | Surface the RPC's own message text; don't re-wrap it generically. |
| `23505` | `unique_violation` | Context-specific ("Someone else just claimed that ticket" — the exact example already named in Part IV). |
| `23514` | `check_violation` | A business-rule rejection (e.g. invalid state transition) — surface as "That's not something you can do right now," never the raw constraint name. |
| `42501` | `insufficient_privilege` (RLS/REVOKE denial) | Never expose that this happened — RLS denials should be rare/impossible for legitimate client calls; treat as an app bug, log to Sentry, generic "Something went wrong" to the user. |

**Rule:** the wrapper inspects `error.code` (Supabase surfaces the Postgres
SQLSTATE), checks it against this table first, and only falls back to a
generic "Something went wrong, try again" for anything unmapped — which
should also fire a Sentry breadcrumb with the raw code, since an unmapped
code showing up in production means this table is out of date.

## 3. Idempotency — money-moving RPCs

`initiate_ticket_purchase` and `confirm_ticket_payment` already carry
backend-side idempotency (keyed on `tx_ref`; a repeat call against a
terminal state is a no-op, not a duplicate charge — S007/S009). The Flutter
client's job is narrower but still real: **never let a double-tap on "Buy"
generate two separate `initiate_ticket_purchase` calls with two different
client-generated references.** Disable the buy button on tap, re-enable only
on a definitive response (success or a mapped error), and if a retry is
needed after a timeout, retry the *same* logical request rather than
starting a fresh one. This is standard "disable on submit" UI hygiene, not a
new mechanism — stated explicitly here because a duplicate-tap race is
exactly the kind of thing that's invisible in a demo and real at a real
event with a real crowd and real 3G latency.

## 4. What this wrapper is not

It does not retry silently on failure (Part IV's "Robust RPC Integration"
named retry policy as a real need — but a blanket auto-retry on a payment
RPC is dangerous; retries are per-RPC-category decisions, not a global
default). It does not implement the offline **manifest** sync (that's
ADR-023's job, a separate, larger piece of work scoped to the scanner
screen, not this wrapper). It is not a state-management library — it sits
underneath Riverpod providers (ADR-028), which call it and handle loading/
error/data state on top.

## 5. Read-RPC output bounds (the ceilings the UI must design around)

Every ZUKA read RPC is **bounded** (API law 3 — no unbounded anon/authenticated
read). The purchase/ticket build must treat these caps as part of the contract,
not surprises:

| RPC | Cap | What the UI must know |
|---|---|---|
| `gathering_detail(uuid)` | **≤ 8 attendee tiers** (the 8 *cheapest* active non-vendor tiers, ordered `price_ugx, tier_name`) | A gathering with >8 attendee tiers renders only its cheapest 8 on the Detail screen — a 9th+ tier is **silently absent**. This is a deliberate MVP bound (S029); if a real gathering ever needs >8 visible tiers, that is a backend change (raise the LIMIT / paginate), not a client workaround. Vendor tiers are excluded entirely (reader-sweep, law 9). |
| `gathering_detail(uuid)` — sold-out shape | per tier: `is_sold_out` BOOLEAN **always**; `remaining` present **only** as a true count in **1..10**, else `NULL` | Render "sold out" from `is_sold_out`; render "N left" **only** when `remaining` is non-null (a real 1..10 fact). `NULL remaining` means either >10 left, unlimited capacity, or sold out — never infer a number from its absence. The backend never puts a raw inventory count on the wire (founder ruling ②); do not reconstruct one. |
| `my_tickets()` | **≤ 100 tickets** (PAYMENT_PENDING/ISSUED/CHECKED_IN/REFUND_QUEUED; upcoming-first) | The Tickets tab shows at most 100 active/held tickets. **`REFUND_QUEUED` (S030): the buyer's payment was verified but the tier filled before the late webhook landed — a refund is owed and a human is processing it.** Render it as a distinct "refund pending" state (copy says *refund*, never credit/balance/wallet — legal condition); it disappears once the refund is executed (→ REFUNDED, which is not returned). Other terminal/transfer states (EXPIRED/REFUNDED/GIFT_*/…) are intentionally not returned yet (a later feature). |
| `gathering_detail(uuid)` — visibility | returns a row **only** when the gathering is discoverable **and not a DRAFT** | An unpublished/DRAFT gathering returns **zero rows** to anon (RS029-F2 floor). All post-publish statuses (PUBLISHED/ACTIVE/LIVE/ENDED/CLOSED/CANCELLED) **are** returned so the client can render the honest ENDED/CANCELLED banner — branch on `status`, don't assume a returned row is purchasable. |

## 6. Write RPCs the organiser flow calls

The Go-Live flow (`create_gathering` → `create_tier` → `publish_gathering` →
`go_live`) writes through these. Wrap every one in `ZukaRpcClient` — never a raw
`supabase.rpc` in a widget/provider.

### `create_tier(p_gathering_id uuid, p_tier_name text, p_price_ugx bigint, p_capacity int) → uuid` — F006

Creates one `gathering_tier` row and returns its id. SECURITY DEFINER,
auth-bound to `auth.uid()`, **ownership-guarded** (only the gathering's organiser
may call it), **8-tier-capped** (Vol 14 Ch2 — the 9th raises `23514`), emits
`GatheringTierCreated` (ADR-015). Grant posture verified live: `authenticated`
EXECUTE = t, `anon` = f.

| Property | Contract the client MUST honour |
|---|---|
| **NOT idempotent** | Unlike `register_person` (`ON CONFLICT`), `create_tier` has **no conflict key**. A dropped response + a re-tap creates a **DUPLICATE tier**. The client enforces **commit-once**: a row that has returned a `tier_id` is *never* resubmitted, and N tiers are N separate non-atomic calls (tier 3 can fail after 1–2 land) — track per-row state, never "retry the whole list". **No blanket retry** (ADR-021 — the `40001` retry-once is `register_person`-specific; it does NOT generalise here). |
| **`p_price_ugx` is BIGINT integer UGX** | Whole shillings (SOUL.md; UGX has no subunit). Parse the field to `int` (`parseIntField`) or reject — **no `double`/`num`/float anywhere on the price path**. The client rejects decimals/separators/negatives/blank BEFORE the call; the RPC's `23514` (`price_ugx >= 0`) is a **backstop, not the first line of defence**. `0` renders **"Free"**, never "UGX 0" (PriceText law). |
| **`p_capacity` null = unlimited** | Blank field → `NULL`. Same integer parser as price. The schema permits `capacity = 0` (a tier sold out from birth → `ZK410` on first claim) — the **client rejects 0**; `create_tier` does not. |
| **⚠ `p_tier_name` is LOAD-BEARING, not a label** | `claim_free_ticket` and the paid path's `_issue_pending_ticket` derive the ticket's class: `ticket_type := lower(tier_name)`, kept iff it is one of **`standard · group · table · vip · streaming · comp · staff`**, else coerced to `standard`. So a tier literally named **"Comp"** or **"Staff"** mints comp/staff tickets. This is the deliberately-open S007/S008 `ticket_type`-FK gap — do **not** "fix" it in the client, but any tier-naming UI must know those seven names are magic. `General entry` (the Skip default) → `standard`, the intended safe class. |
| **Legal states** | Accepts `DRAFT/PUBLISHED/ACTIVE/LIVE`; rejects `CANCELLED/ENDED/CLOSED` (`23514`). So a tier can be added **even after go-live** — the R1 recovery path (a gathering that went live with no tier is still fixable). |
| **Listed price only — no rail** | This sets a *listed* price; **no funds move, no payment rail is touched**. Ticket money settles via Flutterwave; ZUKA is not an aggregator (NPS Act 2020). |
| **Error codes** | `insufficient_privilege` (not signed in / not the organiser / no Person) → treat as app-state error, re-auth; `no_data_found` (gathering id unknown); `23514` (`check_violation`: bad price/capacity sign, dead status, or the 8-tier cap) → surface "That's not something you can do right now," never the raw constraint. Network/timeout → the submit-ambiguity posture (honest copy, no auto-retry, human re-checks). |

Consistency note: `gathering_detail` returns only the **8 cheapest** attendee
tiers (§5) and the cap here is **8**, so nothing an organiser creates through
`create_tier` can be silently invisible on the attendee Detail screen.
