# CONCEPT — Operational Readiness Register

> **Status:** LIVING REGISTER · Tracks the run-and-recover concerns — the things
> that must be true for ZUKA to be *operated*, *verified*, and *recovered*,
> as opposed to the scale-technology questions tracked by its sibling.
> **Authority:** Subordinate to ZukaBibleV4 Vols 21–22 (Security & Survival
> Engineering · Testing, Chaos & Resilience), ADR-015 (append-only), ADR-014
> (revocation is human), ADR-021 (caching), ADR-023 Addendum A (scanner
> offline), and the Infrastructure & Technology Guide.
> **Sibling register:** `CONCEPT_Distributed_Systems_Architecture_Register.md`
> answers *"which scale technology, when?"* — every row there ends in a metric
> TRIGGER tied to the Migration Ladder. **This register answers a different
> question and deliberately does not use triggers.**
> **Governing doctrine (Vol 22 Ch 2):** *"Backups are useless unless recovery is
> tested."* A concern is not covered because the Bible names it. It is covered
> when a mechanism exists and has been executed.
> **Provenance:** Created 2026-08-07 by
> `docs/superpowers/specs/2026-08-07-event-platform-braindump-adjudication-design.md`,
> which adjudicated an externally-produced backend architecture and routed its
> surviving operational imports here.
> **Date:** 2026-08-07 · **Version:** 1.0

---

## Why this register exists separately

The Distributed Systems register grades concerns against a **scale metric**:
adopt Redis when p95 read latency breaches budget, adopt Kafka when cross-region
replay is needed. That discipline is the file's entire value.

The concerns in *this* register have no such trigger. Restore verification is not
deferred pending a metric — it is either done before the first real Kampala
gathering or it is not. N-1 client compatibility does not activate at a
throughput threshold — it is unguarded from the moment a second app version
exists in the wild. Forcing these into the sibling file would mean inventing
fake triggers, or diluting the TRIGGER field into optional, which would destroy
the ladder discipline it enforces.

So the two registers stay separate and grade against different clocks:

```
Distributed Systems Register  →  graded against a scale metric
Operational Readiness Register →  graded against the first real Kampala gathering
```

---

## How to read this register

```
STATUS      LAUNCH-BLOCKING · PRE-LAUNCH · POST-LAUNCH ·
            DOCTRINE-ONLY · PLATFORM-INHERITED · N/A
CURRENT     what exists in the project today (cite file/ADR if built)
BIBLE/ADR   where the governing decision lives
OWED        what must become true for the status to be discharged
GAP OR RISK the honest exposure, if any
BRAINSTORM  whether this needs a dedicated design session before it is built
```

**Status meanings**

| Status | Meaning |
|---|---|
| **LAUNCH-BLOCKING** | Must be true before the **first real Kampala gathering** with real attendees and real money |
| **PRE-LAUNCH** | Before public launch; after the first controlled event is acceptable |
| **POST-LAUNCH** | Real and tracked, not urgent. Do not let it silently become urgent |
| **DOCTRINE-ONLY** | The Bible states it. **No mechanism is built and no drill has ever run.** The most dangerous state in this register — it reads as covered in any audit while nothing has been executed |
| **PLATFORM-INHERITED** | Supabase / Cloudflare / Flutterwave owns the mechanism. ZUKA's job is to **verify**, not to build |
| **N/A** | Constitutionally out of scope, or assumes an organisation ZUKA does not yet have |

**A note on `DOCTRINE-ONLY`.** Two rows open in this state (§1.1 and §2.1). Both
are cases where ZukaBibleV4 says exactly the right words and nothing implements
them. The status exists so that reading the Bible is never mistaken for having
done the work.

---

# Part 1 · Data Protection & Recovery

## 1.1 · Backup Restore Verification

