---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S009"
date:          "2026-07-02"
slug:          "payment-expiry-sweep"
parent_session: "S008"
status:        "PLANNED"
task_domain:   "ticketing"
touches_money: true
touches_trust_or_identity: false
drl_impact:    "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S009 · 2026-07-02 · "payment-expiry-sweep"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S008**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/bible-v4/14_Ticketing_Commerce.md` — Ch3 (ticket lifecycle
   state machine), Ch15 (domain events) for the expiry/refund-adjacent event shape.
5. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — confirm the
   `pg_cron` scheduling pattern (already enabled, S002) before writing anything.

Read `docs/sessions/archive/S007-2026-06-30-payments-flutterwave.md` (the
`gathering_tier`/`initiate_ticket_purchase`/`confirm_ticket_payment` design and
the capacity-reservation model) and
`docs/sessions/archive/S008-2026-07-01-discovery-tiers-geo.md` (the
`create_tier` 8-tier-cap counting logic, and the PL/pgSQL/PostGIS lessons) for
the watch-outs this session inherits.

**This task `touches_money: true`** — per CLAUDE.md, state your plan (affected
tables/RPCs, the exact expiry semantics, and what happens to a ticket + its
reserved capacity slot on sweep) and wait for the founder's go-ahead before
writing any migration.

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
> **WSL2 watch-out (S002–S008):** `supabase start` requires
> `--ignore-health-check` and `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go`.
> `supabase status` does NOT take `--ignore-health-check` (only `start` does).
> Apply migrations via psql directly — `supabase db push`/`diff` are not
> reliably usable on this machine. **S008 watch-out:** the local DB has been
> observed both freshly-migrated (empty) and fully-migrated depending on Docker
> container state — always verify the actual routine/table list below rather
> than assuming either state.

Verify S008 is applied:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT routine_name FROM information_schema.routines WHERE routine_schema='public' ORDER BY routine_name;"
# Expected includes: create_tier, discovery_feed_nearby (S008 additions)

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "\d public.gathering_tier"
# Expected: tickets_sold column present (S007), no ticket_type column (deliberately deferred)
```

### 1c · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S008-2026-07-01-discovery-tiers-geo.md \
  && echo "sessions OK"
```

