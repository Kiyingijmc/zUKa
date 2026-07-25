---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S084"
date:          "2026-07-25"
slug:          "organiser-subaccount-split-fail-closed"
parent_session: "none"
status:        "PLANNED"            # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "payment_rails"
spec_state:    "draft"          # spec-gate: zuka approve <ID> flips to approved (ADR-031 amendment)
unblocks:      "lds-organiser-tranche-drafts-draft-lds"            # advisory cross-track dep (ADR-031)
touches_money: true                 # true → extra plan-gate required (corrected 2026-07-25: Flutterwave subaccount split routes buyer money — auto-drafter mis-stamped false; see orchestrator-gate-honor-money-identity-flags)
touches_trust_or_identity: false    # true → extra plan-gate required
drl_impact:    "none"               # none | DRL-1 | DRL-2 … (Bible Vol 05)
touches_dormant_capability: "none"  # none | <Appendix J capability name> — see ADR-027 §2
# needs:       ""                    # optional — advisory cross-track dep (slug|id) this
#                                    #   session waits on. ADVISORY only (ADR-031), never a
#                                    #   hard block. `zuka session new … --needs <slug>` fills it.
# unblocks:    ""                    # optional — what this session frees up (slug|id).
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S084 · 2026-07-25 · "organiser-subaccount-split-fail-closed"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **none**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map. Open
   the specific volume(s) this task touches; do not work from memory of them.
4. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — if the task is
   backend/infra, confirm the Supabase-native approach before writing anything.
5. `docs/flutter/README.md` + `docs/architecture/ADR-028.md` — if the task is
   Flutter/frontend, read these FIRST. The README's dormant/deferred register
   lists 22 Flutter/"ZMOS" ideas already ruled NOT-NEEDED or NOT-YET by a
   2026-07-05 audit — do not re-propose them from a fresh reading of any old
   compendium/analysis doc. ADR-028 has already decided state management,
   navigation, and project structure; `ZUKA_FLUTTER_DESIGN_TOKENS.md` and
   `ZUKA_FLUTTER_RPC_CONTRACT.md` have ready-to-paste Dart, not just prose.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words, so we both know context is live. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run these checks and **report a pass/fail table**. If ANY check fails, STOP,
show the exact fix command, and wait. Do not begin the task on a failed preflight.

### 1a · Location is correct
```bash
pwd                                   # must be the ZUKA project root
git rev-parse --show-toplevel 2>/dev/null   # must equal pwd (we're at repo root)
git remote -v 2>/dev/null             # must NOT be the migmatNails/zukabible repo
ls SOUL.md CLAUDE.md docs/ .claude/agents/ >/dev/null 2>&1 && echo "structure OK"
```
- ✅ requires: cwd is the real project repo, at its root, and it is **not** the
  `zukabible` planning repo (that one is reference-only, never the code repo).
- If `git rev-parse` fails (no repo yet) that is acceptable ONLY if this task's
  explicit job is to initialise the project repo. Otherwise flag it.