```
STATUS      DOCTRINE-ONLY  →  target LAUNCH-BLOCKING
CURRENT     Supabase Pro provides daily backups and PITR as a platform
            responsibility (Infrastructure & Technology Guide, ~line 296).
            Vol 22 Ch 2 ratifies the doctrine verbatim: "Backups are useless
            unless recovery is tested." Vols 21-22 define RTO and RPO as
            concepts.
            NO RESTORE HAS EVER BEEN PERFORMED OR VERIFIED. No integrity
            check exists. No drill has been run or scheduled.
BIBLE/ADR   Vol 22 Ch 2 (Reliability Constitution: RECOVERY READINESS);
            Vol 21 (critical systems must have recovery testing)
OWED        A scheduled job that ACTUALLY restores the database from backup
            into a scratch target and runs integrity checks — row counts,
            constitutional invariants (append-only event store intact, no
            orphaned tickets, ledger consistency), and a recorded result.
            Failure to restore must be loud.
GAP OR RISK The platform's backup is a hypothesis until a restore succeeds.
            The exposure is total: an unverified backup discovered to be
            unusable during an incident is indistinguishable from no backup.
            This is the highest-value unbuilt row in the register.
BRAINSTORM  Short design pass — scratch-target choice (hosted zuka-staging is
            the obvious candidate), integrity-check set, schedule, alerting.
```

## 1.2 · Recovery Objectives (RPO / RTO numbers)

```
STATUS      DOCTRINE-ONLY  →  target PRE-LAUNCH
CURRENT     Vol 22 defines RTO ("maximum recovery time") and RPO ("maximum
            acceptable data loss") as concepts. NO NUMBERS ARE SET anywhere
            in the project, and no tiering of subsystems exists.
BIBLE/ADR   Vol 22 Ch 3 (Reliability Pyramid); Vol 21 (critical systems)
OWED        Tiered numbers, ZUKA-shaped rather than inherited. A defensible
            first cut, to be argued not assumed:
              Tier 0  money + event store + identity  (tightest RPO)
              Tier 1  gatherings, tickets, check-in
              Tier 2  discovery, feed, analytics      (rebuildable)
            Each tier needs an RPO, an RTO, and a named recovery path.
GAP OR RISK Without numbers, "did we recover acceptably?" has no answer, and
            §1.1's restore verification has no pass/fail bar to check against.
            §1.1 depends on this row.
BRAINSTORM  Yes — with zuka-reality-checker. Inherited Lagos/enterprise
            numbers (RPO <= 1 min, RTO <= 30 min) may be neither achievable
            nor necessary for a solo-founder Kampala launch. Set numbers ZUKA
            can actually honour and prove.
```

## 1.3 · Signed Daily Ledger Statement (WORM)

```
STATUS      POST-LAUNCH
CURRENT     The append-only event store (ADR-015) is the immutable record;
            corrections append, there is no UPDATE/DELETE. No periodic
            statement is exported, signed, or written to immutable storage.
BIBLE/ADR   ADR-015 (append-only); Vol 23 (Legal, Compliance, Monetization)
OWED        A daily export of money-domain balances/positions, signed
            (pgsodium 3.1.8 provides native Ed25519 in-Postgres — available,
            not yet installed, see ADR-036 lineage) and written to storage
            that cannot be rewritten. Gives an independently verifiable
            "what the books said on day N".
GAP OR RISK Low urgency pre-revenue, real at audit or dispute time. The
            append-only store proves sequence; a signed statement proves
            STATE at a point in time, which is what a counterparty or
            regulator asks for.
BRAINSTORM  Yes, when it is built — signing key custody is the hard part, and
            it is a zuka-security question, not an engineering one.
```

---

# Part 2 · Client Compatibility

## 2.1 · N-1 Client Compatibility (mobile forward-only migrations)

