# zuka v2 — spec-gated idea→build pipeline, model policy, hardened loop (design)

**Date:** 2026-07-16 · **Status:** implemented same day (see ADR-031 amendment 2026-07-16)
**Decider:** Kiyingi James (founder), via brainstorm in-session

## Problem

An analysis of `scripts/zuka/zuka` (ADR-031 orchestrator) found five robustness gaps and
one capability gap:

1. A `CHANGES` review verdict auto-merged after remediation with **no re-review** — only
   test-shaped findings were ever verified.
2. `_finalize` committed the **whole git index** (bare `git commit` swept pre-staged founder
   files) and merged into whatever branch root had checked out, assuming `main`.
3. The tick ticker and a human `zuka confirm` could **double-finalize** (no lock).
4. The "independent" reviewer ran with `acceptEdits` — its write-only-your-report constraint
   was convention, not enforcement.
5. The **entire Phase-2 loop had zero test coverage** despite the `ZUKA_RUNNER` seam.
6. Capability gap: the pipeline could not carry an idea end-to-end — after `backlog promote`,
   a human had to hand-write §2 (the one task) and §4 (DoD) before `zuka run` was possible.

## Decisions (brainstormed 2026-07-16)

- **Autonomy = spec-gate.** A model drafts the spec; a human approves it. Two human
  checkpoints total: the spec (`zuka approve`) and the existing merge gate.
- **Model policy = role + risk + escalate.** Per-role defaults (advisor=haiku, spec=sonnet,
  review=sonnet, build=opus), risky domains force `ZUKA_MODEL_STRONG` for build/review,
  remediation + re-review run one tier up (haiku→sonnet→opus).
- **Extras:** `zuka doctor` preflight + `ZUKA_NOTIFY_CMD` notifications. (Cost ledger and
  JSONL journal considered, deferred.)

## Design

### Spec gate (idea → approved spec → build)

```
idea → zuka brainstorm → backlog import → promote   (mints ID; frontmatter spec_state:"draft")
     → zuka spec <ID|track>    model drafts TITLE/WHY/TASK/OUT/DOD/VOLS/DOMAIN into a
                               STAGING file ($STATE_DIR/<ID>.spec.out); zuka validates
                               (non-empty TASK/OUT, '- [ ]' DoD lines, sane DOMAIN) and
                               splices into the archive draft's {{placeholders}} + pointer.
                               The model NEVER edits authoritative files (advisor invariant);
                               real mode runs --permission-mode plan (read-only).
     → human review/edit → zuka approve <ID>         (spec_state → "approved")
     → zuka run                refuses spec_state != approved (legacy prompts without the
                               field run with a warning; ZUKA_FORCE=1 overrides)
zuka auto <track> = go (promote top-ranked ready) + spec + notify — stops at the human gate.
```

### Hardened Phase-2 loop

```
build(model) → EXECUTE pgTAP → review(model) → if CHANGES: remediate(tier-up) → re-test
→ RE-REVIEW(tier-up) → gate → finalize
```

- Gate auto-proceeds **only** on `verdict=PASS ∧ pgTAP∈{PASS,NONE} ∧ non-risky`; everything
  else HOLDs (deadline-0), including CHANGES-after-remediation.
- Reviewer containment is **enforced**: post-review, any worktree change outside
  `docs/session-reviews/R<ID>.md` is reverted and logged.
- `_finalize`: mkdir lock (tick/confirm race), asserts root is on `main`, commits by explicit
  pathspec only. Crash recovery clears stale locks.
- `cmd_digest` only shells out `date -d` for strict `YYYY-MM-DD` ledger cells (injection guard).
- Dead code removed (`_gate_signal`, `GATE_POLL`); option parsing dies cleanly on missing values.

### Doctor + notifications

- `zuka doctor`: hard checks (binaries, headless runner, templates, `_INDEX`/`_BACKLOG`
  markers) → rc1; soft warns (tmux, psql/DB, docker, supabase-go, root-not-on-main, stale
  ticker). `zuka run` preflights the hard set; `zuka start` runs the full check.
- `_notify`: `ZUKA_NOTIFY_CMD <event> <id> <msg>`, best-effort, 10 s timeout, backgrounded.
  Events: gate-armed, hold, spec-ready, finalized, failed, blocked.

### Testing

`test/t_80_phase2.sh` (mock `ZUKA_RUNNER`): happy path, confirm-finalize (single `_INDEX` row,
worktree cleanup), CHANGES→remediate→re-review PASS (model escalation asserted), persistent
CHANGES→HOLD, risky HOLD, tick auto-proceed, spec-gate refusal, off-main finalize block,
reviewer containment, double-finalize lock. `test/t_85_spec_model.sh`: spec draft/validate/
splice/approve/run, malformed-draft no-op, `zuka auto`, doctor pass/fail. Fixture gained a
`main` branch, template placeholders, `_REVIEW_TEMPLATE.md`, and marker-complete `_INDEX`.
Suite: 135 passing.

## Non-goals (deferred)

- Cost/token ledger (`--output-format json` usage parsing) and JSONL event journal.
- Any change to the money/trust exemptions, NDS founder gate, or the premise gate — untouched.
