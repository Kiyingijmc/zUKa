---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "RFDES03"
review_track:  "FDES"
date:          "2026-07-11"
slug:          "review-of-FDES-03"
parent_session: "FDES-03"
status:        "DONE"
task_domain:   "meta_review"
touches_money: false
touches_trust_or_identity: false
drl_impact:    "none"
model:         "opus-4-8"            # verification spine: independent zuka-reviewer
                                     # subagent ON Opus 4.8; scribe: Fable 5
                                     # (builder-adjacent — disclosed, see §1)
review_target: "FDES-03"
resume_of:     "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# RFDES03 — Master Engineering Review · target = FDES-03 (Scanner UI §10 design pass)

> Third review of the design track, same sitting as RFDES02. **Independence
> model (disclosed):** the scribe also wrote §10 inline (zuka-designer subagent
> twice cut by session limits). All findings below come from an **independent
> zuka-reviewer subagent on Opus 4.8** that re-derived every §10 backend claim
> from the migration bodies with no build context. That independence earned
> its keep: the two MED findings sit exactly in the builder's blind spot —
> fidelity of the pass's own online mapping — and only the independent
> re-derivation caught them. Founder-directed sitting.

## §1 · Ground truth & review-debt gate
- **Debt gate:** RFDES02 completed first in this sitting (oldest-first);
  target locked = **FDES-03**. Design track fully reviewed after this report.
- **Target state:** DONE, commit `41bf95a`. Record:
  `archive/FDES03-2026-07-10-scanner-ui-design-pass.md`.
- **Claimed vs shipped:** §10 under two founder rulings (two doors/one PIN
  gate; five states), a real zuka-security gate (PASS-WITH-NOTES, 6 fixes
  applied), Pro-tier fence, source-cited claims. Verified: ~95% of citations
  re-derive correctly; the security-gate trail is fully real (all 6 fixes
  present in text, all 4 Open-Questions rows exist, build-time gate explicitly
  NOT discharged). The gap is the two online-column over-claims below.
- **Reviewer environment:** Read/Grep/Glob only; commit diff not inspected —
  file-state verification on branch `session/RFDES0203`.

## §2 · EXECUTIVE VERDICT
**PASS-WITH-CONCERNS** — constitutional PASS; NOT build-ready as originally
written. The security lane is clean (the gate held it), the ACL-driven door
split is exactly right, the throttle attribution per endpoint is correct, and
the scope fence held. But independent re-derivation of the five-state grammar
found the ONLINE column over-claimed twice (F1/F2) — breaking §10's own
"mapped 1:1, the truth about every scan" headline. **All findings fixed
in-review; with the corrected table, §10 stands.**

## §3 · FINDINGS REGISTER (most-severe first)

### F1 · MED · lens B (online five-state fidelity) · CONFIRMED · **FIXED in-review**
**The online amber ALREADY-IN mapping rested on an errcode a normal re-scan
cannot produce.** `check_in_ticket` locates the ticket only by
`WHERE t.qr_token = p_qr_token` (`20260705110001:108`) and NULLs that token on
check-in (`:160`) — so an online re-scan of a used ticket returns
`no_data_found` and landed in the red NOT-IN-LIST verdict; the `23505` guard
(`20260630170001:64-66`) fires only in a same-moment race.
*Failure scenario:* a passback attempt (or honest re-scan) gets "not on this
gate's list" (red) instead of "already in — investigate" (amber) — the wrong
story at the exact moment ADR-014 wants the right flag.
*Fix applied:* table corrected — online ALREADY-IN marked effectively
unreachable; NOT-IN-LIST online now states used-vs-unknown indistinguishability
with the §8 "You're in" attendee-screen disambiguation copy; backend restore
(online `redeemed_token_fp` lookup, mirroring sync `20260703100002:394-412`)
logged in §10.11 + the global Open-Questions table.

### F2 · MED · lens B · CONFIRMED · **FIXED in-review**
**Online `check_violation` (non-ISSUED status / expired token,
`20260705110001:121-130`) had no home in the five-state table** — the
refund-after-generation residual §10.7 handles offline had no online
counterpart.
*Fix applied:* `check_violation` mapped into the STALE LIST / STALE TICKET
row's online column ("This ticket isn't valid any more — expired or
cancelled") — the five-state ruling is preserved; the state's "state changed
since issue" semantics absorb it honestly.

### F3 · LOW · lens 1 (citation fidelity) · CONFIRMED · **FIXED in-review**
The client-clock claim cited the superseded manifest migration's
degrade-block (`20260703100002:291-298`), which contains no clamp; the
in-force clamp into `[starts_at, now()]` is `20260704100002:459-473`.
*Fix applied:* re-cited to the in-force body, degrade fallback noted.

