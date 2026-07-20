---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S071"
date:          "2026-07-20"
slug:          "sms-templates-at-wiring"
parent_session: "none"
status:        "DONE"
task_domain:   "payment_rails"
spec_state:    "approved"
touches_money: false                # true → extra plan-gate required
touches_trust_or_identity: true     # S1 sends the holder's ADMISSION CREDENTIAL over SMS (§12.3 boundary law)
drl_impact:    "none"               # none | DRL-1 | DRL-2 … (Bible Vol 05)
touches_dormant_capability: "none"  # none | <Appendix J capability name> — see ADR-027 §2
# needs:       ""                    # optional — advisory cross-track dep (slug|id) this
#                                    #   session waits on. ADVISORY only (ADR-031), never a
#                                    #   hard block. `zuka session new … --needs <slug>` fills it.
# unblocks:    ""                    # optional — what this session frees up (slug|id).
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S071 · 2026-07-20 · "sms-templates-at-wiring"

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
  git worktree add .claude/worktrees/S071 -b session/S071
  cd .claude/worktrees/S071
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

**Task title:** Wire A-15 SMS templates **S1 (ticket-confirm-with-code)** and
**S2 (expired-mid-payment)** through the existing `send-sms` pipeline.

**Why it matters / what it unblocks:** S1 is the **no-smartphone admission
path** — it delivers the holder their own admission code by SMS so someone
without a smartphone can still get through the gate (A-18's printable ticket is
explicitly the paper complement to this SMS code path). S2 is the honest
"your payment hold expired" notice (R009-F2 transparency). Both are
**transactional** basis — no marketing, no STOP.

**Context — what already exists (S033, do NOT rebuild it):** the whole async
SMS pipe is live and single-purpose for refunds — `notify_sms` pgmq queue,
`notification_dispatch` state machine (PENDING→SENDING→SENT/NO_PHONE/DEAD), the
`send-sms` Edge Function (drains queue, resolves phone JIT, sends via Africa's
Talking), and a **deliberate `template_key` reuse seam**
(`notification_dispatch.template_key`, default `refund_queued_sms_v1` — the
consumer is meant to switch on it; today it has one value). This task lights up
that seam. Africa's Talking delivery itself is already wired.

**Exact scope (what "doing this task" means):**
- **Generalise the `template_key` seam** so the claim RPC + `send-sms`
  consumer switch on `template_key` and render the right body. The dispatch row
  is today dimensioned for refunds (`total_amount_ugx NOT NULL`, coalesced by
  gathering, single-value `event_type` allowlist) — carry the new templates
  without breaking the live refund path (forward-only migration; byte-preserve
  any replaced function body against the LIVE `pg_get_functiondef`, trap-9).
- **S1 `ticket_confirm_code_sms_v1`:** enqueue an S1 dispatch when a ticket
  becomes **confirmed** (paid-confirm and free-claim paths). Render carries the
  holder's **admission code** + gathering name/time, GSM-7 single segment,
  **no person name / no PII by design** (mirrors A-18; the scanner judges
  tokens, not identity). **§12.3 boundary law (HARD):** the code goes to the
  **holder's own registered number ONLY** — resolve the recipient from the
  ticket holder's registered contact, never a number supplied by the request.
- **S2 `payment_expired_sms_v1`:** enqueue an S2 dispatch when a pending ticket
  is **expired** (the `expire_pending_tickets` path). Honest, no credential, no
  amount-to-pay, GSM-7 single segment.
- **Gates (mandatory, name each + verdict):** `zuka-security` on the
  credential-over-SMS surface (S1 is the crown-jewel-adjacent one — phone
  resolution boundary, no-PII, no-log-of-code), `zuka-legal` DPPA quick-check
  on sending a code to a registered number, `zuka-reviewer` on the seam change.
  **Plan-gate first** (`touches_trust_or_identity: true`): state the plan +
  affected volumes/ADRs and wait for go-ahead before code.
