---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "RFDES02"
review_track:  "FDES"
date:          "2026-07-11"
slug:          "review-of-FDES-02"
parent_session: "FDES-02"
status:        "DONE"
task_domain:   "meta_review"
touches_money: false
touches_trust_or_identity: false
drl_impact:    "none"
model:         "opus-4-8"            # verification spine: independent zuka-reviewer
                                     # subagent ON Opus 4.8; scribe: Fable 5
                                     # (builder-adjacent — disclosed, see §1)
review_target: "FDES-02"
resume_of:     "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# RFDES02 — Master Engineering Review · target = FDES-02 (app shell + §4 + free-claim design pass)

> Second review of the design track. **Independence model (disclosed):** the
> scribe of this report also executed parts of FDES-02 inline (after the
> zuka-designer subagent was cut by session limits). To keep the verification
> honest, ALL findings and verified-clean determinations below come from an
> **independent zuka-reviewer subagent run on Opus 4.8** that re-derived every
> claim from source with no build context — the RF003B-cleared concurrence
> pattern. The founder directed this sitting explicitly.

## §1 · Ground truth & review-debt gate
- **Debt gate (design track):** FDES-01 → RFDES01 (DONE). Un-reviewed design
  sessions, oldest first: FDES-02, FDES-03. Target locked = **FDES-02**
  (oldest); RFDES03 follows in this same sitting. No gap skipped.
- **Target state:** DONE, commit `f9854ff` (rebased over a sibling resync that
  promoted the S028 prompt into `NEXT.md` — path refs fixed pre-merge). Record:
  `archive/FDES02-2026-07-10-app-shell-saved-free-flow.md`.
- **Claimed vs shipped:** claims to discharge RFDES01-F1 (auto-advance ruling)
  + F2 (8-row merge), write §9 (Two Doors shell), §4 full, §6.3/§7.2b
  free-claim branch S028-aligned, with reality-checker PASS + legal no-High
  (5 amendments applied). Verified shipped: all of it (see §3/§4).
- **Reviewer environment note:** the zuka-reviewer subagent is Read/Grep/Glob
  only — commit-diff inspection was not possible; verification ran against the
  worktree file state (branch `session/RFDES0203`, forked from `41bf95a`).

## §2 · EXECUTIVE VERDICT
**PASS-WITH-CONCERNS** — constitutional PASS. Every teeth-check held: the
returning-buyer tap arithmetic is now literally consistent across §7.1/§7.2/
the component entry (`[Continue to payment]` greps to exactly three hits, all
fallback contexts); **all eight S028 citations verified against `NEXT.md`
line-by-line**; F2's 8 rows landed; RESERVED slots carry zero spec; §4
invented no backend (migrations grep = zero save/follow RPCs, all logged as
deps); bookkeeping and the append-only RFDES01 resolution notes are clean.
The two findings are LOW terminology/consistency residue in text FDES-02 did
not touch but should have reconciled. **Both fixed in this review sitting.**

## §3 · FINDINGS REGISTER

### C1 · LOW · lens A (terminology) · CONFIRMED · **FIXED in-review**
**RSVP-language residue contradicted §7.2b's own Going≠ticket severance.**
§7.7's heading still read "FREE / RSVP PATH DOES NOT EXIST" — naming the
`claim_free_ticket` path an "RSVP path", the exact conflation §7.2b bans
(living doc, was `:966`). §3's "Going (=RSVP)" gloss is defensible
(attendance-only reading survives) and was left as-is.
*Failure scenario:* a builder names the free path "RSVP" in code/copy off the
§7.7 heading. *Fix applied:* heading renamed **FREE-CLAIM PATH … scheduled as
S028**, with the severance cited.

### C2 · LOW/advisory · lens B/I (Sacred Proof #3) · CONFIRMED · **FIXED in-review**
**The Design-Foundations Proof-3 gloss (`:55`) still described the superseded
saved-method flow** ("detail → pay (saved method) → confirm") while §7
implements 2 in-app taps + the external Flutterwave approve. The canonical
anchor a reality-checker cites disagreed with the flow the doc specs.
*Fix applied:* Foundations gloss reconciled to the hosted-checkout
composition with a pointer to §7.1's enumeration.

