# Adjudication — "Event Platform · Complete Backend Architecture" brain-dump

> **Date:** 2026-08-07 · **Type:** Brainstorm output (triage + adjudication)
> **Status:** Design approved (founder, this session). Adjudication only — this
> spec records verdicts and routes survivors; it designs nothing.
> **Authority:** Subordinate to SOUL.md + ZukaBibleV4. This spec proposes; the
> ADR process disposes. It does **not** amend the Bible.
> **Provenance:** Externally-produced architecture document ("Event Platform —
> Complete Backend Architecture, Version 1.0, Status: Design baseline"), pasted
> 2026-08-07 in two parts (§1–§11 then §11–§20 + Appendices A/B). Written for a
> **Nigeria/West-Africa** ticketing marketplace on a Kafka + Kubernetes
> microservices stack. Not a ZUKA document and never was.
> **Method:** triage-then-route, following the 2026-07-06 settlement precedent
> (`2026-07-06-settlement-triage-phase2-fulfilment-design.md`).
> **Anchors:** ADR-016 (modular monolith) · ADR-015 (append-only) · ADR-014
> (revocation is human) · ADR-021 (caching) · ADR-023 Addendum A (scanner
> offline) · ADR-026 (+ S065 collection addendum) · Infrastructure &
> Technology Guide (Migration Ladder) · Vol 11 (Trust OS) · Vol 20
> (Infrastructure & Connectors) · Vols 21–22 (Security / Testing & Chaos).

---

## 1. Why this document exists

A large, well-written, internally coherent backend architecture was pasted into
the project. It is competent work for the platform it was written for. It is
also **not ZUKA's architecture**, and roughly two thirds of it either collides
with a ZUKA red line or re-litigates a decision the project already made with a
recorded trigger.

Absorbing it by hand each time it resurfaces is waste. This document adjudicates
all twenty sections and both appendices **once**, so that:

1. the three red-line collisions are recorded with the source's own wording, and
2. the genuinely useful imports are routed to a home that tracks them.

**This spec is the citation.** If this architecture — or one shaped like it —
is proposed again, the answer is a link to a row in §3, not a fresh brainstorm.

### 1.1 Scope boundary (explicit)

Sub-project **A** adjudicates and routes. It **does not design the imports**.
Each import lands as a tracked row in an owning register or concept, and is
designed later in its own spec → plan → build cycle (sub-projects B, C, D, per
the decomposition agreed this session). A row created here is a commitment to
*track*, not a commitment to *build*.

### 1.2 Two standing founder notes this adjudication answers

This document did not arrive in a vacuum. Two entries in `docs/NOTES.md` ask
for pieces of it directly, and both are answered here rather than separately.

**`2026-07-30 17:04` — "integrating Microservices architecture for the entire
zuka app so that i can keep building the areas that are not hinded by counsel
approvals and other approval constraints."**

The *motivation* is sound and worth stating plainly: counsel-gated work (paid
rails, resale, vendor settlement) should not block unrelated work. The
*mechanism* is not. Deploying services does not decouple approval domains — it
decouples deployment, at the cost of distributed transactions, cross-service
consistency, and an operational surface a solo founder cannot run. What
actually delivers the founder's goal is **module boundaries inside the
monolith**, which ADR-016 already mandates and which ZUKA already practises:
money-domain RPCs are separable, gated, and reviewable *today* without a
network hop between them. The evidence is in the repo — several counsel-gated
tracks (Vendor Settlement's four dark branches, resale behind ADR-029) are
already parked without blocking anything else, on a monolith.

So: **request understood, mechanism declined, goal already met.** If a genuine
extraction trigger fires later, ADR-016 defines how.

**`2026-07-27 00:17` — "a toggleable refund button… the money from ticket sales
from this event is held by zuka for 48hours after the event is done."**

Same shape as Collision 1 (§4.1), arrived at independently by the founder. The
toggle is real and specified; **the 48-hour hold is not**, and this brain-dump
must not be read as second-party support for it. Position unchanged: the
Refund Protection Toggle is a posture, not custody, and the written Flutterwave
confirmation is still outstanding.

### 1.3 Verdict vocabulary used in §3

```
REJECTED (red line)  collides with SOUL/CLAUDE.md/ADR constitutional rule
ALREADY-DECIDED      ZUKA has ruled, with a recorded trigger or ADR
ALREADY-BUILT        the mechanism exists in the codebase today
IMPORT               genuinely new, adoptable, routed to an owning home
DORMANT (DRL-gated)  blocked by three-axis readiness, not by preference
DOCTRINE-ONLY        Bible states it; no mechanism built, no drill ever run
GEOGRAPHY-SWAP       right idea, wrong country — needs Uganda substitution
DROP                 no ZUKA analogue; carries nothing
```

`DOCTRINE-ONLY` is the load-bearing addition. It is the most dangerous state a
reliability concern can occupy: it reads as *covered* in any audit because the
Bible says the correct words, while nothing has ever been executed. Two rows in
this adjudication sit in it (§14 backups, §16 N-1 compatibility). Naming the
state is what makes them visible.

---

## 2. Headline finding

> The document's central architectural claim is that the platform must build its
> own escrow because Flutterwave does not provide one. **ZUKA's answer is that it
> does not get one** — and that this is a legal posture, not a gap to engineer
> around.

Everything the document builds on top of that claim — the trust-tier release
ladder, the fraud→settlement-speed link, Appendix A steps 5 through 7 — falls
with it. That is not a partial rejection. It is the spine of the document.

What survives is almost entirely *operational*: how you verify a backup, how you
prove an endpoint enforces object-level authorisation, how you know a ticket
actually reached a human being. Those are real gaps in ZUKA today, and they are
the reason this session was worth running.

---

## 3. Verdict table

| § | Section | Verdict | Basis / destination |
|---|---------|---------|---------------------|
| 1 | Platform overview — ledgered payout-control layer | **REJECTED (red line)** | Collision 1 (§4.1) |
| 1.1 | Service map — 10 domains, ~30 services, schema-per-service | ALREADY-DECIDED | ADR-016 modular-monolith-first; service extraction requires an observed trigger + ADR |
| 1.2 | Technology baseline — K8s, Go/TS/Python, Kafka, ClickHouse, OpenSearch | ALREADY-DECIDED | Migration Ladder Stages 3–4; every item already carries a named metric trigger |
| 2 | API gateway (Kong/Envoy + Istio mesh) | ALREADY-DECIDED | DS register §6 PLATFORM-INHERITED — Supabase fronts everything with Kong over enforced HTTPS |
| 2 | ↳ edge idempotency-key enforcement | **IMPORT** | Coverage audit — Operational Readiness Register (see §5) |
| 2 | ↳ BFF split + purpose-built aggregation, small payloads | **IMPORT** | Payload discipline row, ORR |
| 3 | Kafka event bus, topic-per-aggregate, schema registry | ALREADY-DECIDED | Ladder Stage 3 (trigger: multi-consumer replay + cross-region streaming) |
| 3 | ↳ transactional outbox (domain write + outbox row in one tx) | **ALREADY-BUILT** | ADR-015 append-only event store + Outbox + Realtime |
| 3 | ↳ consumer idempotency, DLQ per consumer group, replay CLI | **IMPORT** | DS register priority action #2 — live *now*, the Notification Pipeline is ZUKA's first pgmq consumer |
| 4 | Notification service — pipeline, providers, reliability | Mixed | `CONCEPT_NotificationPipeline.md` already owns the seam |
| 4 | ↳ ticket-delivery verification (no channel confirms in 15 min → flag for human) | **IMPORT** | Sub-project C. Directly serves the 3-tap-ticket proof |
| 4 | ↳ fatigue governor, quiet hours, promo cap | **IMPORT** | Sub-project C. Aligns with ZUKA's anti-drain / anti-dark-pattern rules |
| 4 | ↳ provider failover on measured error rate (>5% / 5 min) | **IMPORT** | Sub-project C — parameterises the ConnectorContract, DS register §7's one HIGH-PRIORITY unmitigated gap |
| 4 | ↳ Termii primary / SES / WhatsApp Business API | **GEOGRAPHY-SWAP** | Africa's Talking is the locked SMS rail. WhatsApp is **not** in the locked stack — adoption requires an ADR |
| 4 | ↳ localisation set (Pidgin, Yoruba, Hausa, Igbo) | **GEOGRAPHY-SWAP** | Kampala set is English + Luganda (+ Swahili at regional expansion) |
| 5 | OpenSearch — indexing, query features, operations | ALREADY-DECIDED | Ladder Stage 3; Postgres FTS + pg_trgm + PostGIS at MVP |
| 5 | ↳ zero-result-rate analysis feeding a synonym list | **IMPORT** | New DS register row (search-relevance operations). The doc's *owambe→parties* is ZUKA's *kwanjula*, *kadanke*, *bash* |
| 6 | Media pipeline — upload path, processing, delivery | **IMPORT** ×4 | Routes to the poster/media session already deferred by `2026-07-16-hosting-robustness-design.md` §1 |
| 6 | ↳ signed direct-to-storage upload; media never transits app servers | **IMPORT** | ↑ |
| 6 | ↳ quarantine bucket + scan/moderate before visibility, human review of flags | **IMPORT** | ↑ — the human-review queue is ADR-014 in media form (systems flag, people act) |
| 6 | ↳ blurhash placeholder + AVIF/WebP renditions at breakpoints; 240p video rung | **IMPORT** | ↑ — squarely on the 3G / 2GB-Android floor |
| 7 | Caching — layered, Redis topology, stampede controls | ALREADY-DECIDED | ADR-021 + DS register §2. Redis is a Stage-2 migration target, not MVP |
| 7 | ↳ Redis-first scan validation with async write-behind | **REJECTED (red line)** | Collision 3 (§4.3) |
| 8 | Queue architecture — inventory, job design rules | ALREADY-DECIDED | pgmq is the locked async rail; RabbitMQ is Stage 2 |
| 8 | ↳ job design rules: small jobs carry IDs not payloads; heartbeat + visibility extension; DB-backed scheduler; priority by queue separation; per-queue depth/age/rate metrics | **IMPORT** | DS register priority action #2 — fix the durable-job pattern once, before more consumers exist |
| 9 | Analytics lakehouse — S3 + ClickHouse + dbt | ALREADY-DECIDED + DORMANT | ClickHouse is Stage 3; the intelligence it serves is DRL-gated |
| 9 | ↳ revenue metrics reconcile daily against the ledger or the pipeline alerts | **IMPORT** | ORR — adopt as a principle now, cheap to honour later |
| 9 | ↳ PII pseudonymised at ingestion; erasure manifest applied in compaction | **IMPORT** | Feeds `CONCEPT_EventStore_PII_Erasure.md` (candidate ADR-025) + the DPPA retention register |
| 10 | Fraud detection — signals, feature store, GBDT scoring, decisioning | **DORMANT (DRL-gated)** | `manifestation_depth ≤ min(DRL, BRL, CRL)`; DRL 1 ships no scoring |
| 10 | ↳ ticket-side integrity: signed payloads, single redemption, offline conflict resolution | **ALREADY-BUILT** | ADR-023 Addendum A (RATIFIED/FROZEN) — 12-char 60-bit admit codes, manifest v2, sync-by-hash journal |
| 10 | ↳ duplicate-scan attempts feed fraud signals | ALREADY-BUILT | The offline journal already flags without acting (ADR-014) |
| 11 | Trust & reputation engine — organizer score, tiers, attendee score | **REJECTED (red line)** | Collisions 1 + 2 (§4.1, §4.2) |
| 11 | ↳ Bayesian rating averages | DORMANT (DRL-gated) | A rating average is a trust number by another name |
| 11 | ↳ verified-attendance-only reviews (must have a scanned ticket) | **IMPORT** | Post-launch; needs its own concept doc. ZUKA already holds the scan proof |
| 11 | ↳ all trust changes event-sourced, auditable | ALREADY-BUILT | ADR-015 |
| 12 | Recommendation engine — two-stage retrieve-and-rank, embeddings, exploration | **DORMANT (DRL-gated)** | Recorded as a dormant design note against the Discovery Feed design; the *exploration-airtime-for-new-organisers* liquidity argument is the part worth keeping |
| 13 | AI/ML platform — serving, feature store, model registry, drift | **DORMANT (DRL-gated)** | No model reaches production at DRL 1 |
| 13 | ↳ PII redaction before external LLM calls; human-visible AI labelling; moderation of generated content | **IMPORT — adopt now** | Standing policy, not a build. Binds any future use of the Claude API |
| 14 | Disaster recovery — targets, data protection, playbooks | **DOCTRINE-ONLY** | Vol 22 Ch 2 states *"Backups are useless unless recovery is tested"*; Vols 21–22 define RTO/RPO as concepts. **No numbers are set anywhere and no drill has ever run** |
| 14 | ↳ tiered RPO/RTO numbers | **IMPORT** | ORR |
| 14 | ↳ nightly job that actually restores from backup and integrity-checks | **IMPORT** | ORR — the single highest-value row in this adjudication |
| 14 | ↳ daily signed ledger statements to WORM storage | **IMPORT** | ORR — fits ADR-015 immutability and the money-domain audit posture |
| 15 | Observability — OTel, Tempo/Mimir/Loki, PagerDuty | Mixed | Sentry is the locked error rail; the OTel stack is Stage 4 |
| 15 | ↳ business-level observability beside system metrics | **IMPORT** | ORR. Their *"Verve card success dropped 20%"* is ZUKA's *"MTN MoMo collection success dropped"* — the outage that actually matters |
| 15 | ↳ synthetic probes exercising checkout/search/ticket-render from named vantages | **IMPORT** | ORR — Kampala vantage, not Lagos/Nairobi/London |
| 15 | ↳ error budgets gate deploys; weekly pages-per-week review | DROP | Assumes an on-call rotation and a team. Revisit past solo-founder stage |
| 16 | Production infrastructure — K8s, ArgoCD, Terraform, Vault | ALREADY-DECIDED | Ladder Stage 4 (trigger: self-hosting compute outside managed Supabase) |
| 16 | ↳ expand-migrate-contract; migrations backward-compatible with N-1 app version | **DOCTRINE-ONLY → IMPORT** | Collision-free but unguarded. Vol 20:156 says *"Versioned APIs · Backward Compatibility · Contract Testing · Auditability"* and nothing implements it. **You cannot force-update a Flutter app on a Kampala phone** — an old client version lives for months. ORR |
| 16 | ↳ feature flags separating deploy from release | **IMPORT** | ORR — sharper for mobile than for servers: an app-store release cannot be rolled back |
| 16 | ↳ secrets never in images or committed env | ALREADY-DECIDED | CLAUDE.md §7 |
| 17 | Multi-region — phased posture, residency, routing | DEFERRED + **GEOGRAPHY-SWAP** | Ladder Stage 3. eu-west/af-south reasoning is West-Africa-shaped and must be redone for Kampala |
| 17 | ↳ human-approved failover for the write region ("15 minutes of human judgment beats an erroneous automated ledger failover") | **IMPORT** | ORR — this is ADR-014 restated in infrastructure form, and the document arrives at it independently |
| 18 | Performance — latency budget culture, hot paths, payload discipline, capacity | **IMPORT** ×4 | See below |
| 18 | ↳ decomposed per-flow latency budgets + tracked components | **IMPORT** | ORR. ZUKA has three sacred proofs and no measured decomposition behind them |
| 18 | ↳ CI budgets tested against a throttled-network profile (400 Kbps / 300 ms RTT) | **IMPORT** | ORR — "because that is the real user" is ZUKA's Africa-first floor stated in someone else's words |
| 18 | ↳ list-screen JSON payloads under 30 KB | **IMPORT** | ORR (payload discipline row) |
| 18 | ↳ ticket-drop mode / virtual waiting room for viral on-sales | **IMPORT** | New DS register row with a trigger — capability, not activation |
| 18 | ↳ Redis-first scan validation | **REJECTED (red line)** | Collision 3 (§4.3) |
| 19 | Security operations — identity, appsec, detection, data protection | Mixed | |
| 19 | ↳ card data never touches platform servers; PCI scope minimised to SAQ-A | **ALREADY-BUILT** | Flutterwave-hosted collection is the existing posture |
| 19 | ↳ webhook signatures verified with constant-time comparison | **IMPORT (audit)** | ORR — verify the existing Flutterwave webhook path actually does this |
| 19 | ↳ immutable/WORM audit log of admin actions, payout mutations, KYC decisions, data exports | **IMPORT** | ORR — fits ADR-015 naturally |
| 19 | ↳ field-level encryption + tokenisation for national-ID and payout account numbers, logging every detokenisation | **IMPORT** | ORR + DPPA retention register |
| 19 | ↳ just-in-time elevated production access, time-boxed and recorded | **IMPORT** | ORR |
| 19 | ↳ NDPR 72h breach notification | **GEOGRAPHY-SWAP + legal flag** | DPPA 2019 governs, not NDPR. **The window must be confirmed by qualified Ugandan counsel — not inherited from this document.** Routed to `zuka-legal` |
| 19 | ↳ BVN/NIN identity tiering | GEOGRAPHY-SWAP | Uganda NIN via Smile Identity (locked stack) |
| 19 | ↳ SSO + hardware-key MFA, quarterly access reviews, bug bounty, annual pentest | DROP (for now) | Workforce controls for a company with a workforce. Revisit at team stage |
| 20 | Testing architecture — pyramid, system-level, specialised suites | **IMPORT** ×5 | See below |
| 20 | ↳ IDOR suite generated from the OpenAPI spec, asserting object-level authz on every endpoint | **IMPORT** | ORR — **strongest single testing import.** PostgREST already emits OpenAPI, and this attacks the column-grant-breadth failure class ZUKA has hit repeatedly |
| 20 | ↳ property-based tests over executable invariants | **IMPORT** | ORR — ZUKA's invariants are constitutional (trust-state non-exposure, append-only, no oversell) |
| 20 | ↳ webhook-replay harness: success, failure, partial, duplicate, out-of-order | **IMPORT** | ORR — directly applicable to the Flutterwave collection path |
| 20 | ↳ device-farm smoke tests on low-end Android per release | **IMPORT** | ORR — ZUKA's floor is 2 GB Android, and it is asserted far more often than it is measured |
| 20 | ↳ flake quarantine policy with a blocking threshold | **IMPORT** | ORR |
| 20 | ↳ Testcontainers for real-dependency integration tests | ALREADY-BUILT | Supabase CLI already runs the real Postgres locally; pgTAP + the s018 concurrency harness exist |
| 20 | ↳ Pact contract tests between services | N/A | No services to contract against (ADR-016) |
| A | Order-to-payout reference sequence, steps 1–4 | ALREADY-BUILT (shape) | Idempotent order creation, hosted charge, signature+amount-verified webhook, ticket issue, notified delivery |
| A | Order-to-payout reference sequence, steps 5–7 | **REJECTED (red line)** | Platform payout wallet, organiser sub-balance, trust-tier release policy — Collision 1 |
| B | SLO summary table | **IMPORT, recalibrated** | ORR. Lagos p99 targets are not Kampala-3G targets, and the availability/error-budget columns assume an on-call team |

---

## 4. The three collisions

Each is recorded with the source's own wording, so a future reader can match the
proposal to the rejection without re-reading the original.

### 4.1 Collision 1 — ZUKA-held organiser funds

> *"Since Flutterwave does not provide escrow, the platform implements its own
> ledgered payout-control layer on top of the Settle-to-Payout-Wallet feature,
> so organizer funds are released only when platform-defined conditions (event
> completion, dispute window elapsed, fraud score cleared) are satisfied."*

**Verdict: REJECTED.** This is ZUKA taking custody of organiser money.

- It is **ADR-026 Alternative B, already considered and rejected.**
- It is the posture the **NPS Act 2020** makes hazardous: ZUKA is not a payment
  aggregator (CLAUDE.md §5; SOUL red line 4).
- The ZUKA Wallet is **frozen** pending NPS Act clearance — this proposal is
  that wallet under a different name.

**Blast radius.** Rejecting this also rejects: §11's four-tier release ladder
(New / Established / Trusted / Elite), the §10 fraud→settlement-hold link
("ticket purchases above risk thresholds settle into the payout-hold state"),
and Appendix A steps 5–7 in full.

**The honest consequence.** ZUKA has no escrow and does not acquire one. The
Refund Protection Toggle is a **posture**, not custody — the recorded 2026-07-31
position is an EXPRESS/STANDARD payout choice, with STANDARD available only via
a Flutterwave enterprise arrangement, and the written Flutterwave confirmation
is still outstanding. Nothing in this brain-dump changes that, and it must not
be read as authorising a hold.

### 4.2 Collision 2 — trust as a number

> *"Computed as a weighted score with hard overrides… Bayesian rating averages
> so a 5.0 from three reviews doesn't outrank a 4.7 from three thousand."*

**Verdict: REJECTED**, on three independent grounds, any one of which suffices:

1. **Locked terminology.** *Trust state, never a number* — "Trusted Member",
   never "Trust = 84" (CLAUDE.md §4).
2. **RLS invariant.** Raw trust dimensions are readable by **no client role**.
   A displayed organiser score is that invariant inverted.
3. **Three-axis readiness.** DRL 1 forbids predictions and trust scoring
   outright. Immature data ships no intelligence.

**What is not rejected:** the document's actual insight — that trust should gate
real platform mechanics rather than decorate a profile with badges — is *already
ZUKA doctrine* (Vol 11, Trust OS). ZUKA loses nothing by rejecting the
implementation, because it already holds the idea in a form that respects the
invariant.

### 4.3 Collision 3 — Redis-first scan validation

> *"Scan validation is a Redis-first membership check with async database
> write-behind, keeping door throughput independent of database load."*

**Verdict: REJECTED.** ADR-021 forbids caching `check_in_ticket` **at any
layer**, and names a cached "valid" response for what it is: a ticket-cloning
attack. The ADR gives this constitutional weight.

This one is recorded precisely *because* the proposal is superficially
attractive — it solves a real door-throughput problem, and a reader in a hurry
could mistake it for good engineering.

**ZUKA already solves the same problem, better.** ADR-023 Addendum A
(RATIFIED/FROZEN) specifies a signed offline manifest with 12-char 60-bit admit
codes, manifest v2, a sync-by-hash journal keyed on
`gathering + device + seq`, and bounded session expiry. Door throughput is
independent of database load *without* a cached authorisation decision, because
the scanner verifies a signature rather than trusting a cache hit.

---

## 5. Import routing

The surviving imports were routed as follows. **None is designed here.**

Materialised as tracked rows: **21 rows in the new Operational Readiness
Register** (20 actionable, 1 recorded `N/A` so it is not mistaken for an
oversight) plus **3 standing cross-cutting principles**; **3 new rows and 4
amendments** in the Distributed Systems register. The remainder route to
existing concepts and owners.

| Destination | Imports |
|---|---|
| **`CONCEPT_Operational_Readiness_Register.md`** (new, this commit) | RPO/RTO numbers · nightly restore verification · signed daily ledger statement to WORM · N-1 client compatibility · decomposed latency budgets + SLI/SLO register · CI throttled-network profile · list-payload discipline · OpenAPI-derived IDOR suite · property-based invariant tests · webhook-replay harness · low-end device smoke tests · flake quarantine · immutable admin/payout audit log · field-level encryption + tokenisation · JIT elevated access · constant-time webhook signature audit · edge idempotency coverage audit · business-level observability · Kampala synthetic probes · human-approved write-region failover · analytics-reconciles-to-ledger principle |
| **`CONCEPT_Distributed_Systems_Architecture_Register.md`** (extended, this commit) | pgmq job-design rules (into priority action #2) · ticket-drop mode (new row §13) · media & transcode pipeline (new row §14) · search-relevance operations (new row §15) · amendments to §2 Caching, §4 Queues, §5 Pub/Sub, §9 Sharding |
| **`CONCEPT_NotificationPipeline.md`** (sub-project C) | Ticket-delivery verification loop · fatigue governor + quiet hours · provider failover on measured error rate |
| Deferred poster/media session | Signed direct-to-storage upload · quarantine bucket + moderation with human review · blurhash + AVIF breakpoints + 240p rung |
| `CONCEPT_EventStore_PII_Erasure.md` + DPPA retention register | PII pseudonymisation at ingestion · erasure manifest applied in compaction |
| **Standing policy, adopted now** | PII redaction before any external LLM call · human-visible AI labelling · moderation of generated content before display |
| New concept, post-launch | Verified-attendance-only reviews |
| `zuka-legal` | DPPA 2019 breach-notification window — **confirm with counsel; do not inherit NDPR's 72h** |
| Dormant design note | Recommendation exploration-airtime for new organisers (marketplace liquidity), against the Discovery Feed design |

---

## 6. What this adjudication does *not* do

- It does not amend the Bible. No volume changes.
- It does not create an ADR. The three collisions are resolved by **existing**
  ADRs and constitutional rules; no new decision was required to reject them.
  N-1 client compatibility will likely need one when it is designed (sub-project
  B) because it changes migration convention — that ADR is not written here.
- It does not authorise any build. Every import is a tracked row.
- It does not retain the source as a `CONCEPT_` document. Roughly two thirds of
  it is red-line-violating, and a concept file would sit in the index looking
  like a live ZUKA proposal. Provenance is served by the quotations in §3–§4.

---

## 7. Follow-on sub-projects

| ID | Scope | Gate |
|----|-------|------|
| **B** | Reliability & verification build — N-1 client compatibility, OpenAPI-derived IDOR suite, restore verification, SLI/SLO register | Needs its own spec. N-1 policy likely needs an ADR |
| **C** | Notification hardening — delivery verification, fatigue governor, provider failover | Folds into the existing concept; ConnectorContract work is DS register priority #1 |
| **D** | Agents & skills — one new reliability/operations agent (§14–§18 have no owner today) + authoring the six stub domain skills | Deliberately excludes any ML/data agent: creating one at DRL 1 would violate the dormant-capability discipline these registers exist to protect |

---

*Subordinate to SOUL.md and ZukaBibleV4. This spec proposes; the ADR process
disposes. Adopt scale technology only when a real trigger fires — never before.*
*ZUKA — Human Participation Infrastructure.*
