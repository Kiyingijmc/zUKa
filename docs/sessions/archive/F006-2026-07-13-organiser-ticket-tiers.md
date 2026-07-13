---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F006"
date:          "2026-07-13"
slug:          "organiser-ticket-tiers"
parent_session: "none"               # founder-directed 2026-07-13 from the
                                     # FLUTTER_NEXT carry list (create-form gaps)
status:        "DONE"                # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "flutter_client"      # ticketing-flavoured, but CLIENT-ONLY (no SQL)
touches_money: true                  # sets the LISTED price a buyer is charged → plan-gate
touches_trust_or_identity: false
drl_impact:    "none"                # no new data class; no intelligence shipped
touches_dormant_capability: "none"
model_intent:  "opus-4.8"
next_prompt_mode: "founder-directed"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session F006 · 2026-07-13 · "organiser-ticket-tiers"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: founder-directed. Closes the oldest **create-form gap**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract (note the `flutter_client` routing lane).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` → open **Vol 14
   Ch2** (ticket classes & tiers: up to 8 tiers per gathering, price points,
   per-tier capacity). Do not work from memory of it.
4. `docs/flutter/README.md` + `docs/architecture/ADR-028.md` — Flutter task:
   read these FIRST. ADR-028 has already decided state management, navigation,
   and structure. `ZUKA_FLUTTER_RPC_CONTRACT.md` is the client's RPC law.
5. `docs/design/ZUKA_DESIGN_LIVING_DOC.md` — the **attendee** side of tiers is
   already specced (TierRow · PriceText · the Free pill). The **organiser** side
   is not. That gap is this session's design work (§3).

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard preflight from `_TEMPLATE.md` §1a–§1d and **report a pass/fail
table**. If ANY check fails, STOP, show the exact fix command, and wait.

### 1e · DB reachable — YES, this session needs it (verification only)

This session writes **no SQL**, but it calls a real RPC and must prove the grant
posture it depends on. Probe first (a non-zero exit below is the DB, not code):

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c 'SELECT 1' \
  >/dev/null 2>&1 && echo "DB reachable" \
  || { echo "DB DOWN — start local PG (supabase start --ignore-health-check)"; exit 1; }
```

Then confirm the grant the client relies on is actually live (never infer an ACL
from the REVOKE text — the Supabase auto-EXECUTE-grant trap):

```sql
SELECT has_function_privilege('authenticated', 'public.create_tier(uuid,text,bigint,int)', 'EXECUTE') AS auth_can,
       has_function_privilege('anon',          'public.create_tier(uuid,text,bigint,int)', 'EXECUTE') AS anon_can;
-- expect: auth_can = t, anon_can = f
```

If `anon_can = t`, STOP and report — that is a live vulnerability, not this
session's task.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Let an organiser set ticket tiers (name · price · capacity) in
the Go-Live flow, so a gathering created in the app can actually sell a ticket.

**Why it matters / what it unblocks:** Today the create flow **never sets a
tier**. The backend has had `create_tier` since S008 — auth-bound, ownership-
guarded, 8-tier-capped, emitting `GatheringTierCreated` — and the client has
never called it. So **every gathering created in ZUKA is un-ticketable**:
`gathering_detail` returns no tiers, `initiate_ticket_purchase` and
`claim_free_ticket` both need a `p_tier_id` that does not exist, and the 3-tap
ticket proof cannot be exercised against any app-created gathering. This is the
sharpest hole behind the 60-second Go Live proof. Closing it makes the organiser
and attendee halves of the product meet for the first time.

**This is a CLIENT-ONLY session. You write no SQL.** `create_tier`
(`supabase/migrations/20260701090000_fn_create_tier.sql`) ships **unmodified**.
If you believe it needs a change, STOP and say so — that is a different session.

**Exact scope (what "doing this task" means):**

- **A tier step in the Go-Live flow, at the `ready` phase (`GoLivePhase.ready`,
  §5C).** It must sit *after* `create_gathering` returns — `create_tier` requires
  a `gathering_id` — and *before* publish/go_live. `lib/features/organiser/
  go_live_screen.dart` already switches on `GoLivePhase`; extend that, do not add
  a route (ADR-028).
- **Add 1–8 tiers**, each: `tier_name` (text) · `price_ugx` (**integer minor UGX
  units, BIGINT**) · `capacity` (int, **blank = NULL = unlimited**).
- **`OrganiserRepository.createTier(...)`** wrapping `create_tier` via
  `ZukaRpcClient` — never a raw `supabase.rpc` in widget/provider code.
