---
session_id:    "FDES-01"
date:          "2026-07-10"
slug:          "purchase-ui-design-pass"
parent_session: "none"               # design pass; unblocks the F-track build
status:        "DONE"                # executed 2026-07-10, Fable 5 inline
                                     # (founder-directed; exceeds model_intent)
task_domain:   "ui_ux"               # routing: zuka-designer LEADS (specs only)
touches_money: true                  # money UX (display/flow) — no rails change
touches_trust_or_identity: true      # the auth-moment design decision
drl_impact:    "none"
touches_dormant_capability: "none"
model_intent:  "opus-4.8"            # one genuine constitutional tension (§2.1);
                                     # Sonnet 5 acceptable if founder waives
next_prompt_mode: "founder-directed"
---

# ZUKA — Design Pass FDES-01 · Attendee Purchase UI (sacred proof 3)
> Paste into a fresh session. **zuka-designer leads. Specs only — no code.**
> Output APPENDS to `docs/design/ZUKA_DESIGN_LIVING_DOC.md` as **§6/§7/§8**
> (+ Status Index row + Open Questions entries). One session, one task.
> **§0:** Load `docs/sessions/_CONTEXT_CAPSULE.md`. Then, and only then:
> living doc §§0–§3 + Status Index (the contracts you must not contradict:
> 3-tap = *detail → pay (saved method) → confirm*; **no Buy on any feed
> card**; Action Matrix §3; "lazy signup on first write" stance at ~L273),
> `docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md` (ZK-error copy, NO-CACHE,
> idempotency), `docs/flutter/ZUKA_FLUTTER_DESIGN_TOKENS.md`, ADR-021
> (caching), ADR-026 header only (paid gated on counsel + Vol 14 Ch 13
> onboarding; **free/RSVP unblocked**), Vol 16 (no dark patterns / no
> manufactured urgency), Vol 25 (the live system is the brand).

## 1 · PREFLIGHT
- Confirm the living doc still ends at §5 (no §6+ purchase/detail/ticket
  sections landed out-of-band — shared tree).
