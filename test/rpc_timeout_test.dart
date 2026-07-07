import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';

void main() {
  test('a REACHABLE-but-hung backend times out as a network error', () async {
    // Black-hole server: accepts the TCP connection but never sends a byte back
    // — exactly the wedged-gateway condition that otherwise leaves the feed on
    // the skeleton state forever (no SocketException is ever thrown).
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close());
    server.listen((socket) {/* swallow: never respond */});

    final client =
        ZukaRpcClient(SupabaseClient('http://127.0.0.1:${server.port}', 'k'));

    await expectLater(
      client.call(
        'discovery_feed',
        params: {'p_limit_n': 1, 'p_offset_n': 0},
        timeout: const Duration(milliseconds: 300),
      ),
      throwsA(
        isA<ZukaRpcException>().having((e) => e.isNetwork, 'isNetwork', true),
      ),
    );
  });
}
