# Review — A-20 Poster · A-21 Ticket Templates (design round-trip)

**Date:** 2026-07-24 · **Reviewer:** intake review on add · **Verdict: ACCEPT (DRAFTED)**
**Source:** `docs/design/mockups/a-20-a-21-resource-templates/` (from claude.ai/design,
brief `ZUKA_DESIGN_BRIEF_A20_A21_resource_templates.md`).

## What arrived

The A-20/A-21 round-trip: two galleries (`poster-templates`, `ticket-templates`) + two
components (`ZukaPoster`, `ZukaTicket`) + a ready-to-append living-doc section (now folded
into `ZUKA_DESIGN_LIVING_DOC.md` §20/§21). Poster styles: `midnight`, `ember_gold`,
`kampala_forest`. Ticket classes: `ordinary`, `vip`, `table`, `vendor` + skeleton.

## Brand-law checks (objective, at intake)

| Check | Result |
|---|---|
| No coral anywhere (A-09 law) | **PASS** — 0 coral hex/token; the only "coral" strings are annotations stating the law |
| Only locked Vol 25 tokens | **PASS** — hexes are exclusively ink0–5 + emberGold + kampalaForest |
| QR grants nothing / no entry language | **PASS** — deterministic non-scannable SVG, labelled "Open in ZUKA"; `painter: deeplink`; "never scan to enter" is annotation, not UI |
| Money = UGX integer, Space Mono tabular, never animates | **PASS** |
| Tier classes distinct at a glance + binding | **PASS** — 4 visibly distinct classes; blocked-picker copy per class; per-table price + ADMITS N |
| Static states (no shimmer), all states on one page | **PASS** — static skeletons; loading/empty/offline/error/success/sold-out present |
| 4:5 poster · 5:2 stub · ≥16px body / ≥44px targets | **PASS** per the spec sketches + component dims (320×128 stub) |

**Design quality: strong.** The luxury ladder (ordinary→vip via gold foil, ghost
letterform, die-cut corners; table on kampalaForest with seat-tick band; vendor hatched
credential strip) reads as intentional and on-brand, and stays within flat
linear-gradient/typography primitives (no bitmap texture, no blur).

## Conformance caveat (format, not design)

The `.dc.html` files are **`dc-runtime` exports** that fetch React from `unpkg` via a
`support.js` shim — **not self-contained**, contra Constitution §8. `support.js` and
`.thumbnail` were **not committed**; the `.dc.html` are kept as readable design source
only. **Owed:** a self-contained `.html` re-render if a browsable mockup is wanted (the
design is fully specified in §20/§21 + inline styles, so this is optional). The real
implementation target is Flutter — the T1 renderer already exists.

## Decisions this round-trip settled (founder answers) — resolves ADR-037 O4

