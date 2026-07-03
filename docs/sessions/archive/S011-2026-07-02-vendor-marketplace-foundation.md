---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S011"
date:          "2026-07-02"
slug:          "vendor-marketplace-foundation"
parent_session: "S010"
status:        "DONE"
task_domain:   "ticketing"
touches_money: false
touches_trust_or_identity: false
drl_impact:    "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S011 · 2026-07-02 · "vendor-marketplace-foundation"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S010**, updated by **Fable Five** analysis (2026-07-02).

---

## ⚠️ FABLE FIVE ANALYSIS — READ FIRST

**CRITICAL:** Before writing any code this session, read:
- `docs/fable-analysis/07_patches_and_improvements.md` — prioritized fix list
- `docs/fable-analysis/02_qr_code_deep_analysis.md` — QR security findings

The Fable Five analysis (Claude Opus 4.5, 2026-07-02) identified findings that
affect this session:

| Finding | Severity | Impact on S011 |
|---------|----------|----------------|
| C2: QR token never rotates | **HIGH** | Include in Session B, not this session (check_in_ticket is Session B's scope) |
| C3: gathering.ends_at NOT NULL | **MEDIUM** | **This session's Prerequisite** — already planned |
| H3: Late webhook after expiry | MEDIUM | Document for Session B/C consideration |

**These findings have Bible-level authority.** Any deviation requires an ADR.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. **`docs/fable-analysis/07_patches_and_improvements.md`** — Fable Five's
   prioritized patch list. **Read this before any code.** It identifies
   C3 (gathering.ends_at NOT NULL) as this session's prerequisite and scopes
   the QR rotation fix (C2) to Session B.
5. `docs/fable-analysis/README.md` — summary of all 7 analysis documents.
6. `docs/concepts/DESIGN_Vendor_Marketplace.md` — **the specification for
   this session, in full.** Version 1.0, 2026-07-01, "Status: CONFIRMED —
   founder decisions locked... ready for writing-plans." This is design
   space that has already been through its own confirmation pass — **do not
   re-run a design/brainstorm session on it.** Read it end to end, not just
   §5/§7 — §0 (Schema Reconciliation) and §1 (Entity Design) are load-bearing
   for what you're about to build. Read `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md`
   Ch 3C (Event Duration) and Ch 3G (VendorCompany/VendorTeam) too — the
   design doc cites these rather than repeating them in full.
7. `docs/architecture/bible-v4/14_Ticketing_Commerce.md` Ch1 (Ticket
   Provenance Doctrine) — the design doc's Vendor Credential model (§1)
   explicitly reuses this, not a new entity; read it so you understand what
   you are and are not touching this session (you are NOT touching the
   `ticket` table or `ticket_type`/`provenance_origin` CHECK constraints —
   that's vendor Session B, not this session).
8. `docs/architecture/bible-v4/04_Canonical_Data_Model.md` Ch2 — the
   Organisation Tier-1 entity precedent `VendorCompany` specializes from
   (design doc §1 cites this).

Confirm in one line that you've loaded these and state ZUKA's identity in
your own words, so we both know context is live. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

### 1a · Location and repo state
```bash
pwd
git rev-parse --show-toplevel    # must be ~/zuka
git remote -v                    # must NOT be migmatNails/zukabible
ls SOUL.md CLAUDE.md supabase/config.toml >/dev/null 2>&1 && echo "structure OK"
supabase --version
```

### 1b · Local Supabase stack
```bash
SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go supabase status 2>/dev/null || echo "not started"
```
> **WSL2 watch-out (S002–S010):** `supabase start` requires
> `--ignore-health-check` and `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go`.
> `supabase status` does NOT take `--ignore-health-check` (only `start` does).
> Apply migrations via psql directly — `supabase db push`/`diff` are not
> reliably usable on this machine.

Verify S010 is applied:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "\d domain_events" | grep domain_events_recorded_by_type_occurred_idx
# Expected: the S010 velocity index exists

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT proargtypes::regtype[] FROM pg_proc WHERE proname='initiate_ticket_purchase';"
# Sanity-check only — this session must NOT modify initiate_ticket_purchase.
```

### 1c · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S010-2026-07-02-rate-limiting-purchase-initiation.md \
  && echo "sessions OK"
```

### 1d · Pre-existing data check (a real finding from S010, not hypothetical)
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT id, title, ends_at, status FROM gathering WHERE ends_at IS NULL;"
```
As of S010's close there was **one committed row** (`Afrobeats Night`, DRAFT,
`ends_at` NULL) sitting outside any test transaction. The Prerequisite
migration (§2 below) cannot blindly `SET NOT NULL` — decide a real handling
strategy (backfill from `starts_at` + a default duration? require organiser
action? something else?) and state it before writing the migration. Don't
assume the table is empty.

Report the preflight table. Only on all-pass (or founder's explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Vendor Marketplace, Route A — Prerequisite (`gathering.ends_at`
hardening) + Session A (`vendor_company` / `vendor_team` / `vendor_team_member`
foundation), per `docs/concepts/DESIGN_Vendor_Marketplace.md` §7's
Implementation Sequence.

**Why it matters / what it unblocks:** Founder-designated 2026-07-02: "vendor
marketplace Route A... start directly from the Implementation Sequence in
§7" of the confirmed design doc. §7 breaks Route A into six sessions
(Prerequisite+A through F); this is the first, smallest coherent step — every
downstream vendor session (B: credential+activation, C: commission lock, D:
organiser setup, E: menu assets, F: discovery+console) depends on this
foundation existing first. This session builds **only** the Prerequisite and
Session A, matching this project's one-session-one-task discipline (S009
proposed this exact grain size as S011's scope; the founder's instruction to
"start directly from §7" confirms following the sequence as designed, not a
mandate to build all of Route A in one session).

**Exact scope (what "doing this task" means):**

1. **PREREQUISITE (design doc §7 item 0, Ch 3C):** `gathering.ends_at` →
   `NOT NULL`, plus a grace-window field. The design doc itself left the
   grace-window length as an open item ("confirm the grace-window length...")
   — propose a default (Ch 3C suggests "e.g. 2h" as an example, not a
   ratified number) and state it as a business-tunable default, not a
   hardcoded assumption; this does not need a founder plan-gate round-trip
   (this task is `touches_money: false`) but should still be stated plainly,
   not silently picked. Handle the one pre-existing NULL row found in
   preflight 1d with a real, stated strategy. This is a general
   gathering-lifecycle hardening, not vendor-specific — it just happens to be
   a hard blocker for every downstream vendor session (Ch 3C: "the boundary
   the whole live-system relies on, not just vendors").
   - Do NOT build the dynamic-disabling/auto-close *behavior* itself
     (features winding down at `scheduled_end + grace`, organiser "we're
     done"/"extend" overrides) — the design doc scopes that as runtime logic
     for later vendor sessions to consume, not something the schema-only
     Prerequisite must implement. This session adds the *field(s)*; a later
     session wires the enforcement.

2. **SESSION A (design doc §7 item 1, §1, §5):** three new tables + RLS:
   ```
   vendor_company   id, name, logo_url, momo_number, owner_person_id,
                    reputation, fee_cleared BOOLEAN (derived cache — the
                    design doc notes this is cache/derived; Session C wires
                    the actual derivation logic — for THIS session, decide
                    whether it should default to false/true and state why)
   vendor_team      id, vendor_company_id, label
   vendor_team_member   vendor_team_id, person_id  (join table)
   ```
   No dependency on the ticket/scan path (§7 explicit: "No dependency on
   anything vendor-specific in the ticket/scan path yet"). RLS: model after
   the existing Tier-1 entity pattern (`venue`/`person` — read
   `20260630160003_rls_venue.sql` and `20260630160001_rls_person.sql` before
   inventing a new shape). Decide and state who can read/write a
   `vendor_company` and its teams (the owner? team members? public
   discovery?) — the design doc doesn't fully specify RLS, only the entity
   shape; this is a real decision this session must make and justify against
   Vol 08 (Identity OS) and the RLS conventions already in this codebase.

3. **RPCs, Session A scope only:** `create_vendor_company()`,
   `create_vendor_team()` (named explicitly in the design doc §5's RPC list).
   Decide whether a team-member add/remove RPC is needed now or can wait
   (the design doc doesn't name one explicitly for Session A) — state the
   reasoning either way.

4. **Domain events:** the design doc's Ch7 event list includes
   `VendorCompanyLocked`/`VendorCompanyUnlocked`, but those describe the
   `fee_cleared` commission-lock mechanism, which is Session C's job, not
   this session's. Do not emit events this session doesn't actually
   implement the logic for. If Session A's own RPCs (creating a company/team)
   warrant a domain event, decide and state which — check whether the design
   doc's list names one for plain creation (it may not; Tier-1 entity
   creation elsewhere in this codebase, e.g. `venue`, currently has no
   dedicated domain event either — confirm that precedent before inventing
   one here).

**Explicitly OUT of scope this session:**
- Session B: `ticket.ticket_type`/`provenance_origin` CHECK constraint
  updates, `check_in_ticket()` vendor branch. Do NOT touch the `ticket` table
  or `initiate_ticket_purchase` this session.
- Session C: `commission_debt_ledger`, `settle_commission_debt()`, the real
  `fee_cleared` derivation trigger/logic (Session A may store the column,
  per item 2 above, but does not derive it).
- Session D: `vendor_category`, `vendor_credential_fee`,
  `vendor_terms_template`/`vendor_terms_acceptance`,
  `register_vendor_credential()`. **This is also where the `ticket_type`
  crosswalk column on `gathering_tier` belongs** (S007 gap, reflagged S008,
  founder-deferred "to the vendor build" — S010's record corrected an
  earlier assumption that this was S011's job; it is Session D's, since only
  Session D touches `initiate_ticket_purchase`). Do not pull it into this
  session.
- Session E: `menu_template`, `vendor_menu_item`, save/import RPCs.
- Session F: `vendor_feed()`, `vendor_status_toggle()`.
- Route B (poster-based activation) — external dependency on the Poster
  Acquisition Engine concept, its own independent timeline, not touched.
- Exact commission rate structure (design doc §6 founder decision 3) — still
  pending `zuka-growth` input. Confirmed by that decision's own text not to
  block Session A specifically ("the schema... stores rates as data... so
  the numbers can be supplied later without a schema change") — Session A
  stores no rate data at all, so this is a non-issue for this session, not
  something to re-litigate.
- Any UI/design work (that's `zuka-designer`'s lane, a separate session if
  needed).

**Relevant Bible volume(s) / ADRs:** `docs/concepts/DESIGN_Vendor_Marketplace.md`
(the specification) · `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md`
Ch 3C/3G (cited detail) · Vol 04 Ch2 (Organisation Tier-1 precedent) · Vol 08
(Identity OS — a company must outlive a change to the Person who registered
it, per the design doc's own reasoning) · Vol 14 Ch1 (Ticket Provenance
Doctrine — NOT touched this session, but the reason the Vendor Credential
model reuses `ticket` rather than inventing a new entity) · ADR-016
(Supabase-first, modular monolith — new Tier-1 tables, no new dependency).

**Fable Five analysis (Bible-level authority):**
- `docs/fable-analysis/07_patches_and_improvements.md` — prioritized fixes
- `docs/fable-analysis/05_logic_audit.md` §5A — gathering lifecycle gaps
- `docs/fable-analysis/01_ground_truth_inventory.md` — current schema truth

> Scope discipline: if you discover the task needs work you didn't expect, do
> NOT silently expand. Finish the defined scope, and record the discovered
> work as a candidate for a future session (it goes in the next-session
> prompt, §6). One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **Do NOT re-run a design/brainstorm pass.** The design is CONFIRMED
  (2026-07-01) and founder-designated for this session unchanged 2026-07-02.
  Re-litigating it is not diligence, it's scope creep. Where the design doc
  is silent (e.g. exact RLS policy shape, whether a team-member RPC is
  needed now), make the call, state your reasoning, and move — that's normal
  implementation judgment, not a re-open of the design.
- **Research before building.** Read the actual current schema (`\d
  gathering`, `\d venue`, `\d person`, existing RLS migrations) before
  writing new migrations — S010's own preflight found a live data
  discrepancy (a NULL `ends_at` row) the design doc's authors didn't know
  about when they wrote §0's "Schema Reconciliation." Don't assume the
  design doc's model of the schema is still 100% current without checking.
- **Honour the locked stack** (Supabase-first; no new dependency). Any new
  dependency needs an ADR — propose, don't add.
- **Honour the constitutional rules:** forward-only migrations, RLS as the
  access-control mechanism (not just app-layer checks), the three MVP
  proofs (this session shouldn't touch them, but don't regress them either —
  run the S006-S010 non-regression suites at the end).
- **S005/S006/S007/S008/S009/S010 lesson:** any new `SECURITY DEFINER`
  function needs an explicit grant decision stated, not assumed — Supabase
  auto-grants EXECUTE to PUBLIC/anon on every new public-schema function;
  `REVOKE`/`GRANT` explicitly.
- **S007 lesson:** inside `SECURITY DEFINER`, `current_user` is the function
  owner, never the caller — use `auth.uid()` for identity.
- **S008 lesson:** if a `RETURNS TABLE` column name is also referenced inside
  a `CASE`/expression in the function body, qualify it through a wrapping
  subquery.
- **S009/S010 lesson (process):** actually invoke the named subagents. This
  is a new-entity + new-RLS session — use `zuka-reviewer` (architecture
  audit against ADR-016 and the Tier-1 entity pattern) and `zuka-security`
  (RLS coverage on a new entity that references `person` — worth a real
  audit even though `touches_trust_or_identity: false`, since `owner_person_id`
  and team membership are identity-adjacent). `zuka-tester` to write and run
  the verification script.
- **Small, reviewable steps.** This session has two genuinely separable
  pieces (the Prerequisite, and Session A's three tables) — consider
  separate migrations even though they ship in the same session, for a
  cleaner forward-only history.
- **Own uncertainty.** If the grace-window default, the RLS shape, or the
  team-member-RPC question feels ambiguous, say so and state your reasoning
  for the call you make, rather than silently picking one.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] `gathering.ends_at` is `NOT NULL`; a grace-window field exists with a
      stated default; the pre-existing NULL row (or any found at run-time) is
      handled by a stated, real strategy — not just discovered and ignored.
- [ ] `vendor_company`, `vendor_team`, `vendor_team_member` tables exist with
      RLS policies whose access model is explicitly stated and justified
      (not copy-pasted without reasoning).
- [ ] `create_vendor_company()` and `create_vendor_team()` RPCs exist,
      `SECURITY DEFINER` + `auth.uid()`-bound, explicit grant decision
      stated and verified via `has_function_privilege`.
- [ ] No `ticket`, `initiate_ticket_purchase`, or `gathering_tier` changes
      (that's Session B/D's job — verify with a diff/grep, not assumed).
- [ ] Verification suite (new test file, `supabase/tests/s011_*.sql`) proves:
      table shapes, RLS access model (who can/cannot read or write a
      `vendor_company`/`vendor_team`/`vendor_team_member`), the `ends_at`
      NOT NULL constraint actually rejects a NULL insert, grant checks on
      the new RPCs.
- [ ] All prior suites (S006-S010) still pass — non-regression.
- [ ] `zuka-reviewer` and `zuka-security` reviews actually run — verdicts
      recorded, not skipped (S009/S010 process lesson).
- [ ] Code/docs changed are committed with a clear message (forward-only).
- [ ] No out-of-scope files modified (Session B-F's tables/RPCs, `ticket`
      table, `initiate_ticket_purchase`, `ticket_type` crosswalk column, all
      untouched).
- [ ] No locked-stack drift introduced; no secrets committed.

Present this checklist filled in. **Do not claim done with unchecked boxes.**

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

After you believe the task is done:
1. Show the completed Definition-of-Done checklist.
2. Give a 4–6 line summary: what changed, where, and any caveat.
3. **Ask the founder to confirm conclusion explicitly.** Wait for "confirmed"
   (or "blocked" / "more work"). Do not write the next-session prompt until
   confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after founder confirms)

1. Set this file's `status:` to `DONE` (or `BLOCKED`); it's already saved at
   `docs/sessions/archive/S011-2026-07-02-vendor-marketplace-foundation.md`.
2. Append the S011 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S012**: the natural next
   step is vendor Session B (credential + activation) or Session C
   (commission lock) per the design doc §7 — §7 notes Session C "should land
   before or alongside Session B, since Session B's `check_in_ticket()`
   extension reads `fee_cleared`." Decide which comes first (or propose
   folding both into one session, if their combined size still respects
   one-session-one-task) based on what S011 actually shipped — don't assume,
   check the design doc's dependency notes against what exists after this
   session.
   
   **Fable Five findings for S012:** Session B MUST include the QR rotation
   fix (Finding C2, HIGH) since it extends `check_in_ticket()` — add
   `qr_token = NULL` to the CHECKED_IN transition. Also consider including
   the rotation on payment confirmation (`confirm_ticket_payment`) if S012
   touches that function, or defer to a dedicated security session.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S011 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S012 — "<slug>" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S012 must know>
Fable refs: docs/fable-analysis/07_patches_and_improvements.md (QR rotation is S012's job)
```

Then stop. Do not begin S012 in this session.

---

## SESSION OUTCOME (appended post-completion, 2026-07-03)

**Status: DONE, founder-confirmed.**

Shipped exactly the stated scope — Prerequisite (`gathering.ends_at NOT NULL`
+ `grace_window_minutes`) + Session A (`vendor_company`/`vendor_team`/
`vendor_team_member` + RLS + `create_vendor_company()`/`create_vendor_team()`)
— plus two fixes surfaced by `zuka-reviewer` and `zuka-security` review that
this session's own prerequisite/schema work caused, and which constitutional
rules required fixing in-session rather than deferring:

1. **`zuka-reviewer` finding:** the `ends_at NOT NULL` migration broke
   `create_gathering()` (never supplied `ends_at`) — a real regression to
   MVP Proof 1 (60-second Go Live), verified live. Fixed:
   `20260702120004_fn_create_gathering_ends_at.sql` adds a required
   `p_ends_at` param + duration guard.
2. **`zuka-security` finding [MED] x2:** the original vendor_company RLS
   granted the full row (including `owner_person_id` and `momo_number`) to
   *any* team member, not just the owner. A `security_invoker` view was
   tried and rejected (Postgres requires the invoker to hold direct column
   privileges even for masked columns — documented in ADR-022). Fixed with
   `get_vendor_company()`, a curated-read function following this
   codebase's own `discovery_feed()` precedent:
   `20260702120005_vendor_company_column_scoping.sql`.

Also fixed: a genuine 3-way circular RLS policy recursion between the three
new tables (found by this session's own test suite, not by review) — see
**ADR-022** (`docs/architecture/ADR-022.md`) for the general pattern.

QR token rotation (Finding C2) stayed correctly deferred, per this file's
own Fable Five annotation — it did NOT land in S011.

**S012 redirect (founder decision, 2026-07-03):** rather than proceeding to
vendor Session B next, the founder redirected S012 to **offline scanner
mode** (`docs/fable-analysis/08_scanner_pro_deep_analysis.md`, Finding
O1+O2, CRITICAL — Kampala connectivity reality is an operational blocker
ahead of any real event). Doc 08 §10 itself names QR rotation (C2) as a
prerequisite for S012 (so the offline manifest embeds post-rotation
tokens) — S012 carries that prerequisite forward as its own first step,
matching this session's own prerequisite-then-main-scope structure. Vendor
Session B remains the step after S012, not superseded, just resequenced.

Non-regression: S006-S011 all pass (S006-S010 fixtures patched for the new
`ends_at` requirement, re-run clean after both fixes landed).

Commits: `bcfc8cf` (feature), `ea4cc5c` (doc cleanup), `28b7b78` (ADR-022).

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
