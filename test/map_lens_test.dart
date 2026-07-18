import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/theme/zuka_colors.dart';
import 'package:zuka/features/discovery/city_pulse_screen.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/models.dart';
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
}) =>
    FeedItem(
      id: id,
      kind: kind,
      provenance: kind == FeedItemKind.signal
          ? FeedProvenance.externalUnverified
          : FeedProvenance.organiserVerified,
      state: state,
      title: 'Item $id',
      venueName: 'Venue $id',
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

    // Toggle back → canvas gone (tiles dispose with it).
    await t.tap(find.text('Map'));
    await t.pump(const Duration(milliseconds: 250));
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
}
