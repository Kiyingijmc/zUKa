# Resource Templates T2 — Tier-Specific Ticket Previews Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Render every `gathering_tier` **as its ticket** — a non-functional, class-styled preview (ordinary · vip · table · vendor) — at the buy-decision moment, driven by a platform-administered `tier_class` and the A-20/A-21 design + the depth foundation.

**Architecture:** `tier_class` is a NEW **platform-administered** enum lookup, **stamped** onto a tier at creation by a server rule (never organiser-chosen). Each class maps to exactly one active `ticket_preview` `resource_template` (seeded, ZUKA-authored). The attendee render is **auto-derived** from the tier's class — no organiser binding at MVP — rendered on-device via the T1 `TemplateRenderer` + `ZukaTemplateDepth`. The QR is the non-functional deep-link magnet; the real credential stays Smart-Bucket-only (ADR-036).

**Tech Stack:** Supabase/PostgreSQL (forward-only migrations, RLS, `.sql` suites) · Flutter + Riverpod (ADR-028) · the T1 template engine + depth tokens (`lib/features/templates/`).

## Global Constraints

- **STACKS ON T1.** This plan needs `resource_type` / `resource_template` / `gathering_resource` (T1 migrations `20260724100000-04`) and the depth foundation (`template_depth.dart`). **Branch T2 off `session/T1-resource-templates`** (or start only after T1 merges to main). Do not re-create T1 objects.
- **GATED (founder ratify before Task 1):** R1 (tier_class administration mechanism), R2 (one vendor look), R4 (V1 defaults) in `docs/session-reviews/A20-A21-template-review.md`, and ADR-037 must stay ACCEPTED. This plan encodes R1/R2/R4 as the chosen approach.
- **`tier_class` is platform-administered** — stamped by a server rule at tier creation; an organiser never sets it. Values: `ordinary | vip | table | vendor` (lookup table, extensible by INSERT).
- **VIP requires an explicit platform grant** — `create_tier` never stamps `vip`; only an admin/service-role reclass path elevates a tier to `vip`.
- **Class is immutable after the tier's first paid issue** (`tickets_sold > 0`) — the ADR-035 category-lock analog.
- **No functional QR anywhere** — every `ticket_preview` spec QR slot is `"painter":"deeplink"`. The credential QR is Smart-Bucket-only (ADR-036), out of scope.
- **No coral, ever** (A-09 law) — carried as `brandLaw`; the renderer already asserts it.
- **Money = UGX integer minor units**, rendered via the ONE canonical helper (`groupThousands` / `PriceText`): `0 ⇒ "Free"`, else `UGX 25,000`. **Table price is per-table** with "ADMITS N" first-class.
- **3-tap ticket proof:** the preview adds **zero** taps to the purchase path. **Money/credential surfaces never animate** (depth foil is a static gradient).
- **Depth:** render on `ZukaTemplateDepth` (Constitution §4 "Depth as Light"); `full`/`lite` ladder; the 4.5:1 contrast assert + `RepaintBoundary` come for free from `TemplateRenderer`.
- **Exact visual values** (per-class structure, ghost letterforms, seat-ticks, hatch, foil) come from the committed A-21 source: `docs/design/mockups/a-20-a-21-resource-templates/ZukaTicket.dc.html` + living-doc §21. Do not invent; transcribe from there.
- **Verification gate (flutter_client):** headless runner cannot run flutter — the interactive session runs `flutter analyze` + FULL `flutter test` on the worktree before confirming; grep the full output (`| tail` lies).
- **Local Supabase:** apply migrations with `psql -f` (never `supabase db reset` — WSL2 spiral). Check `ls supabase/migrations/ | tail` before each new timestamp.

---

## File Structure

**Backend (create):**
- `supabase/migrations/20260725100000_tier_class_lookup.sql` — `tier_class` lookup + seed + `gathering_tier.tier_class` + `resource_template.tier_class` columns + CHECKs.
- `supabase/migrations/20260725100001_fn_tier_class_stamp.sql` — stamp on `create_tier`/`create_vendor_tier`, the VIP reclass RPC, the immutability guard.
- `supabase/migrations/20260725100002_ticket_preview_seed.sql` — the 4 seeded `ticket_preview` templates.
- `supabase/migrations/20260725100003_gathering_detail_tier_class.sql` — project `tier_class` + `seats_per_unit` into `gathering_detail` tiers.
- `supabase/tests/s083_ticket_preview.sql` — one suite for all of the above.

