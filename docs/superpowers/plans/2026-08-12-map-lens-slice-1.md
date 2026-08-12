# Map Lens Slice 1 — Clustering, Attribution & the Conditional Pin Colour

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the map tell the truth — one marker per venue carrying every gathering at that place, coloured deterministically by the most significant state — and ship the Mapbox attribution the map legally requires.

**Architecture:** A marker stops being *a gathering* and becomes `MapCluster`, a group of feed items at one point. All grouping, ordering and colour selection live in pure functions in a new `map/map_cluster.dart`, so they are unit-testable without pumping a map. `MapPin` and the pin sheet consume clusters; `clusterByVenue` is the single function to replace when geographic clustering arrives.

**Tech Stack:** Flutter · Riverpod · `flutter_map ^7.0.2` · `latlong2 ^0.9.1` · `url_launcher ^6.3.2` (all already adopted under ADR-033 / §7.2 — this plan adds **no** dependency).

**Source spec:** `docs/superpowers/specs/2026-08-12-map-lens-robustness-design.md`

## Global Constraints

- **No new dependency.** Anything requiring one stops and asks — ADR required (CLAUDE.md §3).
- **The map invents no new card.** Sheets compose the existing `FeedItemCard`; no second card codepath (A-10 lens law).
- **Colour-as-Information is law.** `liveCoral` means LIVE and nothing else. The map may never invent a colour `colourFor` would not use; it may only resolve the two "no colour claim" cases to neutral ink, as `mapPinColour` already does.
- **Provenance floor.** A Signal must never determine a cluster's colour while any real gathering shares that point, and never out-rank a real gathering in a sheet.
- **Zero-login holds.** Nothing here may require an account; the map is reachable anonymously.
- **Tap targets ≥48px.** Assert the explicit `SizedBox`, not `getSize(button).height` — that reads GREEN vacuously on a stock Material button.
- **Gates run in the interactive session, never headless.** Headless cannot run `flutter` and will report PASS over a red gate. Report which test files actually ran; the full suite has never completed on this host.
- **`flutter analyze` must be clean** before every commit.

---

## File Structure

| File | Responsibility |
|---|---|
| `lib/features/discovery/map/map_cluster.dart` **(create)** | `MapCluster` + the pure functions: `clusterByVenue`, `statePrecedence`, `compareForCluster`, `clusterPrimary`, `clusterColour`. No Flutter widgets. |
| `lib/features/discovery/widgets/map_attribution.dart` **(create)** | The persistent Mapbox/OSM attribution strip. Self-contained. |
| `lib/features/discovery/widgets/map_lens.dart` **(modify)** | `MapPin` renders a cluster + count badge; sheet routes single vs venue; `_MapBody` plots clusters. |
| `test/map_cluster_test.dart` **(create)** | Pure-function tests, including the colour-order regression. |
| `test/map_lens_test.dart` **(modify)** | Widget tests: badge, venue sheet, attribution presence. |
| `test/map_lens_golden_test.dart` **(modify)** | Goldens regenerated for the new marker geometry. |

---

### Task 1: `MapCluster` + venue grouping

**Files:**
- Create: `lib/features/discovery/map/map_cluster.dart`
- Test: `test/map_cluster_test.dart`

**Interfaces:**
- Consumes: `FeedItem`, `FeedItemKind`, `GatheringState`, `mapPinColour` from `lib/features/discovery/models.dart`; `LatLng` from `latlong2`.
- Produces: `class MapCluster {LatLng point; List<FeedItem> items; String label; int get count; FeedItem get primary;}` and `List<MapCluster> clusterByVenue(List<FeedItem> plottable)`.

**Context an implementer needs:** `FeedItem` has **no `venueId`** — only `venueLat`, `venueLng` (both `double?`) and `venueName` (`String?`). The grouping key is therefore the point itself, formatted to 7 decimal places (~1cm) to avoid float-equality surprises. Items with a null lat/lng are digital gatherings and must be dropped — they never get a pin (§2).

- [ ] **Step 1: Write the failing test**

