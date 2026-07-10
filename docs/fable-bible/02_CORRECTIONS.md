# 02 — Corrections: what we have been doing wrongly, and the fix

```
Living register · started 2026-07-10 (Fable 5)
Status codes   OPEN · FIXED(<commit>) · RATIFIED(<where>)
Rule           A correction is never deleted; it graduates. Reviewers open
               every review by sweeping this list (known classes first).
```

Honest framing: most of these were *found by the project's own process* —
that the register exists is a strength. But several have stayed open across
multiple sessions, which is itself finding A.

## A · Governance drift

**A1 — The tooling layer was never ADR'd. `FIXED (ADR-024, 2026-07-10)` —
ratified + executed same day: agents trimmed 232→16 (reversible,
`~/.claude/agents_retired_adr024/`), Ruflo retired from global CLAUDE.md,
installer header carries the governance notice. Graduates to RATIFIED when a
reviewer confirms a post-reinstall re-trim actually happens.**
Red line 7 says every dependency — dev tooling included — needs an ADR.
gstack, Superpowers, 232 agency-agents, and Ruflo were installed by
`zuka_orchestration_install.sh` with no decision record. Seven days of
sessions have run on an unconstitutional toolchain while the constitution was
enforced strictly on the *product* (a double standard the Bible doesn't allow).
**Fix:** write **ADR-024** in one sitting: ratify the kept set (see
`07_TOKEN_CONTEXT_GOVERNANCE.md` §4 for the recommended keep/retire list),
retire the rest, and add "tooling change ⇒ ADR" to the installer's own header.
One Sonnet session.

**A2 — Unfinalized-session limbo recurs. `OPEN` (S016 → F004 → F003; R016-J1).**
Code lands on `main` while the session file stays `PLANNED`, no `_INDEX` row,
not archived. The audit chain — the project's core governance asset — silently
desynchronizes from git truth.
**Fix:** ratify into `_TEMPLATE §5`: *a session that has touched `main` may not
end its context window without either finalizing or writing a
`status: UNFINALIZED` row into `_INDEX.md` naming what's missing.* The
review template already treats finalize-gaps as findings; make the session
side symmetric.

**A3 — Mixed working tree across concurrent sessions.
`RATIFIED (2026-07-10)` — worktree isolation is now MANDATORY for parallel
sessions (`_TEMPLATE §1a` + §3 tree-discipline rule + capsule), after the
2026-07-10 night proved the failure mode five times in ~two hours: S025's
commit swept FDES-01's staged blobs (then amended them out), S025's own
ledger row was displaced, FDES-01's row landed twice, and F003B's rows rode
a dedupe commit — three sessions, one git index, content swept in BOTH
directions. All repaired forward, nothing lost — but only because every
collision was noticed. History: RF003-F3 flagged the class; explicit-path
staging alone proved insufficient (it protects your commit's content, not
your index from siblings).**

**A4 — Builder-authored review. `MITIGATED, keep watching` (RS026).** The
S026 review was written by S026's builder; it compensated with live
re-verification and a Fable-5 second opinion — which found the one material
error (F2: a false rationale about vendor tier readability). Proof that
independence matters.
**Fix (ratify):** builder-authored reviews are allowed only with (a) the
banner, (b) live re-verification, (c) a cross-model second opinion. Already
de-facto; write it into `_REVIEW_TEMPLATE.md`.

## B · Engineering

**B1 — Confirm-then-provision asserted but unbuilt. `FIXED (F003B, ed9d68a/0f0d8d2;
RF003B CLEARED a9b7adc)`.** Original defect: `auth_repository.dart` comments promised
provisioning on first confirmed sign-in while `signIn` never called `registerPerson`
— latent only because local auth kept `enable_confirmations=false`; enabling it (F003's
own hardening goal) would have stranded every hosted sign-up. F003B **built it**:
sign-up stashes DPPA consent+name in auth metadata → first confirmed `signIn` returns a
null person → `OrganiserSession.signIn` reads the pending registration and calls the
idempotent `register_person`. "Never fabricate consent" is enforced in code; the DPPA
guard is now exercised by 8 direct unit tests (typo-proof via shared `static const`
keys), teeth-proven, 21/21 green; independent `zuka-security` + `zuka-reviewer` both
CONCUR. F2 (password policy) and F3 (clean staging) closed with it.

**B2 — Offline discovery can hang up to 10s on a half-down backend. `OPEN` —
RF004-F1 MED.** The prompt mandated `eagerError:true`; the code shipped
without it, with a comment rationalizing the slower behavior. Violates the
spirit of sacred proof 2 on 3G.
**Fix:** one-line + an offline-fast-fail test; fold into the F004-followup
session with `toLocal()` edge tests.

**B3 — Doc-comments that describe intent as fact.** B1's root class: comments
claiming code exists that doesn't. RF003 proposed the check; not yet ratified.
**Fix (ratify):** reviewer standing step — *every doc-comment that cites a
behavior must cite the code that implements it.*

**B4 — Error-message string matching on auth provider text.**
`auth_repository.dart:91-98` branches on `raw.contains('already registered')`
— brittle against Supabase Auth copy changes; a copy change would silently
degrade the duplicate-email UX to the generic failure (fail-safe, but
untracked).
**Fix:** low priority; prefer `AuthException.code` where the SDK exposes it,
and add a canary unit test that documents the strings we depend on.

**B5 — No Flutter-aware review gate. `OPEN` — RF004 tooling finding.** The
zuka-* gates are SQL-first; a Dart offline-path defect (B2) sailed past them.
**Fix:** add a `zuka-flutter` agent (or extend zuka-tester) with an explicit
client checklist: RPC-wrapper bypasses, timeout coverage, offline degradation,
NO-CACHE list, `const` discipline. Routed in `06_MODEL_ROUTING_PLAYBOOK.md`.

## C · Documentation economics

**C1 — Three overlapping architecture layers. `OPEN`.** bible-v4 (420K,
canonical) + canonical-volumes (1.1M, the V1-era source it synthesized) +
`ZukaBibleV4_Complete_SingleFile.md` (a concatenated duplicate of all 25
volumes). Drift risk (an edit to a volume never reaches the single-file) and a
standing trap for any model that greps `docs/` and loads the wrong layer.
**Fix:** move `canonical-volumes/` + the single-file under `docs/archive/`
with a pointer README ("historical source — bible-v4 is canonical"); grep
sessions then can't land on them by accident. Pure `git mv`, one Haiku-grade
task inside any session.

**C2 — `_INDEX.md` review cells have become 500-word blobs.** RS022–RS026 rows
are full review summaries *inside a table cell* — unreadable, and every future
session that loads the index pays for all of it.
**Fix:** new rows = one line (verdict + counts + top finding + link); details
live in the RS file, which already exists for exactly that purpose. Backfill
optionally; the rule matters more than the backfill.

**C3 — Session prompts restate the constitution.** Each ~380-line prompt
re-explains identity, traps, and conventions that never change, then every
session re-reads SOUL + CLAUDE + concepts.
**Fix:** `docs/sessions/_CONTEXT_CAPSULE.md` (shipped with this layer) — one
page holding the invariants; prompts reference it and spend their lines on
task-specific truth only. Template §0 shrinks to: capsule + task files.

## D · Tooling & context tax (headline numbers in 07)

**D1 — 232 global agency-agents cost >15k tokens of descriptions in every
session. `FIXED (ADR-024, 2026-07-10)` — trimmed to the 16-agent keep set.**
(memory: agent-description-token-limit) and approximately none of
them are used by ZUKA sessions — the 9 project agents lead everything.
**Fix:** trim `~/.claude/agents/` to the ~15 personas 07 §4 names; the
installer re-trims after reinstall (it is installer-managed, not git-tracked).

**D2 — Skill/plugin sprawl without a sanctioned menu.
`RATIFIED (ADR-024, 2026-07-10)` — 07 §4 is now the menu of record.** ~57 gstack skills +
~9 plugin families are installed; ZUKA sessions legitimately use perhaps a
dozen (supabase, superpowers process skills, code-review/pr-review, sentry,
product-management brainstorm/spec, ui-ux-pro-max, legal DPPA checks).
Some actively conflict with house rules (gstack `/ship` auto-PR flow vs the
explicit-path/no-trailer commit convention; `/commit` with the AI trailer).
**Fix:** 07 §4's sanctioned menu, ratified by ADR-024 (A1). Not uninstalling
globally — *scoping*: what ZUKA sessions may reach for.

## E · Delivery

**E1 — CI ran the proof but was silently red, and lacked the client gate.
`FIXED (6faedad + c8fcc54 + b9c2714, 2026-07-10/11)` — correcting this entry's
first print.** The first print claimed the workflow "doesn't run the full sweep +
clean migration apply" — **factually wrong**: `.github/workflows/supabase-checks.yml`
has done a from-scratch `supabase db reset` + the full s004–s024 sweep on every
push since **2026-07-05**. The real defect the 2026-07-10 audit found was worse:
**every run since inception was RED and nobody watched it.** Root cause —
`20260704110000` did `REVOKE ALL … FROM PUBLIC` on both discovery feeds and
re-granted only anon+authenticated, stripping `service_role`'s implicit grant;
on a clean apply (CI) `s014[12]` RAISEs. The **local dev DB carried an
out-of-band `service_role` grant** (in no migration) that masked it — so local
sweeps were green while CI was red for five days. Fixing that only exposed the
next clean-apply-only failure (s015/s017/s018 asserted a non-existent "residual
anon SELECT grant"; and the s018 concurrency [1c] teeth stripped its own twin's
authenticated EXECUTE by revoking PUBLIC) — a whole chain the drift had masked.
**Fixes landed:** migration `20260710130000` (service_role grant + FORCE-RLS
backfill + R004-F1 REVOKE); `c8fcc54` (flutter analyze/test job); `30726a2`
(the three anon-denial test corrections); `13dc6f6` (concurrency [1c] re-grant);
`b9c2714` (the s018 concurrency harness now runs in CI). **First green run in
the project's history: 2026-07-10.** All five CI enforcements green on the runner.

**E1a — RATIFIED (2026-07-11): a red CI is a stop-the-line signal.** The five-day
blindness above was not a tooling gap — the workflow worked; nobody *looked*.
Standing rule, now constitutional to the delivery process: **a session that
pushes to `main` checks its CI run and does not consider itself finalized while
that run is RED.** A red run is either fixed forward in the same session or
recorded as a `status: UNFINALIZED` `_INDEX` row naming the failure (the A2
finalize-or-limbo rule, applied to CI). "Green locally" is never the finalize
gate — clean-apply CI is, because the dev DB drifts from it (that drift is the
root of this entire entry). Reviewers add "did the target's CI go green?" to the
finalize-gap sweep.

**E2 — Go-live blockers have no single tracking surface.** Webhook sandbox
verification (R007-F6), ADR-026 settlement ruling, DPPA erasure (ADR-025),
auth hardening checklist — each lives in its own review; none has a "must be
green before first paying user" gate.
**Fix:** `05_MILLION_DOLLAR_ROADMAP.md` M0/M1 exit criteria are now that
surface. Keep it updated or it becomes lie-shaped.

## Recurring failure patterns (reviewers: sweep these first)

1. Shared table, two trust domains → reader leak (RS024-F1; now also the
   design rule in the Communication OS concept).
2. Test asserts a NOTICE, not an exception (R005 class — extinct but check).
3. Comment/prose claims unbuilt behavior (F003-F1 class).
4. Session touches `main` without finalizing (A2).
5. Prompt-mandated hardening silently dropped in execution (RF004-F1 class —
   diff the DoD against the diff).
6. REVOKE text present but effective ACL unverified (use
   `has_function_privilege`; auto-grant trap).
7. Session pushed to `main` and left its CI run RED (E1a — a red run blocks
   finalize; fix forward or write an UNFINALIZED `_INDEX` row).
8. "Green locally" claimed as done while clean-apply CI is untested — the dev DB
   carries out-of-band grants that mask clean-apply failures (E1 root cause).
