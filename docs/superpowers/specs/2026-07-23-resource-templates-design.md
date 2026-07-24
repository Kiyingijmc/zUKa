# ZUKA Resource Templates — Design Spec

> Status: **DESIGN — approved in brainstorm 2026-07-23, awaiting ADR-037 + build session**
> Author track: brainstorm (this file) → ADR-037 (entity gate) → writing-plans → build
> Domain: `flutter_client` (render) + `schema_change` (catalog) + `smart_bucket_qr` (deep-link QR, zuka-security)
> Constitutional posture: DRL-safe · behind-go-live · new entity ⇒ **formal ADR required** (SOUL red line 7 / CLAUDE §3)

---

## 0 · One-paragraph statement

ZUKA Resource Templates is an **on-platform display-style system**. Every ZUKA
*resource* (a gathering's poster, its ticket preview, a flyer, and — later — any
other artifact) is rendered in a **ZUKA-designed visual style** at the platform
moment where it belongs: poster-style in the discovery feed, physical-ticket-style
at the buy/purchase decision, and so on. Templates are authored by the ZUKA team
(curated library) with a **bring-your-own upload** path for *marketing* resources
only. Every rendered artifact carries a **deep-link "magnet" QR** that grants **no
access** and merely funnels a scanner back into ZUKA. The **only** access-granting
QR is the purchased ticket, which lives **exclusively in the Smart Bucket** and is
**outside this system**. The whole thing is architected so later sub-projects
(bounded editor, plan-gating, more resource types) slot in without schema rework.

---

## 1 · What this is NOT (scope guards)

- **NOT a print/export system.** Artifacts are for *on-platform display*. There is
  no "download this as a PDF/PNG to use off-ZUKA" surface at MVP.
- **NOT a design canvas (Canva).** Users never get free-form fonts/layers. They
  pick a ZUKA template and edit **bounded slots** only (Model B). Full free canvas
  was explicitly rejected as off-brand and Africa-hostile.
- **NOT the credential.** No template ever renders a functional/access-granting QR.
  The real ticket credential is Smart-Bucket-only, system-owned, and NOT part of
  this feature.
- **NOT the billing product.** Plan-gating here is a *seam* (one field + one check),
  not tiers/entitlements. Real paid plans are a separate sub-project (T5) needing
  its own ADR + legal + security and stay behind the NPS-frozen money posture.

---

## 1b · Prior art already BUILT (verified at plan time, 2026-07-24)

This system completes a seam that S057 deliberately left open. Do not rebuild:

| Already built | Where |
|---|---|
| **Door 2 — "own photo"** poster upload, end-to-end | `20260718120000_gathering_poster_media.sql` (bucket + `gathering.poster_object_path`, ADR-009 pointer-not-bytes) · `20260718120001_fn_attach_gathering_poster.sql` (≤80KB `ZK413` invariant) · `20260718120002_gathering_detail_poster_path.sql` |
| Flutter compression ladder + poster editor | `lib/features/organiser/poster/` (`poster_media.dart`, `poster_service.dart`, `poster_providers.dart`, `poster_editor_screen.dart`) |
| **Door 1 — ZUKA template styles (A-09)** | **NOT BUILT.** `poster_editor_screen.dart:315`: *"TEMPLATES (A-09) are the intended alternative door, but they're a separate [build]."* ← **this is T1** |

**Correction to T1's render target.** An earlier draft of this spec said T1 renders
poster-style *in the discovery feed*. That contradicts **RF024-F1** (`feed_item.dart:38`),
a ratified decision that feed cards stay **TEXT-ONLY**: `discovery_feed` /
`discovery_feed_nearby` do not project `poster_object_path`, and the poster loop is
closed on the **attendee-facing Detail hero**. T1 therefore targets the **Detail hero**,
consistent with where Door 2 already lands. Putting templates in the feed would require
reversing RF024-F1 (new RPC projection + a ≤25KB thumb budget) — filed as an **optional,
founder-gated task**, never a silent default.

## 2 · Decomposition — sub-projects T1…T6