```dart
// test/map_cluster_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/discovery/map/map_cluster.dart';
import 'package:zuka/features/discovery/models.dart';

FeedItem _item({
  required String id,
  required GatheringState state,
  FeedItemKind kind = FeedItemKind.gathering,
  double? lat = 0.3163,
  double? lng = 32.5822,
  String venue = 'Cayenne Kampala',
  DateTime? startsAt,
}) =>
    FeedItem(
      id: id,
      kind: kind,
      provenance: kind == FeedItemKind.signal
          ? FeedProvenance.externalUnverified
          : FeedProvenance.organiserVerified,
      state: state,
      title: 'g-$id',
      venueName: venue,
      startsAt: startsAt,
      venueLat: lat,
      venueLng: lng,
    );

void main() {
  group('clusterByVenue', () {
    test('five gatherings at one point collapse to a single cluster', () {
      final items = [
        for (var i = 0; i < 5; i++)
          _item(id: '$i', state: GatheringState.scheduled),
      ];
      final clusters = clusterByVenue(items);
      expect(clusters, hasLength(1));
      expect(clusters.single.count, 5);
      expect(clusters.single.label, 'Cayenne Kampala');
    });

    test('distinct points produce distinct clusters', () {
      final clusters = clusterByVenue([
        _item(id: 'a', state: GatheringState.scheduled),
        _item(id: 'b', state: GatheringState.scheduled, lat: 0.33, lng: 32.595, venue: 'Kololo'),
      ]);
      expect(clusters, hasLength(2));
    });

    test('items without coordinates (digital) are never plotted', () {
      final clusters = clusterByVenue([
        _item(id: 'digital', state: GatheringState.live, lat: null, lng: null),
      ]);
      expect(clusters, isEmpty);
    });

    test('ordering is stable across identical inputs', () {
      final items = [
        _item(id: 'b', state: GatheringState.scheduled),
        _item(id: 'a', state: GatheringState.scheduled),
      ];
      final first = clusterByVenue(items).single.items.map((i) => i.id).toList();
      final second = clusterByVenue(items).single.items.map((i) => i.id).toList();
      expect(first, second);
      expect(first, ['a', 'b']); // tie broken by id
    });
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `flutter test test/map_cluster_test.dart`
Expected: FAIL — `Error: Couldn't resolve the package 'zuka/features/discovery/map/map_cluster.dart'` (the file does not exist yet).

- [ ] **Step 3: Write the minimal implementation**

```dart
// lib/features/discovery/map/map_cluster.dart
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../models.dart';

/// One marker on the map: every feed item sharing a single point.
///
/// Venue grouping today. A geographic cluster is the SAME shape with items from
/// several venues, so swapping [clusterByVenue] for a geo strategy later leaves
/// the marker and sheet contracts untouched.
@immutable
class MapCluster {
  const MapCluster({
    required this.point,
    required this.items,
    required this.label,
  });

  final LatLng point;

  /// Never empty. Ordered by [compareForCluster] — most significant first.
  final List<FeedItem> items;

  /// Venue name today; "N places" once clusters span venues.
  final String label;

  int get count => items.length;

  /// Drives the pin colour and the collapsed single-item sheet.
  FeedItem get primary => items.first;
}

/// Groups plottable items by their venue point.
///
/// [FeedItem] carries no venue id, so the POINT is the key — which is exactly
/// the defect being fixed: markers at identical coordinates. Formatted to 7dp
/// (~1cm) so float noise cannot split one venue into two pins.
List<MapCluster> clusterByVenue(List<FeedItem> plottable) {
  final groups = <String, List<FeedItem>>{};
  for (final item in plottable) {
    final lat = item.venueLat;
    final lng = item.venueLng;
    if (lat == null || lng == null) continue; // digital: never a pin (§2)
    final key = '${lat.toStringAsFixed(7)},${lng.toStringAsFixed(7)}';
    (groups[key] ??= <FeedItem>[]).add(item);
  }

  final clusters = <MapCluster>[];
  for (final entry in groups.entries) {
    final items = [...entry.value]..sort(compareForCluster);
    final head = items.first;
    clusters.add(MapCluster(
      point: LatLng(head.venueLat!, head.venueLng!),
      items: items,
      label: head.venueName ?? 'This place',
    ));
  }
  return clusters;
}

/// Deterministic order: state precedence, then soonest, then id.
///
/// The id tiebreak is what makes the result STABLE — without it the pin colour
/// could change between refreshes for the same data, which is the bug this
/// whole slice exists to kill.
int compareForCluster(FeedItem a, FeedItem b) {
  final p = statePrecedence(a).compareTo(statePrecedence(b));
  if (p != 0) return p;
  final aT = a.startsAt;
  final bT = b.startsAt;
  if (aT != null && bT != null) {
    final t = aT.compareTo(bT);
    if (t != 0) return t;
  } else if (aT != null) {
    return -1;
  } else if (bT != null) {
    return 1;
  }
  return a.id.compareTo(b.id);
}

/// Lower sorts first. A Signal is pushed BELOW every real gathering so it can
/// never colour a pin while a real gathering shares the point (provenance
/// floor, §2 UX RULES).
int statePrecedence(FeedItem item) {
  if (item.kind == FeedItemKind.signal) return 9;
  switch (item.state) {
    case GatheringState.live:
      return 0;
    case GatheringState.startingSoon:
      return 1;
    case GatheringState.tonight:
      return 2;
    case GatheringState.scheduled:
      return 3;
  }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/map_cluster_test.dart`
