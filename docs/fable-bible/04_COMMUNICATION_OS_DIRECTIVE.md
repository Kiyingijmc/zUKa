# 04 — Build Directive: Gathering Communication OS

```
2026-07-10 · Fable 5
Spec       docs/concepts/CONCEPT_Gathering_Communication_OS.md (Proposed)
Status     DIRECTIVE ONLY — nothing builds pre-launch. This document exists so
           that when the founder ratifies Phase A, an Opus/Sonnet session can
           execute it without re-deriving the design.
Gate       Ratification path: zuka-reality-checker + founder → (Phase A needs
           no ADR: no new deps, no Bible amendment; Realtime+FCM are locked-
           stack natives. Phase B/C likewise unless entities graduate to the
           Bible — then the ADR.)
```

## 1 · What the founder asked for, and what changed in adjudication

The founder's brain-dump (2026-07-10) proposed: separating official
announcements from community bulletins; Lost & Found as a first-class,
structured feature; intelligent audience targeting; a Lost & Found Smart
Bucket intake; an automatic matching engine with verification questions;
privacy-preserving contact brokering; an organiser dashboard; and extension
across the whole ZUKA venue ecosystem.

**Adjudication (all reasoning in the concept doc):**

| Founder element | Ruling |
|---|---|
| Official vs community separation | **ACCEPT — strengthened**: separate *tables*, separate RLS, separate read RPCs (RS024-F1 lesson), not just separate UI channels |
| Lost & Found first-class | **ACCEPT** — it closes an existing Vol 13 Ch 11 THIN gap; structured categories/fields as proposed |
| Matching engine | **ACCEPT, DE-INTELLIGENCED for DRL 1**: deterministic same-gathering + category + time-window filtering (a WHERE clause). ML/fuzzy/serial-fraud detection registered dormant, DRL 2+ |
| Verification questions | **ACCEPT as human-mediated** (ADR-014: systems suggest, people decide); no auto-release of items |
| Privacy / contact brokering | **ACCEPT** — double opt-in, contact never exposed by default, desk-handover path needs no contact exchange; photos in Storage by reference, never in event payloads (DPPA/ADR-025 posture) |
| Reward field | **REJECT for all phases** — brokered person-to-person payment touches the NPS-Act money red line + invites claim fraud. Revisit only with zuka-legal + an ADR |
| Intelligent audience ("still inside venue") | **DEFER — honestly impossible today**: no exit-tracking exists. Phase A/B audience = ticket-holders + checked-in + staff. No heuristic fakes |
| Smart Bucket intake | **ACCEPT in Phase B**, conditional on Scanner-Pro Layer-2 existing; bucket token is an intake credential, never on the admission qr_token surface |
| Organiser dashboard | **ACCEPT** — one derived read RPC |
| Hotels/malls/campuses ecosystem | **REGISTER DORMANT** — blocked on Venue Knowledge Graph (itself Parked). The biggest idea, therefore the strictest gate |

## 2 · Session plan (when ratified)

| Session | Scope | Model | Gates |
|---|---|---|---|
| **CM-A** | `gathering_announcement` + `publish_announcement()` + `announcement_feed()` (anon PUBLIC subset, capped) + EMERGENCY class + Realtime enablement on the table + FCM fan-out Edge Function + suite | Opus 4.8 (first Realtime surface = new ground) | backend, security (fan-out abuse, anon caps), tester, reviewer; legal light (message content = personal data? no — but author identity is) |
| **CM-B1** | `lost_item_report` + `found_item_report` + report/intake RPCs + attendance gate + Storage policy for photos + suite | Sonnet 5 (pure house-pattern work) | backend, security (photo policy, gate), legal (DPPA: property descriptions + photos), tester |
| **CM-B2** | `item_match` + `item_handover` + deterministic `suggest_item_matches()` + double-opt-in `accept_item_match()` + `confirm_item_handover()` + `lost_found_dashboard()` + suite (+ concurrency scenario: two claimants accept the same found item) | Opus 4.8 (state machine + race) | full set; reality-checker confirms no intelligence crept in |
| **CM-C** | bulletins + Help + organiser moderation (human removal, ADR-014) | Sonnet 5 | backend, security, designer |
| **CM-UI-\*** | Flutter surfaces per zuka-designer spec (design pass FIRST → living doc → then build) | Sonnet 5 | designer, flutter gate (02 §B5) |

Every session: `_TEMPLATE.md` + `_CONTEXT_CAPSULE.md` + the concept doc §4
(entities) + this directive. Register every event type same-commit.

## 3 · Hard constraints the builder may not renegotiate

1. Two tables, two trust domains — never merge announcements and bulletins.
2. No ML/scoring/ranking anywhere; suggestion = deterministic filter.
3. No reward/money field, no payment reference, anywhere in the schema.
4. Contact details: never readable cross-party without both opt-ins recorded
   as events; the RLS proves it (a trust-non-exposure-grade invariant test).
5. Photos: Storage refs only; attendance-gated read policy; nothing in
   `domain_events`.
6. EMERGENCY: organiser-only, per-gathering rate-limited, audited; it is a
   priority class, not a new system.
7. Anon surface: `announcement_feed` PUBLIC-visibility subset only, capped
   (law 3), and **zero-login discovery stays untouched** — no announcement
   join enters `discovery_feed`.
8. Retention/closure: auto-close after `gathering.ends_at + N days` via the
   existing pg_cron pattern; closure emits an event.
9. The reader-sweep (`_TEMPLATE §4a`) runs PRE-build for every new table.
```
Definition of ready (before CM-A is even prompted):
  [ ] Launch happened (three proofs live with real users)
  [ ] Founder ratifies the concept (reality-checker pass recorded)
  [ ] zuka-designer channel-UX pass appended to the living design doc
```