- **Skip auto-creates the default free tier** — `create_tier(gid, 'General entry',
  0, NULL)` (**ruling (A), founder-confirmed 2026-07-13** — see §3a). Skip stays
  the default path and the 60-second proof runs through it, so this one extra RPC
  is now **inside the proof window**: measure it, don't assume it.
- **Echo the contract:** add a `create_tier` row to
  `docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md` (params, the 8-tier cap, the error
  codes it can raise). The client consumes it; the contract must know it.
- **Spec the organiser tier UI** into `docs/design/ZUKA_DESIGN_LIVING_DOC.md` via
  `zuka-designer` (the attendee TierRow exists; the organiser editor does not).

**Explicitly OUT of scope (do NOT touch this session):**

- **Editing / deactivating / deleting a tier.** No update RPC exists. Create-only.
- **`create_vendor_tier`** — a different surface with a different read-isolation
  posture (S026). A vendor tier must **never** be creatable or visible here.
- **The `ticket_type` FK gap** — `initiate_ticket_purchase` maps tier→ticket_type
  by convention, not a FK. S008 deliberately left this open; leave it open.
- The purchase / claim / scanner flows. You are creating tiers, not selling.
- **Description, poster, richer validation** — the other create-form gaps. Each
  is its own session (they stay on the carry list below).
- Any backend migration. Any new dependency.