Expected: PASS — 4 tests.

- [ ] **Step 5: Analyze and commit**

```bash
flutter analyze lib/features/discovery/map/map_cluster.dart
git add lib/features/discovery/map/map_cluster.dart test/map_cluster_test.dart
git commit -m "feat(map): MapCluster + venue grouping for co-located gatherings

FeedItem carries no venueId, so the point is the grouping key — which is
exactly the defect: markers at identical coordinates. Ordering is stable
(state precedence, then soonest, then id) so a pin's colour cannot change
between refreshes for identical data."
```

---

### Task 2: Deterministic cluster colour — the regression test

**Files:**
- Modify: `lib/features/discovery/map/map_cluster.dart`
- Test: `test/map_cluster_test.dart`

**Interfaces:**
- Consumes: `MapCluster`, `statePrecedence`, `compareForCluster` (Task 1); `mapPinColour(FeedItemKind, GatheringState)` from `models.dart`.
- Produces: `FeedItem clusterPrimary(List<FeedItem> items)` and `Color clusterColour(MapCluster cluster)`.

**Why this task exists:** this is the fix for the defect observed on-device — a Cayenne pin rendered white/`ink4` as "Reggae Sunsplash" while that venue hosted **two LIVE gatherings**. The colour must come from the most significant state present, regardless of feed order.

- [ ] **Step 1: Write the failing test**

```dart
// append inside main() in test/map_cluster_test.dart
  group('cluster colour', () {
    test('a venue holding a LIVE gathering is CORAL even when a scheduled item comes first', () {
      // Feed order deliberately hostile: scheduled first, live last.
      final cluster = clusterByVenue([
        _item(id: 'reggae', state: GatheringState.scheduled),
        _item(id: 'nyege', state: GatheringState.live),
      ]).single;

      expect(cluster.primary.id, 'nyege');
      expect(clusterColour(cluster), ZukaColors.liveCoral);
    });

    test('a Signal never colours a pin that holds a real gathering', () {
      final cluster = clusterByVenue([
        _item(id: 'sig', state: GatheringState.scheduled, kind: FeedItemKind.signal),
        _item(id: 'real', state: GatheringState.scheduled),
      ]).single;

      expect(cluster.primary.id, 'real');
      expect(clusterColour(cluster), isNot(ZukaColors.ink3));
    });

    test('an all-Signal cluster still resolves without throwing', () {
      final cluster = clusterByVenue([
        _item(id: 's1', state: GatheringState.scheduled, kind: FeedItemKind.signal),
      ]).single;
      expect(clusterColour(cluster), ZukaColors.ink3);
    });

    test('precedence runs live > startingSoon > tonight > scheduled', () {
      final cluster = clusterByVenue([
        _item(id: 'd', state: GatheringState.scheduled),
        _item(id: 'c', state: GatheringState.tonight),
        _item(id: 'b', state: GatheringState.startingSoon),
        _item(id: 'a', state: GatheringState.live),
      ]).single;
      expect(cluster.items.map((i) => i.id).toList(), ['a', 'b', 'c', 'd']);
    });
  });
```

Add this import at the top of the test file:

```dart
import 'package:zuka/core/theme/zuka_colors.dart';
```

- [ ] **Step 2: Run it to verify it fails**

Run: `flutter test test/map_cluster_test.dart`
Expected: FAIL — `clusterColour` is not defined.

- [ ] **Step 3: Write the minimal implementation**

Append to `lib/features/discovery/map/map_cluster.dart`:

```dart
/// The item a cluster speaks for. Pure, so the precedence is testable without
/// building a cluster.
FeedItem clusterPrimary(List<FeedItem> items) =>
    ([...items]..sort(compareForCluster)).first;

/// Reuses [mapPinColour] on the primary — the map still cannot invent a colour
/// the feed would not use. Deterministic: identical items always yield the same
/// colour, which is the fix for the observed "LIVE venue renders as a grey
/// scheduled pin" defect.
Color clusterColour(MapCluster cluster) =>
    mapPinColour(cluster.primary.kind, cluster.primary.state);
```

Add this import at the top of `map_cluster.dart`:

```dart
import 'package:flutter/material.dart' show Color;
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/map_cluster_test.dart`
Expected: PASS — 8 tests total.

- [ ] **Step 5: Analyze and commit**

```bash
flutter analyze lib/features/discovery/map/map_cluster.dart
git add lib/features/discovery/map/map_cluster.dart test/map_cluster_test.dart
git commit -m "feat(map): deterministic cluster colour by state precedence

Regression test for the on-device defect: a venue with two LIVE gatherings
rendered as a grey scheduled pin because the topmost marker won by feed
order. clusterPrimary now picks by precedence, so a venue with anything
live is coral, always. Signals stay below real gatherings."
```

