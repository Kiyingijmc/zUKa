# ZUKA — Concept Document
# Smart Bucket Reconciliation (resolving a V4↔V7 name clash)

> **Type:** Reconciliation Concept · **Tier:** 2 (name-clash resolution)
> **Status:** Proposed · **Authority:** ZukaBibleV4 governs the term "Smart
> Bucket." This concept resolves the clash and proposes V7's richer reading as a
> FUTURE EXTENSION, not a redefinition. Feeds V4 via ADR.

---

## 1. The Clash

Both documents use "Smart Bucket" — for related but different things:

```
V4 (canonical, Vol 14):
  Smart Bucket = the ENTRY mechanic. A persistent per-person QR that INVERTS
  scanning: the attendee presents one bucket QR; the server matches it to a valid
  ticket for THIS event and admits them. The bucket is the key; the server holds
  the lock. Focus: frictionless entry, anti-fraud, the closed ticketing system.

V7:
  Smart Bucket = a secure, context-aware CONTAINER of all of a participant's
  rights, proofs, permissions, reservations, and operational tokens (tickets,
  food-order tokens, parking passes, delivery tokens…), that answers authorised
  scans with the minimum info. Focus: a universal operational wallet.
```

These are not contradictory — V7's is a **superset** of V4's. But two definitions
of one term is exactly the drift the Canonical Language Dictionary (Vol 03)
forbids. This concept fixes it.

---

## 2. The Resolution

```
"Smart Bucket" KEEPS its V4 meaning as canonical: the per-person entry/credential
mechanic with the inverted-scan + server-side matching + rotating token.

V7's richer "container of all operational tokens" is recognised as a FUTURE
EXTENSION of the same bucket — the bucket GROWS from holding entry rights to
holding other operational tokens (order tokens, delivery tokens, parking) over
time. It is the SAME bucket, extended in scope — NOT a different thing wearing
the same name.

So: one definition, one entity, an extension path. The Dictionary (Vol 03) gets a
single Smart Bucket entry; this concept is the roadmap for extending it.
```

---

## 3. The Extension Path (V4 bucket → V7-style operational container)

```
TODAY (V4, Vol 14): the bucket holds ENTRY rights.
  present bucket QR → server matches a valid TICKET → admit.

EXTENSION 1 — ORDER TOKENS (pairs with the Vendor Marketplace concept):
  when in-app ordering ships, a paid order places a collection/delivery TOKEN in
  the same bucket. A vendor's scanner asks "does this bucket have an order for
  me?" → the bucket answers minimally (order #, table, ready) — nothing else.

EXTENSION 2 — OPERATIONAL TOKENS:
  parking pass, VIP access, drink tokens, backstage — each an item the bucket
  holds and reveals only to an authorised scanner in the right context.

EXTENSION 3 — CONTEXT-ISOLATED REVEAL (V7's best idea, kept):
  a scan answers ONLY the question the scanner is authorised to ask. A food
  vendor scanning the bucket sees the food order and nothing else; the ticket,
  parking, ride token "disappear" from that scan's view. (Least privilege +
  V4 contextual-blindness, they agree.)
```

Each extension is gated by the feature that needs it (ordering needs the vendor
marketplace live first, etc.) — not built up front.

---

## 4. Constraints (V4 governs — and V7 agrees on most)

```
- THE BUCKET NEVER INITIATES (V7 Principle 11): it only answers authorised scans.
  No notifications, no predictions, no nudges from the bucket. Pure responder.
- ROTATING TOKEN (Vol 14): the bucket's QR rotates; it represents the bucket, not
  its contents. Rotation on state change / high-risk scan / manual refresh.
- ONE SCAN, ONE ANSWER (V7 Principle 24 + V4): the scan answers "does this bucket
  satisfy my context?" YES/NO + minimum info — never "show me the bucket."
- LEAST PRIVILEGE + CONTEXT ISOLATION: every scanner is sandboxed to its context;
  sees only what it's authorised to (V4 scanner binding + V7 isolation, aligned).
- PROVENANCE (ADR-015): every bucket item traces from creation to expiry; the
  bucket's contents are event-sourced.
- RLS (V4 security): who can place/read a bucket item is enforced at the database,
  not just the app.
```

---

## 5. New Concepts This Introduces (for eventual ADR)

```
ENTITIES (proposed — extend the V4 bucket, don't replace it):
  BucketItem      a held right/proof/token in a person's bucket. (person_id,
                  kind[ticket|order_token|access|proof], scope[event], status,
                  valid_from, valid_to, provenance_ref). Tickets are the first kind.
  ScanQuery       an authorised scanner's question against a bucket (scanner
                  capability + context → match? → minimal answer). Logged.

EVENTS (append-only, ADR-015):
  BucketItemAdded · BucketItemRevealed (to an authorised scan) ·
  BucketItemConsumed · BucketItemExpired

REUSED: the V4 Smart Bucket entry mechanic + rotating token + matching engine
(Vol 14), scanner capability (Scanner Pro concept), RLS, contextual-blindness.
```

---

## 6. MVP Cut Lines

```
PHASE 1 — NO CHANGE: the V4 bucket holds entry rights, exactly as Vol 14. Ship
  that. This concept changes NOTHING at MVP except locking the vocabulary.
PHASE 2 — ORDER TOKENS: when vendor ordering ships, extend the bucket to hold
  order/collection tokens (Extension 1).
PHASE 3+ — OPERATIONAL TOKENS + full context-isolated reveal (Extensions 2-3).

The point of this concept is mostly RECONCILIATION (one definition) + a roadmap,
not new MVP build. The vocabulary fix is the immediate deliverable.
```

---

## 7. Open Questions

```
- Dictionary update: add the single reconciled Smart Bucket entry to Vol 03 via
  ADR (the one place the term is defined).
- Confirm the extension path doesn't bloat the MVP bucket — Phase 1 is unchanged.
- Order-token reveal vs the vendor-direct money model: the bucket holds an order
  TOKEN (proof of a paid order), not money — consistent with NPS-Act posture.
```

---

> **Smart Bucket Reconciliation — Concept (Tier 2)**
> One term, one definition: the V4 entry mechanic. V7's "operational container"
> is the SAME bucket, extended over time — never a rival. Vocabulary locked,
> roadmap drawn.