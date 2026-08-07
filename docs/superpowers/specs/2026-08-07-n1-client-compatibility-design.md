# N-1 Client Compatibility — Design Spec (detective slice)

> **Date:** 2026-08-07 · **Type:** Brainstorm output (design spec)
> **Status:** Design approved (founder, this session). **Not yet built.**
> **Authority:** Subordinate to SOUL.md + ZukaBibleV4. This spec proposes; the
> ADR process disposes. It does **not** amend the Bible.
> **Parent:** Sub-project **B**, slice 1, of
> `2026-08-07-event-platform-braindump-adjudication-design.md` §7.
> **Register row:** `CONCEPT_Operational_Readiness_Register.md` §2.1
> (`DOCTRINE-ONLY` → target `LAUNCH-BLOCKING`) — the register's **priority
> action #1**.
> **Anchors:** Vol 20 (line 156 — the one-line doctrine this closes) · ADR-021
> (caching; `kNoCacheRpcs` is the pattern reused here) · ADR-023 Addendum A ·
> ADR-028 (Flutter architecture) · ADR-034 (client dependency pile — bounds
> pubspec) · `MIGRATION_GRANT_CONVENTION.md` · CLAUDE.md §5 (three proofs).

---

## 1. The problem, stated precisely

**You cannot force-update a Flutter app on a Kampala phone.** On a 2 GB Android
over metered 3G, users update late or never; an installed build lives on devices
for months. Meanwhile ZUKA's migrations are **forward-only by constitution** —
there is no server-side rollback to retreat to.

The consequence is asymmetric and unguarded: a migration that is entirely
*correct server-side* — a narrowed column grant, a changed RPC signature, a
dropped-and-recreated function — can brick every device that has not updated.
The failure appears at the door of a real gathering.

**Vol 20 line 156 already states the doctrine** in four words:

> Versioned APIs · Backward Compatibility · Contract Testing · Auditability.

Verified 2026-08-07: **nothing implements it.** No policy, mechanism, or
enforcement exists in `docs/flutter/`, ADR-028, or the migration convention.
This is the `DOCTRINE-ONLY` state — it reads as covered in any audit while
nothing has ever been built.

### 1.1 What the failure looks like today

Traced through the real code path:

1. An old client calls a guarded RPC whose grant was narrowed.
2. Postgres raises **`42501`**.
3. `ZukaRpcClient.mapPostgrestError` (`lib/core/rpc/zuka_rpc_client.dart:165`)
   handles `42501` as *"RLS / REVOKE denial — should be impossible for a
   legitimate client call. Treat as an app bug: log, never explain."*
4. The user sees **"Something went wrong — try again."** and retries forever.
5. Sentry receives an exception indistinguishable from a genuine bug.

So the failure is **not silent to the operator — it is silent to the user, and
unattributable to the operator.** That is the specific defect this slice fixes.

### 1.2 Why this is cheapest right now

`pubspec.yaml` is at `version: 1.0.0+1`. Pre-launch.

A client already in the wild that does not know the new SQLSTATE falls through
to the `default:` branch and shows the generic line. **Error handling cannot be
retrofitted into a build someone has already installed.** Shipping the mapping
before public launch means the entire fleet understands the upgrade signal from
day one; after launch, every un-updated device is permanently deaf to it.

This is the rare control that becomes strictly more expensive every week it is
deferred.

---

## 2. Scope

**In scope — the detective half.** The client announces the contract it was
built against; the server can refuse a too-old client on paths where proceeding
is dangerous; the user is told to update in plain language instead of being
handed a generic error.

**Out of scope — the preventive half** (§7): the contract rules and the CI
baseline that stop a break from shipping at all. That is slice 2 and carries
**ADR-039**.

**Out of scope — the rest of B:** the OpenAPI-derived IDOR suite, restore
verification, and the SLI/SLO register. Untouched by this slice.

**Explicitly not built here:** a forced-update UI beyond honest copy, an
in-app updater, staged rollout machinery, or any app-store integration.

---

## 3. Design

### 3.1 Contract version, not app version

The client announces **`kZukaContractVersion`** — a monotonic integer naming the
RPC contract the build targets. It is deliberately **not** the marketing
version.

| Why not semver | |
|---|---|
| Comparison | Semver comparison in PL/pgSQL is error-prone; integer comparison is not |
| Semantics | Three app releases can share one contract; a contract can change without a user-visible release |
| Dependency | Reading the real app version needs `package_info_plus`, a new dependency — and **ADR-034 constitutionally bounds pubspec** ("do not add to this block without an ADR"). Spending an ADR amendment here is unjustified |

