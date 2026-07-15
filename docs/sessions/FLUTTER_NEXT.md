---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F008"                # next free F-number (F007 shipped DONE)
date:          "2026-07-16"
slug:          "awaiting-founder-direction"
parent_session: "F007"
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
### F008 · awaiting direction · 2026-07-16

> **F007 (`attendee-gathering-detail-screen`) is DONE** — archived at
> `docs/sessions/archive/F007-2026-07-16-attendee-gathering-detail-screen.md`,
> build + review rows in `_INDEX.md`, final main sha `427f5df`. Review **RF007**
> ran independently: **PASS**, 0 Crit/High/Med, 1 LOW + 3 advisory (all carried
> below). Finalizing pass confirmed on-box: `flutter analyze` clean, `flutter
> test` green (157 pass). The `/g/:gatheringId` detail screen now reads a tapped
> gathering (title · venue · time · description · tiers) via `gathering_detail`,
> zero-login — the reader that the create-form description/poster gaps were
> waiting on.
>
> This is a **founder-directed** pointer: the next F-task is not auto-chained.
> Pick one from the carry list below (or name another), and it will be written up
> as a full session prompt (copy `_TEMPLATE.md`, fill scope + DoD) before any code.

---

## Standing F-track carry list (owed, oldest-first)

> Refreshed 2026-07-16 at F007 finalize. **Carry this list into the next pointer**
> — it is the F-track's debt register, not part of any one prompt.

- **★ TOP CANDIDATE — the 3-tap claim / buy CTA (F007's natural next step).** F007
  makes a gathering's ticket tiers *visible* to an attendee; the obvious next move
  is letting them actually get a ticket from that detail screen. Two halves,
  sequence them: **(a) the free path first** — wire `claim_free_ticket(gathering,
  tier)` from a "Get ticket" CTA on `/g/:id` (a `flutter_client` session, closes
  the 3-tap-ticket proof against app-created gatherings for the first time); **(b)
  the paid path** — `initiate_ticket_purchase` → Flutterwave MoMo return, a
  **`touches_money` + security-gated** heavier session (zuka-security reviews;
  vendor money stays vendor-direct, NPS Act). Do (a) before (b).
- **RF007 F-1 (LOW — small F) — harden `_openDetail` to an allowlist.**
  `city_pulse_screen.dart:226` routes *everything that isn't a Signal* to
  `/g/:id`. Correct today by construction (the feed only emits `gathering` /
  `digital`), but fragile: a future `promoted`/new `FeedItemKind` would push a bad
  id (degrades to the calm not-found state — no crash, but a mislabel). One line:
  route only `kind == gathering || kind == digital`; everything else keeps the
  later-build affordance. Fold into the claim-CTA session or do standalone.
- **RF007 F-2 (advisory) — "Kampala" hard-coded venue fallback.**
  `gathering_detail_screen.dart:139` substitutes `['Kampala']` when a physical
  gathering has no venue name/address — a city label the server never sent. MVP is
  Kampala-only so blast radius is nil, but it's a small honesty seam. Fix: omit the
  where-row when no venue text exists (as the digital path already does), or have
  `zuka-designer` bless an explicit "Location TBA" string.
- **RF007 F-3 (advisory) — cold deep-link system-back not test-covered.** The
  detail screen's leading button is correct (`canPop() ? pop() : go('/')`), but
  only the push-from-feed path is tested; a **cold** `initialLocation: '/g/:id'`
  seed + system-back-to-Pulse assertion is unproven. Extend the existing §9.6
  back-stack test pattern.
- **Create-form gaps (behind the 60s proof)** — *ticket tiers/pricing CLOSED by
  F006; description now has a READER (F007).* Still open, each its own session:
  **description on the create form** (needs a small backend `Sxxx` first — add
  `p_description` to `create_gathering`; then the create-form field), **poster**
  (needs Supabase **Storage** foundations first — bucket + RLS + image picker +
  2GB-Android/3G compression), and **richer validation**.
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
  next money-input screen lands — **the claim/buy CTA above is exactly that
  screen**, so fold it in there.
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

- ~~**F007: attendee gathering-detail screen**~~ — **DONE** (main sha `427f5df`,
  RF007 PASS). Tapping a feed card opens `/g/:gatheringId` and reads the gathering
  (title · venue · time · description · tiers) via `gathering_detail`, zero-login,
  read-only. Feed tap `_detailLater` snackbar is gone for gathering cards. The
  3-tap claim/buy CTA was deliberately OUT of scope → it's the top candidate above.
- ~~**F006 create-form gap: ticket tiers/pricing**~~ — **DONE** (`1f7d3e9`).
  Organiser tier step in Go-Live; app-created gatherings are now ticketable.
- ~~**RF005**~~, ~~**RF003B-F2**~~ — closed in a prior refresh; F001–F005 + F004B
  fully built and reviewed; F006 and F007 now join them.

### Adjacent, not F-track

- **FDES-04** (`organiser-dashboard-design-pass`, day-of live glance) is authored
  and **`PLANNED`** in `docs/sessions/` — an un-executed design pass awaiting
  founder direction. Design-track prompt; this pointer does not number it.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
