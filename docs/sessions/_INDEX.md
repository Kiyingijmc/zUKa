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
| S009 | 2026-07-02 | payment-expiry-sweep | DONE | ticketing | expire_pending_tickets RPC (SECURITY DEFINER, reuses EXPIRED status, releases gathering_tier capacity, emits PaymentIntentExpired) + pg_cron schedule (*/5 * * * *); race safety via FOR UPDATE re-check semantics, empirically proven; 10/10 new tests + 20/20+26/26+24/24 S006/S007/S008 non-regression; EXPLAIN ANALYZE at 1500-gathering volume confirmed GIST index usage, no perf problem found; Vol14 Ch15 registry updated same-commit; **no zuka-* subagent gates invoked this session (flagged, not glossed over)** | S008 |
| S010 | 2026-07-02 | rate-limiting-purchase-initiation | DONE | ticketing | velocity check on initiate_ticket_purchase (person_id key, 10min/5-call, windowed COUNT over new domain_events index, ZK429 rejection); Edge Function deliberately not separately gated (documented reasoning); Vol14 Ch15 registry: PaymentIntentFailed+ScannerSessionCreated added same-commit; 11/11 new tests (hard-fail) + 20/20+26/26+24/24+14/14 S006-S009 non-regression (95 total); zuka-security MEDIUM (TOCTOU race) found+fixed via pg_advisory_xact_lock; zuka-tester HIGH (NOTICE-only assertions) + LOW (untested filter) found+fixed; zuka-reviewer PASS — all three subagent gates actually run this time (closes S009's flagged process gap) | S009 |
| S011 | 2026-07-02 | vendor-marketplace-foundation | DONE | ticketing | Prerequisite (gathering.ends_at NOT NULL + grace_window_minutes) + Session A (vendor_company/vendor_team/vendor_team_member + RLS + create_vendor_company()/create_vendor_team()); 17/17 new tests (hard-fail) + full S006-S010 non-regression (patched for new ends_at requirement); zuka-reviewer found+fixed a real MVP-Proof-1 regression (create_gathering() never supplied ends_at); zuka-security found+fixed a PII leak ([MED]x2: owner_person_id/momo_number visible to all team members, not just owner) via a new get_vendor_company() curated-read function; a genuine 3-way circular RLS recursion (found by this session's own test suite) fixed and generalized as ADR-022; QR rotation (C2) correctly stayed deferred | S010 |
| S012 | 2026-07-03 | offline-scanner-foundation | DONE (reviewed → R012 `ff440f1` PASS) | offline_sync | Prerequisite C2 (QR rotation: rotate qr_token on ISSUED in confirm_ticket_payment; NULL + one-way redeemed_token_fp on CHECKED_IN in check_in_ticket; qr_token made nullable) + offline foundation O1/O2 (scanner_manifest = Bloom **pre-filter** + exact ticket_hashes[] **authority**/fail-secure + capacity snapshot; offline_scan_log; generate/download/sync RPCs, 5-way reconciliation, overrun tolerated per ADR-014); **ADR-023** freezes the SHA-256 bloom bit-position client/server contract (reference hashtext/bit-varying::bytea sketch rejected — non-reproducible off-Postgres / cast doesn't exist); 21 hard-fail tests + waived abuse-case [17] + S006 non-regression; **all 4 subagent gates ran** — zuka-backend caught+FIXED a HIGH (N1: offline sync missing gathering binding → cross-gathering ticket burn, re-proven by test [18]; N2-N4 fixed, N5 deferred); zuka-security PASS-WITH-NOTES (PIN brute-force [MED] founder-waived **R006-F1 → S013**, abuse-case test [17]); zuka-reviewer no ADR deviations; zuka-tester adequacy PASS (+4 coverage tests). **R012 master review DONE** (`ff440f1`, PASS) — F1/F2/F3 → S013 | S011 |

---

### Backlog (candidate future sessions — pulled from as the chain advances)
> Discovered work and obvious next steps land here so no idea is lost. A session
> promotes one of these into a real prompt at its conclusion gate.

- [→ S013 · ACTIVE — `NEXT.md`] Offline-scanner + PIN check-in **security hardening** (from R012): PIN velocity/lockout as a shared primitive (R006-F1/R012-F2, W-S012-1) · `scanned_at` clamp to `[starts_at, now]` incl. the expiry check (R012-F1/W-S012-3) · `s006` hard-fail back-port (R012-F3) · fp-not-raw-token in `offline_scan_log` (W-S012-2). Scope-fenced: NO Phase 3/4, NO Vendor B, NO payments/discovery surface, NO ADR-026.
- [ ] Vendor Session B — credential + activation, extends `check_in_ticket()` (queued behind S013; do it once the PIN surface is locked).
- [ ] Offline Phase 3 — gate_id/role/heartbeat/`supervisor_override()` (doc 08 §9: only when multi-gate events are near — dormant-ahead-of-gate until then).
- [ ] Payments/discovery consolidation — `tx_ref` index (R007-F2) + anon discovery-feed caps (R004-F4/R008-F1); separate surface from S013.
- [✓ S002] Supabase extensions (pgmq, pg_graphql, postgis, pg_cron, pg_trgm) + append-only Event Store (ADR-015)
- [✓ S003] Canonical schema v1: Person, Gathering, Venue, Ticket (Bible Vol 04) as forward-only migrations
- [→ S004] Go Live vertical slice — organiser creates a Gathering, it becomes discoverable, guest buys a ticket via MoMo (3-tap checkout); proves the three MVP proofs end-to-end
- [ ] RLS policies — trust-state invariant, person role, anon role (Vol 11/16; requires identity layer live)
- [ ] Trust OS schema seed — trust_profile table, six dimensions, pyramid levels (Vol 11; DRL-1 after data flows)
- [ ] Zero-login discovery feed — FTS + PostGIS proximity queries (Vol 15)
- [ ] Persona table — FK from gathering.organiser_id and person relationship (Vol 08 Ch6)
- [✓ S007] Gathering tier table — per-tier pricing; payment flow (initiate/confirm RPCs + Flutterwave webhook)
- [✓ S008] Organiser tier admin (create_tier) + proximity/freshness discovery feed (discovery_feed_nearby)
- [✓ S009] pg_cron sweep — expire abandoned PAYMENT_PENDING tickets, release gathering_tier capacity (S007 watch-out, deferred twice)
- [✓ S009] Discovery feed latency load test — EXPLAIN ANALYZE against 1500 gatherings/1200 venues; GIST index confirmed in use, ≤3s-on-3G budget met at DB layer, no problem found (S008 watch-out)
- [✓ S010] Rate-limiting on ticket-purchase initiation (S007 zuka-security finding, deferred through S007/S008 — founder-prioritized 2026-07-02: "the only candidate with a real security consequence that gets worse with time")
- [✓ S010] Vol 14 Ch15 Master Event Registry — PaymentIntentFailed (S007) + ScannerSessionCreated (S006) registered same-commit as S010's migration
- [✓ S011] Vendor marketplace, Route A, Prerequisite + Session A — gathering.ends_at NOT NULL + grace_window_minutes; vendor_company/vendor_team/vendor_team_member + RLS; create_vendor_company()/create_vendor_team()
- [ ] ticket_type crosswalk column on gathering_tier (S007 gap, reflagged S008; founder 2026-07-02: defer to the vendor build) — belongs to vendor Session D (register_vendor_credential() wraps initiate_ticket_purchase()), NOT S011 (Prerequisite+Session A doesn't touch initiate_ticket_purchase) — S010 record corrected this
- [ ] Verify Flutterwave webhook field names against a real sandbox event before production traffic (S007 watch-out; needs sandbox account)
- [ ] ADR-021 formal registration — Flutterwave v3 pinning + RPC/Edge-Function split (draft in S007 archive; founder to assign correct number)
- [ ] Memory table — for ticket.memory_id post-check-in (Vol 10)
- [ ] Discovered: supabase db reset / db diff CLI not usable on this WSL2 machine (Docker health-check timing); migrations must be applied via psql directly
- [✓ S010] no zuka-* subagent gates were invoked during S009 despite NEXT.md §3 naming all three — S010 closed this process gap by actually invoking zuka-security/zuka-reviewer/zuka-tester, which found and fixed a real TOCTOU concurrency bug and weak (NOTICE-only) test assertions
- [ ] Discovered S010: retrofit S006-S009's test suites from NOTICE-only ([PASS]/[FAIL] logged but not enforced) to hard-fail (RAISE EXCEPTION on defect) — a codebase-wide convention change, not scoped to any one session; S010's own new suite was hardened, the four older ones were not
- [ ] Discovered S010: two-session concurrency test harness (dblink/pg_background) to actually exercise the pg_advisory_xact_lock contention path added in S010 — currently only inferred correct by static zuka-security review, never exercised by a real concurrent test
- [ ] Discovered S010 (zuka-security, accepted not fixed): the rate-limit budget counts all PaymentIntentCreated attempts in-window, including ones that later expired/failed, not just currently-pending ones — judged correct anti-flood behaviour, not a bug, but worth re-confirming once real usage data exists
- [✓ S012] Offline scanner mode (Scanner Pro) — docs/fable-analysis/08_scanner_pro_deep_analysis.md Finding O1+O2 (CRITICAL): scanner_manifest + Bloom pre-filter + exact ticket_hashes[] authority, offline_scan_log, generate/download/sync_offline_scans(); Phase 1 only — Phase 3 (gate/role/heartbeat) + Phase 4 (JWT) remain
- [✓ S012] QR token rotation (Fable Five Finding C2, HIGH) — shipped as S012's Prerequisite (rotate on ISSUED, NULL+redeemed_token_fp on CHECKED_IN); manifest embeds post-rotation tokens per doc 08 §10
- [ ] **W-S012-1 → S013 (founder waiver, R006-F1)** PIN brute-force on anon manifest endpoints (download/sync) is unmetered — velocity/lockout (S010 windowed-COUNT pattern) + Cloudflare edge limit; abuse-case test [17] already exists and **S013 must flip it**. Priority: before real-event load (gate revenue integrity)
- [ ] W-S012-2 → S013 [LOW] offline_scan_log.qr_token stores raw token cleartext — consider fp(token); NOTE coupling: sync DUPLICATE-detection EXISTS query matches on that column, must change in lockstep (zuka-reviewer)
- [ ] W-S012-3 → S013 [LOW] sync_offline_scans trusts client scanned_at (back-dates AttendanceSeedRecord) — clamp to gathering/generated_at window, flag out-of-window for a human (ADR-014)
- [ ] W-S012-4 → S013 [LOW, zuka-backend N5] server-side manifest valid_until / session expires_at not enforced on download/sync (client-only today) + tester-gap-6 admitted_count reconciliation read-back test
- [ ] **R012 owed** — S012 landed DONE via build-session gates only (not the independent master review every S001–S011 got); head of the review-debt queue
- [ ] Vendor Session B (credential + activation, extends check_in_ticket()) — resequenced after S012, not superseded; depends on S011 (done) + Session C ordering per DESIGN_Vendor_Marketplace.md §7
- [ ] Discovered S011 (zuka-reviewer, fixed in-session): create_gathering() never supplied ends_at — would have broken on any call after the ends_at NOT NULL migration landed; fixed via p_ends_at param, but flag for zuka-reality-checker before any Go-Live path ships, per reviewer's own recommendation
- [ ] ADR-022 (SECURITY DEFINER helper for circular RLS recursion) — written S011; any future multi-party entity (Vol 08/09 territory) should consult it before writing cross-referential RLS from scratch

---

## Review Sessions (R-series)

A parallel chain of **master-engineering review passes** that audit a build
session's prompt, results, and output. Runs on Opus 4.8 (primary) or Fable 5.
Template: `_REVIEW_TEMPLATE.md`. Reports land in `../session-reviews/`. Reviews
flag and propose — they never ship the target's feature or edit the constitution.

| R# | Date | Target | Status | Verdict | Report |
|----|------|--------|--------|---------|--------|
| R001 | 2026-07-03 | S001 | DONE | PASS (concerns: gate-integrity + auditability) | [S001_review.md](../session-reviews/S001_review.md) |
| R002 | 2026-07-03 | S002 | DONE | PASS (concerns: untested invariant + DPPA/append-only) | [S002_review.md](../session-reviews/S002_review.md) |
| R003 | 2026-07-03 | S003 | DONE | PASS (strongest so far; concerns: ticket_ref entropy + untested foundation) | [S003_review.md](../session-reviews/S003_review.md) |
| R004 | 2026-07-03 | S004 | DONE | PASS w/ HIGH (SECURITY DEFINER PUBLIC-execute trap) | [S004_review.md](../session-reviews/S004_review.md) |
| R005 | 2026-07-03 | S005 | DONE | PASS w/ HIGH (trust-invariant test is NOTICE-only) | [S005_review.md](../session-reviews/S005_review.md) |
| R006 | 2026-07-03 | S006 | DONE | PASS w/ HIGH (anon check-in PIN brute-forceable) | [S006_review.md](../session-reviews/S006_review.md) |
| R007 | 2026-07-03 | S007 | DONE | PASS w/ MED (best-engineered; NPS-Act money-routing gap) | [S007_review.md](../session-reviews/S007_review.md) |
| R008 | 2026-07-03 | S008 | DONE | PASS (clean; carry-forward patterns only) | [S008_review.md](../session-reviews/S008_review.md) |
| R009 | 2026-07-03 | S009 | DONE | PASS w/ concerns (no gates ran; TTL bug survived) | [S009_review.md](../session-reviews/S009_review.md) |
| R010 | 2026-07-03 | S010 | DONE | PASS (clean; verified the fixes are real) | [S010_review.md](../session-reviews/S010_review.md) |
| R011 | 2026-07-03 | S011 | DONE | PASS (security-maturity peak) + CHAIN SUMMARY | [S011_review.md](../session-reviews/S011_review.md) |
| R012 | 2026-07-04 | S012 | DONE | PASS (gate caught N1 HIGH — fixed) | [S012_review.md](../session-reviews/S012_review.md) |

> **R012 headline** — S012 (offline-scanner-foundation) is the first session under the new §4a Standing DoD, and it earned it: the mandated `zuka-backend` gate caught a genuine **HIGH (N1)** — offline sync resolved a live token with no gathering binding, so a foreign gathering's ticket could be burned/mis-attributed — that the green suite AND the `zuka-security` PASS both missed. **Fixed, not waived** (both sync lookups now bound to the session gathering, `fn_scanner_manifest.sql:320-321,398-399`; test [18]). Frozen ADR-023 hash consistent across generate/check-in/sync (SHA-256 of `uuid::text`); qr_token never enters the event store; FOR UPDATE serialises syncs; ADR-014 overrun-tolerated. vs `0230e26`. **F1 (MED)**: client `scanned_at` gates the *expiry-admission* decision (`:325`), not just the seed → back-dating admits an expired token; S013 clamp (W-S012-3) must cover expiry, not only the seed. **F2 (MED, = escalated R006-F1, #1 open item)**: the un-metered 6-digit PIN now guards 3 anon endpoints and `download_scanner_manifest` returns the whole `ticket_hashes[]` authority — blast radius grew; founder-waived to S013 (W-S012-1) with abuse-case test [17]. **F3 (MED)**: s006 (tests the modified `check_in_ticket`) still NOTICE-only (0 exceptions/59 notices) — s012 hard-fails (36) but the back-port debt is unpaid. ✅ **REVIEW DEBT CLEAR** — S001–S012 all reviewed in order; R013 due when S013 lands. Top S013 spine: PIN throttle (shared primitive), scanned_at clamp, s006 back-port; carried: ADR-026 settlement.

> **R011 headline** — S011 is the security-maturity peak: ADR-022 circular-RLS primitive; `get_vendor_company()` scopes momo_number/owner to the owner only (after rejecting 2 wrong approaches, PG-17.6-verified); momo kept OUT of the event store (PII-by-reference); both gates caught real bugs; s011 hard-fails (23 exceptions). vs `bcfc8cf`. **F1 (MED, dormant)**: `vendor_company.reputation NUMERIC(3,2)` needs a ruling vs SOUL red line 1 ("trust never a number") before activation. **R011 also carries the S001–S011 cross-cutting summary.** ✅ **REVIEW DEBT CLEAR** — R001–R011 reviewed every DONE session in order; only S012 remains (not DONE → R012 when it lands). Top open items: R006-F1 check-in PIN (HIGH), R007-F1 ticket settlement (ADR-026), foundational NOTICE-only tests. ADRs proposed: 024/025/026.

> **R010 headline** — S010 is the "close the process gaps" session and its claims verify: all 3 gates re-ran (closes S009-F1), the TOCTOU is correctly fixed (pg_advisory_xact_lock before COUNT), and s010 genuinely hard-fails (14 RAISE EXCEPTION vs 0 in s005/6/8/9). vs `f41414a`. **F1 (MED)**: the NOTICE-only fix is **forward-only** — s005/s006/s008/s009 still 0 RAISE EXCEPTION, so the foundational trust/scanner/expiry tests still can't fail; back-port needed. F2 (LOW): 32-bit hashtext advisory-lock key → rare cross-Person false contention (not a correctness bug). F3 positive: all 3 gates fired and each caught something real — the reference example vs S009. Debt: **S011** — then S012.

> **R009 headline** — S009's engineering reasoning is top-tier (correct REVOKE FROM PUBLIC, sound FOR UPDATE race analysis, excellent ADR-014 argument, event registered same-commit); vs `ea78e12`. But it ran **no zuka-* gates** (self-flagged) and the audit finds the class of bug they'd catch. **F1 (MED, process)**: mandated zuka-backend/tester/security gates skipped on a money/state-transition session. **F2 (MED)**: cron uses default 30-min TTL, shorter than real MoMo confirmation + Flutterwave retry (~90 min) → a paid buyer's ticket can be EXPIRED mid-payment; confirm then hard-raises (money collected, no ticket, manual reconciliation). Raise TTL + add EXPIRED recovery path. **F3 (MED)**: "race safety proven" rests on a NOTICE-only assertion (0 RAISE EXCEPTION). F4 unbatched sweep. Debt: S010, S011, then S012.

> **R008 headline** — S008 is disciplined DRL-aware work: correct trap-#4 RETURNS-TABLE fix (documented), create_tier grant hygiene + FOR-UPDATE 8-tier cap, PostGIS radius auto-widen, and an explicit 2-signal rank that refuses DRL-3 relevance; verified vs `77aecb5`. No new HIGH. **F1 (MED, carries R004-F4, 3rd instance)**: anon `discovery_feed_nearby` has unbounded `p_limit_n` and returns live_now/digital_only with NO limit → clamp anon feeds (standing "bounded anon reads" rule). **F2 (MED, carries R005-F1)**: s008 test NOTICE-only (0 exceptions) — the real bugs were caught by founder self-review, not the test. Debt: S009, S010, S011, then S012.

> **R007 headline** — S007 is the best-engineered session (constant-time sig + server-to-server verify + verified-values-to-RPC + no-PII-logs + loud-fail; server-side pricing; perfected grant hygiene; **trap-#3 rollback-eats-audit fix verified real**); vs `3cdcc62`. **F1 (MED, HIGH-conformance)**: `initiate-flutterwave-payment` posts ticket amounts under ZUKA's key with NO subaccount/split → ticket revenue collects into ZUKA's account = NPS-Act **aggregator posture**; decide settlement (subaccounts) before real money → candidate **ADR-026** + zuka-legal. **F2 (MED)**: no index on `attributes->>'tx_ref'` → payment webhooks full-scan `ticket`. F3 (LOW) lossy status mapping. F4: s007 test 1 exception/36 notices. F6: Flutterwave field names unverified vs live sandbox (go-live gate). Debt: S008…S011, then S012.

> **R006 headline** — S006 scanner design is strong (correct REVOKE FROM PUBLIC, FORCE RLS, contextual-blind PIN, bcrypt, Outbox); verified vs `bc7ecdf`. **F1 (HIGH, OPEN on HEAD)**: `check_in_ticket` is anon-granted and guards physical entry with a 6-digit PIN but has NO rate-limit/lockout/attempt-counter and default (low) bcrypt cost → brute-forceable (10⁶); never mitigated. **F2 (MED, OPEN)**: status oracle — ticket existence/status/UUID leaked in errors BEFORE PIN auth. **F3 (MED, carries R005-F1)**: s006 test NOTICE-only (0 RAISE EXCEPTION). F4: QR rotation deferred (per Scanner-Pro concept). Debt: S007…S011, then S012.

> **R005 headline** — S005 designs the trust non-exposure invariant well (3-mechanism: REVOKE ALL + default-deny RLS + service_role BYPASSRLS) and closed S004's auth.uid HIGH; verified vs `fb408bf`. **F1 (HIGH)**: the 466-line s005 test is NOTICE-only (24 `[FAIL]` notices, 0 RAISE EXCEPTION) — a trust-exposure breach or impersonation success prints `[FAIL]` but exits 0; the constitutional invariant's test can't fail. Regression from s004's `_assert`; systemic (s006 too). **F2 (HIGH-if-confirmed/PLAUSIBLE)**: `seed_trust_profile` REVOKE targets `anon,authenticated` not `PUBLIC` — likely still executable via the PG default PUBLIC grant (later migrations use `FROM PUBLIC`); untested. **F3 (MED, still OPEN)**: gathering DRAFT visibility never tightened. Debt: S006…S011, then S012.

> **R004 headline** — S004 is strong (Outbox+search_path+FOR UPDATE+table hardening, first real test), verified vs `806f413`/`cff3be4`. **F1 (HIGH)**: the 4 write RPCs GRANT to authenticated but never REVOKE EXECUTE FROM PUBLIC → anon-callable (known-trap #1); the security gate + s004 test both missed it (test checks direct-INSERT denial, not RPC execute). Discovered at S005 ("privilege trap"); auth.uid() rebind mitigates the exploit, but create/publish/go_live are **still PUBLIC on HEAD** (residual, needs one REVOKE migration). **F3 (MED, open)**: `gathering.auth_select_all USING(true)` lets any authenticated user read every organiser's DRAFTs — never tightened. F4 (LOW): discovery_feed limit unbounded. Debt: S005…S011, then S012.

> **R003 headline** — S003 canonical schema is exemplary (every column Bible-cited, deferred work recorded), verified vs `686ab1d`. F1 (MED): `ticket_ref` default has only 32-bit entropy → unique-violation insert failures ~65k tickets, widen it. F2 (MED, escalated): the whole foundation (S002 event store + S003 entities) has NO committed tests despite claimed "20/20" — commit s002/s003 tests. F3 (LOW): drop 2 redundant indexes (venue.slug, ticket.qr_token). F4 reinforces ADR-025 (recorded_by RESTRICT ⇒ erasure = redaction). Debt: S004…S011, then S012.

> **R002 headline** — S002 append-only Event Store is exemplary (3 triggers incl. TRUNCATE, verified vs `2462c44`). Top fix: commit a re-runnable test for the ADR-015 invariant (F1) — it was live-verified once but nothing guards it. Authored `CONCEPT_EventStore_PII_Erasure.md` for the append-only ⋂ DPPA-erasure tension (F2) → candidate **ADR-025**. Debt remaining oldest-first: S003…S011, then S012.

> **R001 headline** — S001 delivered its scope cleanly (verified vs `31b1036`+`62e7ef0`); concerns are process, not correctness. Top fix: persist filled DoD checklist + hand-off into archived sessions (F2). Candidate **ADR-024** — ratify/remove governed dev-tooling (gstack/Superpowers/agency-agents/Ruflo) adopted un-ADR'd in `2c22cee` (F5). Debt remaining oldest-first: S002…S011, then S012.

> To run one: copy `_REVIEW_TEMPLATE.md`, replace `[S0--]` with the target
> session id, `/model` → Opus 4.8, paste. If context grows large mid-review it
> self-checkpoints to `_REVIEW_RESUME.md` for a lossless continue.
