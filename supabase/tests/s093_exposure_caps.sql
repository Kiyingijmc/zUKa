-- S093 (exposure-capped-direct-settlement) — verification suite
--
-- Spec:  docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md
-- Plan:  docs/superpowers/plans/2026-08-08-exposure-capped-direct-settlement.md
--
-- Single transaction; a RAISE aborts the run non-zero and nothing persists.
\set ON_ERROR_STOP on
BEGIN;

-- ── §A · platform_money_config ────────────────────────────────────────────
DO $$
DECLARE v_row public.platform_money_config%ROWTYPE;
BEGIN
    -- [A1] exactly one seeded row with the spec defaults
    SELECT * INTO v_row FROM public.platform_money_config WHERE id;
    IF NOT FOUND THEN RAISE EXCEPTION '[FAIL][A1] config row missing'; END IF;
    IF v_row.clean_window_days <> 7 OR v_row.grace_days <> 14
       OR v_row.soft_ceiling_ugx <> 30000000 OR v_row.hard_ceiling_ugx <> 60000000
       OR jsonb_array_length(v_row.ladder) <> 4 THEN
        RAISE EXCEPTION '[FAIL][A1] seeded defaults do not match spec §4/§5';
    END IF;
    RAISE NOTICE '[PASS][A1] config seeded to spec defaults';

    -- [A2] a second row is impossible
    BEGIN
        INSERT INTO public.platform_money_config (id) VALUES (FALSE);
        RAISE EXCEPTION '[FAIL][A2] second config row accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][A2] second row rejected by CHECK';
    END;
END $$;

DO $$
BEGIN
    -- [A3] ACLs: set_ fn is service_role-only; table has no client privileges
    IF has_function_privilege('anon',
        'public.set_platform_money_config(uuid,jsonb,int,int,bigint,bigint)', 'EXECUTE')
    OR has_function_privilege('authenticated',
        'public.set_platform_money_config(uuid,jsonb,int,int,bigint,bigint)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][A3] client role can EXECUTE set_platform_money_config';
    END IF;
    IF NOT has_function_privilege('service_role',
        'public.set_platform_money_config(uuid,jsonb,int,int,bigint,bigint)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][A3] service_role lost EXECUTE';
    END IF;
    IF has_table_privilege('anon', 'public.platform_money_config', 'SELECT')
    OR has_table_privilege('authenticated', 'public.platform_money_config', 'SELECT') THEN
        RAISE EXCEPTION '[FAIL][A3] client role can SELECT platform_money_config';
    END IF;
    RAISE NOTICE '[PASS][A3] config ACLs are tight';
END $$;

DO $$
DECLARE v_actor UUID; v_events INT;
BEGIN
    -- [A4] set_ fn patches only non-NULL params + appends the change event
    SELECT id INTO v_actor FROM public.person LIMIT 1;
    IF v_actor IS NULL THEN
        RAISE NOTICE '[SKIP][A4] no person row in this DB — covered by fixtures in §B';
        RETURN;
    END IF;
    PERFORM public.set_platform_money_config(v_actor, NULL, 9, NULL, NULL, NULL);
    IF (SELECT clean_window_days FROM public.platform_money_config WHERE id) <> 9
    OR (SELECT grace_days FROM public.platform_money_config WHERE id) <> 14 THEN
        RAISE EXCEPTION '[FAIL][A4] patch semantics wrong (9/14 expected)';
    END IF;
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'PlatformMoneyConfigChanged';
    IF v_events < 1 THEN
        RAISE EXCEPTION '[FAIL][A4] no PlatformMoneyConfigChanged event appended';
    END IF;
    RAISE NOTICE '[PASS][A4] config patch + event';
END $$;

ROLLBACK;
