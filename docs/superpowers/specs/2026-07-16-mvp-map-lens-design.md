# MVP Map Lens — Design Spec

**Date:** 2026-07-16 · **Status:** APPROVED (founder, brainstorm session)
**Authority:** Design Living Doc §2 (Nearby / Map — the lens law), §1 (City Pulse),
§3 (Action Matrix) · Vol 15 (Discovery) · ADR-016 (Supabase-first) · CLAUDE.md §5
(Africa-first reality, three MVP proofs)

---

## 1. Scope

Make the existing `Map` toggle in LensControl (`lib/features/discovery/widgets/lens_control.dart`)
real, per §2 of the design living doc: **a spatial lens on the *same* Pulse feed**,
not a separate destination. Plus one adjacent feature the founder pulled in:
**venue self-service** — an organiser can create a venue (pin-drop) inside the
go-live flow and deactivate venues they created.

**Explicitly deferred (vision-map brainstorm, not this spec):**
standing venue pins (venues visible with no gathering), heat-map / crowd-density
shading, pin clustering, any second map surface or city-wide-beyond-feed pins,
static-image low-data tier, claim/verify machinery for venue ownership disputes.

## 2. Decisions (settled in brainstorm, with rationale)

| # | Decision | Choice | Why |
|---|----------|--------|-----|
| 1 | Rendering | `flutter_map` (pure Dart) + Mapbox **raster** tile API + **own** thin disk tile cache | Predictable RAM on 2GB Android (no native GL platform view), tile caching fully in our control, offline falls out naturally. Official `mapbox_maps_flutter` rejected: native GL jank/OOM risk on low-end devices, per-MAU pricing, heavier binary. Static-image-only rejected: under-delivers a co-primary lens. |
| 2 | Pin data | Add `venue_lat`/`venue_lng` to the existing feed RPCs; map plots the FeedItem list already in memory | Zero extra fetch (instant toggle on 3G); anti-drain / provenance floor / exposure fairness / auto-widen inherited from the feed ranker **by construction**, not policed. A dedicated pins RPC is the *later* shape if the map ever shows more than the feed. |
| 3 | Location | Kampala-default, GPS-optional | Map opens centered on Kampala city-wide with all feed pins, zero permission asked. "Use my location" affordance triggers the OS prompt at tap time only. Denial changes nothing visible. Mirrors zero-login: zero-permission discovery. DPPA-clean: precise location untouched until explicit tap. |
| 4 | Cache posture | **B-staged**: passive ~50MB LRU disk cache first, then a one-time Kampala core-tile seed (z11–z14, metro bbox) on first Wi-Fi as a fast-follow | Seed makes map open instantly from disk for nearly everyone and gives whole-city offline; ships after the passive substrate. If the Mapbox ToS check fails, passive-only remains respectable. |
| 5 | Venue self-service | Variant **A**: creator-owned create + deactivate inside go-live; **no** standing venue pins (variant B deferred) | Plugs a real launch gap (organiser at an unseeded venue cannot go live — venue required unless digital; today's picker is seed-only). Ownership = `created_by`; disputes are human (ADR-014); duplicates tolerated at MVP. |

## 3. Architecture

### 3.1 Rendering & dependencies (ADR required before slice 2)

- `flutter_map` widget rendering Mapbox raster tiles (Static Tiles API).
- Own tile cache: disk, keyed `z/x/y`, ~50MB LRU cap. **Written in-repo** — no
  GPL-encumbered cache package (`flutter_map_tile_caching` licensing avoided).
- Zoom clamped to ~z11–z17 (city ↔ street). Outside the band: never downloaded.
- Mapbox public token: client-side publishable key, app-restricted in the Mapbox
  console. Not a secret, but restricted; never a secret key in the client.
- **One ADR** covers: `flutter_map` adoption, Mapbox raster-tile consumption,
  own-cache decision + licensing rationale, Mapbox ToS/pricing check for tile
  caching & the Kampala seed (verify offline-caching limits at implementation),
  token-handling posture.

### 3.2 Pin data flow

- `discovery_feed_nearby` and `discovery_feed` gain `venue_lat DOUBLE PRECISION`,
  `venue_lng DOUBLE PRECISION` output columns via the `ST_Y/ST_X` pattern already
  used by `gathering_detail` (20260711110001). `RETURNS TABLE` signature change ⇒
  DROP + recreate, forward-only migration; re-assert grants after recreate
  (the auto-EXECUTE / `REVOKE FROM PUBLIC` discipline).
- Client: `FeedItem` model gains nullable `venueLat`/`venueLng`. The map plots
  exactly the in-memory feed list. No new fetch on toggle.
- Digital gatherings: null geo → no pin (list affordance only, §2).
- Signal items: ghosted/muted pin treatment — never visually competing with a
  live real pin (§2 provenance rule holds spatially).

### 3.3 Location posture

- Default camera: Kampala metro, city-overview zoom. No permission request on open.
- "Use my location" chip → OS prompt → grant: blue dot + feed source switches to
  `discovery_feed_nearby` (the Pulse screen already handles the no-point path via
  `discovery_feed`). Deny: nothing changes; chip remains available.

## 4. Screen behaviour

- Map toggle → map canvas replaces the scroll **within the same screen chrome**
  (a lens, not navigation; no new route; scroll position and feed state survive
  toggling back). LensControl stays live above the canvas.
- Pins colour-coded by the §1 colour law: coral live (may pulse) / gold soon /
  forest tonight / ghosted Signal. Colour-as-information is literal.
- Tap pin → existing FeedItem card in a bottom sheet with its full ActionRow
  (§3 matrix unchanged; soft-wall rules identical) → tap card → Detail.
- Zero-login holds everywhere on the map (proof 2).

### States

| State | Behaviour |
|---|---|
| Loading | Map skeleton (never spinner-on-blank) |
| Empty | The feed's auto-widened (5→10km→city-wide) result re-plotted; §1-style copy ("Nothing live in Ntinda… Kabalagala is 2km away") — no separate empty logic |
| Offline | Cached tiles + last-cached feed pins + quiet "showing your last view — reconnecting" ribbon; Signals omitted (too volatile stale) |
| Low-data | List fallback, tiles off, "map off to save data" note; toggle stays visible |
| Tile-server failure | Pins, bottom sheet, pin→detail all functional over blank/grey canvas — **Mapbox down never breaks discovery** |

## 5. Venue self-service

### 5.1 UX (go-live flow)

- VenuePicker gains a final row: *"My venue isn't here"* → inline sub-flow:
  name + address text + **pin-drop** on the same `flutter_map` widget (centered
  Kampala, or GPS if already granted) → creates venue, selects it, returns to
  go-live **without leaving the flow**. The 60-second Go Live proof must not
  regress; zuka-reality-checker confirms before ship.
- Deactivation surface: minimal — organiser-side list of venues they created,
  deactivate with confirm. (Exact placement decided in the design pass;
  zuka-designer owns pixels.)

### 5.2 Backend

- `venue.created_by_person_id UUID NULL REFERENCES person(id)` — nullable;
  seeded rows stay ownerless (founder-managed).
- `create_venue(p_name, p_address_text, p_lat, p_lng)` RPC: auth required
  (`REVOKE FROM PUBLIC`, grant `authenticated` only), validates geo within a
  Uganda bounding box, per-person rate limit, sets `created_by_person_id`,
  emits the corresponding domain event (append-only, outside failure paths —
  the rollback-trap rule).
- `deactivate_venue(p_venue_id)` RPC: creator-only; **blocked while the venue
  has live or upcoming gatherings** (no orphaning); sets `is_active=false`
  (removes from picker; map unaffected directly — pins are gathering-driven).
- Edit-geo: creator-only, same bbox validation. Duplicates tolerated; disputes
  human per ADR-014. Map-poisoning surface accepted-as-bounded at MVP
  (creator-only writes + bbox + rate limit); zuka-security reviews the grants.

## 6. Testing

- **pgTAP:** anon denied on `create_venue`/`deactivate_venue` (has_function_privilege,
  effective-ACL check); creator-only deactivate; live/upcoming-gathering deactivate
  block; `venue_lat/lng` present + correct in both feed RPCs (and grants intact
  after recreate); bbox rejection; rate-limit behaviour.
- **Flutter:** widget tests — toggle state survival, pin colour law mapping,
  null-geo exclusion, offline/low-data state selection; goldens — pin set +
  bottom sheet.
- **On-device:** 60s go-live re-verified **including the venue-creation branch**;
  map cold-open on 3G profile; 2GB-device RAM sanity (no OOM on pan/zoom).

## 7. Build order (three reviewable slices)

| Slice | Track | Contents | Gates |
|---|---|---|---|
| 1. Backend geo + venue RPCs | S | `venue_lat/lng` columns in both feed RPCs · `created_by_person_id` · `create_venue`/`deactivate_venue` + pgTAP | schema_change: zuka-reviewer + zuka-backend; zuka-security on new RPC grants |
| 2. Map lens | F | ADR (flutter_map/Mapbox/cache) · flutter_map + tile cache · pins + sheet + states + location posture | flutter_client gate: analyze/test/mutation-teeth · zuka-reviewer ADR-028 conformance · zuka-designer (new pixels) |
| 3. Fast-follows | F | Kampala tile seed (needs 2) · venue-creation pin-drop UI in go-live (needs 1 + 2) | 60s-proof re-verify (reality-checker) · zuka-designer |

## 8. Open items carried

- Mapbox ToS/pricing verification for tile caching + Kampala seed → resolved in
  the slice-2 ADR.
- Deactivation surface placement → slice-3 design pass.
- Heat-map, standing venue pins, clustering, static-image low-data tier →
  vision-map brainstorm (separate session).
