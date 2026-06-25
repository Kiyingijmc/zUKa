# ZUKA — Session Audit Index
> Append-only ledger of every Claude Code development session. One row per
> session, written at the conclusion gate. This is the project's build history
> at a glance — newest at the bottom. Do not edit past rows; corrections append
> a note. (Mirrors the Bible's append-only / provenance discipline.)

## How to read this
- **ID** — `S<NNN>`, referenced in prompts ("see S007").
- **Status** — DONE · BLOCKED · IN_PROGRESS · PLANNED.
- **Domain** — the architecture area (identity, ticketing, discovery, infra…).
- **Parent** — the session that wrote this session's prompt (audit lineage).
- Full prompts live in `docs/sessions/archive/`. The next prompt to run is
  always `docs/sessions/NEXT.md`.

## Conventions
- One task per session. Scope creep is recorded as a future session, never
  absorbed silently.
- A session reaches DONE only after explicit founder confirmation at the gate.
- BLOCKED is a valid, honest outcome — it records what's needed to unblock.

---

| ID | Date | Slug | Status | Domain | Outcome (one line) | Parent |
|----|------|------|--------|--------|--------------------|--------|
| S001 | 2026-06-25 | project-repo-init | PLANNED | infra | initialise the real ZUKA git repo + Supabase project skeleton | seed |

---

### Backlog (candidate future sessions — pulled from as the chain advances)
> Discovered work and obvious next steps land here so no idea is lost. A session
> promotes one of these into a real prompt at its conclusion gate.

- [ ] Supabase project bootstrap: enable extensions (pgmq, pg_graphql, postgis, pg_cron, pg_trgm) via migration
- [ ] Canonical schema v1: Person, Gathering, Venue, Ticket (Bible Vol 04) as forward-only migrations
- [ ] Append-only Event Store table + Outbox pattern (ADR-015)
- [ ] RLS trust-state invariant: trust_profile locked, human-readable view only (Vol 11/16)
- [ ] Go Live vertical slice — the 60-second proof (Vol 13)
- [ ] 3-tap checkout vertical slice — Flutterwave + MoMo (Vol 14)
- [ ] Zero-login discovery feed — FTS + PostGIS (Vol 15)
- [ ] DPPA 2019 consent fields in schema from day one (Vol 23)