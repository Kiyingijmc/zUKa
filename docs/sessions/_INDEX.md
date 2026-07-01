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
| S001 | 2026-06-25 | project-repo-init | DONE | infra | git init, first commit (102 files), .gitignore, supabase init scaffold, SOUL.md, 4 subagents | seed |
| S002 | 2026-06-25 | supabase-extensions-eventstore | DONE | infra | enabled pgmq/pg_graphql/postgis/pg_cron/pg_trgm; domain_events table with ADR-015 append-only enforcement (UPDATE+DELETE+TRUNCATE blocked) | S001 |
| S003 | 2026-06-30 | canonical-schema-v1 | DONE | infra | Person + Venue + Gathering + Ticket as forward-only migrations; 20/20 tests pass; zuka-reviewer PASS all 12 checks; DPPA consent fields live; domain_events.recorded_by FK backfilled | S002 |
| S004 | 2026-06-30 | go-live-slice | DONE | ticketing | 5 SECURITY DEFINER RPCs (create/publish/go_live/discovery_feed/issue_ticket) + gathering RLS + security addendum (REVOKE ALL on person/ticket/venue/domain_events; domain_events RLS); all 3 MVP proofs pass | S003 |
| S005 | 2026-06-30 | rls-identity-layer | DONE | identity | RLS on person/ticket/venue; auth.uid() binding in 4 mutating RPCs; trust_profile table (6 dimensions, default-deny, seed RPC); 19/19 verification tests pass; security HIGH finding resolved (seed_trust_profile PUBLIC execute) | S004 |
| S006 | 2026-06-30 | scanner-checkin | DONE | ticketing | scanner_session table (bcrypt PIN); create_scanner_session RPC (organiser-only, REVOKE PUBLIC+anon); check_in_ticket RPC (anon-callable via PIN, ISSUED→CHECKED_IN); TicketCheckedIn + AttendanceSeedRecord events; 12/12 tests pass; security PASS; MVP Proofs 1+2+3 end-to-end | S005 |
| S007 | 2026-06-30 | payments-flutterwave | DONE | ticketing | gathering_tier table; initiate_ticket_purchase (server-side price) + confirm_ticket_payment (webhook-only, idempotent) RPCs; flutterwave-webhook + initiate-flutterwave-payment Edge Functions (Flutterwave v3, verif-hash signature + defense-in-depth verify call); issue_ticket direct-issue path closed; 22/22 tests pass; security 1 HIGH+4 MED+3 LOW all fixed (rollback-eats-audit-event bug, PII-in-logs, silent-ack-on-parse-failure); MVP Proofs 1+2+3 end-to-end via real payment flow | S006 |
| S008 | 2026-07-01 | discovery-tiers-geo | DONE | ticketing | create_tier RPC (organiser-only, 8-tier cap, auth.uid()-bound); discovery_feed +min_price_ugx; new discovery_feed_nearby (proximity+freshness composite score, Live Now/ranked/digital-only sections, server-side radius auto-widen 5→10km→city-wide, PostGIS via extensions schema); 20/20 new tests + 20/20+26/26 S006/S007 non-regression; zuka-reviewer PASS (2 non-blocking flags); founder self-review caught+fixed a section-ordering bug and a PL/pgSQL RETURNS TABLE ambiguous-column gotcha (saved to memory) | S007 |

---

### Backlog (candidate future sessions — pulled from as the chain advances)
> Discovered work and obvious next steps land here so no idea is lost. A session
> promotes one of these into a real prompt at its conclusion gate.

- [✓ S002] Supabase extensions (pgmq, pg_graphql, postgis, pg_cron, pg_trgm) + append-only Event Store (ADR-015)
- [✓ S003] Canonical schema v1: Person, Gathering, Venue, Ticket (Bible Vol 04) as forward-only migrations
- [→ S004] Go Live vertical slice — organiser creates a Gathering, it becomes discoverable, guest buys a ticket via MoMo (3-tap checkout); proves the three MVP proofs end-to-end
- [ ] RLS policies — trust-state invariant, person role, anon role (Vol 11/16; requires identity layer live)
- [ ] Trust OS schema seed — trust_profile table, six dimensions, pyramid levels (Vol 11; DRL-1 after data flows)
- [ ] Zero-login discovery feed — FTS + PostGIS proximity queries (Vol 15)
- [ ] Persona table — FK from gathering.organiser_id and person relationship (Vol 08 Ch6)
- [✓ S007] Gathering tier table — per-tier pricing; payment flow (initiate/confirm RPCs + Flutterwave webhook)
- [✓ S008] Organiser tier admin (create_tier) + proximity/freshness discovery feed (discovery_feed_nearby)
- [→ S009] pg_cron sweep — expire abandoned PAYMENT_PENDING tickets, release gathering_tier capacity (S007 watch-out, deferred twice)
- [ ] Discovery feed latency load test — EXPLAIN ANALYZE against ≥1000 gatherings; ≤3s-on-3G budget unverified (S008 watch-out)
- [ ] Rate-limiting on ticket-purchase initiation (S007 zuka-security finding, deferred)
- [ ] Verify Flutterwave webhook field names against a real sandbox event before production traffic (S007 watch-out; needs sandbox account)
- [ ] ADR-021 formal registration — Flutterwave v3 pinning + RPC/Edge-Function split (draft in S007 archive; founder to assign correct number)
- [ ] ticket_type crosswalk column on gathering_tier (S007 gap, reflagged S008 — needs a session allowed to touch initiate_ticket_purchase)
- [ ] Vol 14 Ch15 Master Event Registry — 4 events behind (TrustProfileSeeded, ScannerSessionCreated, PaymentIntentFailed, GatheringTierCreated)
- [ ] Memory table — for ticket.memory_id post-check-in (Vol 10)
- [ ] Discovered: supabase db reset / db diff CLI not usable on this WSL2 machine (Docker health-check timing); migrations must be applied via psql directly