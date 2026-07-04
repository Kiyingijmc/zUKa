---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S014"
date:          "2026-07-04"
slug:          "discovery-feed-anon-caps"
parent_session: "S013"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "discovery"          # anon read surface (event_discovery)
touches_money: false
touches_trust_or_identity: false    # public discovery data only; no trust/identity path
drl_impact:    "none"               # bounding an existing read; no new intelligence
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S014 · 2026-07-04 · "discovery-feed-anon-caps"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S013**.
>
> **Target selection (founder may redirect before running):** S013's parent chose
> this from three queued candidates — (a) **this** anon discovery-feed caps
> (R004-F4/R008-F1, a security consequence that worsens with traffic, a *fresh*
> surface after two scanner sessions), (b) **Vendor Session B** (now unblocked —
> the PIN surface it waited on is locked as of S013; it re-touches `check_in_ticket`),
> (c) the **`tx_ref` payments index** (R007-F2). If you'd rather run B or the index,
> say so and I'll swap this prompt — it is not yet executed.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines (esp. **zero-login
   discovery is a sacred MVP proof** — this task must not regress it).
2. `CLAUDE.md` — the operating contract (locked stack, routing table, WSL2 watch-out).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — then open
   **Vol 15** (Discovery & the Attention Economy). Do not work from memory of it.
4. `docs/architecture/ADR-021.md` — the discovery-feed **is** the one cacheable
   RPC (Rule 1); a row cap complements (does not replace) that cache and must not
   touch the check-in NO-CACHE rule.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard preflight and **report a pass/fail table** (real project repo at
its root, NOT `migmatNails/zukabible`; arsenal global; the nine `.claude/agents/`
present; `docs/sessions/_INDEX.md` present). If ANY check fails, STOP, show the
fix, and wait.

Then establish **task-specific ground truth** before touching anything:
```bash
# The two anon discovery RPCs + their current (unbounded) limit posture:
grep -nE 'FUNCTION public\.discovery_feed|p_limit_n|LIMIT|GRANT|section' \
  supabase/migrations/20260701090001_fn_discovery_feed_tier_pricing.sql \
  supabase/migrations/20260701090002_fn_discovery_feed_nearby.sql
# Confirm which discovery_feed definition is live (two exist; latest wins):
grep -rln 'FUNCTION public.discovery_feed' supabase/migrations/
# The clamp idiom already in the codebase (reuse it, don't invent one):
grep -nE 'GREATEST\(1, LEAST|LEAST\(.*, ?[0-9]+\)' supabase/migrations/*.sql | head
```
Report the preflight table + a one-paragraph ground-truth summary: the current
default and **maximum** each `p_limit_n` allows, and whether the
`discovery_feed_nearby` `live_now` / `digital_only` sections are limited at all.
Only on all-pass (or my explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Bound the anon discovery feeds — a server-side row cap on
`p_limit_n` and per-section caps on `discovery_feed_nearby`.

**Why it matters / what it unblocks:** `discovery_feed` /
`discovery_feed_nearby` are the **highest-volume anon RPCs** (every zero-login
visitor calls one on app open) and today apply `LIMIT p_limit_n` with **no upper
bound** — an anon caller can pass `p_limit_n = 10_000_000` and pull the entire
gathering table, and `discovery_feed_nearby`'s `live_now` / `digital_only`
sections have **no limit at all**. That's a cheap DoS + full-catalogue scrape
surface that worsens with every gathering added (known-trap #7; flagged three
times — R004-F4, R008-F1 — never fixed). Closing it protects the zero-login
discovery proof at real traffic. It is the standing anon-read hardening the
§4a "anon surface is bounded" guard exists for.

**Exact scope (what "doing this task" means):**

1. **Clamp `p_limit_n` to a server-side maximum** in BOTH live anon feeds
   (`discovery_feed` and `discovery_feed_nearby`). Choose + justify a max
   (a sensible first screen is ~20–50 gatherings; pick one and defend it against
   a 2GB-Android/3G payload budget). Use the codebase's existing
   `GREATEST(1, LEAST(p_limit_n, <max>))` clamp idiom; a caller passing a huge or
   zero/negative value gets the clamped count, never the whole table.
2. **Cap the currently-unbounded sections** of `discovery_feed_nearby`
   (`live_now`, `digital_only`) with their own explicit `LIMIT` — state each cap.
   The `ranked` section already honours `p_limit_n`; keep its behaviour, just
   clamped.
3. **Forward-only** `CREATE OR REPLACE` of the two functions (new migration
   file(s); do not edit the shipped ones). Re-state the `REVOKE … / GRANT` footer
   (Supabase auto-grant trap) even though the signatures are unchanged.
4. **Hard-fail tests** (`RAISE EXCEPTION`, S010+ convention): an anon call with a
   huge `p_limit_n` returns **≤ max** rows; each `discovery_feed_nearby` section
   returns **≤ its cap**; a normal call still returns the expected first screen
   (zero-login discovery non-regression). Add them as a new `s014_*.sql`.

**Explicitly OUT of scope (do NOT touch this session):**
- **The scanner/PIN surface** (S013) — done; do not reopen.
- **`tx_ref` payments index (R007-F2)** and **Vendor Session B** — real, queued,
  different surfaces. One task.
- **Offline Phase 3/4**, **ADR-026 settlement**, **any Flutter/client work.**
- The **check-in NO-CACHE** path (ADR-021 Rule 2) — untouched; this is Rule 1.
- Ranking/relevance changes — this is a *bound*, not a re-rank.

**Relevant Bible volume(s) / ADRs:** Vol 15 (Discovery); **ADR-021** (discovery
cacheable, check-in never — do not cross the streams); known-trap #7 (unbounded
anon reads). Reviews: R004-F4, R008-F1.

