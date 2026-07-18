import 'dart:async';

import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';
import 'gathering_detail.dart';
import 'models.dart';

/// Client thresholds (§1.6 "client thresholds, tunable"). Not backend rules —
/// the backend returns time-ordered rows; the bucketing into Starting Soon vs
/// Tonight is a client presentation choice, tuned against real Kampala density.
const _startingSoonWindow = Duration(hours: 2);

/// "Tonight" = later today, extending to a 4am next-day cutoff (Kampala
/// nightlife runs past midnight). Tunable client threshold, kept here beside
/// [_startingSoonWindow] so both live in one place (§1.6 client thresholds).
const _tonightCutoff = Duration(days: 1, hours: 4);

// DEFERRED — post-review triage 2026-07-08 (do NOT re-open without the trigger).
// Full rationale: docs/superpowers/specs/2026-07-08-discovery-architecture-triage-design.md
//   1. Split this repo into FeedMapper/BandComposer/StateCalculator
//      → trigger: a 2nd feed surface (Nearby/Map, organiser tools) reuses
//        band composition or state derivation. (deriveGatheringState is already
//        static+pure — extract it first when the trigger fires.)
//   2. Introduce row DTOs (NearbyRow/FeedRow → FeedItem)
//      → trigger: backend field names churn, or a 2nd consumer needs the rows.
//        (_toItem is already the single chokepoint that touches raw rows.)
//   3. Move client thresholds to server/app config
//      → trigger: you want to tune density without shipping an app update.
//   4. Immutable controller state class (in discovery_providers.dart)
//      → trigger: controller gains pagination / filters / optimistic updates.
//   5. Abstract fixed location behind a LocationService
//      → trigger: the Nearby/Map screen + its geolocation ADR lands.
/// Turns the two real discovery RPCs into one [CityPulseSnapshot]. This is the
/// only place that knows the RPC row shapes and the band-composition rules — the
/// screen and widgets never see a raw row.
class DiscoveryRepository {
  DiscoveryRepository(this._rpc, this._supabase);

  final ZukaRpcClient _rpc;
  final SupabaseClient _supabase;

