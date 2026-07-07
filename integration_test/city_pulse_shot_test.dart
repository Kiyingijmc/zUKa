import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:zuka/core/motion.dart';
import 'package:zuka/features/discovery/city_pulse_screen.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/models.dart';

/// Captures the City Pulse render to docs/sessions/artifacts/F001_city_pulse.png
/// on a REAL device (run with: flutter test integration_test/city_pulse_shot_test.dart -d linux).
/// Unlike headless flutter_test, a real device has a rasterizer, so
/// RenderRepaintBoundary.toImage() works. Data is representative of (mirrors)
/// the real local seed — the realness of the data itself is proven separately
/// by test/live_zero_login_test.dart.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('render City Pulse → PNG artifact', (tester) async {
    zukaReduceMotion = true; // static frame, no pending timers
    await _loadFonts();
    tester.view.physicalSize = const Size(1080, 2280);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cityPulseControllerProvider.overrideWith(() => _Fake(_representative())),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(key: key, child: const CityPulseScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Live Now'), findsOneWidget);
    expect(find.text('LIVE'), findsWidgets); // coral pills

    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final out =
        File('docs/sessions/artifacts/F001_city_pulse_representative.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(png!.buffer.asUint8List());
    // ignore: avoid_print
    print('WROTE ${out.absolute.path} (${out.lengthSync()} bytes)');
    expect(out.existsSync(), isTrue);
  });
}

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final p in paths) {
      loader.addFont(File(p).readAsBytes().then((b) => b.buffer.asByteData()));
    }
    await loader.load();
  }

  await load('SpaceGrotesk', ['fonts/SpaceGrotesk-VariableFont_wght.ttf']);
  await load('Inter', ['fonts/Inter-VariableFont.ttf']);
  await load('SpaceMono', ['fonts/SpaceMono-Regular.ttf', 'fonts/SpaceMono-Bold.ttf']);
}

class _Fake extends CityPulseController {
  _Fake(this._snap);
  final CityPulseSnapshot _snap;
  @override
  Future<CityPulseSnapshot> build() async => _snap;
}

FeedItem _i(
  String id,
  String title,
  GatheringState state, {
  String? venue,
  int? price,
  double? dist,
  FeedItemKind kind = FeedItemKind.gathering,
}) =>
    FeedItem(
      id: id,
      kind: kind,
      provenance: FeedProvenance.organiserVerified,
      state: state,
      title: title,
      venueName: venue,
      minPriceUgx: price,
      distanceKm: dist,
      startsAt: DateTime.now().add(const Duration(hours: 1)),
    );

CityPulseSnapshot _representative() => CityPulseSnapshot(
      liveCount: 4,
      totalCount: 9,
      bands: [
        Band(id: 'live_now', title: 'Live Now', layout: BandLayout.rail, items: [
          _i('1', 'Nyege Warmup Set', GatheringState.live, venue: 'Guvnor Kampala', price: 30000, dist: 0.4),
          _i('2', 'Comedy Store Live', GatheringState.live, venue: 'Cayenne Bar', price: 20000, dist: 1.3),
          _i('3', 'Producers Livestream', GatheringState.live, kind: FeedItemKind.digital),
          _i('4', 'Open Mic — Kamwokya', GatheringState.live, venue: 'Alliance Française', dist: 0.9),
        ]),
        Band(id: 'starting_soon', title: 'Starting Soon', layout: BandLayout.stack, items: [
          _i('5', 'Founders Meetup', GatheringState.startingSoon, venue: 'Design Hub', price: 15000, dist: 1.1),
          _i('6', 'Ekyoto Theatre', GatheringState.startingSoon, venue: 'National Theatre', price: 25000, dist: 2.4),
        ]),
        Band(id: 'nearby', title: 'Nearby', layout: BandLayout.stack, items: [
          _i('7', 'Amapiano All Night', GatheringState.scheduled, venue: 'Guvnor Kampala', price: 40000, dist: 0.4),
          _i('8', 'Kampala Art Walk', GatheringState.scheduled, venue: 'Design Hub', dist: 1.1),
          _i('9', 'Afrobeat Saturdays', GatheringState.scheduled, venue: 'Cayenne Bar', price: 20000, dist: 1.3),
        ]),
      ],
    );
