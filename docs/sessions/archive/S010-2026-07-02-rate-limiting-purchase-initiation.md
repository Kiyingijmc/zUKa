---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S010"
date:          "2026-07-02"
slug:          "rate-limiting-purchase-initiation"
parent_session: "S009"
status:        "PLANNED"
task_domain:   "ticketing"
touches_money: true
touches_trust_or_identity: false
drl_impact:    "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S010 · 2026-07-02 · "rate-limiting-purchase-initiation"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S009**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/bible-v4/14_Ticketing_Commerce.md` — Ch10 (the Five
   Commerce Integrity Rules), Ch15 (domain events — you will edit this
   chapter's registry as part of this session's scope, see §2).
5. `docs/architecture/bible-v4/11_Trust_OS_AntiFraud.md` — skim for any
   existing velocity/anti-abuse pattern language before inventing your own;
   this task is adjacent to but NOT part of Trust OS (no trust_profile
   writes, no DRL/CRL implications — confirm this reading doesn't change
   that before you start).
6. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — §3 (Speed &
   Caching) explicitly names the intended pattern: "Rate-limit counters &
   velocity windows: Postgres rows + a pg_cron sweep... Sorted-set-style
   velocity windows... are expressible as windowed SQL over the append-only
   event table." Confirm this Supabase-native approach before writing
   anything — do NOT reach for Redis/Cloudflare edge rules as the primary
   mechanism (Cloudflare rate limiting is dashboard/infra config, not a code
   change this session can make or verify; if you believe it's still worth a
   defense-in-depth mention, flag it as a non-blocking advisory, not part of
   this session's deliverable).

Read `docs/sessions/archive/S007-2026-06-30-payments-flutterwave.md` (the
original zuka-security finding this session closes: "No rate-limiting on
purchase-initiation... Infra-level, not built this session") and
`docs/sessions/archive/S009-2026-07-02-payment-expiry-sweep.md` (the sweep
this task's velocity window must coexist with — a buyer who gets
rate-limited is not the same as a buyer whose reservation expired; don't
conflate the two mechanisms or their events).

**This task `touches_money: true`** — per CLAUDE.md, state your plan (exact
rate-limit key, threshold, window, and how it interacts with
`initiate_ticket_purchase`'s existing capacity-reservation logic) and wait
for the founder's go-ahead before writing any migration.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words, so we both know context is live. Then proceed to PREFLIGHT.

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
> **WSL2 watch-out (S002–S009):** `supabase start` requires
> `--ignore-health-check` and `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go`.
> `supabase status` does NOT take `--ignore-health-check` (only `start` does).
> Apply migrations via psql directly — `supabase db push`/`diff` are not
> reliably usable on this machine.

Verify S009 is applied:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT routine_name FROM information_schema.routines WHERE routine_schema='public' ORDER BY routine_name;"
# Expected includes: expire_pending_tickets (S009 addition)

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT jobid, jobname, schedule, active FROM cron.job;"
# Expected: expire-pending-tickets, */5 * * * *, active=true
```

### 1c · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S009-2026-07-02-payment-expiry-sweep.md \
  && echo "sessions OK"
```

Report the preflight table. Only on all-pass (or founder's explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Rate-limiting / velocity controls on `initiate_ticket_purchase`
and the `initiate-flutterwave-payment` Edge Function, PLUS a small same-commit
Vol 14 Ch15 registry fold-in.

**Why it matters / what it unblocks:** Flagged by `zuka-security` in S007 as a
MEDIUM finding and deferred through both S007 and S008. Founder's own
prioritization (2026-07-02): of the open backlog items, this is "the only
candidate with a real security consequence that gets worse with time — do it
now before the app exists and traffic is real." Without it, a single
authenticated Person can flood `initiate_ticket_purchase` calls against a
popular tier, exhausting `gathering_tier.tickets_sold` capacity against real
buyers (a reservation-flood denial-of-inventory attack) — a real abuse
surface once any real user traffic exists, not a theoretical one.

**Exact scope (what "doing this task" means):**
1. **Velocity check design decision (plan-gate this explicitly):** the
   Infrastructure Guide's own suggested pattern is "windowed SQL over the
   append-only event table" — i.e. count recent `PaymentIntentCreated` events
   for the calling Person within a rolling window, inside
   `initiate_ticket_purchase` itself (or a small helper function it calls),
   and reject over-threshold callers with a clear, distinct error
   (`ERRCODE`) the buyer-facing client can render sensibly (not a generic
   500). Decide and state: the key (per-Person via `auth.uid()`-bound
   `person_id` — matches every other RPC's auth pattern in this codebase),
   the window (e.g. N minutes), and the threshold (e.g. N calls per window).
   Do not invent these numbers silently — propose them, they're a business
   decision as much as a technical one.
2. **Apply the check to `initiate_ticket_purchase`** (`SECURITY DEFINER`,
   already `auth.uid()`-bound per S007) — the primary abuse surface, and the
   one place a Postgres-native windowed-SQL check can run atomically with the
   existing capacity-reservation logic in the same transaction.
3. **Consider the `initiate-flutterwave-payment` Edge Function** (S007) —
   it's already scoped to the caller's own ticket, narrowing its abuse
   surface relative to `initiate_ticket_purchase`, but S007's original
   finding named it explicitly. Decide whether it needs its own check or
   whether gating `initiate_ticket_purchase` alone is sufficient (since a
   ticket must exist via that RPC before this Edge Function has anything to
   act on) — document the reasoning either way, don't silently skip it.
4. **Same-commit fold-in (founder-directed, do NOT split into its own
   session):** register `PaymentIntentFailed` (S007 — aggregate_type
   `Ticket`, same family as `PaymentIntentCreated`/`PaymentIntentVerified`/
   `PaymentIntentExpired`, all already registered) and `ScannerSessionCreated`
   (S006 — authority Vol 14 Ch6, same volume) in Vol 14 Ch15's Master Event
   Registry list. Same pattern as commit `d6f4cc8`. This is a ~2-line docs
   diff — do it in the same commit as this session's migration, not a
   separate follow-up.
5. **Verification** — new test file `supabase/tests/s010_rate_limiting.sql`:
   - Nth call within the window from the same Person is rejected with the
     distinct rate-limit error/ERRCODE (not a generic exception).
   - Calls under the threshold succeed normally (no false-positive blocking
     of a legitimate low-volume buyer).
   - The limit resets once the window elapses (or is provably per-window, not
     a permanent lockout) — this may require manipulating recorded event
     timestamps the same way S009 backdated `ticket.created_at`, since a real
     wall-clock wait inside a test is not acceptable.
   - Different Persons are counted independently (Person A being rate-limited
     does not block Person B).
   - `PaymentIntentFailed` and `ScannerSessionCreated` actually appear in Vol
     14 Ch15's registry list after this session (a grep/read-back check, not
     assumed).
   - All prior suites (S006/S007/S008/S009) non-regression.

**Explicitly OUT of scope this session:**
- Cloudflare edge-level rate limiting / dashboard config — infra-only, not a
  DB code change; mention as non-blocking advisory only if relevant.
- `ticket_type` crosswalk column on `gathering_tier` — founder-deferred
  2026-07-02 to the vendor marketplace build ("wait until the vendor build
  touches `initiate_ticket_purchase` anyway, at which point it's a natural
  same-session fix"). Per `docs/concepts/DESIGN_Vendor_Marketplace.md` §7,
  that's Session D (`register_vendor_credential()` wraps
  `initiate_ticket_purchase()`), not necessarily S011 itself if S011 turns
  out to be the earlier Prerequisite/Session A. Do not build it here.
- Any vendor-marketplace implementation work (that's S011's job — see §6 for
  the confirmed design doc and its Implementation Sequence).
- Verifying Flutterwave webhook field names against a live sandbox (S007
  watch-out, still blocked on sandbox account access).
- ADR-021 formal registration (founder's own pending action item).
- The residual "late webhook after sweep already expired the ticket" case
  from S009:
  > Late Flutterwave webhook arriving after expire_pending_tickets() has
  > already transitioned a ticket to EXPIRED hits confirm_ticket_payment's
  > fail-loud exception — correct per dead-defensive doctrine; resolution
  > requires human review of domain_events (ADR-014). Do not automate in
  > S010.

**Relevant Bible volume(s) / ADRs:** Vol 14 Ch10 (Commerce Integrity Rules),
Ch15 (domain events — you are editing this chapter); Vol 11 (Trust OS/
AntiFraud — read for context, this task does not write to `trust_profile`);
ADR-015 (append-only Event Store — any velocity check reading
`domain_events` is a read-only consumer, never mutates history); ADR-016
(Supabase-first — Postgres-native windowed SQL, not Redis/Cloudflare, is the
locked-stack-compliant approach per the Infrastructure Guide).

> Scope discipline: if you discover the task needs work you didn't expect, do
> NOT silently expand. Finish the defined scope, and record the discovered
> work as a candidate for a future session (it goes in the next-session
> prompt, §6). One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **Research before building.** Confirm the windowed-SQL-over-`domain_events`
  pattern is actually efficient at the relevant index before committing to it
  — check whether `domain_events` has an index that makes "count events for
  this person in the last N minutes" cheap, or whether a dedicated counter
  table (as the Infrastructure Guide also mentions: "Postgres rows + a
  pg_cron sweep") is the better-indexed choice. Don't assume; check.
- **This task `touches_money: true` — plan-gate is mandatory.** State the
  plan (key, window, threshold, which surface(s) get the check) and wait for
  the founder's go-ahead before writing any migration.
- **Honour the locked stack** (Supabase-first; no new dependency — this is
  explicitly a case where the Infrastructure Guide already tells you the
  Supabase-native answer). Any new dependency needs an ADR — propose, don't
  add.
- **Honour the constitutional rules:** append-only events (ADR-015 — a
  velocity check reads `domain_events`, never writes a correction to an
  existing row), forward-only migrations, the three MVP proofs.
- **S005/S006/S007/S008/S009 lesson:** any new `SECURITY DEFINER` function or
  modification needs an explicit grant decision re-confirmed, not assumed
  unchanged.
- **S007 lesson:** inside `SECURITY DEFINER`, `current_user` is the function
  owner, never the caller — use `auth.uid()` for identity.
- **S008 lesson:** if you introduce a `RETURNS TABLE` whose column name is
  also referenced inside a `CASE`/expression in the function body, qualify it
  through a wrapping subquery — a bare reference can be ambiguous against the
  implicit PL/pgSQL OUT-parameter of the same name.
- **S009 note (process, not technical):** S009 shipped without invoking
  `zuka-reviewer`/`zuka-security`/`zuka-tester`, despite the routing table and
  NEXT.md both naming them for money-touching ticketing work. This session
  touches money again (a rejection surface on the purchase path) — actually
  use those subagents this time, don't repeat the gap. `zuka-security`
  specifically, since this is literally closing a `zuka-security` finding.
- **Small, reviewable steps.** Use `zuka-reviewer` to audit the rate-limit
  design against ADR-015/ADR-016; `zuka-security` given this is a security
  finding closure; `zuka-tester` to write and run the verification script.
- **Own uncertainty.** If the threshold/window numbers are ambiguous, say so
  and propose reasonable defaults rather than guessing silently.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] Velocity check implemented on `initiate_ticket_purchase` (and on the
      Edge Function, or a documented reasoning for why not), key/window/
      threshold stated and founder-approved before the migration was written.
- [ ] Rejection is a distinct, client-renderable error — not a generic
      exception indistinguishable from other failures.
- [ ] Verification suite passes (`s010_rate_limiting.sql`): over-threshold
      rejected, under-threshold succeeds, window-reset provable, per-Person
      independence proven.
- [ ] `PaymentIntentFailed` + `ScannerSessionCreated` present in Vol 14 Ch15's
      Master Event Registry, same commit as the migration (read back, not
      assumed).
- [ ] All prior suites (S006/S007/S008/S009) still pass (non-regression).
- [ ] Code/docs changed are committed with a clear message (forward-only).
- [ ] No out-of-scope files modified (`ticket_type` crosswalk, vendor
      marketplace, Cloudflare config all untouched).
- [ ] No locked-stack drift introduced; no secrets committed.
- [ ] `zuka-security` review actually run this time (see §3 process note) —
      verdict recorded, not skipped.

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
   `docs/sessions/archive/S010-2026-07-02-rate-limiting-purchase-initiation.md`.
2. Append the S010 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S011**: vendor marketplace
   (founder-designated 2026-07-02). **Correction to an earlier draft of this
   prompt:** this domain is NOT undesigned — a confirmed design document
   already exists at `docs/concepts/DESIGN_Vendor_Marketplace.md` (v1.0,
   2026-07-01, "Status: CONFIRMED — founder decisions locked... ready for
   writing-plans"), predating even S008. Read it in full before scoping S011.
   Its own §7 "Implementation Sequence" lays out the build order precisely:
   ```
   PREREQUISITE (not vendor-scoped, blocking): gathering.ends_at → NOT NULL
     + grace-window field(s) (Ch 3C) — can run standalone or as Session A's
     first migration.
   SESSION A — vendor_company, vendor_team, vendor_team_member tables + RLS.
     No dependency on the ticket/scan path yet — the natural, smallest first
     vendor session.
   SESSION B — ticket.ticket_type/provenance_origin CHECK updates + extend
     check_in_ticket() with the vendor branch (depends on A, and ideally C).
   SESSION C — commission_debt_ledger + settle_commission_debt() (depends on
     A; should land before or alongside B since B reads fee_cleared).
   SESSION D — vendor_category/vendor_credential_fee/vendor_terms_* +
     register_vendor_credential() (depends on A only; parallel to B/C).
   SESSION E — menu_template/vendor_menu_item (depends on A only; parallel
     to B/C/D).
   SESSION F — vendor_feed() + vendor_status_toggle() (depends on B, D, E).
   ```
   S011 should be the Prerequisite + Session A (smallest coherent first
   step, matches this chain's one-session-one-task discipline) — but the
   design doc itself leaves open whether the prerequisite runs standalone or
   folded into Session A's first migration; that grain-size call is the
   founder's, not something to assume. Also note: the design doc records
   founder decision 3 — exact commission rates are "to be decided separately
   with zuka-growth before the build session" — confirm that's resolved (or
   confirm it doesn't block Session A specifically, since A stores no rate
   data) before treating S011 as unblocked. Do not re-run a design/brainstorm
   pass — the design is already confirmed; re-litigating it would be
   redundant, not diligent.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S010 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S011 — "<slug>" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S011 must know>
```

Then stop. Do not begin S011 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
