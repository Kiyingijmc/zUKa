# ZUKA — Prompt Frameworks Reference

> Reach-for prompt structures for ZUKA development. These are aids, NOT mandatory
> ceremony — a one-line fix never needs a full framework. Use them when a task is
> complex enough that structure helps.
> Version 1.1 · reconciled to the 9 actual ZUKA agents (hyphenated filenames).

---

## The eight frameworks

```
RTF    Role · Task · Format            — who Claude is + what + how to format
SOLVE  Situation·Objective·Limitations·Vision·Execution — constrained problems
TAG    Task · Action · Goal            — fast, single-concern
RACE   Role·Action·Context·Expectation — feature work needing context
DREAM  Define·Research·Execute·Analyse·Measure — strategy, sprints, launches
PACT   Problem·Approach·Compromise·Test — trade-offs, debugging, consequences
CARE   Context·Action·Result·Example   — match a style/voice/pattern
RISE   Role·Input·Steps·Expectation    — messy input → structured output
```

---

## When to reach for each (not mandatory)

| Task type | Framework | Trigger signals |
|---|---|---|
| Feature request | RACE | "add", "build", "implement" |
| Constrained problem | SOLVE | "how should we", "best way to" |
| Quick / single task | TAG | short, one-concern |
| Agent authoring | RTF | activating or writing an agent |
| Strategy / planning | DREAM | "plan", "launch", "sprint" |
| Debug / trade-off | PACT | "fix", "investigate", "decide between" |
| Style / format match | CARE | "match this", "same as", "follow this pattern" |
| Notes → process | RISE | pasting raw notes/docs to structure |

If a prompt doesn't map cleanly and the cost of getting it wrong is high, ask one
clarifying question before proceeding.

---

## ZUKA domain → framework (reach-for)

```
payment_rails     → PACT   (trade-offs + NPS Act; Compromise = NPS Act · Flutterwave · idempotency · async-gap)
trust_os          → PACT   (consequences; RLS trust-state invariant)
smart_bucket_qr   → PACT   (rotating-token / matching-engine constraints explicit)
offline_sync      → SOLVE  (3G / 2GB-RAM / offline constraints lead)
event_discovery   → DREAM  (product vision, full lifecycle)
new_feature       → RACE   (Context = Bible volume + ADR + DRL level)
schema_change     → SOLVE  (forward-only + RLS + append-only events lead)
sprint_planning   → DREAM  (Measure = the 3 MVP proofs + DRL/CRL + Africa-first)
agent_authoring   → RTF    (Role + Task + Format)
revenue_model     → DREAM  (UGX/USD, Kampala → East Africa)
design_pass       → CARE   (match ZUKA_DESIGN_LIVING_DOC.md)
research          → RISE   (Bible → Supabase docs → Africa-market)
legal_compliance  → SOLVE  (Limitations = DPPA 2019 + NPS Act 2020)
debugging         → PACT   (specific problem, explicit test)
```

---

## Per-agent expected framework (the 9 real ZUKA agents)

```
zuka-backend          RACE (features) / SOLVE (architecture) — Context cites the Bible volume + ADR
zuka-security         PACT — Compromise = NPS Act · RLS invariant · rotating-token/HMAC · Flutterwave limits
zuka-reviewer         PACT — Problem = the Bible conflict; Test = which volume/section resolves it
zuka-tester           PACT — Compromise = Africa-first (3G, 2GB Android, offline); Test = regression + pass criteria
zuka-designer         CARE — Context = the Living Design Doc section; Result for the Person (not "user")
zuka-researcher       RISE — Steps = Bible first → Supabase docs → Africa-market; cited, never invented
zuka-legal            SOLVE — Limitations = DPPA 2019 · NPS Act 2020; output flags for Ugandan counsel
zuka-growth           DREAM — Measure = UGX/USD, conversion, retention; Kampala-first
zuka-reality-checker  PACT — Problem = the assumption challenged; Test = does it regress the 3 MVP proofs?
```

---

## Quick reference card

```
RTF   → who + what + format
SOLVE → constrained business problem
TAG   → fast, single-concern
RACE  → feature work + context
DREAM → strategy / sprint / launch
PACT  → trade-offs / debugging
CARE  → match a style / voice
RISE  → messy input → clean output
```

---

*Reference only. Frameworks serve clarity; they are not a tax on every prompt.*
*ZUKA Platform · Prompt Frameworks Reference · v1.1*