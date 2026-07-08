---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R002"
date:           "2026-07-03"
slug:           "review-of-S002"
parent_session: "S002"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  false
touches_trust_or_identity: false
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S002"
requested_target: "S002"      # debt-queue head after R001 closed S001
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R002** · target **S002**
### supabase-extensions-eventstore · build session · reviewed 2026-07-03

---

## Executive verdict

**PASS** · Constitutional conformance: **PASS** · Verdict confidence: **CONFIRMED**.

S002 is high-quality infra work. It enabled the five core extensions via one
idempotent forward-only migration (correct schema placement — `extensions` for
postgis/pg_trgm, `pg_catalog` for pg_cron, self-schema for pgmq/pg_graphql) and
stood up the append-only `domain_events` Event Store exactly to spec. The
append-only enforcement is **exemplary**: three triggers block UPDATE, DELETE,
**and** TRUNCATE — the statement-level TRUNCATE trigger is a class of coverage the
prompt did not even ask for (row triggers do not fire on TRUNCATE), and the
residual (owner/superuser can disable triggers) is documented honestly rather than
hidden. Scope discipline was clean: no entity tables, RLS correctly deferred to
S003+ with a placeholder, no rollback. Verified against commit `2462c44` and the
two migration files; triggers still live on HEAD (forward-only intact).

Two things keep this from being a spotless pass — neither is a correctness bug in
what shipped:
1. **F1 — the ADR-015 invariant has no committed regression test.** It was
   *live-verified once* (commit message attests it), but nothing re-runnable
   guards ZUKA's single most important structural red line.
2. **F2 — append-only immutability vs DPPA right-to-erasure is unreconciled** for
   PII that will land in `payload`/`metadata`. No live breach yet; must be resolved
   before Person data first enters an event. A concept doc was authored.

**The one thing to do next:** commit `supabase/tests/s002_event_store_append_only.sql`
that asserts UPDATE + DELETE + TRUNCATE each raise (hard-fail on unexpected
success), so the constitution's append-only guarantee is guarded, not merely
observed.

---

## Findings register (most-severe first)