- Ground the backend truth you are designing against (read, don't assume):
  `initiate_ticket_purchase` (authenticated, rate-limited ZK429, vendor tiers
  rejected), Edge `initiate-flutterwave-payment` → MoMo push → webhook →
  `confirm_ticket_payment`; PAYMENT_PENDING TTL + expiry sweep (R009-F2: TTL
  vs real MoMo confirmation latency ~90min is a live tension — design for
  it); `qr_token` rotates on confirmation, NULLs on check-in.

## 2 · THE ONE TASK — design §6 Gathering Detail · §7 Purchase · §8 My Ticket

**§6 Gathering Detail** — the 3-tap launchpad: hero/pulse state, tier list
(server-priced, UGX from minor units — define the format rule once), free/RSVP
vs paid presentation, capacity states (Action Matrix §3 already defines
sold-out real/fake — honour it), organiser trust-STATE (never a number),
share/gift seam (note only — gift flow is a later pass on the transfer engine).

**§7 Purchase flow** — the hard problems, each needs an explicit decision:
1. **The auth moment (constitutional tension — spend your judgment here).**
   Discovery is zero-login; `initiate_ticket_purchase` is authenticated. Where
   does identity enter so proof 3 survives for a returning buyer AND the
   first-time buyer isn't hit with a wall? Design the lazy-signup variant
   (account + DPPA consent inline at first pay — `register_person` §5D is
   built and idempotent) vs sign-in-before-pay, recommend ONE, and show the
   returning-user path meeting 3 taps exactly. State the tap count of both.
2. **The MoMo wait.** After initiate, the user approves on their phone
   (STK-push style). Design the pending screen honestly: what's happening,
   how long, what "approve on your phone" looks like on the SAME phone,
   pending-TTL countdown posture (no fake urgency — Vol 16), safe re-entry if
   the app is killed mid-payment (idempotent re-open of a PENDING ticket).
3. **Failure & recovery states** — enumerate ALL, with the RPC-contract copy:
   offline (10s timeout → capsule trap 10: never client-clock decisions),
   ZK429 velocity, payment declined, EXPIRED-mid-payment (money left the
   phone, ticket expired — the R009-F2 case: design the "we're confirming /
   contact" honest path, no silent loss), tier sold out between detail and
   pay (23505 copy: "someone got there first").
4. **Paid-gating posture.** Until ADR-026's counsel + onboarding gates clear,
   paid tiers exist in schema but can't collect. Design the degrade: free/RSVP
   fully live; paid tiers visible-but-honest ("payments opening soon") or
   hidden — recommend one, flag it as a founder ruling.

**§8 My Ticket** — the QR is the product: full-brightness QR of the CURRENT
`qr_token`, state banner (ISSUED / CHECKED_IN / EXPIRED), gathering essentials,
**offline posture** (Africa-first: the gate has no signal — define what is
cached and shown offline vs when a stale-token warning appears, within
ADR-021; the scanner side is NO-CACHE, the display side is not — say so
explicitly and log the residual risk as an Open Question for zuka-security).
2GB-RAM/3G budget: every screen states its render/data cost like §1 does.

**Also deliver:** Status Index rows (§6/§7/§8 SPECIFIED), Bible Deviations
register entries if any, Open Questions & Backend Dependencies entries (TTL
ruling; paid-gating ruling; offline-QR security review; any RPC the design
needs that doesn't exist — e.g. a "my tickets" read).

**OUT of scope:** code; scanner UI (ADR-023 session); gift/transfer flows;
secondary market; vendor purchase (S026 isolates it); profile/settings;
push-notification design beyond the payment-confirmed moment.

## 3 · EXECUTION RULES
zuka-designer leads; consult `ui-ux-pro-max` for pattern research but ZUKA
tokens/voice win; `zuka-reality-checker` sanity pass on scope (no screen
invents a backend); `zuka-legal` one-liner on the DPPA consent placement in
the auth moment. Money copy: UGX only, fees honest, no urgency theater.
Every state must name its copy (reuse the RPC contract's error language —
do not invent parallel copy).

## 4 · DoD (filled at close, 2026-07-10)
- [x] §6/§7/§8 appended (285 lines), tokens-consistent, every state enumerated
      w/ copy; 7 shared components added (PriceText·TierRow·AccountSheet·
      CheckoutHandoff·PendingMeter·QRCard·TicketStatusBanner)
- [x] Auth-moment decided: **lazy AccountSheet** (§5D reuse, attendee copy);
      tap counts stated — returning **3 taps** (proof 3 exact), first-time
      4 taps + one short form; guest checkout rejected with reasons
- [x] Paid-gating (visible-but-gated recommended) + TTL (30→60–90 min
      recommended) + offline-QR stale-window logged as founder/zuka-security
      rulings
- [x] Status Index updated (3 rows). *Deviation, honest:* Open Questions kept
      per-section (§6.11/§7.7/§8.7) instead of the global table — the global
      table's tail is inside F003's uncommitted hunk region (shared tree;
      merge them when F003B finalizes)
- [x] Committed; living doc **selectively staged via git plumbing** (index =
      HEAD + FDES-01 hunks only; F003's §5D hunks left unstaged for F003B).
      No code, no new deps added — two dep NEEDS (`url_launcher`, QR painter)
      logged as an ADR prerequisite, not implied.
      **PROVENANCE NOTE (honest record):** the concurrent S025 session
      committed out-of-band while these blobs sat in the SHARED git index —
      `5764ae7` therefore carries FDES-01's living-doc §6–§8 + _INDEX row
      alongside S025's own files (content verified exact: FDES-01 hunks only,
      F003's excluded; S025's own _INDEX row was displaced unstaged and is
      landed by THIS session's finalize commit). The RF004-F2 pattern at its
      sharpest: two sessions, one git index. **Worktree isolation (fable-bible
      02 §A3) should be MANDATORY for parallel tracks — escalated.**

## 4a · Gates (inline, Fable-5 session)
- zuka-designer: LED (inline) — §1-format fidelity, colour grammar held
  (coral never on ticket state; gold action → green confirmed)
- zuka-reality-checker: PASS — no screen invents a backend; 6 gaps logged as
  dependencies instead (free path, detail RPC, waitlist, my_tickets, deep
  link, sold-out code); no gift/transfer/resale creep (seam notes only)
- zuka-legal (one-liner): DPPA consent placement OK — AccountSheet requires
  explicit, unticked-by-default consent BEFORE `register_person` fires; same
  §5D invariant, attendee skin
- **FINDING (launch-critical, escalate):** no attendee FREE-ticket/RSVP path
  exists (`initiate_ticket_purchase` rejects zero-price; `issue_ticket`
  deprecated) while the ADR-026 posture makes launch free-first →
  `claim_free_ticket()` RPC is an M0 blocker (fable-bible 05 updated? → no,
  logged here + §7.7; roadmap edit owed with the build prompt pair)

## 5 · CLOSE
Filled DoD → 4-line summary (the auth-moment call, the tap counts, the open
rulings) → founder confirms → **stop** (founder-directed next; the §7
decisions feed the F-track build prompt pair). Hand-off per template §7 incl.
`context: <model> · <~% window> · escalations: <n>`.