```
STATUS      DOCTRINE-ONLY  →  target LAUNCH-BLOCKING
CURRENT     Vol 20 line 156 states the doctrine in four words: "Versioned APIs
            · Backward Compatibility · Contract Testing · Auditability."
            NOTHING IMPLEMENTS IT. Verified 2026-08-07: no policy, mechanism,
            or enforcement in docs/flutter/, ADR-028, or
            MIGRATION_GRANT_CONVENTION.md. Migrations are forward-only and
            correct forward, but nothing checks that a shipped app version
            survives the next migration.
BIBLE/ADR   Vol 20 Ch (Infrastructure & Connectors); ADR-028 (Flutter
            architecture); MIGRATION_GRANT_CONVENTION.md; forward-only rule
OWED        A stated compatibility contract and a way to enforce it:
              - a migration may not break the N-1 shipped client
              - RPC signature changes are additive, or dual-published
              - a drop/recreate of a money RPC re-asserts exact-signature
                grants (already a known failure class in this project)
              - CI, or a checklist gate, that names the minimum supported
                client version and fails when a migration violates it
GAP OR RISK THE SHARPEST UNGUARDED RISK IN THIS REGISTER. You cannot
            force-update a Flutter app on a Kampala phone. An installed
            version stays on devices for months — on 2GB Android over metered
            3G, users update late or never. A migration that is "correct
            forward" server-side can silently brick every phone that has not
            updated, and the failure appears at the door of a real gathering.
            Server-side rollback is not available: migrations are forward-only
            by constitution.
BRAINSTORM  YES - HIGH PRIORITY. Sub-project B. Likely needs an ADR, because
            it constrains the migration convention itself.

UPDATE 2026-08-08 — DETECTIVE HALF BUILT, BUILD GATE NEVER RAN
            Spec  docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md
            Plan  docs/superpowers/plans/2026-08-07-n1-client-compatibility-detective.md
            Suite supabase/tests/s092_client_contract.sql (21 assertions green)

            BUILT — an out-of-date client is now REFUSED with ZK426 on money,
            entry and organiser-write paths and TOLD to update, instead of
            retrying forever against "Something went wrong". Discovery and read
            paths stay open by design (zero-login is a sacred proof; my_tickets
            must not be version-walled at the gate).
              20260807100000  client_contract_policy floor table
              20260807100001  _assert_client_contract + ZK426
              20260807100002  guard on money + entry RPCs
              20260807100003  service_role exemption  (see defect 1)
              20260807100004  guard on organiser writes
              20260807100005  four-grantee grant repair on 7 RPCs
              20260807100006  floor set to 0          (see defect 2)
              8827275         Flutter: contract const, header, ZK426 copy

            *** NOT VERIFIED: the §3.3 BUILD GATE HAS NEVER RUN. ***
            Whether PostgREST exposes `request.headers` on a real HTTP request
            is UNCONFIRMED — the local container stack has been wedged all
            session (only supabase_db is up; REST unreachable) and the hosted
            probe needs credentials beyond the anon key. Every assertion above
            was proven through psql with set_config(), which simulates the
            header rather than receiving it. IF THAT GATE FAILS, THE HEADER
            TRANSPORT IS WRONG AND ALL SEVEN MIGRATIONS NEED REWORK. Do not
            treat this row as discharged until an HTTP request proves it.

            TWO DEFECTS FOUND IN MY OWN WORK, both worth remembering:
            1. Guarding confirm_ticket_payment broke the Flutterwave webhook —
               it is called server-to-server as service_role with no header, so
               the guard refused it: payment succeeds, ticket never issues.
               Fixed generally (exempt service_role), not narrowly, so the next
               server-called RPC cannot re-open the trap. A SECOND server
               caller (initiate-flutterwave-payment) was found only later —
               the general fix had already covered it by luck.
            2. Seeding min_contract = 1 would have REFUSED EVERY INSTALLED
               BUILD in production, since the shipped app sends no header. A
               control against silent breakage would have caused loud total
               breakage. The floor now ships at 0; raising it is a deliberate
               operator act once a header-sending build is widespread, and THAT
               RAISE IS THE TRANSITION WINDOW.

STILL OWED  The PREVENTIVE half. **ADR-039 was RATIFIED 2026-08-09**, so its
            RULES bind every migration from that date — audit
            supabase/functions/ for server callers before guarding or narrowing
            anything; never CREATE OR REPLACE from a signature read out of a
            file (dump live pg_proc — a wrong arity creates an overload
            silently); four-grantee REVOKE proven with has_function_privilege;
            never raise min_contract in a migration.
            But the MECHANISM that enforces them is NOT live: the contract
            baseline does not exist and cannot be generated on this host,
            because a psql-direct apply halts at storage.buckets. Scripts are
            committed (contract_baseline_generate.sh refuses an incomplete DB;
            contract_baseline_check.sh diffs live vs committed) — 03af637.
            So the rules are REVIEW OBLIGATIONS, not mechanical gates — which
            is the DOCTRINE-ONLY state this row exists to escape. Generating
            the baseline is the highest-priority follow-on. Plus the build gate
            above, still never run.
```

