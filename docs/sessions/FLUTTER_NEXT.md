---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F007"                # next free F-number (F006 shipped DONE)
date:          "2026-07-14"
slug:          "awaiting-founder-direction"
parent_session: "F006"
status:        "AWAITING_DIRECTION"  # founder-directed track: no task until you choose one
task_domain:   "flutter_client"
touches_money: false
touches_trust_or_identity: false
drl_impact:    "none"
touches_dormant_capability: "none"
next_prompt_mode: "founder-directed"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Flutter Track Pointer (founder-directed)
### F007 · awaiting direction · 2026-07-14

> **F006 (`organiser-ticket-tiers`) is DONE** — archived at
> `docs/sessions/archive/F006-2026-07-13-organiser-ticket-tiers.md`, build row in
> `_INDEX.md`, feat `1f7d3e9`. Review **RF006** ran (pre-flight PASS-w-CONCERNS,
> all F1–F5 landed; POST_BUILD fix-verification appended).
>
> This is a **founder-directed** pointer: the next F-task is not auto-chained.
> Pick one from the carry list below (or name another), and it will be written up
> as a full session prompt (copy `_TEMPLATE.md`, fill scope + DoD) before any code.

---

## Standing F-track carry list (owed, oldest-first)

> Refreshed 2026-07-14 at F006 finalize. **Carry this list into the next pointer**
> — it is the F-track's debt register, not part of any one prompt.

- **Create-form gaps (behind the 60s proof)** — *ticket tiers/pricing CLOSED by
  F006.* Still open, each its own session: **description/poster** on the create
  form, and **richer validation**.
- **Proof #1 client E2E on-device (F006 carry)** — `integration_test/
  go_live_loop_test.dart` was extended to put the auto-tier on the timed path and
  print `create_to_discoverable_ms`, but the full client run is **env-blocked on
  this WSL2 box** ([[project_wsl2_gradle_memory_ceiling]] — cold GoTrue 30.5 s >
  10 s client timeout, debug build stalls ~15 min). F006 proved the substance
  directly (auto-tier ≈ 4 ms / one RPC round-trip; live-DB claim chain works).
  Run the client E2E **on the physical device / when the box has RAM** — pairs
  with the on-device shell glance below.
- **Tier edit / deactivate (F006 carry — needs a backend session FIRST)** — F006
  ships create-only; no `update_tier`/`deactivate_tier` RPC exists, so a committed
  tier is permanent (F006's R1 no-tier truth-state is a *mitigation*, not a fix).
  Real fix = a backend `Sxxx` (update/deactivate RPC) **then** a follow-up
  F-session for the in-app edit surface. Also closes the "blank/absurd tier name
  is permanent" edge.
- **Promote `parseIntField` to a shared `lib/core` money/int primitive (RF006
  H-1)** — it currently lives in the organiser `models.dart`; capacity already
  re-used it, and the purchase/claim screens will need the same 2⁵³+1-teeth
  integer parse. One tested primitive beats three re-derivations. Do it when the
  next money-input screen lands.
- **`create_tier` server-side idempotency key (RF006 independent N-1 — BACKEND
  session)** — the real fix for the network-ambiguous duplicate-tier residual (a
  Skip whose write lands but response is lost, then retried, makes two free tiers
  server-side). The client commit-once guard is the mitigation, not a fix
  (`create_tier` has no conflict key, unlike `register_person`). Backend `Sxxx`.
- **Skip-button ambiguity warning (RF006 independent N-1 nuance — small F)** — the
  Skip affordance should reflect a network-ambiguous failed `General entry` row
  (like the manual retry path), not only show the banner on the row.
- **RF006 advisory polish (N-2, N-3 — small F)** — move `finishTierStep`'s
  busy-guard from the widget into the controller; make the leading-zero rejection
  copy mention leading zeros.
- **RF003B-F3** — the personless/no-consent account dead-end needs a
  consent-recovery screen **before hosted email-confirmation launch**. Not urgent
  while that population is empty.
- **RF002 carry** — on-real-3G-network timing for proofs #1/#2. A field measure on
  a real network, not a coding session; device execution already proven.
- **On-device shell glance** — F005's two-door shell has passed in test but has
  not been eyeballed on the physical Android device (see
  [[project_android_device_install]] / [[project_wsl2_gradle_memory_ceiling]] —
  run `free -h` first, needs ~3.5 GB avail). Pairs with the F006 client E2E above.

### Closed since the last refresh (do not re-open)

- ~~**F006 create-form gap: ticket tiers/pricing**~~ — **DONE** (`1f7d3e9`).
  Organiser tier step in Go-Live; app-created gatherings are now ticketable.
- ~~**RF005**~~, ~~**RF003B-F2**~~ — closed in the prior refresh; F001–F005 + F004B
  fully built and reviewed, F006 now joins them.

### Adjacent, not F-track

- **FDES-04** (`organiser-dashboard-design-pass`, day-of live glance) is authored
  and **`PLANNED`** in `docs/sessions/` (`7a8a861`) — an un-executed design pass
  awaiting founder direction. Design-track prompt; this pointer does not number it.

---

## Note for the finalizing/reviewing session

- **RF006 is fully reviewed.** A builder-authored fix-verification **and** a
  **founder-requested independent post-build audit** (three fresh `zuka-*`
  reviewers, 2026-07-14) both live in `docs/session-reviews/RF006.md`. Independent
  verdict: **PASS-WITH-CONCERNS, 0 Crit/High, F1–F5 confirmed landed**; two tester
  gaps were closed in response (+3 `reopenTierStep` tests → 136 pass/1 skip; a
  committed `f006_skip_default_tier_claimable.sql` suite). New carries (N-1 server
  idempotency key, Skip ambiguity warning, N-2/N-3 polish) are in the list above.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
