---
session_id:    "F003B"
date:          "2026-07-10"
slug:          "organiser-identity-finalize"
parent_session: "F003"
status:        "DONE"               # finalized 2026-07-10; RF003B owed
task_domain:   "identity"            # auth + Person provisioning → careful gate
touches_money: false
touches_trust_or_identity: true
drl_impact:    "none"                # levels stay 0; no intelligence
touches_dormant_capability: "none"
model_intent:  "opus-4.8"            # identity domain (fable-bible 06 §1); Sonnet
                                     # only if the founder waives
next_prompt_mode: "founder-directed"
---

# ZUKA — Session F003B · finalize organiser identity provisioning
> Paste into a fresh session. One session, one task.
> **§0:** Load `docs/sessions/_CONTEXT_CAPSULE.md` (identity, traps, env,
> process — do NOT re-read SOUL/CLAUDE wholesale). Then read
> `docs/session-reviews/RF003.md` — this session exists to close its findings.

## 1 · PREFLIGHT (hard gate — the tree is shared and F003 was in-flight)
- `git log --oneline -5` + `git status --short`: determine whether F003's
  files (`register_person` migration, `s022`, `s018_07`, sign_up screen/test,
  auth_repository/config.toml edits, AUTH_HARDENING_CHECKLIST) are still
  uncommitted, partially committed, or landed by another session. **Adapt: any
  RF003 finding already closed on HEAD is out of scope — verify, don't redo.**
- DB reachable (capsule env; warm-up `SELECT 1`).
- Confirm RF003's F1 still reproduces on current source: `signIn` never calls
  `registerPerson` while comments promise confirm-then-provision.

## 2 · THE ONE TASK — close RF003 F1/F2/F3/F4 and FINALIZE F003
1. **F1 (HIGH) — build confirm-then-provision for real.** Plan-gate first
   (state findings + recommendation, wait for founder ruling):
   - **(a) RECOMMENDED:** stash DPPA consent (boolean + timestamp) in auth
     metadata at sign-up (displayName already is); on any successful sign-in
     where `resolvePersonId` returns null, call the idempotent
     `register_person` with the stashed consent, then re-resolve. Covers the
     hosted email-confirmation posture end-to-end.
   - (b) delete the promise: remove the confirm-then-provision comments and
     hard-gate `enable_confirmations=false` with a written pre-deploy blocker.
   Consent is the crux: `register_person` is DPPA-gated — no consent, no
   Person. If metadata consent is absent (legacy account), surface the
   consent screen before provisioning; never default it to true.
2. **F2 (MED)** — align `supabase/config.toml` password policy with the UI's
   "8+ characters" promise; finish `docs/architecture/
   ZUKA_AUTH_HARDENING_CHECKLIST.md` as the pre-deploy gate doc.
3. **F4 (LOW)** — map SQLSTATE `40001` in `ZukaRpcClient.mapPostgrestError`
   (idempotent RPC ⇒ "That didn't go through — tap again." + one safe retry
   is acceptable for register_person only; no blanket retries, ADR-021 spirit).
4. **F3 (MED) + finalize (R016-J1):** stage **only** F003/F003B paths (name
   every foreign file you are NOT staging — S025 vendor_order work is
   co-resident); F003 session file → `status: DONE`, filled DoD, archived;
   build rows in `_INDEX.md` for F003 + F003B.

**OUT of scope:** RF004 items (eagerError/toLocal — separate follow-up);
any vendor/S025 file; enabling email confirmation in prod config (that is a
deploy decision the checklist gates, not this session's toggle).

## 3 · EXECUTION RULES
Gates: `zuka-security` (auth surface + consent path) · `zuka-tester` (prove
it: a fresh auth user with no Person, signing in post-confirmation, gets
provisioned exactly once — extend `s022`/Flutter tests; re-run `s018_07`
race) · `zuka-reviewer` (doc-comments cite the code that exists — the F1
class). Verify: `flutter analyze` + `flutter test` + s022 green with teeth.

## 4 · DoD
- [ ] F1 closed per ruling (built OR promise deleted + gate documented)
- [ ] Consent never defaulted; DPPA path tested
- [ ] F2 aligned + checklist committed · F4 mapped + unit test
- [ ] F003 + F003B finalized: DONE, archived, indexed, explicit-path commits
      (no AI trailer)
- [ ] Capsule traps swept: №1 ACL-verified, №2 auth.uid, №5 teeth, №9
      comments-cite-code

## 5 · CLOSE
Fill DoD → 4-line summary → founder confirms DONE → **stop** (founder-directed
next; RF-review owed for F003B). Hand-off per template §7, including
`context: <model> · <~% window> · escalations: <n>` (fable-bible 07 §6).
