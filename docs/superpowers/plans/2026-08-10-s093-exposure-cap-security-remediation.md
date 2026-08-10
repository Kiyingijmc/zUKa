# S093 Exposure-Cap Security Remediation — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development
> (recommended) or superpowers:executing-plans to implement this plan task-by-task.
> Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the findings from the `zuka-security` pass over S093
(`e516954..422be31`) so the exposure-cap framework actually bounds ZUKA's
fronted-refund liability before `paidTicketingEnabled` is ever flipped.

**Status of the audited code:** merged to main and **dark**. `paidTicketingEnabled`
is `const false`; no paid rail exists. Nothing here is a live incident. Every
finding is a **blocker on flipping that flag**.

**Architecture:** Pure Supabase/Postgres, forward-only migrations. No new
dependencies, no new services, no ADR required — this repairs logic inside the
existing ADR-026 Alt A posture. The cap ladder stays arithmetic over delivered
events (DRL-1 safe); nothing here introduces a score.

**Tech Stack:** Postgres (Supabase migrations, forward-only) · single-transaction
SQL suites (`supabase/tests/*.sql`) · two-psql concurrency harness
(`supabase/tests/s018_concurrency/`) · pg_cron.

---

## Provenance — where these findings came from

`zuka-security` pass, 2026-08-10, over the ten S093 migrations, run against a
clean-apply local DB (all 168 migrations, real `storage.buckets`, no shim).

The security layer came back **clean and is not touched by this plan**: all
sixteen functions carry the four-grantee REVOKE with no ACL drift through
`CREATE OR REPLACE`; all are `prosecdef` with `search_path=public` pinned; both
new tables are `relrowsecurity=t` with zero policies and zero client grants; no
lock-order inversion; `domain_events` immutability triggers intact. **Do not
"improve" any of that — it is correct, and churn there risks a real regression.**

Every finding below is in the **economic logic**.

Independently re-verified by the founder session before this plan was written;
the verification status per finding is recorded in each task.

---

## Global Constraints

- **Money is `BIGINT`, integer UGX minor units.** Never DECIMAL/float.
- **Forward-only migrations.** No rollback files; corrections append.
- **Four-grantee function lock** on EVERY new/redefined `public` function:
  `REVOKE EXECUTE … FROM PUBLIC, anon, authenticated, service_role;` then grant
  back only what the suite asserts. New tables get explicit
  `REVOKE ALL … FROM PUBLIC, anon, authenticated` too.
- **No signature changes** to existing RPCs — body-only `CREATE OR REPLACE`.
  Derive current bodies from **live `pg_proc`** (`pg_get_functiondef`), never by
  grepping migration files: ten S093 migrations amend each other and a sibling
  session may have landed since. Grepping an early migration will produce a body
  that no longer exists.
- **Domain events append AFTER the state change**, never before a path that can
  RAISE past them.
- **Commit hook is test-or-REVOKE:** each commit adding a migration must carry
  its suite additions. Stage suite + migration together, by explicit path.
- **Worktree isolation** (superpowers:using-git-worktrees) — sibling sessions are
  active on this repo and have committed to `main` mid-session before.
- **NEVER run `supabase db reset`** on this machine (WSL2 death spiral).
- Local DB: `postgresql://postgres:postgres@127.0.0.1:54322/postgres` (export as
  `$DB`). Start with `supabase start --ignore-health-check` if not running.
- **Shared DB discipline:** other sessions use this database. Any exploratory
  write goes in `BEGIN; … ROLLBACK;`. Never leave a `*_teeth` twin behind —
  drop it by its **exact live arity** (a wrong-arity `DROP … IF EXISTS` under
  `|| true` silently no-ops and leaves a client-reachable twin; that exact bug
  shipped here, `1f97259`).
- Error strings are contract (spec §8): `organiser_cap_exceeded`,
  `platform_ceiling_reached`, `organiser_receivable_overdue`.

---

## Founder rulings — RESOLVED 2026-08-10

All three were answered under founder delegation on 2026-08-10 and are recorded
here as rulings. **Task 4 is no longer blocked.** Any of these may be overridden
by the founder; if one is, re-scope the affected sub-task rather than patching
around the ruling.

### D1 — RULED: **5 distinct non-organiser buyers** per gathering