## 2.2 · Feature Flags — separating deploy from release

```
STATUS      POST-LAUNCH
CURRENT     None. Capability is gated by what is built and merged.
BIBLE/ADR   ADR-016 (monolith first); ADR-027 (hard scope gate)
OWED        A minimal server-controlled flag surface (a Postgres table read
            through an RLS-scoped RPC is sufficient — no Flagsmith, no
            Unleash, no new dependency and therefore no ADR).
GAP OR RISK Sharper for mobile than for servers: AN APP-STORE RELEASE CANNOT
            BE ROLLED BACK. Without a server-side kill switch, a bad client
            feature is live until users update — the same asymmetry as §2.1,
            from the other direction.
BRAINSTORM  Short pass. Resist scope: a kill switch, not an experimentation
            platform. Experimentation is DRL-gated and dormant.
```

---

# Part 3 · Performance & Budgets

## 3.1 · Decomposed Latency Budgets + SLI/SLO Register

```
STATUS      PRE-LAUNCH
CURRENT     Three MVP proofs are constitutional and sacred — 60-second Go
            Live, zero-login discovery, 3-tap ticket (CLAUDE.md §5). Only the
            first carries a number, and NO PROOF HAS A DECOMPOSED BUDGET
            behind it. The 60s figure is asserted per release, not measured
            per component.
BIBLE/ADR   CLAUDE.md §5 (three proofs); Vol 22 (continuous verification);
            ADR-021 (caching posture)
OWED        Per-flow budget decomposition, so a regression is attributable
            rather than merely visible. Shape (numbers to be set, not
            inherited):
              go-live = form render + RPC round trip + event emit + confirm
              3-tap ticket = discovery read + purchase RPC + ticket render
              scan = manifest lookup + signature verify + journal write
            Plus an SLI/SLO register naming what is measured and where.
GAP OR RISK "The 60-second proof regressed" is currently un-diagnosable — you
            learn THAT it broke, never WHERE. On 3G every component budget is
            dominated by network, which is exactly why the split matters.
BRAINSTORM  Yes — sub-project B. Set Kampala-3G targets. Lagos p99 figures and
            enterprise availability percentages are not transferable, and
            error-budget-gates-deploy assumes an on-call team ZUKA does not
            have.
```

## 3.2 · Throttled-Network CI Profile

```
STATUS      PRE-LAUNCH
CURRENT     None. Performance is exercised on developer-grade connectivity.
            The Africa-first floor (2GB Android on 3G) is asserted constantly
            and measured rarely.
BIBLE/ADR   CLAUDE.md §5 (Africa-first reality); Vol 22
OWED        A network profile applied in test — a defensible starting point is
            ~400 Kbps down / ~300 ms RTT — under which the three proofs must
            still pass. Budgets from §3.1 are asserted against this profile,
            not against a fast connection.
GAP OR RISK Everything passes on a fast link. The real user is on a congested
            MTN/Airtel cell at 7 PM outside a Kampala venue, which is exactly
            when the scanner and the ticket must work.
BRAINSTORM  No — mechanical once §3.1 sets the budgets.
```

## 3.3 · Payload Discipline

```
STATUS      POST-LAUNCH
CURRENT     No enforced ceiling on response size. PostgREST + purpose-built
            RPCs generally return narrow rows, but nothing checks it, and
            column-scoped grants have already had to be tightened twice for
            SECURITY reasons — the same breadth problem costs bytes too.
BIBLE/ADR   CLAUDE.md §5 (Africa-first); ADR-021; Vol 15 (Discovery)
OWED        A size ceiling per list-screen response (~30 KB is a reasonable
            first bar) asserted in test, and a rule that list endpoints return
            list-shaped rows rather than full entities.
GAP OR RISK Data cost is a real barrier for Kampala users; an oversized feed
            response is a direct tax on the zero-login discovery proof.
BRAINSTORM  No.
```

