# Resource Templates (T1 + T2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the ZUKA-authored visual template catalog and its on-device renderer, so a gathering can be displayed in a designed **poster style** (Detail hero) and a non-functional **ticket-preview style** (purchase moment) — completing the A-09 "template door" that S057 deliberately left open.

**Architecture:** Three new Postgres entities (`resource_type` lookup, `resource_template` versioned catalog, `gathering_resource` binding) hold ZUKA-authored template **specs** as JSONB. Flutter reads a spec and renders it to native widgets on-device (no server-baked images), filling live gathering data. Slots marked `locked`/`editable:false` cannot be overridden by any user `fill` — brand law is structural, not policy.

**Tech Stack:** Supabase/PostgreSQL (forward-only migrations, RLS, pgTAP-style `.sql` suites) · Flutter + Riverpod (ADR-028) · existing design tokens (`ZUKA_FLUTTER_DESIGN_TOKENS.md`).

## Global Constraints

- **BLOCKING GATE — ADR-037 must be ACCEPTED before Task 1.** It is currently DRAFT. Build also requires the zuka-backend DDL sign-off and a **zuka-security pass** on the deep-link-vs-credential QR painter split (ADR-037 O3). Do not start Task 1 without it.
- **Forward-only migrations.** No rollback migrations; correct forward.
- **Locked terminology:** `Gathering` never "Event"; `Person` never "User"; Media ≠ Memory (ADR-009 — store a reference, never bytes).
- **Money:** UGX, integer minor units, rendered verbatim. No money logic in this plan.
- **No functional QR anywhere in this plan.** Every template QR slot uses `painter: "deeplink"`. The `credential` painter is Smart-Bucket-only (ADR-036) and out of scope. T3 implements the resolver; T1/T2 only reserve the slot.
- **No coral on posters** (A-08/A-09 ratified law) — carried as `spec.brandLaw.noCoralOnPosters`.
- **Do not rebuild Door 2.** The "own photo" path (bucket, `attach_gathering_poster` ZK413 ≤80KB, `gathering_detail.poster_object_path`, `lib/features/organiser/poster/`) exists from S057. This plan adds the **other** door beside it.
- **RF024-F1 stands:** discovery feed cards remain TEXT-ONLY. Task 10 (feed projection) is **optional and founder-gated** — do not execute it without an explicit decision.
- **TIER-CLASS BINDING + VARIANTS (ADR-037 decision 9, added 2026-07-24).** A `ticket_preview` template declares one `tier_class` (`ordinary`|`vip`|`table`|`other`) and may only bind to a tier of that class — **a VIP template must not be selectable for an ordinary tier.** Enforced server-side in `set_gathering_resource`, not just filtered in the picker. **Variants inherit the class template:** an Early-Bird tier (variant of `ordinary`) uses the ordinary template; a VVIP tier (variant of `vip`) uses the VIP template. The tier's free-text `name` is the variant label; the binding is at the class level. **ADR-037 O4 RESOLVED (2026-07-24, A-21 round-trip):** `tier_class` is a NEW **platform-administered** enum column on `gathering_tier` — `ordinary | vip | table | vendor` (4th class renamed `other → vendor`), NOT organiser-set/derived; table price per-table. Task 10 (T2) is unblocked pending two doc-level follow-ups: propagate `other→vendor`, and define who administers `tier_class`. Tasks 1–9 are unaffected. See `docs/session-reviews/A20-A21-template-review.md` + the A-21 visual spec at `docs/design/mockups/a-20-a-21-resource-templates/`.
- **Verification gate (flutter_client):** the headless runner CANNOT run flutter. After any Dart task, the interactive session must run `flutter analyze` **and the FULL** `flutter test` on the worktree before confirming. `flutter test | tail` lies (exit code is `tail`'s) — grep the full output.
- **Local Supabase:** `supabase start --ignore-health-check`. **Never** run `supabase db reset` on this machine (WSL2 lock spiral) — apply the branch migration and run the `.sql` suites instead.
- **Migration timestamps** must not collide with a parallel session's. Check `ls supabase/migrations/ | tail` immediately before creating each file.

---

## File Structure

**Backend (create):**
- `supabase/migrations/20260724100000_resource_template_catalog.sql` — `resource_type` + `resource_template` + RLS + grants + seed.
- `supabase/migrations/20260724100001_gathering_resource_binding.sql` — `gathering_resource` + RLS.
- `supabase/migrations/20260724100002_fn_set_gathering_resource.sql` — the organiser write RPC.
- `supabase/migrations/20260724100003_gathering_detail_resource_template.sql` — projection into the existing detail RPC.
- `supabase/tests/s082_resource_templates.sql` — one suite covering all of the above.

**Flutter (create) — `lib/features/templates/` (cross-feature: used by discovery, tickets, organiser):**
- `template_spec.dart` — the spec/slot value model + JSON parsing. Pure Dart, no widgets.
- `template_fill.dart` — the bounded `fill` model + the **locked-slot merge rule**. Pure Dart.
- `template_renderer.dart` — spec ⊕ fill ⊕ data → widgets.
- `template_repository.dart` — Supabase reads/writes.
- `template_providers.dart` — Riverpod wiring.

**Flutter (modify):**
- `lib/features/organiser/poster/poster_editor_screen.dart` — add the "Use a template" door at the seam noted on line 315.
- The gathering Detail hero widget — render a chosen template when present, else fall back to the S057 photo, else the current text treatment.
- The purchase/ticket surface — render the `ticket_preview` style (T2).

**Rationale:** templates are consumed by three different features, so they live in their own top-level feature directory rather than under `organiser/`. Pure-Dart model files are split from widget files so the locked-slot invariant is unit-testable with no widget harness.

---

## Task 1: Resource template catalog (schema + seed)

**Files:**
- Create: `supabase/migrations/20260724100000_resource_template_catalog.sql`
- Create: `supabase/tests/s082_resource_templates.sql`

**Interfaces:**
- Consumes: existing `public.person`, `public.gathering`.
- Produces: tables `public.resource_type(code TEXT PK, is_credential_bearing BOOL, allows_user_upload BOOL)`, `public.resource_template(id UUID PK, resource_type TEXT, name TEXT, version INT, is_active BOOL, authorship TEXT, owner_person_id UUID, spec JSONB, plan_min TEXT)`. Seeded `resource_type` codes: `'poster'`, `'ticket_preview'`. Seeded poster template names: `'midnight'`, `'ember_gold'`, `'kampala_forest'`.

- [ ] **Step 1: Write the failing test**

Create `supabase/tests/s082_resource_templates.sql`:

```sql
-- s082 · Resource Templates (T1/T2) — catalog, binding, projection.
-- Run: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql
\set ON_ERROR_STOP on
BEGIN;

-- 1 · the two resource types are seeded with the right flags
DO $$
BEGIN
  ASSERT (SELECT is_credential_bearing FROM public.resource_type WHERE code='ticket_preview') IS TRUE,
    'ticket_preview must be credential-bearing';
  ASSERT (SELECT allows_user_upload FROM public.resource_type WHERE code='ticket_preview') IS FALSE,
    'ticket_preview must NOT allow user upload';
  ASSERT (SELECT allows_user_upload FROM public.resource_type WHERE code='poster') IS TRUE,
    'poster must allow user upload (Door 2 / T4)';
END $$;

-- 2 · the three A-09 poster styles are seeded and active
DO $$
DECLARE n INT;
BEGIN
  SELECT count(*) INTO n FROM public.resource_template
   WHERE resource_type='poster' AND is_active
     AND name IN ('midnight','ember_gold','kampala_forest');
  ASSERT n = 3, format('expected 3 active poster styles, got %s', n);
END $$;

-- 3 · THE SPLIT RULE: a credential-bearing type rejects a user_upload template
DO $$
BEGIN
  BEGIN
    INSERT INTO public.resource_template (resource_type, name, version, authorship, spec)
    VALUES ('ticket_preview','forged',1,'user_upload','{}'::jsonb);
    RAISE EXCEPTION 'SPLIT RULE NOT ENFORCED: user_upload accepted on a credential-bearing type';
  EXCEPTION WHEN check_violation THEN
    NULL; -- expected
  END;
END $$;

-- 4 · brand law + deeplink painter ride in the seeded poster spec
DO $$
BEGIN
  ASSERT (SELECT spec->'brandLaw'->>'noCoralOnPosters' FROM public.resource_template
           WHERE resource_type='poster' AND name='midnight' AND is_active) = 'true',
    'no-coral-on-posters law missing from seeded spec';
  ASSERT NOT EXISTS (
    SELECT 1 FROM public.resource_template t,
         LATERAL jsonb_array_elements(t.spec->'slots') s
     WHERE s->>'kind'='qr' AND s->>'painter' <> 'deeplink'),
    'a template QR slot uses a painter other than deeplink';
END $$;

-- 5 · plan_min seam defaults to free
DO $$
BEGIN
  ASSERT (SELECT bool_and(plan_min='free') FROM public.resource_template WHERE authorship='zuka'),
    'seeded ZUKA templates must default to plan_min=free';
END $$;

ROLLBACK;
```

- [ ] **Step 2: Run the test to verify it fails**

Run:
```bash
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql
```
Expected: FAIL — `relation "public.resource_type" does not exist`.

- [ ] **Step 3: Write the migration**

Create `supabase/migrations/20260724100000_resource_template_catalog.sql`:

```sql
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
RETURNS TRIGGER LANGUAGE plpgsql AS $$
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
```

- [ ] **Step 4: Apply the migration and run the test**

Run:
```bash
supabase migration up --db-url "$DB_URL"
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql
```
Expected: PASS (no assertion failures; ends with `ROLLBACK`).

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20260724100000_resource_template_catalog.sql supabase/tests/s082_resource_templates.sql
git commit -m "feat(T1): resource_template catalog + resource_type lookup, split rule, A-09 poster seed"
```

---

## Task 2: `gathering_resource` binding + organiser write RPC

**Files:**
- Create: `supabase/migrations/20260724100001_gathering_resource_binding.sql`
- Create: `supabase/migrations/20260724100002_fn_set_gathering_resource.sql`
- Modify: `supabase/tests/s082_resource_templates.sql` (append section 6)

**Interfaces:**
- Consumes: `public.resource_template`, `public.resource_type` (Task 1); `public.gathering`, `public.person`.
- Produces: table `public.gathering_resource(gathering_id UUID, resource_type TEXT, resource_template_id UUID, fill JSONB)` UNIQUE `(gathering_id, resource_type)`; RPC `public.set_gathering_resource(p_gathering_id UUID, p_resource_type TEXT, p_template_id UUID, p_fill JSONB) RETURNS UUID`.

- [ ] **Step 1: Write the failing test** — append to `supabase/tests/s082_resource_templates.sql` before `ROLLBACK;`:

```sql
-- 6 · binding: organiser can set a style; a non-organiser cannot; anon can read it
DO $$
DECLARE v_g UUID; v_t UUID; v_id UUID;
BEGIN
  SELECT id INTO v_g FROM public.gathering LIMIT 1;
  ASSERT v_g IS NOT NULL, 'seed a gathering before running s082';
  SELECT id INTO v_t FROM public.resource_template
   WHERE resource_type='poster' AND name='midnight' AND is_active;

  INSERT INTO public.gathering_resource (gathering_id, resource_type, resource_template_id, fill)
  VALUES (v_g,'poster',v_t,'{"title":"Ovation"}'::jsonb)
  RETURNING id INTO v_id;
  ASSERT v_id IS NOT NULL, 'binding insert failed';

  -- one style per surface per gathering
  BEGIN
    INSERT INTO public.gathering_resource (gathering_id, resource_type, resource_template_id, fill)
    VALUES (v_g,'poster',v_t,'{}'::jsonb);
    RAISE EXCEPTION 'UNIQUE(gathering_id,resource_type) NOT enforced';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  -- the template must match the surface it is bound to
  BEGIN
    INSERT INTO public.gathering_resource (gathering_id, resource_type, resource_template_id, fill)
    VALUES (v_g,'ticket_preview',v_t,'{}'::jsonb);   -- v_t is a POSTER template
    RAISE EXCEPTION 'type-match NOT enforced on binding';
  EXCEPTION WHEN foreign_key_violation OR check_violation THEN NULL;
  END;
END $$;
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql`
Expected: FAIL — `relation "public.gathering_resource" does not exist`.

- [ ] **Step 3: Write the binding migration**

Create `supabase/migrations/20260724100001_gathering_resource_binding.sql`:

```sql
-- Migration: gathering_resource_binding
-- Session: T1 (resource-templates). Authority: ADR-037 §1.
-- WHY: which ZUKA style a gathering wears on a given surface, plus the bounded `fill`.
--   The durable template is NEVER mutated by a binding (same template/snapshot
--   discipline as S022's menu_template → vendor_event_menu).
-- READ POSTURE: anon may read the binding of a DISCOVERABLE gathering (Proof 2 —
--   zero-login discovery renders the Detail hero). Write is organiser-only, via the
--   RPC in 20260724100002 (direct table write is revoked).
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

-- anon/authenticated read for a discoverable gathering (mirrors gathering_detail)
DROP POLICY IF EXISTS gathering_resource_public_read ON public.gathering_resource;
CREATE POLICY gathering_resource_public_read ON public.gathering_resource
    FOR SELECT TO anon, authenticated
    USING (EXISTS (SELECT 1 FROM public.gathering g
                    WHERE g.id = gathering_id AND g.is_discoverable));

GRANT SELECT ON public.gathering_resource TO anon, authenticated;
-- no direct INSERT/UPDATE/DELETE grant: writes go through set_gathering_resource
```

> **NOTE for the implementer:** `g.is_discoverable` is a placeholder for whatever the
> existing discoverability predicate is. Read `20260718120002_gathering_detail_poster_path.sql`
> and reuse the **exact** predicate `gathering_detail` uses. Do not invent one.

- [ ] **Step 4: Write the RPC migration**

Create `supabase/migrations/20260724100002_fn_set_gathering_resource.sql`:

```sql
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

REVOKE ALL ON FUNCTION public.set_gathering_resource(UUID,TEXT,UUID,JSONB) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.can_use_template(UUID,UUID)                  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_gathering_resource(UUID,TEXT,UUID,JSONB) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_use_template(UUID,UUID)                  TO authenticated;
```

- [ ] **Step 5: Apply and run the test**

Run:
```bash
supabase migration up --db-url "$DB_URL"
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql
```
Expected: PASS.

- [ ] **Step 6: Verify the anon EXECUTE lock (the auto-grant trap)**

Run:
```bash
psql "$DB_URL" -c "SELECT has_function_privilege('anon','public.set_gathering_resource(uuid,text,uuid,jsonb)','EXECUTE');"
```
Expected: `f`. If `t`, the REVOKE FROM PUBLIC did not take — fix before committing.

- [ ] **Step 7: Commit**

```bash
git add supabase/migrations/20260724100001_gathering_resource_binding.sql supabase/migrations/20260724100002_fn_set_gathering_resource.sql supabase/tests/s082_resource_templates.sql
git commit -m "feat(T1): gathering_resource binding + organiser-only set_gathering_resource RPC + plan seam"
```

---

## Task 3: Project the chosen template into `gathering_detail`

**Files:**
- Create: `supabase/migrations/20260724100003_gathering_detail_resource_template.sql`
- Modify: `supabase/tests/s082_resource_templates.sql` (append section 7)

**Interfaces:**
- Consumes: `public.gathering_resource` (Task 2), existing `public.gathering_detail(...)`.
- Produces: `gathering_detail` gains `poster_template_name TEXT`, `poster_template_spec JSONB`, `poster_fill JSONB` (NULL when no template chosen).

- [ ] **Step 1: Write the failing test** — append before `ROLLBACK;`:

```sql
-- 7 · gathering_detail projects the chosen template for anon
DO $$
DECLARE r RECORD; v_g UUID;
BEGIN
  SELECT gathering_id INTO v_g FROM public.gathering_resource WHERE resource_type='poster' LIMIT 1;
  SELECT * INTO r FROM public.gathering_detail(v_g);
  ASSERT r.poster_template_name = 'midnight', 'gathering_detail must project the chosen template name';
  ASSERT r.poster_template_spec IS NOT NULL,  'gathering_detail must project the template spec';
END $$;
```

- [ ] **Step 2: Run to verify it fails**

Run: `psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql`
Expected: FAIL — `column "poster_template_name" does not exist`.

- [ ] **Step 3: Read the current function, then extend it**

```bash
psql "$DB_URL" -c "\sf public.gathering_detail"
```
Copy its current body into the new migration and add the three columns. **Do not guess the existing signature** — `gathering_detail` was last changed by `20260718120002_gathering_detail_poster_path.sql`; a signature change breaks every exact-signature grant reference, so keep the parameter list identical and only extend `RETURNS TABLE`.

Create `supabase/migrations/20260724100003_gathering_detail_resource_template.sql` with the copied body plus:

```sql
       gr.template_name AS poster_template_name,
       gr.spec          AS poster_template_spec,
       gr.fill          AS poster_fill
-- ... joined via:
LEFT JOIN LATERAL (
    SELECT rt.name AS template_name, rt.spec, x.fill
      FROM public.gathering_resource x
      JOIN public.resource_template rt ON rt.id = x.resource_template_id
     WHERE x.gathering_id = g.id AND x.resource_type = 'poster'
) gr ON TRUE
```

After recreating, re-assert the grants the previous migration set (a `CREATE OR REPLACE` that changes the return type requires a `DROP`, which drops grants with it):

```sql
REVOKE ALL ON FUNCTION public.gathering_detail(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.gathering_detail(UUID) TO anon, authenticated;
```

- [ ] **Step 4: Apply and run**

Run:
```bash
supabase migration up --db-url "$DB_URL"
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql
psql "$DB_URL" -c "SELECT has_function_privilege('anon','public.gathering_detail(uuid)','EXECUTE');"
```
Expected: suite PASS **and** the privilege check returns `t` (zero-login discovery must keep working).

- [ ] **Step 5: Run the full backend suite for regressions**

Run: `bash supabase/tests/run_all_tests.sh`
Expected: all suites PASS. `gathering_detail` is widely consumed — a regression here breaks discovery.

- [ ] **Step 6: Commit**

```bash
git add supabase/migrations/20260724100003_gathering_detail_resource_template.sql supabase/tests/s082_resource_templates.sql
git commit -m "feat(T1): project chosen resource template into gathering_detail (anon-readable)"
```

---

## Task 4: `TemplateSpec` model + parser (pure Dart)

**Files:**
- Create: `lib/features/templates/template_spec.dart`
- Create: `test/features/templates/template_spec_test.dart`

**Interfaces:**
- Consumes: nothing (pure Dart).
- Produces: `class TemplateSpec { final String layout, palette; final List<TemplateSlot> slots; final List<String> colorSet, locked; final bool noCoralOnPosters; static TemplateSpec fromJson(Map<String,dynamic>); }` and `class TemplateSlot { final String id, kind; final bool editable, locked; final String? source, painter; final int? maxLen; }`.

- [ ] **Step 1: Write the failing test**

Create `test/features/templates/template_spec_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/templates/template_spec.dart';

const _json = {
  'layout': 'poster.4x5',
  'palette': 'midnight',
  'slots': [
    {'id': 'title', 'kind': 'text', 'editable': true, 'source': 'fill|gathering.title', 'maxLen': 60},
    {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
  ],
  'colorSet': ['midnight', 'ink5'],
  'locked': ['typography', 'spacing', 'qr'],
  'brandLaw': {'noCoralOnPosters': true},
};

void main() {
  test('parses layout, palette and slots', () {
    final spec = TemplateSpec.fromJson(_json);
    expect(spec.layout, 'poster.4x5');
    expect(spec.palette, 'midnight');
    expect(spec.slots.length, 2);
    expect(spec.slotById('title')!.maxLen, 60);
  });

  test('carries the no-coral brand law', () {
    expect(TemplateSpec.fromJson(_json).noCoralOnPosters, isTrue);
  });

  test('a qr slot is always the deeplink painter, never credential', () {
    final qr = TemplateSpec.fromJson(_json).slotById('qr')!;
    expect(qr.painter, 'deeplink');
    expect(qr.locked, isTrue);
    expect(qr.editable, isFalse);
  });

  test('rejects a spec whose qr slot claims the credential painter', () {
    final bad = Map<String, dynamic>.from(_json)
      ..['slots'] = [
        {'id': 'qr', 'kind': 'qr', 'editable': false, 'painter': 'credential'}
      ];
    expect(() => TemplateSpec.fromJson(bad), throwsA(isA<FormatException>()));
  });
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `flutter test test/features/templates/template_spec_test.dart`
Expected: FAIL — `Target of URI doesn't exist: 'package:zuka/features/templates/template_spec.dart'`.

- [ ] **Step 3: Write the implementation**

Create `lib/features/templates/template_spec.dart`:

```dart
/// The parsed form of a `resource_template.spec` JSONB document (ADR-037).
///
/// Pure Dart on purpose: the locked-slot and painter invariants are provable in
/// plain unit tests with no widget harness. Rendering lives in
/// `template_renderer.dart`.
library;

/// One addressable region of a template.
class TemplateSlot {
  const TemplateSlot({
    required this.id,
    required this.kind,
    required this.editable,
    required this.locked,
    this.source,
    this.painter,
    this.maxLen,
  });

  final String id;

  /// `text` · `image` · `qr` · `brandmark`.
  final String kind;

  /// Whether a user `fill` may supply this slot's value at all.
  final bool editable;

  /// Structurally untouchable (position/size/painter). Implies `!editable`.
  final bool locked;

  /// `fill|gathering.title` — try the fill, else this gathering field.
  final String? source;

  /// QR slots only. MUST be `deeplink`; `credential` is Smart-Bucket-only
  /// (ADR-036) and is never reachable from a template.
  final String? painter;

  final int? maxLen;

  static TemplateSlot fromJson(Map<String, dynamic> j) {
    final kind = j['kind'] as String;
    final painter = j['painter'] as String?;
    if (kind == 'qr' && painter != 'deeplink') {
      throw FormatException(
        'Template QR slot "${j['id']}" declares painter "$painter". Only '
        '"deeplink" is permitted — the credential painter is Smart-Bucket-only '
        '(ADR-036/ADR-037 §5).',
      );
    }
    return TemplateSlot(
      id: j['id'] as String,
      kind: kind,
      editable: j['editable'] as bool? ?? false,
      locked: j['locked'] as bool? ?? false,
      source: j['source'] as String?,
      painter: painter,
      maxLen: j['maxLen'] as int?,
    );
  }
}

/// A whole template design.
class TemplateSpec {
  const TemplateSpec({
    required this.layout,
    required this.palette,
    required this.slots,
    required this.colorSet,
    required this.locked,
    required this.noCoralOnPosters,
  });

  final String layout;
  final String palette;
  final List<TemplateSlot> slots;
  final List<String> colorSet;
  final List<String> locked;

  /// A-08/A-09 ratified law: a poster advertises the future; coral means live NOW.
  final bool noCoralOnPosters;

  TemplateSlot? slotById(String id) {
    for (final s in slots) {
      if (s.id == id) return s;
    }
    return null;
  }

  static TemplateSpec fromJson(Map<String, dynamic> j) => TemplateSpec(
        layout: j['layout'] as String,
        palette: j['palette'] as String? ?? 'midnight',
        slots: ((j['slots'] as List?) ?? const [])
            .map((e) => TemplateSlot.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(growable: false),
        colorSet: ((j['colorSet'] as List?) ?? const []).cast<String>().toList(growable: false),
        locked: ((j['locked'] as List?) ?? const []).cast<String>().toList(growable: false),
        noCoralOnPosters:
            ((j['brandLaw'] as Map?)?['noCoralOnPosters'] as bool?) ?? false,
      );
}
```

- [ ] **Step 4: Run the tests**

Run: `flutter test test/features/templates/template_spec_test.dart`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add lib/features/templates/template_spec.dart test/features/templates/template_spec_test.dart
git commit -m "feat(T1): TemplateSpec parser with deeplink-painter invariant"
```

---

## Task 5: `TemplateFill` + the locked-slot merge rule

**Files:**
- Create: `lib/features/templates/template_fill.dart`
- Create: `test/features/templates/template_fill_test.dart`

**Interfaces:**
- Consumes: `TemplateSpec`, `TemplateSlot` (Task 4).
- Produces: `class TemplateFill { final Map<String,String> values; static TemplateFill fromJson(Map<String,dynamic>); }` and `String? resolveSlot(TemplateSpec spec, TemplateFill fill, Map<String,String?> data, String slotId)` — **the single place** the locked rule is enforced.

- [ ] **Step 1: Write the failing test**

Create `test/features/templates/template_fill_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/templates/template_spec.dart';
import 'package:zuka/features/templates/template_fill.dart';

TemplateSpec _spec() => TemplateSpec.fromJson(const {
      'layout': 'poster.4x5',
      'slots': [
        {'id': 'title', 'kind': 'text', 'editable': true, 'source': 'fill|gathering.title', 'maxLen': 10},
        {'id': 'datetime', 'kind': 'text', 'editable': false, 'source': 'gathering.starts_at'},
        {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
      ],
    });

void main() {
  const data = {'gathering.title': 'Real Title', 'gathering.starts_at': 'Fri 8pm'};

  test('an editable slot prefers the user fill', () {
    final v = resolveSlot(_spec(), TemplateFill.fromJson(const {'title': 'Mine'}), data, 'title');
    expect(v, 'Mine');
  });

  test('an editable slot falls back to gathering data when unfilled', () {
    expect(resolveSlot(_spec(), const TemplateFill({}), data, 'title'), 'Real Title');
  });

  test('a NON-editable slot ignores the fill entirely', () {
    final v = resolveSlot(
        _spec(), TemplateFill.fromJson(const {'datetime': 'HACKED'}), data, 'datetime');
    expect(v, 'Fri 8pm', reason: 'locked slots must not be overridable by fill');
  });

  test('maxLen truncates an over-long fill', () {
    final v = resolveSlot(
        _spec(), TemplateFill.fromJson(const {'title': 'way way way too long'}), data, 'title');
    expect(v!.length, 10);
  });
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `flutter test test/features/templates/template_fill_test.dart`
Expected: FAIL — `template_fill.dart` does not exist.

- [ ] **Step 3: Write the implementation**

Create `lib/features/templates/template_fill.dart`:

```dart
import 'template_spec.dart';

/// The bounded user edits for one `gathering_resource` (ADR-037 Model B).
/// Only slots the spec marks `editable` are ever honoured — see [resolveSlot].
class TemplateFill {
  const TemplateFill(this.values);
  final Map<String, String> values;

  static TemplateFill fromJson(Map<String, dynamic> j) => TemplateFill({
        for (final e in j.entries)
          if (e.value is String) e.key: e.value as String,
      });

  Map<String, dynamic> toJson() => values;
}

/// Resolve one slot's display value: `spec ⊕ fill ⊕ data`.
///
/// THE INVARIANT (ADR-037 §3, Model B): a slot that is not `editable` — or that is
/// `locked` — takes its value from gathering [data] ONLY. No user fill can override
/// it. This function is the single enforcement point; renderers must not read
/// `fill` directly.
String? resolveSlot(
  TemplateSpec spec,
  TemplateFill fill,
  Map<String, String?> data,
  String slotId,
) {
  final slot = spec.slotById(slotId);
  if (slot == null) return null;

  final source = slot.source ?? '';
  final dataKey = source.contains('|') ? source.split('|').last : source;

  String? value;
  if (slot.editable && !slot.locked) {
    value = fill.values[slotId];
  }
  value ??= data[dataKey];
  if (value == null) return null;

  final max = slot.maxLen;
  if (max != null && value.length > max) value = value.substring(0, max);
  return value;
}
```

- [ ] **Step 4: Run the tests**

Run: `flutter test test/features/templates/template_fill_test.dart`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add lib/features/templates/template_fill.dart test/features/templates/template_fill_test.dart
git commit -m "feat(T1): TemplateFill + locked-slot merge rule (brand law is structural)"
```

---

## Task 6: The renderer widget

**Files:**
- Create: `lib/features/templates/template_renderer.dart`
- Create: `test/features/templates/template_renderer_test.dart`

**Interfaces:**
- Consumes: `TemplateSpec`, `TemplateFill`, `resolveSlot` (Tasks 4–5); existing design tokens.
- Produces: `class TemplateRenderer extends StatelessWidget { const TemplateRenderer({required TemplateSpec spec, required TemplateFill fill, required Map<String,String?> data, String? imageUrl}); }`.

- [ ] **Step 1: Write the failing widget test**

Create `test/features/templates/template_renderer_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/templates/template_spec.dart';
import 'package:zuka/features/templates/template_fill.dart';
import 'package:zuka/features/templates/template_renderer.dart';

TemplateSpec _spec() => TemplateSpec.fromJson(const {
      'layout': 'poster.4x5',
      'palette': 'midnight',
      'slots': [
        {'id': 'title', 'kind': 'text', 'editable': true, 'source': 'fill|gathering.title'},
        {'id': 'datetime', 'kind': 'text', 'editable': false, 'source': 'gathering.starts_at'},
      ],
      'brandLaw': {'noCoralOnPosters': true},
    });

void main() {
  testWidgets('renders the resolved slot values', (t) async {
    await t.pumpWidget(MaterialApp(
      home: TemplateRenderer(
        spec: _spec(),
        fill: TemplateFill.fromJson(const {'title': 'Ovation'}),
        data: const {'gathering.title': 'Fallback', 'gathering.starts_at': 'Fri 8pm'},
      ),
    ));
    expect(find.text('Ovation'), findsOneWidget);
    expect(find.text('Fri 8pm'), findsOneWidget);
    expect(find.text('Fallback'), findsNothing);
  });

  testWidgets('a poster template renders no coral anywhere', (t) async {
    await t.pumpWidget(MaterialApp(
      home: TemplateRenderer(
        spec: _spec(),
        fill: const TemplateFill({}),
        data: const {'gathering.title': 'T', 'gathering.starts_at': 'Fri'},
      ),
    ));
    final texts = t.widgetList<Text>(find.byType(Text));
    for (final txt in texts) {
      expect(txt.style?.color, isNot(kZukaCoral),
          reason: 'A-09 law: no coral on posters');
    }
  });
}
```

> The renderer must export (or import and re-export) the `kZukaCoral` token so this
> test can reference it. Use the existing token from `lib/core/theme/`; do not define
> a second copy.

- [ ] **Step 2: Run to verify it fails**

Run: `flutter test test/features/templates/template_renderer_test.dart`
Expected: FAIL — `template_renderer.dart` does not exist.

- [ ] **Step 3: Write the implementation**

Create `lib/features/templates/template_renderer.dart`. Read `lib/core/theme/` first and use the real token names; the palette map below is illustrative and MUST be replaced with the actual tokens:

```dart
import 'package:flutter/material.dart';
import 'template_spec.dart';
import 'template_fill.dart';

/// Renders `spec ⊕ fill ⊕ data` to native widgets on-device (ADR-037 Option A).
///
/// No server-baked images: the payload is a small JSONB spec, which is what keeps
/// this affordable on a 2GB Android over 3G. Slot values come ONLY from
/// [resolveSlot], so a locked slot can never be overridden by a user fill.
class TemplateRenderer extends StatelessWidget {
  const TemplateRenderer({
    super.key,
    required this.spec,
    required this.fill,
    required this.data,
    this.imageUrl,
  });

  final TemplateSpec spec;
  final TemplateFill fill;
  final Map<String, String?> data;
  final String? imageUrl;

  @override
  Widget build(BuildContext context) {
    final palette = _paletteFor(spec.palette);
    return AspectRatio(
      aspectRatio: 4 / 5, // poster.4x5
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.background,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (imageUrl != null)
              Image.network(imageUrl!, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink()),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  for (final slot in spec.slots)
                    if (slot.kind == 'text')
                      Text(
                        resolveSlot(spec, fill, data, slot.id) ?? '',
                        style: TextStyle(
                          color: palette.foreground, // never coral on a poster
                          fontSize: slot.id == 'title' ? 28 : 14,
                          fontWeight:
                              slot.id == 'title' ? FontWeight.w700 : FontWeight.w400,
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
```

Add a private `_paletteFor(String)` returning `({Color background, Color foreground})`
built from the real design tokens for `midnight`, `emberGold`, `kampalaForest`.
**Coral must never appear in any poster palette** — that is the A-09 law under test.

QR and brandmark slots render as a reserved empty box in T1/T2 (T3 fills the QR).

- [ ] **Step 4: Run the tests**

Run: `flutter test test/features/templates/`
Expected: PASS (all template tests).

- [ ] **Step 5: Commit**

```bash
git add lib/features/templates/template_renderer.dart test/features/templates/template_renderer_test.dart
git commit -m "feat(T1): on-device TemplateRenderer (Option A) with no-coral poster law under test"
```

---

## Task 7: Repository + providers

**Files:**
- Create: `lib/features/templates/template_repository.dart`
- Create: `lib/features/templates/template_providers.dart`
- Create: `test/features/templates/template_repository_test.dart`

**Interfaces:**
- Consumes: Supabase client (follow `lib/core/rpc/` conventions), `TemplateSpec`.
- Produces: `class TemplateRepository { Future<List<ResourceTemplate>> listTemplates(String resourceType); Future<void> setGatheringResource({required String gatheringId, required String resourceType, required String templateId, required Map<String,String> fill}); }` and `class ResourceTemplate { final String id, name; final TemplateSpec spec; }`; providers `templateRepositoryProvider`, `posterTemplatesProvider`.

- [ ] **Step 1: Write the failing test** — assert `listTemplates` maps rows to `ResourceTemplate` and `setGatheringResource` calls RPC `set_gathering_resource` with the four named params. Follow the existing fake-client pattern used by the vendor repository tests (read one first; do not invent a mocking style).

- [ ] **Step 2: Run to verify it fails**

Run: `flutter test test/features/templates/template_repository_test.dart`
Expected: FAIL — file does not exist.

- [ ] **Step 3: Implement** the repository (`.from('resource_template').select().eq('resource_type', …).eq('is_active', true)` and `.rpc('set_gathering_resource', params: {...})`) and the Riverpod providers, matching ADR-028 conventions.

- [ ] **Step 4: Run the tests**

Run: `flutter test test/features/templates/`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/templates/template_repository.dart lib/features/templates/template_providers.dart test/features/templates/template_repository_test.dart
git commit -m "feat(T1): template repository + providers"
```

---

## Task 8: The "Use a template" door in the poster editor

**Files:**
- Modify: `lib/features/organiser/poster/poster_editor_screen.dart` (the seam at line ~315)
- Create: `lib/features/templates/template_picker_screen.dart`
- Create: `test/features/templates/template_picker_screen_test.dart`

**Interfaces:**
- Consumes: `posterTemplatesProvider`, `TemplateRenderer`, `TemplateRepository.setGatheringResource`.
- Produces: `class TemplatePickerScreen extends ConsumerWidget { const TemplatePickerScreen({required String gatheringId}); }`.

- [ ] **Step 1: Write the failing widget test** — pumping `TemplatePickerScreen` with an overridden provider yielding the three seeded styles shows three `TemplateRenderer` previews, and tapping one calls `setGatheringResource` exactly once with that template id.

- [ ] **Step 2: Run to verify it fails**

Run: `flutter test test/features/templates/template_picker_screen_test.dart`
Expected: FAIL — file does not exist.

- [ ] **Step 3: Implement** `TemplatePickerScreen` (a scrollable list of live `TemplateRenderer` previews filled from the real gathering) and wire the **"Use a template"** button into `poster_editor_screen.dart` beside the existing "own photo" door, replacing the `TEMPLATES (A-09) are the intended alternative door` comment with the real navigation.

**Do not alter** the existing photo-pick/compress/attach path — it is S057's shipped Door 2.

- [ ] **Step 4: Run the tests**

Run: `flutter test test/features/templates/ test/features/organiser/`
Expected: PASS, including the pre-existing poster tests.

- [ ] **Step 5: Commit**

```bash
git add lib/features/templates/template_picker_screen.dart lib/features/organiser/poster/poster_editor_screen.dart test/features/templates/template_picker_screen_test.dart
git commit -m "feat(T1): wire the A-09 'Use a template' door into the poster editor"
```

---

## Task 9: Detail hero renders the chosen template

**Files:**
- Modify: the gathering Detail hero widget (locate with `grep -rn "poster_object_path" lib/features/discovery/`)
- Modify/Create: the corresponding widget test

**Interfaces:**
- Consumes: `gathering_detail`'s new `poster_template_name` / `poster_template_spec` / `poster_fill` (Task 3); `TemplateRenderer`.
- Produces: no new public API.

- [ ] **Step 1: Write the failing test** — three cases, in priority order: (a) template chosen → `TemplateRenderer` is shown; (b) no template but `poster_object_path` set → the existing S057 photo hero; (c) neither → the existing text treatment. **Case (b) and (c) must be regression assertions against current behaviour.**

- [ ] **Step 2: Run to verify it fails**

Run: `flutter test test/features/discovery/`
Expected: FAIL on case (a) only; (b) and (c) already pass.

- [ ] **Step 3: Implement** the three-way fallback in the hero.

- [ ] **Step 4: Run the tests**

Run: `flutter test test/features/discovery/`
Expected: PASS (all three).

- [ ] **Step 5: Commit**

```bash
git commit -am "feat(T1): Detail hero renders chosen template, falling back to photo then text"
```

---

## Task 10 (T2): Ticket-preview style at the purchase moment

**Files:**
- Create: `supabase/migrations/20260724100004_ticket_preview_template_seed.sql`
- Modify: the purchase/tier-select surface (locate with `grep -rn "initiate_ticket_purchase" lib/features/tickets/`)
- Modify: `supabase/tests/s082_resource_templates.sql` (append section 8)
- Create: `test/features/templates/ticket_preview_test.dart`

**Interfaces:**
- Consumes: everything from Tasks 1–7.
- Produces: a seeded `resource_template` row `('ticket_preview','stub_classic',1,'zuka')` whose spec uses `layout: "ticket.stub"`; the purchase surface renders it via `TemplateRenderer`.

- [ ] **Step 1: Write the failing tests**

Backend — append to `s082_resource_templates.sql` before `ROLLBACK;`:

```sql
-- 8 · ticket_preview is seeded, ZUKA-authored, and carries only a deeplink QR
DO $$
DECLARE r RECORD;
BEGIN
  SELECT * INTO r FROM public.resource_template
   WHERE resource_type='ticket_preview' AND name='stub_classic' AND is_active;
  ASSERT r.id IS NOT NULL,             'ticket_preview template not seeded';
  ASSERT r.authorship = 'zuka',        'ticket_preview must be ZUKA-authored';
  ASSERT r.is_credential_bearing,      'ticket_preview must be flagged credential-bearing';
  ASSERT NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(r.spec->'slots') s
     WHERE s->>'kind'='qr' AND s->>'painter' <> 'deeplink'),
    'ticket_preview must NOT carry a credential painter';
END $$;
```

Client — `test/features/templates/ticket_preview_test.dart`: rendering the
`ticket.stub` layout shows the tier price **verbatim in UGX integer minor units**
and renders **no scannable credential** (assert the QR slot renders the reserved
placeholder, not a credential payload).

- [ ] **Step 2: Run to verify both fail**

Run:
```bash
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql
flutter test test/features/templates/ticket_preview_test.dart
```
Expected: both FAIL.

- [ ] **Step 3: Write the seed migration**

Create `20260724100004_ticket_preview_template_seed.sql` — same shape as the poster seed in Task 1, with `resource_type='ticket_preview'`, `name='stub_classic'`, `layout: "ticket.stub"`, slots `title` (editable), `tier_name`, `price` (`gathering.tier.price_ugx`, non-editable), `datetime`, `venue`, `brandmark` (locked), `qr` (locked, `painter:"deeplink"`). Reference A-18 for the paper-stub look; **omit any functional QR**.

- [ ] **Step 4: Add the `ticket.stub` layout to the renderer** and render it on the purchase surface at the buy-decision moment.

- [ ] **Step 5: Run everything**

Run:
```bash
supabase migration up --db-url "$DB_URL"
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql
bash supabase/tests/run_all_tests.sh
flutter analyze
flutter test
```
Expected: all PASS. Grep the **full** `flutter test` output — do not trust `| tail`.

- [ ] **Step 6: Commit**

```bash
git add supabase/migrations/20260724100004_ticket_preview_template_seed.sql supabase/tests/s082_resource_templates.sql test/features/templates/ticket_preview_test.dart
git commit -m "feat(T2): ticket-preview stub style at the purchase moment (non-functional QR)"
```

---

## Task 11 (OPTIONAL — FOUNDER-GATED): templates in the discovery feed

> **DO NOT EXECUTE without an explicit founder decision.** This **reverses RF024-F1**
> (`feed_item.dart:38`), which ratified that feed cards stay TEXT-ONLY. It requires
> projecting the template into `discovery_feed` / `discovery_feed_nearby` and holding a
> **≤25KB** per-card render budget on a 2GB Android over 3G. The MVP closes the loop on
> the Detail hero instead (Task 9), exactly where Door 2 already lands.

If approved: add the projection to both feed RPCs, add a `poster.thumb` layout to the
renderer, assert the 25KB budget in a test, and update the RF024-F1 comment to record
the reversal and its authority.

---

## Verification (before calling T1+T2 done)

- [ ] `bash supabase/tests/run_all_tests.sh` — all suites PASS (register `s082` in the runner if it uses an explicit array).
- [ ] `psql "$DB_URL" -c "SELECT has_function_privilege('anon','public.set_gathering_resource(uuid,text,uuid,jsonb)','EXECUTE');"` → `f`
- [ ] `psql "$DB_URL" -c "SELECT has_function_privilege('anon','public.gathering_detail(uuid)','EXECUTE');"` → `t`
- [ ] `flutter analyze` — zero issues.
- [ ] `flutter test` — FULL output grepped, zero failures.
- [ ] Three MVP proofs unregressed: 60-second Go Live (template pick is behind go-live), zero-login discovery (anon renders the Detail hero), 3-tap ticket (preview adds no tap).
- [ ] **zuka-security pass** on: no template can emit a credential-painter QR; `set_gathering_resource` is organiser-only; anon cannot enumerate non-discoverable bindings.
- [ ] **zuka-reviewer pass** on ADR-037 conformance.
