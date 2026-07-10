---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
pointer_for:    "F-track (Flutter)"
last_session:   "F003B"             # organiser-identity-finalize (finalized F003)
last_status:    "DONE"
date:           "2026-07-10"
next_mode:      "founder-directed"  # the next F-session is founder-directed
review_owed:    "none"              # RF003B CLEARED 2026-07-10: F1 landed (guard
                                    # unit-tested, teeth-proven) + independent
                                    # zuka-security + zuka-reviewer pass, both CONCUR
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Flutter Track · NEXT pointer

> The F-track pointer. The last F-session (**F003B**,
> `organiser-identity-finalize`) is **DONE and archived** — it closed the RF003
> findings and finalized F003. There is **no pre-written F004 prompt**: the next
> F-session is **founder-directed**. Paste the founder's directive as the first
> message of a fresh session, or ask the founder which F-track task is next.

## State of the F-track (newest first)

- **F003B** · organiser-identity-finalize · **DONE** (2026-07-10) — closed
  RF003-F1 (built confirm-then-provision: consent stashed at sign-up → first
  confirmed sign-in provisions via the idempotent `register_person`), F2
  (password policy + pre-deploy checklist), F4 (`40001` mapped + retry-once).
  Archived record for the parent task: `archive/F003-2026-07-08-organiser-identity-provisioning.md`.
  **RF003B CLEARED** (2026-07-10) — the builder-authored review's two conditions
  are discharged: F1 (the DPPA consent guard) landed with 8 direct unit tests
  (teeth-proven, 21/21 green), and an independent `zuka-security` + `zuka-reviewer`
  pass both **CONCUR**. Open carry: **RF003B-F2** (wire `s018_07` onto the s018
  master runner once S025 lands `run_all.sh`; commit living-doc §5D once FDES lands).
- **F003** · organiser-identity-provisioning · **DONE** (finalized by F003B) —
  the `register_person` RPC + §5D sign-up + auth hardening.
- **F002** · go-live-organiser-flow · DONE (`archive/F002-...`).
- **F001** · flutter-shell-and-city-pulse · DONE (`archive/F001-...`).

## Candidate next F-track tasks (founder picks)

- **3-tap ticket / proof #3** — the last sacred proof; ADR-026 money gates +
  `zuka-security`/`zuka-legal`. A `zuka-designer` purchase-UI pass (§6/§7/§8) is
  already drafted in the living doc (FDES track).
- **Organiser account depth** — profile edit, reset, multi-organiser (F003 kept
  this OUT of scope by design).
- **Nearby/Map** — needs a Mapbox/geolocation ADR first.
- **Consent-recovery screen (RF003B-F3)** — before hosted email-confirmation
  launch, add a lightweight screen on the personless-sign-in path that re-collects
  DPPA consent → `register_person`, so the honest dead-end becomes a recovery.
  Harmless to defer today (zero hosted accounts → the no-stashed-consent population
  is empty); the population becomes non-empty the moment email confirmation is
  enabled with any pre-consent-stash account. The recovery MUST re-collect fresh
  consent, never reuse stale metadata (`zuka-security` carry). DRL-0, no ADR.

> Reveal-discipline carry-forward (from F003 §6): any ticket / Smart-Bucket /
> check-in UI MUST follow `CONCEPT_Smart_Bucket_Reconciliation.md §8` (cosmetic
> constant-rate QR cue; no countdown/next-rotation/manual-rotate; presence is
> cosmetic-only) and `CONCEPT_Scanner_Pro_Capability_Model.md §11` (the scanner
> is a thin client of the server-side resolver — it never decides credential kind).

*One session, one task. Subordinate to SOUL.md and ZukaBibleV4.*
