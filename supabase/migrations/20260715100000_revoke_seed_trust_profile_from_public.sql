-- 20260715100000_revoke_seed_trust_profile_from_public.sql
-- S036 · trust_os · forward-only hygiene — close the seed_trust_profile PUBLIC leak (RNDS001 HIGH).
--
-- seed_trust_profile(UUID) is SECURITY DEFINER and MUST be owner-only: it forges
-- trust_profile rows + a TrustProfileSeeded ledger event, so no client role may call it.
-- Its original REVOKE (20260630160005_trust_profile.sql:163) targeted `FROM anon, authenticated`
-- (role-specific), but the function carries the Postgres vanilla PUBLIC `=X` grant — so anon
-- reached it VIA PUBLIC (has_function_privilege('anon',…)=t). The path-independent lock is
-- `FROM PUBLIC`. register_person is postgres-owned and calls this as OWNER
-- (fn_register_person.sql:142-144) → unaffected. Verify EFFECTIVE ACL after apply, never the
-- REVOKE text (project_supabase_auto_grant / F003 correction / RNDS001).
--
-- Forward-only; no rollback (CLAUDE.md migration rule). No behaviour change for any legitimate
-- path — only the illegitimate anon/authenticated-via-PUBLIC route is closed.

REVOKE EXECUTE ON FUNCTION public.seed_trust_profile(UUID) FROM PUBLIC;