**Relevant Bible volume(s) / ADRs:** Vol 14 Ch2 (tiers) · Vol 14 Ch15
(`GatheringTierCreated`) · ADR-015 (append-only; the RPC emits, you don't) ·
ADR-028 (Flutter state/navigation) · ADR-021 (no blanket retry) · SOUL.md
(money is integer minor UGX units).

> Scope discipline: if you discover work you didn't expect, do NOT silently
> expand. Finish the defined scope and record the discovery in the carry list.

---

## 3 · PLAN GATE (mandatory — `touches_money: true`. Do not write code first.)

State your plan, then **wait for my go-ahead**. §3a is already ruled — do not
re-litigate it. §3b and §3c are what your plan must actually answer.

### 3a · SETTLED RULING — "Skip" auto-creates the default free tier

**Ruling (A). Founder-confirmed 2026-07-13. Build to it; do not re-open it.**

`claim_free_ticket(p_gathering_id, p_tier_id)` needs a **`price_ugx = 0` tier** to
hand out a free ticket. So "no tiers" is not "free" — it is **no tickets at all**,
which is why every app-created gathering is currently un-ticketable. Therefore:

> **Skipping the tier step creates exactly one tier: `create_tier(gid, 'General
> entry', 0, NULL)`** — free, unlimited capacity. Every gathering created in ZUKA
> is ticket-claimable by default, and the 3-tap ticket proof becomes reachable
> against app-created gatherings for the first time.

Three obligations this ruling puts on you, all of which land in the DoD:

1. **It is now on the 60-second critical path.** Skip is the default path and the
   proof runs through it. **Measure** `create_to_discoverable_ms` with the
   auto-tier in place and report the real number. If it threatens the window, say
   so plainly rather than shaving the proof.
2. **It must be honest, not silent.** The organiser did not ask for this row, so
   the UI must tell them it exists — the skip affordance reads as *free entry,
   anyone can claim a ticket*, not as a blank "Skip". `zuka-designer` owns the
   exact copy; the **PriceText law** applies (**"Free"**, never "UGX 0").
3. **It inherits the non-idempotency problem (§3c), on the proof path.**
   `create_tier` has no idempotency key, so a re-tapped or retried skip can create
   **two** "General entry" tiers. The skip path needs the same commit-once guard
   as a manual tier — and this is the one place a duplicate would be invisible.

### 3b · Money integrity — the invariant you are defending

`price_ugx` is **BIGINT, integer minor UGX units** (SOUL.md). The failure mode is
a units/precision bug that charges a buyer the wrong amount:

- **No `double`, no `num`, no float math anywhere on the price path.** Parse the
  field to `int` or reject it. A `double` that round-trips 5000 today silently
  mangles a larger price later.
- Reject decimals, separators, negatives, and empty at the client — the RPC's
  `check_violation` is a **backstop, not the first line of defence** (the F002
  validation precedent).
- **PriceText law** (living doc): a `0` price renders **"Free"**, never "UGX 0".
- Where funds settle is **unchanged** by this session: ticket money moves via
  Flutterwave, ZUKA is not an aggregator (NPS Act 2020). You set a *listed price*;
  you do not touch a payment rail. Say so explicitly in your plan.

### 3c · The sharp edge: `create_tier` is NOT idempotent

Unlike `register_person` (`ON CONFLICT (auth_user_id)` — safe to retry),
**`create_tier` has no idempotency key.** A dropped response + a re-tap creates a
**duplicate tier**. And N tiers = **N separate, non-atomic calls** — tier 1 and 2
can land while tier 3 fails.

Your plan must say how the UI holds this:

- A tier row is **committed** once its `tier_id` returns; a committed row is
  **never resubmitted** (no blind "retry the whole list").
- Per-row state (pending / committed / failed), not all-or-nothing.
- Disable-on-submit (the F002 double-create precedent), and **no blanket retry**
  (ADR-021 — `40001` retry-once is specific to `register_person`; it does not
  generalise here).
- The 8-tier cap is Vol 14 Ch2 law: the client mirrors it, and the server raises
  `check_violation` at 8. Note `gathering_detail` only surfaces the **8 cheapest
  active non-vendor tiers** (RPC contract) — consistent, but state it.

---

## 4 · EXECUTION RULES

- Follow `_TEMPLATE.md` §3 in full (locked stack · constitutional rules · small
  reviewable steps · tree discipline · own uncertainty).
- **Gates for this session** (the `flutter_client` lane, CLAUDE.md):
  - **inline verify** — `flutter analyze` + `flutter test` + **mutation-teeth on
    the changed invariant** (§5).
  - **`zuka-designer`** — pixels change, and the organiser tier UI is unspecced.
  - **`zuka-reviewer`** — ADR-028 conformance.
  - **`zuka-security`** — narrow scope: the **price-integrity/units** path only
    (§3b). Not a full audit; you are not changing a payment rail.
- Worktree isolation is mandatory if any other session is live (`_TEMPLATE.md` §1a).

---

## 5 · DEFINITION OF DONE (testable — no box ticked without evidence)

- [ ] An organiser can add 1–8 tiers in the Go-Live flow and each lands as a real
      `gathering_tier` row with a `GatheringTierCreated` event (verified against
      the live DB, not asserted from the client's optimistic state).
- [ ] **Teeth — money integrity:** a committed test **hard-fails** if the price
      path reintroduces float/double math or accepts a decimal/negative/separator.
      Prove the teeth by **mutation**: break the parse deliberately, show the test
      goes red, restore, show green. A test that cannot fail is not a test.
- [ ] **Teeth — no duplicate tier on retry:** a committed test proves a committed
      tier row is never resubmitted after a dropped response / re-tap. **This test
      must cover the Skip path too** (ruling (A) puts a non-idempotent
      `create_tier` on the default path — a re-tapped Skip must not yield two
      "General entry" tiers).
- [ ] **Skip creates exactly one `price_ugx = 0` tier** (ruling (A)) — verified
      against the live DB: one `gathering_tier` row, one `GatheringTierCreated`
      event, `capacity IS NULL`. And the resulting gathering is genuinely
      claimable: `claim_free_ticket` succeeds against it.
- [ ] **Skip is honest, not silent** — the affordance names what it does (free
      entry / claimable ticket), and PriceText renders **"Free"**, never "UGX 0".
- [ ] **Proof #1 (60-second Go Live) does not regress *with the auto-tier on the
      path*.** `integration_test/go_live_loop_test.dart` still passes; **print the
      measured `create_to_discoverable_ms`** (measured, not asserted-tight —
      report the real number, before and after the auto-tier).
- [ ] `flutter analyze` clean · `flutter test` green (state the counts).
- [ ] `create_tier` row added to `ZUKA_FLUTTER_RPC_CONTRACT.md`.
- [ ] Organiser tier UI specced into `ZUKA_DESIGN_LIVING_DOC.md` (`zuka-designer`).
- [ ] **Gates ran** — name each agent + its verdict, or record my explicit waiver
      by name. No silent skip.
- [ ] **No SQL was written.** `git status` shows nothing under `supabase/migrations/`.
- [ ] No vendor tier is creatable or visible on this surface.
- [ ] Committed forward-only, explicit-path staging, no secrets, no AI trailer.

Present the checklist filled in. **Do not claim done with unchecked boxes.**

---

## 6 · CONCLUSION GATE + NEXT PROMPT

Follow `_TEMPLATE.md` §5 **including §5(0d)** — this session finalizes **itself**:
this prompt lives in `FLUTTER_NEXT.md`, so it must move to
`docs/sessions/archive/F006-2026-07-13-organiser-ticket-tiers.md` with
`status: DONE`, the filled §5 checklist, and the §7 hand-off appended — **and**
its own `_INDEX.md` build row must exist. An unfinalized prompt is invisible to
the review-debt gate and its owed review (**RF006**) silently drops out of the
queue (the RF004B-F1 lesson). Then, after I confirm:

**Carry the carry list forward.** The standing F-track carry list lives at the
bottom of this file. When you rewrite `FLUTTER_NEXT.md`, **re-emit the refreshed
carry list into the new pointer** — it must not be archived away with this prompt.
Remove what F006 closed; add what F006 discovered.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION F006 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       <next F-session or "awaiting founder direction"> → FLUTTER_NEXT.md
Audit:      docs/sessions/_INDEX.md updated · review owed: RF006
Watch-outs: <anything the next session must know>
```

Then stop. Do not begin the next task in this session.

---
---

## Standing F-track carry list (owed, oldest-first)

> Refreshed 2026-07-13. **Carry this list into the next pointer** (§6) — it is the
> F-track's debt register, not part of any one prompt.

- **Create-form gaps (behind the 60s proof)** — *ticket tiers/pricing is F006
  (this prompt).* Still open after it: **description/poster** on the create form,
  and **richer validation**. Each is its own session.
- **RF003B-F3** — the personless/no-consent account dead-end needs a
  consent-recovery screen **before hosted email-confirmation launch**. Not urgent
  while that population is empty.
- **RF002 carry** — on-real-3G-network timing for proofs #1/#2. A field measure on
  a real network, not a coding session; device execution is already proven.
- **On-device shell glance** — F005's two-door shell has passed 13/13 in test but
  has not been eyeballed on the physical Android device (see
  `project_android_device_install` / the WSL2 Gradle memory ceiling — run `free -h`
  first, needs ~3.5GB avail).

### Closed since the last refresh (do not re-open)

- ~~**RF005**~~ — review of F005 `app-shell-two-doors`: **DONE, PASS** (`e11a80e`),
  remediated in `f9322ba`. The F-track is now **fully built and fully reviewed**
  (F001–F005 + F004B · RF001–RF005 + RF004B).
- ~~**RF003B-F2**~~ — `s018_07` **is** wired onto the s018 master runner
  (`supabase/tests/s018_concurrency/run_all.sh:30`) and the living-doc §5D hunk is
  committed. Both halves satisfied; verified 2026-07-13.

### Adjacent, not F-track

- **FDES-04** (`organiser-dashboard-design-pass`, day-of live glance) is authored
  and **`PLANNED`** in `docs/sessions/` (`7a8a861`) — an un-executed design pass
  awaiting founder direction. It is a design-track prompt, so this pointer does
  not hand it a number.

---
---

## COMPLETION RECORD (appended at finalize — 2026-07-14, built by session F006)

**Commit:** `1f7d3e9` (feat) + the session-records commit that lands this archive.
**Built across the 2026-07-13→14 boundary** (frontmatter date is the prompt's
authored/build date, 2026-07-13, per §6's named archive path).

### §5 Definition of Done — filled

- [x] Organiser can add 1–8 tiers, each a real `gathering_tier` row + a
      `GatheringTierCreated` event — **verified against the live DB** (not the
      client's optimistic state) via a rolled-back authenticated-organiser
      transaction driving `create_tier`.
- [x] **Teeth — money integrity.** `test/tier_price_parse_test.dart` hard-fails on
      float/decimal/negative/separator. Proven by mutation: swapping
      `parseIntField` to `double.tryParse(...).toInt()` reddened the 2⁵³+1
      round-trip test (`Expected 9007199254740993, Actual null`); restored → green.
- [x] **Teeth — no duplicate tier on retry, incl. Skip.**
      `test/organiser_tier_test.dart`: re-tap-after-commit, in-flight double-tap,
      and re-tapped/failed **Skip** all prove exactly one tier. Skip runs the same
      commit-once `submitTier` path.
- [x] **Skip creates exactly one `price_ugx=0`/`capacity NULL` tier**, and the
      gathering is genuinely claimable — **committed re-runnable suite**
      `supabase/tests/f006_skip_default_tier_claimable.sql` (4 sections, all PASS,
      wired into `run_all_tests.sh` via the `f0*.sql` glob): 1 tier (`all_free=t`,
      `all_unlimited=t`), 1 `GatheringTierCreated` event, `claim_free_ticket`
      issues a ticket (organiser self-claim, permitted — N1), `General entry` →
      `standard` class. (Was a one-time psql pass; pinned per RF006 post-build lens-F.)
- [x] **Skip is honest, not silent** — button copy "Skip — free entry, anyone can
      claim a ticket"; `PriceText` renders **"Free"**, never "UGX 0".
- [x] **No silent un-ticketable LIVE gathering (RF006 G-1 / R1).** Go-live is never
      blocked on the tier RPC; a live gathering with no committed tier renders
      `_LiveButUnticketable` (no coral, no auto-route) + an add-tier path that works
      post-live (`create_tier` accepts LIVE); the §5C Ready pane shows the same
      no-tier warning + add-tier. Verified in unit tests (`finishTierStep` allows
      zero-committed; **`reopenTierStep` post-live re-open + a post-live tier
      committing — 3 tests added at RF006 post-build**, closing the coverage gap
      the independent tester flagged; the earlier "verified" claim had rested on
      code-exists, now genuinely tested).
- [~] **Proof #1 (60-second Go Live) non-regression through the client —
      ENVIRONMENT-BLOCKED.** `integration_test/go_live_loop_test.dart` was extended
      (auto-tier on the timed path; prints `create_only_ms` / `after_tier_ms`) and
      **analyzes clean**, but could not run to completion on this box: the WSL2
      memory ceiling ([[project_wsl2_gradle_memory_ceiling]]) — cold GoTrue signin
      measured **30.5 s** (client timeout is 10 s; a signin-retry was added) and the
      debug build stalls ~15 min under thrash. **Substituted a direct measurement:**
      `create_tier` server-exec averages **4.1 ms** (n=5), statistically identical
      to `create_gathering` (3.5 ms) — the auto-tier adds one lightweight RPC
      round-trip to a loop that already clears 60 s with large headroom. The full
      client E2E number is a **carry** (run on-device / when the box has RAM).
- [x] `flutter analyze` clean (lib + integration test) · `flutter test`
      **136 passed, 1 skipped** (env-gated integration test; +3 `reopenTierStep`
      tests added at RF006 post-build).
- [x] `create_tier` row added to `ZUKA_FLUTTER_RPC_CONTRACT.md` (§6: params, 8-cap,
      the seven magic `tier_name`→`ticket_type` names (R2), error codes,
      listed-price-only posture).
- [x] Organiser tier UI specced into `ZUKA_DESIGN_LIVING_DOC.md` (`zuka-designer`,
      new **§5E** + status-index row).
- [x] **Gates ran.** `zuka-reviewer` **PASS** (ADR-028 conformance) ·
      `zuka-security` **PASS** (price-integrity/units, 0 Crit/High) ·
      `zuka-designer` **done** (§5E). Plus the concurrent pre-flight review
      **RF006** (CONCERNS → all F1–F5 rulings landed; converted to POST_BUILD at
      finalize).
- [x] **No SQL written.** `git status` shows nothing under `supabase/migrations/`.
- [x] No vendor tier creatable/visible here — by construction (N2):
      `create_tier(uuid,text,bigint,int)` has no `vendor_category_id` param.
- [x] Committed forward-only, explicit-path staging, no secrets, no AI trailer.

### §7 Hand-off

```
SESSION F006 — DONE (one caveat: proof-#1 client E2E env-blocked → carry)
Did:        Organiser tier step in Go-Live (1–8 tiers or Skip→free tier); the
            organiser & attendee halves of ticketing meet — app-created
            gatherings are now ticketable/claimable.
Changed:    lib/features/organiser/{models,organiser_providers,organiser_repository,
            go_live_screen}.dart · widgets/{tier_editor(new),form_fields} ·
            lib/core/widgets/price_text.dart(new) ·
            test/{tier_price_parse,organiser_tier}.dart(new) ·
            integration_test/go_live_loop_test.dart ·
            docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md ·
            docs/design/ZUKA_DESIGN_LIVING_DOC.md (§5E)
Next:       awaiting founder direction → FLUTTER_NEXT.md (carry list refreshed)
Audit:      docs/sessions/_INDEX.md updated · review: RF006 pre-flight PASS-w-CONCERNS,
            all findings landed; POST_BUILD section appended at finalize
Watch-outs: create_tier is NOT idempotent — commit-once lives entirely client-side
            (no server key). tier_name is load-bearing (7 magic names → ticket_type).
            No tier edit/delete RPC exists — a committed tier is permanent; R1 is a
            mitigation, not a fix (real fix = update_tier/deactivate_tier backend
            session + follow-up F-session). Proof-#1 client E2E still owed on-device.
```

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
