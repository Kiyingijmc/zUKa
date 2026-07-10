# The Fable Bible — 2026-07-10

> **Model:** Claude Fable 5 · **Commissioned by:** the founder, as a full
> project audit + forward build direction · **Successor to:**
> `docs/fable-analysis/` (Opus 4.5, 2026-07-02, written at 32 migrations —
> still valid for its QR/scanner deep-dives; superseded where this layer
> restates state).
>
> **Authority:** same standing as the fable-analysis — binding for **session
> planning**; subordinate to `SOUL.md` and ZukaBibleV4. Nothing here amends
> the Bible; anything that must, goes through an ADR.

## What this is

A directing layer: the audited truth of where ZUKA stands (58 migrations,
22 SQL suites + a concurrency harness, a 4.4k-LOC Flutter client, 30 reviews),
what has gone wrong and how to correct it, and a set of build directives
written so that **cheaper/faster models (Opus 4.8, Sonnet 5) can execute them
faithfully** while Fable 5 is reserved for judgment work.

## The documents

| # | Document | What it directs |
|---|----------|-----------------|
| 00 | [Charter](00_CHARTER.md) | Authority, update protocol, how each model consumes this layer |
| 01 | [State of the Project](01_STATE_OF_THE_PROJECT.md) | The verified audit — docs, backend, frontend, tests, process — with grades and open debts |
| 02 | [Corrections](02_CORRECTIONS.md) | What we have been doing wrongly, with evidence and the fix for each |
| 03 | [API Constitution](03_API_CONSTITUTION.md) | The API structure, logic and conventions — current surface + how it grows |
| 04 | [Communication OS Directive](04_COMMUNICATION_OS_DIRECTIVE.md) | Build directive for `CONCEPT_Gathering_Communication_OS` (announcements / bulletins / Lost & Found) |
| 05 | [Million-Dollar Roadmap](05_MILLION_DOLLAR_ROADMAP.md) | The staged path from today to a venture-grade product, with exit criteria per stage |
| 06 | [Model Routing Playbook](06_MODEL_ROUTING_PLAYBOOK.md) | Which model runs which session/review, and why |
| 07 | [Token & Context Governance](07_TOKEN_CONTEXT_GOVERNANCE.md) | Agent/skill/plugin/MCP redirect + the context-economics rules; ships `docs/sessions/_CONTEXT_CAPSULE.md` |

## Reading order

- **A build session (Opus/Sonnet):** `_CONTEXT_CAPSULE.md` → its session prompt
  → the directive doc it cites. Do **not** load 01/02/05 into build sessions.
- **The founder planning:** 01 → 02 → 05.
- **A review session:** 02 (the failure patterns) + the review template.

> The city just came alive. This layer exists to make sure it launches.
