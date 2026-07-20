import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/discovery_repository.dart';
import 'package:zuka/features/discovery/models.dart';

void main() {
  group('RPC error language (never leak a raw code to the Person)', () {
    ZukaRpcException map(String code, {String message = ''}) =>
        ZukaRpcClient.mapPostgrestError(
          'discovery_feed',
          PostgrestException(message: message, code: code),
          StackTrace.empty,
        );

    test('ZK429 → velocity copy', () {
      final e = map('ZK429');
      expect(e.userMessage, contains('a bit fast'));
      expect(e.rawCode, 'ZK429');
    });

    test('ZK423 → locked-out copy', () {
      expect(map('ZK423').userMessage, contains('Locked'));
    });

    test('P0001 surfaces the backend author message when present', () {
      expect(map('P0001', message: 'Tickets sold out').userMessage,
          'Tickets sold out');
    });

    test('P0001 with empty message falls back to a generic line', () {
      expect(map('P0001').userMessage, isNot(contains('P0001')));
      expect(map('P0001').userMessage, isNotEmpty);
    });

    test('23505 → someone-got-there-first', () {
      expect(map('23505').userMessage, contains('claimed'));
    });

    // F024: the poster over-budget code must be a DISTINCT, actionable line, not
    // the generic fallback (which would also silently spam the "map is stale"
    // breadcrumb on every documented ZK413 hit).
    test('ZK413 → poster over-budget copy, distinct + rawCode preserved', () {
      final e = map('ZK413');
      expect(e.userMessage, contains('too large'));
      expect(e.userMessage, isNot('Something went wrong — try again.'));
      expect(e.rawCode, 'ZK413');
    });

    test('40001 (serialization_failure) → distinct retriable copy, not generic',
        () {
      final e = map('40001');
      expect(e.userMessage, contains('tap again'));
      expect(e.userMessage, isNot('Something went wrong — try again.'));
      expect(e.rawCode, '40001');
    });

    test('42501 (RLS denial) never explains itself to the user', () {
      final e = map('42501');
      expect(e.userMessage, 'Something went wrong — try again.');
      expect(e.userMessage, isNot(contains('42501')));
      expect(e.userMessage.toLowerCase(), isNot(contains('privilege')));
    });

    test('unmapped code → generic, raw code never in the message', () {
      final e = map('XX999', message: 'internal detail');
      expect(e.userMessage, 'Something went wrong — try again.');
      expect(e.userMessage, isNot(contains('XX999')));
      expect(e.userMessage, isNot(contains('internal detail')));
    });

    // RF009 F3: no_data_found is an anticipated, infra-wide code (raised in ~70
    // backend sites). It must have an EXPLICIT case — not fall through to the
    // default "unmapped SQLSTATE / map is stale" branch (which breadcrumbs a
    // false alarm on every documented hit). Teeth: if the case is removed, both
    // codes fall to default → copy becomes the bare generic line and these fail.
    test('P0002 (no_data_found) → explicit non-generic copy, rawCode preserved',
        () {
      final e = map('P0002');
      expect(e.rawCode, 'P0002',
          reason: 'domain callers refine copy via rawCode');
      expect(e.userMessage, isNot('Something went wrong — try again.'),
          reason: 'must take the explicit branch, not the default fallback');
      expect(e.userMessage, isNot(contains('P0002')));
    });

    test('02000 (no_data) → same explicit branch as P0002', () {
      final e = map('02000');
      expect(e.rawCode, '02000');
      expect(e.userMessage, isNot('Something went wrong — try again.'));
      expect(e.userMessage, equals(map('P0002').userMessage));
    });
  });

  group('deriveGatheringState (temporal bucketing)', () {
    final now = DateTime(2026, 7, 6, 19, 0); // 7pm

    test('is_live flag → live', () {
      expect(
        DiscoveryRepository.deriveGatheringState('PUBLISHED', now, true, now),
        GatheringState.live,
      );
    });

    test('status LIVE → live even without the flag', () {
      expect(
        DiscoveryRepository.deriveGatheringState(
            'LIVE', now.add(const Duration(hours: 1)), false, now),
        GatheringState.live,
      );
    });

    test('starts within 2h → startingSoon', () {
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', now.add(const Duration(minutes: 45)), false, now),
        GatheringState.startingSoon,
      );
    });

    test('later tonight (beyond 2h, before 4am cutoff) → tonight', () {
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', now.add(const Duration(hours: 5)), false, now),
        GatheringState.tonight,
      );
    });

    test('days away → scheduled', () {
      expect(
        DiscoveryRepository.deriveGatheringState(
            'PUBLISHED', now.add(const Duration(days: 3)), false, now),
        GatheringState.scheduled,
      );
    });

    test('null start → scheduled (never crashes)', () {
      expect(
        DiscoveryRepository.deriveGatheringState('PUBLISHED', null, false, now),
        GatheringState.scheduled,
      );
    });
  });

  group('CityPulseController offline last-good caching', () {
    test('a network drop after a good load re-shows it, marked fromCache',
        () async {
      final repo = _FakeRepo();
      final container = ProviderContainer(
        overrides: [discoveryRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      // 1) First load succeeds — becomes last-good.
      final first = await container.read(cityPulseControllerProvider.future);
      expect(first.fromCache, isFalse);
      expect(first.totalCount, 1);

      // 2) Network drops; refresh.
      repo.failNetwork = true;
      await container.read(cityPulseControllerProvider.notifier).refresh();

      final state = container.read(cityPulseControllerProvider);
      expect(state.hasValue, isTrue,
          reason: 'offline should re-show last-good, not error out');
      expect(state.value!.fromCache, isTrue);
      expect(state.value!.totalCount, 1);
    });

    test('cold offline (no last-good) surfaces the error, never a fake feed',
        () async {
      final repo = _FakeRepo()..failNetwork = true;
      final container = ProviderContainer(
        overrides: [discoveryRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(cityPulseControllerProvider.future),
        throwsA(isA<ZukaRpcException>()),
      );
    });
  });
}

/// A repository double that returns a fixed snapshot, or throws an offline
/// error on demand. It overrides only [loadCityPulse]; the super collaborators
/// are never touched (SupabaseClient constructs lazily, no network).
class _FakeRepo extends DiscoveryRepository {
  _FakeRepo()
      : super(
          ZukaRpcClient(SupabaseClient('http://localhost', 'test-anon-key')),
          SupabaseClient('http://localhost', 'test-anon-key'),
        );

  bool failNetwork = false;

  @override
  Future<CityPulseSnapshot> loadCityPulse({
    required double lat,
    required double lng,
    int limit = 30,
    DateTime? nowOverride,
  }) async {
    if (failNetwork) {
      throw const ZukaRpcException(userMessage: 'offline', isNetwork: true);
    }
    return const CityPulseSnapshot(
      bands: [
        Band(
          id: 'live_now',
          title: 'Live Now',
          layout: BandLayout.rail,
          items: [
            FeedItem(
              id: 'x1',
              kind: FeedItemKind.gathering,
              provenance: FeedProvenance.organiserVerified,
              state: GatheringState.live,
              title: 'Test Live',
            ),
          ],
        ),
      ],
      liveCount: 1,
      totalCount: 1,
    );
  }
}