---

# Part 4 · Verification & Test Architecture

## 4.1 · OpenAPI-Derived IDOR / Object-Level Authorisation Suite

```
STATUS      LAUNCH-BLOCKING
CURRENT     pgTAP covers database and RLS tests; the s018 concurrency harness
            proves serialisation on money paths; RLS policies are written and
            reviewed per-migration by zuka-security. But COVERAGE IS
            PER-MIGRATION AND HUMAN. There is no test that enumerates every
            exposed surface and asserts each one enforces object-level
            authorisation.
BIBLE/ADR   CLAUDE.md §5 (trust-state non-exposure as an RLS invariant);
            Vol 21; MIGRATION_GRANT_CONVENTION.md; ADR-023 Addendum A
            (column-scoped gathering grant)
OWED        Generate the endpoint inventory from the OpenAPI document
            PostgREST already emits, then assert for every table and RPC:
              - anon reaches only what anon must reach
              - an authenticated Person cannot read another Person's rows
              - no raw trust dimension is reachable by any client role
              - column grants are no broader than the RPC requires
            New surfaces appear in the inventory automatically, so the suite
            fails on an ungranted-but-exposed addition rather than waiting for
            a reviewer to notice.
GAP OR RISK STRONGEST SINGLE TESTING IMPORT. This attacks a failure class that
            has already bitten this project more than once — over-broad column
            grants leaking raw counts, and a policy subquery 42501-ing a whole
            read because a column grant was missing. Both were found by hand.
            A generated suite finds the next one before merge.
BRAINSTORM  Yes — sub-project B. Generation strategy and the anon/authenticated
            /service-role matrix are the design questions.
```

## 4.2 · Property-Based Invariant Tests

```
STATUS      PRE-LAUNCH
CURRENT     pgTAP tests assert specific cases. Constitutional invariants are
            enforced by policy and reviewed by agents, not exercised against
            generated inputs.
BIBLE/ADR   ADR-015; ADR-021; CLAUDE.md §5; Vol 22
OWED        Executable invariant suites over ZUKA's actual invariants:
              - the event store never loses an append (no UPDATE/DELETE path)
              - tickets never oversell a tier under concurrent purchase
              - no client role reaches a raw trust dimension, for any input
              - admit codes are single-redemption under offline replay
GAP OR RISK Case tests prove the cases you thought of. ZUKA's invariants are
            constitutional, so the ones nobody thought of are the expensive
            ones.
BRAINSTORM  Partial — the invariant list is the design work; the harness is not.
```

## 4.3 · Webhook Replay Harness (Flutterwave)

```
STATUS      LAUNCH-BLOCKING
CURRENT     Collection is live via Flutterwave with organiser subaccount split
            (fail-closed, S084). Webhook handling exists. There is no harness
            that systematically replays adverse webhook sequences.
BIBLE/ADR   ADR-026 (+ S065 collection addendum); CLAUDE.md §5 (money posture);
            Vol 21
OWED        A harness covering, at minimum: success · failure · partial ·
            DUPLICATE · OUT-OF-ORDER · replayed-after-refund · amount-mismatch
            · bad signature. Each asserts the money outcome and that the event
            store recorded exactly one truth.
GAP OR RISK Stuck or mis-processed webhooks are stuck or mis-processed MONEY.
            Duplicate and out-of-order delivery are normal PSP behaviour, not
            edge cases — and the refund-engine work plus the open Flutterwave
            C4 escalation mean this path is actively changing underneath.
BRAINSTORM  Yes — sub-project B, and zuka-security leads (payment rails gate).
```

## 4.4 · Low-End Device Smoke Tests