**Flutter (create) — `lib/features/templates/`:**
- `ticket_renderer.dart` — the 4 class ticket looks (stub/tear/notches + class material) on `ZukaTemplateDepth`.
- `ticket_preview_providers.dart` — lookup the active `ticket_preview` template by `tier_class`.

**Flutter (modify):**
- `lib/features/templates/template_spec.dart` — add `tierClass` + `structure` to the spec model.
- `lib/features/discovery/gathering_detail.dart` — `DetailTier` gains `tierClass` + `seatsPerUnit`.
- the buy/tier surface in `lib/features/discovery/gathering_detail_screen.dart` — render each tier as its ticket preview.

---

## Task 1: `tier_class` lookup + columns (schema)

**Files:**
- Create: `supabase/migrations/20260725100000_tier_class_lookup.sql`
- Create: `supabase/tests/s083_ticket_preview.sql`

**Interfaces:**
- Consumes: `public.gathering_tier` (has `seats_per_unit INT DEFAULT 1`, `vendor_category_id UUID`), `public.resource_template` (T1).
- Produces: table `public.tier_class(code TEXT PK, label TEXT, active BOOL, sort_order INT)` seeded `ordinary|vip|table|vendor`; column `gathering_tier.tier_class TEXT REFERENCES tier_class(code)` (nullable until stamped); column `resource_template.tier_class TEXT REFERENCES tier_class(code)` (NULL except `ticket_preview` rows).

- [ ] **Step 1: Write the failing test** — create `supabase/tests/s083_ticket_preview.sql`:

```sql
-- s083 · Ticket-preview (T2) — tier_class lookup, stamp rule, seeds, projection.
-- Run: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s083_ticket_preview.sql
\set ON_ERROR_STOP on
BEGIN;

-- 1 · the four canonical classes are seeded and active
DO $$
DECLARE n INT;
BEGIN
  SELECT count(*) INTO n FROM public.tier_class
   WHERE active AND code IN ('ordinary','vip','table','vendor');
  ASSERT n = 4, format('expected 4 tier_class rows, got %s', n);
END $$;

-- 2 · ticket_preview templates must carry a tier_class; posters must not
DO $$
BEGIN
  -- a ticket_preview row with NULL tier_class is rejected
  BEGIN
    INSERT INTO public.resource_template (resource_type, name, version, authorship, spec, tier_class)
    VALUES ('ticket_preview','bad',1,'zuka','{}'::jsonb, NULL);
    RAISE EXCEPTION 'ticket_preview with NULL tier_class was accepted';
  EXCEPTION WHEN check_violation OR not_null_violation THEN NULL;
  END;
END $$;

ROLLBACK;
```

- [ ] **Step 2: Run to verify it fails**

Run: `psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s083_ticket_preview.sql`
Expected: FAIL — `relation "public.tier_class" does not exist`.

- [ ] **Step 3: Write the migration** — `20260725100000_tier_class_lookup.sql`:

```sql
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
```

> **NOTE:** the `resource_template.tier_class` column is added AFTER T1's seed; the CHECK
> means the three T1 poster rows (`resource_type='poster'`) already satisfy it
> (`tier_class IS NULL`). Confirm the migration applies over the existing T1 data without
> violating the CHECK.

- [ ] **Step 4: Apply + run**

```bash
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/migrations/20260725100000_tier_class_lookup.sql
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s083_ticket_preview.sql
```
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20260725100000_tier_class_lookup.sql supabase/tests/s083_ticket_preview.sql
git commit -m "feat(T2): tier_class lookup + gathering_tier/resource_template tier_class columns"
```

---

## Task 2: The stamp rule + VIP reclass + immutability guard

**Files:**
- Create: `supabase/migrations/20260725100001_fn_tier_class_stamp.sql`
- Modify: `supabase/tests/s083_ticket_preview.sql` (append §3–§5)

**Interfaces:**
- Consumes: `public.tier_class`, `public.gathering_tier` (`seats_per_unit`, `vendor_category_id`, `tickets_sold`), `create_tier`/`create_vendor_tier`/`amend_tier` (existing RPCs).
- Produces: a `BEFORE INSERT` trigger `gathering_tier_stamp_class` that sets `tier_class` from the rule; RPC `public.set_tier_class(p_tier_id UUID, p_class TEXT) RETURNS VOID` (admin/service-role only, pre-paid only); an `amend_tier` guard that forbids a class change after `tickets_sold > 0`.

- [ ] **Step 1: Write the failing test** — append to `s083_ticket_preview.sql` before `ROLLBACK;`:

```sql
-- 3 · the stamp rule: a 1-seat tier ⇒ ordinary; a multi-seat tier ⇒ table;
--     a vendor tier (vendor_category_id set) ⇒ vendor. Never vip (needs a grant).
DO $$
DECLARE v_g UUID; v_o UUID; v_t UUID;
BEGIN
  SELECT id INTO v_g FROM public.gathering LIMIT 1;
  ASSERT v_g IS NOT NULL, 'seed a gathering before s083';

  INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx, seats_per_unit)
  VALUES (v_g,'GA',25000,1) RETURNING id, tier_class INTO v_o, v_o;  -- capture class below
  ASSERT (SELECT tier_class FROM public.gathering_tier WHERE tier_name='GA' AND gathering_id=v_g) = 'ordinary',
    '1-seat tier must stamp ordinary';

  INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx, seats_per_unit)
  VALUES (v_g,'Table of 8',800000,8);
  ASSERT (SELECT tier_class FROM public.gathering_tier WHERE tier_name='Table of 8' AND gathering_id=v_g) = 'table',
    'multi-seat tier must stamp table';
