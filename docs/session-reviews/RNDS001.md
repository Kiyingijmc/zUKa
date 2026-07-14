# RNDS001 — Independent Review of NDS001 (project-audit-and-ci-hardening)

```
review_track:  NDS
review_target: NDS001
session_id:    NDS001
session_name:  project-audit-and-ci-hardening
date:          2026-07-14   (retrospective; NDS001 finalized 2026-07-11)
type:          independent security + reviewer pass (NDS001's own gates were INLINE)
verdict:       CONCERNS — 0 Critical, 1 HIGH, several retrospective carries
```

## Why this review was owed
NDS001 (the first founder-directed NDS session) ran a full-project audit + CI/test-infra
hardening + governance-doc sync. Its gates were **inline**, not independent subagents —
so an independent security + reviewer backstop was owed (RNDS001). This pass supplies it,
against source + the live DB (all 81 migrations present). Findings are retrospective
carries (the work is merged), not merge-blocks.

## The NDS001 delta itself — PASS (both reviewers, live-verified)
`6faedad` (hygiene migration `20260710130000`) + companions ship **clean**:
- **Trust-state non-exposure holds** — `anon`/`authenticated` denied SELECT/INSERT/UPDATE on
  `trust_profile`; `has_column_privilege` false for all 12 columns incl. every raw dimension.
- **FORCE-RLS backfill confirmed** — all 10 foundation tables `relrowsecurity=t AND
  relforcerowsecurity=t` (incl. `trust_profile`); closes the owner-bypass leg of the
  auto-grant trap, uniform invariant. Strengthens, never weakens.
- **R004-F1 REVOKE effective + not over-revoked** — `create_gathering`/`publish_gathering`/
  `go_live`: anon=false, authenticated=true, service_role=false. Discharges the R004-owed residual.
- **`service_role` on discovery feeds** — correct (PostgREST server-key path; zero-login MVP
  Proof 2), no over-grant.
- **`13dc6f6` twin re-grant** — on a runtime TEST artifact (`_issue_pending_ticket_teeth`), not
  the production engine (which stays owner-only). No real function lost a grant.
- **Forward-only** discipline intact; **first green CI run in project history (2026-07-10)** is
  real and structurally corroborated (CI does `db reset` clean-apply → full SQL sweep →
  concurrency harness → `fn_drift_guard`); the concurrency harness is genuinely a CI step.
- **E1a** ("red CI = stop-the-line") ratified in the correct governance doc
  (`docs/fable-bible/02_CORRECTIONS.md §E1a`), matches how the chain now operates.
- **No constitutional deviation**, no locked-terminology substitution, no money/event-store touch.

## Findings

### [HIGH] `seed_trust_profile` anon-reachable via an ineffective REVOKE (audit missed it, within its own charter)
- **Where:** definition `supabase/migrations/20260630160005_trust_profile.sql:97`; ineffective
  revoke at `:163` — `REVOKE EXECUTE … FROM anon, authenticated;` (never `FROM PUBLIC`).
- **Live ACL:** `{=X/postgres,postgres=X/postgres}` — the empty-grantee `=X` is PUBLIC, so
  `has_function_privilege` = **true** for anon/authenticated/service_role. Verified live, not
  from REVOKE text. The **only** SECURITY DEFINER function on the DB with this PUBLIC leak
  (swept 1-of-1). Pre-existing since 2026-06-30 — NOT introduced by NDS001, but squarely inside
  its chain-wide grant-hygiene charter (the exact auto-grant trap it fixed for R004-F1).
- **Exposure:** anon with a valid `person.id` UUID can seed a 0-default trust profile at
  pyramid_level 1, back-link + version-bump that `person` row, and inject one forged-attribution
  `TrustProfileSeeded` event (`recorded_by` = victim's own id) into the append-only ledger →
  corrupts trust/identity-graph provenance (a "cannot be rebuilt" Crown Jewel). Bounded (needs a
  real UUID — random, not enumerable here; idempotent — can't overwrite; can't elevate or read
  trust) → HIGH, not Critical. **Escalates toward Critical if person UUIDs ever become enumerable.**
- **Fix (trust_os domain — route zuka-security + zuka-reviewer):** a forward-only migration
  `REVOKE EXECUTE ON FUNCTION public.seed_trust_profile(UUID) FROM PUBLIC;` + a test asserting
  `has_function_privilege('anon', …)` = false. `register_person` (postgres-owned) calls it
  internally as owner (`20260710090000_fn_register_person.sql:142-144`) — unaffected. Logged as
  backlog `revoke-seed-trust-profile-from-public`.

### [LOW] Trigger functions carry cosmetic PUBLIC EXECUTE
`domain_events_append_only`, `commission_debt_ledger_append_only`, `set_updated_at` show anon
EXECUTE=true (default PUBLIC on trigger fns). Not RPC-reachable, `RETURNS trigger`, no-op if
called directly. Informational; a `REVOKE FROM PUBLIC` would tidy the ACL surface, no behaviour change.

### [LOW / carry] Concurrency-in-CI thin history + E1a not mechanized
The two-session harness had only ~2 green CI runs at finalize; watch for flakiness under the
barrier on the hosted runner. E1a is ratified but relies on human discipline + a reviewer sweep
step — a finalize-time CI-status check (`_TEMPLATE §5` hook) would harden it (the exact failure
that produced the five-day silent-red).

### [LOW / carry — reviewer C1] Governance-doc sync lag
NDS001's `b9c2714` wired the concurrency harness into CI, but two docs still say it's "owed":
`docs/fable-bible/01_STATE_OF_THE_PROJECT.md:111` and `05_MILLION_DOLLAR_ROADMAP.md:39-40`.
The E1 root-cause prose was updated; the "still owed" follow-on tail wasn't struck. Recommend
striking both (the exact doc-drift class the register tracks).

### [cosmetic] Migration header cites "ADR-015" for forward-only-migrations; forward-only is its
own locked CLAUDE.md rule (ADR-015 governs the append-only event store). Discipline correct,
citation imprecise.

## Bottom line
NDS001's shipped work is clean and strengthens the RLS/grant posture; CI-green is real. The
independence backstop earned its keep with the single **HIGH** (`seed_trust_profile` — a
pre-existing trust-graph exposure the inline audit missed) → routed to a small trust_os fix
session. Carries C1–C5 are retrospective.