```
STATUS      PRE-LAUNCH
CURRENT     The 2GB-Android floor is doctrine and is designed against
            (zuka-frontend, zuka-frontend-auditor both hold the line). It is
            not measured per release. Local emulator work is constrained by
            WSL2 memory and by a mandatory swiftshader_indirect workaround.
BIBLE/ADR   CLAUDE.md §5 (Africa-first: 2GB Android on 3G); ADR-028
OWED        A per-release smoke run on a low-end profile covering the three
            proofs plus the scanner path. Real hardware or an equivalent
            constrained profile — the local emulator's constraints are a
            developer-machine artefact, not a device model.
GAP OR RISK The floor is asserted far more often than it is measured. A frame
            or memory regression on 2GB hardware is invisible on the dev
            machine and total at the door.
BRAINSTORM  Partial — the how (device farm vs on-hand hardware) is the open
            question; iOS is out of scope from this environment regardless.
```

## 4.5 · Flake Quarantine Policy

```
STATUS      POST-LAUNCH
CURRENT     No policy. A flaky test is handled ad hoc.
BIBLE/ADR   Vol 22 (continuous verification)
OWED        Quarantine with a recorded reason and an owner; the suite fails
            when quarantine exceeds a threshold, so quarantining cannot
            silently become the strategy.
GAP OR RISK Low today, compounding. Tolerated flakes end with a suite nobody
            trusts, which is the same as no suite — and this project has
            already been burned by a green signal that was not real
            (a headless review passing while the Flutter gate was red).
BRAINSTORM  No.
```

---

# Part 5 · Security Operations

## 5.1 · Immutable Admin / Money / Identity Audit Log

```
STATUS      PRE-LAUNCH
CURRENT     Domain events are append-only (ADR-015) and cover domain state
            changes. Privileged ACTIONS — admin/service-role operations,
            payout-destination changes, identity decisions, data exports — are
            not systematically recorded as a distinct, queryable audit trail.
BIBLE/ADR   ADR-015; ADR-014 (systems flag, people act); Vol 21; DPPA 2019
OWED        An append-only audit surface for privileged action, capturing
            actor, action, target, before/after reference, and time. Fits the
            existing append-only substrate naturally.
GAP OR RISK "Who changed that payout destination, and when?" must have an
            answer that is not "check the logs". DPPA data-subject and breach
            obligations both assume this record exists.
BRAINSTORM  Partial — the action taxonomy is the design work.
```

## 5.2 · Field-Level Encryption + Tokenisation for Identity and Payout Data

```
STATUS      PRE-LAUNCH (activates with the data)
CURRENT     Card data never touches ZUKA — collection is Flutterwave-hosted,
            which is the correct and already-built posture. National ID
            (Uganda NIN via Smile Identity) and organiser payout account
            details are the sensitive fields ZUKA does or will hold.
BIBLE/ADR   Vol 21; Vol 23; DPPA 2019; DPPA_RETENTION_REGISTER.md
OWED        Encryption at the field level for national ID and payout account
            numbers, with access mediated so that every read of the clear
            value is recorded. pgsodium/pgcrypto are in reach without a new
            dependency.
GAP OR RISK DPPA 2019 applies from the first user. These are the fields whose
            exposure is unrecoverable — a leaked NIN cannot be rotated.
BRAINSTORM  Yes, before the field exists in schema — retrofitting encryption
            onto a populated column is materially harder. zuka-security +
            zuka-legal lead.
```

## 5.3 · Just-In-Time Elevated Access

```
STATUS      POST-LAUNCH
CURRENT     Solo founder; production access is direct and continuous by
            necessity.
BIBLE/ADR   Vol 21 (least privilege)
OWED        When a second operator exists: time-boxed, approval-gated,
            recorded elevation for production and any PII-touching path.
GAP OR RISK Correctly N/A today. Recorded so it is designed at the moment a
            second person gains access, rather than discovered afterwards.
BRAINSTORM  No — revisit at the first additional operator.
```

## 5.4 · Constant-Time Webhook Signature Verification (audit)

