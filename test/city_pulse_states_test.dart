import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/discovery/city_pulse_screen.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/discovery/widgets/feed_skeleton.dart';

/// Fake controller: overrides only `build()`, so the screen renders whatever
/// AsyncValue we choose — no backend, no repo. This exercises the REAL screen +
/// providers over each of the five §1 STATES.
class _FakeController extends CityPulseController {
  _FakeController(this._build);
  final Future<CityPulseSnapshot> Function() _build;
  @override
  Future<CityPulseSnapshot> build() => _build();
}

class _LowDataOn extends LowDataMode {
  @override
  bool build() => true;
}

FeedItem _live() => const FeedItem(
      id: '1',
      kind: FeedItemKind.gathering,
      provenance: FeedProvenance.organiserVerified,
      state: GatheringState.live,
      title: 'Nyege Warmup Set',
      venueName: 'Guvnor Kampala',
      minPriceUgx: 30000,
      distanceKm: 1.2,
    );

CityPulseSnapshot _populated({bool fromCache = false}) => CityPulseSnapshot(
      bands: [
        Band(id: 'live_now', title: 'Live Now', layout: BandLayout.rail, items: [_live()]),
        Band(id: 'nearby', title: 'Nearby', layout: BandLayout.stack, items: [
          const FeedItem(
            id: '2',
            kind: FeedItemKind.gathering,
            provenance: FeedProvenance.organiserVerified,
            state: GatheringState.scheduled,
            title: 'Kampala Art Walk',
            venueName: 'Design Hub',
          ),
        ]),
      ],
      liveCount: 1,
      totalCount: 2,
      fromCache: fromCache,
    );

Future<void> _pump(
  WidgetTester tester, {
  required Future<CityPulseSnapshot> Function() build,
  bool lowData = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        cityPulseControllerProvider.overrideWith(() => _FakeController(build)),
        if (lowData) lowDataModeProvider.overrideWith(_LowDataOn.new),
      ],
      child: const MaterialApp(home: CityPulseScreen()),
    ),
  );
  // Never pumpAndSettle — the live pulse + skeleton shimmer animate forever.
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('STATE loading → skeleton, never a spinner', (t) async {
    final never = Completer<CityPulseSnapshot>();
    await _pump(t, build: () => never.future);
    expect(find.byType(FeedSkeleton), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('STATE default → populated bands, LIVE pill, real venue name',
      (t) async {
    await _pump(t, build: () async => _populated());
    expect(find.text('Live Now'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget); // the coral status pill label
    expect(find.text('Nyege Warmup Set'), findsOneWidget);
    expect(find.textContaining('Guvnor Kampala'), findsWidgets); // names real places
    expect(find.textContaining('live in Kampala'), findsOneWidget); // strip
  });

  testWidgets('STATE empty → relax line, never blank', (t) async {
    await _pump(
      t,
      build: () async => const CityPulseSnapshot(
        bands: [],
        liveCount: 0,
        totalCount: 0,
        nearestActivityHint: 'Nothing live near you right now — try widening.',
      ),
    );
    expect(find.textContaining('try widening'), findsOneWidget);
  });

  testWidgets('STATE offline cold (no cache) → honest "can\'t reach", Retry',
      (t) async {
    await _pump(
      t,
      build: () async => throw const ZukaRpcException(
        userMessage: 'offline',
        isNetwork: true,
      ),
    );
    expect(find.textContaining("Can't reach"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('STATE offline with cache → quiet ribbon over last view',
      (t) async {
    await _pump(t, build: () async => _populated(fromCache: true));
    expect(find.textContaining('Showing your last view'), findsOneWidget);
    expect(find.text('Nyege Warmup Set'), findsOneWidget); // last view still shown
  });

  testWidgets('STATE low-data → energy bar suppressed, feed still renders',
      (t) async {
    await _pump(t, build: () async => _populated(), lowData: true);
    expect(find.byKey(const Key('cityPulseEnergyBar')), findsNothing);
    expect(find.text('Nyege Warmup Set'), findsOneWidget);
  });

  testWidgets('Lens tap narrows the feed in place (Live keeps only live)',
      (t) async {
    await _pump(t, build: () async => _populated());
    expect(find.text('Nyege Warmup Set'), findsOneWidget);
    expect(find.text('Kampala Art Walk'), findsOneWidget);
    // 'Live' is the lens segment (unique — the band header is 'Live Now', the
    // pill is 'LIVE').
    await t.tap(find.text('Live'));
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Kampala Art Walk'), findsNothing); // scheduled hidden
    expect(find.text('Nyege Warmup Set'), findsOneWidget); // live kept
  });
}
