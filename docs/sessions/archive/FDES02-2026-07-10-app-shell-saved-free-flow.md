---
session_id:    "FDES-02"
date:          "2026-07-10"
slug:          "app-shell-saved-free-flow"
parent_session: "RFDES01"            # executes RFDES01's F1/F2 resolutions +
                                     # the whole-app design pass the founder scoped
status:        "DONE"                # executed 2026-07-10, Fable 5 inline +
                                     # zuka-designer subagent (IA options)
task_domain:   "ui_ux"               # zuka-designer LEADS (specs only, no code)
touches_money: true                  # §7 amendment + free-claim branch (no rails change)
touches_trust_or_identity: true      # Following = personal data; push consent design
drl_impact:    "none"
touches_dormant_capability: "none"   # RESERVED stubs named, zero spec content
model_intent:  "fable-5"             # founder-directed interactive pass
next_prompt_mode: "founder-directed"
---

# ZUKA — Design Pass FDES-02 · App Shell + Saved·Following + Free-Claim Flow

> Founder-interactive whole-app design pass (scoped by founder ruling
> 2026-07-10: M0 surfaces + navigation shell; Comm-OS/vendor/gift RESERVED as
> stubs only). Executed in worktree `session/FDES-02`. Specs only — no code.
> Companion pass FDES-03 (Scanner UI §10) runs next; review owed: **RFDES02**.

## What was ruled (founder, this session)
1. **RFDES01-F1 → auto-advance.** CheckoutHandoff = transient beat (trust
   line + amount ~1.5s → auto-open external Flutterwave; back-during-beat
   cancels; [Continue to payment] only as launch-failure fallback). Sacred
   Proof #3 returning-buyer = a true 3 taps.
2. **App shell → Option B "Two Doors"** (from three named options presented
   by zuka-designer: A Single Surface · B Two Doors · C You-anchored Three):
   2-tab Pulse·Tickets via go_router `StatefulShellRoute.indexedStack` (no
   new deps, ADR-028 clean); Tickets tab quiet-neutral, true-state-only badge
   (gold PENDING / coral only while the ticket's gathering is live);
   Hosting stays §5.2 Pulse chrome; Saved·Following·Account behind ⋯;
   scanner + all RESERVED surfaces off the tab bar. One logged deviation:
   §8.2 quiet-chrome affordance → quiet permanent tab (amended in place;
   Bible Deviations Register untouched — a living-doc deviation, not Bible).

## What was written (living doc)
- **§7 + CheckoutHandoff component amended** per ruling 1; tap counts
  restated with every in-app button enumerated (RFDES01 §5 hardening rule).
- **RFDES01-F2 discharged:** the 8 FDES-01 dep rows merged into the global
  Open Questions table; F1/F2 resolution notes appended to `RFDES01.md`.
- **§9 App Shell & Navigation (new, DRAFTED):** shell structure, badge law,
  zero-login posture per slot, full route map (incl. `zuka://payment-return`
  → PendingMeter) + back-stack rules (deep links seed Pulse beneath; /scan
  is its own stack), RESERVED stubs (/inbox · /gift/:token · /g/:id/vendors
  · /scan), Africa-first budget (lazy pushed routes; indexedStack retention
  = 3G-data over RAM).
- **§4 Saved · Following (stub → full, DRAFTED):** ⋯-sheet placement, both
  lists reuse FeedItem+ActionRow (§0 contract 1), push-consent moment at
  first follow (DPPA-separate, never bundled; withdrawal toggle separate
  from unfollow; grant/revoke ledger; FCM cross-border disclosure), empty/
  offline/anon states, ALL backend gaps logged (no save/follow/push backend
  exists — nothing invented).
- **Free-claim flow (§6.3 arming + §7.2b, DRAFTED):** grounded in the S028
  contract (now `NEXT.md` — promoted from `NEXT_FREE_TICKET_PATH.md` by a
  sibling resync mid-pass; line refs re-verified, cited by line): born-ISSUED, no
  payment moment, 1-tap returning / 2-taps + short form first-time; full
  failure set (ZK429 · partition-inverse copy · vendor · capacity
  `check_violation` today with the ZK410 swap noted · **dedupe copy marked
  CONTINGENT on S028's plan-gate**); RSVP language banned; Going ≠ ticket
  severance stated.
- **Bookkeeping:** Status Index (§4/§6/§7/§8 bumped, §9 added); 5 new global
  Open-Questions rows (save/unsave · follow/unfollow+read · push fan-out/
  FCM/consent · dedupe ruling).

## Gates (named, verdicts)
- **zuka-designer** — LED (IA options + recommendation; subagent, resumed
  across a session-limit interruption; spec write-down completed inline from
  its ruled Option B content).
- **zuka-reality-checker** — **PASS**: no invented backend (S028 citations
  verified line-by-line; migrations grepped — save/follow/claim RPCs exist
  in zero files); RESERVED slots zero-spec; both proofs hold; no new deps.
  One observation: /scan stub carries placement rationale — ruled
  load-bearing for §9.6, kept.
- **zuka-legal** — no High findings; 5 amendments **applied same-session**
  (push-consent withdrawal path · FCM processor/cross-border disclosure ·
  §4 data-subject-rights + purpose-limitation line · consent-basis hygiene ·
  anon-telemetry non-re-identification guardrail in §9.4). Counsel-input
  posture stated in-doc.

## DoD
- [x] RFDES01-F1 founder-ruled + applied; tap arithmetic literally 3 (grep:
      `[Continue to payment]` appears only in fallback contexts — verified)
- [x] RFDES01-F2 merged (8 rows in the global table; per-section blocks kept)
- [x] §9 DRAFTED (Option B) · §4 DRAFTED (full) · §7.2b free branch DRAFTED
- [x] Free-claim spec pins ONLY S028's contract; dedupe copy contingent + row
- [x] RESERVED slots = named stubs, zero spec (reality-checker verified)
- [x] Gates named with verdicts; legal amendments applied
- [x] Worktree `session/FDES-02`; explicit-path commits; no AI trailer;
      ff-only merge to main; `_INDEX` row added
- [x] Review owed: **RFDES02** (+ RFDES03 after the scanner pass)

## Hand-off
```
FDES-02 — DONE (design pass, specs only)
Ruled:   RFDES01-F1 = auto-advance CheckoutHandoff · shell = Option B "Two Doors"
Wrote:   §9 shell+routes · §4 full · §6/§7 free-claim branch (S028-aligned) ·
         F1/F2 discharged · 5 legal amendments applied
Next:    FDES-03 scanner UI design pass (§10; needs §9's /scan slot — now exists);
         then review sitting RFDES02+RFDES03
Blocks:  §4 build (no save/follow backend) · §6/§7/§8 build (S028/S029 + ADR-030)
```
