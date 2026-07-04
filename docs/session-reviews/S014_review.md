# ZUKA — Master Engineering Review · R014
### Review **R014** · 2026-07-04 · target = **S014** (`discovery-feed-anon-caps`)

- **Reviewer:** Master Engineering Reviewer (Opus 4.8), source-of-truth method
- **Target state:** DONE (feature commit `b5d84e6`, records commit `84ef9c6`)
- **Method:** source-of-truth (migration + tests ARE the truth; no live DB run —
  tests are hard-fail and non-vacuous, which is the substance). Two-pass
  (correctness, then adversarial) even though `touches_money/trust=false`, because
  the surface is the highest-volume anon read path.

---

## Executive verdict

**PASS — constitutional conformance PASS.** S014 does exactly what its prompt
claimed and nothing more: it clamps `p_limit_n` to `[1,50]` in **both** live anon
discovery RPCs and caps the two previously-**unbounded** `discovery_feed_nearby`
sections (`live_now`, `digital_only`) at 50 — closing the long-standing
trap-#7 / R004-F4 / R008-F1 unbounded-anon-read hole. The `CREATE OR REPLACE` is a
true replace of the live signatures (verified byte-for-byte against the originals);
the `nearby` body is preserved verbatim bar the three intended deltas; the
`COALESCE` genuinely closes the explicit-`NULL → LIMIT NULL → whole-table` hole
that a plain `INT DEFAULT 20` misses; the 12-assertion suite is hard-fail and
proven non-vacuous against 60-per-kind seeds. Scope discipline is exemplary.

**The single most important thing to do next:** nothing blocks. The one real
gap is **N1** — `discovery_feed_nearby` is bounded *per-section* but not *in
aggregate*, so a worst-case call now returns up to **150 rows** (3×50), ~2.5–3×
the ≤50-row / ~20KB single-screen payload budget the migration's own rationale
defends. Not a DoS (bounded), but the budget defense is only literally true for
`discovery_feed`. Address by an overall outer cap or by documenting/tightening the
section caps — a trivial forward migration, harden-now but not urgent.

---

## Findings register (most-severe first)

Severity scale: CRITICAL · HIGH · MEDIUM · LOW · ADVISORY. Confidence: CONFIRMED / PLAUSIBLE.

### N1 · LOW · CONFIRMED · lens B/I (correctness / Africa-first payload)
**`discovery_feed_nearby` is capped per-section but not in aggregate — worst case is 150 rows, ~3× the payload budget the cap rationale defends.**
- **Where:** `supabase/migrations/20260704110000_discovery_feed_anon_caps.sql:194-311`
  — `live_now LIMIT 50` (`:224`) + `ranked LIMIT ≤50` (`:265`) + `digital_only LIMIT 50` (`:300`),
  with **no outer `LIMIT`** on the `feed` wrapper (`:302-310`).
- **Failure scenario:** in a dense city moment (>50 concurrent LIVE, >50 digital,
  >50 ranked-eligible within radius) one anon `discovery_feed_nearby` call returns
  150 rows ≈ ~50–60KB JSON (~15KB gzipped). The migration header (`:24-33`) and the
  session's own defense justify the cap as "≤50 rows ≈ ~20KB, inside the ≤3s-on-3G
  budget" — that arithmetic holds for `discovery_feed` (single section) but **not**
  for `nearby` (three sections). The DoS/scrape ceiling is genuinely fixed (bounded
  150 vs previously whole-table); the *payload-budget* claim is overstated for
  `nearby`.
- **Fix:** either (a) add an outer `LIMIT` on the `feed` wrapper sized to the real
  first-screen need, or (b) tighten `live_now`/`digital_only` section caps (e.g. 20
  each) so the aggregate lands nearer the stated budget, or (c) amend the header to
  state the 150-row worst case explicitly and defend *that* against 3G. Any of the
  three is a forward-only `CREATE OR REPLACE`. **needs-ADR? No.** DRL: none.
- **Why it slipped:** the S014 prompt DoD (`§4`, `:151`) required "**every section**
  bounded" but never required the **aggregate** result set bounded — see the
  prompt-hardening item (lens G). The tests inherit the gap: [6]/[7]/[8] each assert
  a section ≤50, none asserts the total.

### N2 · LOW · CONFIRMED · lens F (test robustness)
**The PUBLIC-grant-removed assertion uses an anchored `LIKE '=X/%'` that only matches a *leading* PUBLIC aclitem — a non-leading one would pass vacuously.**
- **Where:** `supabase/tests/s014_discovery_feed_anon_caps.sql:327-334` —
  `array_to_string(p.proacl, ',') LIKE '=X/%'`.
