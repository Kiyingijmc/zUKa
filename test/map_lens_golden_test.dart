import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/motion.dart';
import 'package:zuka/core/theme/zuka_colors.dart';
import 'package:zuka/features/discovery/map/map_cluster.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/discovery/widgets/feed_item.dart';
import 'package:zuka/features/discovery/widgets/map_lens.dart';

// Golden baselines for the map lens (DoD: goldens cover the pin set + the pin
// bottom sheet). Deterministic surfaces only — the live tile canvas is NOT
// goldened (network tiles are non-deterministic); we golden the pin widgets and
// the sheet card, which fully carry the visual contract (colour law + card).
//
// SKIPPED pending baseline generation. Headless `flutter test` is
// permission-gated on the F013 build host, so the `.png` baselines are generated
// at the review/CI gate with `flutter test --update-goldens`; flip these two
// `skip: true` to `skip: false` there. Documented in the F013 hand-off (§7) as
// the one gate-only DoD step. (testWidgets.skip is bool?, not a reason string.)

FeedItem _pin(String id, FeedItemKind kind, GatheringState state) => FeedItem(
      id: id,
      kind: kind,
      provenance: kind == FeedItemKind.signal
          ? FeedProvenance.externalUnverified
          : FeedProvenance.organiserVerified,
      state: state,
      title: 'Pin $id',
      venueName: 'Guvnor Kampala',
      venueLat: 0.3163,
      venueLng: 32.5822,
      minPriceUgx: kind == FeedItemKind.signal ? null : 30000,
      signalSource: kind == FeedItemKind.signal ? 'the street' : null,
    );

void main() {
  setUp(() => zukaReduceMotion = true);
  tearDown(() => zukaReduceMotion = false);

  testWidgets('golden — the pin set across the colour law', (t) async {
    final pins = <FeedItem>[
      _pin('live', FeedItemKind.gathering, GatheringState.live),
      _pin('soon', FeedItemKind.gathering, GatheringState.startingSoon),
      _pin('tonight', FeedItemKind.gathering, GatheringState.tonight),
      _pin('scheduled', FeedItemKind.gathering, GatheringState.scheduled),
      _pin('signal', FeedItemKind.signal, GatheringState.scheduled),
    ];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: ZukaColors.midnight,
          body: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final p in pins)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: MapPin(
                        cluster: clusterByVenue([p]).single,
                        onTap: () {},
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await expectLater(
      find.byType(Row),
      matchesGoldenFile('goldens/map_pin_set.png'),
    );
  }, skip: true);

  testWidgets('golden — the pin bottom sheet (existing FeedItemCard)', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: ZukaColors.ink1,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FeedItemCard(
                item: _pin('live', FeedItemKind.gathering, GatheringState.live),
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await expectLater(
      find.byType(FeedItemCard),
      matchesGoldenFile('goldens/map_pin_sheet_card.png'),
    );
  }, skip: true);
}
