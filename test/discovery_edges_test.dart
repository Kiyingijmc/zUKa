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

    test('status LIVE short-circuits even a far-future start', () {
      // Existing rule (repo line ~198): status=="LIVE" forces live before any
      // temporal check. Pin it so the short-circuit can't silently regress.
      expect(
        DiscoveryRepository.deriveGatheringState(
            'LIVE', now.add(const Duration(days: 5)), false, now),
        GatheringState.live,
      );
    });

    test('isLive flag short-circuits regardless of status/start', () {
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', now.add(const Duration(days: 5)), true, now),
        GatheringState.live,
      );
    });

    test('a null start is scheduled, never live/soon/tonight', () {
      expect(
        DiscoveryRepository.deriveGatheringState('PUBLISHED', null, false, now),
        GatheringState.scheduled,
      );
    });

    test('later-today (past the 2h window, before 4am cutoff) is Tonight', () {
      // now is 19:00; +4h = 23:00 same day → outside Starting Soon, inside Tonight.
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', now.add(const Duration(hours: 4)), false, now),
        GatheringState.tonight,
      );
    });

    test('after midnight but before the 4am cutoff is still Tonight', () {
      // 01:00 the next day — the across-midnight case nightlife depends on.
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', DateTime(2026, 7, 7, 1, 0), false, now),
        GatheringState.tonight,
      );
    });

    test('past the 4am cutoff falls back to scheduled', () {
      // 05:00 the next day — beyond Tonight's cutoff → scheduled.
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', DateTime(2026, 7, 7, 5, 0), false, now),
        GatheringState.scheduled,
      );
    });

    test('a …Z UTC start buckets identically to the same instant as local '
        '(toLocal normalization — RF004-F4)', () {
      // The backend returns ISO-8601 with a `Z` (UTC) offset; _parse yields a
      // UTC-flagged DateTime, and _toItem hands it to deriveGatheringState.
      // This pins that a UTC start is bucketed by the SAME absolute instant as
      // its local-equivalent form — a Kampala (UTC+3) nightlife start must not
      // mis-bucket just because it arrived as `…Z`.
      //
      // Host-timezone-independent BY CONSTRUCTION: utcStart is derived from
      // localStart via .toUtc(), so both name the identical instant on ANY CI
      // machine (a literal "UTC 3h before 4am ⇒ tonight" assertion would be
      // TZ-dependent — deriveGatheringState compares instants via
      // difference()/isBefore(), which ignore the isUtc flag, and its only
      // wall-clock boundary (the 4am cutoff) is derived from `now`, not from
      // startsAt; so this equivalence is the real, deterministic invariant).
      final localStart = DateTime(2026, 7, 6, 23, 0); // 11pm local → Tonight
      final utcStart = localStart.toUtc();
      expect(utcStart.isUtc, isTrue, reason: 'guard: startsAt arrives as …Z');

      final fromUtc =
          DiscoveryRepository.deriveGatheringState('PUBLISHED', utcStart, false, now);
      final fromLocal = DiscoveryRepository.deriveGatheringState(
          'PUBLISHED', localStart, false, now);

      expect(fromUtc, fromLocal,
          reason: 'a …Z start and its local equivalent must bucket the same');
      expect(fromUtc, GatheringState.tonight);
    });
  });
}
