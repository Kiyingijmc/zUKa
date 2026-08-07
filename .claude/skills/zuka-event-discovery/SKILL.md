---
name: zuka-event-discovery
description: >
  Use for ZUKA discovery and feed work — the discovery feed, nearby/geo
  queries, search and relevance, the City Pulse home surface, and anything
  reachable without an account. Carries the zero-login proof (a sacred MVP
  invariant), the proven anon caps on every feed RPC, the Postgres-native
  search stack, and the DRL gate that dormants personalisation. Triggers:
  "discovery", "feed", "search", "nearby", "geo", "City Pulse", "home screen",
  "recommendations", "personalised", "relevance", "sold out in feed".
---

# ZUKA Event Discovery

**Authority:** Vol 15 (Discovery & Attention Economy) · ADR-021 (caching) ·
`docs/concepts/DESIGN_Discovery_Feed.md` + `DESIGN_Feed_Architecture.md` ·
CLAUDE.md §5.
**Gate:** `autoplan`. Route `zuka-backend`; `zuka-designer` when pixels change.

## The invariant that outranks everything here

**Zero-login discovery is a sacred MVP proof.** Browsing never requires an
account. `test/live_zero_login_test.dart` must stay green, and any change that
grows a login wall — even a soft one, even "just for personalisation" — is a
regression, not a feature.

## Real surface

`discovery_feed` · `discovery_feed_nearby` · `gathering_detail`

## Anon caps are proven, not assumed — do not reopen the holes

S014 (`20260704110000_discovery_feed_anon_caps.sql`, verified by
`supabase/tests/s014_discovery_feed_anon_caps.sql`) clamps `p_limit_n` to
`[1, 50]` on both feed RPCs and caps the previously-unbounded `live_now` /
`digital_only` sections at 50. The suite proves, against real seeded rows:

- a huge `p_limit_n` (10,000,000) returns **exactly 50**, never the table
- an explicit `NULL p_limit_n` bounds to the default (20) — the `COALESCE`
  hole that produced `LIMIT NULL` = whole table is **closed**
- zero and negative values each floor to exactly 1 row
- a below-cap value is honoured, not silently overridden

If you touch a feed RPC, re-run that suite. An uncapped anon feed is a data
exfiltration surface, not a performance question.

## The stack (locked)

Postgres **FTS (tsvector)** + **pg_trgm** (fuzzy/typo) + **PostGIS** (geo).
OpenSearch is a **Stage-3** Migration Ladder target with a named trigger — it
is not adopted on impression.

**Ordering trap:** that trigger says "when relevance or latency needs exceed
Postgres FTS *as measured*." No query logging or zero-result-rate measurement
exists today, so **the trigger cannot currently be evaluated** — see
`CONCEPT_Distributed_Systems_Architecture_Register.md` §15. Closing that gap is
tracked and cheap; migrating without it would be exactly the speculative
adoption ADR-016 forbids.

## The Kampala vocabulary problem

A zero-result search is a user who found nothing in a city that has something,
and better ranking does not fix a vocabulary the index has never seen. Users
search *kwanjula* (introduction ceremony), *kadanke*, *bash*. The tracked fix is
to **log queries, measure zero-result rate, and let the measurement drive the
synonym list** — not to guess at synonyms.

Query logging must be designed DPPA-aware: an attributable search query is
personal data. Log de-identified and record the retention decision in
`DPPA_RETENTION_REGISTER.md`.

## Caching

Per ADR-021: `discovery_feed` is **cacheable at the Cloudflare edge, 30 s TTL**,
invalidated on LIVE/ENDED transitions via a Realtime webhook. Transactional
paths are no-cache by default. `check_in_ticket` is **never** cached at any
layer — that is a separate, constitutional rule (see `zuka-smart-bucket-qr`).

The Realtime→edge purge integration is designed but unbuilt; it is a pre-launch
item, not a blocker today.

## What is dormant here

Personalised ranking, collaborative filtering, embeddings, and a learned ranker
are **DRL-gated** — `manifestation_depth ≤ min(DRL, BRL, CRL)`, and DRL 1 ships
no intelligence. Geo + recency + trending-by-observation are permitted; a model
is not. The marketplace-liquidity argument for giving new organisers discovery
airtime is recorded as a dormant design note, not a build.