- **Tests with teeth:** pgTAP proving (a) an S1 dispatch is enqueued on
  confirm and an S2 on expiry, (b) the dispatch state machine advances,
  (c) `anon`/unauthorised cannot enqueue or read another holder's dispatch,
  (d) the §12.3 recipient-boundary holds. Deno render tests for GSM-7
  single-segment + no-emoji + no-PII on both bodies — but because Deno tests are
  **unexecuted on this box and in CI** (see `ci-runs-no-deno-tests-github`), the
  **enforceable teeth must live in the pgTAP/DB layer**, not only the `.test.ts`.

**Explicitly OUT of scope (do NOT touch this session):**
- **S3 marketing "tonight by SMS" digest** — counsel-blocked (needs counsel
  wording + a marketing-consent gate) and deferred; do not build it.
- **STOP/HELP inbound-SMS webhook** — only S3 (marketing) needs it;
  transactional S1/S2 carry no opt-out by design (same posture as the refund
  SMS). Defer with S3.
- FCM push templates P1–P4 (separate `fcm-templates-wiring` row), WhatsApp
  W1–W3 share-prefills, the A-18 printable ticket, and any new
  marketing-consent infrastructure.
- Do NOT alter the live `refund_queued_sms_v1` copy or behaviour beyond what the
  seam-generalisation strictly requires; prove the refund path still works.

**Relevant Bible volume(s) / ADRs:** Vol 14 Ticketing · ADR-015 (append-only;
notifications are downstream readers, never mutate the event/ticket) · LIVING_DOC
§14.1 (A-15 templates) + §12.3 (credential/masking boundary) · CONCEPT §5/§8
(the refund-SMS pipeline this reuses).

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

- [ ] Forward-only migration applies cleanly on a fresh `supabase db reset`; the
      `template_key` seam now carries `refund_queued_sms_v1` + `ticket_confirm_code_sms_v1`
      + `payment_expired_sms_v1`, and any replaced function body is byte-preserved
      against the LIVE `pg_get_functiondef` (trap-9) — only the intended hunks differ.
- [ ] **S1 enqueues on ticket-confirm** (paid + free-claim) and **S2 enqueues on
      pending-expiry**, each proven by a pgTAP test that hard-fails (`RAISE EXCEPTION`)
      if the dispatch is absent or mis-templated.
- [ ] **§12.3 boundary holds:** the S1 code resolves to the holder's own registered
      number only — a test proves a request-supplied number cannot redirect it.
