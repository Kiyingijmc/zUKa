-- Migration: gathering_resource_binding
-- Session: T1 (resource-templates). Authority: ADR-037 §1.
-- WHY: which ZUKA style a gathering wears on a given surface, plus the bounded `fill`.
--   The durable template is NEVER mutated by a binding (same template/snapshot
--   discipline as S022's menu_template → vendor_event_menu).
-- READ POSTURE: anon may read the binding of a DISCOVERABLE gathering (Proof 2 —
--   zero-login discovery renders the Detail hero). Write is organiser-only, via the
--   RPC in 20260724100002 (direct table write is revoked).
--
-- PREDICATE PROVENANCE: the read policy below reuses the EXACT discoverability
--   predicate `gathering_detail` enforces (20260719100000, live-verified via
--   `\sf public.gathering_detail` at build time) — `is_discoverable = true AND
--   status <> 'DRAFT'` — so this binding never leaks ahead of the Detail read it
--   feeds. Do not diverge this predicate from gathering_detail's without updating
--   both in the same migration.
--
-- Forward-only. No rollback migration.

CREATE TABLE IF NOT EXISTS public.gathering_resource (
    id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    gathering_id         UUID NOT NULL REFERENCES public.gathering(id) ON DELETE CASCADE,
    resource_type        TEXT NOT NULL REFERENCES public.resource_type(code),
    resource_template_id UUID NOT NULL REFERENCES public.resource_template(id),
    fill                 JSONB NOT NULL DEFAULT '{}'::jsonb,
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT gathering_resource_one_per_surface UNIQUE (gathering_id, resource_type)
);

-- the bound template must BE of the surface it is bound to (composite FK)
CREATE UNIQUE INDEX IF NOT EXISTS resource_template_id_type
    ON public.resource_template (id, resource_type);

ALTER TABLE public.gathering_resource
    DROP CONSTRAINT IF EXISTS gathering_resource_template_type_match;
ALTER TABLE public.gathering_resource
    ADD CONSTRAINT gathering_resource_template_type_match
    FOREIGN KEY (resource_template_id, resource_type)
    REFERENCES public.resource_template (id, resource_type);

ALTER TABLE public.gathering_resource ENABLE ROW LEVEL SECURITY;

-- anon/authenticated read for a discoverable gathering (mirrors gathering_detail's
-- exact predicate — see PREDICATE PROVENANCE above)
DROP POLICY IF EXISTS gathering_resource_public_read ON public.gathering_resource;
CREATE POLICY gathering_resource_public_read ON public.gathering_resource
    FOR SELECT TO anon, authenticated
    USING (EXISTS (SELECT 1 FROM public.gathering g
                    WHERE g.id = gathering_id
                      AND g.is_discoverable = true
                      AND g.status <> 'DRAFT'));

-- Trap #2 (policy-subquery column privilege): the USING predicate above reads THREE
-- columns of public.gathering — id, is_discoverable, status. A policy subquery is
-- evaluated with the CALLER's privileges, so anon needs SELECT on each of those
-- columns or the whole read fails with "permission denied for table gathering"
-- (SQLSTATE 42501) instead of returning zero rows. anon has NO table-wide SELECT on
-- gathering; it holds only the column-scoped grant established for the identical
-- gathering_tier case (`20260630180000_gathering_tier.sql:117`:
-- `GRANT SELECT (id, is_discoverable) ON public.gathering TO anon`) — which does NOT
-- include `status`. So we extend that same column-scoped grant by exactly one column.
--
-- Why `status` and not dropping the DRAFT floor: `gathering_detail` already returns
-- `status` to anon, so this exposes no new information, and keeping `status <> 'DRAFT'`
-- preserves the RS029-F2 defense-in-depth floor (an unpublished row never leaks even if
-- is_discoverable is flipped out-of-band) — a floor gathering_tier's older policy lacks.
-- Column-scoped, never a table-wide grant.
GRANT SELECT (id, is_discoverable, status) ON public.gathering TO anon;

-- Trap #1 (Supabase auto-grant on new objects): explicit REVOKE before GRANT — RLS
-- alone (no INSERT/UPDATE/DELETE policy exists) already blocks the write, but "grant
-- the minimum" means the raw ACL should not carry it either.
REVOKE ALL ON public.gathering_resource FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.gathering_resource TO anon, authenticated;
-- no direct INSERT/UPDATE/DELETE grant: writes go through set_gathering_resource