  Future<CityPulseSnapshot> loadCityPulse({
    required double lat,
    required double lng,
    int limit = 30,
    DateTime? nowOverride,
  }) async {
    final now = nowOverride ?? DateTime.now();

    // Both RPCs are anon-callable (zero-login) and already bounded server-side
    // (S014). They share no inputs, so fire them together — this halves the
    // network wait on the zero-login discovery path (a sacred MVP proof).
    //
    // `eagerError: true` is deliberate and load-bearing. Future.wait is
    // all-or-nothing under BOTH modes — it never returns partial data, so a
    // failure in either leg fails the whole load either way, and the same
    // ZukaRpcException propagates to CityPulseController's offline path
    // regardless. What eagerError changes is only WHEN it surfaces: with it,
    // the load fails the instant the FIRST leg errors; without it, Future.wait
    // waits for BOTH legs to settle. On a half-down backend (one RPC 500s in
    // ~ms while the other hangs to the 10s kDefaultRpcTimeout) the plain
    // default would delay the offline last-cached ribbon up to ~10s on the
    // 3G/2GB devices this is built for — a latency regression on the sacred
    // zero-login proof (RF004-F1). eagerError: true fast-fails it. (A trailing
    // leg that errors AFTER the wait already completed is consumed by
    // Future.wait's own error handler — it never reaches the Zone handler, so
    // it adds no Sentry noise; both facts are pinned by the offline-fast-fail
    // test in discovery_composition_test.dart.)
    final results = await Future.wait([
      _rpc.call(
        'discovery_feed_nearby',
        params: {'p_lat': lat, 'p_lng': lng, 'p_limit_n': limit},
      ),
      _rpc.call(
        'discovery_feed',
        params: {'p_limit_n': limit, 'p_offset_n': 0},
      ),
    ], eagerError: true);
    final nearbyRaw = results[0] as List<dynamic>;
    final feedRaw = results[1] as List<dynamic>;

    final nearby = nearbyRaw.cast<Map<String, dynamic>>();
    final feed = feedRaw.cast<Map<String, dynamic>>();

    // ── Venue name enrichment (one batched read, not N+1). "Names real places"
    // is ZUKA's voice — never an opaque id in the UI. Direct table read is a
    // data-layer concern (the RPC wrapper is for rpc() calls specifically).
    final venueIds = <String>{
      for (final r in [...nearby, ...feed])
        if (r['venue_id'] != null) r['venue_id'] as String,
    };
    final venueNames = await _venueNames(venueIds);

    // ── Compose bands in strict priority order, deduping by id so a gathering
    // that qualifies for several sections shows once, in its highest band.
    final placed = <String>{};
    final bands = <Band>[];

    // Only place an item into `placed` if it actually joins THIS band — a
    // predicate that rejects an item must not consume it, or later bands
    // (Nearby/Tonight) would be starved of rows they should show.
    List<FeedItem> take(
      Iterable<Map<String, dynamic>> rows, {
      String? section,
      required bool nearbyShape,
      bool Function(FeedItem)? where,
    }) {
      final out = <FeedItem>[];
      for (final r in rows) {
        if (section != null && r['section'] != section) continue;
        final id = r['id'] as String;
        if (placed.contains(id)) continue;
        final item = _toItem(r, venueNames, now, nearbyShape: nearbyShape);
        if (where != null && !where(item)) continue;
        placed.add(id);
        out.add(item);
      }
      return out;
    }

    void addBand(String id, String title, BandLayout layout, List<FeedItem> items) {
      if (items.isNotEmpty) bands.add(Band(id: id, title: title, layout: layout, items: items));
    }

    // Band priority (§1.6), highest first — the ONE place this order is stated:
    //   Live Now · Starting Soon · Nearby · Tonight · Digital · Signal(floor).
    // Order is enforced by the sequence of addBand calls below; dedup means an
    // item lands in its highest-priority band only.
    // 1 · Live Now (coral rail). Sourced from nearby's live_now section AND any
    // feed item that is LIVE (status='LIVE') but fell outside nearby's sections
    // (RF001-F2) — a live gathering present in the city-wide feed but beyond the
    // nearby cap/radius must never be placed in no band. Nearby items are taken
    // first so a gathering in both is deduped into its nearby (distance-bearing)
    // shape.
    final liveNow = [
      ...take(nearby, section: 'live_now', nearbyShape: true),
      ...take(feed,
          nearbyShape: false, where: (i) => i.state == GatheringState.live),
    ];
    addBand('live_now', 'Live Now', BandLayout.rail, liveNow);

    // 2 · Starting Soon (time-bucketed from discovery_feed).
    final startingSoon = take(feed,
        nearbyShape: false,
        where: (i) => i.state == GatheringState.startingSoon);
    addBand('starting_soon', 'Starting Soon', BandLayout.stack, startingSoon);

    // 3 · Nearby (ranked by proximity/score) — everything near not already
    // claimed by a higher-priority (Live / Starting Soon) band.
    final nearbyRanked = take(nearby, section: 'ranked', nearbyShape: true);
    addBand('nearby', 'Nearby', BandLayout.stack, nearbyRanked);

    // 4 · Tonight (later-today bucket) — feed items not yet placed. Per the
    // spec's priority order (Nearby above Tonight), a NEAR tonight item will
    // already have been claimed by Nearby; Tonight catches the rest.
    final tonight = take(feed,
        nearbyShape: false, where: (i) => i.state == GatheringState.tonight);
    addBand('tonight', 'Tonight', BandLayout.stack, tonight);

    // 5 · Digital (medium-only band).
    final digital = take(nearby, section: 'digital_only', nearbyShape: true);
    addBand('digital', 'Digital', BandLayout.stack, digital);

    // 6 · Signal band — ALWAYS floored beneath real Gatherings (§0 contract
    // 3/5). Empty at MVP: Signal ingestion is NOT-YET (needs the ingestion
    // engine, CONCEPT_Signal_Gatherings). The seam is reserved, not built —
    // when ingestion lands, its items append here, below everything real.

    final liveCount = liveNow.length;
    final total = placed.length;

    return CityPulseSnapshot(
      bands: bands,
      liveCount: liveCount,
      totalCount: total,
      nearestActivityHint: total == 0
          ? 'Nothing live near you right now — try widening to all of Kampala.'
          : null,
    );
  }

  /// Loads one gathering's full detail (F007) — the reader behind every feed
  /// tap. Anon-callable (zero-login, Proof #2) and bounded server-side (≤8
  /// cheapest non-vendor tiers, RS029). Goes through the same [ZukaRpcClient]
  /// wrapper and 10s timeout the feed uses, so its offline/slow posture and
  /// error language are identical (no new error path invented).
  ///
  /// Returns null when the RPC yields zero rows — a DRAFT/non-discoverable or
  /// stale id (RS029-F2 floor). That is the screen's not-found state, NOT an
  /// error: a network/timeout failure still throws [ZukaRpcException] upward.
  Future<GatheringDetail?> gatheringDetail(String gatheringId) async {
    final raw = await _rpc.call(
      'gathering_detail',
      params: {'p_gathering_id': gatheringId},
    );
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return GatheringDetail.fromRows(rows);
  }

