
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/theme/zuka_colors.dart';
import 'package:zuka/features/discovery/city_pulse_screen.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/discovery_repository.dart';
import 'package:zuka/features/discovery/map/map_cluster.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/discovery/widgets/feed_item.dart';
import 'package:zuka/features/discovery/widgets/map_attribution.dart';
import 'package:zuka/features/discovery/widgets/map_lens.dart';

// ── Fixtures ────────────────────────────────────────────────────────────────

FeedItem _item({
  required String id,
  required FeedItemKind kind,
  required GatheringState state,
  double? lat = 0.3163,
  double? lng = 32.5822,
  String medium = 'physical',
  int? minPriceUgx,
  String? venueName,
}) =>
    FeedItem(
      id: id,
      kind: kind,
      provenance: kind == FeedItemKind.signal
          ? FeedProvenance.externalUnverified
          : FeedProvenance.organiserVerified,
      state: state,
      title: 'Item $id',
      venueName: venueName ?? 'Venue $id',
      venueLat: lat,
      venueLng: lng,
      medium: medium,
      minPriceUgx: minPriceUgx,
    );

CityPulseSnapshot _snap(List<FeedItem> items, {bool fromCache = false}) =>
    CityPulseSnapshot(
      bands: [
        Band(id: 'b', title: 'Band', layout: BandLayout.stack, items: items),
      ],
      liveCount: items.where((i) => i.isLive).length,
      totalCount: items.length,
      fromCache: fromCache,
    );

// ── Fake controller (renders the real screen over chosen data) ───────────────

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

/// Records the origin each [loadCityPulse] was asked to query from — the teeth
/// for "the feed loads FROM [feedOriginProvider]". Same lazy-collaborator
/// construction as rpc_and_state_test's _FakeRepo (no network is touched).
class _RecordingRepo extends DiscoveryRepository {
  _RecordingRepo()
      : super(
          ZukaRpcClient(SupabaseClient('http://localhost', 'test-anon-key')),
          SupabaseClient('http://localhost', 'test-anon-key'),
        );

  double? lastLat;
  double? lastLng;

  @override
  Future<CityPulseSnapshot> loadCityPulse({
    required double lat,
    required double lng,
    int limit = 30,
    DateTime? nowOverride,
  }) async {
    lastLat = lat;
    lastLng = lng;
    return const CityPulseSnapshot(bands: [], liveCount: 0, totalCount: 0);
  }
}