- **WORKTREE ISOLATION IS MANDATORY when any other session is live
  (ratified 2026-07-10 — fable-bible 02 §A3, escalated after five shared-index
  collisions in one night: content swept both directions across three
  sessions' commits, a displaced ledger row, and a duplicated row).** Check for
  siblings: uncommitted files you don't recognise, `.git/index.lock`
  appearing, or the founder saying another track is running. If ANY sign →
  create/enter a worktree before touching a file:
  ```bash
  git worktree add .claude/worktrees/S084 -b session/S084
  cd .claude/worktrees/S084
  ```
  Merge back fast-forward at the conclusion gate (`git merge --ff-only` from
  the root, or rebase the branch first — never a merge commit on main).
  Solo-session runs at the root remain fine. A session that finds itself
  mid-collision anyway: stop, record, repair forward — never rewrite a
  sibling's landed commit.

### 1b · Arsenal is installed GLOBALLY (user scope, not just this project)
Claude Code plugins install at **user scope** by default — verify that's true,
not merely that a name appears. Run:
```bash
claude plugin list                    # inspect: are these USER-scoped (global)?
claude plugin marketplace list        # marketplaces must be present
```
Confirm each expected item is present **and global**. Expected arsenal:

| Type | Item | Source |
|---|---|---|
| marketplace | knowledge-work-plugins | anthropics |
| marketplace | financial-services-plugins | anthropics |
| marketplace | Claude-Code-Plugins | danielrosehill |
| plugin | finance | knowledge-work-plugins |
| plugin | marketing | knowledge-work-plugins |
| plugin | product-management | knowledge-work-plugins |
| plugin | legal | knowledge-work-plugins |
| plugin | claude-for-legal | anthropics |
| plugin | legal-investigative | danielrosehill |
| plugin | security-checkup | danielrosehill |
| skill | frontend-design | built-in |
| skill (npx) | marketingskills (pricing, monetization, referral, revenue-operations) | coreyhaines31 |

For anything **missing or project-scoped instead of global**, print the precise
fix and STOP:
```bash
# global plugin install (user scope is default; confirm no --project flag was used)
claude plugin install <name>@<marketplace>
# skills via npx
npx skills add coreyhaines31/marketingskills --skill pricing monetization referral revenue-operations
```
If `claude plugin list` shows an item as project-local, reinstall it globally and
note it. Do not proceed with a partial arsenal unless I explicitly say "skip — not
needed for this task."

### 1c · Subagents present
Subagents are **project-scoped** (they live in this repo's `.claude/agents/`),
unlike the plugins above which are global. Confirm all nine are present:
```bash
ls .claude/agents/
```
| Agent | Role |
|---|---|
| zuka-reality-checker | scope gate — should we build this? (read-only) |
| zuka-researcher | sourced research / bible expansion |
| zuka-backend | Supabase-first backend build (schema, RLS, migrations, functions) |
| zuka-designer | UX/UI specs → the living design doc |
| zuka-tester | verification — pgTAP/Deno, proves the invariants (read-write tests) |
| zuka-security | security audit — Crown Jewels, ranked (read-only) |
| zuka-reviewer | architecture audit against ADRs (read-only) |
| zuka-legal | Uganda/DPPA compliance flags |
| zuka-growth | Kampala go-to-market + on-brand copy |

If any are missing, they're in the project bundle under
`4_Claude_Code_Tooling/` (or were generated separately) — copy them into
`.claude/agents/` before proceeding. Don't run a task that needs an absent agent.
Note: you rarely need more than 2–3 agents for one task; this is a toolbox, not
a checklist.

### 1d · Session directory exists
```bash
ls docs/sessions/ >/dev/null 2>&1 || mkdir -p docs/sessions/archive
ls docs/sessions/_INDEX.md >/dev/null 2>&1 && echo "index OK" || echo "index MISSING — will create"
```

### 1e · Database reachable (ONLY if this task runs SQL / touches the DB)
A task that runs a suite or applies a migration must first prove the local
Postgres is **up and reachable** — otherwise a connection failure looks identical
to a suite/migration failure and you can waste a cycle "fixing" green code. Probe
first, and gate every psql run on it (R017-F2):
```bash
# WSL2: use psql directly (the supabase CLI shim may be broken on this machine).
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c 'SELECT 1' \
  >/dev/null 2>&1 && echo "DB reachable" \
  || { echo "DB DOWN/unreachable — start local PG before any suite/migration; a non-zero exit below is the DB, NOT your code"; exit 1; }
```
- A **non-zero exit from a suite/migration on an unreachable DB is a DB problem,
  not a test/code regression** — never diagnose it as the latter. Skip this
  subsection only for tasks that touch no SQL at all (e.g. pure docs/repo-init).

Report the preflight table. Only on all-pass (or my explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** ADR-026 Alt-A organiser subaccount split + fail-closed guard (settlement layer)

**Why it matters / what it unblocks:** Closes ZUKA's live aggregator-posture gap (SOUL §4 / ADR-026 §1): `gathering_tier` already accepts a trusted nonzero `p_price_ugx` today, and `initiate-flutterwave-payment` sends no `subaccounts` split — so any paid tier created right now would route buyer money into ZUKA's own Flutterwave account. This is one of the two hard flag-ON gates for paid ticketing (with counsel sign-off), named explicitly in `2026-07-21-paid-ticket-purchase-client-design.md` §6 and blocking `lds-organiser-tranche-drafts-draft-lds`.

**Exact scope (what "doing this task" means):**
- Migration: new organiser-subaccount table (e.g. `organiser_subaccount`), FK to `person` (matching `gathering.organiser_id`), storing the Flutterwave `subaccount_id` reference + status (`pending`/`verified`) + timestamps. Forward-only; explicit `REVOKE ALL … FROM PUBLIC` + narrow role grants (no client-role default SELECT), per the repo's [[project_supabase_auto_grant]] convention.
- Onboarding path: a SECURITY DEFINER RPC (settlement details in) paired with a new Edge Function (Flutterwave subaccount-creation POST out — RPC cannot make outbound HTTPS, mirrors why `initiate-flutterwave-payment` is a separate function). Verify Flutterwave's actual subaccount-creation request/response shape against their docs before coding — do not assume it.
- Modify `supabase/functions/initiate-flutterwave-payment/index.ts`: for `ticket_type != 'vendor'` AND `price_ugx > 0`, look up the gathering's organiser subaccount and add the `subaccounts` split to the `/v3/payments` POST body (exact field shape verified against Flutterwave docs, not asserted).
- Fail-closed guard: if the organiser has no `verified` subaccount, refuse to call Flutterwave at all (structured error, e.g. `organiser_not_onboarded`) — no money-moving request is ever sent.
- Preserve the ADR-026 §5 collection-side companion (`ADR-026-COLLECTION-ADDENDUM-S065.md` §C/§D): `ticket_type='vendor'` charges MUST keep POSTing with **no** `subaccounts` key regardless of organiser subaccount state — extend `vendor_exclusion.test.ts` to prove it under the new split code path, not just the old no-split path.
- Free/RSVP (`price_ugx=0`) path stays byte-for-byte unaffected — regression test.
- zuka-security review (money surface: secrets, JWT/ownership, PII) and zuka-legal review (DPPA 2019 posture on captured settlement details; ADR-026 compliance-check items referenced as still-open, not asserted-clear) before merge.

**Explicitly OUT of scope (do NOT touch this session):**
- Flipping any paid-ticketing feature flag ON, or building that flag itself (P0, F-track, unbuilt on main) — flag-ON needs counsel sign-off (founder/counsel action), separate from this session.
- Counsel's NPS Act 2020 sign-off / any ADR-026 Compliance-check box — legal disposition, not build work.
- `TicketRevenueSettled` domain event + Vol 14 Ch 15 event-registry entry (named in ADR-026 Consequences but not in this backlog row) — file as a separate follow-up, do not silently fold in or silently drop.
- ZUKA platform-fee model / split ratio design (owned by zuka-growth, revenue_model domain per ADR-026 Consequences) — use a documented placeholder/TBD constant for the fee leg, not a designed pricing model.
- Flutter client screens for organiser settlement-details entry or subaccount status (Vol 14 Ch 13 onboarding UI) — this session is backend/RPC/Edge-Function only.
- Flutterwave subaccount KYC document upload/verification workflow beyond the create-subaccount API call.
- Changes to `flutterwave-webhook` / `confirm_ticket_payment` unless strictly required to read the split result.
- The unmerged Vendor Settlement (VS-1/2/3/integ) track — separate, counsel-gated, do not touch or conflate.

**Relevant Bible volume(s) / ADRs:** ADR-026 (+ ADR-026-COLLECTION-ADDENDUM-S065) · Vol 14 Ch 13 (Organiser Payout/Settlement) · Vol 14 Ch 15 (event registry, referenced not built) · ADR-015 (append-only events) · CLAUDE.md §5 & §8 (aggregator posture, DPPA)

> Scope discipline: if you discover the task needs work you didn't expect,
> do NOT silently expand. Finish the defined scope, and record the discovered
> work as a candidate for a future session (it goes in the next-session prompt,
> §6). One session, one task.

**Premise check (blocking — do this BEFORE any edit).** This task asserts a gap or
defect ("X is missing", "Y is unregistered", "Z has no guard"). Backlog items and
carries go **stale** — a later session may already have closed it. Before you change
anything, **read the LIVE file(s) the task points at and confirm the gap still exists**,
citing `file:line`. Then:
- **Gap confirmed present** → proceed with the task as scoped.
- **Gap already closed / premise false** → **STOP. Do NOT build, and above all do NOT
  invert the task** — never delete or alter the thing that is correctly already there to
  "make the diff match the prompt". Mark the session `BLOCKED` (or `DONE — no-op`) with the
  `file:line` proving the premise is stale, and report it at the §5 gate. A stale item is a
  normal, honest outcome — retiring it is the win, not forcing an edit.

> Same "evidence or it didn't happen" discipline §4a already requires of **outgoing**
> carries (RS032-F5), applied to the **incoming** premise. Ratified 2026-07-14 after a
> headless build on the "register the two missing vendor events" item produced a **harmful
> registry edit — it removed vendor events instead of adding the missing ones** — because it
> never checked the registry's actual state first; the independent review caught it as
> CRITICAL. Verify the gap against the live tree before editing; never trust the prompt's
> claim alone, and never invert an edit to force the diff to match the prompt.

### 2a · Before proposing any new architecture/engine/abstraction (ADR-027)

If this task's scope tempts you to introduce a new subsystem, "engine,"
generic layer, or dormant-capability-adjacent table/RPC, run this checklist
first — it replaces re-litigating the question from scratch every time:

```
1. DRL/CRL floor — does manifestation_depth ≤ min(DRL_permits, CRL_earned)
   already hold for this capability (check Appendix J)? No → stop; it is
   dormant, not a candidate, regardless of engineering merit.
2. Rule-of-Three + zero-cost seam — do 3 concrete real instances of the need
   already exist in this codebase? No → reserve a zero-cost seam only (a
   column, an enum value, a naming convention) and stop there. Yes →
   build-eligible.
3. Opportunity-cost — is this a better use of THIS session than the current
   critical path? No → log it as a candidate for a future session (§6). Yes →
   proceed, but say so explicitly in your plan.
```

If step 1 or 2 stops you, and the capability's name matches an Appendix J
entry, `touches_dormant_capability` (front-matter) must be non-`none` and
`zuka-reality-checker` is a mandatory gate for this session.

---

### 2b · PLAN-GATE — security requirements + counsel gates (pre-read 2026-07-25, INHERIT into build + RS084)

> Produced by `zuka-security` + `zuka-legal` pre-reads of THIS spec before approval
> (money plan-gate, CLAUDE.md §5/§6). These are BINDING build requirements, not
> suggestions. The independent RS084 review must verify each. Nothing here clears
> the paid flag — that stays counsel-gated (X1–X8 below).

**Structural fact:** `initiate-flutterwave-payment/index.ts` today selects only
`id,status,price_ugx,owner_id,attributes` — it reads NEITHER `ticket_type` NOR
`gathering_id`. The split adds a whole new trust chain (ticket→gathering→organiser→
verified subaccount); every link is a new surface. The build must add `ticket_type`
+ `gathering_id` to that select.

**CRITICAL — money-routing integrity (get exactly right or buyer money reaches the wrong party):**
- **C1 — split destination 100% server-resolved.** Accept ONLY `ticket_id` from the
  client. Derive the subaccount solely via `ticket.gathering_id → gathering.organiser_id
  → organiser_subaccount WHERE status='verified'`. Never read organiser_id / subaccount_id
  / split-ratio from the request body. Keep the existing owner re-check.
- **C2 — onboarding binds to caller identity; `verified` is server-set only.** RPC resolves
  `auth.uid()→person` (never `current_user`) and registers only for that person. The stored
  `subaccount_id` must be the one the paired Edge Function CREATED from submitted settlement
  details — never a client-supplied subaccount string. `verified` flips only from the trusted
  Flutterwave create/verify response. (A client-settable subaccount ref = revenue-redirect
  primitive — the VS "never promote a client-supplied number" CRITICAL, re-applied.)
- **C3 — fail-closed on EVERY non-vendor paid path, including error paths.** paid + non-vendor
  ⇒ a `verified` subaccount is REQUIRED. Close ALL: missing row · `pending` row · lookup
  error/null · null `gathering_id`/organiser-resolve fail · onboarding↔purchase race. Each =
  structured error (`organiser_not_onboarded`), ZERO Flutterwave POST. The no-split POST is
  reachable ONLY for `price_ugx=0` and `ticket_type='vendor'` — never as an error fallback
  (fall-through-to-no-split IS the aggregator posture).
- **C4 — vendor charges keep NO `subaccounts` key AND must not be caught by the fail-closed
  guard.** Check `ticket_type==='vendor'` FIRST → no split, proceed to POST (correct per
  ADR-026 §5 / S065 addendum §B; NOT a gap). A vendor charge must not be blocked by
  `organiser_not_onboarded`. `vendor_exclusion.test.ts` is a static text scanner wired to no
  runner — add a RUNTIME payload test (build the vendor payload, assert no `subaccounts` key)
  AND run the Deno guard by hand (`~/.deno/bin/deno`; CI runs no Deno — `ci-runs-no-deno-tests-github`).
  Exclusion lands in the SAME changeset as the split (addendum §D), never after.

**HIGH:**
- **H1 — new-table auto-grant trap.** `organiser_subaccount` with no grant still gives
  `authenticated` SELECT. `REVOKE ALL … FROM PUBLIC, anon, authenticated` (+ service_role for
  convention), RLS enable+force default-deny, committed pgTAP proving no client role can
  SELECT/INSERT/UPDATE. Onboarding RPC: `REVOKE EXECUTE … FROM PUBLIC` + anon-denied test (ADR-027).
- **H2 — store only the reference.** Persist `subaccount_id` + status + timestamps ONLY. Raw
  bank/MoMo settlement details may transit RPC→Edge Fn→Flutterwave but are never persisted to
  the table, logs, or `domain_events.payload` (append-only can't honour DPPA erasure).
- **H3 — Edge Function hygiene.** `FLW_SECRET_KEY` env-only, never returned/echoed/logged;
  sanitise settlement fields before the outbound POST; idempotent creation (retry mints no
  duplicate); an existing `verified` row must NOT be silently overwritten with a new
  subaccount_id without an explicit audited re-verification path (or forbid re-onboarding).

**MED:**
- **M1 — fee leg** = documented server-side TBD constant, bounds-checked, never client-supplied
  (real fee model out of scope, zuka-growth/revenue_model).
- **M2 — keep `amount = ticket.price_ugx`.** The split divides the SAME charged amount at
  settlement; do NOT reduce the posted `amount` or the `flutterwave-webhook` amount-match
  invariant breaks and every paid ticket lands in MISMATCH hold. Confirm vs Flutterwave docs
  that split ratios/fee are separate fields, not a reduction of `amount`.
- **M3 — DPPA:** add an `organiser_subaccount` row to `DPPA_RETENTION_REGISTER.md` (basis =
  contract, not consent; retention TBD-with-counsel; erasure = reference orphaning) at build time.

**COUNSEL GATES — X1–X8, must be confirmed before the paid flag flips ON (NOT build work; track as OPEN, never assume clear):**
X1 arranging/injecting the split (not just avoiding custody) keeps ZUKA outside NPS-Act 2020
   PSP/PSO/aggregator definitions · X2 ZUKA valid as Flutterwave platform/sub-merchant under
   its Ugandan licence · X3 the fee leg isn't a payment-transmission service · X4 no ZUKA
   AML/CFT/STR obligation from onboarding · X5 DPPA lawful basis + retention + Flutterwave
   cross-border DPA + erasure defined before capture · X6 refund/cancellation lawful & workable
   when ZUKA never holds funds (consumer-protection + chargeback) · X7 EFRIS/VAT allocation
   (organiser = ticket merchant; ZUKA fee = its own supply) · X8 ADR-026 Compliance-check §1–§5
   dispositioned + Bible escrow language amended to Alt-A.

**Two scope-shapers flagged for founder decision before the SQL is written (carried to backlog):**
1. Bible Vol 14 Ch 13 + Vol 23 Ch 9 #7 still describe escrow/48–72h payout/"held in Zuka balance
   until claimed" — the Alt-B aggregator posture ADR-026 REJECTS. Words assert an aggregator
   posture even if code splits direct → amend to Alt-A before any organiser-facing copy.
   → carry `bible-escrow-language-amend-alt-a`.
2. Refund/cancellation with no ZUKA-held funds: ZUKA can't refund from funds it never holds, yet
   consumer-protection + Flutterwave chargeback may still attach to ZUKA. Structurally unresolved.
   → carry `refund-no-custody-mechanics-adr026`.


---

## 3 · EXECUTION RULES (how to do the work)

- **Research before building.** Don't invent an API surface — check Supabase
  docs, the relevant Bible volume, or the Infrastructure Guide first. Use the
  `zuka-researcher` agent for sourced questions.
- **Plan before building if this task `touches_money` or
  `touches_trust_or_identity`** (see front-matter). State the plan, the affected
  volumes/ADRs, and DRL/CRL implications, and wait for my go-ahead before code.
- **Honour the locked stack** (Supabase-first; no Node/MySQL/Mongo; the eight
  scale technologies are migration-only). Any new dependency needs an ADR —
  propose, don't add.
- **Honour the constitutional rules:** readiness inequality, append-only events
  (ADR-015), human-only revocation (ADR-014), forward-only migrations,
  trust-state-never-numeric (RLS invariant), the three MVP proofs, Africa-first
  (2GB Android / 3G / offline / SMS fallback).
- **Small, reviewable steps.** Show your reasoning and trade-offs. Use
  `zuka-reviewer` to audit risky changes; `zuka-designer` for any UI surface.
- **Tree discipline (mandatory, 2026-07-10):** parallel sessions run in
  isolated worktrees (§1a). Commits stage by **explicit path only**; before
  every commit, `git status --short` and NAME each foreign file you are NOT
  staging. A session that touched `main` may not end without finalizing or
  recording an UNFINALIZED row (R016-J1).
- **Own uncertainty.** If you're unsure or something's wrong, say so plainly.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

The task is done only when every box is genuinely checkable:

- [ ] Migration creates the organiser-subaccount table with explicit `REVOKE ALL … FROM PUBLIC` + narrow grants, FK-correct, forward-only (no rollback migration).
- [ ] Onboarding RPC + Edge Function register an organiser's real Flutterwave subaccount reference; only the returned `subaccount_id` persists long-term (ADR-026 Decision §4 by-reference posture) — raw bank/MoMo details not retained beyond the one create-call unless a documented reason requires it.
- [ ] `initiate-flutterwave-payment` includes a verified `subaccounts` split for non-vendor paid tickets, sourced from the new table.
- [ ] Fails closed (documented error code, no Flutterwave POST sent) when the gathering's organiser has no `verified` subaccount, for any `price_ugx > 0`, `ticket_type != 'vendor'` ticket.
- [ ] `ticket_type='vendor'` charges continue to POST with **no** `subaccounts` key in every case, proven by an extended Deno test.
- [ ] Free/RSVP (`price_ugx=0`) purchase path is unchanged — regression-proven.
- [ ] pgTAP suite (mirroring `s062_settlement_vendor_ticket_exclusion.sql`'s pattern) covers the new table's grants + the fail-closed guard.
- [ ] zuka-security review passes (0 Crit/0 High) before merge.
- [ ] zuka-legal review records which ADR-026 Compliance-check items remain open (expected: still open pending counsel) — does not claim clearance.
- [ ] Session record cites ADR-026 Decision §1/§2/§5 and `ADR-026-COLLECTION-ADDENDUM-S065.md` §C/§D by path.
- [ ] Build stays dark / inert in production: with the paid-ticketing flag still absent/OFF client-side, no live buyer flow is newly exposed by this change.
- [ ] Code/docs changed are committed with a clear message (forward-only).
- [ ] No out-of-scope files were modified.
- [ ] No locked-stack drift introduced; no secrets committed.
- [ ] Relevant Bible volume still accurate (or a discrepancy is logged).

### 4a · Standing DoD — the surface guards (check every line this task's domain triggers)

> Synthesised from the R001–R011 review chain (lens G). These are **conditional**:
> apply the ones the task actually touches — but if it touches one and the box is
> unchecked, the session is **not done**. A skipped guard here is exactly the class
> of gap those reviews kept finding.

- [ ] **Premise verified live (§2 premise check) — always applies.** The gap/defect this
      task asserts was confirmed to still exist in the LIVE code/docs (cite `file:line`)
      **before** any edit — or, if it proved stale, the session stopped and recorded that
      with evidence instead of forcing/inverting an edit (the S034 lesson: a headless build
      produced a harmful registry edit because it never verified the live state first).
- [ ] **Gates ran.** The `CLAUDE.md` routing-table gates for this task's domain
      actually ran — **name each agent + its verdict** — or I explicitly waived each
      by name. (No silent skip: an unreviewed money/trust session is the R009 failure.)
- [ ] **Tests enforce, not narrate.** Every verification claim is backed by a
      **committed, re-runnable test that hard-fails (`RAISE EXCEPTION`)** on a
      regression — never a one-time manual pass, never `RAISE NOTICE`. If I fixed a
      systemic test weakness, I **back-ported it** to the existing foundational tests
      or logged the back-port as explicit debt (don't leave the oldest tests behind).
      > Chain-sweep note (R017-F1): the committed suite **files** are `s004`–`s0NN`,
      > **one per feature session, not per S-number** — repair/hardening sessions
      > (e.g. S015–S017) modify existing suites and add **no new file**. So a
      > "full S004–S0NN non-regression sweep" means running those N suite files, not
      > hunting for one file per session id; state the file count, not the S-range.
- [ ] **Privileged functions are locked.** Every **new `SECURITY DEFINER` function
      `REVOKE EXECUTE … FROM PUBLIC`** (Postgres grants EXECUTE to PUBLIC by default),
      names `PUBLIC` in the REVOKE, binds identity to `auth.uid()` (not `current_user`),
      and ships a test proving `anon`/unauthorised callers are **denied**.
- [ ] **Anon surface is bounded & defended.** Any function or read reachable by `anon`
      states its threat model and ships an **abuse control** (rate-limit / lockout) or
      an explicit justified deferral **with a test exercising the abuse case**; every
      anon-reachable read **caps its result set** (row cap + section caps) — cap stated.
- [ ] **Bounded read → cap echoed to the client contract (RS029-F3).** If this session
      ships or changes a **read RPC the Flutter build consumes** and that read is bounded
      (a `LIMIT`, a top-N slice, a clamped/omitted field), **echo the ceiling into
      `docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md`** so the UI designs around it. A cap the
      backend knows but the client doesn't is a silent "why is my 9th tier missing" bug.
- [ ] **Shared-table read-surface sweep (PRE-build, if you add or gate a row class on a
      shared table).** BEFORE writing the migration, enumerate **every** reader of the
      table — RPCs, views, AND the table's own SELECT-RLS policies + direct client grants
      — and classify each **attendee / organiser / back-office**; state which need the new
      predicate and record the inventory in the archive. A leak on a surface you never
      inventoried is the failure mode: a new row class (e.g. a vendor tier) that a WHERE
      clause adds but no reader excludes silently surfaces on attendee paths
      (RS024-F1 / RS026-F4). The direct-table RLS read and pg_graphql are readers too —
      don't stop at the RPCs.
- [ ] **Money settles cleanly (if `touches_money`).** State **where the funds settle**
      and confirm it keeps ZUKA **out of NPS-Act aggregator status** (vendor money
      vendor-direct). For any **TTL/timeout on a payment**, state the TTL and justify it
      against the provider's real confirmation+retry window (MoMo is not instant).
- [ ] **Scheduled command actually resolves (if you add/rewrite a `cron.job`).**
      `cron.schedule` stores its command as an **unvalidated string** — a bad command
      schedules silently and fails every tick in production, invisibly. The suite must
      not only assert the command *string* (`SELECT … FROM cron.job`) but also **execute
      that exact command once (rolled back)** to prove it resolves to a callable target
      (RS029: `expire_pending_tickets(90)` was smoke-tested this way).
- [ ] **No raw PII in the immutable store.** No raw personal data written to
      `domain_events.payload/metadata` — the event store is append-only and cannot
      honour DPPA erasure by deletion; carry PII **by reference** (see
      `docs/concepts/CONCEPT_EventStore_PII_Erasure.md`).
- [ ] **Byte-preservation proves against the LIVE function (trap-9 corollary).**
      Any migration that replaces a function body must prove byte-preservation
      against **`pg_get_functiondef()` / `prosrc` of the LIVE function** at build
      time — **never** against a historical migration file, *including the one this
      session's spec cites as "the parent."* Derive the new body **from** the live
      body (edit it), don't retype it; then diff live-before vs live-after and show
      that the only hunks are the intended ones.
      > Ratified 2026-07-13 (RS030 lens G → S031 ruling ④). **S030 paid to learn
      > it:** its first cut rebuilt `confirm_ticket_payment` from the S007 file its
      > spec cited and silently dropped the S012 qr rotation — caught only by luck
      > (`s012[1]` in the sweep). **The rule applies to TEST HARNESSES too, not just
      > migrations:** S031 found `s018_12` restoring a stripped function from a
      > hard-coded S030 migration file, which silently **reverted the very migration
      > under test** from the live DB on every run — a green suite that destroyed
      > what it was proving. Snapshot the LIVE body, restore from the snapshot,
      > verify by **md5 equality** (a substring probe cannot see a reverted
      > migration).
- [ ] **Carries that name an unbuilt gap cite evidence (RS032-F5).** Any carry,
      `[NEXT candidate]`, or "next build" note that asserts a specific gap in the
      code — "`X` has no `Y` gate", "the `Z` side is unguarded" — **cites the
      `file:line` it inspected** to confirm the gap is real, or is tagged
      **`UNVERIFIED`**. A carry is a claim about the code like any other; "evidence
      or it didn't happen" applies to the ledger, not just the diff. A named-but-
      unverified gap directs the *next* session, so a false one costs a whole build.
      (RS032-F5: S032 carried "`initiate_ticket_purchase` has no `gathering.status`
      gate" — the live fn already gated at `20260709120000…:144-146`; the false carry
      would have mis-scoped S033 and slipped both diff gates, which review only
      *shipped code*, never the carry claims.)

Present this checklist filled in. **Do not claim done with unchecked boxes.**
If something is blocked, mark the session `BLOCKED` and explain precisely what's
needed — a blocked hand-off is honest and useful; a fake completion is not.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

After you believe the task is done:

0. **Finalize-or-it-didn't-happen (blocking — a session is not `DONE` until this is true).**
   "Work exists in the working tree" is **IN_PROGRESS**, never `DONE`. Before you may
   claim `DONE`, all three must hold, and you state the **commit sha** in the §7 hand-off:
   - **(a) committed** — the code/records are committed forward-only with a clear
     message (no AI trailer); the work is not left as uncommitted working-tree edits
     that a `git checkout`/`stash`/fresh-clone would silently destroy. **Record the
     FINAL `main` commit SHAs** in the archive body and the §7 hand-off — never the
     pre-merge worktree SHAs. A worktree rebased before its ff-merge (common when
     `main` advanced) gets **new** SHAs; the mid-flight ones die on the rebase.
     Verify every SHA you cite is reachable from main —
     `git merge-base --is-ancestor <sha> main` — before claiming `DONE`, and check
     the archive's prose describes what those SHAs actually shipped. (RS032-F1: S032's
     archive §3 cited dead pre-rebase SHAs *and* described the superseded body-only
     drift guard, pointing a future reader at work that never reached main.)
   - **(b) recorded** — this file's front-matter is `status: DONE` **and** the filled
     §4/§4a checklist + §7 hand-off are appended into it (an empty-checklist archive is
     un-auditable — R001-F2).
   - **(c) indexed** — a build-session row exists in `docs/sessions/_INDEX.md`.
   - **(d) (a)–(c) apply to THIS session, not only its target.** A followup/"B"
     session (F003B/F004B class) that finalizes ANOTHER session must also archive
     its **own** prompt (a prompt living in `NEXT.md`/`FLUTTER_NEXT.md` moves to
     `archive/<ID>-<date>-<slug>.md`, frontmatter `DONE`) and add its **own**
     `_INDEX` build row. The review-debt gate greps `_INDEX` for DONE rows — an
     unfinalized B-session is invisible to it, so its owed review silently drops
     out of the queue (RF004B-F1: "RF004B owed" survived only as prose).
   > This gate exists because **S013 and S016 both stalled at `PLANNED`/uncommitted
   > with the work done** (R013-F, R016-F1) — a real loss window and an inconsistent
   > audit chain. Do not repeat it. A `DONE` frontmatter with no commit and no `_INDEX`
   > row is a lie the next review will catch.

1. Show the completed Definition-of-Done checklist.
2. Give a 4–6 line summary: what changed, where, and any caveat.
3. **Ask me to confirm conclusion explicitly.** Wait for my "confirmed" (or
   "blocked" / "more work"). Do **not** write the next-session prompt until I
   confirm. This gate is what keeps the self-replicating chain disciplined.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

Once I confirm conclusion, do all of the following:

1. **Finalise this session's record.** Update this file's front-matter
   `status:` to `DONE` (or `BLOCKED`), **append the filled-in §4 Definition-of-Done
   checklist (including §4a) and the §7 hand-off block into this file**, and
   move/save it to:
   ```
   docs/sessions/archive/S084-2026-07-25-organiser-subaccount-split-fail-closed.md
   ```
   The **archive file** — not this chat — is the durable record a future review
   reads; an empty-checklist archive is an un-auditable one (R001-F2).

2. **Append to the audit index** `docs/sessions/_INDEX.md` — one row:
   ```
   | S084 | 2026-07-25 | organiser-subaccount-split-fail-closed | {{status}} | {{task_domain}} | {{one-line outcome}} | parent: none |
   ```

3. **Write the next-session prompt** by copying `docs/sessions/_TEMPLATE.md` and
   filling it for the NEXT task. Choose the next task from: (a) discovered work
   from this session, (b) the obvious next dependency, or (c) ask me which
   priority if it's genuinely ambiguous. Set:
   - `session_id` = this id + 1 (zero-padded)
   - `parent_session` = this session's id
   - `date` = today
   - a tight, single-task scope with explicit OUT-of-scope and a testable
     Definition of Done
   Save it as:
   ```
   docs/sessions/archive/{{next_id}}-2026-07-25-{{next_slug}}.md
   ```

4. **Refresh the pointer** so tomorrow you open one file:
   ```bash
   cp docs/sessions/archive/{{next_id}}-2026-07-25-{{next_slug}}.md docs/sessions/NEXT.md
   ```

5. **Commit** the session records and next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

End the session with:
```
SESSION S084 — {{status}}
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION {{next_id}} — "{{next_slug}}"  → open the track pointer
            (NEXT.md for S · FLUTTER_NEXT.md for F · NEXT_DIRECTED.md for NDS)
Audit:      docs/sessions/_INDEX.md updated · review owed: RS084
            (RS/RF/RNDS by track — e.g. S023→RS023, F003→RF003, NDS001→RNDS001)
Watch-outs: <anything the next session must know>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
