# ZUKA Session Context Capsule

> ONE PAGE. Load this first in every session instead of restating the
> constitution in prompts (fable-bible 07 §2). If anything here conflicts
> with SOUL.md/the Bible, they win — and fix this file.
> Refreshed: 2026-07-14 (F006 done — added trap 11 + the client money-input
> pattern; per-session status lives in `_INDEX.md`, not here).

## Identity in two lines
ZUKA — Human Participation Infrastructure (Kampala; solo founder). Locked
terms: **Gathering** (not Event) · **Person** (not User) · Memory ≠ Media ·
trust is a **state, never a number** · UGX BIGINT minor units · GUID
`ZKA_<ENTITY>_<UUID>`. Stack locked (Flutter · Supabase · Flutterwave · …);
any new dependency ⇒ ADR. Three sacred proofs: 60-s Go Live · zero-login
discovery · 3-tap ticket — never regress.

## The standing traps (each has drawn blood; cite by name in DoD)
1. **Supabase auto-grant** — every public function is EXECUTE-granted to
   anon/authenticated by default. Every privileged fn: explicit
   `REVOKE … FROM PUBLIC, anon` + minimal GRANT, verified by
   `has_function_privilege` (effective ACL, never the migration text).
2. **`current_user` in SECURITY DEFINER = the owner, not the caller.** Bind
   identity with `auth.uid()` / JWT claim.
3. **Event-then-RAISE eats the audit** — `RAISE` after an event INSERT rolls
   the event back. Emit events as the LAST mutation; signal via return value.
4. **RETURNS TABLE output columns are implicit OUT-params** — bare column
   refs go ambiguous; qualify via a wrapping subquery.
5. **NOTICE-only tests can't fail.** Every assertion `RAISE EXCEPTION`;
   prove teeth (deliberate break ⇒ non-zero exit).
6. **No raw PII in `domain_events` payloads** — by-reference only (ADR-025
   posture).
7. **Anon reads are bounded** — hard LIMIT clamps, no unbounded params.
8. **Shared table + two trust domains ⇒ reader leak (RS024-F1).** New row
   class in an existing table ⇒ run the PRE-build reader sweep (_TEMPLATE
   §4a); prefer separate tables per trust domain.
9. **Comments must cite the code they claim exists** (F003-F1) — no
   intent-as-fact prose.
10. **Client clocks never decide admission/expiry** (S012/S013 clamp).
11. **Non-idempotent write RPC ⇒ client-side commit-once (F006).** A write with
    no server conflict key (e.g. `create_tier`, unlike `register_person`'s
    `ON CONFLICT`) duplicates on dropped-response + retry. The client is the only
    guard: a row that returned its id is **never** resubmitted; **no blanket
    retry** (ADR-021's retry-once is `register_person`-specific). Real fix = a
    server idempotency key. Corollary: a **human-typed field the backend switches
    on is load-bearing** — F006's `tier_name` → `ticket_type` (7 magic names);
    document the coupling, don't let a name silently grant a class.

## House patterns (copy, don't reinvent)
New table: `ENABLE`+`FORCE` RLS + explicit write REVOKE in the same
migration; writes only via RPCs. Versioned vendor assets: copy S020's
`vendor_terms_template` posture. Team scoping: `_vendor_company_ids_for_
caller()` (ADR-022). Races: FOR UPDATE / advisory lock / partial UNIQUE,
**proven** on the s018 concurrency harness. Errors: ZK-SQLSTATE registered +
mapped in `ZukaRpcClient` same-commit. New event types: register in the
Bible's event registry same-commit (ADR-015; append-only, forward-only
migrations, no rollbacks). Flutter: every call through `ZukaRpcClient`
(10s timeout, NO-CACHE list per ADR-021); deps are ADR-bounded. Money input:
one **integer-only** parser (no `double`/`num`) shared across every UGX/count
field, **mutation-proven** (a `2^53+1` round-trip reddens a float regression —
F006); `0` renders **"Free"**, never "UGX 0" (PriceText law).

## Environment (this machine)
Supabase CLI shim is unreliable here — apply migrations/suites via psql at
`127.0.0.1:54322` (user postgres / pw postgres). `supabase start
--ignore-health-check` (the "unhealthy" containers are a WSL2 false alarm).
First psql after idle can hang ~2 min — warm up with `SELECT 1`. Suites:
`supabase/tests/` (`run_all_tests.sh`); concurrency: `supabase/tests/
s018_concurrency/`.

## Process
One session = one task; frontmatter provenance; plan-gate before ambiguous
design; gates per CLAUDE.md routing (zuka-backend/tester/security/reviewer/
reality-checker; legal on personal data/money). Money/trust/identity/event-
store changes: plan first, wait for confirmation. Finalize or record
UNFINALIZED — never limbo. **Worktree isolation is MANDATORY when any
sibling session is live** (`git worktree add .claude/worktrees/<id> -b
session/<id>`; ff-only merge back — ratified 2026-07-10 after five
shared-index collisions in one night). Commits: explicit paths only (name
foreign files you are NOT staging), no AI trailer, docs straight to main.
Reviews: `_REVIEW_TEMPLATE.md`, oldest-debt-first.

## Where truth lives
`SOUL.md` → `docs/architecture/bible-v4/` → ADRs (`docs/architecture/`) →
concepts (`docs/concepts/`, proposals only) → design living doc → flutter
refs → **fable-bible** (`docs/fable-bible/`, audit + directives + model
routing). Session chain: `docs/sessions/` (+`_INDEX.md`), reviews:
`docs/session-reviews/`.
