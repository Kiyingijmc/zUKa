---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "RFDES01"
review_track:  "FDES"               # DESIGN track — first of its series (R+target)
date:          "2026-07-10"
slug:          "review-of-FDES-01"
parent_session: "FDES-01"
status:        "DONE"
task_domain:   "meta_review"
touches_money: false                # a review reads; the TARGET is money-UX (spec only)
touches_trust_or_identity: false
drl_impact:    "none"
model:         "opus-4-8"
review_target: "FDES-01"
resume_of:     "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# RFDES01 — Master Engineering Review · target = FDES-01 (attendee purchase UI design pass)

> First review of the **design track** (`FDES` → `RFDES`). Establishes the RFDES
> series alongside RS / RF / RNDS. A design pass ships *specs*, not code, so lenses
> B/C/F are applied to the spec's **claims and internal consistency**, and to the
> backend truth it rests on (re-derived from source, not the build narrative).

## §1 · Ground truth & review-debt gate

- **Debt gate (design track):** FDES-01 is the **first and only** design-track
  session in `_INDEX.md`. No older un-reviewed design session exists → target locked
  = **FDES-01**, no retarget, no debt behind it.
- **Cross-track note (founder-supplied):** RS026's flagged **Fable-5 second-opinion
  debt is founder-cleared** as of this session — recorded in `RS026.md` Debt. The
  S-track therefore carries no outstanding independence debt.
- **Target state:** DONE. Prompt archived `archive/FDES01-2026-07-10-purchase-ui-design-pass.md`.
  Output = living-doc **§6 Gathering Detail · §7 Purchase & Pay · §8 My Ticket** + 7
  shared components + Status Index (3 rows), committed `705fddf` (finalize) → `bf8bce0`
  (`_INDEX` dedupe); the §6/§7/§8 living-doc hunks were landed with `f271eee`
  ("land orphaned sibling hunks"). Working tree now **clean**.
- **Claimed vs shipped:** FDES-01 claims to design the attendee 3-tap purchase surface
  (detail → pay → ticket) grounded in the real rails, decide the auth moment, enumerate
  every failure state with reused RPC-contract copy, and surface backend gaps. Verified
  shipped: all three sections + components + rulings + gap register (per-section). One
  documented deviation (Open-Questions kept per-section, not in the global table) — see F2.

---

## §2 · EXECUTIVE VERDICT