- **Failure scenario:** `proacl` is an ordered array joined with `','`; a bare-PUBLIC
  grant (`=X/owner`) sitting anywhere but position 0 serialises as
  `"...,=X/owner"`, which does **not** match the start-anchored `'=X/%'`. If a future
  regression re-introduced a PUBLIC grant *after* the explicit anon/authenticated
  entries, test [12] would report "PUBLIC removed" while it is present — a vacuous
  pass on exactly the invariant it guards. (Today the assertion is *correct* because
  after `REVOKE … FROM PUBLIC` there is no PUBLIC entry at all; this is a latent
  robustness gap, not a live bug.)
- **Fix:** use an unanchored match — `LIKE '%=X/%'` — or, more precisely, inspect
  `aclexplode(p.proacl)` for a row with `grantee = 0` (the PUBLIC pseudo-role oid).
  **needs-ADR? No.**

### N3 · ADVISORY · CONFIRMED · lens C (carry-forward, pre-existing — NOT introduced by S014)
**Discovery exposes any `is_discoverable = true` gathering whose status is not ENDED/CLOSED/CANCELLED — including a DRAFT — with no floor to PUBLISHED+.**
- **Where:** `…anon_caps.sql:95-96` (`discovery_feed`) and `:259-261` (`nearby ranked`),
  `:221-222` (`live_now`), `:295-297` (`digital_only`): the visibility predicate is
  `is_discoverable = true AND status NOT IN ('ENDED','CLOSED','CANCELLED')`.
- **Failure scenario:** if an organiser (or a bug) sets `is_discoverable = true` on a
  `DRAFT` gathering, it surfaces publicly before it is meant to. The gate is a single
  boolean with no status floor. This is **pre-existing** (inherited verbatim from
  `20260701090001`/`090002`) and **the S014 prompt itself flagged it out-of-scope**
  ("If you find more (e.g. … DRAFT visibility), record it for a future session" —
  `S014-…-anon-caps.md:124-126`). S014 correctly did not expand into it.
- **Fix / carry-forward:** a future discovery-hardening session should decide whether
  discovery requires `status IN ('PUBLISHED','LIVE',…)` rather than trusting
  `is_discoverable` alone, and whether `is_discoverable` can be set on a DRAFT at all
  (a write-side invariant). **needs-ADR? No** (Vol-15 clarification, not constitutional).
  DRL: none.

### N4 · ADVISORY · CONFIRMED · lens C/I (acknowledged residual — confirmed correctly deferred)
**Per-call caps bound payload/DoS but not full-catalogue scrape via sequential `p_offset_n`.**
- **Where:** `discovery_feed` honours `OFFSET GREATEST(0, COALESCE(p_offset_n,0))`
  (`…anon_caps.sql:101`) with no ceiling on offset, so an attacker can walk the
  catalogue in ≤50-row pages.
