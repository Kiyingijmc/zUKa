-- Migration: resource_template_catalog
-- Session: T1 (resource-templates) — the ZUKA-authored visual template catalog.
-- Authority: ADR-037 (this entity's gate) · LIVING_DOC §5 A-08/A-09 (the template door
--   S057 left open — poster_editor_screen.dart:315) · ADR-009 (spec is a DESIGN, not
--   Media bytes) · ADR-015 (versions append; no in-place mutation) · Vol 25 Brand.
--
-- WHY: Door 2 ("own photo") shipped in S057; Door 1 (the three A-09 ZUKA styles) never
--   did. This is its backend home — plus the generalisation to every future resource
--   (ticket_preview now; flyer/signage/social later) so T3-T6 are additive.
--
-- SHAPE: `resource_type` is a LOOKUP TABLE, not a PG enum (ADR-037 O1) — it carries the
--   two behavioural flags below and extends with an INSERT, never a type migration.
--
-- THE SPLIT RULE (the load-bearing invariant): a credential-bearing surface can only
--   ever carry a ZUKA-authored template. Enforced as a CHECK via a trigger-free
--   denormalised flag copy, so it holds against direct SQL, not just the RPC.
--
-- QR POSTURE: every slot of kind 'qr' in every template spec uses painter 'deeplink'
--   (grants nothing; T3 builds the resolver). The 'credential' painter is
--   Smart-Bucket-only (ADR-036) and is NEVER reachable from this table.
--
-- Forward-only. No rollback migration.

-- ── 1 · the resource type lookup ─────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.resource_type (
    code                  TEXT PRIMARY KEY,
    label                 TEXT        NOT NULL,
    is_credential_bearing BOOLEAN     NOT NULL DEFAULT FALSE,
    allows_user_upload    BOOLEAN     NOT NULL DEFAULT FALSE,
    created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- A credential-bearing surface may never accept a user upload.
    CONSTRAINT resource_type_credential_no_upload
        CHECK (NOT (is_credential_bearing AND allows_user_upload))
);

COMMENT ON TABLE public.resource_type IS
    'Surfaces that have a ZUKA display style. Adding a resource type is an INSERT '
    '(+ a client render binding), never a schema change. ADR-037.';

INSERT INTO public.resource_type (code, label, is_credential_bearing, allows_user_upload)
VALUES ('poster',         'Poster',         FALSE, TRUE),
       ('ticket_preview', 'Ticket preview', TRUE,  FALSE)
ON CONFLICT (code) DO UPDATE
    SET label                 = EXCLUDED.label,
        is_credential_bearing = EXCLUDED.is_credential_bearing,
        allows_user_upload    = EXCLUDED.allows_user_upload;

-- ── 2 · the catalog ──────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.resource_template (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    resource_type   TEXT        NOT NULL REFERENCES public.resource_type(code),
    name            TEXT        NOT NULL,
    version         INTEGER     NOT NULL DEFAULT 1,
    is_active       BOOLEAN     NOT NULL DEFAULT TRUE,
    authorship      TEXT        NOT NULL DEFAULT 'zuka'
                                CHECK (authorship IN ('zuka','user_upload')),
    owner_person_id UUID        REFERENCES public.person(id) ON DELETE CASCADE,
    spec            JSONB       NOT NULL,
    plan_min        TEXT        NOT NULL DEFAULT 'free',   -- T5 seam ONLY
    -- denormalised copy of the type flag so the split rule is a CHECK, not a trigger
    is_credential_bearing BOOLEAN NOT NULL DEFAULT FALSE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT resource_template_split_rule
        CHECK (NOT (is_credential_bearing AND authorship = 'user_upload')),
    CONSTRAINT resource_template_zuka_has_no_owner
        CHECK ((authorship = 'zuka') = (owner_person_id IS NULL))
);

-- one ACTIVE version per (type, name, owner) — ADR-015: edits append a new version
CREATE UNIQUE INDEX IF NOT EXISTS resource_template_one_active
    ON public.resource_template (resource_type, name, COALESCE(owner_person_id, '00000000-0000-0000-0000-000000000000'::uuid))
    WHERE is_active;

-- keep the denormalised flag honest on write
CREATE OR REPLACE FUNCTION public.resource_template_sync_credential_flag()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    SELECT rt.is_credential_bearing INTO NEW.is_credential_bearing
      FROM public.resource_type rt WHERE rt.code = NEW.resource_type;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_resource_template_sync_flag ON public.resource_template;
CREATE TRIGGER trg_resource_template_sync_flag
    BEFORE INSERT OR UPDATE OF resource_type ON public.resource_template
    FOR EACH ROW EXECUTE FUNCTION public.resource_template_sync_credential_flag();

