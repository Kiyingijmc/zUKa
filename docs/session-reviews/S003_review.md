---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R003"
date:           "2026-07-03"
slug:           "review-of-S003"
parent_session: "S003"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  false
touches_trust_or_identity: true   # audits a schema that carries PII + identity levels (read-only)
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S003"
requested_target: "S003"          # debt-queue head after R002 closed S002
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R003** · target **S003**
### canonical-schema-v1 (Person · Venue · Gathering · Ticket) · reviewed 2026-07-03

---

## Executive verdict

**PASS** · Constitutional conformance: **PASS** · Verdict confidence: **CONFIRMED**.

S003 is the strongest session in the chain so far. It built the four canonical
MVP entities as forward-only migrations that are **exhaustively grounded in the
Bible** — every column cites its Vol/Chapter, every deferred column is named with
the volume it comes from and the session it waits for. Locked terminology is
exact (`Gathering` not Event, `Person` not User), the money posture is honoured
(`price_ugx BIGINT` minor units), DPPA consent columns are present from day one,
trust fields are correctly kept off `person`, FKs are ordered so they resolve,
and the deferred `domain_events.recorded_by → person` FK from S002 was added as
promised. Verified against commit `686ab1d` (4 migrations) and close-commit
`73b826d`. This is what "derive from the volumes, don't invent" looks like done
right.

The findings are real but none block the MVP:
1. **F1 (MED)** — `ticket_ref`'s auto-generated default carries only **32 bits of
   entropy**; unique-violation insert failures become likely around ~65k tickets.
2. **F2 (MED, escalated)** — the **entire foundational schema + event store has no
   committed regression tests**; the index claims "20/20 tests pass" but none were
   committed (this is now a two-session pattern with S002).
3. **F3 (LOW)** — two redundant duplicate indexes (`venue.slug`, `ticket.qr_token`)
   already covered by their UNIQUE constraints.

**The one thing to do next:** commit the foundational tests (s002 append-only +
s003 FK-integrity / CHECK-rejection / consent-defaults) so the data foundation is
guarded directly, not merely by transitive s004+ tests (F2).

---

## Findings register (most-severe first)

### F1 · MEDIUM · lens B (correctness-at-scale) · CONFIRMED — `ticket_ref` default has only 32 bits of entropy
- **Evidence:** `…_ticket.sql:` `ticket_ref TEXT NOT NULL UNIQUE DEFAULT 'TKT-' ||
  upper(substr(replace(gen_random_uuid()::text,'-',''),1,8))` — 8 hex chars = 2³²
  space, with a `UNIQUE` constraint and **no retry** on the default path. Still
  live on HEAD (never widened by a later migration).
- **Failure scenario:** birthday bound is √(2³²) ≈ **65,536**. As cumulative
  ticket volume approaches the tens of thousands, an insert relying on the default
  will hit a `ticket_ref` unique violation → the INSERT **errors** (hard failure on
  a purchase/issue path), not silent corruption, but a real availability bug at
  modest scale. For Kampala-early volumes it is dormant; it *will* surface in
  growth and looks like random "ticket issue failed."
- **Fix:** widen to ≥12 hex chars (2⁴⁸ → collision bound ~16.7M) — cheap and keeps
  it human-readable — or generate via a checked loop / sequence-derived suffix.
  Forward-only `ALTER COLUMN … SET DEFAULT`.
- **needs-ADR?** No.

### F2 · MEDIUM · lens F · CONFIRMED (escalates R002-F1) — the foundational schema layer has NO committed tests
- **Evidence:** commit `686ab1d` contains only the 4 migrations — **no test file**.
  `supabase/tests/` begins at `s004_go_live_slice_verify.sql`; there is no
  `s002`/`s003` test on HEAD. Yet `_INDEX.md` S003 row claims "20/20 tests pass;
  zuka-reviewer PASS all 12 checks" and the S002 row claimed append-only was
  verified. Both were **manual/ephemeral** checks that left no re-runnable artifact.
- **Failure scenario:** ZUKA's whole data foundation — the append-only Event Store
  and all four canonical entities (FK integrity, the ticket 13-state CHECK, the
  gathering 7-state CHECK, DPPA consent defaults) — is guarded only *transitively*
  by s004+ tests that happen to exercise it. A forward migration that weakens a
  CHECK, drops a FK, or changes a default can pass the suite. The claimed test
  counts are also **unauditable** (no file to inspect).
