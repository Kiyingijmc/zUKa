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

**B1 — Confirm-then-provision asserted but unbuilt. `OPEN` — F003-F1 HIGH.**
`auth_repository.dart` comments promise provisioning on first confirmed
sign-in; `signIn` never calls `registerPerson`. Latent only because local auth
keeps `enable_confirmations=false`; enabling confirmation (F003's own
hardening goal!) would strand every hosted sign-up.
**Fix:** F003-finalize session: implement provision-on-first-sign-in (the RPC
is idempotent — call it cheap), or delete the promise from the comments and
gate `enable_confirmations` on the missing piece. Also close F2 (config.toml
password policy vs UI copy) and F3 (clean staging).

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

**E1 — CI does not enforce what the sessions prove. `OPEN`.** The suites are
hard-fail but human-invoked; `.github/workflows/supabase-checks.yml` doesn't
run the full s004–s022 sweep + concurrency smoke + `flutter analyze` +
`flutter test` on every push. On a shared, multi-session tree, that's the
missing regression net between sessions.
**Fix:** one Sonnet session: `supabase start` (service container) → apply all
migrations from scratch → run `run_all_tests.sh` → Flutter analyze+test.
Migrations-apply-clean-from-scratch is itself a forward-only invariant no
suite currently pins.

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
