# 03 — The API Constitution

```
2026-07-10 · Fable 5 · living directive
Scope   The API's structure, logic, and growth rules. Extends (does not
        replace) docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md (ADR-028 §4) and
        the Infrastructure Guide's Supabase-native capability map.
```

## 1 · The architectural position (verified, keep it)

ZUKA's API is **RPC-first over PostgREST**: every read and write is a named
Postgres function; the database is the API server, policy engine, and audit
log at once. This was the right call and it is now load-bearing:

- **One policy surface.** AuthZ lives in SQL (auth.uid() binding, membership
  guards, RLS) — checked once, at the data. No drift between "API layer" and
  "DB layer" because there is one layer.
- **The client mirror exists:** `ZukaRpcClient` is the single client gateway
  (timeout, error language, NO-CACHE). API and client are two halves of one
  contract.
- **Edge Functions are for the outside world only** (Flutterwave webhook +
  payment initiation — secrets and third-party calls). Business logic never
  moves there.

Do not introduce a middle tier. The Migration Ladder (Infrastructure Guide)
names the observed metrics that would ever justify one.

## 2 · The API surface today (by domain)

| Domain | Functions (migration refs) | Caller |
|---|---|---|
| Identity | `register_person` (20260710090000) | authenticated |
| Gathering lifecycle | `create_gathering` · `publish_gathering` · `go_live` (140001–3, ends_at rev 120004) | organiser |
| Discovery | `discovery_feed` · `discovery_feed_nearby` (+tier pricing, anon caps 110000) | **anon** (capped) |
| Ticket commerce | `initiate_ticket_purchase` (rate-limited rev) · `confirm_ticket_payment` · expiry sweep (pg_cron) · S026 vendor-reject wrapper + client-REVOKE'd `_issue_pending_ticket` engine | authenticated / service |
| Tiers | `create_tier` · `create_vendor_tier` (crosswalk) | organiser |
| Check-in / scanner | `check_in_ticket` (NO-CACHE, PIN-throttled) · scanner session + manifest + offline sync (1700xx, 1000xx) | staff / anon+PIN |
| Vendor | company/team setup · terms + menu templates (save/import, versioned) · credentials (+category) · `vendor_feed` · status toggle · commission ledger fns | vendor / organiser |
| External | Edge: `flutterwave-webhook` (sig-verified) · `initiate-flutterwave-payment` | Flutterwave / client |

Gap (RS026-F2): **no vendor-facing "open vendor tiers" read RPC** — a vendor
console prerequisite; tier_id currently arrives out-of-band.

## 3 · The thirteen API laws (extracted from what the chain already enforces)

1. **Every function is SECURITY DEFINER with explicit REVOKE + minimal GRANT**,
   verified by effective ACL (`has_function_privilege`), never by reading the
   migration text.
2. **Identity is `auth.uid()`** (or the JWT claim), never `current_user`.
3. **Anon gets read-only, capped surfaces** — every anon-callable read has a
   hard LIMIT clamp and no unbounded parameter (S014's standing rule).
4. **Server computes money.** Prices resolve server-side from tiers; the
   client sends intents, never amounts. UGX BIGINT minor units.
5. **Events are the last mutation** in a transaction; new event types are
   registered in the Bible's event registry same-commit (ADR-015).
6. **Errors speak ZK-SQLSTATE:** custom codes (`ZK429` velocity, `ZK423` PIN
   lockout, …) + standard codes, mapped to human copy in exactly one client
   place. **The registry rule:** a new ZK code lands in the same commit as a
   `ZukaRpcClient.mapPostgrestError` case + a session-review note — an
   unmapped code in production is a stale map (the client already breadcrumbs
   it to Sentry).
7. **Idempotency by design** where retries are plausible: keyed inserts
   (`ON CONFLICT` — register_person), state-machine guards (confirm payment),
   partial UNIQUE indexes (double-issue). A blind client retry must never
   double-charge or double-issue.
8. **Concurrency is proven, not asserted** — any new lock/cap/race claim gets
   a scenario in the s018 concurrency harness.
9. **Two trust domains never share one readable table** (RS024). If a row
   class differs in who may see it, it gets its own table + RLS + read RPC;
   adding a row class to an existing table triggers the pre-build
   reader-sweep (`_TEMPLATE §4a`, ratified 49624f7).
10. **Read RPCs are shaped for the screen** (feed functions return
    render-ready rows, pre-sorted, cheap on 2GB/3G) — no chatty
    N+1 client composition. One screen ≈ one read RPC.
11. **NO-CACHE functions are named in one client constant** (`kNoCacheRpcs`);
    any new admission-verification RPC joins it in the same PR that creates it
    (ADR-021).
12. **PII stays out of `domain_events` payloads** — by-reference only
    (S011 rule; ADR-025 posture).
13. **Versioning is additive.** PostgREST functions are not URL-versioned:
    evolve by adding optional parameters with defaults or new functions
    (`_v2` suffix as last resort); never repurpose an existing signature.
    Deprecate the old (the `issue_ticket` deprecation, 180003, is the
    house pattern: keep, hard-fail, point to the successor).

## 4 · Growth map (what the API adds next, in order)

1. **Attendee purchase surface (proof 3 UI)** — no new API: the client
   finally consumes `initiate_ticket_purchase`/`confirm_ticket_payment` +
   the payment Edge Function. Client-only sessions.
2. **Vendor open-tiers read RPC** (RS026-F2) + vendor console reads.
3. **Ticket transfer/gift engine** — specified in Vol 14, unbuilt (the
   secondary-marketplace triage confirmed). `transfer_ticket()` +
   `accept_transfer()` + events; gift loop (ratified concept) rides on it.
4. **Communication OS Phase A** — `publish_announcement()` +
   `announcement_feed()` + **the first Realtime surface** (see 04). Realtime
   enters the stack here, nowhere earlier.
5. **Presence/attendance reads** for organiser live dashboards (crowd meter —
   Vol 25's "live system is the brand").
6. Dormant until triggers: pg_graphql (a web dashboard would justify it),
   pgmq consumers beyond the outbox, SMS fallback RPCs (Africa's Talking —
   required before scale per SOUL red line 6).

## 5 · Anti-patterns (reject in review)

- A client `.from('table').select()` outside the identity-path exception —
  reads go through RPCs (the one sanctioned exception: `person_select_own`).
- An Edge Function that contains business rules.
- A "flexible" JSON-arg mega-RPC (`do_action(action, payload)`) — every verb
  is a named function or it can't be REVOKE'd, rate-limited, or reviewed.
- Client-supplied prices, client-supplied clocks deciding admission/expiry
  (the S012/S013 scanned_at clamp lesson).
- A new table without FORCE RLS + explicit write REVOKE in the same migration.