It lives as a plain const beside the RPC client. Hand-maintained; the slice-2
baseline test is what makes drift fail loudly rather than silently.

### 3.2 The transport: one header, set once

```dart
Supabase.initialize(
  url: Env.supabaseUrl,
  anonKey: Env.supabaseAnonKey,
  headers: {'x-zuka-contract': '$kZukaContractVersion'},
);
```

**Verified against installed package source** (`supabase_flutter-2.15.4`,
`lib/src/supabase.dart:86`): `initialize` accepts `Map<String, String>? headers`
and forwards it as `customHeaders` (line 137). No new dependency.

Server side reads it and **treats absent as contract `0`** — every build
produced before this slice is, correctly, ancient:

```sql
coalesce(
  nullif(current_setting('request.headers', true)::json ->> 'x-zuka-contract', ''),
  '0'
)::int
```

**Why a header and not an RPC parameter.** Adding `p_client_version` to each
guarded RPC would change every signature — which forces DROP+recreate, destroys
exact-signature grants and test teeth, and is *precisely the class of breakage
this spec exists to prevent*. The control must not be the hazard.

### 3.3 BUILD GATE — verify before building anything else

The existing migrations read `request.jwt.claim.sub` (older **singular** GUC
style). Whether **`request.headers`** is exposed on ZUKA's hosted Supabase is
**not assumed and must be confirmed as the first action of the build session**,
in the same posture ADR-036 used for `pgsodium` on hosted.

```sql
-- must return the sent header, not NULL
SELECT current_setting('request.headers', true)::json ->> 'x-zuka-contract';
```

**If unavailable, fall back to Option B and tell the founder before proceeding:**
a boot-time `client_contract_status()` call plus client-side gating only. That
fallback is **materially weaker** — it cannot stop a client that goes stale
*mid-session*, and it is advisory rather than enforced, so an old build could
ignore it. It is a fallback, not an equivalent.

### 3.4 Policy storage

```sql
client_contract_policy (
  id           smallint PRIMARY KEY DEFAULT 1 CHECK (id = 1),  -- one row
  min_contract integer  NOT NULL,
  notice       text     NOT NULL,   -- operator-editable upgrade copy
  updated_at   timestamptz NOT NULL DEFAULT now()
)
```

Single-row by constraint. Raising the floor is a data change, not a schema
change — so it does not fight the forward-only rule, and it can be done without
a deploy when an emergency demands it.

RLS: readable by client roles (the floor is not a secret); writable by
`service_role` only.

### 3.5 The guard

A shared helper, called at the top of each guarded function body:

```sql
_assert_client_contract()  -- raises ZK426 when caller_contract < min_contract
```

**`ZK426` is free** — verified in use across the migrations: `ZK401`, `ZK402`,
`ZK403`, `ZK404`, `ZK409`, `ZK410`, `ZK413`, `ZK422`, `ZK423`, `ZK429`. It reads
naturally as HTTP 426 *Upgrade Required*.

**The property that makes this slice cheap:** guarded functions are amended by
`CREATE OR REPLACE` with **unchanged signatures**. No DROP+recreate ⇒ no grant
blast radius, no exact-signature test teeth to re-register, no
`s018_concurrency/run_all.sh` array edit. The change is additive to the body
only.

### 3.6 The guarded set — per-path (founder decision)

**FAILS CLOSED** — money, entry, and organiser writes, where proceeding against
a contract the client does not understand is dangerous:

```
initiate_ticket_purchase · confirm_ticket_payment · claim_free_ticket
check_in_ticket · create_scanner_session
create_gathering · create_tier · amend_tier · go_live · attach_gathering_poster
vendor order writes (accept/collect/cancel)
```

**STAYS OPEN** — discovery and read paths:

```
discovery_feed · discovery_feed_nearby · gathering_detail
my_tickets · list_my_gatherings
```

Two rationales, both load-bearing:

- **Zero-login discovery is a sacred MVP proof.** A version wall in front of
  browsing is a regression of a constitutional invariant, not a safety measure.
- **`my_tickets` stays open deliberately.** Blocking a person from seeing their
  own ticket *at the gate* because their app is one version behind is worse than
  rendering it slightly stale. **Read paths degrade; they do not block.**

The set lives beside `kNoCacheRpcs` in `lib/core/rpc/zuka_rpc_client.dart` and
follows its pattern exactly: a named set enforced structurally at the single
wrapper, never by convention at call sites.

