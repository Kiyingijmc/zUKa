# Design — Vendor Onboarding & Durable Multi-Template Account (Sub-project A)

- **Date:** 2026-07-21
- **Status:** DRAFT design (design-space). NOT yet ratified into ZukaBibleV4.
- **Refined by [ADR-035](../../architecture/ADR-035-vendor-template-category-typed.md)
  (2026-07-21):** the durable "Template" is **not** a new entity — it **extends** the
  existing S022 `menu_template` (category-type it + plan-cap + category-lock). And
  **invariant 10 (live-linked edits) is under review as ADR-035 O1** — the built model
  snapshots per-event (`vendor_event_menu`), so live edits likely become an explicit
  "push to live event" action rather than silent auto-reflection. Read this spec's §10
  and §14 through that ADR.
- **Track:** Flutter client + Supabase seam. Vendor domain.
- **Authority note:** This is a `docs/concepts`-class proposal, written up under the
  brainstorming workflow. It does **not** amend the Bible. Vendor entities graduate
  into Vol 04 (Canonical Data Model) / Vol 14 (Ticketing & Commerce) only via a formal
  **ADR** — see `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md:5-7`. The
  high-fidelity visual pass belongs to `zuka-designer` + `docs/design/ZUKA_DESIGN_LIVING_DOC.md`.

---

## 1. Why this exists

The vendor ticketing system is **built in backend and partly in Flutter, but invisible
and unreachable in the app**:

- The **vendor console** (`/g/:id/vendors`, F009/F010/F012) is built (the vendor feature
  dir is ~1,250 lines; the console screen itself 621) but has **zero in-app entry points** —
  reachable only by the deep link `zuka://g/<id>/vendors`.
  Compare `/host`, which is reachable from City Pulse (`lib/features/discovery/city_pulse_screen.dart:190`)
  and Your Gatherings.
- The **attendee vendor feed** (`vendor_feed`, backend shipped in S023) has **no Flutter
  screen**, and `lib/features/discovery/gathering_detail.dart` deliberately filters vendor
  tiers **out** of what attendees see ("8 cheapest active **non-vendor** tiers").
- There is **no durable vendor profile / dashboard** surface at all.

So a vendor cannot find their console, an attendee cannot see vendors, and nobody has a
place to manage a vendor identity. This spec designs the first and most load-bearing
piece that unblocks the rest.

## 2. What a "vendor ticket" is (grounding, so the spec is unambiguous)

A **vendor ticket** is not a vendor selling tickets. It is a **scannable presence
credential**: a `ticket` row with `ticket_type = 'vendor'`
(`supabase/migrations/20260705110000_vendor_credential_presence.sql`) plus a nullable
`vendor_team_id` FK. A vendor acquires it to prove they showed up; scanning it at the
gate flips their `VendorPresence` to LIVE, which activates their in-event listing. They
then sell **goods via vendor orders**, never tickets. The credential fee is **Zuka's B2B
revenue, excluded from organiser settlement** (`ADR-026 §5`; guarded by
`supabase/tests/s062_settlement_vendor_ticket_exclusion.sql`).

## 3. The full vendor experience map (context — five sub-projects)

The vendor world splits into two layers and five sub-projects. **This spec is
sub-project A only**; the rest are mapped here so A's seams are correct.

**Two layers:**

| Layer | Holds | Lifespan | Maps to |
|---|---|---|---|
| **Durable — Vendor Account** | business identity, category, one or more **templates** (menu/goods/services), branding | forever, always editable | `VendorCompany` / `VendorTeam` |
| **Per-event instance** | the credential (vendor ticket), presence (live/paused), that event's orders | one gathering | `ticket(type=vendor)` + `VendorPresence` |

**Five sub-projects:**

| | Sub-project | Audience | This spec |
|---|---|---|---|
| **A** | Vendor onboarding + durable multi-template account | Vendor | ✅ **in scope** |
| **B** | Attendee vendor feed + listing + order flow | Attendee | out of scope |
| **C** | Live vendor home / dashboard (state-evolving, post-scan) | Vendor | out of scope |
| **D** | Organiser vendor door (open slots · approve/remove · share link) | Organiser | out of scope |
| **E** | Vendor plans & entitlements (paid tiers → caps + billing) | Vendor | out of scope — **ADR + legal + security gated** |

**Recommended overall build order:** A → C → B → D-glue. E is a parallel, gated track.

## 4. Locked decisions (invariants — do not silently revisit)

1. **Presence-after-scan.** A vendor is **not actively listed** until their vendor ticket
   is scanned at the gate. No feed presence before the scan.
2. **Fork on vendor-ticket selection.** Selecting a vendor-type tier forks out of the
   normal attendee purchase into the vendor path (§6).
3. **Config is data-driven by type + profile**, not a build-your-own-dashboard tool. A
   vendor's dashboard/listing shape is derived from their category + template answers.
4. **Curated per-category schemas.** Each vendor category has a predefined field set
   (Food→menu, Merch→products, Service→bookables). New categories are added deliberately.
