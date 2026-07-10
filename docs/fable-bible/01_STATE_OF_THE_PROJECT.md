# 01 — State of the Project (verified audit)

```
Edition       2026-07-10 · Fable 5
Method        Read from source: migrations, lib/, tests, session archive,
              review chain (RS001–RS026, RF001–RF004), doc tree, CI config.
              Working tree at audit time carried uncommitted F003 (identity
              provisioning) + auth-hardening files — noted where relevant.
Prior edition docs/fable-analysis/ (2026-07-02, at 32 migrations)
```

## 0 · Executive verdict

ZUKA is an unusually well-governed pre-launch codebase. The backend is
production-credible; the review culture is genuinely rare (30 written reviews
that caught real HIGHs, including RS024-F1 — a live money-path leak — before
launch). The Flutter client is young but built on disciplined rails. The
project's real risks are not code quality: they are **(a) launch has not
happened**, (b) a growing context/tooling tax on every session, and (c) a
handful of named debts that must close before real money and real users.

Grades (evidence in the sections below):

| Layer | Grade | One-line reason |
|---|---|---|
| Backend (schema/RPC/RLS) | **A** | 58 forward-only migrations; SECURITY DEFINER + effective-ACL-verified REVOKE discipline; append-only event store enforced by triggers |
| Backend tests | **A−** | 22 hard-fail SQL suites + a deterministic two-session concurrency harness; minus: suites run via psql scripts, CI coverage partial |
| Frontend (Flutter) | **B+** | 4,375 LOC, ADR-028-disciplined, single RPC wrapper w/ unified error language, real-device integration proofs; minus: thin surface (2 features), F003/F004 unfinalized |
| Security posture | **A−** | Trust non-exposure as RLS invariant, PIN throttle, QR rotation, offline-scan binding, webhook sig verification; minus: webhook sandbox verification + confirm-then-provision gap open |
| Documentation | **A− content / C+ economics** | Constitution+concepts+sessions are exemplary; but 4.7 MB across overlapping layers with duplication (see 02 §C) |
| Process | **A−** | Session/review chain with real teeth; minus: recurring unfinalized-session limbo, mixed working tree, tooling never ADR'd |

## 1 · The three sacred proofs — status

| Proof | Status | Evidence |
|---|---|---|
| 60-second Go Live | **PROVEN (real device)** | RF002: integration test drives real RPCs, `status=LIVE` in ≤60s, measured **1.7s** on a physical Infinix |
| Zero-login discovery | **PROVEN + defended** | RF001: no `.auth` anywhere in `lib/` on the discovery path; anon caps (S014); S026 re-verified vendor tiers cannot leak into the anon "from price" |
| 3-tap ticket | **BACKEND PROVEN, UI NOT BUILT** | `initiate_ticket_purchase → Flutterwave → confirm_ticket_payment` fully tested server-side (s007/s009/s010); no attendee purchase UI exists yet |

Proof 3's client is the single largest missing MVP artifact.

## 2 · Backend

**Inventory (from `supabase/migrations/`, 58 files):** event store
(append-only, UPDATE/DELETE/TRUNCATE triggers), person, venue (PostGIS),
gathering (lifecycle + ends_at NOT NULL), ticket (+tiers), trust_profile
(non-exposed), scanner_session (bcrypt PIN + throttle + rotation + offline
manifest w/ Bloom-filter hashes), vendor domain (company/team, terms + menu
templates w/ versioning, credentials, presence/feed/console, commission debt
ledger, tier crosswalk + S026 read-surface isolation), rate limiting (velocity
+ ZK429), pg_cron expiry sweep, `register_person` (F003, uncommitted at audit).
Edge Functions: `flutterwave-webhook` (+`verify.ts` with its own Deno test),
`initiate-flutterwave-payment`.

**What makes it strong** — these are now *house patterns*, enforced by reviews:
- Every privileged function: SECURITY DEFINER + explicit `REVOKE … FROM
  PUBLIC, anon` + `GRANT authenticated` + `auth.uid()` binding, verified by
  `has_function_privilege` (effective ACL, not the migration text).
- Every new table: `ENABLE` + `FORCE` RLS + explicit write REVOKE (closes the
  Supabase auto-grant trap).
- Events emitted as the **last** mutation (no rollback-eats-audit).
- Races closed with `FOR UPDATE` / advisory locks / partial UNIQUE indexes and
  **proven under real contention** on the S021 harness.
- Money: BIGINT minor UGX, server-side pricing, ZUKA never in the vendor
  money flow.