---

### Task 3: `MapPin` renders a cluster with a count badge

**Files:**
- Modify: `lib/features/discovery/widgets/map_lens.dart` (class `MapPin`, ~line 277)
- Test: `test/map_lens_test.dart`

**Interfaces:**
- Consumes: `MapCluster`, `clusterColour` (Tasks 1–2).
- Produces: `MapPin({required MapCluster cluster, required VoidCallback onTap})` — the `item:` parameter is **replaced**.

**Context:** today's `MapPin` takes `item` and is 34×34 with a `BoxShadow`. The marker box grows to **40×40** so the badge does not eat the tap target. Note the shadow currently compounds on stacked markers (N markers, N shadows) — one marker per venue removes that accidental "several here" signal, which is precisely why the badge must carry it explicitly.

- [ ] **Step 1: Write the failing test**

```dart
// append inside main() in test/map_lens_test.dart
  group('MapPin cluster badge', () {
    testWidgets('a multi-gathering cluster shows its count', (t) async {
      final cluster = clusterByVenue([
        _item(id: '1', kind: FeedItemKind.gathering, state: GatheringState.live),
        _item(id: '2', kind: FeedItemKind.gathering, state: GatheringState.scheduled),
        _item(id: '3', kind: FeedItemKind.gathering, state: GatheringState.scheduled),
      ]).single;

      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: MapPin(cluster: cluster, onTap: () {})),
      ));

      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('a single-gathering cluster shows no badge', (t) async {
      final cluster = clusterByVenue([
        _item(id: '1', kind: FeedItemKind.gathering, state: GatheringState.live),
      ]).single;

      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: MapPin(cluster: cluster, onTap: () {})),
      ));

      expect(find.text('1'), findsNothing);
    });

    testWidgets('the tap target is at least 48px', (t) async {
      final cluster = clusterByVenue([
        _item(id: '1', kind: FeedItemKind.gathering, state: GatheringState.live),
      ]).single;

      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: Center(child: MapPin(cluster: cluster, onTap: () {}))),
      ));

      // Assert the EXPLICIT pin, not an ambient Material tap target — a bare
      // size check reads GREEN vacuously on stock widgets.
      final box = t.getSize(find.byKey(const ValueKey('map-pin-hit')));
      expect(box.width, greaterThanOrEqualTo(48));
      expect(box.height, greaterThanOrEqualTo(48));
    });
  });
```

Add to the imports of `test/map_lens_test.dart`:

```dart
import 'package:zuka/features/discovery/map/map_cluster.dart';
```

- [ ] **Step 2: Run it to verify it fails**

Run: `flutter test test/map_lens_test.dart --plain-name 'MapPin cluster badge'`
Expected: FAIL — `MapPin` has no named parameter `cluster`.

- [ ] **Step 3: Write the implementation**

Replace the whole `MapPin` class in `lib/features/discovery/widgets/map_lens.dart`:

```dart
/// One marker = one PLACE. Colour is [clusterColour] on the cluster's primary
/// item, so a venue holding anything live is coral regardless of feed order.
/// Static — the LIVE pulse is deliberately not animated here (deterministic
/// goldens; reduce-motion would strip it anyway).
class MapPin extends StatelessWidget {
  const MapPin({super.key, required this.cluster, required this.onTap});

  final MapCluster cluster;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primary = cluster.primary;
    final colour = clusterColour(cluster);
    final ghosted = primary.kind == FeedItemKind.signal;
    final label = cluster.count > 1
        ? '${cluster.label}, ${cluster.count} gatherings'
        : primary.title;

    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          key: const ValueKey('map-pin-hit'),
          width: 48,
          height: 48,
          child: Center(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Opacity(
                  opacity: ghosted ? 0.55 : 1,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colour,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: primary.isLive ? ZukaColors.ink5 : ZukaColors.ink3,
                        width: primary.isLive ? 2 : 1.5,
                      ),
                      boxShadow: const [
                        BoxShadow(color: Colors.black54, blurRadius: 4),
                      ],
                    ),
                  ),
                ),
                if (cluster.count > 1)
                  Positioned(
                    top: -4,
                    right: -6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: ZukaColors.ink1,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: ZukaColors.ink3, width: 1),
                      ),
                      child: Text(
                        '${cluster.count}',
                        style: ZukaTypography.caption.copyWith(
                          color: ZukaColors.ink5,
                          fontSize: 10,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/map_lens_test.dart --plain-name 'MapPin cluster badge'`
Expected: PASS — 3 tests.

