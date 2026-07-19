// Repository-level composition test — the biggest previously-untested surface
// (dedup-by-id, section routing, band priority order, totalCount). Feeds canned
// RPC rows through the REAL DiscoveryRepository.loadCityPulse and asserts the
// bands. Venue ids are null so no venue enrichment network call happens.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/discovery/discovery_repository.dart';
import 'package:zuka/features/discovery/models.dart';

void main() {
  final now = DateTime(2026, 7, 6, 19, 0);
  String iso(Duration d) => now.add(d).toUtc().toIso8601String();

  Map<String, dynamic> nearby(
    String id,
    String section, {
    required bool isLive,
    required String status,
    required Duration starts,
    String medium = 'physical',
    double distance = 1.0,
  }) =>
      {
        'id': id,
        'title': 'G-$id',
        'gathering_types': ['music'],
        'gathering_medium': medium,
        'starts_at': iso(starts),
        'ends_at': iso(starts + const Duration(hours: 3)),
        'status': status,
        'venue_id': null,
        'max_capacity': 100,
        'min_price_ugx': null,
        'is_live': isLive,
        'distance_km': distance,
        'score': 1.0,
        'section': section,
      };

  Map<String, dynamic> feed(String id, String status, Duration starts) => {
        'id': id,
        'title': 'G-$id',
        'gathering_types': ['music'],
        'gathering_medium': 'physical',
        'starts_at': iso(starts),
        'ends_at': iso(starts + const Duration(hours: 3)),
        'status': status,
        'venue_id': null,
        'max_capacity': 100,
        'min_price_ugx': null,
      };

  test('bands compose in priority order, each gathering shown once', () async {
    final canned = {
      'discovery_feed_nearby': [
        nearby('A', 'live_now', isLive: true, status: 'LIVE', starts: const Duration(minutes: -30)),
        nearby('A', 'ranked', isLive: false, status: 'LIVE', starts: const Duration(minutes: -30)),
        nearby('B', 'ranked', isLive: false, status: 'PUBLISHED', starts: const Duration(hours: 5)),
        nearby('C', 'digital_only', isLive: true, status: 'LIVE', starts: const Duration(minutes: -10), medium: 'digital'),
      ],
      'discovery_feed': [
        feed('D', 'PUBLISHED', const Duration(minutes: 45)), // startingSoon
        feed('B', 'PUBLISHED', const Duration(hours: 5)), // tonight (dup of B)
        feed('A', 'LIVE', const Duration(minutes: -30)), // dup of A
      ],
    };

    final repo = DiscoveryRepository(
      _CannedRpc(canned),
      SupabaseClient('http://localhost', 'k'),
    );
    final snap = await repo.loadCityPulse(lat: 0, lng: 0, nowOverride: now);

    // Priority order; Tonight is empty (B was claimed by Nearby, which
    // outranks Tonight per §1.6) so it is omitted.
    expect(snap.bands.map((b) => b.title),
        ['Live Now', 'Starting Soon', 'Nearby', 'Digital']);

    // Dedup: every id appears exactly once across all bands.
    final ids = [for (final b in snap.bands) ...b.items.map((i) => i.id)];
    expect(ids.toSet().length, ids.length, reason: 'no gathering shown twice');
    expect(ids.toSet(), {'A', 'B', 'C', 'D'});

    expect(snap.bands.first.items.single.id, 'A'); // Live Now = the live item
    expect(snap.bands.first.layout, BandLayout.rail);
    // B (a "tonight" gathering) surfaces under Nearby, not Tonight — documents
    // the Nearby-before-Tonight priority.
    final nearbyBand = snap.bands.firstWhere((b) => b.title == 'Nearby');
    expect(nearbyBand.items.single.id, 'B');

    expect(snap.totalCount, 4);
    expect(snap.liveCount, 1);
  });

  test('a LIVE gathering present only in discovery_feed folds into Live Now '
      '(RF001-F2 — never placed in no band)', () async {
    final canned = {
      'discovery_feed_nearby': [
        nearby('A', 'live_now',
            isLive: true, status: 'LIVE', starts: const Duration(minutes: -30)),
      ],
      'discovery_feed': [
        feed('A', 'LIVE', const Duration(minutes: -30)), // dup of nearby A
        feed('E', 'LIVE', const Duration(minutes: -20)), // LIVE, feed-only, beyond nearby
      ],
    };

    final repo = DiscoveryRepository(
      _CannedRpc(canned),
      SupabaseClient('http://localhost', 'k'),
    );
    final snap = await repo.loadCityPulse(lat: 0, lng: 0, nowOverride: now);

    final live = snap.bands.firstWhere((b) => b.title == 'Live Now');
    expect(live.items.map((i) => i.id).toSet(), {'A', 'E'},
        reason: 'a feed-only LIVE gathering must fold into Live Now, not vanish');
    expect(snap.liveCount, 2);
    // E appears exactly once, and only in Live Now.
    final allIds = [for (final b in snap.bands) ...b.items.map((i) => i.id)];
    expect(allIds.where((id) => id == 'E').length, 1);
  });

  test('an item rejected by Starting Soon is not consumed — Tonight still gets it',
      () async {
    // One feed-only gathering, +6h from now (01:00 next day): outside the 2h
    // Starting Soon window, inside the Tonight cutoff. If the Starting Soon
    // `take` wrongly marked it `placed` on rejection, Tonight would be empty.
    final canned = {
      'discovery_feed_nearby': <Map<String, dynamic>>[],
      'discovery_feed': [feed('T', 'PUBLISHED', const Duration(hours: 6))],
    };

    final repo = DiscoveryRepository(
      _CannedRpc(canned),
      SupabaseClient('http://localhost', 'k'),
    );
    final snap = await repo.loadCityPulse(lat: 0, lng: 0, nowOverride: now);

    expect(snap.bands.map((b) => b.title), ['Tonight']);
    expect(snap.bands.single.items.single.id, 'T');
    expect(snap.totalCount, 1);
  });

  // RF004-H / RF004-F1 — the highest-leverage missing test: it pins the exact
  // invariant `eagerError: true` exists for. A half-down backend where
  // discovery_feed_nearby fails fast while discovery_feed hangs to its 10s
  // timeout must surface the offline path the INSTANT the fast leg errors —
  // not wait ~10s for the slow leg. TEETH: revert `eagerError: true` in
  // discovery_repository.dart and Future.wait waits for BOTH legs; the slow
  // leg (a Completer left pending) never settles, the 2s bound below fires a
  // TimeoutException, and `throwsA(isA<ZukaRpcException>())` reddens.
  test('offline path fast-fails the instant one leg errors, without waiting on '
      'the slow leg (RF004-F1 eagerError)', () async {
    final slowLeg = Completer<dynamic>(); // the leg that hangs to the timeout
    final repo = DiscoveryRepository(
      _ControlledRpc(
        onNearby: () => Future<dynamic>.error(
          const ZukaRpcException(
            userMessage: "You're offline — showing what we can.",
            isNetwork: true,
          ),
        ),
        onFeed: () => slowLeg.future,
      ),
      SupabaseClient('http://localhost', 'k'),
    );

    // With the fix, this throws at microtask time — far under the 2s bound.
    await expectLater(
      repo
          .loadCityPulse(lat: 0, lng: 0, nowOverride: DateTime(2026, 7, 6, 19, 0))
          .timeout(const Duration(seconds: 2)),
      throwsA(isA<ZukaRpcException>()
          .having((e) => e.isNetwork, 'isNetwork', isTrue)),
    );

    // RF004-F1 "watch" note (deliverable 4): a TRAILING leg that errors AFTER
    // the wait already completed is consumed by Future.wait's own onError
    // handler — it never reaches the current Zone's error handler. If it did,
    // flutter_test would fail this test on the unhandled async error below.
    slowLeg.completeError(
      const ZukaRpcException(userMessage: 'late failure', isNetwork: true),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
  });
}

class _CannedRpc extends ZukaRpcClient {
  _CannedRpc(this.byFn) : super(SupabaseClient('http://localhost', 'k'));
  final Map<String, List<Map<String, dynamic>>> byFn;

  @override
  Future<dynamic> call(String fn,
          {Map<String, dynamic>? params,
          bool allowCache = false,
          Duration? timeout}) async =>
      byFn[fn] ?? const [];
}

// Dispatches each discovery RPC to a caller-supplied Future factory, so a test
// can make one leg fail fast and the other hang. NOT `async` — it returns the
// factory's future verbatim so a pending Completer stays genuinely pending.
class _ControlledRpc extends ZukaRpcClient {
  _ControlledRpc({required this.onNearby, required this.onFeed})
      : super(SupabaseClient('http://localhost', 'k'));
  final Future<dynamic> Function() onNearby;
  final Future<dynamic> Function() onFeed;

  @override
  Future<dynamic> call(String fn,
      {Map<String, dynamic>? params,
      bool allowCache = false,
      Duration? timeout}) {
    switch (fn) {
      case 'discovery_feed_nearby':
        return onNearby();
      case 'discovery_feed':
        return onFeed();
      default:
        return Future<dynamic>.value(const <dynamic>[]);
    }
  }
}
