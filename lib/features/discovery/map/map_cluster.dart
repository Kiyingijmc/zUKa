import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;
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