- [ ] **No credential in logs/Sentry:** the admission code, resolved phone, and AT
      request/response body are never logged/persisted (mirrors S033's C1/C2 posture).
- [ ] Both new bodies are **GSM-7 single-segment, no emoji, no person-name/PII**;
      the live `refund_queued_sms_v1` path is unchanged and re-verified.
- [ ] **Gates ran (name each + verdict):** zuka-security (credential-over-SMS surface),
      zuka-legal (DPPA send-to-registered-number), zuka-reviewer (seam change). Plan-gate
      approved before code (`touches_trust_or_identity: true`).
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
   docs/sessions/archive/S071-2026-07-20-sms-templates-at-wiring.md
   ```
   The **archive file** — not this chat — is the durable record a future review
   reads; an empty-checklist archive is an un-auditable one (R001-F2).

2. **Append to the audit index** `docs/sessions/_INDEX.md` — one row:
   ```
   | S071 | 2026-07-20 | sms-templates-at-wiring | {{status}} | {{task_domain}} | {{one-line outcome}} | parent: none |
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
   docs/sessions/archive/{{next_id}}-2026-07-20-{{next_slug}}.md
   ```

4. **Refresh the pointer** so tomorrow you open one file:
   ```bash
   cp docs/sessions/archive/{{next_id}}-2026-07-20-{{next_slug}}.md docs/sessions/NEXT.md
   ```

5. **Commit** the session records and next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

End the session with:
```
SESSION S071 — {{status}}
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION {{next_id}} — "{{next_slug}}"  → open the track pointer
            (NEXT.md for S · FLUTTER_NEXT.md for F · NEXT_DIRECTED.md for NDS)
Audit:      docs/sessions/_INDEX.md updated · review owed: RS071
            (RS/RF/RNDS by track — e.g. S023→RS023, F003→RF003, NDS001→RNDS001)
Watch-outs: <anything the next session must know>
```

Then stop. Do not begin the next task in this session.

---

## 8 · FINALIZATION RECORD (appended at conclusion — the durable, filled hand-off)

> This session was built headless by the orchestrator, interrupted twice by an
> account session limit, then verified + reviewed under founder supervision.
> The template §4/§7 above are the prompt; this section is the actual outcome.

**SESSION S071 — DONE (PASS-WITH-CONCERNS)** · final main sha `92b9935`
- **Did:** Lit up the S033 refund-SMS `template_key` reuse seam to add two
  transactional Africa's Talking templates — **S1 `ticket_confirm_code_sms_v1`**
  (the no-smartphone admission path: the holder's own admission code to their
  own registered number) and **S2 `payment_expired_sms_v1`** (honest hold-expiry
  notice). The drain reads `domain_events` downstream (ADR-015); money functions
  untouched.
- **Changed:** `supabase/migrations/20260720130000_notification_dispatch_ticket_templates.sql`,
  `supabase/functions/send-sms/{pipeline,render,render_test}.ts`,
  `supabase/tests/s071_sms_ticket_templates.sql`.
- **Build lineage (branch, ff-merged after rebase):** `b49b61c` interrupted-build
  checkpoint → `9df1d52` verify → `2133497` snapshot → `5434d35` scratch removal
  → rebased onto main → final `92b9935`.

**Definition of Done — filled:**
- [x] Forward-only migration; the `template_key` seam carries refund + S1 + S2;
      trap-9 byte-preservation proven against the LIVE S049 drain body (reviewer-confirmed).
- [x] S1 enqueues on ticket-confirm (paid + **free-claim**, phone from Person not FLW);
      S2 on pending-expiry — proven by the s071 pgTAP (12 blocks, ON_ERROR_STOP, ROLLBACK).
- [x] §12.3 boundary structural (server-resolved via ledger `owner_id`); mutation-A killed the `[6]` test.
- [x] No credential in logs/Sentry/queue/ledger/event-store (`[14]` + bare `{dispatch_id}` queue).
- [x] Both bodies GSM-7 single-segment intent, no emoji/PII; refund path unchanged (s028 18/18).
- [x] **Gates ran (independent, founder-supervised):** zuka-security PASS (0C/0H/1M/2L/1I) ·
      zuka-legal PASS-WITH-CONCERNS · zuka-reviewer PASS-WITH-CONCERNS · grant oracle PASS
      (hand `has_function_privilege`) · pgTAP re-run PASS. Full report: `docs/session-reviews/RS071.md`.
- [x] Committed forward-only; no out-of-scope files (scratch `.s071_trap9` removed, gitignored).
- [x] No locked-stack drift; no secrets (only a local dev password in the removed scratch).

**Carries / follow-ups opened:**
- `sms-at-cross-border-dpa-clearance` (?, founder/counsel) — DPPA §19 cross-border to
  AT-Kenya + DPA + privacy-notice disclosure; **gates DEPLOY of the SMS send path, not the merged code**.
- `sms-marketing-digest-s3-and-stop` (S, conditional) + `sms-s3-counsel-clearance-marketing-basis`
  (?, founder) — the deferred S3 marketing digest + STOP/HELP, already parked pre-build.

**Watch-outs for the next session:**
- **Deno render tests are unexecuted** on this box and in CI (`ci-runs-no-deno-tests-github`) —
  the GSM-7/single-segment class is asserted only there; DB-enforceable guarantees are in pgTAP.
- Clean-apply grant oracle was **hand-verified** (shared DB in use by F027), not a full
  `supabase db reset`. **CI's clean-apply on push is the final oracle** — watch that run.
- Expired-then-resurrected ticket yields S2 then S1 (reviewer C2, accepted); retro-blast epoch
  is a hardcoded `2026-07-20T00:00Z` literal (reviewer C3, harmless on future runs).

**Audit:** `_INDEX.md` S071 (build) + RS071 (review) rows registered; backlog row flipped → done.
Review status: **RS071 DELIVERED** (not owed).

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