Report the preflight table. Only on all-pass (or founder's explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** `pg_cron` expiry sweep for abandoned `PAYMENT_PENDING` tickets —
release reserved `gathering_tier` capacity and emit a durable expiry event.

**Why it matters / what it unblocks:** `initiate_ticket_purchase` (S007)
reserves a `gathering_tier.tickets_sold` capacity slot the moment a buyer
starts checkout, before payment is confirmed. If the buyer abandons checkout
and no Flutterwave webhook ever arrives (no `failed` event, no `charge.completed`),
that slot is reserved forever — a real capacity leak flagged as a known gap in
both S007 and S008's archives, deferred twice already. This session closes it.

**Exact scope (what "doing this task" means):**
1. **Expiry RPC** — `supabase/migrations/<ts>_fn_expire_pending_tickets.sql`
   - A `SECURITY DEFINER` function (e.g. `expire_pending_tickets(p_ttl_minutes INT DEFAULT 30)`)
     that finds `ticket` rows in `PAYMENT_PENDING` older than the TTL, transitions
     each to a terminal `EXPIRED` status (decide: reuse `FAILED`, or add a new
     `EXPIRED` value to the ticket status CHECK constraint — your call, document
     the reasoning), releases the corresponding `gathering_tier.tickets_sold`
     slot (mirror the release logic in `confirm_ticket_payment`'s failure branch
     from S007 for consistency), and emits a `PaymentIntentExpired` domain event
     per affected ticket (advisory in Vol 14 Ch15's registry, same non-blocking
     pattern as S005–S008's additions).
   - This function is **not** the caller-facing surface — it's meant to run on
     a schedule. Decide the right posture: `SECURITY DEFINER`, no anon/authenticated
     grant at all (only `service_role`/the cron job itself should call it) —
     apply the S005/S006/S007/S008 auto-grant-revoke lesson here too.
2. **`pg_cron` schedule** — schedule the sweep (e.g. every 5 minutes) using
   `pg_cron` (already enabled, S002, in the `pg_catalog` schema per Supabase's
   recommended convention — check `20260630120000_enable_extensions.sql` for
   the exact enablement details before scheduling).
3. **Idempotency / concurrency safety** — the sweep must be safe to run
   concurrently with `confirm_ticket_payment` for the same ticket (a webhook
   arriving in the same window the sweep fires). Row-lock appropriately; decide
   what happens if both race (the payment-confirmation path should win if it
   gets there first — a ticket that *did* get paid must never be expired).
4. **Verification** — `supabase/tests/s009_payment_expiry_sweep.sql`:
   - A `PAYMENT_PENDING` ticket older than the TTL is expired; its
     `gathering_tier.tickets_sold` slot is released (count decrements).
   - A `PAYMENT_PENDING` ticket younger than the TTL is left untouched.
   - An already-`ISSUED` or already-`FAILED` ticket is untouched (sweep only
     touches genuinely stuck `PAYMENT_PENDING` rows).
   - `PaymentIntentExpired` is actually persisted (query it back, not assumed).
   - Race scenario: simulate a `confirm_ticket_payment` call landing on a ticket
     just as/before the sweep would have expired it — the payment confirmation
     wins, the ticket ends up `ISSUED`, not expired.
   - Grant check: no anon/authenticated EXECUTE on the sweep function.
   - All three MVP proofs non-regression (reuse the S006/S007/S008 pattern).

**Also within this session, if time and scope discipline allow (per the
founder's S008 close-out instruction — do this *in addition to*, not instead
of, the sweep above; if it threatens to balloon scope, stop and flag it forward
instead):**
- Run `EXPLAIN ANALYZE` on `discovery_feed()` and `discovery_feed_nearby()`
  against a **realistic seeded volume** (≥1000 `gathering` rows, a spread of
  `venue` locations, a mix of statuses) to get a first real read on the ≤3s-on-3G
  budget (CLAUDE.md Africa-first / ADR-021-adjacent). This is a **correctness
  requirement, not a target** — S008 shipped this path entirely unverified at
  scale, tested only against small hand-seeded fixtures in a rolled-back
  transaction. You do not need to fix any problems found — report the query
  plan, the actual timing, and whether the GIST index on `venue.geo` is being
  used as expected. If it reveals a real problem, flag it for a dedicated
  follow-up session rather than trying to fix it under this session's scope.

**Explicitly OUT of scope this session:**
- No changes to `initiate_ticket_purchase`'s reservation logic itself (S007,
  closed) beyond what the sweep needs to read/release consistently with it.
- No rate-limiting / velocity controls (S007 watch-out, still deferred).
- No live Flutterwave sandbox verification (S007 watch-out — needs a sandbox
  account, not this session's job).
- No `ticket_type` crosswalk column on `gathering_tier` (S007/S008 gap,
  still deferred — needs a session explicitly scoped to touch
  `initiate_ticket_purchase`'s derivation logic).
- No frontend/Flutter code — backend-only, same as all prior sessions.
- If the optional `EXPLAIN ANALYZE` pass above surfaces a real performance
  problem, do NOT attempt to fix the query/indexing under this session's
  scope — record it as a new, dedicated future session instead.

**Relevant Bible volume(s) / ADRs:** Vol 14 Ch3 (ticket lifecycle state
machine — where does `EXPIRED` fit); Vol 14 Ch15 (domain events); ADR-014
(revocation is human — confirm an automated expiry-of-an-unpaid-reservation is
not the same category as revoking a valid ticket; document why this doesn't
violate that red line); ADR-015 (append-only Event Store); ADR-016
(Supabase-first, `pg_cron` is the locked scheduling mechanism).

> Scope discipline: if you discover the task needs work you didn't expect, do
> NOT silently expand. Finish the defined scope, and record the discovered
> work as a candidate for a future session (it goes in the next-session prompt,
> §6). One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **Research before building.** Confirm `pg_cron`'s scheduling syntax and the
  Supabase-recommended job-management pattern before writing the schedule —
  don't invent the API surface. Use `zuka-researcher` for sourced questions.
- **This task `touches_money: true` — plan-gate is mandatory.** State the plan
  (exact ticket-status semantics, race-safety approach, TTL default) and wait
  for the founder's go-ahead before writing any migration.
- **Honour the locked stack** (Supabase-first; `pg_cron` already enabled, no
  new dependency). Any new dependency needs an ADR — propose, don't add.
- **Honour the constitutional rules:** append-only events (ADR-015 —
  `PaymentIntentExpired` emitted per affected ticket, advisory in the registry
  same as S005–S008), human-only revocation (ADR-014 — confirm and document
  why an unpaid-reservation expiry isn't a "revocation" in the ADR-014 sense),
  forward-only migrations, the three MVP proofs.
- **S005/S006/S007/S008 lesson:** any new `SECURITY DEFINER` function needs an
  explicit grant decision — for this sweep function specifically, that likely
  means REVOKE from PUBLIC/anon/**authenticated** too (only the cron job /
  service_role should ever call it directly).
- **S007 lesson:** inside `SECURITY DEFINER`, `current_user` is the function
  owner, never the caller — use `auth.uid()` for identity where relevant, or
  `current_setting('request.jwt.claim.role', true)` for a role check.
- **S007 lesson:** never `INSERT` a domain event and then `RAISE EXCEPTION` in
  the same transaction — the event is rolled back with it. This sweep function
  likely has no RAISE-worthy failure path at all (it's a batch job, not a
  request-response RPC) — but if you add one, apply this lesson.
- **S008 lesson:** if this function's `RETURNS TABLE` (if it has one) includes
  a column name that also gets used inside a `CASE`/expression in the function
  body, qualify it through a wrapping subquery — a bare reference can be
  ambiguous against the implicit PL/pgSQL OUT-parameter of the same name.
- **Small, reviewable steps.** Use `zuka-reviewer` to audit the expiry
  semantics against ADR-014/ADR-015; `zuka-security` given this touches money
  (capacity release + a financial-state transition); `zuka-tester` to write
  and run the verification script, including the race scenario.
- **Own uncertainty.** If the `EXPIRED` vs. reuse-`FAILED` status decision, or
  the race-safety approach, is ambiguous, say so and ask rather than guessing.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] Expiry sweep function — releases capacity, transitions status, emits
      `PaymentIntentExpired`, correctly REVOKEd (no anon/authenticated EXECUTE).
- [ ] `pg_cron` schedule registered and confirmed running (or, if not
      confirmable in this environment, the schedule statement is committed and
      the manual-invocation path is proven instead — document which).
- [ ] Race safety proven — a payment confirmation landing concurrently with
      the sweep always results in `ISSUED`, never `EXPIRED`.
- [ ] Verification suite passes (`s009_payment_expiry_sweep.sql`).
- [ ] All three MVP proofs still pass (non-regression).
- [ ] Code/docs changed are committed with a clear message (forward-only).
- [ ] No out-of-scope files modified (S007/S008 RPCs untouched unless a real
      bug is found and flagged).
- [ ] No locked-stack drift introduced; no secrets committed.
- [ ] Relevant Bible volume still accurate (or a discrepancy is logged as advisory).
- [ ] (If attempted) `discovery_feed`/`discovery_feed_nearby` `EXPLAIN ANALYZE`
      results against realistic volume reported, whether or not a problem was found.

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
   `docs/sessions/archive/S009-2026-07-02-payment-expiry-sweep.md`.
2. Append the S009 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S010**, choosing the next
   task from discovered work (candidates: the discovery-feed performance
   follow-up if S009 didn't fully resolve it; rate-limiting on purchase
   initiation; ADR-021 formal registration follow-through; `ticket_type`
   crosswalk column; or ask the founder which priority if genuinely ambiguous).
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S009 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S010 — "<slug>" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S010 must know>
```

Then stop. Do not begin S010 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
