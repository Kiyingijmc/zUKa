# Map Lens — Robustness, Clustering & the A-10 Backlog

**Date:** 2026-08-12 · **Status:** DESIGN (awaiting founder review)
**Supersedes nothing. Amends:** A-10 visual pass (§2 Nearby/Map) in
`docs/design/ZUKA_DESIGN_LIVING_DOC.md`; carries the two F013 carry-forward notes
to closure. **Depends on:** ADR-033 (map-lens client deps), ADR-028 (Riverpod +
feature-first), Vol 25 (colour law).

---

## 1. Why now

F013 shipped the map lens in July against a REVIEWED visual spec (A-10). It was
reviewed SIGN-OFF-WITH-NOTES and two carry-forwards were left open. Both are now
confirmed, and verifying them surfaced two defects nobody had seen — because the
conditions that expose them had never existed in a ZUKA database until
2026-08-11.

### 1.1 Evidence gathered (2026-08-11/12)

**A. Pins collide at venue granularity — CRITICAL.**
Gatherings plot by *venue* geo, so co-located gatherings land on identical
coordinates. With 19 discoverable gatherings across 6 venues:

| Venue | Gatherings on one point |
|---|---|
| Cayenne Kampala | 5 |
| Sky Lounge Kampala | 4 |
| Design Hub Kampala | 4 |
| National Theatre Kampala | 3 |

19 gatherings render as **6 visible pins**. The other 13 are painted underneath
and are **untappable** — `MarkerLayer` delivers the tap to the topmost marker
only. Worse: the topmost marker's colour wins, so **a venue hosting a LIVE
gathering can render as a grey `scheduled` pin** purely by feed-iteration order.
That breaks Colour-as-Information, the map's load-bearing law (§2 UX RULES).

This was latent, not new: before 2026-08-11 no venue had ever hosted more than
one discoverable gathering, so a single-pin-per-venue world was
indistinguishable from a correct one.

**B. No Mapbox attribution — ToS exposure.**
`grep -rniE "attribution|© mapbox|openstreetmap" lib/` returns nothing. ADR-033's
"Mapbox ToS / pricing check" covers pricing, offline caching and token handling
but never mentions attribution. Displaying Mapbox tiles without the required
attribution is a terms violation. This is compliance, not polish.

**C. F013 carry-forward #1 confirmed — the tonight pin is illegible.**
Measured against the *real* dark-v11 tile fill (`#2A2929`, 48% of a Kampala z12
tile — 5.9× brighter than Midnight), not against Midnight as the note assumed:

| Pin | vs real tile | vs Midnight |
|---|---|---|
| **kampalaForest TONIGHT `#1A3A2A`** | **1.16:1** | 1.56:1 |
| ink4 scheduled `#A8A49E` | 5.85:1 | 7.87:1 |
| emberGold soon `#F5A623` | 7.16:1 | 9.63:1 |
| liveCoral `#FF4D4D` | 4.44:1 | 5.97:1 |
| ink3 hairline `#6B6863` | 2.61:1 | 3.52:1 |

Getting tiles working made this pin **worse** (1.56 → 1.16), because the tile is
far lighter than the blank-canvas fallback the pin was judged against. At 1.16:1
the fill is indistinguishable from the map; the `ink3` hairline does 100% of the
work and the pin reads as a hole. Intended order is
`live > startingSoon > tonight > scheduled`; what renders is
`live > soon ≈ scheduled > tonight` — the state that makes **no** information-colour
claim (`colourFor` returns `null` for `scheduled`) out-shouts the state that makes
a deliberate one.

**D. F013 carry-forward #2 confirmed.** `_MapSkeleton` is an icon + "Loading the
map…" placard, not the content-shaped skeleton §1 uses.

### 1.1a ON-DEVICE observations (founder, Infinix X6853, 2026-08-12 ~17:00 EAT)

Three findings from the real device — the first two are stronger evidence than
anything measured, the third corrects an analytical error in this spec.

1. **Stacking confirmed by touch.** Tapping the Cayenne pin opened exactly ONE
   gathering (Nyege Nyege Warm-Up) though five are there. The other four are
   unreachable, as predicted.