### 3.7 Client handling

1. **Map `ZK426`** in `mapPostgrestError` to honest, actionable copy — *"Update
   ZUKA to continue"* — rather than the generic line. The server's `notice` is
   preferred when present.
2. **Client-side fast path:** the wrapper knows the guarded set and the floor
   fetched at boot, so it can fail without a round trip. This is **UX only** —
   the server check is authoritative, because an old client cannot be trusted to
   know it is old.
3. The `42501` branch keeps its current meaning. After this slice, a `42501`
   from a *current* client is once again what the comment already claims it is:
   a genuine app bug.

---

## 4. Error-language contract

| Condition | SQLSTATE | User copy |
|---|---|---|
| Client below floor on a guarded path | `ZK426` | Server `notice`, default *"Update ZUKA to continue — this version is out of date."* |
| Client below floor on an open path | — | Nothing. Proceeds normally |
| Header absent (pre-slice build) | `ZK426` | Treated as contract `0` |
| Genuine RLS denial, current client | `42501` | Unchanged — generic copy + Sentry |

---

## 5. Testing

**pgTAP.** Floor enforcement per guarded function (below → `ZK426`, at → passes,
above → passes); absent header ⇒ contract `0`; every open-path function proves
it does **not** raise when below the floor; `client_contract_policy` rejects a
second row; `service_role`-only write.

**Dart.** `mapPostgrestError` returns upgrade copy for `ZK426` (directly
unit-testable — the function is `static` for exactly this reason); the guarded
set contains no open-path RPC and vice versa; the header is present in the
initialize call.

**The teeth that matter.** A mutation test: point a synthetic "old" client at a
guarded RPC and assert it is refused with `ZK426` and *not* with `42501` or a
success. The whole slice exists to move that one outcome.

**Gate.** Backend via `psql`; Flutter via `flutter analyze` + `flutter test`
**run in the interactive session** — headless review cannot execute the Flutter
gate and has previously reported PASS while it was red.

---

## 6. Risks

| Risk | Mitigation |
|---|---|
| `request.headers` unavailable on hosted | §3.3 build gate, checked first; documented weaker fallback; founder informed before proceeding |
| Contract const drifts from reality | Slice 2's baseline test; until then, the const is changed only alongside a guarded-surface change |
| Floor raised carelessly ⇒ mass lockout | `min_contract` is data, reversible in seconds; raising it is an operator decision with an explicit notice, never automatic |
| Header spoofable by a hostile client | Accepted. This is a **compatibility** control, not an authentication one. Spoofing a *newer* contract only re-exposes the caller to the incompatibility it was protected from; it grants nothing. Authorisation remains RLS's job |
| Guarded set drifts as RPCs are added | Slice 2's baseline; and the set sits beside `kNoCacheRpcs`, whose review discipline already exists |

---

## 7. Slice 2 — the preventive half (not built here)

Carries **ADR-039**:

- RPC parameters are **additive with defaults**; never reordered or renamed.
- A genuinely breaking change **bumps the contract** and **dual-publishes** old
  and new for one release cycle before the floor rises.
- Grants re-asserted after a DROP+recreate must cover what the shipped contract
  uses — the four-grantee REVOKE plus an explicit GRANT that is no narrower
  than the live client needs.
- Enforcement: a committed **baseline snapshot** of guarded RPC signatures and
  grants, with a test that fails when they change without a contract bump.

---

## 8. Definition of done

1. Build gate §3.3 confirmed on hosted (or fallback taken **and reported**).
2. `client_contract_policy` created, RLS'd, seeded with `min_contract = 1`.
3. `_assert_client_contract()` created, locked with the four-grantee REVOKE.
4. Guard added to every §3.6 guarded function by `CREATE OR REPLACE`,
   signatures unchanged.
5. `kZukaContractVersion` + `kContractGuardedRpcs` added beside `kNoCacheRpcs`.
6. Header wired at `Supabase.initialize`.
7. `ZK426` mapped to upgrade copy.
8. pgTAP + Dart suites green; the mutation test proves the moved outcome.
9. `flutter analyze` + `flutter test` green **in the interactive session**.
10. ORR §2.1 updated: `DOCTRINE-ONLY` → detective half discharged, preventive
    half open and pointing at slice 2.

---

*Subordinate to SOUL.md and ZukaBibleV4. This spec proposes; the ADR process
disposes.*
*You cannot force-update a phone in Kampala.*
*ZUKA — Human Participation Infrastructure.*