A rung requires ≥5 distinct `ticket.owner_id`s, none equal to `g.organiser_id`.

One buyer is trivially self-dealt; five is a threshold a genuine Kampala
gathering clears easily and a synthetic one does not. The attacker cost becomes
**25 distinct funded MoMo payers** to reach L3 (5 gatherings × 5 buyers), and
Ugandan MoMo accounts are SIM-registered, so those are not free to mint. That is
the whole security value of Task 4A — it does the heavy lifting, and it does it
without depending on anything ZUKA has not shipped.

**Rejected: requiring buyers to be distinct ACROSS the counted gatherings.**
It reads as stronger anti-collusion but is actively wrong here — a venue's
regular crowd IS the same people, so it would penalise precisely the most
legitimate repeat organiser while a fraudster just rotates SIMs. Per-gathering
distinctness only.

**Observation, NOT in scope:** with N=5, one gathering clears L1 (20,000,000).
If that jump feels generous, the lever is the **ladder rungs in
`platform_money_config`**, not N — and it is a config change, not code. Flagged
for the founder; do not adjust the ladder in this plan.

### D2 — RULED: keep **`ISSUED` and `CHECKED_IN`** both counting (status list unchanged)

Do not narrow the rung predicate to `CHECKED_IN`.

Requiring proven attendance would couple the cap ladder to scanner rollout, and
the scanner client slices 3–5 are unbuilt. An honest organiser who never deploys
a scanner would never ratchet — a false negative that punishes users for a ZUKA
feature that has not shipped. Offline check-in is also deliberately lossy
(capacity overruns tolerated over false denials, gossip advisory until S081), so
`CHECKED_IN` is not a clean signal even where scanning does happen.

The anti-fraud weight moves to D1's distinct-buyer test instead, which is
independent of scanner adoption. `REFUNDED`/`REVOKED` remain excluded, and
`clean_window_days` still gives chargebacks time to surface.

### D3 — RULED: **forbid backdating, in `create_gathering` only — no table CHECK**

Reject a past `starts_at` in the `create_gathering` RPC. Do **not** add
`CHECK (starts_at > created_at)` to `public.gathering`.

Verified live, 2026-08-10 — this is what makes the RPC guard sufficient rather
than a half-measure:

| Fact | Result |
|---|---|
| `anon` / `authenticated` / `service_role` on `public.gathering` | **INSERT, UPDATE and SELECT all false** — every write goes through a SECURITY DEFINER RPC |
| Functions writing `gathering.starts_at` or `ends_at` | **none** — dates are immutable after creation across the whole client surface |
| Client-callable functions that UPDATE `gathering` at all | `attach_gathering_poster`, `clear_gathering_poster`, `go_live`, `publish_gathering` — none touches dates |
| Existing rows violating `starts_at > created_at` | **0** |
| Test files that backdate a gathering | **43** |

So `create_gathering` is the *only* door, and guarding it closes the attack
completely. A table `CHECK` would enforce on fixture INSERTs too — breaking 43
test files to defend a path no client role can reach. It buys nothing against
the threat model and costs a large, risky rewrite.

**Consequence: Task 4B is now small.** The fixture blast radius that justified
splitting Task 4 has been measured away.

ZUKA has no retro-logging flow today, and the 60-second Go Live exists for
upcoming gatherings. If retro-logging ever becomes real, it arrives as its own
ADR with its own ladder treatment.

---

## Task 1: `amend_tier` gross floor — stop the liability under-count

**Finding:** HIGH. **Verification: PROVED BY EXECUTION** (rolled-back transaction,
2026-08-10). Sell out a 100,000 × 50 tier (potential 5,000,000, gross 5,000,000),
then `amend_tier` the price to 1 → `potential_ugx` becomes **50** and
`_platform_live_exposure_ugx()` reports **50**, while `ticket.price_ugx` still
totals 5,000,000. ZUKA fronts refunds on 5,000,000; the ceiling counts 50.

This also fires on **entirely honest behaviour** — a flash discount after sales
open does it by accident. It is not only an attack.

**Root cause:** `amend_tier`'s guards reject a negative price and a capacity below
`tickets_sold`, but nothing floors the *price* against what buyers already paid.
The chokepoint then clamps with `GREATEST(0, potential + delta)`, and a negative
delta takes no gate (correctly — a decrease cannot breach a ceiling).