- **Fix:** commit `supabase/tests/s003_canonical_schema_verify.sql` — assert: FK
  RESTRICT/SET NULL behaviour on person/venue/gathering/ticket; ticket & gathering
  status CHECKs reject invalid values; `consent_*` default to false; `price_ugx`
  rejects non-integer/negative if intended. Plus the s002 append-only test (R002-F1).
  Hard-fail assertions, wired into the reset/verify flow.
- **needs-ADR?** No.

### F3 · LOW · lens D (efficiency) · CONFIRMED — redundant duplicate indexes
- **Evidence:** `venue.slug` is `TEXT NOT NULL UNIQUE` (which already builds a
  unique index) **and** gets a second `CREATE INDEX venue_slug_idx ON venue(slug)`
  (`…_venue.sql:47`). `ticket.qr_token` is column-`UNIQUE` **and** gets
  `CREATE UNIQUE INDEX ticket_qr_token_idx ON ticket(qr_token)` (`…_ticket.sql:110`,
  the comment even says "already unique but explicit index for clarity"). Both
  duplicates still on HEAD.
- **Failure scenario:** every write to `venue`/`ticket` maintains two indexes on
  the same column instead of one — pure write-amplification, worst on the scanner
  hot-path `qr_token`. No correctness impact.
- **Fix:** drop `venue_slug_idx` and `ticket_qr_token_idx`; the UNIQUE constraints'
  indexes already serve equality lookups.
- **needs-ADR?** No.

### F4 · ADVISORY · lens A (forward) · CONFIRMED — S003 concretely reinforces the R002-F2 erasure concept
- **Evidence:** (a) PII (display_name, phone_e164, email) lives in the **mutable**
  `person` table — *not* in `domain_events` — which is exactly the PII-by-reference
  posture `CONCEPT_EventStore_PII_Erasure.md` recommends. Good. (b) But
  `domain_events.recorded_by → person.id` was added with **no `ON DELETE` clause**
  (defaults to NO ACTION/RESTRICT), so once a Person has recorded any event their
  `person` row **cannot be row-deleted**. → DPPA erasure *must* be redaction-in-place,
  never `DELETE FROM person`. This makes the concept doc's default concrete and
  should be folded into the erasure runbook / ADR-025.
- **needs-ADR?** Feeds ADR-025 (already proposed in R002).

### F5 · ADVISORY · lens C · CONFIRMED — schema ships with no RLS/REVOKE (open window until S004)
- The four tables (person incl. PII) ship with no RLS and no `REVOKE`. Scope-correct
  per the prompt (RLS deferred to the identity layer) and **closed by S004** (index:
  "REVOKE ALL on person/ticket/venue/domain_events; domain_events RLS"). No live
  clients existed in the window, so risk was nil. Recorded for completeness.

### F6 · ADVISORY · RECURRING — systemic chain items
- Archive retains no filled checklist/hand-off (R001-F2); AI `Co-Authored-By`
  trailer on `686ab1d` (R001-F4); frontmatter `date` is fine here (2026-06-30 =
  real). Cited, not re-litigated.

---

## What S003 did notably well

- **Every column cites its Bible volume+chapter** — Person→Vol04Ch5/Vol08; Venue→
  Vol04Ch2/Vol13; Gathering→Vol13Ch2-5; Ticket→Vol14Ch1-4. Zero invented schema.
- **Deferred-work discipline**: each migration header lists what it intentionally
  did *not* build (embedding/pgvector, persona, trust_profile, community, tradition,
  gathering_tier, memory_id, tier_id) with the volume + future session — a gift to
  every later reviewer.
- **Terminology & posture exact**: Gathering/Person, `price_ugx BIGINT`, DPPA
  consent defaults, trust kept off person, `identity_level`/`verification_level`
  (identity lifecycle, correctly *not* trust dimensions).
- **Partial indexes** on nullable/filtered columns (auth_user_id, phone_e164,
  is_active, venue_id, gift/pending status) — footprint-aware, Africa-first friendly.
- **Rich, correct state domains**: ticket 13-state and gathering 7-state CHECKs
  derived from the Vol 14 / Vol 13 machines rather than the prompt's smaller example
  set — the Bible-wins instruction honoured.

---

## Prompt-hardening (lens G)

The S003 prompt is **excellent** — the best in the chain: it told the implementer
to derive columns from the volumes and *cite* them, baked in DPPA, fixed the money
type and FK ordering, and demanded deferred work be recorded rather than absorbed.
The implementer followed it to the letter. Only carry-over defect: DoD items 7–8
name `zuka-reviewer`/`zuka-tester` as verifiers but (like S002) do **not** require
a *committed* test artifact — the same gap that let F2 through.
```diff
-- [ ] `zuka-tester` verifies: FK integrity holds; Ticket status CHECK rejects
-      invalid states; Person consent columns default correctly.
+- [ ] A COMMITTED test (`supabase/tests/s003_canonical_schema_verify.sql`) asserts
+      FK integrity, Ticket/Gathering status CHECK rejection, and consent defaults,
+      with hard-fail (RAISE EXCEPTION) assertions. A manual `zuka-tester` pass does
+      not satisfy this box.
```