  /// Venue-name enrichment is DECORATION, not the feed itself. RF001-F1: a
  /// failure here (slow/dropped network, a wedged gateway, an RLS surprise) must
  /// NEVER blank City Pulse — the feed's own RPCs already own the offline state.
  /// So this degrades soft: bounded by the same 10s ceiling as the RPC wrapper,
  /// and on ANY failure it returns an empty map (cards fall back to no venue
  /// name / their 'Kampala' default) instead of throwing up the whole feed.
  Future<Map<String, String>> _venueNames(Set<String> ids) async {
    if (ids.isEmpty) return const {};
    try {
      final rows = await _supabase
          .from('venue')
          .select('id,name') // no space — PostgREST 400s on a space in the list
          .inFilter('id', ids.toList())
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
      return {
        for (final r in (rows as List).cast<Map<String, dynamic>>())
          r['id'] as String: (r['name'] as String?) ?? 'Kampala',
      };
    } catch (e, st) {
      // Soft-degrade. Breadcrumb so a chronically-failing venue read is still
      // visible in Sentry, but the feed renders regardless.
      Sentry.addBreadcrumb(Breadcrumb(
        level: SentryLevel.warning,
        category: 'discovery',
        message: 'venue-name enrichment failed; rendering feed without names',
        data: {'error': e.toString()},
      ));
      unawaited(Sentry.captureException(e, stackTrace: st));
      return const {};
    }
  }

  FeedItem _toItem(
    Map<String, dynamic> r,
    Map<String, String> venueNames,
    DateTime now, {
    required bool nearbyShape,
  }) {
    final startsAt = _parse(r['starts_at']);
    final endsAt = _parse(r['ends_at']);
    final status = (r['status'] as String?) ?? '';
    final isLive = nearbyShape && (r['is_live'] as bool? ?? false);
    final medium = (r['gathering_medium'] as String?) ?? 'physical';
    final venueId = r['venue_id'] as String?;

    final kind = medium == 'digital' ? FeedItemKind.digital : FeedItemKind.gathering;

    return FeedItem(
      id: r['id'] as String,
      kind: kind,
      provenance: FeedProvenance.organiserVerified,
      state: deriveGatheringState(status, startsAt, isLive, now),
      title: (r['title'] as String?) ?? 'Untitled',
      venueName: venueId == null ? null : venueNames[venueId],
      startsAt: startsAt,
      endsAt: endsAt,
      distanceKm: (r['distance_km'] as num?)?.toDouble(),
      minPriceUgx: (r['min_price_ugx'] as num?)?.toInt(),
      medium: medium,
      // Map-lens geo (S051): both feed RPCs emit nullable venue_lat/venue_lng
      // via ST_Y/ST_X. Tolerant of ABSENT keys too (older backend that predates
      // S051 simply has no key → null), so this is safe before S051 lands.
      venueLat: (r['venue_lat'] as num?)?.toDouble(),
      venueLng: (r['venue_lng'] as num?)?.toDouble(),
    );
  }

  /// `static` + pure so the temporal bucketing is unit-testable directly.
  static GatheringState deriveGatheringState(
    String status,
    DateTime? startsAt,
    bool isLive,
    DateTime now,
  ) {
    if (isLive || status == 'LIVE') return GatheringState.live;
    if (startsAt == null) return GatheringState.scheduled;
    final local = startsAt.toLocal();
    final delta = local.difference(now);
    if (!delta.isNegative && delta <= _startingSoonWindow) {
      return GatheringState.startingSoon;
    }
    if (_isTonight(local, now)) return GatheringState.tonight;
    return GatheringState.scheduled;
  }

  /// "Tonight" = later today, up to a 4am next-day cutoff (nightlife runs past
  /// midnight). Tunable client threshold.
  static bool _isTonight(DateTime startsLocal, DateTime now) {
    if (startsLocal.isBefore(now)) return false;
    final cutoff = DateTime(now.year, now.month, now.day).add(_tonightCutoff);
    return startsLocal.isBefore(cutoff);
  }

  DateTime? _parse(dynamic v) =>
      v == null ? null : DateTime.tryParse(v as String);
}
