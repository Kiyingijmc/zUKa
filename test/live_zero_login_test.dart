// PROOF #2 — LIVE ZERO-LOGIN DATA.
//
// A PLAIN test (no widget binding, so real dart:io HTTP works) that hits the
// real local Supabase ANONYMOUSLY — no auth, no session — through the actual
// DiscoveryRepository + ZukaRpcClient, and asserts the real feed comes back.
// This is proof #2's data half; the render half is the golden PNG in
// integration_test/city_pulse_shot_test.dart + city_pulse_live_shot_test.dart.
//
// SKIPPED unless env is injected. Run with:
//   flutter test test/live_zero_login_test.dart \
//     --dart-define-from-file=env/local.json
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/env.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/discovery_repository.dart';

void main() {
  test('the real City Pulse feed loads with NO account (proof #2)', () async {
    if (!Env.isConfigured) {
      // A mandatory proof must never no-op to GREEN — mark it skipped so a
      // plain `flutter test` run reports it as unrun, not as a pass.
      markTestSkipped('needs --dart-define-from-file=env/local.json (local Supabase)');
      return;
    }

    // An ANON client — role=anon, zero-login by construction. No auth call
    // anywhere in this path.
    final client = SupabaseClient(Env.supabaseUrl, Env.supabaseAnonKey);
    final repo = DiscoveryRepository(ZukaRpcClient(client), client);

    final snap = await repo.loadCityPulse(
      lat: kampalaCentreLat,
      lng: kampalaCentreLng,
    );

    // ignore: avoid_print
    print('ZERO-LOGIN FEED: ${snap.bands.length} bands, '
        '${snap.liveCount} live, ${snap.totalCount} total');
    for (final b in snap.bands) {
      // ignore: avoid_print
      print('  ${b.title}: ${b.items.map((i) => i.title).join(", ")}');
    }

    await client.dispose();
    expect(snap.totalCount, greaterThan(0),
        reason: 'the anon feed must return real gatherings');
    expect(snap.bands.map((b) => b.title), contains('Live Now'));
  }, timeout: const Timeout(Duration(seconds: 40)));
}