1. **`tier_class` is platform-administered**, values **Ordinary · VIP · Table · Vendor**
   — NOT organiser-set, NOT derived. (Supersedes ADR-037 O4's "explicit organiser choice
   w/ auto-suggest" recommendation.)
2. **Table price shown per-table** (e.g. UGX 800,000), with "ADMITS N" first-class.
3. The 4th class is a **distinct vendor-credential look**, not a neutral `other`.
4. Posters **carry the deep-link QR magnet** (supersedes A-09's QR-free poster).

## OPEN — founder still owes (before A-21 → BUILD-READY)

1. **`other` → `vendor` enum rename.** ADR-037/spec/plan say `ordinary|vip|table|other`;
   the design + administration taxonomy use `vendor`. Recommend renaming the key to
   `vendor`. (Recorded in ADR-037 O4 as resolved-pending-this-rename.) No shipped T1 code
   uses `other`, so this is doc-only until T2.
2. **`gathering_tier.tier_class` is a NEW enum column** set by platform administration —
   who administers it, and when in the tier lifecycle? (Ops/UX follow-up; T2 backend.)
3. **Vendor sub-looks?** One credential look for all vendor categories (food/craft/drink),
   or per-category? Recommend one look for MVP.
4. **Depth-primitive sign-off.** Confirm the ghost letterform + die-cut clipper +
   foil-gradient wordmark are acceptable spec primitives (brief §2 said "simple linear
   gradients at most"). They are flat/gradient-expressible, but this widens A-09/A-18's
   stated texture law — a founder ratification, not a silent adoption.
5. Ratify recommended defaults: poster composition **V1** (type block), stub structure
   **V1** (right stub + dashed tear), VIP treatment **V1** (noir foil).

## Effect on the build

- **A-20 (poster):** the T1 engine already renders it (three seeded styles). The
  round-trip enriches the visual spec (compositions, depth) — a future polish pass on the
  Flutter renderer, not a blocker.
- **A-21 (ticket, T2):** now has its full visual spec. Still blocked on items 1–2 above
  (the `vendor` rename + how `tier_class` is administered) before the T2 build session.

---

## Follow-up resolutions (2026-07-24, founder-directed recommendations)

> **RATIFIED by the founder 2026-07-24: R1, R2, R3, R4 are all ACCEPTED as written.**
> R3 (depth) is codified as Constitution §4 "Depth as Light" + the `ZukaTemplateDepth`
> renderer foundation. R1/R2/R4 are the chosen approach for the T2 build plan
> (`docs/superpowers/plans/2026-07-24-resource-templates-t2-ticket-classes.md`). The
> "OPEN — founder still owes" list above is hereby CLOSED. A-21 is BUILD-READY.

Founder confirmed `other → vendor` (propagated through ADR-037 §9/§O4, the spec §4b, and
this plan) and asked for professional recommendations on the remaining open items.

### R1 · Who administers `tier_class`, and when — RECOMMENDED (platform-set, dynamic)

Mirror ZUKA's **existing `vendor_category` pattern** (a runtime-administered lookup table:
`name · active · sort_order · trackability_level · version`, created dynamically, no
hardcoded seeds — `20260706100000_vendor_organiser_setup.sql`). Do NOT hardcode a fixed
enum. Recommendation:

1. **`tier_class` is a small platform-administered lookup table** (`code · label · active ·
   sort_order`), seeded with the 4 canonical classes (`ordinary · vip · table · vendor`)
   but **extensible at runtime** — same shape as `resource_type` (ADR-037) and
   `vendor_category`. Dynamic by construction: a 5th class is an INSERT, never a migration.
2. **The class is STAMPED onto a `gathering_tier` at tier-creation time** by a
   **server-owned default rule**, not chosen freely by the organiser:
   - `seats_per_unit > 1` ⇒ `table`
   - `vendor_category_id IS NOT NULL` ⇒ `vendor`
   - else ⇒ `ordinary`
   - **`vip` requires an explicit platform grant** (an automated policy or a ZUKA admin
     elevates it) — an organiser cannot self-declare VIP. This is the anti-abuse core: it
     is exactly why the class is "platform-set" (a cheap tier must not wear a VIP ticket).
3. **When:** stamped at creation; **re-classifiable only by platform admin before the
   tier's first paid issue**; **immutable after first paid issue** (the category-lock
   analog from ADR-035 — the class bound a price the buyer paid against).
4. This keeps the **60-second Go-Live** intact (a sensible class is auto-stamped, zero
   extra organiser steps) while keeping VIP/premium honest.

*Rationale: "robust" (server-owned, anti-abuse, lock-after-paid), "dynamic" (extensible
lookup, no fixed enum), and consistent with the two lookup tables ZUKA already runs.*

### R2 · Vendor sub-looks + the vendor taxonomy — RECOMMENDED (one look, dynamic label)

Web research (2026-07-24) on event/festival/market vendor types converges on ~6 families
— **Food · Beverage/Drink · Craft & Art · Fashion & Apparel · Merchandise/Retail ·
Service · Experience/Brand-Activation** (African-market sources add spices, skincare,
tech; sources below). But ZUKA **already** administers vendors through the dynamic,
unbounded `vendor_category` table.

Recommendation — **do NOT build per-category ticket looks** (combinatorial, and the
category set is unbounded/dynamic — YAGNI):

1. **One `vendor` credential look for MVP** (as the round-trip shipped: hatched safety
   strip + rotated VENDOR band, no gold).
2. The **vendor category name rides the one template as a label/accent** — the rotated
   band or a category chip reads the live `vendor_category.name` (e.g. "FOOD", "CRAFT").
   Dynamic reuse of the existing taxonomy; no new fixed types in code.
3. **Suggested starter taxonomy to seed** `vendor_category` (platform-administered, still
   editable at runtime) — grounded in the research + Kampala context:
   **Food · Drinks · Craft & Art · Fashion · Merchandise · Service · Experience.**
   This is a *seed suggestion*, not a hardcoded enum; the table stays dynamic.
4. Revisit per-category sub-looks only if a real category proves it needs its own design
   (Rule-of-Three) — not before.

Sources: [Eventbrite — event vendors](https://www.eventbrite.com/blog/event-vendors-ds00/) ·
[Eventzilla — 11 vendor types](https://www.eventzilla.net/blog/event-resources/wow-factor-11-types-of-vendors-you-need-for-your-next-event/) ·
[Avital — vendors for events 2026](https://avitalexperiences.com/resources/vendors-for-events/) ·
[AfroVibes Festival — vendor marketplace](https://www.afrovibesthefestival.com/vendor) ·
[African Marketplace 2026](https://theafricanmarketplace.org/exhibit/).

### R3 · Depth primitives — RECOMMENDED RATIFY (with a bright line)

Ratify the ghost letterform, die-cut corner clip, foil-gradient wordmark, hairline
security texture, and single ambient shadow as **acceptable spec primitives**. They are
all flat CSS gradient / `clip-path` / typography — Flutter-expressible via `CustomPainter`
/ `ClipPath` / `ShaderMask` — with no bitmap and no blur, so they stay inside the
Africa-first budget. **Widen the A-09/A-18 texture law to:** *"flat linear-gradient sheens,
hairline/security-line textures, ghost letterforms, and die-cut corner clips are
permitted; bitmap texture, photographic paper skeuomorphism, and blur are not."* That
bright line keeps the vibrancy while preserving the render-cost and on-brand guarantees.

### R4 · Defaults — RECOMMENDED RATIFY

Ship **V1** as the default for each: poster **type-block** (photo-less-first), stub
**right + dashed tear + notches**, VIP **noir foil**. Keep V2 (budget/flat) and V3
(inverted/alt) as documented named variants the renderer can select later — not shipped
at MVP (YAGNI).

### Net effect

A-21 is now spec-complete AND its open items are resolved. **T2 (ticket-preview) is
BUILD-READY** once the `tier_class` lookup + stamp rule (R1) is added as a schema task —
that becomes the head of the T2 plan. No shipped T1 code changes (T1 has no `tier_class`).
