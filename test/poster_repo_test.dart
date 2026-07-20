import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';

/// F024 — the poster RPC wiring at the repository boundary: attach passes the two
/// params and decodes `poster_object_path`; clear passes the id; fetch reads the
/// path from `gathering_detail` (and treats an empty result as "no poster"); the
/// public serve URL matches the documented convention.
final _dummy = SupabaseClient('http://localhost', 'k');

class _StubRpc extends ZukaRpcClient {
  _StubRpc({this.result = const [], this.error}) : super(_dummy);

  Object result;
  ZukaRpcException? error;
  String? lastFn;
  Map<String, dynamic>? lastParams;

  @override
  Future<dynamic> call(
    String fn, {
    Map<String, dynamic>? params,
    bool allowCache = false,
    Duration? timeout,
  }) async {
    lastFn = fn;
    lastParams = params;
    if (error != null) throw error!;
    return result;
  }
}

OrganiserRepository _repoOf(_StubRpc rpc) => OrganiserRepository(rpc, _dummy);

void main() {
  group('attachGatheringPoster', () {
    test('passes id + object path and returns the stored poster_object_path',
        () async {
      final rpc = _StubRpc(result: [
        {'poster_object_path': 'g1/abc.webp'}
      ]);
      final path = await _repoOf(rpc).attachGatheringPoster(
          gatheringId: 'g1', objectPath: 'g1/abc.webp');
      expect(rpc.lastFn, 'attach_gathering_poster');
      expect(rpc.lastParams?['p_gathering_id'], 'g1');
      expect(rpc.lastParams?['p_object_path'], 'g1/abc.webp');
      expect(path, 'g1/abc.webp');
    });

    test('a ZK413 rejection surfaces upward (not swallowed)', () async {
      final rpc = _StubRpc(
          error: const ZukaRpcException(
              userMessage: 'too large', rawCode: 'ZK413'));
      await expectLater(
        _repoOf(rpc)
            .attachGatheringPoster(gatheringId: 'g1', objectPath: 'g1/a.webp'),
        throwsA(isA<ZukaRpcException>()),
      );
    });
  });

  group('clearGatheringPoster', () {
    test('calls clear_gathering_poster with the id', () async {
      final rpc = _StubRpc();
      await _repoOf(rpc).clearGatheringPoster('g9');
      expect(rpc.lastFn, 'clear_gathering_poster');
      expect(rpc.lastParams?['p_gathering_id'], 'g9');
    });
  });

  group('fetchPosterPath', () {
    test('reads poster_object_path from gathering_detail', () async {
      final rpc = _StubRpc(result: [
        {'poster_object_path': 'g1/hero.webp', 'title': 'X'}
      ]);
      expect(await _repoOf(rpc).fetchPosterPath('g1'), 'g1/hero.webp');
      expect(rpc.lastFn, 'gathering_detail');
    });

    test('a null column ⇒ null (no poster)', () async {
      final rpc = _StubRpc(result: [
        {'poster_object_path': null, 'title': 'X'}
      ]);
      expect(await _repoOf(rpc).fetchPosterPath('g1'), isNull);
    });

    test('an empty result (DRAFT / hidden) ⇒ null, never a crash', () async {
      final rpc = _StubRpc(result: const []);
      expect(await _repoOf(rpc).fetchPosterPath('g1'), isNull);
    });
  });

  group('posterPublicUrl', () {
    test('matches the documented public serve convention', () {
      final url = _repoOf(_StubRpc()).posterPublicUrl('g1/hero.webp');
      expect(url,
          contains('/storage/v1/object/public/gathering-poster/g1/hero.webp'));
    });
  });
}
