-- Migration: fn_tier_class_stamp
-- Session: T2 (ticket-preview). Authority: ADR-037 decision 9 (O4-resolved). tier_class
--   is PLATFORM-SET: stamped by rule at creation, VIP only by an admin grant, immutable
--   after the tier's first paid issue (the ADR-035 category-lock analog).
-- Forward-only. No rollback migration.

-- Stamp rule (BEFORE INSERT): only fills a NULL class, so an explicit admin-set value
-- (e.g. a future seeded fixture) still wins. vip is NEVER auto-stamped — it needs a grant.
CREATE OR REPLACE FUNCTION public.gathering_tier_stamp_class()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.tier_class IS NULL THEN
        NEW.tier_class := CASE
            WHEN NEW.vendor_category_id IS NOT NULL THEN 'vendor'
            WHEN COALESCE(NEW.seats_per_unit, 1) > 1  THEN 'table'
            ELSE 'ordinary'
        END;
    END IF;
    RETURN NEW;
END $$;

-- Internal trigger helper: fully REVOKEd — no client role calls it directly; the trigger
-- fires it as the table owner regardless (ADR-027 "fully-REVOKEd internal helper").
REVOKE EXECUTE ON FUNCTION public.gathering_tier_stamp_class() FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS trg_gathering_tier_stamp_class ON public.gathering_tier;
CREATE TRIGGER trg_gathering_tier_stamp_class
    BEFORE INSERT ON public.gathering_tier
    FOR EACH ROW EXECUTE FUNCTION public.gathering_tier_stamp_class();

-- Admin reclass — the ONLY path to vip. service_role only; pre-paid only.
-- SECURITY DEFINER + REVOKE FROM PUBLIC (the path-independent lock).
CREATE OR REPLACE FUNCTION public.set_tier_class(p_tier_id UUID, p_class TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_sold INT;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.tier_class WHERE code = p_class AND active) THEN
        RAISE EXCEPTION 'ZK422 unknown tier_class %', p_class;
    END IF;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier WHERE id = p_tier_id;
    IF v_sold IS NULL THEN
        RAISE EXCEPTION 'ZK404 tier not found';
    END IF;
    IF v_sold > 0 THEN
        RAISE EXCEPTION 'ZK423 tier_class is immutable after a paid issue';
    END IF;
    UPDATE public.gathering_tier
       SET tier_class = p_class, updated_at = now()
     WHERE id = p_tier_id;
END $$;

-- Supabase's ALTER DEFAULT PRIVILEGES grants EXECUTE to anon/authenticated DIRECTLY on a
-- new public function (not via PUBLIC), so REVOKE FROM PUBLIC alone leaves the grant. Revoke
-- from all three explicitly, then grant ONLY service_role — this is the admin-only path to vip.
REVOKE ALL ON FUNCTION public.set_tier_class(UUID, TEXT) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_tier_class(UUID, TEXT) TO service_role;