- [ ] **Step 5: Analyze and commit**

```bash
flutter analyze lib/features/discovery/widgets/map_lens.dart
git add lib/features/discovery/widgets/map_lens.dart test/map_lens_test.dart
git commit -m "feat(map): MapPin renders a cluster with a count badge

One marker per place. The badge carries the 'several here' signal that
stacked markers were conveying accidentally via compounded shadows.
Hit box is an explicit 48px SizedBox, asserted directly."
```

---

### Task 4: The venue sheet

**Files:**
- Modify: `lib/features/discovery/widgets/map_lens.dart` (`_openPinSheet`, ~line 100; add `_VenueSheet`)
- Test: `test/map_lens_test.dart`

**Interfaces:**
- Consumes: `MapCluster` (Task 1), the existing `FeedItemCard`, the existing `_PinSheet`.
- Produces: `_VenueSheet({required MapCluster cluster, required void Function(FeedItem) onOpenDetail})` (private).

**The lens law:** the venue sheet is a **container of existing `FeedItemCard`s**, not a new card. Founder approved this amendment 2026-08-12.

- [ ] **Step 1: Write the failing test**

```dart
// append inside main() in test/map_lens_test.dart
  group('venue sheet', () {
    testWidgets('a 5-gathering venue lists all five cards', (t) async {
      final cluster = clusterByVenue([
        for (var i = 0; i < 5; i++)
          _item(id: 'g$i', kind: FeedItemKind.gathering, state: GatheringState.scheduled),
      ]).single;

      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: VenueSheet(cluster: cluster, onOpenDetail: (_) {}),
        ),
      ));
      await t.pumpAndSettle();

      expect(find.byType(FeedItemCard), findsNWidgets(5));
      expect(find.textContaining('Cayenne Kampala'), findsWidgets);
    });
  });
```

- [ ] **Step 2: Run it to verify it fails**

Run: `flutter test test/map_lens_test.dart --plain-name 'venue sheet'`
Expected: FAIL — `VenueSheet` is not defined.

- [ ] **Step 3: Write the implementation**

Add to `lib/features/discovery/widgets/map_lens.dart` (public so it is testable):

```dart
/// A place with several gatherings on. Composes the SAME [FeedItemCard]s the
/// feed uses — a container, not a new card codepath (lens law, A-10).
class VenueSheet extends StatelessWidget {
  const VenueSheet({
    super.key,
    required this.cluster,
    required this.onOpenDetail,
  });

  final MapCluster cluster;
  final void Function(FeedItem) onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final distance = cluster.primary.distanceKm;
    final subtitle = distance == null
        ? '${cluster.count} gatherings'
        : '${cluster.count} gatherings · ${distance.toStringAsFixed(1)} km';

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          ZukaSpacing.md,
          ZukaSpacing.sm,
          ZukaSpacing.md,
          ZukaSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: ZukaColors.ink2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: ZukaSpacing.md),
            Text(
              cluster.label,
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
            const SizedBox(height: ZukaSpacing.md),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: cluster.items.length,
                separatorBuilder: (_, __) => const SizedBox(height: ZukaSpacing.md),
                itemBuilder: (_, i) => FeedItemCard(
                  item: cluster.items[i],
                  onTap: () => onOpenDetail(cluster.items[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
```

Then change `_openPinSheet` to route on count:

```dart
  void _openPinSheet(MapCluster cluster) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: ZukaColors.ink1,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => cluster.count == 1
          ? _PinSheet(
              item: cluster.primary,
              onOpenDetail: () {
                Navigator.of(sheetContext).pop();
                _openDetail(context, cluster.primary);
              },
            )
          : VenueSheet(
              cluster: cluster,
              onOpenDetail: (item) {
                Navigator.of(sheetContext).pop();
                _openDetail(context, item);
              },
            ),
    );
  }
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/map_lens_test.dart --plain-name 'venue sheet'`
Expected: PASS — 1 test.

- [ ] **Step 5: Analyze and commit**

```bash
flutter analyze lib/features/discovery/widgets/map_lens.dart
git add lib/features/discovery/widgets/map_lens.dart test/map_lens_test.dart
git commit -m "feat(map): venue sheet lists every gathering at a place

Tapping Cayenne opened 1 of 5 gatherings on-device; the other four were
unreachable. A multi-gathering pin now opens a sheet of the SAME
FeedItemCards — a container, not a new card codepath (lens law)."
```

---

### Task 5: Plot clusters in `_MapBody`

**Files:**
- Modify: `lib/features/discovery/widgets/map_lens.dart` (`_MapBody` ~line 187, `build` ~line 121)
- Test: `test/map_lens_test.dart`