END $$;

-- 4 · VIP is never auto-stamped; only set_tier_class elevates it, pre-paid only
DO $$
DECLARE v_g UUID; v_id UUID;
BEGIN
  SELECT id INTO v_g FROM public.gathering LIMIT 1;
  INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx, seats_per_unit)
  VALUES (v_g,'Front',120000,1) RETURNING id INTO v_id;
  ASSERT (SELECT tier_class FROM public.gathering_tier WHERE id=v_id) = 'ordinary', 'must start ordinary';
  PERFORM public.set_tier_class(v_id, 'vip');
  ASSERT (SELECT tier_class FROM public.gathering_tier WHERE id=v_id) = 'vip', 'reclass to vip failed';

  -- after a paid issue, the class is immutable
  UPDATE public.gathering_tier SET tickets_sold = 1 WHERE id = v_id;
  BEGIN
    PERFORM public.set_tier_class(v_id, 'ordinary');
    RAISE EXCEPTION 'class changed after a paid issue';
  EXCEPTION WHEN others THEN NULL; -- expect a raised guard
  END;
END $$;
```

- [ ] **Step 2: Run to verify it fails**

Run: `psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s083_ticket_preview.sql`
Expected: FAIL — trigger/`set_tier_class` do not exist.

- [ ] **Step 3: Write the migration** — `20260725100001_fn_tier_class_stamp.sql`:

```sql
-- Migration: fn_tier_class_stamp
-- Session: T2. Authority: ADR-037 decision 9 (O4). tier_class is PLATFORM-SET: stamped
--   by rule at creation, VIP only by admin grant, immutable after first paid issue.
-- Forward-only. No rollback migration.

-- Stamp rule (BEFORE INSERT): only fills a NULL class (an explicit admin-set value wins).
CREATE OR REPLACE FUNCTION public.gathering_tier_stamp_class()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.tier_class IS NULL THEN
        NEW.tier_class := CASE
            WHEN NEW.vendor_category_id IS NOT NULL THEN 'vendor'
            WHEN COALESCE(NEW.seats_per_unit,1) > 1  THEN 'table'
            ELSE 'ordinary'                      -- vip is NEVER auto-stamped
        END;
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_gathering_tier_stamp_class ON public.gathering_tier;
CREATE TRIGGER trg_gathering_tier_stamp_class
    BEFORE INSERT ON public.gathering_tier
    FOR EACH ROW EXECUTE FUNCTION public.gathering_tier_stamp_class();

-- Admin reclass (the ONLY path to vip). service_role only; pre-paid only.
CREATE OR REPLACE FUNCTION public.set_tier_class(p_tier_id UUID, p_class TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_sold INT;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.tier_class WHERE code = p_class AND active) THEN
        RAISE EXCEPTION 'ZK422 unknown tier_class %', p_class;
    END IF;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier WHERE id = p_tier_id;
    IF v_sold IS NULL THEN RAISE EXCEPTION 'ZK404 tier not found'; END IF;
    IF v_sold > 0 THEN RAISE EXCEPTION 'ZK423 tier_class is immutable after a paid issue'; END IF;
    UPDATE public.gathering_tier SET tier_class = p_class, updated_at = now() WHERE id = p_tier_id;
END $$;

