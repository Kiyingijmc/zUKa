# 00 — Fable Bible Charter

```
Authored      2026-07-10 · Claude Fable 5 (claude-fable-5)
Standing      Session-planning authority (same as docs/fable-analysis/).
              Subordinate to SOUL.md → ZukaBibleV4 → ADRs. Never amends them.
Supersedes    docs/fable-analysis/ *state claims* (that layer audited 32
              migrations; the repo now has 58 + a Flutter client). Its
              deep-dives (02 QR, 08 Scanner Pro) remain live references.
```

## 1 · Purpose

Three jobs, one layer:

1. **Truth.** A verified statement of what exists — so no session, on any
   model, re-derives or (worse) imagines the project state.
2. **Correction.** The honest register of process and engineering mistakes,
   each with a fix — so the same mistake is structurally hard to repeat.
3. **Direction.** Build directives precise enough that Opus 4.8 and Sonnet 5
   execute them without judgment gaps, reserving Fable 5 for the work that
   actually needs it (adjudication, audits, constitutional questions,
   money/trust design).

## 2 · The operating theory: judgment up, execution down

ZUKA's session system (`docs/sessions/_TEMPLATE.md`) already produces the most
important artifact for multi-model development: **session prompts so explicit
that model choice becomes a cost decision, not a quality decision.** A prompt
that names its migrations, its traps, its gates, its DoD, and its out-of-scope
list is executable by Sonnet 5; a vague prompt is unsafe on any model.

Therefore the leverage order is:

```
Fable 5    writes/adjudicates the directives, audits the chain, rules on
           money/trust/identity design, second-opinions CONCERNS reviews
Opus 4.8   executes complex build sessions (schema+RLS+RPC+concurrency),
           runs the standing RS/RF review chain
Sonnet 5   executes well-specified build sessions (the majority), Flutter
           UI from the design doc, test suites, doc maintenance
Haiku 4.5  mechanical work inside sessions via subagents (sweeps, index
           updates, inventory greps) — never a session owner
```

The full routing table with escalation triggers lives in
`06_MODEL_ROUTING_PLAYBOOK.md`.

## 3 · Consumption rules (context discipline is constitutional here)

- A **build session** loads: `_CONTEXT_CAPSULE.md`, its own session prompt,
  and only the directive/concept files the prompt names. It does not load the
  audit (01), the corrections (02), or the roadmap (05) — those are planning
  documents and their content is already distilled into the prompts.
- A **review session** loads the review template + `02_CORRECTIONS.md` §
  "recurring failure patterns" — reviewers hunt known classes first.
- **No document in this layer is pasted whole into another document.** Link by
  path; the repo is the memory.

## 4 · Update protocol

- 01 (State) is **dated and immutable per edition** — a new audit appends a new
  dated section or a new edition; it never silently rewrites history (the same
  instinct as ADR-015).
- 02 (Corrections) is living: a correction gets a status line
  (`OPEN → FIXED (commit) → RATIFIED (template/ADR)`) and is never deleted.
- 03–07 are living directives; edits note date + model.
- Any conflict with a Bible volume: the Bible wins; flag it, cite the volume,
  and route through an ADR if the Bible itself should change.

## 5 · Relationship to the rest of `docs/`

```
SOUL.md / bible-v4        constitution (what ZUKA is; never edited casually)
docs/concepts/            design space (proposals; ADR graduates them)
docs/architecture/ADR-*   decisions
docs/sessions/ + reviews  the auditable build chain (how work happens)
docs/fable-analysis/      2026-07-02 audit edition (frozen)
docs/fable-bible/         THIS — current audit + forward direction + model ops
```