| # | Sub-project | Scope | Phase |
|---|---|---|---|
| **T1** | Render foundation + feed poster-style | `resource_type` + `resource_template` catalog + `gathering_resource` binding + on-device render of one poster style in the discovery feed. Auto-fill from gathering data. No editing, no upload, no QR. | **MVP** |
| **T2** | Ticket-style purchase preview | The non-functional "physical ticket" style shown at the buy/purchase decision moment. | **MVP** |
| **T3** | Universal deep-link QR magnet | `zuka://` deep link (unique per event, non-functional) + stateful resolver. MVP target = upcoming-events page; memories redirect deferred. | Fast-follow |
| **T4** | Bounded editor (Model B) + user upload | Per-user CRUD inside brand rails; upload for **marketing resources only**. | Later |
| **T5** | Plan-gating | The real paid tiers/entitlements. **Own ADR + legal + security; NPS-frozen.** | Later |
| **T6** | More resource types | Flyers, door/QR signage, social share cards, vendor documents (A-19). | Incremental |

**MVP = T1 + T2.** T3 is a cheap, high-leverage fast-follow (the shareable-artifact
growth loop). The foundation below is laid so **all of T3–T6 are additive** — a new
resource type is a row + a spec, not a migration rethink.

---

## 3 · Render approach (the load-bearing decision)

**Chosen: Option A — on-device spec interpreter.**

A template is a **lightweight JSONB spec** (layout + slots + locked zones + approved
color set). Flutter renders it to native widgets on-device, filling live gathering
data. No server-baked images, no image CDN.

Rejected:
- **B (server-rendered PNG via Edge Function):** heavy bytes on 3G, storage/CDN
  cost, off Africa-first posture.
- **C (hybrid spec-on-device + server-bake for share):** largest build; the
  server-bake half only earns its keep if a real off-platform share/download need
  appears — it does not at MVP (artifacts are on-platform display).

Why A wins:
- **Africa-first:** tiny payload; feed thumbs stay within the **≤25KB** budget
  (living doc "Pulse Thumb"); works offline.
- **ADR-030 alignment:** "on-device template render" is already on the client-dep
  ledger.
- **Brand law becomes structural:** a property the spec marks `locked` is simply not
  editable by any fill — enforcement is architectural, not policy.

We may add C's server-bake later **only if** an off-platform share/download need is
proven. It is a clean additive layer (bake `spec ⊕ fill ⊕ data` server-side); the
data model does not change.

---

## 4 · Data model

Three entities. Locked terminology: this styles a **Gathering** (never "Event"),
authored for a **Person**/company where user-owned.

### 4.1 `resource_type` (lookup)

Enumerates the surfaces that have a style: `poster`, `ticket_preview`, `flyer`, …
A new resource type = **a new row + a client render binding**, never a schema change.
Each row carries flags that drive server-side rules:

- `is_credential_bearing` — `true` for `ticket_preview` and any future money-touching
  surface. Forces `authorship = 'zuka'` (no user upload); reserves the locked
  credential/QR zone in every template of this type.
- `allows_user_upload` — `true` for pure-marketing types (poster, flyer, social card).

### 4.2 `resource_template` (catalog entry)

The ZUKA-authored (or user-uploaded) design. Versioned like `menu_template`
(20260708100000) — edits **append** a new version (ADR-015), one active version per
`(scope, name)`.

| Field | Meaning |
|---|---|
| `id` | GUID `ZKA_RESTMPL_<uuid>` |
| `resource_type` | FK → `resource_type` |
| `name`, `version`, `is_active` | append-only versioning; one active per name/scope |
| `authorship` | `'zuka'` (curated library) \| `'user_upload'` (marketing only) |
| `owner_person_id` / `owner_gathering_id` | NULL for ZUKA templates; set for uploads |
| `spec` JSONB | the template definition — §4.4 |
| `plan_min` | plan tier required to *use* it; default free — **the T5 seam** |

**Load-bearing CHECK (the split rule, in SQL):**
`resource_type.is_credential_bearing = true ⟹ authorship = 'zuka'`. A user can never
upload or free-design a credential-bearing surface.

### 4.3 `gathering_resource` (binding / instance)

Which template a gathering uses for a surface, plus its bounded fill.