5. **Durable multi-template account.** One vendor account holds **multiple named
   templates**, one per service line (e.g. "Snacks booth", "Makeup booth"), each editable
   **anytime** — no active event or payment required.
6. **Vendor status is auto-granted** the first time a user pays for any vendor ticket, and
   is durable thereafter (standing access to the template manager).
7. **Template create/edit is free; the credential fee is per-event only.**
8. **Booth-first binding.** The vendor picks the booth (template); the event's
   matching-category tier and its platform-fixed price are **derived**. Enforced by a
   **server-side category match** at credential issue (§7).
9. **Category is locked** on a template once it has been used at a paid event (it binds the
   fee). A new service = a new template.
10. **Live-linked edits.** Editing a template attached to a currently-LIVE event reflects
    on the attendee listing immediately (sold-out, price fixes, menu edits). Category stays
    locked per (9).
11. **Plan-cap seam now, plan system later.** A builds a `max_templates` cap that reads a
    `plan` field defaulting to a free tier. The actual tiers/entitlements/recurring billing
    are sub-project **E** (ADR + legal + security).

## 5. Vendor status & entry

- **Vendor status**: a durable capability, auto-granted on first vendor-ticket purchase
  (invariant 6). Until then, no `/vendor` entry is shown.
- **Entry point**: Account → "Your vendor booths" → `/vendor` (chrome-less top-level mode,
  like `/host`; not a permanent person-shell tab).
- **First-timer chicken-and-egg**: a brand-new vendor has no status and no `/vendor` entry
  yet. They reach the vendor world through **Flow 2** off a gathering's vendor CTA, which
  creates their first template inline and grants vendor status on credential issue. From
  then on, `/vendor` is available.

## 6. The two flows

### Flow 1 — Template Manager (`/vendor`, free, always available)

- **Booths list** (`/vendor`): one card per template — name · category badge · photo ·
  "used at N events". Actions: `+ New booth` (disabled at plan cap → upgrade seam),
  edit, duplicate, delete (delete guarded if attached to an upcoming/live event).
- **Template editor** (`/vendor/booth/new`, `/vendor/booth/:id/edit`): the three bands —
  - **Core**: name, category (locked after first paid use), tagline, photo.
  - **Body**: renders the **category's curated schema** (menu items / products / services
    with add / reorder / price / photo / availability).
  - **Settings**: accept-orders on/off, prep-time note, pay method.
  - Autosaves a draft; works offline (2GB/3G reality); syncs on reconnect.

### Flow 2 — Bring a booth to an event (per-event, paid, booth-first)

Entry: a gathering's vendor CTA (the fork, invariant 2).

1. **Pick booth** — templates filtered to categories **this event accepts**; each shows the
   **derived platform-fixed price**. Templates whose category the event doesn't accept are
   shown disabled ("not accepted here"). No template yet → inline-create (routes to the
   editor, returns).
2. **Returning vendor** — `{ Confirm as-is · Update first · Start afresh }`. "Update first"
   opens the editor pre-filled; "start afresh" creates a new template of an accepted category.
3. **Review & pay** — accept terms (retention per S043) → platform-fixed credential fee →
   **payment leg (dependency, §9)** → vendor ticket issued.
4. **Post-issue** — "Registered ✓ — check in at the gate to go live" (calm pre-scan state).
   The per-event vendor home begins here and is handed to **sub-project C** at the gate scan.

## 7. Anti-abuse — category as the binding key

**Problem:** an organiser prices vendor tiers per category (e.g. Snacks 300,000; Makeup
200,000). A vendor could select the cheaper tier but attach a more-expensive-category
template to underpay.

