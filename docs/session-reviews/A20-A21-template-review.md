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