> Scope discipline: one bound, one surface. If you find more (e.g. FTS input
> validation, DRAFT visibility), record it for a future session (§6) — do not
> expand.

---

## 3 · EXECUTION RULES (how to do the work)

- **Research before building.** Confirm the live `discovery_feed` definition and
  the exact section structure of `discovery_feed_nearby` before editing — there
  are two `discovery_feed` migrations; the later one wins.
- **No plan-gate required** (`touches_money=false`, `touches_trust_or_identity=false`)
  — but state the chosen caps + rationale in your first substantive message.
- **Honour the locked stack & rules:** forward-only migrations; pure Postgres; the
  clamp is read-shaping only (no new mutable state, ADR-015 untouched); zero-login
  discovery proof preserved; Africa-first payload budget is the *reason* for the cap.
- **Small, reviewable steps.** Show the clamp diff and the caps you chose.
- **Own uncertainty.** If a cap risks hiding a legitimately large "Live Now" set,
  say so and justify the number.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] **`p_limit_n` clamped** to a justified server-side max in `discovery_feed`
      AND `discovery_feed_nearby`; a huge/zero/negative value yields the clamped
      count — proven by a hard-fail test.
- [ ] **Every `discovery_feed_nearby` section is bounded** (`live_now`,
      `digital_only`, `ranked`) — each cap stated and test-enforced.
- [ ] **Zero-login discovery non-regression** — a normal anon call still returns a
      correct first screen (MVP Proof 2 intact).
- [ ] Full **S006–S013 non-regression** green + new `s014`.
- [ ] Forward-only migration(s), committed with a clear message (no AI trailer).
- [ ] No out-of-scope files modified (no scanner/payments/vendor surface).
- [ ] No locked-stack drift; no secrets; ADR-021 check-in NO-CACHE untouched.
- [ ] Vol 15 still accurate (or a discrepancy logged).

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Gates ran** — name each + verdict: `zuka-backend` (discovery build),
      `zuka-security` (anon-surface DoS/scrape), `zuka-tester` (verification). Or I
      waive each by name.
- [ ] **Tests enforce, not narrate** — every cap claim is a committed `RAISE
      EXCEPTION` test.
- [ ] **Anon surface bounded & defended** — THIS is the task: every anon-reachable
      discovery read caps its result set (row cap + per-section caps); caps stated.
