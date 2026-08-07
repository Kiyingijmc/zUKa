---
name: zuka-schema-contracts
description: >
  Use when writing or reviewing ANY ZUKA Supabase migration — creating or
  altering tables, columns, RLS policies, indexes, triggers, or a `public`
  function. Carries the definitive function-EXECUTE lock (the four-grantee
  REVOKE), the forward-only rule, the DROP+recreate signature blast radius,
  and the traps that have actually shipped and leaked: auto-granted EXECUTE,
  SECURITY DEFINER `current_user`, RLS policy-subquery column grants, domain
  event rollback, and PL/pgSQL RETURNS TABLE ambiguity. Triggers: "migration",
  "RLS", "grant", "RPC", "schema change", "SECURITY DEFINER", "0 rows".
---

# ZUKA Schema Contracts

**Authority:** `docs/architecture/MIGRATION_GRANT_CONVENTION.md` (ratified S050)
· ADR-015 (append-only) · ADR-016 · CLAUDE.md §5. Read the convention doc for
the full trap history; this skill is the working checklist.

## Non-negotiables

- **Forward-only.** No rollback migrations. Corrections append.
- **Append-only event store.** `domain_events` has no UPDATE/DELETE
  (`domain_events_append_only` enforces it). Corrections append.
- **Trust-state non-exposure is an RLS invariant** — raw trust dimensions are
  readable by no client role. See `zuka-trust-os`.
- **Money is `BIGINT`, integer minor units, UGX.** Never `DECIMAL`, never float.
- Any new dependency or extension requires an **ADR** first.

## The function-EXECUTE lock (use this, always)

Supabase's baseline default privileges `GRANT EXECUTE` on every newly created
`public` function to `anon`, `authenticated`, **and** `service_role` — as
explicit per-role grants applied at `CREATE FUNCTION` time, before your
migration runs. **Neither single-form REVOKE is sufficient:**

| Form written | What LEAKS |
|---|---|
| `REVOKE … FROM PUBLIC` | explicit `anon`, `authenticated`, `service_role` all survive |
| `REVOKE … FROM anon, authenticated` | the `PUBLIC` path **and** `service_role` survive |

Both forms shipped to `main` and both leaked live. Name **all four grantees**,
then grant back only the roles the function's own test asserts:

```sql
REVOKE EXECUTE ON FUNCTION public.fn(args)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.fn(args) TO authenticated;
```

Verify with `has_function_privilege`, never by eye.

## The local DB is never the grant-truth oracle

A running dev database **masks** grant drift (the s014 class). Grant truth comes
only from a clean apply — CI, or a fresh container with all migrations applied
in order. If you have not clean-applied, you have not verified the grant.

Note: on this machine `supabase db reset` trips a WSL2 health-check race. Stop
after ONE failure rather than retrying into a death spiral.

## Traps that have actually bitten this project

**DROP + recreate blast radius.** Changing a function's signature means
DROP+recreate, which silently destroys *exact-signature* grants and any test
teeth bound to the old signature. Re-assert grants in the same migration, and
check whether a harness registry (e.g. `s018_concurrency/run_all.sh`, an
explicit array) needs the new entry.

**SECURITY DEFINER + `current_user`.** Inside a SECURITY DEFINER function
`current_user` is the *owner*, not the caller. Use
`auth.uid()` or `request.jwt.claim.role`.

**RLS policy subqueries run with CALLER privileges.** A missing column grant
inside a policy subquery raises 42501 and surfaces as "0 rows" on the whole
read — not as a permission error. Extend the column-scoped grant, then prove it
with `SET ROLE anon`.

**Column-scoped grants are security, not style.** `SELECT *` on a
column-scoped table now errors by design (ADR-023 Addendum A). Grant the
columns the RPC needs and no more — broad grants have leaked raw
`tickets_sold`/`capacity` before.

**Domain event rollback.** `INSERT` into the event store and `RAISE` in the
same transaction destroys the event. Emit **after** the state change succeeds
and signal failure by return value, not by raising past an emit.

**PL/pgSQL `RETURNS TABLE` ambiguity.** Output columns are implicit OUT
parameters and collide with table columns of the same name. Qualify via a
wrapping subquery.

**New tables need explicit REVOKE too.** RLS is not privilege removal.

## Order of work

1. Write the test suite **before** the migration — the commit hook is
   test-or-REVOKE, and a hook-rejected commit leaves files staged where a later
   `--amend` can swallow them.
2. Write the migration; include the four-grantee REVOKE + explicit GRANT.
3. Check for duplicate migration timestamps (only a clean apply catches these).
4. Route: `zuka-reviewer` + `zuka-backend`; add `zuka-security` for anything
   touching money, trust, identity, or the event store.