```
STATUS      LAUNCH-BLOCKING (audit, likely already satisfied)
CURRENT     Flutterwave webhook signatures are verified. Whether the
            comparison is constant-time has not been explicitly confirmed.
BIBLE/ADR   Vol 21; ADR-026; ADR-036 (signature verification lineage)
OWED        Read the comparison. If it short-circuits on first mismatch,
            replace it with a constant-time compare.
GAP OR RISK Small, cheap to close, and it sits on the money path. An audit,
            not a build — but it must actually be read rather than assumed.
BRAINSTORM  No.
```

## 5.5 · Idempotency Coverage Audit (write paths)

```
STATUS      PRE-LAUNCH
CURRENT     Idempotency is applied per-RPC rather than uniformly.
            create_gathering and create_tier gained client_key idempotency via
            the hosting-robustness work. Money paths carry their own guards.
            NO INVENTORY EXISTS of which write paths are idempotent.
BIBLE/ADR   2026-07-16-hosting-robustness-design.md (Thread A); ADR-026;
            Vol 14
OWED        Enumerate every client-callable write RPC and record, per path,
            whether a duplicate submission converges or duplicates. Close the
            gaps that matter; document the ones that are safe by nature.
GAP OR RISK Retry on a dropped response is the NORMAL case on Kampala mobile
            networks, not an edge case. Every non-idempotent write is a
            duplicate waiting for a bad signal moment.
BRAINSTORM  No — inventory first; design only for whatever the inventory finds.
```

---

# Part 6 · Observability

## 6.1 · Business-Level Observability

```
STATUS      PRE-LAUNCH
CURRENT     Sentry is the locked error-tracking rail and covers exceptions.
            No metric answers "is the business working right now?"
BIBLE/ADR   Vol 20 (Sentry is in the locked stack); Vol 22
OWED        A small set of business signals tracked beside system health:
            MoMo collection success rate by rail (MTN vs Airtel), ticket
            delivery confirmation rate, scan success rate, go-live completion
            rate.
GAP OR RISK The outage that matters is rarely an exception. "No errors, but
            MTN MoMo collections dropped 20%" is invisible to Sentry and
            fatal to the product. ZUKA's payment rails are two providers whose
            behaviour differs — an aggregate success rate would hide it.
BRAINSTORM  Partial — the signal set is the design work; the plumbing is small.
```

## 6.2 · Synthetic Probes (Kampala vantage)

```
STATUS      POST-LAUNCH
CURRENT     None. Availability is observed through use.
BIBLE/ADR   Vol 22 (continuous verification)
OWED        A probe that continuously exercises discovery read, purchase, and
            ticket render FROM KAMPALA — real network path, not a datacentre
            in another continent reporting green.
GAP OR RISK Cloudflare and Supabase both report healthy while the path a
            Kampala user actually traverses is degraded. Without a local
            vantage, the first report of an outage is a user.
BRAINSTORM  No — mechanical; the vantage is the whole point.
```

## 6.3 · Error-Budget Deploy Gating & On-Call Practice

```
STATUS      N/A (organisational precondition unmet)
CURRENT     Solo founder. No rotation, no pager, no release train.
BIBLE/ADR   Vol 22
OWED        Nothing now. Revisit when a team exists.
GAP OR RISK None. Recorded explicitly so that adopting SLOs (§3.1) is not
            mistaken for adopting the enterprise practice bolted to them in
            the source material. ZUKA takes the budgets; it does not take the
            org chart.
BRAINSTORM  No.
```

---

# Part 7 · Cross-Cutting Principles (adopted, not built)

These are stances, not mechanisms. They cost nothing now and constrain later
design.

```
7.1  HUMAN-APPROVED FAILOVER FOR THE WRITE PATH
     Automated failover is acceptable for read paths. Promotion of the
     write/money path is a human decision. This is ADR-014 (systems flag,
     people act) restated in infrastructure form — arrived at independently
     by the source material, which is mild evidence the principle generalises.

7.2  ANALYTICS RECONCILES TO THE LEDGER, OR IT ALERTS
     Any future analytics figure over money must agree with the money-domain
     record. Divergence is a pipeline failure, not a rounding difference.
     Adopted now so the first analytics build inherits it.

7.3  NO EXTERNAL LLM CALL CARRIES PII
     Any use of an external model (Claude API included) redacts personal data
     before the call. Generated content is moderated before display and is
     labelled human-visibly as AI-produced. Adopted now, before any AI
     feature exists — the AI/ML platform itself is DORMANT (DRL-gated), and
     this policy is what a future ADR would have to satisfy.
```

