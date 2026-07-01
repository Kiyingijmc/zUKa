---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S008"
date:          "2026-07-01"
slug:          "discovery-tiers-geo"
parent_session: "S007"
status:        "PLANNED"
task_domain:   "ticketing"
touches_money: false
touches_trust_or_identity: false
drl_impact:    "DRL-0"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S008 · 2026-07-01 · "discovery-tiers-geo"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S007**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/bible-v4/14_Ticketing_Commerce.md` — Ch2 (tiers), Ch15
   (domain events) for the tier-creation and pricing model.
5. `docs/architecture/bible-v4/15_*` (Discovery volume — check the master
   index for the exact filename) for the discovery feed's FTS/geo model.
6. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — confirm the
   PostGIS proximity-query approach before writing anything.

Read `docs/sessions/archive/S007-2026-06-30-payments-flutterwave.md` for the
watch-outs — especially the `current_user`-inside-`SECURITY DEFINER` trap, the
domain-event-rollback trap, the anon column-level-grant fix on `gathering`,
and the deferred `ticket_type` crosswalk on `gathering_tier`.

**Before any code, check whether ADR-021 (drafted in the S007 archive — Flutterwave
v3 pinning + Edge Function split) has been formally registered in
`docs/architecture/canonical-volumes/ZUKA_Architecture_Decision_Record_Registry.md`
yet.** If not, that's the founder's own pending action item, not something to chase
or block on — just note it's still pending in this session's preflight report.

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
> **WSL2 watch-out (S002–S007):** `supabase start` requires
> `--ignore-health-check` and `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go`.
> `supabase status` does NOT take `--ignore-health-check` (only `start` does).
> Apply migrations via psql directly — `supabase db push`/`diff` are not
> reliably usable on this machine.

Verify S007 is applied:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT routine_name FROM information_schema.routines WHERE routine_schema='public' ORDER BY routine_name;"
# Expected includes: initiate_ticket_purchase, confirm_ticket_payment (S007 additions)

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT relname FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind='r' ORDER BY relname;"
# Expected includes: gathering_tier (S007 addition)
```

### 1c · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S007-2026-06-30-payments-flutterwave.md \
  && echo "sessions OK"