- **Assessment:** the session **explicitly recorded this** (completion record,
  residual #1; hand-off "Watch-outs") and scoped the complement — a Cloudflare
  per-IP/Person edge rate-limit on `/rpc/discovery_feed*` — to infra/ADR-021 (PROPOSED,
  pre-production), out of DB scope. **This deferral is correct.** See lens J for a
  DB-native alternative (keyset pagination) tagged innovate-when-ready.
- **needs-ADR? No** (the edge rate-limit is already ADR-021's territory).

---

## Prompt-hardening (lens G)

The S014 prompt was **strong**: unambiguous single task, correct context-load order
(SOUL → CLAUDE → Vol 15 → ADR-021), a testable DoD, honest gates named by role, an
explicit OUT-of-scope block, and the right framework for a tight bounded change
(SOLVE-shaped). One precise defect, and it is the direct cause of finding **N1**:

**Diff (DoD `§4`, second checkbox — `S014-…-anon-caps.md:151-152`):**

```diff
- - [ ] **Every `discovery_feed_nearby` section is bounded** (`live_now`,
-       `digital_only`, `ranked`) — each cap stated and test-enforced.
+ - [ ] **Every `discovery_feed_nearby` section is bounded** (`live_now`,
+       `digital_only`, `ranked`) — each cap stated and test-enforced — AND the
+       **aggregate** result set has a stated worst-case row count that is itself
+       defended against the 3G/2GB payload budget (per-section caps sum, so N sections
+       × cap can exceed the single-screen budget; bound or document the total).
```

Rationale: the prompt required per-section bounds and got them, but never required
the *sum* to respect the same budget it invoked as the caps' justification — so a
150-row aggregate passed every box while quietly ~3×-ing the defended payload. A DoD
that names the invariant (aggregate ≤ budget) would have surfaced N1 during the build.
Everything else in the prompt is fit to ship as-is.

---

## Tooling / agent / skill / framework optimization (lens H)

- **Routing:** correct. `event_discovery`/`discovery` → `zuka-backend` leads
  (CLAUDE.md routing table), with `zuka-security` (anon-surface DoS/scrape) and
  `zuka-tester` (verification) supporting. All three ran; all PASS. `zuka-legal`
  correctly absent (`touches_money=false`). This is the routing the standing charge
  (lens H) wants: this very session pays down the **S006 anon-endpoint-abuse blind
  spot** the R001–R011 chain exposed — the anon-abuse posture finally got a dedicated
  bounding session.
- **Gate value:** the security+tester gates earned their keep — they folded in tests
  [11] (nearby clamp-parity, the one place a copy-paste divergence between the two
  feeds could hide) and [12] (service_role grant survives `REVOKE PUBLIC`) mid-session.
  That is exactly the "gates catch real gaps" pattern (S010 reference case), not
  ceremony.
- **Standing process gap (recurring, not S014-specific):** the founder method note
  (identical to S013) records that the founder "cannot independently confirm the
  subagent gates fired." The security-relevant properties here are directly
  test-proven, so the substance survives — but the *provenance* of the gate verdicts
  rests on narration. **Adoptable optimization (ranked #1):** have each gate write a
  one-line signed artifact (agent id + verdict + the file:line it checked) into the
  session record, so a gate verdict is a citable fact, not a claim. This sharpens
  every future session, not just discovery ones.
- **Optimization #2:** add an aggregate-payload assertion to the tester's standing
  checklist for any multi-section feed (would have caught N1).
- **No skill/framework misuse.** No unused tool that would have materially helped.

---

## Innovation register (lens J) — DRL/phase tagged

**Harden-now (no DRL gate; small forward migrations):**
- **J1** — bound the `nearby` aggregate (fix N1). DRL: none.
- **J2** — robust PUBLIC-grant test via `aclexplode … grantee = 0` (fix N2). DRL: none.

**Innovate-when-ready (design recorded; do NOT build ahead of gate):**
- **J3 — keyset/cursor pagination for discovery** (replaces `OFFSET` with a
  `(starts_at, id) > (:last_starts_at, :last_id)` cursor). Kills the N4 offset-scrape
  vector **at the DB layer** — an attacker can no longer jump to arbitrary deep pages —
  *and* is faster than large OFFSETs on 3G. Complements, does not replace, the
  ADR-021 edge rate-limit. **Gate:** activate when discovery volume crosses Vol-15's
  ">=20 concurrent discoverable" trigger or when the offset-scrape is observed; until
  then the per-call cap + planned edge limit suffice. DRL: none (read-shaping), but
  phase-gated on the scale trigger. *Recorded here, not authored as a concept doc —
  see below.*
- **J4 — DRAFT-visibility status floor** (fix N3): decide discovery's status
  allow-list and whether `is_discoverable` may be set on a DRAFT. Phase: next
  discovery-hardening session. DRL: none.

**No concept doc authored (deliberate, per §5 "do not spawn low-value docs").** J3/J4
are findings and backlog design notes tied to *this* surface, not new reusable
mechanics/entities that will outlive the target — they belong in this report and the
session backlog, not in `docs/concepts/`. Authoring a CONCEPT_ file here would be
doc-spam. (The untracked `docs/concepts/CONCEPT_Signal_Gatherings.md` in the working
tree is unrelated to S014 and was not touched by this review.)

---

## Known-trap checklist (§4) — result

| # | Trap | Verdict for S014 |
|---|------|------------------|
| 1 | Supabase auto-`EXECUTE` grant | **Handled** — `REVOKE ALL FROM PUBLIC` + explicit `GRANT … TO anon,authenticated` re-stated on both procs (`:104-105`, `:317-320`); test [12] enforces PUBLIC-gone + anon/auth/service_role retained (subject to N2 robustness). |
| 2 | `SECURITY DEFINER` / `current_user` | **N/A** — no caller-identity logic; functions read public discovery data only. `search_path` pinned (`public` / `public,extensions`). |
| 3 | INSERT event + RAISE in same tx | **N/A** — read-only, no events (ADR-015 untouched). |
| 4 | `RETURNS TABLE` ambiguous OUT-param | **Handled** — `nearby` keeps the `feed` wrapper subquery so `feed.section` in the outer `CASE`/`ORDER BY` resolves to the output column, not the implicit OUT variable (`:188-192`, `:303-310`). Preserved verbatim from the original. |
| 5 | Forward-only migrations | **Pass** — one new `CREATE OR REPLACE` file; shipped migrations untouched; no rollback file. |
| 6 | NOTICE-only vacuous tests | **Pass** — all 12 assertions `RAISE EXCEPTION`; non-vacuous vs 60-per-kind seeds (an uncapped fn returns 60/180 and visibly fails). |
| 7 | Unbounded anon reads | **CLOSED for the anon discovery surface** — both feeds now clamp `p_limit_n` and every `nearby` section is capped. Adversarial sweep confirms the only other anon-granted fns are the three scanner RPCs (`check_in_ticket`, `download_scanner_manifest`, `sync_offline_scans`), all session/QR-bounded + PIN-throttled (S013). Residual: aggregate-payload (N1) and offset-scrape (N4). |
| 8 | Payment TTL < provider window | **N/A** — no money/TTL. |
| 9 | Settlement / aggregator posture | **N/A** — no funds flow. |

---

## Coverage statement (lenses A–J)

- **A · Constitutional** — PASS. ADR-015 untouched (read-only); ADR-021 Rule 1
  respected, check-in NO-CACHE (Rule 2) untouched; terminology (Gathering) correct;
  trust/money N/A; DRL unaffected (read-shaping, no new intelligence); MVP Proof 2
  (zero-login) preserved — default screen 20, anon retains EXECUTE.
- **B · Correctness** — PASS with N1 (aggregate bound). Clamp idiom correct for
  huge/NULL/0/negative; offset floored; `nearby` body verified byte-identical to
  original bar the 3 deltas.
- **C · Security** — PASS. Grants tightened; `search_path` pinned; no secrets; no
  PII. Carry-forward N3 (DRAFT visibility), residual N4 (offset scrape).
- **D · Architecture** — PASS. Pure Postgres/PostGIS, Supabase-native, forward-only,
  no new deps, no premature scale infra.
- **E · Scope & readiness** — PASS (exemplary). One surface, one bound; deferred items
  (S004/S005 drift → S015, offset scrape → infra) correctly recorded, no creep, no
  dormant build.
- **F · Testing integrity** — PASS with N2 (grant-test robustness). Hard-fail,
  non-vacuous, honest assertions; one aggregate-coverage gap (feeds N1).
- **G · Prompt quality** — strong; one hardening diff (aggregate-bound DoD) that
  would have caught N1.
- **H · Tooling** — PASS; correct routing, gates earned their keep; #1 optimization =
  gate-verdict provenance artifact.
- **I · Africa-first** — PASS with N1 caveat (nearby aggregate vs 3G budget). Three
  MVP proofs intact.
- **J · Innovation** — J1/J2 harden-now, J3 (keyset pagination)/J4 (DRAFT floor)
  innovate-when-ready; no concept doc (deliberate).

All ten lenses run; none skipped.

---

## Review-debt reconciliation

- **Coverage before R014:** R001–R013 reviewed S001–S013 in order; debt was clear
  through S013.
- **Target selection:** `review_target: auto` → head of debt queue = oldest
  un-reviewed **DONE** session = **S014**. No gate skip; correct next target.
- **Debt remaining after R014 (oldest-first):** **S015** (`s004-s005-nonregression-repair`,
  DONE, test-only/product-untouched — light review), then **S016** (DONE). Note:
  S014's own deferred item (the S004/S005 `ends_at`/`create_gathering` drift, which
  kept "non-regression green" asterisked) was the explicit charter of **S015** — that
  loop is closed at the session level and R015 will verify it.

---

## Definition of Done — filled

- [x] **Executive verdict** — PASS + constitutional PASS + the one next thing (N1).
- [x] **Findings register** — N1 (LOW), N2 (LOW), N3 (ADVISORY carry-fwd), N4
  (ADVISORY residual); each with file:line, scenario, fix, needs-ADR.
- [x] **Prompt-hardening** — aggregate-bound DoD diff (lens G).
- [x] **Tooling optimization report** — routing assessment + ranked optimizations
  (gate-verdict provenance #1).
- [x] **Innovation register** — J1–J4, DRL/phase-tagged, harden-now vs when-ready.
- [x] **Durable docs authored** — none, deliberately (justified under lens J / §5).
- [x] **ADRs this implies** — none (all fixes are forward migrations / test edits;
  none constitutional).
- [x] **Coverage statement** — all lenses A–J run.
- [x] **Review-debt reconciliation** — S014 was the oldest un-reviewed; remaining
  debt: S015, S016.
- [ ] **RESUME STATE** — N/A (review completed in one sitting).

---

## Hand-off

```
REVIEW R014 — DONE  (target S014)
Verdict:    PASS · trap-#7 anon-read hole closed correctly; clean, disciplined, well-tested
Findings:   0 CRIT / 0 HIGH / 0 MED / 2 LOW (N1 aggregate bound, N2 grant-test robustness) + 2 ADVISORY
Prompt:     hardened (one diff — DoD must bound the AGGREGATE nearby result set, not just each section)
Tooling:    add a gate-verdict provenance artifact (agent id + verdict + file:line) to session records
Authored:   none (J3/J4 are backlog findings, not concept-doc-worthy — §5 anti-doc-spam)
Next build: optional S-candidate "discovery-nearby-aggregate-bound" (folds N1+N2+J4); low priority, non-blocking
Debt:       S015 (test-only, light), then S016 — oldest-first
Resume:     none
```