**PASS** — constitutional-conformance **PASS**. FDES-01 is a strong, unusually
well-grounded design pass: every backend assertion it makes was re-verified against
source and is **accurate** (a rarity — the designer read the migrations rather than
assuming), and it actually *improved* on its own prompt (corrected the sold-out
errcode from the prompt's suggested `23505` to the real `check_violation`/`23514`).
The colour grammar, Vol-16 anti-dark-pattern posture, DPPA consent placement, ADR-021
cache split, ADR-026 paid-gating degrade, and Africa-first render budgets all hold.
No CRITICAL/HIGH. **3 MED, 2 LOW, 1 ADVISORY, plus one forward carry.**

**The single most important thing next:** resolve the **tap-count vs Sacred Proof #3**
tension (F1). §7.1 asserts the returning buyer is "3 taps," but §7.2's own flow inserts
a `CheckoutHandoff` screen with a `[Continue to payment]` button that the count omits —
the hosted-checkout architecture inherently costs a tap the original saved-method
3-tap vision did not. The founder must either fold/auto-advance that screen or restate
the proof honestly; a sacred proof cannot rest on an optimistic count.

---

## §3 · FINDINGS REGISTER (most-severe first)

### F1 · MED · lens B/I (Sacred Proof #3) · CONFIRMED · needs founder ruling
**The returning-buyer tap count undercounts by one; it contradicts the section's own flow.**
- §7.1 (`ZUKA_DESIGN_LIVING_DOC.md:727-730`): "Returning buyer (proof 3): **3 taps** —
  ① [Get ticket] → ② approve in Flutterwave checkout → ③ [See my ticket]."
- §7.2 flow (`:737-752`) and the `CheckoutHandoff` component (`:128-131`) insert a ZUKA
  screen **between** [Get ticket] and the external approve, carrying a **[Continue to
  payment]** gold button. That is a fourth in-app tap the count skips.
- **Failure scenario:** the founder/build team takes "3 taps exact" at face value, ships,
  and the flagship Sacred Proof #3 (3-tap ticket) is actually 4 in-app taps
  (Get ticket → Continue to payment → external approve → See my ticket). The proof is
  quietly broken on the exact path it was written to protect.
- **Root cause (real, not cosmetic):** the original proof was `detail → pay (saved
  method) → confirm`. **Hosted external checkout replaces the single in-app "pay" tap
  with two moments** (an in-app handoff tap + the external Flutterwave approve). The
  design adopted hosted checkout (correctly, for anti-phishing / smallest-client) but
  did not reconcile the tap arithmetic against it.
- **Fix (founder ruling):** either (a) make `CheckoutHandoff` a **zero-tap auto-advance**
  (render the trust line for a beat, then open the link automatically — but this weakens
  the "honest bridge" intent and gives no cancel point), or **(b, recommended)** restate
  the proof honestly as *"3 in-app decision taps + the external pay approval"* and pin the
  Flutterwave-approve as the out-of-app step. Whichever: the number in §7.1 and the screen
  count in §7.2 must be made to agree, and the hosted-checkout tap-cost stated explicitly.
- **RESOLVED (2026-07-10 · founder ruling · applied in FDES-02):** option **(a)
  auto-advance** chosen. CheckoutHandoff is now a transient beat (trust line +
  amount for ~1.5s, then auto-open); the review's cancel-point concern is answered
  by **back-during-the-beat cancels to Detail**, and the honest-bridge content still
  renders — it just no longer costs a tap. [Continue to payment] survives only as
  the launch-failure fallback. §7.1 (tap counts, every in-app button enumerated),
  §7.2 (flow), and the component entry amended; returning-buyer 3 taps is now
  arithmetically true.

### F2 · MED · lens E/F · CONFIRMED
**FDES-01's backend dependencies — including the M0 free-path blocker — are absent from the canonical global register; the stated reason is now moot.**
- The **Open Questions & Backend Dependencies** table (`:883-894`) ends at 2026-07-07
  §5 rows. None of FDES-01's deps appear there; they live only in per-section blocks
  §6.11/§7.7/§8.7 (`:695-702`, `:801-819`, `:867-870`).
- The DoD (`archive/FDES01…:108-112`) justified this: the global table's tail sat "inside
  F003's uncommitted hunk region." **That condition no longer holds** — F003/F003B landed
  (`ed9d68a`/`0f0d8d2`), the tree is clean, the table is committed and editable.
- **Failure scenario:** the launch-critical `claim_free_ticket` **M0 blocker**, the
  `gathering_detail()` RPC (blocks §6 build), and the `my_tickets()` RPC are discoverable
  only by reading three separate design subsections. The one register a builder or the
  roadmap actually scans for "what blocks the build" does not list them → a buried blocker
  is a forgotten blocker.
- **Fix:** merge FDES-01's deps into the global table now (one row each: free-path M0,
  `gathering_detail`, `my_tickets`, `url_launcher`+QR-painter dep-ADR, distinct sold-out
  ZK code, TTL ruling, paid-gating ruling, offline-QR security sign-off). Per-section
  detail can stay; the global table is the index.
- **RESOLVED (2026-07-10 · applied in FDES-02):** all 8 rows merged into the global
  Open Questions & Backend Dependencies table (dated 2026-07-10), with owners updated
  to the now-scheduled sessions (free path → S028; `gathering_detail`/`my_tickets`/
  dep-ADR/ZK410 → S029). Per-section blocks retained as detail.

