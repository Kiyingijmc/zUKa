# 05 — The Million-Dollar Roadmap

```
2026-07-10 · Fable 5 · living plan
Premise    A million-dollar product is not a feature count. For ZUKA it is:
           a city that uses it every weekend, organisers who can't go back to
           WhatsApp+cash, and a take-rate on real ticket volume — with the
           trust/compliance posture already built (which this repo, unusually,
           has). The architecture is not the bottleneck. LAUNCH is.
Anti-rule  Nothing in M2+ may be built to feel productive while M0/M1 items
           are open. The reality-checker enforces this list's order.
```

## M0 — Launch-ready (the only work that matters now)

Exit criteria — every box, no waivers:

- [ ] **Attendee purchase UI** — proof 3's client: feed → tier sheet →
      MoMo via Flutterwave → ticket with QR. (2–3 Sonnet sessions vs the
      designer's living-doc spec + RPC contract; API already proven.)
- [ ] **Scanner UI** — ADR-023 client half: session PIN entry, manifest
      download, offline scan queue + sync. (2 sessions, Opus for the offline
      state machine.)
- [ ] **Webhook sandbox verification** (R007-F6) — field names vs live
      Flutterwave sandbox; go-live blocker since 2026-07-03.
- [ ] **ADR-026 gates cleared for PAID ticketing** — the ruling itself is
      DONE (ACCEPTED Alt A, organiser-direct subaccount split, 2026-07-04 —
      correcting this doc's first print, which misstated it as un-ruled).
      Remaining: (a) qualified-counsel sign-off on the NPS-Act conclusion,
      (b) organiser subaccount onboarding build (Vol 14 Ch 13). **Free/RSVP
      ticketing is explicitly unblocked** — M1 can launch on free gatherings
      while (a)/(b) proceed.
- [x] **F003 finalized + auth hardening honest** (02 §B1) — DONE (F003B,
      2026-07-10): confirm-then-provision built, DPPA guard unit-tested,
      RF003B CLEARED with independent security+reviewer concurrence.
- [x] **CI enforcement** (02 §E1) — from-scratch migration apply + full suite
      sweep + flutter analyze/test on push, all present and **green** as of
      2026-07-10 (`6faedad` fixed the s014 drift that had kept every run red
      since 2026-07-05; `c8fcc54` added the Flutter job). Follow-on: fold the
      s018 concurrency harness into the CI loop.
- [x] **ADR-024 tooling ratification** (02 §A1) — DONE (`bd60637`,
      2026-07-10): agents trimmed 232→16, Ruflo retired, sanctioned menu of
      record. (Graduates to RATIFIED once a post-reinstall re-trim is confirmed.)
- [ ] **DPPA go-live minimum:** consent capture exists (register_person);
      add the data-subject-request runbook (who does what within the DPPA
      clock) — a document, not a system. ADR-025 ratified.
- [ ] **Sentry wired in prod config** + FCM keys + store listing assets
      (brand assets exist in assets/brand/, pubspec-wired for PNG already).

## M1 — First real weekend (proof in production)

One venue, one real Gathering, real tickets, real gate.
Exit: ≥1 paid gathering fully cycled (publish → sell → check-in → end) with
zero manual DB interventions; the three proofs measured with real users;
incident notes written. **Everything learned here outranks every plan below.**

## M2 — The 30-venue city loop (zuka-growth owns the playbook)

- Gift Ticket Growth Loop build-out (ratified concept; rides the transfer
  engine — build `transfer_ticket()` first, it is specified-but-unbuilt).
- Poster Acquisition Engine MVP slice (QR poster → web preview → install
  attribution).
- Organiser console v1 (web or in-app): sales live view, scanner staffing,
  RS026-F2 vendor open-tiers read.
- Vendor marketplace activation at 2–3 venues (S011–S026 backend is ready;
  needs the console + credential UX).
- SMS fallback (Africa's Talking) for ticket delivery — red line 6 becomes
  real at the first venue with bad data coverage.

Exit: 30 venues onboarded; ≥10 gatherings/weekend; organiser repeat-rate >60%;
gross ticket volume with the agreed take-rate actually collected (settlement
per ADR-026).

## M3 — Depth & retention (the moat)

- **Communication OS Phase A → B** (04) — announcements, then Lost & Found.
  The first "infrastructure, not app" features visible to users.
- Vendor Phase 2: order fulfilment (S025 accrual + the settlement-triage §9B
  design), payment-blind, vendor-direct money.
- Festival Mode slice (multi-day passes exist in schema; map/paging when a
  real festival signs).
- DRL 2 unlocks **only when the data threshold is real** (100+ check-ins,
  3–5/user): trust-state transitions, first personalization signals.
  The maturity roadmap (fable-analysis 06) still governs; its thresholds are
  unchanged.

Exit: a venue/organiser NPS story ("ZUKA returned my keys" / "sold out via
gift links"); measurable week-4 attendee retention; vendor GMV at ≥1 venue.

## M4 — Second city + platform posture

Second Ugandan city (the playbook, localized); API partners (organiser
tooling reads via pg_graphql if the trigger fires); secondary-market decision
(ADR-029's five legal preconditions); Smile Identity verification tier for
organisers; scale-ladder items only on observed metric triggers.

## Standing risk register

| Risk | Mitigation |
|---|---|
| NPS Act reclassification (aggregator) | ADR-026 before real money; qualified counsel (Vol 23 standing item) — **the** existential legal risk |
| Solo-founder bus factor | The session/review chain IS the mitigation — keep it honest (02 §A2); CI (02 §E1) removes the human-only regression net |
| Launch slippage into architecture polishing | M0 list is closed; adding to it requires deleting something |
| WhatsApp/Instagram inertia (the real competitor) | Gift loop + poster engine target *sharing behavior*, not app-store browsing; zero-login discovery is the wedge |
| MTN/Airtel/Flutterwave outage at a live gate | Offline scanner (built); SMS fallback (M2); never a gate that needs the internet to open |
| Trust-feature temptation before DRL 2 | Three-axis inequality is constitutional; reviews check it |
```
Value model (honest): $1M-grade =
  (venues × weekly gatherings × tickets × take-rate)  ← M1–M2 proves it
  + vendor GMV rails (Phase 2)                        ← M3
  + the compliance/trust moat nobody else in the market has built ← already real
```
