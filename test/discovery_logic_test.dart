import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/theme/zuka_colors.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/discovery/widgets/feed_time.dart';

FeedItem _item(
  String id, {
  FeedItemKind kind = FeedItemKind.gathering,
  GatheringState state = GatheringState.scheduled,
  int? price,
  double? distanceKm,
}) =>
    FeedItem(
      id: id,
      kind: kind,
      provenance: kind == FeedItemKind.signal
          ? FeedProvenance.externalUnverified
          : FeedProvenance.organiserVerified,
      state: state,
      title: 'Item $id',
      minPriceUgx: price,
      distanceKm: distanceKm,
    );

CityPulseSnapshot _snapshot() => CityPulseSnapshot(
      bands: [
        Band(id: 'live_now', title: 'Live Now', layout: BandLayout.rail, items: [
          _item('1', state: GatheringState.live, price: 30000, distanceKm: 1.2),
        ]),
        Band(id: 'nearby', title: 'Nearby', layout: BandLayout.stack, items: [
          _item('2', state: GatheringState.scheduled, price: 20000, distanceKm: 2.0),
          _item('3', state: GatheringState.scheduled), // free, no distance
        ]),
      ],
      liveCount: 1,
      totalCount: 3,
    );

void main() {
  group('Colour-as-Information (Vol 25 hard rule)', () {
    test('LIVE is Live Coral and nothing else maps to it', () {
      expect(colourFor(FeedItemKind.gathering, GatheringState.live),
          ZukaColors.liveCoral);
      expect(colourFor(FeedItemKind.gathering, GatheringState.startingSoon),
          isNot(ZukaColors.liveCoral));
      expect(colourFor(FeedItemKind.gathering, GatheringState.tonight),
          isNot(ZukaColors.liveCoral));
    });

    test('Starting soon = Gold, Tonight = Forest', () {
      expect(colourFor(FeedItemKind.gathering, GatheringState.startingSoon),
          ZukaColors.emberGold);
      expect(colourFor(FeedItemKind.gathering, GatheringState.tonight),
          ZukaColors.kampalaForest);
    });

    test('A Signal NEVER claims a brand colour', () {
      for (final s in GatheringState.values) {
        expect(colourFor(FeedItemKind.signal, s), isNull);
      }
    });
  });

  group('applyLens (re-emphasis, never invents Live)', () {
    test('Live lens keeps only live items', () {
      final out = applyLens(_snapshot(), Lens.live);
      final ids = out.bands.expand((b) => b.items).map((i) => i.id).toList();
      expect(ids, ['1']);
      expect(out.liveCount, 1);
    });

    test('Free lens keeps only free items and drops emptied bands', () {
      final out = applyLens(_snapshot(), Lens.free);
      final ids = out.bands.expand((b) => b.items).map((i) => i.id).toList();
      expect(ids, ['3']); // only the free one
      expect(out.bands.any((b) => b.id == 'live_now'), isFalse); // band dropped
    });

    test('All lens returns the snapshot unchanged', () {
      final snap = _snapshot();
      expect(identical(applyLens(snap, Lens.all), snap), isTrue);
    });
  });

  group('feed_time / price', () {
    test('Live shows "Now"', () {
      expect(feedTimeLabel(_item('x', state: GatheringState.live)), 'Now');
    });

    test('UGX price is grouped; free is "Free"', () {
      expect(priceLabel(_item('x', price: 20000)), 'UGX 20,000');
      expect(priceLabel(_item('x')), 'Free');
      expect(priceLabel(_item('x', price: 0)), 'Free');
    });

    testWidgets('startingSoon within the hour reads "in N min"', (t) async {
      final soon = FeedItem(
        id: 's',
        kind: FeedItemKind.gathering,
        provenance: FeedProvenance.organiserVerified,
        state: GatheringState.startingSoon,
        title: 'Soon',
        startsAt: DateTime.now().add(const Duration(minutes: 45)),
      );
      expect(feedTimeLabel(soon), contains('min'));
    });
  });
}