2. **The colour-integrity bug is REAL, not theoretical.** Later the same Cayenne
   pin rendered **white/`ink4` and tapped through to "Reggae Sunsplash"
   (`scheduled`)** — while that venue hosts **two LIVE gatherings**. The pin's
   colour and identity changed between refreshes purely by feed-iteration order.
   **Consequence: the map currently misreports which venues are live.** This
   raises item 1 from "untappable items" to "the map states falsehoods about
   state", and is the strongest argument for `clusterPrimary`'s deterministic
   precedence.

3. **The forest pin IS legible on-device — this spec's §1.1C over-predicted
   failure.** An isolated `tonight` pin (Kololo Airstrip) reads as a **green
   dot**, not the "dark hole with a grey ring" the 1.16:1 composite predicted.
   OLED rendering on this handset beats the sRGB contrast calculation.
   **Caveat before treating this as a pass:** the observation was made on an
   ISOLATED pin whose location the founder had been told, and against a field in
   which nearly every other pin was white *for the wrong reason* (finding 2). A
   fair legibility test needs a mixed coral/green/white field, which is only
   possible **after** clustering ships. **Verdict: keep `#57A882`, but re-verify
   in a mixed field post-clustering; if green holds its rank at `#1A3A2A` there,
   the colour change may be reduced or dropped.**

**Bonus artifact — stacked pins wear a compounded shadow.** `MapPin` draws
`BoxShadow(black54, blur 4)`; N co-located markers draw it N times, so a stack
has a visibly heavier halo (founder spotted this unprompted on Cayenne's 5-stack).
Invisible on dark fills, obvious on light ones. Worth keeping in mind when
building the cluster pin: a single marker per venue removes the artifact, so the
badge must carry the "there are several here" signal that the shadow accidentally
carried.

**E. Four A-10 elements were specified but never built:** the radius chip, the
`[Directions]` action, the "N digital gatherings — list" chip, and the offline
"as-of" time.

### 1.2 Non-goals

- **Heat-map.** Stays deferred on its crowd-signal dependency (§2 DEFERRED).
- **Map as a destination.** The lens law holds: no route, no refetch on toggle,
  no separate feed. Everything here renders the *same* in-memory snapshot.
- **Geographic (cross-venue) clustering.** Not built now — but §3 makes it a
  drop-in later. Kampala at z11–z17 with MVP density does not need it yet.
- **Changing `kampalaForest` itself.** See §5.

---

## 2. Shape of the work

Three slices. Slice 1 is correctness and ships together; slice 2 is the A-10
backlog; slice 3 is gated on a backend change and may be dropped.

| # | Item | Slice | Why |
|---|---|---|---|
| 1 | Venue clustering + count badge + venue sheet | 1 | 13/19 gatherings unreachable |
| 2 | Mapbox attribution | 1 | ToS |
| 3 | Tonight pin → `#57A882` (map-only) | 1 | 1.16:1 → 5.06:1 |
| 4 | Digital-gatherings chip | 2 | A-10, unbuilt |
| 5 | Offline "as-of" ribbon | 2 | A-10, unbuilt |
| 6 | `[Directions]` on the pin sheet | 2 | A-10, unbuilt |
| 7 | Content-shaped `_MapSkeleton` | 2 | F013 carry-forward #2 |
| 8 | Radius chip | 3 (gated) | needs a backend column — §7 |

---

## 3. Architecture — one abstraction, chosen for what comes next

The single design decision that makes this "ready for future updates" is to stop
treating a marker as *a gathering* and start treating it as **a group of feed
items at a point**.

```dart
/// One marker on the map: N feed items sharing a point.
/// Venue grouping today; a geographic cluster is the same shape with items
/// from several venues, so the marker/sheet contract never has to change.
@immutable
class MapCluster {
  const MapCluster({
    required this.point,
    required this.items,
    required this.venueId,   // null once geo-clustering spans venues
    required this.label,     // venue name today; "12 places" later
  });

  final LatLng point;
  final List<FeedItem> items;   // never empty; ordered by state precedence
  final String? venueId;
  final String label;

  int get count => items.length;
  FeedItem get primary => items.first;   // drives colour + collapsed sheet
}
```

Three pure functions carry all the logic, so every rule below is unit-testable
without pumping a map:

```dart
/// Venue grouping. Deterministic ordering: state precedence, then starts_at,
/// then id — so the same feed always yields the same pin colour and sheet order.
List<MapCluster> clusterByVenue(List<FeedItem> plottable);

/// Precedence: live > startingSoon > tonight > scheduled; a Signal NEVER
/// determines a cluster's colour while any real gathering is present
/// (provenance floor, §2 UX RULES).
FeedItem clusterPrimary(List<FeedItem> items);

/// Reuses mapPinColour on the primary — the map still cannot invent a colour.
Color clusterColour(MapCluster c);
```

**Why this shape.** Swapping venue grouping for geographic clustering later means
replacing `clusterByVenue` alone. `MapPin`, the sheet, the colour law, and every
test above them are untouched. The heat-map seam (§2 DEFERRED) also survives: a
heat layer consumes the same cluster list.

### 3.1 Pin rendering

- **count == 1** → today's pin exactly. No visual change, no regression.
- **count > 1** → same coloured disc + a **count badge** (small `ink5`-on-`ink1`
  numeral, top-right of the disc). Marker box grows 34 → 40px to fit the badge
  without shrinking the tap target.
- Colour comes from `clusterPrimary`, which **fixes the render-order bug
  deterministically**: a venue with anything live is coral, always.
- Tap target stays ≥48px (the repo's tap-target test is known to read GREEN
  vacuously on stock buttons — assert the explicit `SizedBox`, per
  `project_flutter_tap_target_test_vacuous`).

### 3.2 Pin sheet

- **count == 1** → the existing `_PinSheet` (a single `FeedItemCard`). Unchanged.
- **count > 1** → a venue sheet: venue name + a scrollable stack of the **same
  `FeedItemCard`s**, ordered by precedence.

This is the one point where the design amends A-10. The lens law says the map
"invents no new card" — and it doesn't: the venue sheet is a *container* of
existing cards, adding no new card codepath. Approved by the founder 2026-08-12.

---

## 4. Attribution (ToS)

A persistent, always-visible attribution strip along the map's bottom edge:
`ink3` caption on a low-opacity `ink1` scrim, with tappable links to Mapbox,
OpenStreetMap, and Mapbox's map-feedback page (via `url_launcher`, already a
dependency at `^6.3.2`).