**Fix:** clamp to realised gross, not to zero. Money already collected can never
stop being exposure.

- [ ] Read the LIVE bodies of `_apply_paid_exposure_delta` and `amend_tier` from
      `pg_get_functiondef`. Confirm the `GREATEST(0, …)` clamp is still where this
      plan says it is; if a sibling moved it, STOP and re-scope.
- [ ] Write the failing test FIRST in `supabase/tests/s093_exposure_caps.sql`
      (new §G): the scenario above, asserting
      `registration.potential_ugx >= gathering gross`. It MUST fail before the fix.
      Capture the failing output in the task report.
- [ ] Add helper `public._gathering_gross_ugx(p_gathering_id uuid) RETURNS BIGINT`
      — `SUM(price_ugx)` over `ticket` where `price_ugx > 0 AND ticket_type <>
      'vendor' AND status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN','REFUND_QUEUED')`.
      **This predicate already exists inline in the purchase backstop
      (`20260809120000`).** Extract it so the two cannot drift — a divergence
      between "gross for the backstop" and "gross for the floor" would be a new
      bug. Refactor the backstop to call the helper in the same migration.
- [ ] `SECURITY DEFINER`, `search_path=public`, four-grantee REVOKE, no client grant.
- [ ] In `_apply_paid_exposure_delta`, replace `GREATEST(0, potential + delta)`
      with `GREATEST(_gathering_gross_ugx(...), potential + delta)`.
- [ ] Reason about and assert two edges in the suite:
      - **Refunds lower the floor naturally.** `REFUNDED` is outside the status
        list, so a refunded ticket stops counting. Assert this.
      - **The clamp can only move potential toward truth.** It never exceeds
        gross, so it cannot manufacture a ceiling breach on a decrease path.
        Assert a decrease that stays above gross is unaffected.
- [ ] Confirm the level-3 gathering lock is already held when the clamp runs (it
      is — the chokepoint runs under it). Do NOT add another lock.
- [ ] **Teeth:** revert the clamp to `GREATEST(0, …)` in a twin and prove the new
      assertion fails. Include the failing transcript.
- [ ] Run the FULL `s093` suite plus `s018` array — the clamp touches the shared
      chokepoint, so every cap proof is in blast radius.

---

## Task 2: Revoke TRUNCATE on the two money tables

**Finding:** MED. **Verification: PROVED LIVE.** `relacl` on both new tables is
`postgres=arwdDxtm/postgres service_role=Dxtm/postgres` — `D` is TRUNCATE — and
neither table has a single trigger, while `domain_events` carries three
(`no_update`, `no_delete`, `no_truncate`).

Assume-breach: a leaked service_role key buys
`TRUNCATE gathering_exposure_registration`, which erases every frozen cap and every
registered exposure at once — `_platform_live_exposure_ugx()` returns 0, every
gathering falls back to the live ladder, ceiling wide open, no trace.

Inherited repo-wide pattern, not an S093 regression — but S093 is where the
exposure registry landed.

- [ ] `REVOKE TRUNCATE ON public.platform_money_config,
      public.gathering_exposure_registration FROM service_role;`