### Verified-clean (independent re-derivation — do not re-litigate)
1. **F1 discharge holds:** §7.1 counts, §7.2 flow, CheckoutHandoff component
   agree; auto-advance beat is zero-tap; back-during-beat cancel present;
   3 taps true by transparent enumeration (2 in-app + external approve,
   disclosed in-doc) — exactly founder-ruled option (a).
2. **S028 fidelity:** all 8 cited ranges in `NEXT.md` (`:104`, `:66-68`+
   `:124-126`, `:108-109`, `:112-117`, `:118-119`, `:120-122`, `:81-87`,
   `:159-160`) say what §7.2b claims; nothing pinned beyond S028; dedupe
   marked CONTINGENT + global row.
3. **F2 discharge:** all 8 rows present in the global Open-Questions table.
4. **RESERVED slots:** /inbox · /gift/:token · /g/:id/vendors = name-glosses
   only. **/scan rationale judged SOUND** — architectural placement grounded
   in real migration ACLs, load-bearing for §9.5/§9.6, defers UX to FDES-03.
5. **§4 invented nothing;** push consent follows the F003 append-only
   grant/revoke posture.
6. **Bookkeeping:** Status Index consistent; §8.2 deviation amended in place
   with marker; RFDES01.md notes append-only (originals intact); Bible
   Deviations Register untouched (correct — living-doc deviation, not Bible).
7. **Constitutional:** terminology clean; coral-live-only holds incl. the
   Tickets-tab badge condition; Vol 16 anti-bait; Proof 2 survives §9.4 (+
   DPPA non-re-identification guardrail); ADR-028 "no new deps" accurate
   (`StatefulShellRoute.indexedStack` is go_router core since v10).

## §4 · CONSTITUTIONAL CONFORMANCE (lens A) — PASS
See verified-clean #7. No deviation beyond the logged §8.2 amendment.

## §5 · PROMPT/PROCESS-HARDENING (lens G)
FDES-02 had no pasted prompt (founder-interactive); its process contract was
the approved plan. One hardening: **a pass that introduces a terminology
severance must grep the doc for the severed term before closing** (C1 was one
grep away). Adopted into the design-pass checklist via this report.

## §6 · TOOLING (lens H)
Routing correct (zuka-designer led the IA brainstorm; reality-checker + legal
gates matched `touches_*`; legal's 5 amendments applied same-session — the
RFDES01 §6 "gate profile" recommendation was followed). Session-limit
interruption of the designer subagent was honestly disclosed in the record
and cost nothing here (the options work was already delivered; the write-down
was verified against source by this review).

## §7 · INNOVATION REGISTER (lens J)
Nothing dormant proposed or built. The push-consent grant/revoke ledger reuses
F003's posture rather than inventing a new consent model — correct reuse.

## §8 · DEFINITION OF DONE
- [x] Executive verdict + findings register (C1/C2, both fixed in-review)
- [x] Independent verification spine named (zuka-reviewer on Opus 4.8);
      builder-adjacency disclosed
- [x] Verified-clean list recorded (7 items)
- [x] Coverage: A(§4,C1) B(vc1,C2) E(vc3) F(vc6) G(§5) H(§6) I(C2,vc7) J(§7);
      C/D minimal surface (no security/dependency deltas in target — legal +
      reality gates already ran in-session and were re-verified)
- [x] Review-debt reconciliation: design track after this sitting = fully
      reviewed (FDES-01/02/03)

## §9 · HAND-OFF
```
REVIEW RFDES02 — DONE (target FDES-02)
Verdict:  PASS-WITH-CONCERNS (constitutional PASS) · 0 CRIT/HIGH/MED · 2 LOW, both FIXED in-review
Teeth:    tap arithmetic literal · 8/8 S028 citations verified · F2 rows landed ·
          RESERVED slots empty · §4 invented nothing · ADR-028 claim accurate
Fixed:    §7.7 heading RSVP residue → FREE-CLAIM PATH · Foundations Proof-3 gloss reconciled
Process:  new checklist rule — grep for a severed term before closing a severance pass
Next:     RFDES03 (same sitting)
```