**Deliberately not a tap-to-reveal popup.** A persistent strip is unambiguously
compliant; a collapsed attribution requires reading Mapbox's current terms to
judge, and that judgment is not worth the risk for the ~16px it saves.

**GATE RESOLVED (2026-08-12, docs.mapbox.com/help/getting-started/attribution):**
Mapbox requires **both a logo and text attribution**. The text must carry three
links — "© Mapbox" → mapbox.com/about/maps, "© OpenStreetMap" →
openstreetmap.org/copyright, "Improve this map" → apps.mapbox.com/feedback.

The info-button exception (attribution hidden behind a tap) exists **only for
Mapbox's own iOS/Android SDKs' built-in buttons**. ZUKA uses `flutter_map` against
the Raster Tiles API and therefore has no built-in button and **no exception** —
Mapbox's own wording is that without it you "must include attribution on the map
in a text format." So: persistent text + bundled logo, both always visible.

The logo ships as a **bundled asset**, never hot-linked — a network-dependent
logo would vanish exactly when tiles fail, i.e. precisely when the map is already
degraded. This adds an asset, not a dependency; no ADR required.

---

## 5. The tonight pin — a map-only colour

Add to `zuka_colors.dart`:

```dart
/// Map-pin variant of [kampalaForest]. NOT a new brand colour: same hue family
/// (152° vs 150°), lifted in lightness so a 34px disc reads against Mapbox
/// dark-v11 tile fill (#2A2929) — where kampalaForest measures 1.16:1 and is
/// effectively invisible. Used ONLY by mapPinColour(); every surface that
/// paints "tonight" as a FILL WITH TEXT ON IT keeps kampalaForest.
static const mapPinTonight = Color(0xFF57A882);   // 5.06:1 on tile fill
```

