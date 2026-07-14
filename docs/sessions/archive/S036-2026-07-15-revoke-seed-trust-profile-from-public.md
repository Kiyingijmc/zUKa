---
session_id:    "S036"
date:          "2026-07-15"
slug:          "revoke-seed-trust-profile-from-public"
parent_session: "RNDS001"
status:        "DONE"
task_domain:   "trust_os"
touches_money: false
touches_trust_or_identity: true
drl_impact:    "none"
touches_dormant_capability: "none"
---

# ZUKA — Session S036 · close the seed_trust_profile PUBLIC leak (RNDS001 HIGH)

A trust_os hygiene fix surfaced by the RNDS001 independent review (the review-debt paydown).

## The task
`seed_trust_profile(UUID)` is a SECURITY DEFINER function that forges `trust_profile` rows +
a `TrustProfileSeeded` ledger event — it must be owner-only. Its original REVOKE
(`20260630160005_trust_profile.sql:163`) targeted `FROM anon, authenticated` (role-specific),
but the function carries the Postgres vanilla PUBLIC `=X` grant, so anon reached it via PUBLIC
(`has_function_privilege('anon', …) = true` on the live DB — the only SECURITY DEFINER
function still leaking this way). Exposure: an anon caller with a valid `person.id` could seed
a trust profile, version-bump that person row, and inject a forged-attribution ledger event
(bounded → HIGH, not Critical).

## What shipped
- `supabase/migrations/20260715100000_revoke_seed_trust_profile_from_public.sql` — forward-only
  `REVOKE EXECUTE ON FUNCTION public.seed_trust_profile(UUID) FROM PUBLIC`.
- `supabase/tests/s005_rls_verification.sql` — a `[S036]` effective-ACL regression assertion.

## Verification (DoD)
- [x] Effective ACL after: `{postgres=X/postgres}` → anon=f / auth=f / service_role=f (leak closed).
- [x] `register_person` still provisions (owner-call) — `s022` ALL 15 PASS.
- [x] `s005` `[S036]` PASS; teeth proven (leak-open → exit 3; restored → exit 0).
- [x] Full sweep green except the pre-existing `f006` env-SKIP (not a regression).
- [x] Forward-only; no behaviour change for any legitimate path.

## Gates
`zuka-security` pre-specified this exact fix in RNDS001 (+ confirmed `register_person` survives).
Applied result verified live inline (effective ACL / register_person / teeth), disclosed in
`docs/session-reviews/RS036.md`. Landed `main` ff-only `57259b4`.

Discharges backlog `revoke-execute-on-function-public-seed` + the RNDS001 HIGH.