---

## Tooling / agent / skill / framework optimization (lens H)

- **Gate routing correct** (`schema_change → zuka-reviewer + zuka-backend`; CHECK
  verification → `zuka-tester`); the prompt named reviewer, tester, and researcher.
  But the tester/reviewer passes left **no durable artifact** (F2) — the recurring
  "gate that verifies must commit a test" rule from R002 applies again.
- **Framework:** schema task → **SOLVE** per the routing table; not explicitly
  invoked but the spec was precise enough that it didn't hurt.
- **Ranked improvements:** (1) commit foundational tests (F2); (2) persist checklist
  (R001-F2); (3) a lightweight "no duplicate index" lint on migrations (F3 class).

---

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now (no DRL gate):**
- F1 — widen `ticket_ref` before real ticket volume accrues (cheap ALTER).
- F2 — commit s002 + s003 foundational tests.
- F3 — drop the two redundant indexes.

**Harden-before-PII (feeds ADR-025):**
- F4 — encode "person is redaction-not-deletion; recorded_by RESTRICT blocks row
  delete" into the erasure runbook in `CONCEPT_EventStore_PII_Erasure.md`.

**Innovate-when-ready (post-MVP):**
- **Ticket state-transition enforcement** — today the 13-state CHECK guards the
  value *domain* but not *transitions* (AVAILABLE→CHECKED_IN is not blocked at the
  DB). Transition guards live in the RPCs (S004+). A documented transition table or
  a trigger-based guard would harden the gift/transfer flows once they exist.
  DRL-agnostic; defer until the flows are built.

---

## Durable docs authored

**None new.** F4 extends the existing `CONCEPT_EventStore_PII_Erasure.md`
(authored in R002) rather than spawning a duplicate — the right call per the
reuse-first guardrail. (When ADR-025 is drafted, fold F4's `recorded_by`-RESTRICT
detail into its erasure runbook.)

## ADRs this implies

- (Carried) **ADR-025** — event-store PII handling; now with F4's concrete
  person-deletion-blocked detail.
- (Carried) **ADR-024** — governed dev-tooling adoption.

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **PASS** — terminology, money posture, DPPA, trust-off-person, ADR-011/010/015 all honoured; forward-only. |
| B · Correctness & logic | **PASS w/ F1** — FKs resolve & ordered; CHECK domains correct; `updated_at` triggers; one entropy bug (`ticket_ref`). |
| C · Security & data-trust | **PASS (deferred)** — no RLS/REVOKE yet (F5), scope-correct, closed by S004; no secrets; no SECURITY DEFINER surface. |
| D · Architecture & stack fit | **PASS w/ F3** — Supabase-native, PostGIS GIST, partial indexes; two redundant indexes. |
| E · Scope & readiness | **PASS (exemplary)** — zero out-of-scope tables; deferred work explicitly recorded. |
| F · Testing & verification | **CONCERNS** — F2: no committed foundational tests; claimed counts unauditable. |
| G · Prompt quality | **PASS (strongest so far)** — one DoD tightening for committed tests. |
| H · Tooling/agent/framework | **MINOR** — gates ran, left no durable artifact. |
| I · Reality & Africa-first | **PASS (positive)** — phone nullable (zero-login), partial indexes, integer money; schema-only, nothing to regress. |
| J · Innovation & forward advice | **DONE** — register above; transition-guard idea logged. |

## Review-debt reconciliation

- S003 **was** the head of the debt queue after R002 closed S002. No waiver used.
- **Remaining debt, oldest-first:** S004, S005, S006, S007, S008, S009, S010,
  S011 — then S012 once it reaches DONE.

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F6): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening (DoD diff for committed tests).
- [x] Tooling optimization report (lens H), ranked.
- [x] Innovation register, DRL-tagged.
- [x] Durable docs — assessed; extends existing concept, none newly spawned (rationale given).
- [x] ADRs implied — ADR-025 (updated) + carried ADR-024.
- [x] Coverage statement (A–J).
- [x] Review-debt reconciliation.
- [x] RESUME STATE — n/a (single sitting).

---

*R003 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Evidence over vibes: every finding anchors to a sha or `file:line`.*
