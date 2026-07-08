---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R008"
date:           "2026-07-03"
slug:           "review-of-S008"
parent_session: "S008"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  false
touches_trust_or_identity: false
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S008"
requested_target: "S008"          # debt-queue head after R007 closed S007
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R008** · target **S008**
### discovery-tiers-geo (create_tier + proximity feed) · reviewed 2026-07-03

Two-pass. This is a cleaner session than S004–S007 — the audit is mostly
positives plus two carry-forward patterns; no new HIGH.

---

## Executive verdict

**PASS** · Constitutional conformance: **PASS** · Confidence: **CONFIRMED**.

S008 is disciplined, DRL-aware work. `create_tier` has correct grant hygiene
(`REVOKE … FROM PUBLIC, anon; GRANT authenticated`), is `auth.uid()`-bound with an
ownership guard, and enforces the 8-tier cap under a `FOR UPDATE` gathering lock so a
concurrent create can't race past it. `discovery_feed_nearby` **correctly fixes and
documents the trap-#4 RETURNS TABLE ambiguity** (wrapping the union in a `feed`
subquery so `feed.section` in the final `ORDER BY CASE` resolves to the output column,
not the implicit OUT-param — the founder-caught gotcha, now a saved memory), pins
`SET search_path = public, extensions` for PostGIS with an explanatory note, and
implements a genuinely thoughtful server-side radius auto-widen (5km→10km→city-wide)
that suits Uganda's sparse venue density. Most notably, it holds the **DRL line
explicitly**: a 2-signal proximity+freshness rank (Vol 15 Ch11, DRL 1-2 permitted) with
a written refusal to add taste/social-graph relevance (DRL 3+) or a quality/verified
dimension — three-axis readiness respected on purpose, not by accident. Verified against
`77aecb5`; the min-price subquery is index-backed (`gathering_tier_gathering_active_idx`).

The two findings are both **carry-forward patterns**, not new defects: the anon feed's
unbounded result size (R004-F4, now third instance) and the NOTICE-only test (R005-F1).

**The one thing to do next:** clamp the anon feed result sizes (`p_limit_n` + the
whole-section returns) — a standing "bounded anon reads" rule, since this is the third
feed to ship unbounded (F1).

---

## Findings register (most-severe first)

### F1 · MEDIUM · lens C/I · CONFIRMED (carries R004-F4, 3rd instance) — anon feeds return unbounded result sets
- **Evidence:** `discovery_feed_nearby(p_lat, p_lng, p_limit_n INT DEFAULT 20)` is
  `GRANT … TO anon` and applies `p_limit_n` **with no clamp** to the `ranked` section;
  the `live_now` and `digital_only` sections have **no limit at all** (returned whole,
  by design). The original `discovery_feed` limit (R004-F4) was likewise never clamped.
  `git grep` finds no `LEAST(p_limit_n, …)` anywhere.
- **Failure scenario:** an `anon` caller passes `p_limit_n = 2147483647` for a large
  `ranked` pull; independently, as discoverable gatherings grow, the *unlimited*
  `live_now`/`digital_only` sections balloon — both directly against the function's own
  "≤3s on 3G / 2GB-RAM Android" Africa-first goal. Low impact at MVP density, grows with scale.
- **Fix:** `LIMIT LEAST(GREATEST(p_limit_n,1), 100)` on `ranked`; cap `live_now`/`digital_only`
  (e.g. 50 each) with an ordered tiebreak. Adopt a standing **"all anon-reachable reads
  are bounded"** rule (this is the 3rd feed to miss it — R004-F4, discovery_feed, now nearby).
- **needs-ADR?** No.

### F2 · MEDIUM · lens F · CONFIRMED (carries R005-F1) — s008 test is NOTICE-only
- **Evidence:** `s008_discovery_tiers_geo.sql` — **0** `RAISE EXCEPTION`, 34 `[FAIL]`
  notices (HEAD). The NOTICE-only pattern is now confirmed across s005/s006/s008 (s007 = 1);
  s007 was the lone partial exception.
- **Nuance worth recording:** S008's own section-ordering bug and the RETURNS-TABLE gotcha
  were caught by **founder self-review**, *not* by the test — which is precisely the point
  of F2: a NOTICE-only suite can't fail on a regression, so it leans on a human eye. That
  worked this time; it won't scale.
- **Fix:** the shared hard-fail `_assert` include (carried from R005 lens H).
- **needs-ADR?** No.

### F3 · ADVISORY · positive — what S008 did notably well
- **Trap-#4 fixed & documented** — the `feed`-subquery wrap resolves the OUT-param /
  output-column ambiguity; the fix reasoning is in the migration header and a memory.