**Interfaces:**
- Consumes: `clusterByVenue` (Task 1), `MapPin` (Task 3), `VenueSheet` (Task 4).
- Produces: `_MapBody` takes `List<MapCluster> clusters` in place of `List<FeedItem> pins`.

- [ ] **Step 1: Write the failing test**

```dart
// append inside main() in test/map_lens_test.dart
  group('map body plots one marker per place', () {
    testWidgets('five co-located gatherings render exactly one MapPin', (t) async {
      final clusters = clusterByVenue([
        for (var i = 0; i < 5; i++)
          _item(id: 'g$i', kind: FeedItemKind.gathering, state: GatheringState.scheduled),
      ]);
      expect(clusters, hasLength(1));

      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MapBodyHarness(clusters: clusters),
        ),
      ));
      await t.pump(const Duration(milliseconds: 100));

      expect(find.byType(MapPin), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
    });
  });
```

**Note for the implementer:** `_MapBody` is private, so add a tiny public harness beside it rather than making the whole widget public:

```dart
/// Test-only entry point onto the private map body. Kept minimal so the
/// production widget stays private.
@visibleForTesting
class MapBodyHarness extends StatelessWidget {
  const MapBodyHarness({super.key, required this.clusters});
  final List<MapCluster> clusters;

  @override
  Widget build(BuildContext context) => _MapBody(
        controller: MapController(),
        clusters: clusters,
        myLocation: null,
        locating: false,
        onUseMyLocation: () {},
        onPinTap: (_) {},
        emptyHint: null,
      );
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `flutter test test/map_lens_test.dart --plain-name 'map body plots'`
Expected: FAIL — `MapBodyHarness` is not defined.

- [ ] **Step 3: Write the implementation**

In `_MapBody`, change the field and the marker construction:

```dart
  final List<MapCluster> clusters;
  final void Function(MapCluster) onPinTap;
```

```dart
            MarkerLayer(
              markers: [
                for (final cluster in clusters)
                  Marker(
                    point: cluster.point,
                    width: 48,
                    height: 48,
                    child: MapPin(
                      key: ValueKey('pin-${cluster.primary.id}'),
                      cluster: cluster,
                      onTap: () => onPinTap(cluster),
                    ),
                  ),
                if (myLocation != null)
                  Marker(
                    point: myLocation!,
                    width: 22,
                    height: 22,
                    child: const _MyLocationDot(),
                  ),
              ],
            ),
```

And in `_MapLensCanvasState.build`, replace the `pins` computation:

```dart
        final visible = applyLens(snap!, lens);
        final clusters =
            clusterByVenue(plottablePins(visible, offline: snap.fromCache));
        return _MapBody(
          key: const ValueKey('map-body'),
          controller: _controller,
          clusters: clusters,
          myLocation: _myLocation,
          locating: _locating,
          onUseMyLocation: _useMyLocation,
          onPinTap: _openPinSheet,
          emptyHint: clusters.isEmpty
              ? (visible.nearestActivityHint ??
                  'Nothing to map nearby — showing all of Kampala.')
              : null,
        );
```

Add the import at the top of `map_lens.dart`:

```dart
import '../map/map_cluster.dart';
```

- [ ] **Step 4: Run the full map suite**

Run: `flutter test test/map_lens_test.dart test/map_cluster_test.dart`
Expected: PASS. Pre-existing tests that constructed `MapPin(item: ...)` must be updated to `MapPin(cluster: ...)` — fix them in this task; they are the same behaviour expressed through the new type.

- [ ] **Step 5: Regenerate the goldens**

The marker box changed 34→48px, so the committed goldens are stale by design.

Run: `flutter test test/map_lens_golden_test.dart --update-goldens`
Then **open `test/goldens/map_pin_set.png` and look at it** before committing — a golden updated without being viewed is a rubber stamp.

- [ ] **Step 6: Analyze and commit**

```bash
flutter analyze lib/features/discovery/widgets/map_lens.dart
git add lib/features/discovery/widgets/map_lens.dart test/map_lens_test.dart test/goldens/
git commit -m "feat(map): plot one marker per place, not per gathering

19 gatherings previously rendered as 6 markers with 13 unreachable
underneath. The map now plots clusters, so every gathering is reachable
and each pin's colour is deterministic. Goldens regenerated for the 48px
marker box."
```

---

### Task 6: Mapbox attribution (ToS)

**Files:**
- Create: `lib/features/discovery/widgets/map_attribution.dart`
- Modify: `lib/features/discovery/widgets/map_lens.dart` (`_MapBody` Stack)
- Test: `test/map_lens_test.dart`

**Interfaces:**
- Consumes: `url_launcher` (already at `^6.3.2`).
- Produces: `class MapAttribution extends StatelessWidget` — no parameters.

**Requirement (researched 2026-08-12, docs.mapbox.com/help/getting-started/attribution):** Mapbox requires **both** text attribution and the logo. The info-button exception applies only to Mapbox's own iOS/Android SDKs; `flutter_map` against the Raster Tiles API gets **no** exception. The three links are mandatory:

| Text | URL |
|---|---|
| `© Mapbox` | `https://www.mapbox.com/about/maps` |
| `© OpenStreetMap` | `https://www.openstreetmap.org/copyright` |
| `Improve this map` | `https://apps.mapbox.com/feedback/` |

