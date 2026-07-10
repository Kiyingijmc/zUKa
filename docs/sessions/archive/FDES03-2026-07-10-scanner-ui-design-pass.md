---
session_id:    "FDES-03"
date:          "2026-07-10"
slug:          "scanner-ui-design-pass"
parent_session: "FDES-02"            # needs §9's /scan slot (landed f9854ff)
status:        "DONE"                # executed 2026-07-10, Fable 5 inline
task_domain:   "ui_ux"               # zuka-designer domain; smart_bucket_qr overlay
                                     # honoured via a REAL zuka-security gate
touches_money: false
touches_trust_or_identity: true      # gate identity/PIN; person_id exposure finding
drl_impact:    "none"
touches_dormant_capability: "none"   # Pro tiers/hierarchy explicitly fenced OUT
model_intent:  "fable-5"             # founder-directed interactive pass
next_prompt_mode: "founder-directed"
---

# ZUKA — Design Pass FDES-03 · Scanner UI (§10, M0 check-in)

> Part 2 of the whole-app design arc (FDES-02 = shell/§4/free-flow). Specs
> only — no code. Worktree `session/FDES-03`. Review owed: **RFDES03**.

## Founder rulings (this session)
1. **Entry = "two doors, one PIN gate":** organiser [Set up gate] (creates
   session + shows code/PIN hand-off) AND a top-level `/scan` cold entry for
   PIN-only operators with no ZUKA account (matches the migration ACLs:
   generate = authenticated-only; download/sync = anon+authenticated).
   Organiser auth never skips the PIN.
2. **Result grammar = five states:** VALID · ALREADY CHECKED IN ·
   NOT IN THIS GATE'S LIST · STALE LIST/TICKET · OFFLINE-ACCEPTED pending
   sync — mapped 1:1 onto the backend's own outcomes (`check_in_ticket`
   errcodes + `sync_offline_scans`' CONFIRMED/ALREADY_IN/DUPLICATE/
   INVALID_STATE/TOKEN_NOT_FOUND enum).

## What was written (living doc §10, DRAFTED)
Two doors + hand-off screen (a treated security surface) · session entry
under the S013 wrong-PIN contract (neutral mismatch copy, no attempt counts;
ZK423 lockout copy honest without aiding brute force; assert-before-crypt
vs crypt-first split stated per endpoint) · manifest download states incl.
ageing/expired honesty (24h `valid_until`) · five-state scan screen with
operator-first night-legible copy, amber for already-in (the migration's own
"AMBER + escalate" cue), coral banned from scan verdicts · offline queue +
sync reconciliation (capacity overrun surfaced-never-blocked, ADR-014;
server clamps client clocks — trap 10) · 2GB/3G budget · ADR-021/ADR-023
cache split stated exactly. Every backend claim cited migration file:line.
Sources: `20260630170000` (session+PIN), `20260630170001` (+`20260705110001`)
check-in, `20260703100000` rotation, `20260703100001/100002` manifest+RPCs,
`20260704100000/100002` throttle. Scope fence held: Pro tiers/staff
hierarchy/delegation OUT (`CONCEPT_Scanner_Pro_Capability_Model.md` = Tier-2
concept space).

## Gates
- **zuka-security (REAL subagent gate on the spec — the RFDES01-F5 pattern,
  named, verdict recorded): PASS-WITH-NOTES.** 0 CRIT / 0 HIGH / 3 MED /
  4 LOW. PIN/lockout UX honesty = clean PASS (copy provably non-oracular —
  wrong-PIN/unknown-session/no-manifest are byte-identical server-side).
  **All spec-side fixes applied same-session:** ① person_id
  write-once-to-screen discard rule (Identity-Graph MED; backend follow-up
  logged to drop it from the anon return) · ② revocation honesty — a shared
  code+PIN is un-revocable at M0; deactivate/PIN-rotate RPC elevated to a
  **named M0 security dependency** · ③ manifest + offline queue at-rest
  encryption (Keystore/Keychain) · ④ [Set up gate] generates the manifest
  at setup (correct-PIN-empty-result trap) · ⑤ FLAG_SECURE on hand-off +
  PIN entry; corrected "the PIN's controls are throttle + revocation, not
  token rotation" · ⑥ INVALID_STATE broadened to refund/cancel-after-
  generation with the forward-note for the refund builder. Informational:
  session-id timing side-channel (negligible, 122-bit key) — noted for the
  build gate. **Explicit: this gate does NOT discharge the §10 BUILD
  session's own zuka-security gate (RFDES01-F5)** — client storage, PIN
  in-memory lifetime, and response-field discard land there.
- Designer-lead note: the zuka-designer subagent was twice interrupted by
  session usage limits (it completed the ground-truth reads + Status Index
  row); the §10 write-down happened inline from its grounding method
  (source-first, file:line cites) + the founder rulings. Recorded for RFDES03.

## DoD
- [x] Founder checkpoint ruled (two doors + five states) before spec
- [x] §10 DRAFTED; every backend claim cited migration file:line
- [x] REAL zuka-security subagent gate ran; verdict + all fixes recorded
- [x] §8.4/§10 stale-token semantics agree (stale display fails live scan;
      manifest window characterized per the gate's analysis — the rotation
      "hole" is NOT live; the refund-after-generation residual is named)
- [x] Pro-tier scope fenced (zero hierarchy/delegation content)
- [x] Status Index row + 4 global Open-Questions rows (camera dep → ADR-030 ·
      deactivate RPC = M0 security dep · person_id drop · ZK423 mapping)
- [x] Worktree; explicit-path commits; no AI trailer; ff-only merge; _INDEX row
- [x] Review owed: RFDES03

## Hand-off
```
FDES-03 — DONE (design pass, specs only)
Ruled:   two doors/one PIN gate · five-state result grammar
Wrote:   §10 Scanner (M0) — source-cited, security-gated (PASS-WITH-NOTES,
         6 spec fixes applied), Pro-tier fenced
Blocks:  §10 build on ADR-030 (camera/QR dep) + deactivate RPC (M0 security
         dep) + build-time zuka-security gate (F5 carry, NOT discharged here)
Next:    review sitting RFDES02 + RFDES03
```
