---
name: zuka-trust-os
description: >
  Use whenever trust, reputation, ratings, reviews, scoring, fraud signals, or
  identity levels come up in ZUKA — building them, reviewing them, or (most
  often) rejecting a proposal that would expose them. Carries the two
  constitutional constraints that kill most such proposals: trust state is
  never a number, and raw trust dimensions are readable by no client role.
  Triggers: "trust score", "reputation", "rating", "reviews", "fraud score",
  "risk score", "tier the organiser", "identity level", "verification level".
---

# ZUKA Trust OS

**Authority:** Vol 11 (Trust OS & Anti-Fraud) · CLAUDE.md §4 (locked
terminology) + §5 (three-axis readiness) · ADR-014.
**Gate:** trust_os is a `careful`/freeze domain — `zuka-security` +
`zuka-reviewer` lead.

## The two rules that decide most questions

**1 · Trust state, never a number.**
`"Trusted Member"`, never `"Trust = 84"`. This is locked terminology, not a
presentation preference. A rating average, a percentile, a star score, a risk
score shown to a user, or a tier derived from a visible number are all the same
violation wearing different clothes.

**2 · Raw trust dimensions are an RLS invariant.**
Readable by **no client role** — not `anon`, not `authenticated`, not through a
view, not through a policy subquery, not aggregated into something invertible.
This sits in the **Stable Zone** (Architecture Council + Founder); it is not an
Adaptive-Zone engineering call.

## The third rule people forget: readiness gates the whole subsystem

```
manifestation_depth ≤ min(DRL_permits, BRL_built, CRL_earned)
```

**DRL 1 forbids predictions and trust scoring outright.** Immature data ships no
intelligence. So a trust *model* is not merely unbuilt — it is constitutionally
blocked until data maturity rises, regardless of how good the design is. The
same gate dormants fraud ML, recommendation ranking, and the ML platform.

When someone proposes trust scoring, the answer is rarely "that's a bad design."
It is "that is DRL-gated, and here is what is permitted now."

## What IS permitted now

- **States**, not scores, in the vocabulary the Bible defines.
- **Flag, never act.** ADR-014: systems flag; people revoke. Automatic
  revocation of an admitted attendee, an organiser, or a listing is forbidden —
  surface it to a human instead. The offline scanner already models this
  correctly: `TOKEN_NOT_FOUND` is a possible-fraud signal to flag, never to act
  on.
- **Event-sourced trust changes.** Every movement appends (ADR-015), so the
  history of *why* something moved is auditable. This matters most when the
  subject disputes it.
- **Verified-attendance-only reviews** are a tracked post-launch import (a
  review requires a scanned ticket) — but the *aggregation* into a visible
  average is the part that collides with rule 1. Design the gate, not the score.

## Standing gap

**Trust-state non-exposure has no standing test.** It is a Stable-Zone
constitutional invariant enforced by review alone. The tracked fix is a pgTAP
coverage test plus the generated object-level authorisation suite (Operational
Readiness Register §4.1), which asserts that no client role reaches a raw
dimension *for any input*.

Until that lands, every migration touching a trust-adjacent table is a manual
review with no net beneath it. Treat it accordingly.

## Rejections on the record — cite, do not re-litigate

`docs/superpowers/specs/2026-08-07-event-platform-braindump-adjudication-design.md`
§4.2 rejects a full organiser/attendee scoring engine with Bayesian rating
averages and score-derived settlement tiers, on all three grounds above. The
*insight* it contained — that trust should gate real mechanics rather than
decorate a profile with badges — is already Vol 11 doctrine and was kept.
