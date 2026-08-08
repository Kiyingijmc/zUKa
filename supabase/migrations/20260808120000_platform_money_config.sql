-- Migration: platform_money_config
-- Spec: docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md §4-§5, §8
-- Posture: single-row founder-tunable config for the cap ladder + circuit breaker.
--          Values are ARITHMETIC thresholds, not trust (DRL-1 safe). No client role
--          reads this table; organisers learn their cap only through structured errors
--          (client read RPC deferred with the earnings surface — spec §11).
-- Forward-only. No rollback migration.

CREATE TABLE public.platform_money_config (
    id                  BOOLEAN     PRIMARY KEY DEFAULT TRUE CHECK (id),
    -- ladder: ordered array of rungs {clean_events, cap_ugx, max_concurrent}
    ladder              JSONB       NOT NULL DEFAULT '[
        {"clean_events": 0, "cap_ugx": 5000000,   "max_concurrent": 1},
        {"clean_events": 1, "cap_ugx": 20000000,  "max_concurrent": 2},
        {"clean_events": 3, "cap_ugx": 50000000,  "max_concurrent": 3},
        {"clean_events": 5, "cap_ugx": 150000000, "max_concurrent": 3}
    ]'::jsonb,
    clean_window_days   INTEGER     NOT NULL DEFAULT 7  CHECK (clean_window_days >= 0),
    grace_days          INTEGER     NOT NULL DEFAULT 14 CHECK (grace_days >= 0),
    soft_ceiling_ugx    BIGINT      NOT NULL DEFAULT 30000000 CHECK (soft_ceiling_ugx >= 0),
    hard_ceiling_ugx    BIGINT      NOT NULL DEFAULT 60000000 CHECK (hard_ceiling_ugx >= 0),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

REVOKE ALL ON TABLE public.platform_money_config FROM PUBLIC, anon, authenticated;
-- service_role retains its default table privileges (config reads happen inside
-- SECURITY DEFINER functions; no client role touches the row directly).

INSERT INTO public.platform_money_config (id) VALUES (TRUE);

CREATE OR REPLACE FUNCTION public.set_platform_money_config(
    p_actor             UUID,
    p_ladder            JSONB   DEFAULT NULL,
    p_clean_window_days INTEGER DEFAULT NULL,
    p_grace_days        INTEGER DEFAULT NULL,
    p_soft_ceiling_ugx  BIGINT  DEFAULT NULL,
    p_hard_ceiling_ugx  BIGINT  DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_old public.platform_money_config%ROWTYPE;
    v_new public.platform_money_config%ROWTYPE;
BEGIN
    SELECT * INTO v_old FROM public.platform_money_config WHERE id FOR UPDATE;

    UPDATE public.platform_money_config
       SET ladder            = COALESCE(p_ladder,            ladder),
           clean_window_days = COALESCE(p_clean_window_days, clean_window_days),
           grace_days        = COALESCE(p_grace_days,        grace_days),
           soft_ceiling_ugx  = COALESCE(p_soft_ceiling_ugx,  soft_ceiling_ugx),
           hard_ceiling_ugx  = COALESCE(p_hard_ceiling_ugx,  hard_ceiling_ugx),
           updated_at        = now()
     WHERE id
    RETURNING * INTO v_new;

    -- Emit AFTER the state change (domain-event rollback trap).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    ) VALUES (
        'Platform',
        '00000000-0000-0000-0000-000000000000',
        'PlatformMoneyConfigChanged',
        1,
        jsonb_build_object(
            'old', jsonb_build_object('ladder', v_old.ladder,
                'clean_window_days', v_old.clean_window_days, 'grace_days', v_old.grace_days,
                'soft_ceiling_ugx', v_old.soft_ceiling_ugx, 'hard_ceiling_ugx', v_old.hard_ceiling_ugx),
            'new', jsonb_build_object('ladder', v_new.ladder,
                'clean_window_days', v_new.clean_window_days, 'grace_days', v_new.grace_days,
                'soft_ceiling_ugx', v_new.soft_ceiling_ugx, 'hard_ceiling_ugx', v_new.hard_ceiling_ugx)
        ),
        jsonb_build_object('source', 'rpc:set_platform_money_config', 'version', 1),
        p_actor
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.set_platform_money_config(UUID, JSONB, INTEGER, INTEGER, BIGINT, BIGINT)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.set_platform_money_config(UUID, JSONB, INTEGER, INTEGER, BIGINT, BIGINT)
  TO service_role;