- [ ] **Privileged functions locked** — the two RPCs keep correct grants
      (anon+authenticated EXECUTE is intended for discovery; re-state REVOKE/GRANT).
- [ ] **Money settles cleanly** — N/A. **No raw PII in immutable store** — N/A
      (read-only, no events emitted).

Present this checklist filled in. **Do not claim done with unchecked boxes.**
If blocked, mark the session `BLOCKED` and say precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

1. Show the completed §4 + §4a checklist.
2. Give a 4–6 line summary: what changed, the caps chosen, any caveat.
3. **Ask me to confirm conclusion explicitly.** Wait for my "confirmed"
   (or "blocked" / "more work"). Do **not** write the next-session prompt until I confirm.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

Once I confirm conclusion:
1. **Finalise this session's record.** Set `status:` to `DONE` (or `BLOCKED`),
   append the filled §4/§4a checklist + §7 hand-off into this file, and save to
   `docs/sessions/archive/S014-2026-07-04-discovery-feed-anon-caps.md`.
2. **Append to `docs/sessions/_INDEX.md`** — one build-session row.
3. **Write the next-session prompt** from `docs/sessions/_TEMPLATE.md`. Candidates
   then queued: **Vendor Session B** (unblocked since S013), the **`tx_ref` index**
   (R007-F2), **Offline Phase 3** (only when multi-gate events near), or whatever
   this session discovers. Ask which priority if genuinely ambiguous. Set
   `session_id`=S015, `parent_session`=S014, `date`=today; tight single-task scope.
4. **Refresh the pointer:** `cp` the new archive file to `docs/sessions/NEXT.md`.
5. **Commit** the session records and next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S014 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S015 — "<slug>"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything the next session must know>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*

---

## ✅ COMPLETION RECORD (appended at conclusion gate — founder confirmed 2026-07-04)

**Delivered:** one forward-only migration + a 12-assertion hard-fail suite that
bound the two zero-login anon discovery RPCs against DoS / full-catalogue scrape.

**Files:**
- `supabase/migrations/20260704110000_discovery_feed_anon_caps.sql` (new)
- `supabase/tests/s014_discovery_feed_anon_caps.sql` (new)

**Caps chosen (defended):**
- `p_limit_n` clamped to **[1, 50]** in BOTH `discovery_feed` and
  `discovery_feed_nearby` via `GREATEST(1, LEAST(COALESCE(p_limit_n, 20), 50))`.
  Default first screen stays 20 (2.5× headroom for scroll); ≤50 rows ≈ ~20KB JSON,
  inside the ≤3s-on-3G / 2GB-Android budget; 50 is 2.5× above Vol-15's ">=20
  concurrent discoverable" scale trigger. The `COALESCE` closes the explicit-`NULL`
  → `LIMIT NULL` → whole-table hole the plain `INT DEFAULT 20` missed.
- `discovery_feed_nearby.live_now` and `.digital_only` each get a fixed
  **LIMIT 50** (were previously UNBOUNDED); `ranked` clamped like the row cap.
- `p_offset_n` floored at 0 (kills the negative-offset SQL error).
- Grant footer tightened: `REVOKE ALL … FROM PUBLIC` + `GRANT EXECUTE … TO anon,
  authenticated` (auto-grant trap); anon+authenticated+service_role retain EXECUTE.

### §4 · Definition of Done — filled

- [x] **`p_limit_n` clamped** to justified max (50) in both feeds; huge→50,
      zero/negative→1, explicit-NULL→20 — hard-fail tests [1][2][3][6][11].
- [x] **Every `discovery_feed_nearby` section bounded** — live_now ≤50 [7],
      ranked ≤50 [6], digital_only ≤50 [8]; caps stated; proven vs 60 seeded rows each.
- [x] **Zero-login discovery non-regression** — default anon call returns the 20-row
      first screen; below-cap 30 honoured; nearby geo call bounded+non-empty — [5][9][10].
- [x] **Full S006–S013 non-regression green + new S014 (12/12)** — S006-S013 all pass
      (S008 exercises discovery directly). *(S004/S005 fail on pre-existing schema drift —
      `create_gathering` re-signature + `gathering.ends_at` NOT NULL, both from S011 —
      unrelated to S014 and outside the stated window; logged as the S015 candidate.)*