- **DRL discipline, explicit** — 2-signal rank only; written refusals to add DRL-3
  relevance or an is_verified dimension. Deliberate non-implementations (fairness-of-exposure
  Vol 15 Ch7) named with their activation triggers rather than silently omitted.
- **Africa-first geo** — server-side radius auto-widen (no client round-trips) tuned for
  sparse venue density; bounded-decay freshness clamped to [0,1] (no negative/oversized scores).
- **Grant hygiene + concurrency** — `create_tier` `REVOKE FROM PUBLIC`, `FOR UPDATE`-locked
  8-tier cap; search_path correctly includes `extensions` for PostGIS (with the *why*).

### F4 · ADVISORY · RECURRING — AI `Co-Authored-By` trailer (R001-F4). Cited, not re-litigated.

---

## Prompt-hardening (lens G)

Archive is a session record. The standing template line this reinforces: **"every
`anon`-reachable read must bound its result set (row cap + section caps); state the cap
in the DoD."** Pairs with the money-flow line (R007) and the anon-endpoint threat-model
line (R006) as the emerging "anon surface" DoD block.

## Tooling / agent / skill / framework optimization (lens H)

- **`zuka-reviewer` PASS with 2 non-blocking flags** — appropriate for this session; the
  substantive catches (section-ordering, trap-#4) came from **founder self-review**, which
  is a strength but also shows the automated gate (NOTICE-only test) wasn't the safety net.
- **Ranked:** (1) shared hard-fail test include (carried); (2) a reusable "bounded anon
  read" lint/checklist item; (3) nothing else — this session was clean.

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now:** F1 (clamp anon feeds), F2 (hard-fail s008 test).
**Innovate-when-ready (DRL/scale-gated, already designed-dormant by S008):**
- **Fairness-of-exposure** (Vol 15 Ch7) — trigger ≥20 concurrent discoverable gatherings
  / ≥10 organisers; correctly parked with its trigger, not built. Good staging.
- **DRL-3 relevance** (taste/social-graph) — explicitly out of bounds now; the 2-signal
  model is the DRL-1/2 surface it grows from later.

## Durable docs authored
**None new.** All findings are code fixes or already-documented dormant features. Declined
per the low-value-doc guardrail.

## ADRs this implies
- (Carried) ADR-024, ADR-025, ADR-026. None new.

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **PASS (exemplary DRL)** — 2-signal rank stays within DRL-1/2; refuses DRL-3; ADR-015 event on tier create; forward-only. |
| B · Correctness & logic | **PASS** — trap-#4 resolved; radius widen + score math sound; FOR UPDATE cap. |
| C · Security & data-trust | **PASS w/ F1** — create_tier grant hygiene correct; only gap is unbounded anon reads. |
| D · Architecture & stack fit | **PASS** — PostGIS via extensions schema, GIST-backed ST_DWithin, index-backed min-price subquery. |
| E · Scope & readiness | **PASS** — dormant features named with triggers; no scope creep. |
| F · Testing & verification | **CONCERNS** — F2 NOTICE-only (bug caught by human, not test). |
| G · Prompt quality | **N/A→note** — bounded-anon-read DoD line proposed. |
| H · Tooling/agent/framework | **MINOR** — clean session; carried recommendations. |
| I · Reality & Africa-first | **PASS w/ F1** — sparse-density radius widen is excellent; unbounded sections are the one 3G risk. |
| J · Innovation & forward advice | **DONE** — fairness + DRL-3 staged. |

## Review-debt reconciliation

- S008 **was** the head of the debt queue after R007 closed S007. No waiver used.
- **Remaining debt, oldest-first:** S009, S010, S011 — then S012.
- **Carry-forward for R009+:** (a) unbounded anon reads (R004-F4 → now discovery_feed +
  discovery_feed_nearby); (b) NOTICE-only tests (s005/s006/s008 = 0, s007 = 1); (c) the
  bigger open items — R007-F1 (ADR-026 settlement), R006-F1 (scanner PIN), R004-F3 (DRAFT visibility).

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F4): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening — bounded-anon-read DoD line proposed.
- [x] Tooling optimization report (lens H).
- [x] Innovation register, DRL-tagged.
- [x] Durable docs — assessed; none warranted.
- [x] ADRs implied — none new; carried.
- [x] Coverage statement (A–J), two-pass.
- [x] Review-debt reconciliation + carry-forwards for R009.
- [x] RESUME STATE — n/a (single sitting).

---

*R008 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Two-pass complete; every finding anchors to a sha or `file:line`.*
