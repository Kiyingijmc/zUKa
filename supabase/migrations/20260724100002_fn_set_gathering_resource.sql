-- Migration: fn_set_gathering_resource
-- Session: T1. Authority: ADR-037 §1, §6 (plan seam).
-- The ONLY write path to gathering_resource. Organiser-only, upsert, idempotent.
-- SECURITY DEFINER + explicit REVOKE FROM PUBLIC (the path-independent lock —
--   a role-specific revoke leaks when a PUBLIC =X grant exists).
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.set_gathering_resource(
    p_gathering_id UUID,
    p_resource_type TEXT,
    p_template_id UUID,
    p_fill JSONB DEFAULT '{}'::jsonb
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_person UUID; v_id UUID;
BEGIN
    -- caller must be the organiser of this gathering (auth.uid(), never current_user)
    SELECT p.id INTO v_person FROM public.person p WHERE p.auth_user_id = auth.uid();
    IF v_person IS NULL THEN RAISE EXCEPTION 'ZK401 not a person'; END IF;

    IF NOT EXISTS (SELECT 1 FROM public.gathering g
                    WHERE g.id = p_gathering_id AND g.organiser_id = v_person) THEN
        RAISE EXCEPTION 'ZK403 not the organiser of this gathering';
    END IF;

    -- plan seam (T5): default-allow, real tiers land with their own ADR
    IF NOT public.can_use_template(v_person, p_template_id) THEN
        RAISE EXCEPTION 'ZK402 template not available on this plan';
    END IF;

    INSERT INTO public.gathering_resource (gathering_id, resource_type, resource_template_id, fill)
    VALUES (p_gathering_id, p_resource_type, p_template_id, COALESCE(p_fill,'{}'::jsonb))
    ON CONFLICT (gathering_id, resource_type) DO UPDATE
        SET resource_template_id = EXCLUDED.resource_template_id,
            fill                 = EXCLUDED.fill,
            updated_at           = now()
    RETURNING id INTO v_id;

    RETURN v_id;
END $$;

-- T5 SEAM: default-allow. Real plan tiers require their own ADR + legal + security.
CREATE OR REPLACE FUNCTION public.can_use_template(p_person UUID, p_template UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
    SELECT COALESCE((SELECT plan_min = 'free' FROM public.resource_template WHERE id = p_template), FALSE);
$$;

-- Trap #1 (Supabase auto-grant on new objects): REVOKE must name anon/authenticated/
-- service_role explicitly, not just PUBLIC — a role-specific default-privilege grant
-- survives a PUBLIC-only revoke. Verified: has_function_privilege('anon', …) = f.
REVOKE ALL ON FUNCTION public.set_gathering_resource(UUID,TEXT,UUID,JSONB) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.can_use_template(UUID,UUID)                  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_gathering_resource(UUID,TEXT,UUID,JSONB) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_use_template(UUID,UUID)                  TO authenticated;