- [ ] Suite assertion: `has_table_privilege('service_role', …, 'TRUNCATE')` is
      false for both, and the existing grants are otherwise unchanged (do not
      accidentally strip `service_role`'s legitimate access).
- [ ] **Do NOT add a no-delete trigger yet.** Task 3 introduces the sanctioned
      release path; adding a blocking trigger first would either be reverted or
      force the release path into an awkward shape. Ordering matters here.

---

## Task 3: DRAFT/CANCELLED must not consume the ceiling — and add a release lever

**Finding:** HIGH + LOW (self-lockout). **Verification: PROVED LIVE.** The live
predicate in both `_platform_live_exposure_ugx` and the concurrency gate is
`status NOT IN ('ENDED','CLOSED')`, so **DRAFT and CANCELLED both consume**
ceiling and a concurrency slot. Exactly one function can write the registration
table (`_apply_paid_exposure_delta`), so **nothing can ever remove a
registration**, and there is no `cancel_gathering` RPC at all.

Live config: soft 30,000,000 / hard 60,000,000. Ladder L0 = 5,000,000 / 1 slot.
Twelve throwaway accounts, each creating one DRAFT gathering with a 5,000,000
paid tier, fill the hard ceiling — every legitimate organiser's first paid tier
and every paid `go_live` then RAISEs `platform_ceiling_reached`, platform-wide.
The founder's only recourse is raising the ceiling, i.e. removing the control.

The same defect harms honest users: an L0 organiser who adds a paid tier to a
December gathering and abandons it cannot run any other paid gathering until
December.

- [ ] Failing tests FIRST: (a) a DRAFT gathering with a paid tier consumes ceiling
      and a slot; (b) a CANCELLED gathering still consumes both; (c) no function
      can release either. All three must fail before the fix.
- [ ] **Consume only ticketable statuses.** Count `PUBLISHED/ACTIVE/LIVE` only;
      register lazily on transition INTO a ticketable status rather than on first
      paid delta in `DRAFT`.
      - Re-read `20260809150000`'s header first: it moved registration to the
        first positive delta deliberately, to close the "free go-live then paid
        tier mid-LIVE" hole. **Do not reopen that hole.** The invariant to preserve
        is "any paid potential on a ticketable gathering is registered", not
        "registration happens at go_live".
- [ ] **Add `'CANCELLED'` to the excluded set in BOTH predicates in the same
      migration.** `20260809150000` is explicit that the live-exposure predicate
      and the concurrency predicate must never diverge. A suite assertion should
      pin that they match.
- [ ] **Forward horizon:** bound the live predicate so a gathering dated 2030
      cannot squat the ceiling for years (proposal: `starts_at < now() +
      interval '12 months'`). Assert a beyond-horizon gathering consumes nothing.
- [ ] **Release lever:** `public.release_gathering_exposure(p_gathering_id uuid,
      p_reason text)`, service_role-only.
      - Prefer a **soft release** (`released_at`, `released_reason` columns,
        excluded from both predicates) over `DELETE`. Keeps the audit trail, and
        lets Task 2's follow-up trigger block deletes outright.
      - Appends a `GatheringExposureReleased` domain event AFTER the state change.
      - Four-grantee REVOKE, `GRANT EXECUTE … TO service_role` only.
      - Assert `anon`/`authenticated` cannot execute it.
- [ ] Now add the no-delete/no-truncate trigger on
      `gathering_exposure_registration` deferred from Task 2, with the soft-release
      path as the only sanctioned removal.
- [ ] Full `s093` + `s018` array.

---

## Task 4: Ladder minting — require real, independent delivery

**UNBLOCKED** — D1/D2/D3 ruled above. Split into **4A / 4B / 4C**, ordered by
security value per unit of risk. 4A carries almost all the security value; 4C may
be dropped entirely on its own go/no-go without weakening 4A or 4B.

**Finding:** CRITICAL. **Verification: enablers PROVED LIVE; attack not executed.**
- Only date constraint on `gathering` is `ends_after_starts` — nothing pins
  `starts_at` to the future.
- `_issue_pending_ticket` contains **zero** occurrences of "organiser" → no
  self-purchase guard.
- `_organiser_clean_paid_event_count`'s rung predicate is `status <> 'CANCELLED'`
  AND `now() >= COALESCE(ends_at, starts_at + 24h) + clean_window_days` AND
  `EXISTS(paid non-vendor ticket in ISSUED/CHECKED_IN)` — every term except the
  ticket is organiser-supplied, and the ticket term has no distinct-buyer test.
- Live ladder: 5M → 20M → 50M → **150M at 5 clean events**.

Path: create a gathering dated 2020, publish, add a cheap paid tier, buy your own
ticket. The clean window has already elapsed, so the rung counts immediately. The
micro-payment settles to your **own** subaccount under ADR-026 Alt A, so net cost
is the PSP fee. Five iterations → a 150,000,000 UGX fronted-refund cap. Backdated
gatherings also consume neither a slot nor ceiling headroom, so the five can be
built in parallel.

---

### Task 4A: Distinct non-organiser buyers (the core fix)

**This is the task that closes the Critical.** Even with backdating left wide
open, a synthetic organiser now needs 25 distinct funded MoMo payers to reach L3.
Do this one first and do not let 4B or 4C delay it.

- [ ] Failing test FIRST in `s093` §H: a synthetic organiser with N
      self-purchased gatherings reaches a high rung. Must fail before the fix;
      capture the failing output.
- [ ] Amend `_organiser_clean_paid_event_count`'s rung predicate: the existing
      `EXISTS(paid non-vendor ticket …)` becomes a count of **≥5 distinct
      `t.owner_id`**, with `t.owner_id <> g.organiser_id` (D1).
      - Keep the status list as-is: `ISSUED`/`CHECKED_IN` (D2).
      - Keep the vendor exclusion (`ticket_type <> 'vendor'`) and `price_ugx > 0`.
      - Body-only `CREATE OR REPLACE`; derive from live `pg_proc`.
- [ ] **Size the fixture work before writing it.** `s093` §B builds clean events
      for ladder tests and will need 5 distinct buyers per gathering instead of
      one. That is contained to `s093`, but confirm no other suite depends on
      `_organiser_clean_paid_event_count` returning a nonzero count
      (`grep -rl clean_paid_event supabase/tests/`).
- [ ] Assert the organiser's own purchase does NOT count toward the five — the
      self-dealing case must be explicitly pinned, not implied.
- [ ] Assert a gathering with 4 distinct buyers does NOT clear the rung
      (boundary), and 5 does.
- [ ] **Teeth:** drop the `<> g.organiser_id` term and prove the self-dealing
      assertion fails; separately drop the distinct-count threshold and prove the
      boundary assertion fails. **Two teeth runs, not one.**
- [ ] Full `s093` + `s018` array.

---

### Task 4B: Reject backdated gatherings at `create_gathering`

Small, because D3 measured the blast radius away. **No table CHECK** — see the
ruling. One RPC, one guard, no fixture changes expected.

- [ ] Failing test FIRST: `create_gathering` with a past `starts_at` succeeds
      today. Must fail before the fix.
- [ ] Add the guard to `create_gathering`: reject `p_starts_at <= now()`.
      Body-only `CREATE OR REPLACE` from live `pg_proc`.
      - Pick the error string deliberately and document it; it is client-facing
        contract the Flutter create form will surface.
      - Allow a small grace (proposal: reject only `p_starts_at < now() -
        interval '1 hour'`) so a slow form submission or client clock skew on a
        2GB Android does not reject a legitimate "starting now" gathering. **The
        60-second Go Live proof must not regress** — verify it does not.
- [ ] Confirm the claim this ruling rests on still holds at implementation time,
      because it is the entire justification for skipping the CHECK:
      `has_table_privilege` INSERT/UPDATE false for anon/authenticated/service_role
      on `public.gathering`, and no function writes `starts_at`/`ends_at`. If a
      sibling session has added either, **STOP and re-open D3.**
- [ ] **Teeth:** revert the guard and prove the assertion fails.
- [ ] Full `s093` + `s018` array (the 60-second Go Live path is in blast radius).

---

### Task 4C: Event-store-derived delivery — CONDITIONAL, go/no-go first

Strictly optional hardening. 4A already makes minting expensive; this makes the
"delivered" signal independent of organiser-supplied timestamps entirely.

- [ ] **Go/no-go survey FIRST, before any code.** Does a `GatheringWentLive`
      domain event exist for every gathering that has ever sold a paid ticket?
      Check live, and check what the test fixtures create — most seed `status`
      directly rather than calling `go_live`, so the event may simply not exist
      for them.
- [ ] **If the survey shows the event is not reliably present: STOP and drop 4C.**
      Record the finding and move to Task 5. Do not backfill the event store to
      make a hardening task possible — it is append-only, and manufacturing
      history to satisfy a test is worse than the risk 4C closes.
- [ ] If it IS reliably present: require a `GatheringWentLive` event and
      `ends_at > that event's recorded_at`, so the completion proxy is anchored to
      a fact ZUKA recorded rather than a date the organiser chose.
- [ ] **Teeth:** revert and prove failure.
- [ ] Full `s093` + `s018` array.

---

### Task 4 — shared closing checks

- [ ] Re-verify `_organiser_receivable_outstanding_ugx` still truthfully returns 0
      and that none of 4A/4B/4C accidentally activates gate 2.
- [ ] Confirm the ladder is still pure arithmetic over delivered events — no
      score, no prediction, nothing client-readable that ranks an organiser
      (DRL-1, trust-state non-exposure).

---

## Task 5: Message hygiene + config-actor integrity

Three small findings, one migration.

- [ ] **LOW — strip the rung from organiser-facing RAISEs.** Four sites in
      `20260809150000` print `(clean events: %)`. The cap must stay (an organiser
      who cannot see it cannot act on it), but the clean-event count is a free
      progress meter for Task 4's attacker ("2 more fakes to L3"). Remove the count
      from all four; keep the cap.
      - **Verification note:** this is NOT a trust-state RLS breach. The count is
        arithmetic over the organiser's own delivered events. Do not re-file it as
        a constitutional violation.
- [ ] **LOW — validate the ladder JSONB shape** in `set_platform_money_config`:
      every rung has integer `clean_events`, `cap_ugx`, `max_concurrent`; at least
      one rung at `clean_events = 0`; monotonic in `clean_events`. Nothing validates
      shape today, and a malformed rung makes `_organiser_cap` RAISE a message
      carrying another party's cap/concurrency/clean-events at a **stranger's failed
      checkout** (reachable because the unregistered branch calls `_organiser_cap`
      inside `initiate_ticket_purchase`, which `authenticated` may execute).
- [ ] Then strip the figures from `_organiser_cap`'s RAISE and log them instead.
- [ ] **MED — `set_platform_money_config(p_actor …)` writes an unvalidated
      caller-supplied actor** into the `PlatformMoneyConfigChanged` audit event.
      The only constraint is the `recorded_by` FK, so the money lever's audit
      record can name any innocent Person. Resolve the actor server-side from
      `auth.uid()` where possible; for a machine caller, drop `p_actor` and write
      `NULL` with `metadata.source = 'rpc:set_platform_money_config'` plus the JWT
      role claim — the posture `_exposure_soft_line_sweep` already uses correctly.
      - Dropping a parameter is a **signature change** → grant/teeth blast radius.
        If `p_actor` must go, do the full drop-and-recreate carefully and re-assert
        the exact grant set; otherwise keep the parameter and cross-check it.

---

## Task 6: Verification sweep + bookkeeping

- [ ] Full `supabase/tests/s018_concurrency/run_all.sh` — expect **20/20**.
      Run it directly, not piped, or the exit code is swallowed by the pipe.
- [ ] Full `s093`, `s062`, and the ADR-039 client-contract baseline.
- [ ] A genuine clean apply: `supabase stop --no-backup` then
      `supabase start --ignore-health-check` rebuilds from zero containers and
      applies every migration on a fresh volume. This works on this host as of
      2026-08-10 and is the only grant-truth oracle.
- [ ] Re-run `zuka-security` over THIS plan's diff. The pass must come back with
      the economic findings closed and no new privilege/RLS regressions.
- [ ] Session record in `docs/sessions/archive/`, row in `docs/sessions/_INDEX.md`
      before the `<!-- ZUKA-BUILD-ROWS-END` marker.
- [ ] Update the spec (`2026-08-08-exposure-capped-direct-settlement-design.md`)
      §4 and §7 to match the new ladder semantics and the release lever.

---

## Out of scope — separate sessions

- **Flutterwave webhook signature verification.** Task 4's entire cost floor is
  "requires a real payment", which rests on signature verification in an Edge
  Function outside this diff. If that verification is weak, minting the ladder is
  free rather than cheap. **This deserves its own security pass and may raise
  Task 4's severity.**
- **Hosted staging ACL re-confirmation.** Everything verified here is local.
  Grants can drift between environments; re-confirm the four-grantee ACLs on
  `zuka-staging` before paid rails.
- **Flutter client.** Whether the sanitised `organiser_cap_exceeded` string is
  surfaced verbatim, and whether the client re-derives cap figures.
- **`paidTicketingEnabled`.** Stays `const false`. This plan does not flip it.

---

## Standing gates (unchanged by this plan)

- Wallet frozen (NPS Act 2020). Vendor money vendor-direct. ZUKA is not an aggregator.
- ADR-026 Alt A only; Alt B (collect-then-payout) remains REJECTED as custody.
- Trust-state non-exposure is an RLS invariant; the ladder is arithmetic, never a score.
- DRL-1: no predictions, no trust scoring.
- Counsel gates from spec §12 remain open and are not discharged here.