---

## Summary Matrix

```
ROW                                    STATUS              BRAINSTORM?
────────────────────────────────────────────────────────────────────────
1.1  Backup restore verification       DOCTRINE-ONLY       Yes (short)
1.2  RPO/RTO numbers                   DOCTRINE-ONLY       Yes
1.3  Signed daily ledger statement     POST-LAUNCH         Yes (at build)
2.1  N-1 client compatibility          DETECTIVE BUILT,    slice 2 (ADR-039)
                                       GATE UNRUN
2.2  Feature flags / kill switch       POST-LAUNCH         Short
3.1  Latency budgets + SLI/SLO         PRE-LAUNCH          Yes
3.2  Throttled-network CI profile      PRE-LAUNCH          No
3.3  Payload discipline                POST-LAUNCH         No
4.1  OpenAPI-derived IDOR suite        LAUNCH-BLOCKING     Yes
4.2  Property-based invariants         PRE-LAUNCH          Partial
4.3  Webhook replay harness            LAUNCH-BLOCKING     Yes (security-led)
4.4  Low-end device smoke tests        PRE-LAUNCH          Partial
4.5  Flake quarantine policy           POST-LAUNCH         No
5.1  Immutable privileged audit log    PRE-LAUNCH          Partial
5.2  Field-level encryption/tokenise   PRE-LAUNCH          Yes (before schema)
5.3  JIT elevated access               POST-LAUNCH         No
5.4  Constant-time webhook sig audit   LAUNCH-BLOCKING     No
5.5  Idempotency coverage audit        PRE-LAUNCH          No
6.1  Business-level observability      PRE-LAUNCH          Partial
6.2  Kampala synthetic probes          POST-LAUNCH         No
6.3  Error-budget deploy gating        N/A                 No
7.x  Cross-cutting principles          ADOPTED             No
────────────────────────────────────────────────────────────────────────
DOCTRINE-ONLY: 3    LAUNCH-BLOCKING: 3    PRE-LAUNCH: 8
POST-LAUNCH: 6      N/A: 1                ADOPTED: 3
```

## Priority actions arising from this register

1. **N-1 client compatibility (§2.1)** — DETECTIVE HALF BUILT 2026-08-08; the
   PREVENTIVE half and the §3.3 build gate remain owed. An out-of-date client
   is now told to update instead of retrying against a generic error, but
   **nothing yet STOPS a breaking migration**, and **the header transport has
   never been proven over a real HTTP request** (the container stack was wedged
   throughout the build). Slice 2 carries ADR-039. Run the build gate first —
   it can still invalidate the seven shipped migrations.

2. **Backup restore verification (§1.1)** — the highest-value unbuilt row.
   Blocked on §1.2 only for its pass/fail bar; the restore job itself can be
   built first and the bar added after.

3. **OpenAPI-derived IDOR suite (§4.1)** — attacks a failure class that has
   already cost this project real debugging time, twice, and generalises to
   every surface added afterwards.

4. **Webhook replay harness (§4.3)** — the money path is actively changing
   (refund engine, open Flutterwave C4 escalation). Duplicate and out-of-order
   delivery are normal PSP behaviour.

5. **Recovery objectives (§1.2)** — set ZUKA's own numbers with
   `zuka-reality-checker`. Do not inherit enterprise figures.

Everything else is correctly staged, correctly deferred, or correctly N/A. The
discipline this register enforces is narrow and specific: **a concern is not
covered because the Bible names it.**

---

*Subordinate to SOUL.md and ZukaBibleV4. Sibling to the Distributed Systems
Architecture Register — that one grades against a scale metric, this one grades
against the first real Kampala gathering.*
*Backups are useless unless recovery is tested (Vol 22 Ch 2).*
*ZUKA — Human Participation Infrastructure.*