**Why a variant rather than changing the token.** `kampalaForest` is used in five
places beyond the map — ticket templates, inbox tones, and `status_pill.dart`,
which paints light `ink5` text *on* forest. That works precisely **because**
forest is dark. Lightening the token would break its one genuinely good use and
ripple into rendered ticket artifacts.

**Candidates evaluated** against four constraints — ≥3:1 on tile fill, visually
distinct from `success #3A9D5C` (the colour law states confirmations are *not*
kampalaForest), same hue family, and quieter than `emberGold`:

| Candidate | vs tile | Δ from success | Verdict |
|---|---|---|---|
| `#1A3A2A` current | 1.16:1 | 220 | fails 3:1 |
| `#2F6B4A` | 2.30:1 | 106 | fails 3:1 |
| `#3E8760` | 3.34:1 | **45** | **too near `success`** |
| **`#57A882`** | **5.06:1** | 80 | **PASS — chosen** |
| `#6FBF9A` | 6.63:1 | 146 | passes, but brighter than "calm-but-coming" |

**Accepted divergence:** the map paints tonight `#57A882` while the feed's
StatusPill paints it `kampalaForest`. This is a legibility adaptation for a
different substrate — the same relationship a light/dark variant has — not two
meanings for one state. Documented at both sites.

**Explicitly rejected:** quietening `scheduled` from `ink4` to `ink3`. It would
sharpen the hierarchy, but `ink3` is the Signal ghost colour, so real-scheduled
and Signal pins would then differ only by opacity — weakening the provenance
floor that keeps Signals from competing with real gatherings. Once tonight reads
at 5.06:1 the inversion is already cured; this buys little and costs a
constitutional distinction.

---

## 6. Slice 2 — the A-10 backlog

**Digital chip.** Digital gatherings have no venue geo and must never get a fake
pin (§2). A chip — "3 digital gatherings — list" — routes to the list affordance.
Data is already present (`gathering_medium`).

**Offline as-of ribbon.** `CityPulseSnapshot.fromCache` exists but the snapshot
carries **no timestamp**. Add `fetchedAt` to `CityPulseSnapshot` and stamp it in
the cache layer, then render "as of HH:mm — states may have changed" over cached
pins. Small, contained; the field is useful to §1 too.

**`[Directions]`.** On the pin sheet, launching a `geo:` URI with a
`https://maps.google.com/?q=lat,lng` fallback via `url_launcher`. External-browser
posture per §7.2. Requires a venue lat/lng, which pins have by definition.

**Content-shaped skeleton.** Replace the placard with a calm shape echoing §1's
skeleton language: a muted canvas plus 2–3 static pin-shaped placeholders. No
shimmer on the tile area — motion on a loading map reads as instability, and the
2GB/3G floor discourages it.

---

## 7. Slice 3 — the radius chip (GATED, may be cut)

A-10 specifies a chip mirroring the backend's 5 → 10km → city-wide auto-widen
ladder. **The data to render it honestly does not exist client-side.**
`discovery_feed_nearby` computes `v_radius_m` internally but does **not** return
it — the RETURNS TABLE exposes `distance_km` per row and nothing about which rung
was used.

Two options, neither free:

1. **Add `radius_used_m` to the RPC's return.** Correct and honest, but changing
   a `SECURITY DEFINER` RPC's signature means DROP+recreate, which in this repo
   has previously broken exact-signature grants and test teeth
   (`project_purchase_rpc_signature_blast_radius`). Needs the four-grantee
   REVOKE/GRANT discipline and a migration review.
2. **Infer the rung from `max(distance_km)`.** No backend change, but it is a
   guess: a feed whose farthest item sits at 4km cannot distinguish "5km radius"
   from "city-wide radius that happened to find nothing further out." Showing a
   confident radius the client does not actually know is exactly the kind of
   dishonest chrome ZUKA's UX rules reject.

**Recommendation: defer.** Ship slices 1–2, and take option 1 as its own small
backend session with proper migration review. Do not ship option 2.

---

## 8. Testing

Pure functions first — the reason the logic lives outside widgets:

