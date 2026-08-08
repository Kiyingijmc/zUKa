# ADR-039 — The client contract: N-1 compatibility rules for forward-only migrations

```
Status:   ACCEPTED  2026-08-09 — founder-ratified this session. Slice 1
                    (detective) is already built and committed; this ADR
                    governs the PREVENTIVE half.
                    RATIFICATION DOES NOT CLOSE THE OPEN ITEMS at the foot of
                    this document — in particular the slice-1 build gate has
                    still never run, and no contract baseline exists yet. The
                    RULES below are binding from today; the MECHANISM that
                    enforces them is not yet live.
Date:     2026-08-09 (drafted + accepted)
Deciders: Kiyingi James (founder) — ACCEPTED
Context:  Operational Readiness Register §2.1 · sub-project B slice 2 of the
          2026-08-07 event-platform brain-dump adjudication.
Spec:     docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md §7
Relates:  Vol 20 (line 156 — the four-word doctrine this operationalises) ·
          ADR-015 (append-only) · ADR-016 · ADR-028 (Flutter) · ADR-034
          (pubspec bound) · MIGRATION_GRANT_CONVENTION.md (S050)
Stack rule: this constrains the MIGRATION CONVENTION itself, which is why it
          needs an ADR rather than a spec.
```

## Context

**You cannot force-update a Flutter app on a Kampala phone.** On 2 GB Android
over metered 3G, users update late or never; an installed build lives on
devices for months. ZUKA's migrations are **forward-only by constitution** —
there is no server-side rollback to retreat to.

So the server can be entirely correct and the app still dead: a narrowed column
grant, a changed RPC signature, a dropped-and-recreated function, and every
un-updated phone fails at the door of a real gathering.

Vol 20 line 156 already states the doctrine — *"Versioned APIs · Backward
Compatibility · Contract Testing · Auditability"* — and **nothing implemented
it**. That is the `DOCTRINE-ONLY` state: it reads as covered in any audit while
never having been built or run.

**Slice 1 (built, committed 2026-08-07/08) closed the DETECTIVE half.** An
out-of-date client is now refused with `ZK426` on money, entry and
organiser-write paths and told to update, instead of retrying forever against
"Something went wrong". That is honest reporting, not prevention: **nothing yet
stops a breaking migration.** It is only reported once it reaches a user.

This ADR closes the preventive half.

### Evidence this class of defect is real, not theoretical

All three found while building slice 1, in one session:

1. **Two signatures were wrong in the implementation plan**, read from migration
   files: `initiate_ticket_purchase` had gained `p_idempotency_key` and
   `amend_tier` `p_seats_per_unit`. A `CREATE OR REPLACE` at the wrong arity
   **does not error — it creates an overload**, leaving the original live and
   granted with the guard on a function nothing calls. Caught only by dumping
   live `pg_proc` (`324eda0`).
2. **Nine of ten guarded RPCs carried a two-grantee REVOKE**, leaving
   `service_role` EXECUTE standing — a regression of a defect
   `20260717113000` had already closed (`65bc0f0`).
3. **A guard added to `confirm_ticket_payment` broke the Flutterwave webhook**
   — server-to-server, no header, refused; payment succeeds, ticket never
   issues (`d837e76`).

None was caught by review. All were caught by executing something.

## Decision

### 1 · The client contract is the set of surfaces a client can reach

Every `public` function on which `anon` or `authenticated` holds EXECUTE, plus
every table/column grant those functions' callers rely on. If a client can
reach it, it is contract.

### 2 · Changes to the contract are ADDITIVE

- New RPC parameters are **appended** and carry a **DEFAULT**. Never reordered,
  never renamed, never retyped.
- A returned column may be **added**. Removing or renaming one is breaking.
- Grants may be **widened**. Narrowing is breaking.
- A `DROP` + recreate must re-assert grants **at least as wide** as the shipped
  contract requires, using the four-grantee lock
  (`MIGRATION_GRANT_CONVENTION.md`).

### 3 · A genuinely breaking change requires a contract bump and a dual-publish window

1. Increment `kZukaContractVersion` in `lib/core/rpc/zuka_contract.dart`.
2. Publish the new surface **alongside** the old for at least one release
   cycle — an overload with a distinct signature, or a new function name.