**Open backend debts (named, sourced):**
| Debt | Source | Severity |
|---|---|---|
| Flutterwave field names never verified vs live sandbox | R007-F6 | **Go-live blocker** |
| Settlement: **ADR-026 ACCEPTED** (Alt A organiser-direct subaccount split, 2026-07-04) — but counsel sign-off gate OPEN + organiser subaccount onboarding (Vol 14 Ch 13) unbuilt; **paid ticketing gated on both**; free/RSVP unblocked *(edition correction 2026-07-10: first print misstated this as an un-ruled candidate)* | R007-F1 → ADR-026 | **Before paid tickets** |
| Vendors have no in-app tier-discovery read path (`vendor_feed` reads presence, not open tiers) | RS026-F2 | Vendor-console prerequisite |
| S025 order-fee accrual not built | vendor design §9B | Phase-2 |
| EventStore PII erasure not ratified | candidate ADR-025 | Before growth (DPPA) |
| `vendor_company.reputation NUMERIC` dormant vs red line 1 | R011-F1 | Ruling before activation |

## 3 · Frontend (Flutter)

**Inventory:** 35 Dart files / 4,375 LOC. Features: discovery (City Pulse) and
organiser (sign-in/up, Go Live). Core: theme (Vol 25 tokens, bundled fonts —
no runtime font fetch, Africa-first), router, RPC layer.

**What makes it strong:**
- `ZukaRpcClient` — every RPC through one wrapper: 10s hard timeout, unified
  ZK-SQLSTATE→human-copy mapping, NO-CACHE list for admission verification
  (ADR-021) enforced structurally, Sentry breadcrumbs on unmapped codes.
- Dependency set constitutionally bounded (riverpod, go_router,
  supabase_flutter, sentry_flutter — pubspec comments cite the ADR per dep).
- Tests: 9 unit files + 3 integration tests that run on a **real device** and
  measure the sacred proofs, not mock theater.

**Gaps:** no attendee ticket purchase UI (proof 3), no scanner UI (ADR-023
client half), no FCM, no Mapbox surface; F003-F1 HIGH (confirm-then-provision
asserted in comments but not implemented — must fix/relabel before enabling
email confirmation); F004 `eagerError` offline-path fix owed; no Flutter-aware
review gate exists (RF004 tooling finding).

## 4 · Tests & CI

- SQL: s004–s022 suites, hard-fail (`RAISE EXCEPTION`) after the S015–S017
  NOTICE-only backports; teeth demonstrated (deliberate break → non-zero).
- Concurrency: `supabase/tests/s018_concurrency/` — deterministic two-session
  barrier (`pg_blocking_pids`), 7 scenarios incl. the register_person race.
- Deno: webhook signature verification test.
- Flutter: unit + real-device integration.
- CI: `.github/workflows/supabase-checks.yml` runs a from-scratch `db reset` +
  the full s004–s024 sweep on every push (since 2026-07-05). *Superseded by
  02 §E1 (2026-07-10): it had been silently RED since inception on an s014
  service_role-grant drift — fixed in `6faedad`; `flutter analyze`/`test` added
  in `c8fcc54`; s018 concurrency in CI still owed.*

## 5 · Documentation

Constitution (SOUL + 25-volume bible-v4 + ADR catalog), design space
(21 concept docs with an adjudication culture — self-ratifying external
proposals get voided), living design doc (609 lines), Flutter engineering
refs, session archive (26 S + 4 F sessions), 30 reviews, prior fable-analysis.
Content quality is exceptional. The problem is **economics**: 4.7 MB with
three overlapping architecture layers (bible-v4 420K canonical ·
canonical-volumes 1.1M legacy · single-file bible duplicate) and `_INDEX.md`
review rows that have grown into 500-word cells — every future session pays
that context tax. Corrections in 02 §C/§D.

## 6 · Process & governance

The session chain (one session = one task; frontmatter provenance; DoD +
standing DoD; gates; finalize-or-it-didn't-happen) plus the review chain
(RS/RF, oldest-first debt tracking) is the project's crown process jewel —
reviews have caught: PUBLIC-execute on write RPCs (R004-F1 HIGH), NOTICE-only
constitutional tests (R005-F1 HIGH), brute-forceable check-in PIN (R006-F1
HIGH), aggregator money posture (R007-F1), offline-sync gathering binding
(R012-N1 HIGH), vendor-tier read-surface leak (RS024-F1 HIGH). All fixed, not
waived.

Recurring process failures (full treatment in 02): unfinalized-session limbo
(S016, F003, F004); mixed working tree across concurrent sessions (RF003-F3);
builder-authored review (RS026, compensated but flagged); dev tooling adopted
without the ADR the constitution demands (R001-F5, candidate ADR-024 — open
since 2026-07-03).

## 7 · What is NOT built (correctly dormant — keep it that way)

Trust scoring (DRL 2), relationship graph, personalization, fairness floor,
Memory OS realization, AI Twin, Opportunity OS, federation, wallet (frozen),
secondary marketplace (post-launch + ADR-029 gated), ticket transfer engine
(specified, unbuilt — the RS-triaged premise), Communication OS (new concept,
Phase A post-launch).