```

Report the preflight table. Only on all-pass (or founder's explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Gathering tier admin + discovery enhancements — `create_tier` RPC
so organisers can set up ticket pricing, update `discovery_feed` to return tier
pricing alongside gathering data, and add PostGIS proximity sort to the feed.

**Why it matters / what it unblocks:** S007 built the payment flow against
`gathering_tier`, but the only way to create a tier right now is a direct admin
SQL insert — there is no organiser-facing RPC. The 3-tap checkout UI needs tier
pricing surfaced through discovery, and the City Pulse map needs proximity-sorted
results. This session unblocks both the organiser dashboard's pricing setup and
the frontend's ability to show real prices and distance before a buyer taps
"Get Tickets."

**Exact scope (what "doing this task" means):**
1. **`create_tier` RPC** — `supabase/migrations/<ts>_fn_create_tier.sql`
   - Signature: `create_tier(p_gathering_id UUID, p_tier_name TEXT, p_price_ugx BIGINT, p_capacity INT) RETURNS UUID`
   - Auth-bound (organiser of the gathering only, same auth.uid()→person pattern
     as `publish_gathering`/`go_live`/`initiate_ticket_purchase`).
   - `SECURITY DEFINER`, `SET search_path = public`, `REVOKE EXECUTE FROM PUBLIC, anon`.
   - Consider (not mandatory — judge on the day): should this add a `ticket_type`
     column to `gathering_tier` now, closing the S007-flagged tier_name→ticket_type
     heuristic gap? If so, that's a schema migration too — keep it in scope only
     if it's a clean, small addition; otherwise flag it forward again rather than
     let this session's scope balloon.
2. **`discovery_feed` update** — extend the existing SECURITY DEFINER function to
   return tier pricing (e.g. min price, or an array of active tiers) alongside
   each gathering row. Check the current `discovery_feed` migration
   (`20260630140004_fn_discovery_feed.sql`) for its column set before changing
   its return shape — this is a signature change, same `DROP FUNCTION IF EXISTS`
   discipline as S005's `fn_rpc_auth_bind.sql` used.
3. **PostGIS proximity sort** — add an optional `p_lat DOUBLE PRECISION, p_lng
   DOUBLE PRECISION` parameter to `discovery_feed` (or a new
   `discovery_feed_nearby` function — judge which is the smaller diff) that sorts
   discoverable gatherings by distance from the caller's coordinates using
   PostGIS (already enabled — S002). `venue` table location columns: check
   `20260630130001_venue.sql` for what geo columns already exist; you may need to
   add a `geography(Point, 4326)` column if none exists yet.
4. **Verification** — `supabase/tests/s008_discovery_tiers_geo.sql`:
   - `create_tier` succeeds for the organiser, fails for a non-organiser.
   - `create_tier` correctly REVOKEd from PUBLIC/anon.
   - `discovery_feed` returns tier pricing for a gathering with active tiers.
   - Proximity sort returns nearer venues first for at least 2 gatherings at
     known distances.
   - All three MVP proofs non-regression (reuse the S006/S007 pattern).

**Explicitly OUT of scope this session:**
- No changes to `initiate_ticket_purchase` / `confirm_ticket_payment` (S007,
  closed and reviewed — do not reopen unless a genuine bug is found, and if so
  flag it rather than silently patching).
- No `pg_cron` expiry sweep (separate scheduled-jobs session, per S007 watch-out).
- No rate-limiting / velocity controls (S007 watch-out, deferred).
- No live Flutterwave sandbox verification (S007 watch-out — needs a sandbox
  account, not this session's job).
- No frontend/Flutter code — this is backend-only, same as all prior sessions.
- No changes to `gathering_tier`'s RLS policies unless directly required by
  `create_tier`'s own access pattern.

**Relevant Bible volume(s) / ADRs:** Vol 14 Ch2 (tiers); the Discovery volume
(check master index for exact chapter — proximity/FTS model); ADR-016
(Supabase-first — PostGIS is already the locked geo approach, no new dependency
needed here).

> Scope discipline: if you discover the task needs work you didn't expect, do
> NOT silently expand. Finish the defined scope, and record the discovered work
> as a candidate for a future session (it goes in the next-session prompt, §6).
> One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **Research before building.** Confirm PostGIS's `ST_Distance`/`ST_DWithin`
  usage pattern against the Supabase/PostGIS docs before writing the proximity
  query — don't invent the API surface. Use `zuka-researcher` for sourced
  questions if the geo query semantics are unclear.
- This task does not `touch_money` or `touch_trust_or_identity` — no mandatory
  plan-gate, but still explain your approach before large schema changes
  (adding a geography column, changing `discovery_feed`'s return shape) and
  give the founder a chance to redirect before you write migrations.
- **Honour the locked stack** (Supabase-first; PostGIS already enabled, no new
  dependency). Any new dependency needs an ADR — propose, don't add.
- **Honour the constitutional rules:** readiness inequality (DRL-0 — no
  predictions/ranking beyond simple distance sort), append-only events
  (ADR-015 — `create_tier` should still emit a domain event, e.g.
  `GatheringTierCreated`, even though it's not in Vol 14 Ch15's registry yet —
  flag as advisory, same non-blocking pattern as S005/S006/S007), forward-only
  migrations, the three MVP proofs, Africa-first (PostGIS queries must stay
  cheap enough for a 2GB-RAM Android on 3G — don't return unbounded result sets).
- **S005/S006/S007 lesson:** any new `SECURITY DEFINER` function needs
  `REVOKE EXECUTE FROM PUBLIC, anon` explicitly (Supabase auto-grants EXECUTE).
- **S007 lesson:** inside `SECURITY DEFINER`, `current_user` is the function
  owner, never the caller — use `auth.uid()` for identity and
  `current_setting('request.jwt.claim.role', true)` if a role check is ever
  needed.
- **S007 lesson:** never `INSERT` a domain event and then `RAISE EXCEPTION` in
  the same transaction — the event is rolled back with it. If a failure path
  needs a durable event, don't raise; signal via the return value instead.
- **Small, reviewable steps.** Use `zuka-reviewer` to audit the `discovery_feed`
  signature change against ADR compliance; `zuka-tester` to write and run the
  verification script.
- **Own uncertainty.** If the PostGIS distance-query approach or the
  `discovery_feed` return-shape change is ambiguous, say so and ask rather than
  guessing.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] `create_tier` RPC — organiser-only, server-validated, REVOKEd from PUBLIC/anon.
- [ ] `discovery_feed` (or a new function) returns tier pricing alongside gathering data.
- [ ] Proximity sort works — nearer venues rank first for a known-distance test pair.
- [ ] Verification suite passes (`s008_discovery_tiers_geo.sql`).
- [ ] All three MVP proofs still pass (non-regression).
- [ ] Code/docs changed are committed with a clear message (forward-only).
- [ ] No out-of-scope files modified (S007's payment RPCs untouched unless a real bug is found and flagged).
- [ ] No locked-stack drift introduced; no secrets committed.
- [ ] Relevant Bible volume still accurate (or a discrepancy is logged as advisory).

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

1. Set this file's `status:` to `DONE` (or `BLOCKED`); save at
   `docs/sessions/archive/S008-2026-07-01-discovery-tiers-geo.md`.
2. Append the S008 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S009**, choosing the next
   task from discovered work (candidates: `pg_cron` expiry sweep for abandoned
   `PAYMENT_PENDING` tickets; ADR-021 formal registration follow-through;
   rate-limiting on purchase initiation; or ask the founder which priority if
   genuinely ambiguous).
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S008 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S009 — "<slug>" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S009 must know>
```

Then stop. Do not begin S009 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
