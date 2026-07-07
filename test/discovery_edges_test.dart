import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/discovery_repository.dart';
import 'package:zuka/features/discovery/models.dart';

// Closes the lens-edge and temporal-boundary gaps the F001 suite left open:
// applyLens's `nearby`/`tonight`/empty-lens branches, and deriveGatheringState's
// exact 2h boundary + a past start that is not flagged live. All pure, all
// deterministic — no widget binding, no network.

FeedItem _it(
  String id, {
  GatheringState state = GatheringState.scheduled,
  int? price,
  double? km,
}) =>
    FeedItem(
      id: id,
      kind: FeedItemKind.gathering,
      provenance: FeedProvenance.organiserVerified,
      state: state,
      title: 'Item $id',
      minPriceUgx: price,
      distanceKm: km,
    );

CityPulseSnapshot _snap() => CityPulseSnapshot(
      bands: [
        Band(id: 'live_now', title: 'Live Now', layout: BandLayout.rail, items: [
          _it('1', state: GatheringState.live, price: 30000, km: 1.2),
        ]),
        Band(id: 'nearby', title: 'Nearby', layout: BandLayout.stack, items: [
          _it('2', state: GatheringState.tonight, price: 20000, km: 2.0),
          _it('3', state: GatheringState.scheduled), // free, no distance
        ]),
      ],
      liveCount: 1,
      totalCount: 3,
    );

void main() {
  group('applyLens — the untested branches', () {
    test('Nearby lens keeps only items with a distance, drops distance-less', () {
      final out = applyLens(_snap(), Lens.nearby);
      final ids = out.bands.expand((b) => b.items).map((i) => i.id).toList();
      expect(ids, ['1', '2']); // '3' has no distanceKm → dropped
      expect(out.totalCount, 2);
    });

    test('Tonight lens keeps tonight AND live (live is tonight too)', () {
      final out = applyLens(_snap(), Lens.tonight);
      final ids = out.bands.expand((b) => b.items).map((i) => i.id).toList();
      expect(ids, ['1', '2']); // live '1' + tonight '2'; scheduled '3' dropped
      expect(out.liveCount, 1);
    });

    test('A lens that matches nothing → empty + a direction hint, never blank', () {
      // All items are priced, so the Free lens empties every band.
      final priced = CityPulseSnapshot(
        bands: [
          Band(id: 'nearby', title: 'Nearby', layout: BandLayout.stack, items: [
            _it('a', price: 10000, km: 1.0),
            _it('b', price: 20000, km: 2.0),
          ]),
        ],
        liveCount: 0,
        totalCount: 2,
      );
      final out = applyLens(priced, Lens.free);
      expect(out.totalCount, 0);
      expect(out.bands, isEmpty);
      expect(out.nearestActivityHint, contains('try All'));
    });

    test('Lens preserves the fromCache flag (offline ribbon survives filtering)', () {
      final cached = _snap().asCached();
      expect(applyLens(cached, Lens.live).fromCache, isTrue);
    });
  });

  group('deriveGatheringState — boundary + past-start edges', () {
    final now = DateTime(2026, 7, 6, 19, 0);

    test('exactly 2h out is still Starting Soon (inclusive boundary)', () {
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', now.add(const Duration(hours: 2)), false, now),
        GatheringState.startingSoon,
      );
    });

    test('a past start that is NOT flagged live → scheduled, never live', () {
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', now.subtract(const Duration(hours: 1)), false, now),
        GatheringState.scheduled,
      );
    });
  });
}
