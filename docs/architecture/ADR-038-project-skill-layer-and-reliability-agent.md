# ADR-038 — Project skill layer promoted to real skills, plus a `zuka-reliability` agent

```
Status:   ACCEPTED  2026-08-07 (founder-directed this session: "promote to real
                    skills, one new agent")
Date:     2026-08-07
Deciders: Kiyingi James (founder)
Context:  Sub-project D of the 2026-08-07 event-platform brain-dump adjudication
          (docs/superpowers/specs/2026-08-07-event-platform-braindump-adjudication-design.md §7).
Amends:   ADR-024 (Development-Tooling Ratification) — L1 Domain skills and the
          L3 project-agent roster.
Relates:  fable-bible 07_TOKEN_CONTEXT_GOVERNANCE.md §3 (agent capsule model,
          the ≤1.2 KB lean agent) · CLAUDE.md §6 · ADR-027.
Stack rule: ADR-024 enforcement §1 — "any tooling change (add/remove/upgrade of
          a layer) ⇒ ADR first." This ADR is that record.
```

## Context

ADR-024 ratified five tooling layers and named **L1 Domain — ZUKA project
skills (`$ZUKA_ROOT/docs/skills/`)**. Two facts about that layer were verified
2026-08-07 and neither was recorded anywhere:

1. **The layer was inert.** `docs/skills/` was referenced by **zero files** in
   the repository — verified across all file types, not just markdown. The
   CLAUDE.md routing table uses domain *names* (`offline_sync`, `payments`,
   `trust_os`) that coincide with the filenames, but it maps domain → gate →
   plugin → agent and never points at a skill file. Nothing loaded them.

2. **The layer was almost empty.** Six of seven files were 3-line stubs
   (*"Author from the relevant ZukaBibleV4 volume."*). The seventh,
   `offline-sync.md`, held 88 lines of real content on Bloom filter parameters,
   sync conflict resolution, and staff hierarchy — **and had never been read by
   anything.** Worse, its build status was stale: it said "SPECIFIED, NOT YET
   BUILT" long after S090 merged the backend and ADR-023 Addendum A was
   ratified and frozen.

So the layer cost a line in the governance block and delivered nothing, while
the one piece of genuine knowledge in it decayed silently.

Separately, the adjudication surfaced a domain with **no owner**: operational
readiness — backups and restore drills, RPO/RTO, N-1 client compatibility,
latency budgets, idempotency coverage, webhook replay, observability. That work
is now tracked in `CONCEPT_Operational_Readiness_Register.md`, and no existing
agent's charter covers it. `zuka-tester` verifies behaviour, `zuka-security`
audits exposure, `zuka-backend` builds — none of them owns *"can this be run,
verified, and recovered?"*

## Decision

### 1 · Promote the domain skills to real, loadable skills

Move L1 from inert `docs/skills/*.md` to **`.claude/skills/zuka-<domain>/SKILL.md`**,
invocable through the Skill tool, and **author all seven**:

`zuka-schema-contracts` · `zuka-payments` · `zuka-ticketing` ·
`zuka-trust-os` · `zuka-event-discovery` · `zuka-smart-bucket-qr` ·
`zuka-offline-sync`

The `zuka-` prefix prevents collision with the many installed plugin skills.
Each is authored against **verified code**, not from the Bible in the abstract —
real RPC names taken from the 151 migrations, the four-grantee REVOKE from
`MIGRATION_GRANT_CONVENTION.md`, the proven S014 anon caps, ADR-036's unmet
build gate, ADR-023 Addendum A's accepted-risk posture.

Each skill also carries the **rejections on the record** for its domain, so a
re-proposal is answered with a citation rather than a fresh argument.

### 2 · Add exactly one agent: `zuka-reliability`

Read-only operational-readiness auditor, authored to the lean model
(fable-bible 07 §3). It owns the Operational Readiness Register, grades against
**the first real Kampala gathering** rather than a scale metric, and treats
`DOCTRINE-ONLY` — the Bible says it, nothing implements it — as its central
finding type. Project agent roster: **11 → 12**.

### 3 · No ML, data, or analytics agent — recorded as a decision, not an omission

Fraud scoring, recommendations, and the ML platform are **DRL-gated dormant**.
Standing up an agent for them would create a persistent invitation to build
what three-axis readiness forbids, and would spend session context every turn
to do it. If DRL rises, that is a new ADR.

## Consequences

- **The knowledge loads for the first time.** Progressive disclosure is what
  ADR-024 wanted and never achieved: a skill costs one description line per
  session and loads its body only when the domain is actually in play.
- **Session context cost:** seven skill descriptions plus one agent
  description, against ADR-024's ~15k-token reclamation. Materially smaller
  than the layer it replaces in usefulness-per-token, but not free — the roster
  should not grow further without a stated duty, exactly as ADR-024 required of
  agents.
- **A stale-content risk moves rather than disappearing.** The `offline-sync`
  staleness happened *because* nothing read the file. Loaded skills are more
  likely to be corrected, but a skill asserting a build status is a claim that
  can rot. Skills state build status only where it changes what an agent should
  do, and cite the ADR that settles it.
- **`docs/skills/` is retired** to a README pointing at `.claude/skills/`. The
  stub files are deleted (recoverable from git history); the `offline-sync.md`
  content is carried forward and corrected, not lost.
- **ADR-024's L1 line is amended** by this record. The sanctioned menu of
  record (fable-bible 07 §4) should reflect the new L1 form.

## Known constraint — the managed CLAUDE.md block

The **Domain → Agent Routing table sits inside the installer-managed block**
(`CLAUDE.md` lines 163–212, between the ZUKA ORCHESTRATION markers), which the
project file explicitly says not to hand-edit. Therefore:

- The hand-owned **§6** of CLAUDE.md carries the `zuka-reliability` agent and
  the skill layer. That is the authoritative statement.
- The managed routing table is **not** hand-edited here. A future
  `zuka_orchestration_install.sh` run should add an `operational_readiness`
  domain row routing to `zuka-reliability.md`, and must not clobber §6.
- **This is a live drift risk**: the managed block already contains
  hand-added content (the `flutter_client` row, the WSL2 "Watch out" note), so
  an installer re-run would lose those too. Tracked here rather than silently
  accepted — same class as ADR-024 enforcement §1's "re-apply the agent trim
  after any reinstall."

## Enforcement

1. A new project skill or agent requires an ADR amendment, per ADR-024 §1.
2. A skill that asserts build status must cite the ADR or merge that settles
   it, so staleness is falsifiable.
3. Reviewers treat an unowned operational-readiness finding as drift:
   it belongs in the register or it is not a finding.