**Why the schema already solves it:** a vendor tier **is** a `gathering_tier` row with
`vendor_category_id IS NOT NULL` (`supabase/migrations/20260709100000_fn_create_vendor_tier.sql`
— "the organiser designates a **category**, not a price"; price is derived from the
platform's `vendor_credential_fee(category, trackability_level)`). The fee is
**platform-fixed per category**, not organiser- or vendor-set.

**Design (two layers):**

1. **Booth-first UX (can't mismatch by construction):** the vendor chooses the booth
   (template); its `vendor_category_id` resolves this event's matching tier and its fixed
   price. There is no independent "pick a cheaper tier" step to exploit. If the event offers
   no tier for that category → honest empty state. If the vendor has no template of an
   accepted category → inline-create.
2. **Server category-match at issue (the guarantee):** the RPC that mints the vendor ticket
   **rejects** any `template.vendor_category_id != tier.vendor_category_id`, so even a
   hand-crafted client call cannot underpay. Since the fee is platform-fixed per category,
   there is no price to spoof — only a category to match.

A vendor genuinely running two categories at one event buys **two credentials** (two
categories, two fees, two booths) — correct, not a loophole.

## 8. Plan-cap seam (sub-project E hook)

- `account.plan` (or equivalent) → `max_templates`, defaulting to a **free tier** value.
- `+ New booth` checks the cap; at the cap it is disabled with an "Upgrade" placeholder.
- No billing, no tier matrix, no recurring payment in A. The entitlement read is the only
  seam. E designs the real plans (ADR + legal + security).

## 9. Dependencies & governance flags

- **Payment rails (blocks A2, not A1):** Flow 2's payment leg rides the **client
  paid-purchase flow** (Flutterwave hosted checkout via `initiate-flutterwave-payment` →
  external browser per ADR-030 §7.2 → async confirm). That client flow is **not yet built**
  (backlog: `paid-ticket-purchase-client-brainstorm`; only the free-claim path exists today).
  Therefore **A1 (the free manager) ships independently; A2 (paid attach) waits on the
  payment rails.**
- **Money posture:** the credential fee is `ADR-026` territory — **security review required
  at build**; settlement-exclusion invariant (`ADR-026 §5`) must remain intact.
- **Plans (E):** a recurring-revenue construct distinct from the per-event credential fee —
  **requires a formal ADR** plus **legal** (NPS Act 2020, recurring billing) and **security**
  before any build.
- **DPPA:** vendor onboarding collects business and personal data — consent, data-subject
  rights, and retention (S043 vendor-terms retention) apply.

## 10. Data model touchpoints

- **Durable:** `VendorCompany` / `VendorTeam` (account) + `Template[]`, each carrying
  `vendor_category_id`, a core block, a category-schema body, and settings.
- **Per-event:** `ticket(type='vendor')` referencing the chosen template + `VendorPresence`
  (DORMANT → … → LIVE on gate scan).
- **Seam:** `account.plan → max_templates`.
- **Guard:** issue RPC asserts `template.vendor_category_id == tier.vendor_category_id`.

Exact migrations (new tables/columns for durable templates, the template↔credential link,
the issue-time guard, the plan field) are **deferred to the implementation plan** — this
is a design doc, not a schema.

## 11. States & edge cases

- **No vendor status yet** → no `/vendor` entry; reached only via Flow 2 until first issue.
- **Plan cap reached** → `+ New booth` disabled + upgrade placeholder.
- **Event accepts no matching category** → honest "not accepting {category} vendors" state.
- **Editing a template attached to a LIVE event** → edits reflect live (invariant 10);
  category locked (invariant 9).
- **Delete/duplicate** → duplicate to spin a variant; delete blocked while attached to an
  upcoming/live event.
- **Offline** → editor works offline, syncs on reconnect.

## 12. Error handling

- **Payment failure** → credential not issued; template preserved; retry available.
- **Category-mismatch via raw API** → server rejects at issue (§7.2).
- **Cap exceeded via raw API** → server rejects create.

## 13. Verification

- **pgTAP:** issue RPC rejects category mismatch; plan-cap enforced server-side;
  vendor-status granted on first issue; settlement-exclusion invariant still holds.
- **Flutter:** per-category schema renders correctly in the editor; booth-first tier
  derivation shows the right price; returning-flow branches ({confirm/update/afresh})
  behave; plan-cap disables `+ New booth`; live-edit propagation reflects on a listing.

## 14. Build slices (for the implementation plan)

- **A1 — Free template manager.** Vendor account + template data model + `/vendor` mode +
  booths list + editor (curated schemas for the first 2–3 categories) + plan-cap seam +
  vendor-status entry. **No payment dependency — ships first.**
- **A2 — Paid per-event attach.** Booth-first pick → server category-match → terms → up to
  the payment handoff. **Rides the paid-purchase client rails (§9).**
- **A3 — First-time-fused + returning branches.** The inline first-time create fused into
  Flow 2, and the returning `{confirm/update/afresh}` branch.

## 15. Out of scope (this spec)

- Sub-projects **B, C, D, E** (mapped in §3, each its own spec).
- The gate-scan → presence-LIVE transition and the live dashboard (C).
- The actual paid-purchase Flutterwave client flow (its own brainstorm/spec).
- The plan tiers, entitlement matrix, and recurring billing (E — ADR-gated).
- The high-fidelity visual / responsive design pass (→ `zuka-designer` + living doc).

## 16. Open questions deferred to drill-downs

- The exact curated schema per category (which fields for Food vs Merch vs Service) — an
  A1 planning detail, decided against the concept doc + designer.
- Whether the `/vendor` mode also surfaces "events I'm registered for" (a C/B overlap) or
  stays purely the durable manager — resolve when drilling C.
- Attendee-feed entry/gating (from gathering detail? live-only? attendance-gated?) — a B
  question.

## 17. Next steps

1. Founder reviews this spec.
2. On approval → **writing-plans** skill to produce the A implementation plan (slices
   A1→A2→A3), routed through the ZUKA session workflow.
3. A high-fidelity visual pass via `zuka-designer` appending to
   `docs/design/ZUKA_DESIGN_LIVING_DOC.md` before/alongside the build.
