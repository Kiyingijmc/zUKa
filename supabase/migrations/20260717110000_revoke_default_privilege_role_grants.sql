-- 20260717110000_revoke_default_privilege_role_grants.sql
-- S050 · schema_change · forward-only security lockdown — close the default-ACL grant leaks.
--
-- THE TRAP (memory project_supabase_auto_grant, corrections 1–3). Supabase's
-- baseline default privileges GRANT EXECUTE on EVERY new public function to anon,
-- authenticated AND service_role as EXPLICIT per-role grants (they are NOT the
-- vanilla PUBLIC `=X` grant). Therefore NEITHER single-form lock is sufficient:
--   * `REVOKE … FROM PUBLIC`               — strips only the PUBLIC path; the
--         explicit anon/authenticated/service_role grants survive.
--         (_tier_is_open leaked all three this way — 20260716120000:95;
--          seed_trust_profile leaked service_role this way — 20260715100000:16.)
--   * `REVOKE … FROM anon, authenticated`  — misses the PUBLIC path AND service_role.
--         (drain_notification_dispatch leaked service_role this way —
--          20260714100002:299 revoked PUBLIC/anon/authenticated but not service_role.)
-- A 2026-07-17 CLEAN-APPLY sweep (fresh container, 94 migrations via psql in order,
-- then all 32 suites) caught three functions reachable by roles their OWN tests
-- forbid. The running dev DB masked them (s014-class grant drift) — so CI / a clean
-- `supabase db reset`, never the local DB, is the grant-truth oracle.
--
-- THE DEFINITIVE LOCK (ratified this session — see docs/architecture/
-- MIGRATION_GRANT_CONVENTION.md): name ALL FOUR grantees in the REVOKE —
--   REVOKE EXECUTE ON FUNCTION … FROM PUBLIC, anon, authenticated, service_role;
-- then GRANT back ONLY the client roles each function's own test asserts. This is
-- path-independent: one statement strips the PUBLIC grant AND every explicit
-- per-role grant, whatever the create-time default-privilege posture was.
--
-- Grants only — NO function body changes. The SECURITY DEFINER / owner callers run
-- as the function owner (postgres), who keeps EXECUTE by ownership regardless of
-- these REVOKEs, so every internal engine / cron / register_person call is
-- unaffected. Effective ACL is verified via has_function_privilege in the DO-block
-- below AND by the standing suites (s033[10], s005[S036], s028[11]) — the REVOKE
-- text is never the oracle. Forward-only; no rollback (CLAUDE.md migration rule).

-- 1. _tier_is_open(BOOLEAN,INT,INT,TEXT) — pure predicate, reads no table.
--    authenticated ONLY (its two SECURITY DEFINER callers run as owner).
--    s033[10] asserts anon=f, authenticated=t. Was anon=t,auth=t,svc=t on clean-apply.
REVOKE EXECUTE ON FUNCTION public._tier_is_open(BOOLEAN, INT, INT, TEXT)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public._tier_is_open(BOOLEAN, INT, INT, TEXT)
    TO authenticated;

-- 2. seed_trust_profile(UUID) — SECURITY DEFINER; forges trust_profile rows + a
--    TrustProfileSeeded ledger event, so NO client role may call it. OWNER-ONLY.
--    register_person calls it as owner (fn_register_person.sql:142-144) → unaffected.
--    s005[S036] asserts anon=f, auth=f, service_role=f. Was svc=t on clean-apply.
REVOKE EXECUTE ON FUNCTION public.seed_trust_profile(UUID)
    FROM PUBLIC, anon, authenticated, service_role;

-- 3. drain_notification_dispatch() — pgmq drain; runs under pg_cron as the job
--    owner (postgres). Least-privilege: OWNER-ONLY, not even service_role.
--    s028[11] asserts service_role=f. Was svc=t on clean-apply.
REVOKE EXECUTE ON FUNCTION public.drain_notification_dispatch()
    FROM PUBLIC, anon, authenticated, service_role;

-- Sanity check (defence in depth; the suites above are the primary teeth).
-- EFFECTIVE ACL via has_function_privilege — never the REVOKE text.
DO $$
BEGIN
    IF has_function_privilege('anon','public._tier_is_open(boolean,int,int,text)','EXECUTE')
       OR has_function_privilege('service_role','public._tier_is_open(boolean,int,int,text)','EXECUTE')
       OR NOT has_function_privilege('authenticated','public._tier_is_open(boolean,int,int,text)','EXECUTE') THEN
        RAISE EXCEPTION '[S050] _tier_is_open ACL wrong — want anon=f, service_role=f, authenticated=t';
    END IF;
    IF has_function_privilege('anon','public.seed_trust_profile(uuid)','EXECUTE')
       OR has_function_privilege('authenticated','public.seed_trust_profile(uuid)','EXECUTE')
       OR has_function_privilege('service_role','public.seed_trust_profile(uuid)','EXECUTE') THEN
        RAISE EXCEPTION '[S050] seed_trust_profile not owner-only';
    END IF;
    IF has_function_privilege('anon','public.drain_notification_dispatch()','EXECUTE')
       OR has_function_privilege('authenticated','public.drain_notification_dispatch()','EXECUTE')
       OR has_function_privilege('service_role','public.drain_notification_dispatch()','EXECUTE') THEN
        RAISE EXCEPTION '[S050] drain_notification_dispatch not owner-only';
    END IF;
    RAISE NOTICE '[S050] effective ACLs locked: _tier_is_open=authenticated-only, seed_trust_profile & drain owner-only';
END $$;