- [ ] **Step 1: Write the failing test**

```dart
// append inside main() in test/map_lens_test.dart
  group('attribution', () {
    testWidgets('the required Mapbox and OSM attribution is present', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(body: MapAttribution()),
      ));

      expect(find.textContaining('Mapbox'), findsOneWidget);
      expect(find.textContaining('OpenStreetMap'), findsOneWidget);
      expect(find.textContaining('Improve this map'), findsOneWidget);
    });
  });
```

Add to the imports of `test/map_lens_test.dart`:

```dart
import 'package:zuka/features/discovery/widgets/map_attribution.dart';
```

- [ ] **Step 2: Run it to verify it fails**

Run: `flutter test test/map_lens_test.dart --plain-name 'attribution'`
Expected: FAIL — `MapAttribution` is not defined.

- [ ] **Step 3: Write the implementation**

```dart
// lib/features/discovery/widgets/map_attribution.dart
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';

/// Mapbox + OpenStreetMap attribution. REQUIRED by Mapbox's terms whenever
/// their tiles are displayed — this is compliance, not chrome.
///
/// Deliberately PERSISTENT rather than behind an info button: the tap-to-reveal
/// exception applies only to Mapbox's own iOS/Android SDKs, and ZUKA renders
/// raster tiles through flutter_map, so no exception applies here.
class MapAttribution extends StatelessWidget {
  const MapAttribution({super.key});

  static final _links = <String, String>{
    '© Mapbox': 'https://www.mapbox.com/about/maps',
    '© OpenStreetMap': 'https://www.openstreetmap.org/copyright',
    'Improve this map': 'https://apps.mapbox.com/feedback/',
  };

  Future<void> _open(String url) async {
    final uri = Uri.parse(url);
    // Total try/catch: a failed launch must never break discovery.
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      /* attribution stays visible; only the link failed */
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = ZukaTypography.caption.copyWith(
      color: ZukaColors.ink4,
      fontSize: 10,
    );

    return Container(
      width: double.infinity,
      color: ZukaColors.ink1.withValues(alpha: 0.72),
      padding: const EdgeInsets.symmetric(
        horizontal: ZukaSpacing.sm,
        vertical: 3,
      ),
      child: Text.rich(
        TextSpan(
          children: [
            for (final entry in _links.entries) ...[
              TextSpan(
                text: entry.key,
                style: style,
                recognizer: TapGestureRecognizer()..onTap = () => _open(entry.value),
              ),
              if (entry.key != _links.keys.last)
                TextSpan(text: '  ', style: style),
            ],
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
```

Then add it to `_MapBody`'s `Stack`, as the last child so it sits above the tiles:

```dart
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: const MapAttribution(),
        ),
```

Add the import at the top of `map_lens.dart`:

```dart
import 'map_attribution.dart';
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/map_lens_test.dart --plain-name 'attribution'`
Expected: PASS — 1 test.

- [ ] **Step 5: Analyze and commit**

```bash
flutter analyze lib/features/discovery/widgets/map_attribution.dart lib/features/discovery/widgets/map_lens.dart
git add lib/features/discovery/widgets/map_attribution.dart lib/features/discovery/widgets/map_lens.dart test/map_lens_test.dart
git commit -m "feat(map): add the Mapbox attribution its terms require

No attribution existed anywhere in lib/, and ADR-033's ToS check never
covered it. Persistent rather than tap-to-reveal: the info-button
exception covers only Mapbox's own SDKs, not flutter_map."
```

- [ ] **Step 6: Add the Mapbox logo (asset, not dependency)**

Mapbox requires the logo **in addition to** the text above. Obtain the official
Mapbox logo from Mapbox's brand/attribution documentation, save it as
`assets/brand/mapbox-logo.svg` (or `.png` if SVG support is not already wired),
and declare it under `flutter: assets:` in `pubspec.yaml`.

**It must be bundled, never hot-linked** — a network-loaded logo would disappear
exactly when tiles fail, i.e. when the map is already degraded.

Render it at the start of the attribution row, height 12–14px, then re-run:

Run: `flutter test test/map_lens_test.dart --plain-name 'attribution'`

