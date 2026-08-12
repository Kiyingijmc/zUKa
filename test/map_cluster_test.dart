import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/theme/zuka_colors.dart';
import 'package:zuka/features/discovery/map/map_cluster.dart';
import 'package:zuka/features/discovery/models.dart';

FeedItem _item({
  required String id,
  required GatheringState state,
  FeedItemKind kind = FeedItemKind.gathering,
  double? lat = 0.3163,
  double? lng = 32.5822,
  String venue = 'Cayenne Kampala',
  DateTime? startsAt,
}) =>
    FeedItem(
      id: id,
      kind: kind,
      provenance: kind == FeedItemKind.signal
          ? FeedProvenance.externalUnverified
          : FeedProvenance.organiserVerified,
      state: state,
      title: 'g-$id',
      venueName: venue,
      startsAt: startsAt,
      venueLat: lat,
      venueLng: lng,
    );

void main() {
  group('clusterByVenue', () {
    test('five gatherings at one point collapse to a single cluster', () {
      final items = [
        for (var i = 0; i < 5; i++)
          _item(id: '$i', state: GatheringState.scheduled),
      ];
      final clusters = clusterByVenue(items);
      expect(clusters, hasLength(1));
      expect(clusters.single.count, 5);
      expect(clusters.single.label, 'Cayenne Kampala');
    });

    test('distinct points produce distinct clusters', () {
      final clusters = clusterByVenue([
        _item(id: 'a', state: GatheringState.scheduled),
        _item(id: 'b', state: GatheringState.scheduled, lat: 0.33, lng: 32.595, venue: 'Kololo'),
      ]);
      expect(clusters, hasLength(2));
    });

    test('items without coordinates (digital) are never plotted', () {
      final clusters = clusterByVenue([
        _item(id: 'digital', state: GatheringState.live, lat: null, lng: null),
      ]);
      expect(clusters, isEmpty);
    });

    test('ordering is stable across identical inputs', () {
      final items = [
        _item(id: 'b', state: GatheringState.scheduled),
        _item(id: 'a', state: GatheringState.scheduled),
      ];
      final first = clusterByVenue(items).single.items.map((i) => i.id).toList();
      final second = clusterByVenue(items).single.items.map((i) => i.id).toList();
      expect(first, second);
      expect(first, ['a', 'b']); // tie broken by id
    });
  });

  group('cluster colour', () {
    test('a venue holding a LIVE gathering is CORAL even when a scheduled item comes first', () {
      // Feed order deliberately hostile: scheduled first, live last.
      final cluster = clusterByVenue([
        _item(id: 'reggae', state: GatheringState.scheduled),
        _item(id: 'nyege', state: GatheringState.live),
      ]).single;

      expect(cluster.primary.id, 'nyege');
      expect(clusterColour(cluster), ZukaColors.liveCoral);
    });

    test('a Signal never colours a pin that holds a real gathering', () {
      final cluster = clusterByVenue([
        _item(id: 'sig', state: GatheringState.scheduled, kind: FeedItemKind.signal),
        _item(id: 'real', state: GatheringState.scheduled),
      ]).single;

      expect(cluster.primary.id, 'real');
      expect(clusterColour(cluster), isNot(ZukaColors.ink3));
    });

    test('an all-Signal cluster still resolves without throwing', () {
      final cluster = clusterByVenue([
        _item(id: 's1', state: GatheringState.scheduled, kind: FeedItemKind.signal),
      ]).single;
      expect(clusterColour(cluster), ZukaColors.ink3);
    });

    test('precedence runs live > startingSoon > tonight > scheduled', () {
      final cluster = clusterByVenue([
        _item(id: 'd', state: GatheringState.scheduled),
        _item(id: 'c', state: GatheringState.tonight),
        _item(id: 'b', state: GatheringState.startingSoon),
        _item(id: 'a', state: GatheringState.live),
      ]).single;
      expect(cluster.items.map((i) => i.id).toList(), ['a', 'b', 'c', 'd']);
    });
  });
}
