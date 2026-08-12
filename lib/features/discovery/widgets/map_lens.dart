import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../../app/env.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../discovery_providers.dart';
import '../map/location_service.dart';
import '../map/map_cluster.dart';
import '../map/tile_cache.dart';
import '../models.dart';
import 'feed_item.dart';
import 'map_attribution.dart';

/// Kampala metro centre + a city-overview zoom — the zero-permission default
/// (ADR-033 Decision #4). Reuses the same fixed centre the feed already uses.
// latlong2's LatLng constructor is not const, so this is a top-level final.
final _kampalaCentre = LatLng(kampalaCentreLat, kampalaCentreLng);
const double _openZoom = 12;
const double _minZoom = 11; // city  (ADR-033: tiles clamped z11–z17)
const double _maxZoom = 17; // street
const double _locatedZoom = 14;

/// Mapbox raster tiles (Static Tiles API), dark style to match Midnight (Vol 25).
/// The publishable token is interpolated in (ADR-033 Decision #5); `{z}/{x}/{y}`
/// are substituted per-tile by flutter_map. Empty token → 404 → blank canvas,
/// pins still functional.
const _mapboxDarkStyle = 'mapbox/dark-v11';

String get _tileUrlTemplate =>
    'https://api.mapbox.com/styles/v1/$_mapboxDarkStyle/tiles/256/{z}/{x}/{y}'
    '?access_token=${Env.mapboxToken}';

/// The five map-lens render states (design spec §4 STATES), as a pure decision
/// so the selection is unit-testable without pumping a map. Low-data and a
/// no-data error both fall back to the LIST (tiles off / Mapbox unreachable) so
/// discovery never depends on tiles; a cached snapshot renders the map with its
/// last-good pins (Signals omitted upstream in [plottablePins]).
enum MapLensView { skeleton, listFallback, offlineMap, liveMap }

MapLensView selectMapLensView({
  required bool lowData,
  required bool isLoading,
  required bool hasError,
  required bool hasData,
  required bool fromCache,
}) {
  if (lowData) return MapLensView.listFallback; // tiles off to save data
  if (hasError && !hasData) return MapLensView.listFallback; // Mapbox/net down
  if (isLoading && !hasData) return MapLensView.skeleton;
  if (fromCache) return MapLensView.offlineMap;
  return MapLensView.liveMap;
}

/// The map lens (F013). A spatial view of the SAME in-memory feed — no new fetch
/// on toggle, no new route. Owns the [MapController] and the opt-in location dot;
/// everything else is derived from [cityPulseControllerProvider] + the active
/// [Lens]. Tiles live only while this widget is mounted, so leaving the lens
/// (the parent unmounts it) disposes the tile layer.
class MapLensCanvas extends ConsumerStatefulWidget {
  const MapLensCanvas({super.key});

  @override
  ConsumerState<MapLensCanvas> createState() => _MapLensCanvasState();
}

class _MapLensCanvasState extends ConsumerState<MapLensCanvas> {
  final MapController _controller = MapController();
  LatLng? _myLocation;
  bool _locating = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _useMyLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    final loc = await LocationService.currentLatLng(); // triggers the OS prompt
    if (!mounted) return;
    setState(() {
      _locating = false;
      if (loc != null) _myLocation = loc;
    });
    // Deny → nothing changes (spec §3.3). Grant → recenter on the blue dot AND
    // re-point the feed origin, so the feed (and its pins) re-load from the
    // real position — the grant is the only thing that ever moves it.
    if (loc != null) {
      ref
          .read(feedOriginProvider.notifier)
          .useDeviceLocation(loc.latitude, loc.longitude);
      _controller.move(loc, _locatedZoom);
    }
  }

  void _openPinSheet(MapCluster cluster) {
    // Reuses the showModalBottomSheet idiom (overflow_sheet.dart) — the existing
    // FeedItemCard in a sheet, not a new card codepath (DoD). A single-gathering
    // pin opens the existing _PinSheet; a multi-gathering venue opens VenueSheet
    // — a container of the SAME FeedItemCards (lens law, A-10).
    // Only the venue sheet (count > 1) needs the scrollable/height-capped
    // sheet — the single-gathering path must open exactly as it did before
    // this task (isScrollControlled: false / constraints: null are the
    // showModalBottomSheet defaults, so this is byte-equivalent to omitting
    // both params for that path).
    final isVenue = cluster.count > 1;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: ZukaColors.ink1,
      isScrollControlled: isVenue,
      constraints: isVenue
          ? BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75)
          : null,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => isVenue
          ? VenueSheet(
              cluster: cluster,
              onOpenDetail: (item) {
                Navigator.of(sheetContext).pop();
                _openDetail(context, item);
              },
            )
          : _PinSheet(
              item: cluster.primary,
              // Close the sheet with ITS context, then navigate with the
              // still-mounted canvas context (design §4: card → Detail).
              onOpenDetail: () {
                Navigator.of(sheetContext).pop();
                _openDetail(context, cluster.primary);
              },
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(cityPulseControllerProvider);
    final lens = ref.watch(lensSelectionProvider);
    final lowData = ref.watch(lowDataModeProvider);
    final snap = async.valueOrNull;

    final view = selectMapLensView(
      lowData: lowData,
      isLoading: async.isLoading,
      hasError: async.hasError,
      hasData: snap != null,
      fromCache: snap?.fromCache ?? false,
    );

    switch (view) {
      case MapLensView.skeleton:
        return const _MapSkeleton(key: ValueKey('map-skeleton'));

      case MapLensView.listFallback:
        final visible = snap == null ? null : applyLens(snap, lens);
        return _MapListFallback(
          key: const ValueKey('map-list-fallback'),
          note: lowData
              ? 'Map is off to save data'
              : "Can't reach the map right now",
          snapshot: visible,
          onOpenDetail: (item) => _openDetail(context, item),
        );

      case MapLensView.offlineMap:
      case MapLensView.liveMap:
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
    }
  }
}