```bash
git add assets/brand/ pubspec.yaml lib/features/discovery/widgets/map_attribution.dart
git commit -m "feat(map): bundle the Mapbox logo alongside the text attribution"
```

---

### Task 7 — GATED: the `tonight` pin colour

> **Do NOT start this task until the founder has re-verified the pin colour on-device against a MIXED field** (coral + green + white together), which is only possible once Tasks 1–6 have shipped and pins render their true states.
>
> **Why it is gated:** the first on-device pass showed `kampalaForest #1A3A2A` reading as a green dot, contradicting the 1.16:1 composite that motivated the change. That observation was made on an ISOLATED pin in a field where nearly every other pin was white *for the wrong reason* (the colour-order defect). The stacking defect masks the colour defect — do not judge pin colour on a map that cannot render pin state correctly.
>
> **Possible outcomes:** keep `#57A882` as specified · pick a value between it and `#1A3A2A` · drop the change entirely. All three are legitimate; the evidence decides.

**Files:**
- Modify: `lib/core/theme/zuka_colors.dart`
- Modify: `lib/features/discovery/models.dart` (`mapPinColour`)
- Test: `test/map_cluster_test.dart`

- [ ] **Step 1: Founder confirms the outcome on-device.** Record the verdict in the spec's §1.1a before writing code. If the verdict is "drop", close this task and delete it.

- [ ] **Step 2: Write the failing test** (only if the verdict is "change")

```dart
// append inside main() in test/map_cluster_test.dart
  test('the tonight pin uses the map-legible variant, not the surface token', () {
    final cluster = clusterByVenue([
      _item(id: 'tonight', state: GatheringState.tonight),
    ]).single;
    expect(clusterColour(cluster), ZukaColors.mapPinTonight);
    expect(clusterColour(cluster), isNot(ZukaColors.kampalaForest));
  });
```

- [ ] **Step 3: Run it to verify it fails**

Run: `flutter test test/map_cluster_test.dart --plain-name 'tonight pin'`
Expected: FAIL — `mapPinTonight` is not defined.

- [ ] **Step 4: Implement**

In `lib/core/theme/zuka_colors.dart`, beside `kampalaForest`:

```dart
  /// Map-pin variant of [kampalaForest]. NOT a new brand colour: same hue
  /// family (152° vs 150°), lifted in lightness so a 34px disc reads against
  /// Mapbox dark-v11 tile fill (#2A2929), where kampalaForest measures 1.16:1.
  /// Used ONLY by mapPinColour(). Every surface painting "tonight" as a fill
  /// WITH TEXT ON IT keeps kampalaForest — status_pill.dart puts ink5 text on
  /// it, which works precisely because it is dark.
  static const mapPinTonight = Color(0xFF57A882); // 5.06:1 on tile fill
```

In `lib/features/discovery/models.dart`, in `mapPinColour` only (leave `colourFor` untouched — the feed keeps `kampalaForest`):

```dart
Color mapPinColour(FeedItemKind kind, GatheringState state) {
  if (kind == FeedItemKind.signal) return ZukaColors.ink3;
  if (state == GatheringState.tonight) return ZukaColors.mapPinTonight;
  return colourFor(kind, state) ?? ZukaColors.ink4;
}
```

- [ ] **Step 5: Run the tests and regenerate goldens**

```bash
flutter test test/map_cluster_test.dart test/map_lens_test.dart
flutter test test/map_lens_golden_test.dart --update-goldens
```

Open `test/goldens/map_pin_set.png` and confirm the tonight pin now reads.

- [ ] **Step 6: Commit**

```bash
flutter analyze
git add lib/core/theme/zuka_colors.dart lib/features/discovery/models.dart test/ 
git commit -m "feat(map): map-legible tonight pin colour

kampalaForest measures 1.16:1 against real dark-v11 tile fill. A map-only
variant fixes the pin without touching ticket templates, inbox tones, or
status_pill.dart, which relies on the token being dark enough for ink5
text."
```

---

## Definition of Done

- [ ] `flutter analyze` clean.
- [ ] `flutter test test/map_cluster_test.dart test/map_lens_test.dart test/map_lens_golden_test.dart` green — **report which files ran**; do not claim a full-suite pass.
- [ ] A 5-gathering venue renders **one** marker badged "5" and opens a sheet with 5 cards.
- [ ] A venue holding a LIVE gathering renders **coral**, whatever the feed order.
- [ ] Attribution visible whenever tiles are.
- [ ] On-device: tapping Cayenne reaches all five gatherings.
- [ ] `zuka-frontend-auditor` review; `zuka-designer` amends A-10/§2 in the living doc (count badge, venue sheet, and the colour if Task 7 proceeds).