- `clusterByVenue`: N gatherings at one venue → 1 cluster; multiple venues →
  correct partition; stable ordering across identical inputs.
- `clusterPrimary`: **the regression test for the colour-order bug** — a venue
  holding `[scheduled, live]` in feed order must yield the LIVE item, hence a
  coral pin, regardless of iteration order.
- Provenance floor: a cluster of `[signal, scheduled]` must take its colour from
  the real gathering, never the Signal.
- `mapPinColour(tonight)` returns `mapPinTonight`, and a constant test pins the
  measured ratio (≥3:1 vs `#2A2929`) so a future colour edit cannot silently
  regress legibility.

Widget tests: a 5-gathering venue renders exactly **one** marker bearing "5";
tapping it opens a sheet with 5 `FeedItemCard`s; a 1-gathering venue is
byte-identical to today's behaviour (no regression); attribution is present in
the tree whenever a `TileLayer` is.

**Gate discipline:** `flutter analyze` + `flutter test` run in the interactive
session, never headless — headless cannot run flutter and will report PASS over a
red gate (`project_headless_review_misses_flutter_gate`). The full suite has
never completed on this host (`project_flutter_test_tmpdir_race`); report which
files actually ran rather than claiming a green suite.

---

## 9. Authority & sequencing

1. Founder approves this spec.
2. **`zuka-designer` amends A-10 / §2** in `ZUKA_DESIGN_LIVING_DOC.md`: the venue
   sheet, the count badge, and `mapPinTonight`. Pin colour law is design
   authority — it does not change by code edit alone.
3. Implementation plan (`writing-plans`), slice 1 first.
4. `zuka-frontend-auditor` reviews before merge; ADR-028 conformance via
   `zuka-reviewer`.
5. **On-device confirmation on the founder's Infinix X6853** closes F013's
   original ask. Every contrast number here comes from a composite over real
   Mapbox tile bytes — faithful to the colours and geometry, but it cannot see
   device gamma, OLED rendering, or Impeller. `adb screencap` returns black on
   this device, so the founder's eye is the only available instrument.

**No ADR needed.** No new dependency: `url_launcher` and `flutter_map` are
already adopted under ADR-033/§7.2. If the attribution gate (§4) forces a bundled
logo asset, that is an asset, not a dependency.

---

## 10. Decisions (founder delegated these to recommendation, 2026-08-12)

1. **Mapbox wordmark — RESOLVED: logo *and* text, both persistent.** Researched,
   not guessed; the SDK info-button exception does not reach `flutter_map`. See §4.
2. **Count badge: a numeral, not a thicker ring.** "5 things on at Cayenne" is
   information a person can act on; "somewhat thicker ring" is not. A ring also
   competes with the `ink5` live ring, which already means something specific.
   Badge sits top-right of the disc, `ink5` on `ink1`, marker box 34 → 40px so
   the badge never shrinks the tap target.
3. **Venue sheet header: venue name + distance when known.** `FeedItem` already
   carries `distanceKm` for nearby items, so this costs nothing and answers the
   question a person actually has on a map ("how far is that?"). Header degrades
   to name alone when distance is null — never a fabricated or zero distance.
4. **Radius chip: deferred**, per §7. The honest version needs a backend column;
   the client-side inference is a guess dressed as a fact, and the map already
   states its widen behaviour through `nearestActivityHint`. Revisit as its own
   backend session, not as a rider on this work.

### Still open — only the founder can close this

**Re-verify the `tonight` pin in a MIXED field once clustering ships.** The first
on-device pass (§1.1a finding 3) showed `#1A3A2A` reading as a green dot, which
contradicts the 1.16:1 composite — but it was an isolated pin against a field
corrupted by the colour-integrity bug, so it is not yet a fair test. Sequence:
ship slice 1 → pins show true states (coral/green/white together) → judge whether
`#1A3A2A` holds its rank → keep, reduce, or drop `#57A882` on that evidence.

This ordering matters generally: **the stacking defect masks the colour defect.**
It hid every `tonight` pin on the map (each was stacked under a LIVE gathering at
the same venue), which is the most likely reason the F013 note went unverified
from July until now. Do not judge pin colour on a map that cannot render pin
state correctly.
