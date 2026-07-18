import 'package:flutter/material.dart';

import '../../core/theme/zuka_colors.dart';

/// The polymorphic content kinds the ONE FeedItem renders (§0 contract 1). A
/// new content type is new `kind`+`provenance` DATA, never a new card codepath.
enum FeedItemKind { gathering, digital, signal, promoted }

/// Provenance is a first-class dimension (§0 contract 5). Real =
/// organiser-verified; Signal = external-unverified. Any future
/// partner/friend/AI-suggested source gets the same governed weighting.
enum FeedProvenance { organiserVerified, externalUnverified }

/// An item's own temporal state — drives its StatusPill colour. This is the
/// item's state, independent of which band it sits in (a Nearby card can still
/// be Live).
enum GatheringState { live, startingSoon, tonight, scheduled }

/// Maps a state to its Vol 25 token (design-tokens §4). The ONE place
/// state→colour is decided, so no widget re-derives it and Colour-as-Information
/// can never be violated by accident. `null` = no information-colour claim
/// (Signal, or a plain scheduled item shown neutrally).
Color? colourFor(FeedItemKind kind, GatheringState state) {
  if (kind == FeedItemKind.signal) return null; // never a brand colour
  switch (state) {
    case GatheringState.live:
      return ZukaColors.liveCoral; // LIVE — reserved, nothing else
    case GatheringState.startingSoon:
      return ZukaColors.emberGold;
    case GatheringState.tonight:
      return ZukaColors.kampalaForest;
    case GatheringState.scheduled:
      return null;
  }
}

/// Map-pin colour (map lens, F013). Reuses the [colourFor] law so the map can
/// never invent a colour the feed wouldn't use, then resolves its two "no
/// information-colour" cases to concrete neutral ink for a dot that still has to
/// paint: a **Signal** pin is ghosted `ink3` (never a brand colour — the
/// provenance floor holds spatially), and a plain scheduled/free item is neutral
/// `ink4`. Coral stays reserved for LIVE, exactly as on the card.
Color mapPinColour(FeedItemKind kind, GatheringState state) {
  if (kind == FeedItemKind.signal) return ZukaColors.ink3; // ghosted, muted
  return colourFor(kind, state) ?? ZukaColors.ink4; // scheduled/free = neutral
}

/// Human label for a StatusPill.
String labelFor(GatheringState state) {
  switch (state) {
    case GatheringState.live:
      return 'LIVE';
    case GatheringState.startingSoon:
      return 'Starting soon';
    case GatheringState.tonight:
      return 'Tonight';
    case GatheringState.scheduled:
      return 'Scheduled';
  }
}

/// The one polymorphic card's data shape (§0 contract 1 / Shared Component
/// Library). EventCard is its `kind:gathering` render; SignalCard is its
/// `kind:signal, provenance:externalUnverified` render.
@immutable
class FeedItem {
  const FeedItem({
    required this.id,
    required this.kind,
    required this.provenance,
    required this.state,
    required this.title,
    this.venueName,
    this.startsAt,
    this.endsAt,
    this.distanceKm,
    this.minPriceUgx,
    this.medium = 'physical',
    this.signalSource,
    this.confidenceState,
    this.venueLat,
    this.venueLng,
  });

  final String id;
  final FeedItemKind kind;
  final FeedProvenance provenance;
  final GatheringState state;
  final String title;

  /// Real place name (enriched from the venue table). "Names real places" is
  /// part of ZUKA's voice — never an opaque id in the UI.
  final String? venueName;
  final DateTime? startsAt;
  final DateTime? endsAt;

  /// Present only for items from the nearby (ranked) query.
  final double? distanceKm;

  /// UGX minor units. null/0 => free entry.
  final int? minPriceUgx;
  final String medium; // physical | digital | hybrid

  // Signal-only (external-unverified). Words, never numbers.
  final String? signalSource;
  final String? confidenceState;

  /// Venue geo (map lens, F013 / S051). WGS-84. **Nullable and tolerant of
  /// absence everywhere** — S051's DB columns may not have landed yet, a venue
  /// may have no stored point, and digital gatherings never have one. Both must
  /// be non-null for the item to plot a pin.
  final double? venueLat;
  final double? venueLng;

  bool get isFree => minPriceUgx == null || minPriceUgx == 0;
  bool get isLive => state == GatheringState.live;

  /// Plots a map pin? Both coords present AND the gathering is physical. Digital
  /// gatherings (null geo by construction, but guarded here too) show only in
  /// the list — never a pin (design spec §3.2).
  bool get isPlottable =>
      venueLat != null &&
      venueLng != null &&
      medium != 'digital' &&
      kind != FeedItemKind.digital;
}

/// The in-memory feed items that plot a pin (map lens, F013). Pure so the
/// exclusion law (null-geo, digital) is unit-testable without a widget. When
/// [offline] (the snapshot is last-cached), **Signals are omitted** — a stale
/// unverified pin is too volatile to show over yesterday's tiles (spec STATES:
/// offline). Reads the SAME [snapshot] the feed already holds — no new fetch.
List<FeedItem> plottablePins(CityPulseSnapshot snapshot, {bool offline = false}) {
  return [
    for (final band in snapshot.bands)
      for (final item in band.items)
        if (item.isPlottable && !(offline && item.kind == FeedItemKind.signal))
          item,
  ];
}

enum BandLayout { rail, stack }

/// A band is declarative config (§0 contract 2): `{ id, title, layout, items }`.
/// At MVP the band list is a static client config; the seam is that it is DATA,
/// so bands can later be server-composed with no renderer rewrite.
@immutable
class Band {
  const Band({
    required this.id,
    required this.title,
    required this.layout,
    required this.items,
  });

  final String id;
  final String title;
  final BandLayout layout;
  final List<FeedItem> items;

  bool get isEmpty => items.isEmpty;
}

/// One immutable render of the whole feed. The screen renders exactly this.
@immutable
class CityPulseSnapshot {
  const CityPulseSnapshot({
    required this.bands,
    required this.liveCount,
    required this.totalCount,
    this.fromCache = false,
    this.nearestActivityHint,
  });

  final List<Band> bands;
  final int liveCount;
  final int totalCount;

  /// True when this is the last-good feed re-shown because the network is
  /// unreachable (the offline state's quiet ribbon keys off this).
  final bool fromCache;

  /// For the empty-relax state — a direction-giving line, never a blank screen.
  final String? nearestActivityHint;

  bool get isEmpty => totalCount == 0;

  /// City energy 0..1 — share of activity that is live-right-now. Drives the
  /// strip's gold→coral gradient ("as energy climbs").
  double get energy =>
      totalCount == 0 ? 0 : (liveCount / totalCount).clamp(0.0, 1.0);

  CityPulseSnapshot asCached() => CityPulseSnapshot(
        bands: bands,
        liveCount: liveCount,
        totalCount: totalCount,
        fromCache: true,
        nearestActivityHint: nearestActivityHint,
      );
}