- [x] **Forward-only migration** — one new `CREATE OR REPLACE` file; shipped migrations untouched.
- [x] **No out-of-scope files modified** — only the new migration + new test.
- [x] **No locked-stack drift; no secrets; ADR-021 check-in NO-CACHE untouched** —
      pure Postgres/PostGIS; Rule 1 discovery path only.
- [x] **Vol 15 still accurate** — no row-limit posture stated there; no discrepancy.

### §4a · Standing surface guards

- [x] **Gates ran** — `zuka-backend`: **PASS** (CREATE OR REPLACE safe; nearby body
      preserved except the 3 intended deltas; inner ORDER-BY ambiguity cleared — bare
      alias resolves to output column, proven by the clean run). `zuka-security`:
      **PASS** (every anon return path bounded; COALESCE closes the LIMIT NULL hole; no
      Critical/High; LOW residuals below). `zuka-tester`: **PASS** (all DoD claims
      hard-fail-enforced, non-vacuous vs 60/180-row seeds, clean ROLLBACK).
- [x] **Tests enforce, not narrate** — every cap is a committed `RAISE EXCEPTION`;
      an uncapped function returns 60/180 and visibly fails.
- [x] **Anon surface bounded & defended** — THE task: row cap 50 + per-section caps 50
      on both zero-login feeds; caps stated and payload-budget-defended.
- [x] **Privileged functions locked** — REVOKE PUBLIC + explicit GRANT; PUBLIC grant
      removed; anon+authenticated+service_role retain EXECUTE (test [12]).
- [x] **Money settles cleanly** — N/A. **No raw PII in immutable store** — N/A
      (read-only; no events emitted; ADR-015 untouched).

**Gate-driven additions folded in-session:** tests [11] (nearby NULL/0/negative clamp
parity — the one spot a copy-paste divergence could hide) and [12] (service_role grant
retained after REVOKE PUBLIC) — both flagged by security+tester, now green.

### Honest residuals (real, correctly deferred — NOT blockers)

1. **Offset-based deep-pagination scrape** — the per-call caps bound payload/DoS but an
   attacker can still walk the catalogue via sequential `p_offset_n`. The complement is a
   Cloudflare per-IP/Person rate limit on `/rpc/discovery_feed*` (edge/infra, out of DB
   scope; ADR-021 is still PROPOSED / pre-production). The per-call cap is a real win —
   just not full scrape protection on its own. → backlog.
2. **S004/S005 non-regression still red** — pre-existing S011 `ends_at`/`create_gathering`
   drift, unchanged by S014, so "non-regression green" keeps its asterisk. → **S015 candidate.**

**Founder method note (same as S013):** source-of-truth verification (migration + tests
are the truth). Founder did not run the suite against a live DB and cannot independently
confirm the subagent gates fired — but the security-relevant properties (every anon return
path bounded; grants) are directly test-proven, which is the substance.

---

## 7 · HAND-OFF

```
SESSION S014 — DONE
Did:        Bounded both zero-login anon discovery RPCs — p_limit_n clamped to [1,50]
            (COALESCE closes the NULL→whole-table hole) + fixed LIMIT 50 on the
            previously-unbounded live_now/digital_only sections; grant footer tightened.
Changed:    supabase/migrations/20260704110000_discovery_feed_anon_caps.sql (new)
            supabase/tests/s014_discovery_feed_anon_caps.sql (new, 12 hard asserts)
Next:       SESSION S015 — "s004-s005-nonregression-repair"  → open docs/sessions/NEXT.md
            (founder may redirect before running to: Vendor Session B [unblocked],
             or the tx_ref payments index [R007-F2])
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: Per-call caps ≠ scrape protection — the offset/deep-pagination vector still
            needs a Cloudflare edge rate-limit on /rpc/discovery_feed* (out of scope here).
            Caps are uniform 50; if real payloads push the 3G budget, tightening the
            section caps is a trivial forward migration. R014 (review of S014) owed.
```