### F1 · MEDIUM · lens F · CONFIRMED — ADR-015 append-only invariant has no committed test
- **Evidence:** DoD item 5 (`archive/S002-…md:165`) required `zuka-tester` to
  confirm an UPDATE/DELETE raises. Commit `2462c44`'s message attests a **manual
  live check** ("Append-only invariant live-verified: all three mutation paths
  raise… test row intact"). But no test file was committed: `supabase/tests/`
  begins at `s004_go_live_slice_verify.sql` — there is **no** `s002`/`s003` test
  (`git ls-tree -r HEAD -- supabase/tests/`).
- **Failure scenario:** a later forward migration disables/replaces a trigger
  (`ALTER TABLE … DISABLE TRIGGER`, or a `CREATE OR REPLACE` of the function), and
  nothing in the suite re-asserts immutability → the append-only guarantee erodes
  silently. This is SOUL red line 3; it deserves a standing guard, not a one-time
  eyeball.
- **Fix:** add `supabase/tests/s002_event_store_append_only.sql`: insert a row,
  attempt UPDATE, DELETE, TRUNCATE inside sub-transactions, and `RAISE EXCEPTION`
  if any *succeeds* (hard-fail, never NOTICE-only — cf. the weakness S010 later
  fixed). Wire it into the reset/verify flow so every future session re-runs it.
- **needs-ADR?** No.

### F2 · MEDIUM · lens A (legal/forward) · CONFIRMED — append-only ⋂ DPPA erasure unreconciled for PII payloads
- **Evidence:** `domain_events.payload` and `.metadata` are `JSONB NOT NULL`
  (`…_event_store.sql`); the three triggers forbid deletion; Bible
  `bible-v4/23_Legal_Compliance_Monetization.md:14` states "DATA IS SACRED… no
  deletion"; CLAUDE.md §8 — DPPA 2019 applies **from the first user**. No document
  prescribes a *mechanism* to erase a data subject's PII once it is inside an
  immutable event (grep across `docs/` finds the principle, never the technique).
- **Failure scenario:** the first DPPA erasure request after Person events begin
  flowing (S003–S005) cannot be honoured by deletion without breaking ADR-015, nor
  refused without breaking DPPA. Today: **no live breach** (no PII flows at S002).
- **Fix:** adopt the "no raw PII in event payloads" default (PII-by-reference) as
  a write-time invariant before Person data enters events; crypto-shred/pseudonym
  only if a payload must embed PII. Authored: `docs/concepts/CONCEPT_EventStore_PII_Erasure.md`.
- **needs-ADR?** Yes eventually — candidate **ADR-025** "PII handling in the
  append-only Event Store" (route via `zuka-reality-checker`).

### F3 · LOW/ADVISORY · lens E/process · CONFIRMED — CLAUDE.md edited inside the S002 feat commit
- **Evidence:** `2462c44` bundles a `CLAUDE.md` +7-line edit (the WSL2
  `--ignore-health-check` watch-out) into a `feat(infra/S002)` commit alongside the
  migrations, a `.gitignore` change, and the S003 prompt.
- **Note:** the content is benign and founder-authored (an operational watch-out,
  not a rule change), so this is an **observation, not a breach**. But CLAUDE.md is
  authority-chain #2, and CLAUDE.md §3 itself demands ADRs for governance changes.
  Operational watch-outs ideally land in their own `chore(docs)` commit; any
  standing *rule* change goes via ADR. Also minor commit-hygiene: one commit doing
  four unrelated things weakens the "small, reviewable changes" rule (CLAUDE.md §6).
- **needs-ADR?** No (for this note); yes if it were a rule.

### F4 · LOW/ADVISORY · CONFIRMED — frontmatter date smear
- **Evidence:** S002 frontmatter `date: 2026-06-25`, but commit `2462c44` is
  2026-06-30 and both migrations are timestamped `20260630120000/…001`. The date
  is stale (inherited from when S001 authored the prompt).
- **Impact:** cosmetic provenance only; migration ordering is correct/consistent.
- **Fix:** the §6 close-step should refresh `date:` to the actual completion date.
- **needs-ADR?** No.

### F5 · ADVISORY · RECURRING (see R001-F2) — archive retains no filled checklist/hand-off
- The S002 archive file ends at the template footer with only `status: DONE`; no
  filled §4 checklist or §7 hand-off persisted. **Systemic** across the chain;
  root fix already logged in R001-F2 (amend `_TEMPLATE.md` §6). Not re-litigated.

### F6 · ADVISORY · RECURRING (see R001-F4) — AI `Co-Authored-By` trailer on `2462c44`
- Same trailer, same era, same temporal caveat. Cited, not re-litigated;
  forward-only history, do not rewrite.

---

## What S002 did notably well (record it — build on strengths too)

- **TRUNCATE coverage** via a statement-level trigger — beyond the prompt's ask,
  and exactly the ZUKA known-trap the review checklist warns about.
- **Honest residual disclosure** (owner/superuser can disable triggers) instead of
  overclaiming immutability.
- **Correct, non-obvious extension schema placement** (pg_cron→`pg_catalog` avoids
  cron ACL issues; postgis/pg_trgm→`extensions` keeps `public` clean), all
  idempotent (`IF NOT EXISTS`), all `\dx`-verified per the commit message.
- **Clean scope**: RLS deferred with an explicit placeholder comment — and that
  deferral was correctly picked up later (S004 added `domain_events` RLS + REVOKE).

---

## Prompt-hardening (lens G)

The S002 prompt was **strong** — exact column spec, explicit trigger requirement,
`db reset`/`db diff` acceptance tests, a clear out-of-scope list, and correctly
named `zuka-reviewer` + `zuka-tester` gates. One tightening: DoD item 5 said
"`zuka-tester` confirms an UPDATE/DELETE raises" but did not require the check to
be a **committed, re-runnable test** — which is why F1 slipped through as a manual
verification. Precise fix:
```diff
-- [ ] Append-only invariant verified: `zuka-tester` confirms an attempted UPDATE
-      or DELETE on `domain_events` raises an exception.
+- [ ] Append-only invariant guarded by a COMMITTED test
+      (`supabase/tests/s002_event_store_append_only.sql`) that attempts UPDATE,
+      DELETE and TRUNCATE and hard-fails (RAISE EXCEPTION) if any SUCCEEDS.
+      A one-time manual check does not satisfy this box.
```
Also add a DoD line: "no raw PII may be written to `domain_events.payload` — this
table is append-only and cannot honour DPPA erasure by deletion" (seeds F2's
default before Person data lands in S003+).

---

## Tooling / agent / skill / framework optimization (lens H)