Future<void> _pumpScreen(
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
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  // ── Pin colour law (DoD: pin colour-law mapping) ───────────────────────────
  group('mapPinColour — the colour law holds spatially', () {
    test('LIVE is coral, reserved', () {
      expect(mapPinColour(FeedItemKind.gathering, GatheringState.live),
          ZukaColors.liveCoral);
    });
    test('Starting soon is ember gold', () {
      expect(mapPinColour(FeedItemKind.gathering, GatheringState.startingSoon),
          ZukaColors.emberGold);
    });
    test('Tonight is kampala forest', () {
      expect(mapPinColour(FeedItemKind.gathering, GatheringState.tonight),
          ZukaColors.kampalaForest);
    });
    test('Scheduled/free is neutral ink4, never a brand colour', () {
      expect(mapPinColour(FeedItemKind.gathering, GatheringState.scheduled),
          ZukaColors.ink4);
    });
    test('Signal is ghosted ink3, never a brand colour', () {
      // Even a "live" signal must never wear coral — provenance floor.
      expect(mapPinColour(FeedItemKind.signal, GatheringState.live),
          ZukaColors.ink3);
      expect(mapPinColour(FeedItemKind.signal, GatheringState.scheduled),
          ZukaColors.ink3);
    });
  });

  // ── Plottable exclusion (DoD: null-geo / digital exclusion) ────────────────
  group('plottablePins — exclusion law', () {
    test('items with both coords and physical medium plot', () {
      final pins = plottablePins(_snap([
        _item(id: '1', kind: FeedItemKind.gathering, state: GatheringState.live),
      ]));
      expect(pins.map((e) => e.id), ['1']);
    });

    test('null lat OR null lng → no pin', () {
      final pins = plottablePins(_snap([
        _item(
            id: 'nolat',
            kind: FeedItemKind.gathering,
            state: GatheringState.scheduled,
            lat: null),
        _item(
            id: 'nolng',
            kind: FeedItemKind.gathering,
            state: GatheringState.scheduled,
            lng: null),
        _item(
            id: 'ok', kind: FeedItemKind.gathering, state: GatheringState.live),
      ]));
      expect(pins.map((e) => e.id), ['ok']);
    });

    test('digital medium / digital kind → no pin even with coords', () {
      final pins = plottablePins(_snap([
        _item(
            id: 'digmedium',
            kind: FeedItemKind.gathering,
            state: GatheringState.live,
            medium: 'digital'),
        _item(
            id: 'digkind',
            kind: FeedItemKind.digital,
            state: GatheringState.live,
            medium: 'physical'),
        _item(
            id: 'ok', kind: FeedItemKind.gathering, state: GatheringState.live),
      ]));
      expect(pins.map((e) => e.id), ['ok']);
    });

    test('offline snapshot omits Signal pins (too volatile stale)', () {
      final items = [
        _item(id: 'real', kind: FeedItemKind.gathering, state: GatheringState.live),
        _item(id: 'sig', kind: FeedItemKind.signal, state: GatheringState.scheduled),
      ];
      // Live snapshot: both plot (signal is plottable when geo present).
      expect(plottablePins(_snap(items)).map((e) => e.id), ['real', 'sig']);
      // Offline (cached): the signal is dropped.
      expect(
        plottablePins(_snap(items, fromCache: true), offline: true)
            .map((e) => e.id),
        ['real'],
      );
    });
  });

  // ── State selection (DoD: offline/low-data state selection) ────────────────
  group('selectMapLensView — the five-state decision', () {
    test('low-data → list fallback (tiles off) regardless of data', () {
      expect(
        selectMapLensView(
            lowData: true,
            isLoading: false,
            hasError: false,
            hasData: true,
            fromCache: false),
        MapLensView.listFallback,
      );
    });
    test('error with no data → list fallback (Mapbox/net down)', () {
      expect(
        selectMapLensView(
            lowData: false,
            isLoading: false,
            hasError: true,
            hasData: false,
            fromCache: false),
        MapLensView.listFallback,
      );
    });
    test('loading with no data → skeleton', () {
      expect(
        selectMapLensView(
            lowData: false,
            isLoading: true,
            hasError: false,
            hasData: false,
            fromCache: false),
        MapLensView.skeleton,
      );
    });
    test('cached data → offline map (last-cached pins)', () {
      expect(
        selectMapLensView(
            lowData: false,
            isLoading: false,
            hasError: false,
            hasData: true,
            fromCache: true),
        MapLensView.offlineMap,
      );
    });
    test('fresh data → live map', () {
      expect(
        selectMapLensView(
            lowData: false,
            isLoading: false,
            hasError: false,
            hasData: true,
            fromCache: false),
        MapLensView.liveMap,
      );
    });
  });

  // ── Feed origin follows a granted location (spec §3.3) ─────────────────────
  group('feedOriginProvider — the feed loads FROM the origin', () {
    test('defaults to the fixed Kampala centre (zero-permission posture)', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final origin = container.read(feedOriginProvider);
      expect(origin.lat, kampalaCentreLat);
      expect(origin.lng, kampalaCentreLng);
    });

    test('useDeviceLocation re-runs the feed load from the device position',
        () async {
      final repo = _RecordingRepo();
      final container = ProviderContainer(
        overrides: [discoveryRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      // First load queries from the zero-permission default.
      await container.read(cityPulseControllerProvider.future);
      expect(repo.lastLat, kampalaCentreLat);
      expect(repo.lastLng, kampalaCentreLng);

      // A granted "Use my location" moves the origin → the controller
      // re-fetches FROM that point (not the hardcoded centre — teeth against
      // reverting _load to the constants).
      container
          .read(feedOriginProvider.notifier)
          .useDeviceLocation(0.35, 32.60);
      await container.read(cityPulseControllerProvider.future);
      expect(repo.lastLat, 0.35);
      expect(repo.lastLng, 32.60);
    });
  });

  // ── Toggle survival + canvas swap (DoD) ────────────────────────────────────
  testWidgets('Map toggle swaps to the canvas in place; survives a lens switch',
      (t) async {
    await _pumpScreen(t, build: () async {
      return _snap([
        _item(id: '1', kind: FeedItemKind.gathering, state: GatheringState.live),
      ]);
    });

    // Off by default → no map canvas, feed is showing.
    expect(find.byType(MapLensCanvas), findsNothing);

    // Engage the Map lens → canvas appears (same screen, no route push).
    await t.tap(find.text('Map'));
    await t.pump(const Duration(milliseconds: 250));
    expect(find.byType(MapLensCanvas), findsOneWidget);

    // Switch the segmented lens while the map is engaged → still engaged.
    await t.tap(find.text('Live'));
    await t.pump(const Duration(milliseconds: 250));
    expect(find.byType(MapLensCanvas), findsOneWidget);

    // Toggle back → canvas gone (tiles dispose with it). The swap is a T1
    // AnimatedSwitcher fade (200ms standard): the first pump starts the exit
    // animation with the outgoing canvas still mounted, the second runs it to
    // completion, and the third rebuilds the switcher without the child.
    await t.tap(find.text('Map'));
    await t.pump(const Duration(milliseconds: 250));
    await t.pump(const Duration(milliseconds: 250));
    await t.pump();
    expect(find.byType(MapLensCanvas), findsNothing);
  });

  testWidgets('Low-data → map shows the list fallback, no tiles', (t) async {
    await _pumpScreen(
      t,
      lowData: true,
      build: () async => _snap([
        _item(id: '1', kind: FeedItemKind.gathering, state: GatheringState.live),
      ]),
    );

    await t.tap(find.text('Map'));
    await t.pump(const Duration(milliseconds: 250));

    // The map is engaged, but low-data renders the list fallback (tiles off).
    expect(find.byType(MapLensCanvas), findsOneWidget);
    expect(find.text('Map is off to save data'), findsOneWidget);
    expect(find.byType(FlutterMap), findsNothing); // no tile canvas
    expect(find.text('Item 1'), findsWidgets); // the list still shows the item
  });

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

  group('venue sheet', () {
    testWidgets('a 5-gathering venue lists all five cards', (t) async {
      // The default 800x600 test surface only lays out enough of the lazy
      // ListView to build 4 of the 5 cards — a test-harness ceiling, not the
      // widget under-serving. Give it room so all 5 are actually built and
      // findable, or this test can't tell "sheet built 4/5" apart from
      // "surface too short to show the 5th" — and the latter is exactly the
      // on-device defect (1-of-5 reachable) this task exists to catch.
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.binding.setSurfaceSize(const Size(400, 2000));

      final cluster = clusterByVenue([
        for (var i = 0; i < 5; i++)
          _item(
              id: 'g$i',
              kind: FeedItemKind.gathering,
              state: GatheringState.scheduled,
              venueName: 'Cayenne Kampala'),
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

      // Structural guard (Mapbox ToS): the map body must actually MOUNT the
      // attribution inside its own Stack, not merely render correctly next
      // to a standalone one elsewhere. Delete the `Positioned(... child:
      // const MapAttribution())` from `_MapBody`'s Stack and this must fail.
      expect(find.byType(MapAttribution), findsOneWidget);
    });

    testWidgets(
        'tapping a multi-gathering pin fires onPinTap with that cluster',
        (t) async {
      // The seam between clustering and the venue sheet: MapBodyHarness used
      // to hardcode onPinTap as a no-op, so the wiring from a tapped MapPin
      // to the sheet trigger was untestable. This drives the real onTap
      // path through MapPin → _MapBody → the harness's callback.
      final clusters = clusterByVenue([
        for (var i = 0; i < 5; i++)
          _item(id: 'g$i', kind: FeedItemKind.gathering, state: GatheringState.scheduled),
      ]);
      expect(clusters, hasLength(1));

      MapCluster? tapped;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MapBodyHarness(
            clusters: clusters,
            onPinTap: (c) => tapped = c,
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 100));

      await t.tap(find.byType(MapPin));
      await t.pump();

      expect(tapped, isNotNull);
      expect(tapped!.count, 5);
    });
  });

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
}
