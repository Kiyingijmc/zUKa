# 06 — Model Routing Playbook

```
2026-07-10 · Fable 5 · living directive
Principle  Judgment up, execution down (00 §2). The session prompts are the
           technology that makes cheap execution safe: a prompt that names its
           migrations, traps, gates, DoD, and out-of-scope list is executable
           by Sonnet 5. Model choice is then cost, not quality.
```

## 1 · The routing table

| Work class | Model | Why |
|---|---|---|
| Constitutional/adjudication: concept triage, audits, ADR drafting on money/trust/identity, "should we build this" | **Fable 5** | Highest-stakes judgment; cheapest place to be wrong is on paper |
| Second opinion on CONCERNS verdicts / builder-authored reviews | **Fable 5** | Proven value: the RS026 second opinion found the one material error |
| Standing RS/RF review chain | **Opus 4.8** | The `_REVIEW_TEMPLATE` already targets Opus; reviews need adversarial depth |
| Complex build: new state machines, concurrency/locks, first-of-a-kind surfaces (first Realtime, offline sync engine), security-sensitive schema | **Opus 4.8** | Novel ground; the prompt can't pre-decide everything |
| House-pattern build: new table+RLS+RPC+suite copying an existing pattern; Flutter screens from a designer spec; test suites; backports | **Sonnet 5** | The pattern is the spec; sessions like S022 (copy S020's versioning posture) were Sonnet-shaped |
| Mechanical: `_INDEX` rows, archive moves, doc-layer `git mv` (02 §C1), inventory greps, capsule refresh | **Haiku 4.5 via subagent** inside a session | Never a session owner; no judgment surface |
| Brainstorms with the founder | Fable 5 (strategy) / Opus (feature-level) | Match stakes |

## 2 · Session frontmatter gains one field

Add to `_TEMPLATE.md` provenance block:

```yaml
model_intent: "sonnet-5"   # fable-5 | opus-4.8 | sonnet-5 (+why, one clause)
```

The review then records `model_actual` — over time this becomes the dataset
proving (or falsifying) the routing table. If Sonnet sessions generate more
review findings per session than Opus ones on the same work class, the table
moves; measure, don't assume.

## 3 · Escalation triggers (mandatory, not vibes)

Escalate one tier (Sonnet→Opus→Fable) when, mid-session:
1. The plan-gate finds a genuine design fork the prompt didn't pre-rule
   (the NDS001 import-target class of decision).
2. Any gate returns CONCERNS, or a trap fires that the prompt didn't name.
3. The diff wants to touch money, trust dimensions, identity linkage, or the
   event-store shape — and the prompt didn't already scope exactly that.
4. Two consecutive failed attempts at the same invariant test.

Mechanism: stop, write the checkpoint into the session file (`status:
BLOCKED-ESCALATE` + what's decided so far), founder re-opens on the higher
model. Never "push through" on the cheaper model — the review chain will find
it, expensively.

## 4 · Review routing corollaries

- A Sonnet-built session gets its review on **Opus minimum** (never
  same-or-lower than the builder).
- Builder-authored reviews (discouraged; 02 §A4) require a **cross-model**
  second opinion — different model ≥ Opus, not just different session.
- The **Flutter gate** (02 §B5): until a `zuka-flutter` agent exists, every
  F-track review explicitly walks the client checklist (wrapper bypass,
  timeout coverage, offline degradation, NO-CACHE, eagerError-class
  prompt-vs-diff sweep).

## 5 · What never gets delegated below Fable/founder

- Ratifying concepts; amending the Bible; any ADR that touches red lines.
- The M0 exit-criteria checkoffs (05) — each is a founder decision with a
  model-written evidence trail.
- Anything the reality-checker flags as scope-vs-launch tension.