/// Navigate to the existing gathering detail (design §4: card → Detail). Pure
/// navigation — the caller closes any open sheet first. Signal has no detail row
/// (same rule as the feed) — a later build.
void _openDetail(BuildContext context, FeedItem item) {
  if (item.kind == FeedItemKind.signal) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Signal detail is a later build.')),
    );
    return;
  }
  context.push('/g/${item.id}');
}

/// The live map: raster tiles + one marker per plottable feed item + the opt-in
/// location chip. An empty result plots no pins and shows the widen-radius hint.
class _MapBody extends StatelessWidget {
  const _MapBody({
    super.key,
    required this.controller,
    required this.clusters,
    required this.myLocation,
    required this.locating,
    required this.onUseMyLocation,
    required this.onPinTap,
    required this.emptyHint,
  });

  final MapController controller;
  final List<MapCluster> clusters;
  final LatLng? myLocation;
  final bool locating;
  final VoidCallback onUseMyLocation;
  final void Function(MapCluster) onPinTap;
  final String? emptyHint;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        FlutterMap(
          mapController: controller,
          options: MapOptions(
            initialCenter: _kampalaCentre,
            initialZoom: _openZoom,
            minZoom: _minZoom,
            maxZoom: _maxZoom,
            backgroundColor: ZukaColors.midnight,
          ),
          children: [
            TileLayer(
              urlTemplate: _tileUrlTemplate,
              tileProvider: ZukaTileProvider(),
              userAgentPackageName: 'com.zuka.app',
              minZoom: _minZoom,
              maxZoom: _maxZoom,
              // A failed tile stays blank (Midnight background) — pins and the
              // sheet keep working. Mapbox down never breaks discovery.
              evictErrorTileStrategy: EvictErrorTileStrategy.notVisible,
            ),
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
          ],
        ),
        Positioned(
          top: ZukaSpacing.md,
          right: ZukaSpacing.md,
          child: _LocationChip(locating: locating, onTap: onUseMyLocation),
        ),
        if (emptyHint != null)
          Positioned(
            left: ZukaSpacing.md,
            right: ZukaSpacing.md,
            // ZukaSpacing.xxl (48), not .lg (24): the attribution bar (below)
            // WRAPS to two lines on narrow screens / large text scale
            // (baccbac) — a two-line bar is ~35px tall, so .lg left only
            // ~4px clearance and the two would overlap. 48 clears it with
            // margin without restructuring the Stack.
            bottom: ZukaSpacing.xxl,
            child: _EmptyHintBanner(hint: emptyHint!),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: const MapAttribution(),
        ),
      ],
    );
  }
}

/// Test-only entry point onto the private map body. Kept minimal so the
/// production widget stays private. [onPinTap] defaults to a no-op so
/// existing callers (pin-rendering tests) are unaffected; pass it to test
/// the pin-tap → callback seam itself.
@visibleForTesting
class MapBodyHarness extends StatelessWidget {
  const MapBodyHarness({super.key, required this.clusters, this.onPinTap});
  final List<MapCluster> clusters;
  final void Function(MapCluster)? onPinTap;

