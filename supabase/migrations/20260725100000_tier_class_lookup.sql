-- Migration: tier_class_lookup
-- Session: T2 (ticket-preview). Authority: ADR-037 decision 9 (O4-resolved) — tier_class
--   is a PLATFORM-ADMINISTERED enum, stamped by a server rule, not organiser-set.
-- Pattern: a lookup table like vendor_category (20260706100000) + resource_type (T1) —
--   extensible by INSERT, never a PG enum migration.
-- Forward-only. No rollback migration.

CREATE TABLE IF NOT EXISTS public.tier_class (
    code       TEXT PRIMARY KEY,
    label      TEXT NOT NULL,
    active     BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
INSERT INTO public.tier_class (code, label, sort_order) VALUES
    ('ordinary','Ordinary',10),('vip','VIP',20),('table','Table',30),('vendor','Vendor',40)
ON CONFLICT (code) DO UPDATE SET label = EXCLUDED.label, sort_order = EXCLUDED.sort_order;

ALTER TABLE public.gathering_tier
    ADD COLUMN IF NOT EXISTS tier_class TEXT REFERENCES public.tier_class(code);

ALTER TABLE public.resource_template
    ADD COLUMN IF NOT EXISTS tier_class TEXT REFERENCES public.tier_class(code);

-- a ticket_preview template MUST carry a tier_class; a non-ticket template must not.
ALTER TABLE public.resource_template
    DROP CONSTRAINT IF EXISTS resource_template_ticket_needs_class;
ALTER TABLE public.resource_template
    ADD CONSTRAINT resource_template_ticket_needs_class
    CHECK ((resource_type = 'ticket_preview') = (tier_class IS NOT NULL));

-- one ACTIVE ticket_preview per class (the auto-derive render depends on exactly one)
CREATE UNIQUE INDEX IF NOT EXISTS resource_template_one_active_ticket_per_class
    ON public.resource_template (tier_class)
    WHERE is_active AND resource_type = 'ticket_preview';

ALTER TABLE public.tier_class ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tier_class_read ON public.tier_class;
CREATE POLICY tier_class_read ON public.tier_class FOR SELECT TO anon, authenticated USING (TRUE);
REVOKE ALL ON public.tier_class FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.tier_class TO anon, authenticated;
