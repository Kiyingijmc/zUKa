# 07 — Token & Context Governance (agents · skills · plugins · MCPs)

```
2026-07-10 · Fable 5 · living directive
Problem    Every ZUKA session pays a fixed context tax before reading one line
           of task truth: >15k tokens of 232 unused global agent descriptions,
           a skills list of ~150 entries, an _INDEX.md whose review cells have
           become essays, and prompts that restate the constitution. On a
           solo-founder budget, context IS money.
Deliverable docs/sessions/_CONTEXT_CAPSULE.md (shipped alongside this doc).
```

## 1 · The context budget model

A build session's context should spend, in order: (1) the capsule (~1 page),
(2) its own prompt, (3) the task's named files, (4) live tool output. Anything
else is tax. Concrete rules:

- **Prompts point, they don't paste.** A prompt cites
  `_CONTEXT_CAPSULE.md` + file paths; it restates only task-specific rulings.
  (Corrections 02 §C3 — the §0 identity block shrinks to two lines.)
- **Sweeps go to subagents.** Any "grep the tree / enumerate readers /
  inventory X" step runs in an Explore/fork subagent so raw file dumps never
  enter the main window (the reader-sweep of `_TEMPLATE §4a` is the canonical
  example).
- **`_INDEX.md` rows are one line** (02 §C2). The RS file is the detail store.
- **Reviews self-checkpoint** (already in the template) — keep it.
- **Archive aggressively:** canonical-volumes + the single-file Bible move
  under `docs/archive/` (02 §C1) so greps stop landing on 1.1 MB of
  superseded text.

## 2 · The session context capsule

`docs/sessions/_CONTEXT_CAPSULE.md` now holds the invariant one-pager: the
nine traps, the house patterns, locked terms, DB access quirks (WSL2), commit
conventions, and the standing gates. It is versioned in git, refreshed when a
review ratifies a new trap, and is the FIRST thing any session loads.
Template §0 becomes: *"Load `_CONTEXT_CAPSULE.md`; confirm identity in one
line; proceed to preflight."*

## 3 · Project agents (the 9 zuka-*) — keep, tune

They lead everything and earn their tokens. Tuning:
- Each agent file gets a ≤120-word **capsule header** (mission + hard rules)
  above the long-form body; when an agent is dispatched with a tight task,
  the dispatcher quotes only the header into the subagent prompt.
- Add the missing **zuka-flutter** gate (02 §B5) rather than widening
  zuka-tester's charter.
- zuka-legal/researcher/reviewer are lean (≤1.2 KB) — the model; the 7–12 KB
  agents (backend/designer/growth) are justified by their load-bearing role
  but should not grow further.

## 4 · The sanctioned tool menu (ratify as ADR-024, 02 §A1)

**Global agency-agents (232 → ~15).** Trim `~/.claude/agents/` to personas
with plausible ZUKA duty — recommended keep list: Code Reviewer ·
Security Architect · Application Security Engineer · Backend Architect ·
Database Optimizer · Mobile App Builder · Frontend Developer · UI Designer ·
UX Researcher · Technical Writer · Product Manager · Growth Hacker ·
Legal Compliance Checker · Incident Response Commander · Performance
Benchmarker. Everything else (Roblox/Unreal/Weibo/GIS/…) goes. It is
installer-managed and untracked — re-trim after any reinstall (this is the
standing memory item). Expected saving: >15k tokens **per session**.

**Skills — sanctioned for ZUKA sessions:**
- Process: superpowers (brainstorming, TDD, systematic-debugging,
  verification-before-completion, writing-plans) — these mirror the session
  chain's own discipline.
- Domain: supabase + supabase-postgres-best-practices (every backend
  session); sentry (error triage); ui-ux-pro-max + dataviz (designer track);
  product-management brainstorm/write-spec (concept work); legal
  compliance-check (DPPA passes).
- Harness: code-review / pr-review-toolkit (with house rules overriding),
  verify, learn.

**Skills — out of bounds for ZUKA sessions (conflict or dead weight):**
- gstack `/ship`, `/commit`, `/land-and-deploy`, `/autoplan` — they impose a
  PR/changelog/auto-trailer flow that contradicts the house commit convention
  (explicit-path staging, no AI trailer, docs straight to main) and bypass
  the session finalize gate. The session chain IS ZUKA's ship process.
- gstack design/browse/ios suites, codex wrapper, notebooklm, remotion,
  finance/marketing plugin packs — no ZUKA duty; leave installed globally if
  other projects want them, but ZUKA prompts must not reach for them.

**MCP/plugins:** supabase MCP (sanctioned; the DB is the product), sentry MCP
(sanctioned), GitHub CLI (sanctioned). The 40+ marketing/finance/legal-SaaS
plugin MCP auth tools are deferred-by-default — fine; never authenticate one
from a ZUKA session without an ADR (they are external services; red line 7).
Ruflo: unratified and unused by the chain — retire in ADR-024 or ratify with
a stated duty; the global CLAUDE.md nudge ("use ruflo for multi-file tasks")
contradicts the session system and should be removed either way.

## 5 · Cache-aware session habits

- Front-load stable context (capsule, prompt) and keep it byte-stable so the
  prompt cache holds across a session's tool loop.
- Don't re-read files already in context (the harness tracks state).
- Long reviews: checkpoint to `_REVIEW_RESUME.md` (existing) rather than
  letting a window die mid-verdict.
- Parallel-track work (S/F/NDS) in **worktrees** to stop cross-session tree
  pollution (02 §A3) — which is also a context saving: `git status` noise
  from foreign sessions never enters the window.

## 6 · Measuring it

Add one line to each session's hand-off block: `context: <model> · <approx
% window at finish> · escalations: <n>`. Three weeks of that beats any
theory in this file; adjust the menu on evidence (the 06 §2 dataset shares
the same spirit).