### F3 · MED (forward carry, launch-critical) · lens I/E · CONFIRMED
**The free/RSVP path (`claim_free_ticket`) is correctly surfaced but unscheduled.**
- Verified: `initiate_ticket_purchase` hard-rejects zero-price tiers
  (`20260702110001_fn_initiate_ticket_purchase_rate_limit.sql:191-193`, "use comp/staff
  issuance"), and **no `claim_free_ticket` function exists** in `supabase/migrations/`.
  The ADR-026 launch posture is free-first → this is a genuine **M0 blocker**, exactly as
  §7.7 (`:802-807`) states.
- This is **not a defect in the design** — FDES-01 did its job by finding it. The finding
  is a *scheduling* one: `NEXT.md` currently points at **S027 (vendor-order-offline-manifest)**,
  not the free path. The attendee purchase build cannot ship free-first without it.
- **Fix:** schedule the free-path RPC as its own backend session (candidate below, §7).
  Keep the ADR for `url_launcher`+QR-painter as a parallel prerequisite to the Flutter
  purchase build.

### F4 · LOW · lens G (prompt quality) · CONFIRMED
**The FDES-01 prompt asserted a specific wrong errcode; execution had to correct it.**
- The prompt (`archive/FDES01…:68`) instructed "23505 copy: 'someone got there first'"
  for the sold-out-between-taps case. The real path raises `USING ERRCODE =
  'check_violation'` (23514) (`…rate_limit.sql:199`). The designer read source and used
  the correct code — good — but the prompt shipped an inaccurate factual assertion.
- **Fix (prompt-hardening, §5):** prompts must instruct *"verify the errcode against the
  function body before pinning copy,"* never assert a specific SQLSTATE the author has
  not confirmed. (Positive counterpoint: the designer's source-first discipline is exactly
  what caught it — reinforce it, don't just patch the prompt.)

### F5 · LOW/ADVISORY · lens C/H · CONFIRMED
**Offline-QR stale-token window + the auth moment need a REAL zuka-security subagent gate at build time — not the inline self-gate this spec pass used.**
- §8.4 (`:849-855`) correctly logs the offline stale-displayed-token risk as owed to
  zuka-security, and §8.7 repeats it. For a *specs-only* pass an inline security note is
  acceptable (nothing ships that can break). But FDES-01 is `touches_money:true` +
  `touches_identity:true`, and its downstream §7/§8 **build** sessions will be too.
- **Lesson (consistent with RS026 / RF003B):** identity/money sessions must run **≥1
  real subagent gate**, because a self-gate cannot find the author's blind spot. Carry:
  the §7 (purchase) and §8 (my-ticket/offline-QR) build sessions each run a real
  `zuka-security` pass — offline stale-token window, the auth-moment DPPA surface, and
  the deep-link redirect (`zuka://payment-return`) attack surface — not an inline self-gate.

### ADVISORY · lens H (note, no action) — model deviation without cost
- Prompt `model_intent: opus-4.8` (it flagged one genuine constitutional tension — the
  auth moment). It ran on **Fable 5** (founder-directed). The auth-moment decision (lazy
  `AccountSheet`, reusing §3's soft-wall write-moment + §5D's built `register_person`) is
  constitutionally sound and introduced no error. No correctness cost this time; recorded
  only so the pattern (downgrading the model on a flagged-tension pass) is visible.

### Verified-clean (re-derived from source — recorded so the next review does not re-litigate)
- `initiate_ticket_purchase(p_gathering_id, p_tier_id)` → `(ticket_id, ticket_ref,
  amount_ugx, tx_ref)` — signature/return shape **exact** (`…rate_limit.sql:81-88,273`).
- ZK429 velocity, zero-price reject, `check_violation` sold-out, capacity reject — all real.
- PENDING TTL **30 min** default (`20260702100000_fn_expire_pending_tickets.sql:64`).
- `register_person(display_name, consent_data_processing, consent_marketing)`→UUID real (F003).
- `ticket_select_own` RLS policy real (`20260630160002_rls_ticket.sql:32`).
- `qr_token` rotates on ISSUED in `confirm_ticket_payment`, NULL + fp on check-in
  (`20260703100000_qr_token_rotation.sql:23-27`) — design's claim accurate.
- S026 vendor-tier read-surface isolation → design's "client never filters, backend
  guarantees" posture is correct (RS026 confirmed the only `gathering_tier` +
  `vendor_category_id` reader is `initiate`'s *reject* predicate).
- New deps (`url_launcher`, pure-Dart QR painter) correctly gated behind a required ADR,
  not silently adopted (lens D clean).

---

## §4 · CONSTITUTIONAL CONFORMANCE (lens A) — PASS

- **Terminology:** Gathering semantics preserved (UI "ticket/event" allowed); trust shown
  as a **state in words, never a number** (§6.6, `:661`). ✓
- **Money posture:** PriceText is server-only, client never computes/edits an amount
  (`:110-115`); hosted Flutterwave checkout, ZUKA never renders card/MoMo fields. Attendee
  ticket money rides the sanctioned ticketing rail (not the vendor-direct concern). ✓
- **Vol 16 (no dark patterns):** no countdown clock, no fake scarcity ("Only X left" only
  if backend-derived AND ≤10), no strikethrough/was-now theater (`:135-136,684-686`). ✓
- **DPPA:** `AccountSheet` requires explicit **unticked** consent before `register_person`
  fires; marketing default OFF (`:122-127`). ✓
- **ADR-021 cache split:** §8 display cacheable vs scanner NO-CACHE authority stated
  explicitly (`:851-854`). ✓
- **ADR-026 paid-gating:** visible-but-gated degrade recommended, hiding = one config flip
  (`:674-678,796-799`). ✓ (flagged as a founder ruling — correct)
- **Sacred proofs:** proof 2 (zero-login) extended to Detail (`:643-645`); proof 3 (3-tap)
  *targeted* but see **F1**. Proof 1 untouched (organiser). 

---

## §5 · PROMPT-HARDENING (lens G)

The FDES-01 prompt was **strong** — well-scoped, source-grounding demanded, honest gates,
one hard decision (the auth moment) explicitly assigned with a "spend your judgment"
license, OUT-of-scope enumerated. Two tightenings only:

1. **Never assert an unverified SQLSTATE (F4).** Replace §2.3's *"23505 copy: 'someone got
   there first'"* with: *"the sold-out-between-taps error — verify the actual ERRCODE the
   `initiate_ticket_purchase` body raises before pinning copy (do not assume 23505 vs
   23514); reuse the RPC contract's mapped copy for whichever it is."*
2. **Force tap-count/flow reconciliation against Sacred Proof #3 (F1).** Add to §2 §7:
   *"State the tap count AND enumerate every in-app button on the path (incl. any
   checkout-handoff screen); the two must agree. If the hosted-checkout architecture adds
   a tap the original saved-method 3-tap did not, say so explicitly and recommend the
   resolution — do not report a number the flow contradicts."*

No other changes; the prompt's grounding discipline is the reason this pass verified so cleanly.

---

## §6 · TOOLING / AGENT / FRAMEWORK OPTIMIZATION (lens H)

- **Routing correct:** `ui_ux` → **zuka-designer LED** (per CLAUDE.md table). ✓
  `zuka-reality-checker` PASS (no invented backend — 6 gaps logged as deps; no
  gift/resale creep). `zuka-legal` one-liner PASS (DPPA consent-before-processing). CARE
  framework fit for a design pass. ✓
- **Gap:** for a `touches_money` + `touches_identity` pass, no **zuka-security** ran even
  inline; the offline-QR + auth-moment risks were logged-as-owed (acceptable for specs,
  but see F5 — the build sessions must not repeat the inline-self-gate pattern).
- **Non-gap:** the designer did **not** invoke `zuka-backend` to confirm RPC signatures —
  instead read the migrations directly. Verified accurate here, so no harm; but a
  `zuka-backend` sanity ping is cheap insurance on any pass that pins RPC contracts.
- **Adoptable optimizations (ranked):**
  1. **Design-pass gate profile:** designer + reality-checker + **one domain gate matched
     to the `touches_*` frontmatter** (legal if identity/PII, security if money/QR/offline).
     FDES-01 ran legal but skipped security despite `touches_money:true`.
  2. **Source-first grounding is the win — codify it.** This pass verified 100% clean on
     backend claims *because* it read migrations. Make "read the function body, cite
     `file:line`, never assume a signature/errcode" an explicit design-pass rule.
  3. **`ui-ux-pro-max`** was available for pattern research (the prompt allowed it); no
     evidence it was needed and ZUKA tokens/voice correctly won — fine, noted for
     completeness.

---

## §7 · INNOVATION REGISTER (lens J)

- **Harden-now (DRL-0, MVP):** F1 (tap reconciliation), F2 (register merge), F3 (schedule
  the free path). No dormant capability proposed or built (correct — the pass held the line).
- **Innovate-when-ready:** the *distinct sold-out ZK code → waitlist-honest copy* (§7.7) is
  a genuine future refinement, DRL-gated behind the waitlist backend (not MVP). Recorded,
  not built.
- **No new concept doc authored (deliberate).** The one reusable idea — "lazy `AccountSheet`
  = the soft-wall's write-moment, one identity surface / two skins" — is already owned by
  §3 (soft-wall) + §5D (identity). Authoring a concept doc would duplicate a shared entity
  (concepts-README rule) and add no reliable new source. The free-path gap is a build item,
  not a concept. Discipline held per §5 guardrails ("author only what will genuinely be reused").

---

## §8 · DEFINITION OF DONE

- [x] **Executive verdict** — PASS / constitutional PASS; single next thing = resolve F1.
- [x] **Findings register** — F1–F5 + advisory, most-severe first, each `file:line` +
      failure scenario + fix + needs-ruling flag.
- [x] **Prompt-hardening** — 2 tightenings (§5), rationale per finding.
- [x] **Tooling optimization report** — §6, ranked adoptable list.
- [x] **Innovation register** — §7, harden-now vs innovate-when-ready; concept-doc
      abstention justified.
- [x] **Durable docs authored** — none warranted (justified §7); no low-value doc spawned.
- [x] **ADRs this implies** — the `url_launcher` + QR-painter **new-dependency ADR** the
      design already flags is the only one; no *new* ADR this review adds.
- [x] **Coverage statement** — A(§4) B(F1/verified-clean) C(F5) D(verified-clean) E(F2/F3)
      F(F2) G(§5) H(§6) I(F1/F3/§4) J(§7). All ten run.
- [x] **Review-debt reconciliation** — FDES-01 = first/only design-track session, no debt
      behind it; establishes the RFDES series. RS026 Fable-5 second-opinion debt
      founder-cleared (noted in RS026.md). Remaining cross-track debt: **RF002 on-3G
      timing** (field measure) and the **F003B closure follow-up** (RF003B-F1 guard test)
      — both pre-existing, neither in this track.
- [x] `RESUME STATE` — n/a, completed in one sitting.

---

## §9 · HAND-OFF

```
REVIEW RFDES01 — DONE  (target FDES-01)
Verdict:    PASS · strong, source-grounded design pass; one sacred-proof tap-count tension to resolve
Findings:   0 CRIT / 0 HIGH / 3 MED / 2 LOW  (+1 advisory, +1 forward carry)
Prompt:     hardened (2 tightenings — no unverified SQLSTATE; reconcile tap-count vs flow)
Tooling:    add a design-pass gate profile — one domain gate matched to touches_* (security was skipped despite touches_money)
Authored:   none (concept-doc abstention justified — reuses §3/§5D)
Next build: FREE-PATH — backend session: claim_free_ticket() RPC (M0 blocker, F3) + the url_launcher/QR dep-ADR before the Flutter purchase build
Debt:       design track caught up; cross-track carries (not this track): RF002 on-3G timing, RF003B-F1 guard test
Resume:     none
```