REVOKE ALL ON FUNCTION public.set_tier_class(UUID,TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_tier_class(UUID,TEXT) TO service_role;  -- admin path only
```

> **NOTE:** `amend_tier` (`20260718150000`) does not touch `tier_class`, so no change is
> needed there for MVP — the trigger + `set_tier_class` are the only writers. If a later
> `amend_tier` variant edits the class, add the same `tickets_sold > 0` guard.

- [ ] **Step 4: Apply + run + verify the admin lock**

```bash
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/migrations/20260725100001_fn_tier_class_stamp.sql
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s083_ticket_preview.sql
psql "$DB_URL" -c "SELECT has_function_privilege('authenticated','public.set_tier_class(uuid,text)','EXECUTE');"
```
Expected: suite PASS; the privilege check returns `f` (only service_role may reclass).

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20260725100001_fn_tier_class_stamp.sql supabase/tests/s083_ticket_preview.sql
git commit -m "feat(T2): platform stamp rule + service-role VIP reclass + post-paid immutability"
```

---

## Task 3: Seed the four `ticket_preview` templates

**Files:**
- Create: `supabase/migrations/20260725100002_ticket_preview_seed.sql`
- Modify: `supabase/tests/s083_ticket_preview.sql` (append §6)

**Interfaces:**
- Consumes: `resource_template` (+ `tier_class` col from Task 1), `resource_type` (`ticket_preview` seeded in T1).
- Produces: 4 active rows `resource_template(resource_type='ticket_preview', tier_class ∈ {ordinary,vip,table,vendor}, authorship='zuka')` with `layout:"ticket.stub"` specs.

- [ ] **Step 1: Write the failing test** — append §6 to `s083_ticket_preview.sql`:

```sql
-- 6 · one active ticket_preview per class, all deeplink-QR, all no-coral
DO $$
DECLARE n INT;
BEGIN
  SELECT count(*) INTO n FROM public.resource_template
   WHERE resource_type='ticket_preview' AND is_active
     AND tier_class IN ('ordinary','vip','table','vendor');
  ASSERT n = 4, format('expected 4 active ticket_preview seeds, got %s', n);
  ASSERT NOT EXISTS (
    SELECT 1 FROM public.resource_template t, LATERAL jsonb_array_elements(t.spec->'slots') s
     WHERE t.resource_type='ticket_preview' AND s->>'kind'='qr' AND s->>'painter' <> 'deeplink'),
    'a ticket_preview QR uses a non-deeplink painter';
END $$;
```

- [ ] **Step 2: Run to verify it fails** — `psql … -f …s083…`; expected FAIL (0 ≠ 4).

- [ ] **Step 3: Write the seed** — `20260725100002_ticket_preview_seed.sql`. Transcribe the exact per-class `spec` from the A-21 living-doc §21.7 JSON sketch (`docs/design/ZUKA_DESIGN_LIVING_DOC.md`) — one INSERT per class, `layout:"ticket.stub"`, slots `tier_name·admit·title·meta·price·serial(preview_serial)·qr(deeplink)`, `locked:["typography","spacing","qr","brandmark","all_slots"]`, `brandLaw:{noCoral,qrGrantsNothing,static,moneyNeverAnimates}`, plus each class's `structure`/`depth` deltas (vip foil+die-cut+ghost, table seatTicks+per-table, vendor edgeBand). Use `ON CONFLICT DO NOTHING`.

- [ ] **Step 4: Apply + run** — expected PASS.

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20260725100002_ticket_preview_seed.sql supabase/tests/s083_ticket_preview.sql
git commit -m "feat(T2): seed the four ticket_preview templates (ordinary/vip/table/vendor)"
```

---

## Task 4: Project `tier_class` + `seats_per_unit` into `gathering_detail`

**Files:**
- Create: `supabase/migrations/20260725100003_gathering_detail_tier_class.sql`
- Modify: `supabase/tests/s083_ticket_preview.sql` (append §7)

**Interfaces:**
- Consumes: the live `gathering_detail(UUID)` (read via `\sf`) — its `tiers` JSONB `sub` subquery.
- Produces: each element of `tiers` gains `"tier_class"` and `"seats_per_unit"`.

- [ ] **Step 1: Write the failing test** — append §7: assert `(gathering_detail(g)).tiers->0 ? 'tier_class'` is present and equals the stamped class for a seeded tier.

- [ ] **Step 2: Run to verify it fails** — expected FAIL (key absent).

- [ ] **Step 3: Read the live function, extend the `sub` subquery**

```bash
psql "$DB_URL" -c "\sf public.gathering_detail"
```
Copy the body forward; in the inner `SELECT … FROM public.gathering_tier t` add `t.tier_class` and `t.seats_per_unit` to the projected columns (they flow into each `tiers` element via `to_jsonb(sub)`). Keep the function signature and all existing columns/positions identical; re-assert the anon+authenticated EXECUTE grant after the `CREATE OR REPLACE` (see T1 Task 3 for the grant lines).

- [ ] **Step 4: Apply + run + full suite**

```bash
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/migrations/20260725100003_gathering_detail_tier_class.sql
psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s083_ticket_preview.sql
psql "$DB_URL" -c "SELECT has_function_privilege('anon','public.gathering_detail(uuid)','EXECUTE');"  -- expect t
bash supabase/tests/run_all_tests.sh
```
Expected: PASS; anon grant `t`; no new regressions (s082 still green).

- [ ] **Step 5: Commit**

```bash
git add supabase/migrations/20260725100003_gathering_detail_tier_class.sql supabase/tests/s083_ticket_preview.sql
git commit -m "feat(T2): project tier_class + seats_per_unit into gathering_detail tiers"
```

---

## Task 5: Spec + model gain `tierClass` / `structure` / `seatsPerUnit`

**Files:**
- Modify: `lib/features/templates/template_spec.dart`
- Modify: `lib/features/discovery/gathering_detail.dart` (`DetailTier`)
- Modify: `test/template_spec_test.dart`, `test/gathering_detail_test.dart`

**Interfaces:**
- Produces: `TemplateSpec.tierClass (String?)` + `TemplateSpec.structure (Map<String,dynamic>)`; `DetailTier.tierClass (String?)` + `DetailTier.seatsPerUnit (int)` parsed from the JSONB.

- [ ] **Step 1: Write failing tests** — `template_spec_test.dart`: a spec with `"tier_class":"vip"` parses `spec.tierClass == 'vip'`. `gathering_detail_test.dart`: a tier row with `tier_class`+`seats_per_unit` parses `DetailTier.tierClass == 'table'`, `seatsPerUnit == 8`.

- [ ] **Step 2: Run to verify both fail.**

- [ ] **Step 3: Implement** — add `tierClass`/`structure` to `TemplateSpec.fromJson` (default `null`/`const {}`); add `tierClass`/`seatsPerUnit` (default `1`) to `DetailTier.fromJson` reading `j['tier_class']`, `j['seats_per_unit']`.

- [ ] **Step 4: Run tests** — PASS.

- [ ] **Step 5: Commit** — `feat(T2): tier_class/structure on TemplateSpec; tier_class/seats_per_unit on DetailTier`.

---

## Task 6: `TicketRenderer` — the four class looks on the depth foundation

**Files:**
- Create: `lib/features/templates/ticket_renderer.dart`
- Create: `test/ticket_renderer_test.dart`

**Interfaces:**
- Consumes: `TemplateSpec` (+ `tierClass`/`structure`), `resolveSlot`, `ZukaTemplateDepth` (tokens + `DepthTier` + `decorationFor`), `paletteFor`.
- Produces: `class TicketRenderer extends StatelessWidget { const TicketRenderer({required TemplateSpec spec, required TemplateFill fill, required Map<String,String?> data, required int seatsPerUnit}); }` — the 5:2 stub with a right stub + dashed tear + notches, ADMIT/ADMITS block, class material.

- [ ] **Step 1: Write failing widget tests** — assert: (a) all four `tier_class` specs render without exception on a 320-wide surface; (b) a `table` spec with `seatsPerUnit:8` shows "ADMITS 8"; an `ordinary` shows "ADMIT 1"; (c) the QR renders the reserved placeholder, never a scannable credential (assert a `deeplink`-labelled block, per `ZukaTicket.dc.html` "Open in ZUKA"); (d) no `Text` uses `ZukaColors.liveCoral`; (e) the price renders via the canonical money string given by `data['tier.price_ugx']`.

- [ ] **Step 2: Run to verify they fail** — `ticket_renderer.dart` absent.

- [ ] **Step 3: Implement** `TicketRenderer` — a 5:2 `AspectRatio` → `ZukaTemplateDepth.decorationFor` base → a `Row` of [content pane | dashed-border stub with QR placeholder + serial + "Open in ZUKA"], with per-`tierClass` material transcribed from `docs/design/mockups/a-20-a-21-resource-templates/ZukaTicket.dc.html`: `ordinary` (hairline stub), `vip` (`ShaderMask` foil wordmark + `ClipPath` die-cut corners + 8%-opacity ghost "VIP" — ONE `saveLayer`), `table` (kampalaForest ground + gold seat-tick column ×`seatsPerUnit` + ghost "×N" + "ADMITS N"), `vendor` (45° hatch + rotated "VENDOR" band). Respect the depth `full`/`lite` tier (foil/ghost/die-cut only in `full`; `lite` = flat + hairline). Wrap in `RepaintBoundary`.

- [ ] **Step 4: Run tests** — `flutter test test/ticket_renderer_test.dart` — PASS.

- [ ] **Step 5: Commit** — `feat(T2): TicketRenderer — four class stub designs on the depth foundation`.

---

## Task 7: Render each tier as its ticket at the buy moment

**Files:**
- Create: `lib/features/templates/ticket_preview_providers.dart`
- Modify: the tier list / buy surface in `lib/features/discovery/gathering_detail_screen.dart`
- Create: `test/ticket_preview_flow_test.dart`

**Interfaces:**
- Consumes: `TemplateRepository.listTemplates('ticket_preview')`, `DetailTier.tierClass`/`seatsPerUnit`, `TicketRenderer`.
- Produces: provider `ticketPreviewByClassProvider` → `Map<String, ResourceTemplate>` keyed by `tier_class` (the one active seed per class); the buy surface shows a tier's `TicketRenderer` at the decision moment.

- [ ] **Step 1: Write the failing widget test** — pump the detail/buy surface with overridden providers: a `table` tier (seats 8) renders a `TicketRenderer` showing "ADMITS 8" and the per-table price; **assert zero extra taps** vs. the current path (the preview is inline at the tier the Person is already viewing — count the taps to reach a purchasable state, must equal today's).

- [ ] **Step 2: Run to verify it fails.**

- [ ] **Step 3: Implement** the provider (map the 4 seeds by `tier_class`) + render `TicketRenderer` for each `DetailTier` using its `tierClass` → template, filled with `{tier.name, tier.price_ugx (canonical money; per-table note when seats>1), gathering.title, gathering.starts_at+venue}`. Do NOT alter the claim/purchase RPC path — this is display only.

- [ ] **Step 4: Run tests** — `flutter test test/ticket_preview_flow_test.dart test/gathering_detail_test.dart` — PASS.

- [ ] **Step 5: Commit** — `feat(T2): render each tier as its class ticket at the buy-decision moment (non-functional)`.

---

## Verification (before calling T2 done)

- [ ] `bash supabase/tests/run_all_tests.sh` — s083 + s082 green, no regressions (register s083 if the runner uses an explicit array).
- [ ] `psql … has_function_privilege('authenticated','public.set_tier_class(uuid,text)','EXECUTE')` → `f`; `('anon','public.gathering_detail(uuid)','EXECUTE')` → `t`.
- [ ] `flutter analyze` — zero issues.
- [ ] `flutter test` — FULL output grepped, zero failures.
- [ ] Three MVP proofs unregressed: 60-second Go Live (class auto-stamped, no organiser step), zero-login discovery (anon renders tiers-as-tickets), **3-tap ticket (preview adds no tap)**.
- [ ] **No template renders a functional QR**; every ticket_preview QR is `deeplink`; the credential stays Smart-Bucket-only.
- [ ] **Money:** UGX integer, canonical helper, per-table price for `table`; money surface does not animate.
- [ ] **zuka-security** pass (credential/QR split, `set_tier_class` admin-only, class immutability) + **zuka-reviewer** (ADR-037 conformance) + **zuka-designer** (the four class looks match A-21).

---

## Self-review notes (author)

- **Spec coverage:** tier_class lookup+stamp (R1) ✓ · vip-by-grant ✓ · immutable-after-paid ✓ · per-table price + ADMITS N ✓ · one vendor look w/ category label (R2 — the vendor category name rides `data`, folded into Task 6/7) ✓ · V1 defaults (R4 — the seeds are the V1 structures) ✓ · deep-link QR / no credential ✓ · depth foundation reuse ✓.
- **Open (carry to build):** the vendor-category **label** on the vendor ticket (R2 step 2) needs `vendor_category.name` projected alongside the tier — add to Task 4's projection when Task 7 wires the vendor look, or fold into Task 4 if the vendor render lands there.
- **Deferred (not T2):** organiser *picking among* multiple designs per class (needs the per-tier binding + T4 editor); multiple designs per class; poster composition V2/V3.
