import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/organiser/models.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';

/// S048 A1 — the idempotency-key wiring at the repository boundary:
///   * [mintClientKey] is a real, unique v4 UUID;
///   * both organiser writes carry `p_client_key`;
///   * a network failure is auto-retried a BOUNDED number of times (safe because
///     the write is now idempotent), then rethrows — while a hard (non-network)
///     error rethrows immediately with no retry (ADR-021);
///   * the retries are SPACED (RS048-F4) — unspaced attempts all burn into the
///     same dead radio window on a fast-fail.
final _dummy = SupabaseClient('http://localhost', 'k');

/// Most tests inject a zero backoff so the retry loop runs instantly; the spacing
/// itself is pinned by its own test below.
OrganiserRepository _repoOf(ZukaRpcClient rpc) =>
    OrganiserRepository(rpc, _dummy, retryBackoff: Duration.zero);

/// A stub RPC client that records attempts and can fail on demand. Replaces the
/// real network so the repo's retry loop is exercised deterministically.
class _StubRpc extends ZukaRpcClient {
  _StubRpc({this.netFailures = 0, this.hard = false, this.result = 'ok'})
      : super(_dummy);

  int netFailures;
  final bool hard;
  final Object result;
  int attempts = 0;
  Map<String, dynamic>? lastParams;

  @override
  Future<dynamic> call(
    String fn, {
    Map<String, dynamic>? params,
    bool allowCache = false,
    Duration? timeout,
  }) async {
    attempts++;
    lastParams = params;
    if (hard) {
      throw const ZukaRpcException(userMessage: 'nope', rawCode: '23514');
    }
    if (netFailures > 0) {
      netFailures--;
      throw const ZukaRpcException(userMessage: 'net', isNetwork: true);
    }
    return result;
  }
}

Future<String> _create(OrganiserRepository repo, String key) => repo.createGathering(
      organiserPersonId: 'p1',
      venueId: 'v1',
      title: 'Nyege Warmup',
      startsAt: DateTime(2026, 7, 8, 20),
      endsAt: DateTime(2026, 7, 8, 23),
      gatheringTypes: const ['music'],
      gatheringMedium: 'physical',
      clientKey: key,
    );

void main() {
  group('mintClientKey', () {
    test('is a canonical v4 UUID and each call is unique', () {
      final re = RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      final keys = {for (var i = 0; i < 200; i++) mintClientKey()};
      expect(keys.length, 200, reason: '200 mints, 200 distinct keys');
      for (final k in keys) {
        expect(re.hasMatch(k), isTrue, reason: k);
      }
    });
  });

  group('createGathering — p_client_key + bounded retry', () {
    test('passes p_client_key through to the RPC', () async {
      final rpc = _StubRpc(result: 'gid-1');
      final repo = _repoOf(rpc);
      await _create(repo, 'the-key');
      expect(rpc.lastParams?['p_client_key'], 'the-key');
    });

    // S060/F018 — the RPC shape the backend actually has. `p_gathering_type`
    // (singular, TEXT) no longer exists: sending it would fail every Go Live.
    test('sends p_gathering_types as a TEXT[] and NOT the old singular param',
        () async {
      final rpc = _StubRpc(result: 'gid-1');
      final repo = _repoOf(rpc);
      await repo.createGathering(
        organiserPersonId: 'p1',
        venueId: 'v1',
        title: 'Nyege Warmup',
        startsAt: DateTime(2026, 7, 8, 20),
        endsAt: DateTime(2026, 7, 8, 23),
        gatheringTypes: const ['music', 'comedy'],
        gatheringMedium: 'physical',
        clientKey: 'k',
      );
      expect(rpc.lastParams!.containsKey('p_gathering_type'), isFalse);
      expect(rpc.lastParams?['p_gathering_types'], ['music', 'comedy']);
      expect(rpc.lastParams?['p_gathering_types'], isA<List<String>>());
    });

    test('retries a network failure then succeeds (bounded)', () async {
      final rpc = _StubRpc(netFailures: 2, result: 'gid-1');
      final repo = _repoOf(rpc);
      final id = await _create(repo, mintClientKey());
      expect(id, 'gid-1');
      expect(rpc.attempts, 3, reason: '2 network failures + 1 success');
    });

    test('gives up after the bounded retries and rethrows', () async {
      final rpc = _StubRpc(netFailures: 99);
      final repo = _repoOf(rpc);
      await expectLater(
          _create(repo, mintClientKey()), throwsA(isA<ZukaRpcException>()));
      expect(rpc.attempts, 3, reason: '1 initial + 2 retries, then rethrow');
    });

    test('a hard (non-network) error rethrows immediately — no retry', () async {
      final rpc = _StubRpc(hard: true);
      final repo = _repoOf(rpc);
      await expectLater(
          _create(repo, mintClientKey()), throwsA(isA<ZukaRpcException>()));
      expect(rpc.attempts, 1, reason: 'ADR-021: hard errors are not retried');
    });

    test('retries are SPACED, not burned back-to-back (RS048-F4)', () async {
      // A fast-fail (no route to host / DNS / refused — a dropped 3G radio)
      // returns in microseconds here, exactly as it does on a dead radio. Without
      // an explicit delay all 3 attempts fire inside the same dead window and the
      // retry buys nothing. This test goes red if the backoff is removed: the
      // 10s RPC timeout only spaces the TIMEOUT class, and the stub has none.
      final rpc = _StubRpc(netFailures: 99);
      final repo = OrganiserRepository(rpc, _dummy,
          retryBackoff: const Duration(milliseconds: 40));
      final sw = Stopwatch()..start();
      await expectLater(
          _create(repo, mintClientKey()), throwsA(isA<ZukaRpcException>()));
      sw.stop();
      expect(rpc.attempts, 3);
      // 2 gaps × ≥40ms (jitter only ever adds). Never asserts an upper bound —
      // that would be flaky on a loaded CI box.
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(80),
          reason: 'two retries must be spaced by at least the base backoff');
    });

    test('a zero backoff is honoured exactly (no accidental floor)', () async {
      final rpc = _StubRpc(netFailures: 99);
      final repo = OrganiserRepository(rpc, _dummy, retryBackoff: Duration.zero);
      await expectLater(
          _create(repo, mintClientKey()), throwsA(isA<ZukaRpcException>()));
      expect(rpc.attempts, 3);
    });
  });

  group('createTier — p_client_key + bounded retry', () {
    test('passes p_client_key through and retries a network failure', () async {
      final rpc = _StubRpc(netFailures: 1, result: 'tier-1');
      final repo = _repoOf(rpc);
      final id = await repo.createTier(
        gatheringId: 'g1',
        tierName: 'VIP',
        priceUgx: 50000,
        capacity: 20,
        clientKey: 'tier-key',
      );
      expect(id, 'tier-1');
      expect(rpc.lastParams?['p_client_key'], 'tier-key');
      expect(rpc.attempts, 2, reason: '1 network failure + 1 success');
    });
  });
}