-- ── 3 · RLS ──────────────────────────────────────────────────────────────────
-- Read: the ZUKA catalog is public (zero-login discovery renders from it — Proof 2).
-- User-upload rows (T4) are readable only by their owner.
-- Write: no client role writes this table at MVP; ZUKA templates arrive by migration.
ALTER TABLE public.resource_type     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.resource_template ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS resource_type_read ON public.resource_type;
CREATE POLICY resource_type_read ON public.resource_type
    FOR SELECT TO anon, authenticated USING (TRUE);

DROP POLICY IF EXISTS resource_template_read_zuka ON public.resource_template;
CREATE POLICY resource_template_read_zuka ON public.resource_template
    FOR SELECT TO anon, authenticated
    USING (authorship = 'zuka' AND is_active);

DROP POLICY IF EXISTS resource_template_read_own ON public.resource_template;
CREATE POLICY resource_template_read_own ON public.resource_template
    FOR SELECT TO authenticated
    USING (authorship = 'user_upload'
           AND owner_person_id IN (SELECT p.id FROM public.person p WHERE p.auth_user_id = auth.uid()));

-- Trap #1 (Supabase auto-grant on new objects): default privileges grant broad DML to
-- anon/authenticated/service_role on any freshly-created table; RLS with no INSERT/
-- UPDATE/DELETE policy already blocks the write, but "grant the minimum" is explicit
-- REVOKE-then-GRANT, not reliance on RLS alone as the only line of defence.
REVOKE ALL ON public.resource_type     FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON public.resource_template FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.resource_type     TO anon, authenticated;
GRANT SELECT ON public.resource_template TO anon, authenticated;

-- ── 4 · seed the three A-09 poster styles ────────────────────────────────────
-- Founder-approved 2026-07-18 (A-09). Colour names are design tokens, resolved by the
-- client renderer; the no-coral law rides in brandLaw and is enforced by the renderer.
INSERT INTO public.resource_template (resource_type, name, version, authorship, plan_min, spec)
VALUES
('poster','midnight',1,'zuka','free', $json${
  "layout":"poster.4x5","palette":"midnight",
  "slots":[
    {"id":"hero_photo","kind":"image","editable":true,"source":"fill|gathering.poster_object_path"},
    {"id":"title","kind":"text","editable":true,"source":"fill|gathering.title","maxLen":60},
    {"id":"datetime","kind":"text","editable":false,"source":"gathering.starts_at"},
    {"id":"venue","kind":"text","editable":false,"source":"gathering.venue_name"},
    {"id":"price","kind":"text","editable":false,"source":"gathering.min_price_ugx"},
    {"id":"brandmark","kind":"brandmark","editable":false,"locked":true},
    {"id":"qr","kind":"qr","editable":false,"locked":true,"painter":"deeplink"}
  ],
  "colorSet":["midnight","ink5","emberGold"],
  "locked":["typography","spacing","qr","brandmark"],
  "brandLaw":{"noCoralOnPosters":true}
}$json$::jsonb),
('poster','ember_gold',1,'zuka','free', $json${
  "layout":"poster.4x5","palette":"emberGold",
  "slots":[
    {"id":"hero_photo","kind":"image","editable":true,"source":"fill|gathering.poster_object_path"},
    {"id":"title","kind":"text","editable":true,"source":"fill|gathering.title","maxLen":60},
    {"id":"datetime","kind":"text","editable":false,"source":"gathering.starts_at"},
    {"id":"venue","kind":"text","editable":false,"source":"gathering.venue_name"},
    {"id":"price","kind":"text","editable":false,"source":"gathering.min_price_ugx"},
    {"id":"brandmark","kind":"brandmark","editable":false,"locked":true},
    {"id":"qr","kind":"qr","editable":false,"locked":true,"painter":"deeplink"}
  ],
  "colorSet":["emberGold","midnight"],
  "locked":["typography","spacing","qr","brandmark"],
  "brandLaw":{"noCoralOnPosters":true}
}$json$::jsonb),
('poster','kampala_forest',1,'zuka','free', $json${
  "layout":"poster.4x5","palette":"kampalaForest",
  "slots":[
    {"id":"hero_photo","kind":"image","editable":true,"source":"fill|gathering.poster_object_path"},
    {"id":"title","kind":"text","editable":true,"source":"fill|gathering.title","maxLen":60},
    {"id":"datetime","kind":"text","editable":false,"source":"gathering.starts_at"},
    {"id":"venue","kind":"text","editable":false,"source":"gathering.venue_name"},
    {"id":"price","kind":"text","editable":false,"source":"gathering.min_price_ugx"},
    {"id":"brandmark","kind":"brandmark","editable":false,"locked":true},
    {"id":"qr","kind":"qr","editable":false,"locked":true,"painter":"deeplink"}
  ],
  "colorSet":["kampalaForest","ink5"],
  "locked":["typography","spacing","qr","brandmark"],
  "brandLaw":{"noCoralOnPosters":true}
}$json$::jsonb)
ON CONFLICT DO NOTHING;