### F4 · LOW/NIT · lens 1 · CONFIRMED · **ACCEPTED (recorded, not churned)**
Several anchors point at header comments or the superseded manifest migration
rather than in-force code lines (qr-burn, bcrypt cost, wrong-PIN contract).
Each verified *behaviourally true*; correctness unaffected. Recorded as a
standing rule for future passes: **anchor to executable lines in the in-force
migration, not comments** — bulk re-anchoring §10 now would churn a reviewed
doc for zero semantic gain.

### F5 · NIT · lens 6 (copy honesty) · CONFIRMED · **FIXED in-review**
Amber copy promised "checked in at 21:14" — a timestamp the backend returns
on neither already-in path. *Fix applied:* timestamp dropped; local-queue
duplicates (the only path with a time) may show their local scan time.

### Verified-clean (independent re-derivation — do not re-litigate)
Two-doors ACL grounding exact (create = organiser-only w/ ownership guard;
download/sync anon-granted, in-force re-grants `20260704100002:359,618`) ·
PIN format + bcrypt cost-10 · **throttle attribution per endpoint correct**
(assert-before-crypt 5/10min session-keyed vs crypt-first 10/10min
gathering-keyed; wrong-PIN = empty-not-raise) · manifest content/validity/
upsert per ADR-023 · sync enum complete + capacity-overrun
surfaced-never-blocked · qr_token NULL + fp on check-in · "AMBER + escalate"
quote exact · ADR-021/023 split stated precisely · §8.4↔§10 stale agreement +
the gate's rotation analysis (rotation hole NOT live; refund-after-generation
is the residual) · **all 6 security-gate fixes landed in text; all 4 OQ rows
exist; RFDES01-F5 build gate explicitly not discharged** · Pro-tier fence:
zero Tier-2 content · constitutional: coral absent from all scan verdicts,
ADR-014 flags-not-blocks, terminology clean, no dark patterns.

## §4 · CONSTITUTIONAL CONFORMANCE (lens A) — PASS
See verified-clean. The five-state founder ruling is preserved through the F2
fix (mapping, not a sixth state).

## §5 · PROMPT/PROCESS-HARDENING (lens G)
1. **Builder-adjacent write-downs ship over-claims in their own mapping** —
   F1/F2 landed precisely where the author's independence was missing, while
   the security gate (a different lens) correctly didn't catch them. Rule:
   when a design pass is written builder-inline, the follow-up review must
   re-derive the pass's OWN mapping tables from source (this sitting did).
2. **Anchor citations to executable in-force lines, never comments or
   superseded bodies** (F3/F4).

## §6 · TOOLING (lens H)
The RFDES01-F5 pattern executed correctly: a real, named zuka-security
subagent gated the spec with a recorded verdict and its 6 fixes verifiably
landed. The session-limit interruptions were disclosed and the recovery
(inline write-down + independent review teeth) is now a recorded pattern
(memory + this report). Model routing honoured: verification on Opus 4.8.

## §7 · INNOVATION REGISTER (lens J)
The "attendee's phone is the disambiguator" copy move (F1 fix — §8's
CHECKED_IN 'You're in' screen resolves the online used-vs-unknown ambiguity
at the gate) is a genuine zero-backend UX resolution; recorded as reusable.
Nothing dormant built.

## §8 · DEFINITION OF DONE
- [x] Executive verdict + findings (F1–F5; 4 fixed in-review, F4 accepted)
- [x] Independent verification spine named; builder-adjacency disclosed
- [x] Verified-clean list recorded
- [x] Security-gate trail verified (6/6 fixes, 4/4 OQ rows, F5-carry intact)
- [x] Coverage: A(§4) B(F1/F2) C(gate-trail) D(camera dep→ADR-030 correctly
      gated) E(OQ rows) F(F3/F4) G(§5) H(§6) I(five-state ruling preserved)
      J(§7)
- [x] Review-debt: design track FULLY REVIEWED (FDES-01/02/03 ↔ RFDES01/02/03)

## §9 · HAND-OFF
```
REVIEW RFDES03 — DONE (target FDES-03)
Verdict:  PASS-WITH-CONCERNS (constitutional PASS) · 2 MED + 1 LOW + 2 NIT ·
          4 FIXED in-review, 1 accepted-as-rule
Headline: independence earned its keep — the online five-state mapping
          over-claimed twice (amber ALREADY-IN unreachable online;
          check_violation unmapped); table corrected, backend restore logged
Carries:  §10 BUILD owes its own zuka-security gate (RFDES01-F5, intact) ·
          deactivate/PIN-rotate RPC = M0 security dep · ADR-030 (camera/QR +
          url_launcher deps) before any purchase/scanner Flutter build
Process:  two rules adopted — re-derive builder-inline mapping tables in
          review; anchor cites to in-force executable lines
Track:    design track fully reviewed; next design work is founder-directed
```