  @override
  Widget build(BuildContext context) => _MapBody(
        controller: MapController(),
        clusters: clusters,
        myLocation: null,
        locating: false,
        onUseMyLocation: () {},
        onPinTap: onPinTap ?? (_) {},
        emptyHint: null,
      );
}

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

/// The opt-in device-location dot (system info-blue, distinct from any brand
/// colour). Only present after an explicit grant.
class _MyLocationDot extends StatelessWidget {
  const _MyLocationDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: ZukaColors.info,
        shape: BoxShape.circle,
        border: Border.all(color: ZukaColors.ink5, width: 2),
      ),
    );
  }
}

/// "Use my location" — the ONLY thing that asks the OS permission, and only on
/// tap (ADR-033 Decision #4). Shows a small spinner while locating.
class _LocationChip extends StatelessWidget {
  const _LocationChip({required this.locating, required this.onTap});

  final bool locating;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZukaColors.ink1,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: locating ? null : onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: ZukaSpacing.md,
            vertical: ZukaSpacing.sm,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: ZukaColors.ink2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (locating)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: ZukaColors.emberGold,
                  ),
                )
              else
                Icon(Icons.my_location, size: 14, color: ZukaColors.ink4),
              const SizedBox(width: ZukaSpacing.xs),
              Text(
                'Use my location',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The empty-result banner — the feed's auto-widened hint re-plotted, never a
/// blank map (spec STATES: empty).
class _EmptyHintBanner extends StatelessWidget {
  const _EmptyHintBanner({required this.hint});

  final String hint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ZukaSpacing.md,
        vertical: ZukaSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Text(
        hint,
        textAlign: TextAlign.center,
        style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
      ),
    );
  }
}

/// Loading — a calm map skeleton, never a spinner-on-blank (spec STATES).
class _MapSkeleton extends StatelessWidget {
  const _MapSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ZukaColors.ink0,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.map_outlined, size: 40, color: ZukaColors.ink2),
          const SizedBox(height: ZukaSpacing.md),
          Text(
            'Loading the map…',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
          ),
        ],
      ),
    );
  }
}

/// Low-data / tiles-unreachable fallback: the feed as a plain list, tiles OFF,
/// a note, and the Map toggle stays visible above (spec STATES: low-data /
/// tile-failure). Discovery survives with zero tiles.
class _MapListFallback extends StatelessWidget {
  const _MapListFallback({
    super.key,
    required this.note,
    required this.snapshot,
    required this.onOpenDetail,
  });

  final String note;
  final CityPulseSnapshot? snapshot;
  final void Function(FeedItem) onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final items = <FeedItem>[
      if (snapshot != null)
        for (final band in snapshot!.bands) ...band.items,
    ];
    // Opaque background: this sits ON TOP of the feed in the screen's Stack, so
    // it must fully cover it (else two lists bleed through).
    return ColoredBox(
      color: ZukaColors.midnight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        Container(
          color: ZukaColors.ink1,
          padding: const EdgeInsets.symmetric(
            horizontal: ZukaSpacing.md,
            vertical: ZukaSpacing.sm,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.data_saver_on_rounded, size: 14, color: ZukaColors.ink4),
              const SizedBox(width: ZukaSpacing.sm),
              Text(
                note,
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(
                    'Nothing to show right now.',
                    style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ZukaSpacing.md,
                    vertical: ZukaSpacing.md,
                  ),
                  children: [
                    for (final item in items) ...[
                      FeedItemCard(
                        item: item,
                        onTap: () => onOpenDetail(item),
                      ),
                      const SizedBox(height: ZukaSpacing.md),
                    ],
                  ],
                ),
          ),
        ],
      ),
    );
  }
}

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
                separatorBuilder: (_, _) => const SizedBox(height: ZukaSpacing.md),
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

/// The pin's bottom sheet — the existing [FeedItemCard], full stop. Tapping the
/// card opens the gathering detail (design §4).
class _PinSheet extends StatelessWidget {
  const _PinSheet({required this.item, required this.onOpenDetail});

  final FeedItem item;
  final VoidCallback onOpenDetail;

  @override
  Widget build(BuildContext context) {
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
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: ZukaColors.ink2,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: ZukaSpacing.md),
            FeedItemCard(item: item, onTap: onOpenDetail),
          ],
        ),
      ),
    );
  }
}
