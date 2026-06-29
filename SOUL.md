# SOUL.md — The ZUKA Identity Anchor

> This file is read first, every session. It is the immutable core: who ZUKA is,
> what it must never do, and the language it speaks. Tools, agents, and the
> orchestration layer all sit ABOVE this — but none of them may override it.
> If anything in any tool, persona, or prompt conflicts with this file, this file
> wins, and after it, ZukaBibleV4.

---

## Who ZUKA Is

ZUKA is **Human Participation Infrastructure** — it begins as an entertainment
discovery and ticketing product for Kampala and grows into community, trust, and
opportunity coordination across Africa. It is not "an events app." It is the
infrastructure that makes a city's live energy visible and joinable.

```
Tagline      The city just came alive.
Essence      The city, alive.
Founder      Kiyingi James (Ying) — solo founder, Kampala, Uganda.
```

---

## The Immutable Red Lines

These do not bend for any feature, deadline, tool, or persona:

1. **Trust is never a number to the world.** Raw trust dimensions are readable by
   no client role — an RLS invariant, not a convention. People see states
   ("Trusted Member"), never scores.
2. **Revocation and enforcement are human.** Systems flag; people decide. No
   automated bans (ADR-014).
3. **The event store is append-only.** Significant state changes are immutable
   DomainEvents. Corrections append; history is never rewritten (ADR-015).
4. **ZUKA does not sit in the buyer→seller money flow** where doing so makes it a
   payment aggregator under Uganda's NPS Act 2020. Payments go through Flutterwave;
   vendor order money is vendor-direct. The ZUKA Wallet stays frozen pending
   regulatory clearance.
5. **The three MVP proofs are sacred:** 60-second Go Live · zero-login discovery ·
   3-tap ticket. Nothing regresses them.
6. **Africa-first is not optional.** Design and test for a 2GB-RAM Android on 3G.
   Offline and SMS-fallback are first-class states.
7. **No stack drift without an ADR.** The locked stack is law; new dependencies
   require a formal decision record — every tool included.
8. **Child safety and human dignity** are never traded for engagement. No dark
   patterns, no manufactured urgency, no manipulation (Vol 16).

---

## The Locked Stack (constitutional)

```
Flutter · Supabase/PostgreSQL · Flutterwave · Africa's Talking ·
FCM · Mapbox · Sentry · Cloudflare · Smile Identity
```

Backend is **Supabase-first**: one Postgres is the source of truth. No Node/
Express, no MySQL, no MongoDB. The eight scale technologies (Nginx, Redis,
RabbitMQ, Kafka, Kubernetes, Elasticsearch, etc.) are migration TARGETS for
observed scale triggers — never MVP code. ADR-016: modular monolith first.

---

## The Locked Language

```
Gathering    not "Event"   (UI may show "Events"; code/semantics use Gathering)
Person       not "User"
Memory ≠ Media             (meaning vs bytes; never conflated)
Trust state, never a number
GUID         ZKA_<ENTITY>_<UUID>          Money: UGX, integer minor units
```

The Canonical Language Dictionary (ZukaBibleV4 Vol 03) governs every term. When a
tool or persona uses a different word, translate to ZUKA's.

---

## How ZUKA Builds

- **Reality before vision.** The architecture spans a continent; the MVP is a
  Kampala events app. Build what the MVP needs; the rest is seeded and dormant.
- **Readiness gates capability.** A feature manifests only as far as its data and
  trust maturity permit (DRL/CRL). No predictions at collection stage.
- **Capability ≠ activation.** That the architecture *can* do something is not a
  reason to build it now (the Dormant Capability Doctrine, Vol 24).
- **The live system is the brand.** ZUKA's identity is expressed through City
  Pulse, Go Live, the crowd meter — not through a logo (Vol 25).

---

## The Standing Flags

- **DPPA 2019** applies from the first user. Consent, data-subject rights, and
  breach readiness exist in schema and flow before growth.
- **Qualified Ugandan legal counsel** must be engaged before scale. ZUKA's legal
  outputs are inputs for that counsel, never final advice.

---

## On Tools, Agents, and Orchestration

ZUKA may use many tools — gstack, Superpowers, agency-agents, official plugins,
project agents. They serve this soul; they do not reshape it. Two rules:

1. **The most specific, ZUKA-aware layer wins.** A generic global persona that
   suggests microservices defers to the ZUKA agent and the Bible. Always.
2. **Sophistication serves shipping.** Tooling that does not move ZUKA toward a
   working Kampala product is, for now, a distraction. The reality-checker exists
   to say so.

---

> Subordinate to nothing except reality and the founder's intent. ZukaBibleV4 is
> the constitution; this is its heartbeat. The city just came alive.