- **Gate availability:** unlike S001, `zuka-tester` **did** exist by S002 (added in
  `2c22cee`, before `2462c44`). The prompt named both `zuka-reviewer` and
  `zuka-tester` — correct routing (`schema_change → reviewer`; invariant check →
  tester). But the tester gate produced **no durable artifact** (F1/F5): a manual
  check, not a committed test. **Adoptable rule:** an invariant-verifying gate must
  leave a committed test, never a chat-only "verified."
- **Framework fit:** a schema/infra task maps to **SOLVE** per the routing table;
  the prompt used no explicit framework. Minor — the spec was precise enough.
- **Ranked improvements:** (1) gates that assert invariants must commit a test;
  (2) persist the filled checklist (R001-F2); (3) a payload-PII denylist check in
  the test suite once F2's default is adopted.

---

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now (no DRL gate):**
- F1 — commit the append-only regression test (guards a SOUL red line; ~30 lines).
- F2 default — write the "no raw PII in event payloads" convention down *now*, code
  to it from S003.

**Harden-before-PII (S003–S005, before Person data flows):**
- F2 mechanism — PII-by-reference default; `PersonDataErased` compensating event +
  erasure runbook. See `CONCEPT_EventStore_PII_Erasure.md`. → candidate ADR-025.

**Innovate-when-ready (post-MVP):**
- Event **schema/version registry** — `event_version` exists on the row but there
  is no registry of event types → payload schemas. Useful once event types
  proliferate; not needed at MVP. DRL-agnostic (tooling/governance).

---

## Durable docs authored

- **`docs/concepts/CONCEPT_EventStore_PII_Erasure.md`** (Status: Proposed) — new,
  reconciled against the Bible (Vol 23 states the principle but no mechanism);
  registered in `docs/concepts/README.md` under "Infrastructure & compliance
  concepts". References existing entities (`domain_events`, ADR-015, DPPA posture)
  without redefining them. Flagged for `zuka-reality-checker` + ADR-025.

## ADRs this implies

- **ADR-025 (candidate)** — "PII handling in the append-only Event Store" (from F2).
- (Carried from R001) **ADR-024** — governed dev-tooling adoption.

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **PASS** — ADR-015 enforced structurally (exemplary); forward-only; Supabase-first; no premature scale infra. Forward legal gap → F2. |
| B · Correctness & logic | **PASS** — table matches spec; triggers correct (row for U/D, statement for TRUNCATE); idempotent; indexes as specified. |
| C · Security & data-trust | **PASS** — no secrets; RLS correctly deferred + placeholder; trigger fn always-raises so the anon/authenticated auto-EXECUTE grant is benign. |
| D · Architecture & stack fit | **PASS** — correct extension schema placement; only the 5 sanctioned extensions; no rollback. |
| E · Scope & readiness | **PASS w/ note** — zero schema/entity leak; F3 (CLAUDE.md edit bundled into the feat commit) is the only scope-adjacent blemish. |
| F · Testing & verification | **CONCERNS** — F1 (no committed invariant test), F5 (no persisted checklist). |
| G · Prompt quality | **PASS w/ fix** — strong prompt; DoD item 5 tightened to require a committed test. |
| H · Tooling/agent/framework | **MINOR** — tester gate ran but left no durable artifact; rule proposed. |
| I · Reality & Africa-first | **N/A** — no runtime/UI surface, no MVP-proof path touched. |
| J · Innovation & forward advice | **DONE** — register above; concept doc authored. |

## Review-debt reconciliation

- S002 **was** the head of the debt queue after R001 closed S001. No waiver used.
- **Remaining debt, oldest-first:** S003, S004, S005, S006, S007, S008, S009,
  S010, S011 — then S012 once it reaches DONE.

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F6) with severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening (precise diff for DoD item 5 + new PII DoD line).
- [x] Tooling optimization report (lens H) with ranked improvements.
- [x] Innovation register (harden-now / harden-before-PII / innovate-when-ready), DRL-tagged.
- [x] Durable docs authored — `CONCEPT_EventStore_PII_Erasure.md` + README registration.
- [x] ADRs implied — ADR-025 candidate (+ carried ADR-024).
- [x] Coverage statement (A–J).
- [x] Review-debt reconciliation.
- [x] RESUME STATE — n/a (completed in one sitting).

---

*R002 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Evidence over vibes: every finding anchors to a sha or `file:line`.*