3. Only once a build carrying the new contract is **observed to be widely
   installed** may an operator raise `client_contract_policy.min_contract`.

**Raising the floor is an operator act, never a migration.** `min_contract` is
data precisely so it is reversible in seconds.

> **The floor and the contract version are never bumped in the same breath.**
> Slice 1 shipped `min_contract = 1` against a fleet that sends no header,
> which would have refused **every installed build** in production — a control
> against silent breakage causing loud total breakage. Corrected in
> `20260807100006`; the rule exists because the mistake was made.

### 4 · Enforcement: a committed contract baseline

A snapshot of the client-reachable surface — function name, identity arguments,
return signature, and per-role EXECUTE — is **committed to the repository** and
compared against the live database by a test suite. Drift fails the suite unless
the contract version was bumped in the same change.

The baseline is **generated from a clean, complete apply**, never from a
developer's partially-migrated database.

### 5 · `service_role` is not a client

Server-to-server callers are exempt from contract enforcement: they have no app
version and cannot be out of date. Verified callers today:
`flutterwave-webhook` → `confirm_ticket_payment`, and
`initiate-flutterwave-payment` → `initiate_ticket_purchase`.

**Before guarding or narrowing any RPC, audit `supabase/functions/` for callers.**
Skipping that step is what broke the webhook.

## Consequences

- **Breaking changes become deliberate and slow.** That is the intent: the
  audience cannot be force-updated.
- **A new failure mode is created** — a stale baseline blocking a legitimate
  change. Mitigated by keeping regeneration a single documented command, and by
  requiring the contract bump to be stated in the commit rather than inferred.
- **The baseline is only as good as the database it came from.** Generated from
  an incomplete apply, it bakes in an incomplete contract. This is a real risk
  on this host, where a psql-direct apply cannot complete without the Storage
  service (`storage.buckets`).
- **Not retroactive.** It protects from ratification forward; it does not prove
  anything about surfaces already shipped.

## Alternatives rejected

**Version every RPC (`fn_v1`, `fn_v2`).** Doubles the surface, and every call
site must choose. The header carries version once, at the edge.

**Send the client version as an RPC parameter.** Rejected in slice 1 and worth
restating: it would change **every signature**, forcing DROP+recreate and
destroying exact-signature grants — *the control would be the hazard*.

**Force-update via app-store minimum version.** Not available on the timeline
that matters, useless to a user at a gate on 3G, and it does not protect the
window between a migration and an update.

**Do nothing / rely on review.** The three defects above all passed review and
were caught by execution.

## Enforcement from ratification (2026-08-09)

Binding on every migration from today, whether or not the baseline mechanism is
live yet:

1. **Audit `supabase/functions/` for server-side callers BEFORE guarding,
   narrowing, or changing any RPC.** Skipping this broke the Flutterwave
   webhook (`d837e76`), and a second server caller was found only afterwards.
2. **Never `CREATE OR REPLACE` from a signature read out of a migration file.**
   Dump it from live `pg_proc`. A wrong arity creates an overload silently.
3. **Use the four-grantee REVOKE** (`MIGRATION_GRANT_CONVENTION.md`) and prove
   the result with `has_function_privilege`, not by eye.
4. **Never raise `client_contract_policy.min_contract` in a migration.** It is
   an operator act, taken on observed install evidence.

Until the baseline exists, these are review obligations rather than mechanical
gates — which is precisely the `DOCTRINE-ONLY` state this ADR was written to
escape. Generating the baseline is therefore the highest-priority follow-on,
not an optional extra.

## Open items at proposal time

1. **The slice-1 build gate has never run.** Whether PostgREST exposes
   `request.headers` on a real HTTP request is unconfirmed — every slice-1
   assertion used psql `set_config()`, which simulates the header. If it fails,
   the transport is wrong and slice 1 needs rework. **This ADR's §3 dual-publish
   rule stands regardless**, but §1's mechanism assumes the header works.
2. **No baseline exists yet.** It cannot be generated on this host until the
   container stack is repaired and all migrations apply.
3. **`zuka-security` has not reviewed** the grant repair (`65bc0f0`), which
   touches money- and entry-adjacent functions.

---

*Proposed under ADR-016 and the Migration Grant Convention. This ADR proposes;
the founder disposes.*
*You cannot force-update a phone in Kampala.*