| Field | Meaning |
|---|---|
| `gathering_id`, `resource_type` | UNIQUE together — one chosen style per surface per gathering |
| `resource_template_id` | FK → chosen `resource_template` |
| `fill` JSONB | the Model-B bounded edits: photo ref · headline text · chosen color (from the template's approved set) · element toggles |

**Render = `template.spec` ⊕ `fill` ⊕ live gathering data.** The durable template is
never mutated by a binding (mirrors S022's template/snapshot separation).

### 4.4 `spec` JSONB shape (sketch — finalized in ADR-037 DDL by zuka-backend)

```jsonc
{
  "layout": "poster.4x5",              // named layout the client interpreter knows
  "slots": [
    { "id": "hero_photo", "kind": "image", "editable": true,  "source": "fill|gathering.poster" },
    { "id": "title",      "kind": "text",  "editable": true,  "source": "fill|gathering.title", "maxLen": 60 },
    { "id": "datetime",   "kind": "text",  "editable": false, "source": "gathering.starts_at" },
    { "id": "price",      "kind": "text",  "editable": false, "source": "gathering.tier.price_ugx" }, // UGX integer, verbatim
    { "id": "qr",         "kind": "qr",    "editable": false, "locked": true, "painter": "deeplink" }  // NEVER "credential"
  ],
  "colorSet": ["midnight", "emberGold", "kampalaForest"],  // approved palette only
  "locked": ["typography", "spacing", "qr", "brandmark"],  // untouchable by fill
  "brandLaw": { "noCoralOnPosters": true }                 // A-08/A-09 ratified law
}
```

- **`editable:false` / `locked` slots** cannot be overridden by any `fill` — brand law
  is enforced by the interpreter, not by trust.
- **`painter` is `"deeplink"` for every template QR.** `"credential"` is a *different*
  painter that this system never invokes (§5).

---

## 4b · Tier-class binding (ADR-037 decision 9, added 2026-07-24)

A `ticket_preview` template declares exactly one **`tier_class`** —
`ordinary` | `vip` | `table` | `vendor` — and may only be bound to a
`gathering_tier` of that class.

- **A VIP template cannot be selected for an ordinary tier.** A `table` template
  cannot be selected for a 1-seat tier.
- **Variants inherit the class template.** A `tier_class` is a *base class*; the
  named tiers an organiser creates are *variants* that share the class template.
  Early Bird / Presale / GA → `ordinary`; VVIP / Premium / Backstage / Pit → `vip`;
  Booth / Section / Bottle Service → `table`; vendor credential / press / comp / crew → `vendor`. So an
  Early-Bird tier uses the ordinary template and a VVIP tier uses the VIP template
  (research-backed, 2026-07-24). The tier's free-text `name` is the variant label;
  the lock binds at the *class* level, so unlimited variants reuse one class template.
- **Why:** the tier class is what a Person is *paying for*. A cheap tier wearing a
  VIP-looking ticket is a misrepresentation — the same failure class ADR-035's
  vendor category-lock closes.
- **Enforcement (two layers, mirroring ADR-035):** the picker offers only
  matching-class templates (convenience), and `set_gathering_resource` **rejects a
  mismatch server-side** (the invariant).
- **Design consequence:** the four classes MUST be distinguishable at a glance —
  that visual distinction is what makes the lock meaningful to a Person. Covered by
  design artifact **A-21** (`ZUKA_DESIGN_BRIEF_A20_A21_resource_templates.md`).
- **RESOLVED (ADR-037 O4, 2026-07-24 via A-21 round-trip):** `tier_class` is a NEW
  **platform-administered** enum column on `gathering_tier` —
  **`ordinary | vip | table | vendor`** (the 4th class renamed `other → vendor`), NOT
  derived and NOT organiser-set. Table price shown per-table. T2 build now unblocked
  pending the doc-level `other→vendor` propagation + defining who administers the class.
  See `docs/session-reviews/A20-A21-template-review.md`.

## 5 · The QR rule (security-critical)

Every rendered artifact reserves a QR slot carrying a **deep-link magnet**:

```
zuka://g/<gathering_id>?r=<resource_type>&n=<nonce>
```

- **Unique per event, grants NOTHING.** Downloaded/shared, the best it does is funnel
  the scanner back to ZUKA.
- **Stateful resolver** (foundation defined now; targets minimal at MVP):
  - has ZUKA + event **upcoming** → open that gathering in-app
  - has ZUKA + event **over** → **upcoming-events page** (MVP) → *memories from that
    event* (post-MVP)
  - **no ZUKA** → App Store / Play Store to install
- Universal-link (https) equivalent registered alongside the `zuka://` scheme so a
  plain camera scan resolves.

**Hard invariant (zuka-security / `smart_bucket_qr` domain):**
- The magnet QR uses the **`deeplink` painter** and is **not verifiable as admission**
  by any scanner. It is visually and cryptographically distinct from a credential.
- The **only** access-granting QR is the **purchased ticket**, rendered by the
  **`credential` painter**, held **exclusively in the Smart Bucket**, reached via
  **"explore bucket."** This applies to **all money-touching artifacts**.
- Therefore **no `resource_template` and no user upload can ever produce a functional
  credential.** The credential path is entirely outside this feature.

---

## 6 · Authorship, brand law, and uploads

- **ZUKA templates** (`authorship='zuka'`): authored by the team, seeded via migration
  / an admin path. Brand law (typography, spacing, no-coral-on-posters, locked
  credential/QR zone) lives in `spec.locked` + `spec.brandLaw` and is enforced by the
  render interpreter.
- **User uploads** (`authorship='user_upload'`): **marketing resource types only**
  (`allows_user_upload = true`). Validated for dimensions/size/format; routed through a
  content-moderation + DPPA hook (personal data in imagery). Rejected server-side for
  any `is_credential_bearing` type.
- **A-08/A-09 posters are subsumed:** the three founder-approved poster styles become
  the first seeded `resource_template` rows of type `poster`. The no-coral-on-posters
  law carries over as a `spec.brandLaw` flag.

---

## 7 · Access / RLS sketch

- **Read (zero-login discovery):** anon + authenticated may read the `gathering_resource`
  + resolved `resource_template.spec` for an **active** gathering (mirrors
  `gathering_detail` exposure). Enough to render the feed poster + purchase preview
  without login.
- **Write:** only the gathering's organiser may set/replace its `gathering_resource`
  (choose template + fill). ZUKA-catalog `resource_template` rows are admin/seed-owned;
  user-upload rows are owned by their `owner_person_id`.
- **Plan-gate seam:** a `can_use_template(person, template)` check gates *use* of a
  template by `plan_min`, defaulting to allow-free. No entitlement matrix (T5).
- **No trust/DRL exposure:** nothing here reads or writes trust dimensions; purely
  structural. DRL-safe.

---

## 8 · Constitutional check

| Rule | How this design satisfies it |
|---|---|
| **60-second Go Live** | Template pick lives **behind** go-live (enrichment, per A-08). Never in the critical create path. |
| **Zero-login discovery** | Anon reads active gathering's chosen style + fill (RLS mirrors `gathering_detail`). |
| **3-tap ticket** | Ticket-*preview* (T2) is non-functional display; the real credential path is untouched. |
| **Memory ≠ Media (ADR-009)** | Rendered artifacts are Media (bytes). The post-MVP memories redirect preserves the distinction. |
| **Append-only (ADR-015)** | Template versions append; bindings never mutate the durable template. |
| **Three-axis / DRL** | Pure structural rendering. No predictions, no trust scoring. DRL-safe. |
| **Money posture (NPS)** | T1–T3 touch no money. T5 plan billing is a deferred seam behind its own ADR+legal+security. Real credential/money QR is out of scope. |
| **New entity ⇒ ADR** | Gated by **ADR-037** (this spec tees it up; the spec alone does not authorize a build). |

---

## 9 · Units (isolation & testability)

1. **Catalog (backend):** `resource_type` + `resource_template` + seed + versioning.
   Testable via pgTAP: the credential-bearing CHECK, one-active-version, plan_min default.
2. **Binding (backend):** `gathering_resource` + organiser-only write RLS + anon read.
   Testable: RLS matrix, unique-per-surface.
3. **Render interpreter (Flutter):** `spec ⊕ fill ⊕ gathering data → widgets`; enforces
   `locked`/`editable`. Testable: locked slot cannot be overridden; ≤25KB thumb budget.
4. **Deep-link QR (Flutter + resolver route):** URI build + stateful resolve. Testable:
   grants-nothing invariant; painter is `deeplink` never `credential`.
5. **Plan-gate seam (backend):** `can_use_template` default-allow. Testable: default free.

Each unit has one purpose, a defined interface, and can be built/tested independently.

---

## 10 · Open items for ADR-037 / build

- **zuka-backend:** exact DDL — column types, whether `resource_type` is an enum vs.
  lookup table, GUID prefix, the credential-bearing CHECK form, seed migration for the
  three poster styles.
- **zuka-security:** ratify the `deeplink`-vs-`credential` painter split and the
  "magnet grants nothing" invariant; confirm no upload path can reach a credential type.
- **zuka-designer:** the poster + ticket-preview `layout` specs (A-08/A-09 already
  drafted for poster; ticket-preview is new — reference A-18 for the paper-ticket look
  minus the functional QR).
- **T5 (later):** separate ADR + legal + security for real plan tiers; stays NPS-frozen.

---

*Subordinate to SOUL.md and ZukaBibleV4. New entity — build authorized only after
ADR-037 is ACCEPTED with the zuka-backend DDL and zuka-security pass.*
