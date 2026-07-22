// F032 — the vendor hub C1: the `my_vendor_events` model + bucket mapping, the
// `/vendor` "My events" list (render / empty / error / tap-into-hub) through the
// REAL router, and the per-event hub's three-tab shell (Status reuses F009's
// presence control; Menu/Orders are inert placeholders). No Supabase, no network.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/vendor/vendor_event_hub_screen.dart';
import 'package:zuka/features/vendor/vendor_models.dart';
import 'package:zuka/features/vendor/vendor_providers.dart';
import 'package:zuka/features/vendor/vendor_repository.dart';

// autoRefreshToken OFF — the default GoTrueClient starts a periodic refresh
// timer that leaks past widget-tree disposal (same leak fixed in a9bf983 for
// free_claim_flow_test / account_sheet_test; the sibling shelf_account_routes_test
// already guards it). REQUIRED, not cosmetic.
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

VendorEvent _event({
  String id = 'g-1',
  String title = 'Nyege Nyege',
  String gatheringStatus = 'PUBLISHED',
  String? presenceStatus,
  Duration startsIn = const Duration(days: 2),
  Duration endsIn = const Duration(days: 2, hours: 4),
}) =>
    VendorEvent(
      gatheringId: id,
      title: title,
      startsAt: DateTime.now().add(startsIn),
      endsAt: DateTime.now().add(endsIn),
      gatheringStatus: gatheringStatus,
      presenceStatus: presenceStatus,
    );

/// Fakes the events + console-context reads. `listMyEvents` returns a settable
/// list (or throws a settable error); `resolveConsoleContext` returns null so the
/// pushed hub's Status tab renders the calm no-context note (never a network call).
class FakeEventsRepo extends VendorRepository {
  FakeEventsRepo() : super(ZukaRpcClient(_dummy));
  List<VendorEvent> events = const [];
  Object? error;

  @override
  Future<List<VendorEvent>> listMyEvents() async {
    if (error != null) throw error!;
    return events;
  }

  @override
  Future<VendorConsoleContext?> resolveConsoleContext(String gatheringId) async =>
      null;
}

Future<void> _pumpVendor(WidgetTester t, FakeEventsRepo repo) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [vendorRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp.router(
        theme: ZukaTheme.dark,
        routerConfig: buildRouter(initialLocation: '/vendor'),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  group('VendorEvent.bucket (pure mapping — mutation teeth)', () {
    final now = DateTime(2026, 7, 22, 12);

    test('gathering_status LIVE → live bucket', () {
      final e = _event(gatheringStatus: 'LIVE');
      expect(e.bucket(now), VendorEventBucket.live);
    });

    test('PUBLISHED and not yet elapsed → upcoming', () {
      final e = VendorEvent(
        gatheringId: 'g',
        title: 't',
        startsAt: now.add(const Duration(days: 1)),
        endsAt: now.add(const Duration(days: 1, hours: 3)),
        gatheringStatus: 'PUBLISHED',
      );
      expect(e.bucket(now), VendorEventBucket.upcoming);
    });

    test('PUBLISHED but ends_at in the past → past (elapsed)', () {
      final e = VendorEvent(
        gatheringId: 'g',
        title: 't',
        startsAt: now.subtract(const Duration(days: 2)),
        endsAt: now.subtract(const Duration(days: 1)),
        gatheringStatus: 'PUBLISHED',
      );
      expect(e.bucket(now), VendorEventBucket.past);
    });

    test('PUBLISHED gathering but MY stall is LIVE → live (coral agrees)', () {
      final e = VendorEvent(
        gatheringId: 'g',
        title: 't',
        startsAt: now.subtract(const Duration(hours: 1)),
        endsAt: now.add(const Duration(hours: 3)),
        gatheringStatus: 'PUBLISHED',
        presenceStatus: 'LIVE',
      );
      expect(e.bucket(now), VendorEventBucket.live);
    });

    test('ENDED gathering with a lingering LIVE presence → past, not live', () {
      final e = VendorEvent(
        gatheringId: 'g',
        title: 't',
        startsAt: now.subtract(const Duration(days: 1)),
        endsAt: now.subtract(const Duration(hours: 2)),
        gatheringStatus: 'ENDED',
        presenceStatus: 'LIVE',
      );
      expect(e.bucket(now), VendorEventBucket.past);
    });

    test('terminal statuses → past even if time has not elapsed', () {
      for (final s in ['ENDED', 'CLOSED', 'CANCELLED']) {
        final e = VendorEvent(
          gatheringId: 'g',
          title: 't',
          startsAt: now.add(const Duration(days: 1)),
          endsAt: now.add(const Duration(days: 1, hours: 3)),
          gatheringStatus: s,
        );
        expect(e.bucket(now), VendorEventBucket.past, reason: '$s → past');
      }
    });

    test('isStallLive is true ONLY for presence_status LIVE', () {
      expect(_event(presenceStatus: 'LIVE').isStallLive, isTrue);
      expect(_event(presenceStatus: 'PAUSED').isStallLive, isFalse);
      expect(_event().isStallLive, isFalse);
    });
  });

  group('VendorEvent.fromRow', () {
    test('maps the RPC row shape, presence_status nullable', () {
      final e = VendorEvent.fromRow(<String, dynamic>{
        'gathering_id': 'g-9',
        'title': 'Blankets & Wine',
        'starts_at': '2026-08-01T18:00:00+03:00',
        'ends_at': '2026-08-01T23:00:00+03:00',
        'gathering_status': 'PUBLISHED',
        'presence_status': null,
      });
      expect(e.gatheringId, 'g-9');
      expect(e.title, 'Blankets & Wine');
      expect(e.gatheringStatus, 'PUBLISHED');
      expect(e.presenceStatus, isNull);
      expect(e.startsAt.isBefore(e.endsAt), isTrue);
    });
  });

  group('/vendor "My events" list (real router)', () {
    testWidgets('renders Upcoming / Live / Past sections from the RPC',
        (t) async {
      final repo = FakeEventsRepo()
        ..events = [
          _event(id: 'g-live', title: 'Live Fest',
              gatheringStatus: 'LIVE', presenceStatus: 'LIVE',
              startsIn: const Duration(hours: -1),
              endsIn: const Duration(hours: 3)),
          _event(id: 'g-up', title: 'Upcoming Fest'),
          _event(id: 'g-past', title: 'Past Fest',
              gatheringStatus: 'ENDED',
              startsIn: const Duration(days: -3),
              endsIn: const Duration(days: -3, hours: 4)),
        ];
      await _pumpVendor(t, repo);

      expect(find.text('Upcoming'), findsOneWidget);
      expect(find.text('Live'), findsOneWidget);
      expect(find.text('Past'), findsOneWidget);
      expect(find.text('Upcoming Fest'), findsOneWidget);
      expect(find.text('Live Fest'), findsOneWidget);
      expect(find.text('Past Fest'), findsOneWidget);
      // The coral "live now" cue appears only for the LIVE-presence event.
      expect(find.text('Live now'), findsOneWidget);
    });

    testWidgets('empty list → the honest empty state, not an error', (t) async {
      await _pumpVendor(t, FakeEventsRepo());
      expect(find.textContaining("not registered as a vendor"), findsOneWidget);
    });

    testWidgets('RPC error → inline error + Retry', (t) async {
      final repo = FakeEventsRepo()
        ..error = const ZukaRpcException(
            userMessage: 'The network is slow right now — try again.');
      await _pumpVendor(t, repo);
      expect(find.text('The network is slow right now — try again.'),
          findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('tapping an event opens its hub (Status · Menu · Orders)',
        (t) async {
      final repo = FakeEventsRepo()..events = [_event(title: 'Tap Me Fest')];
      await _pumpVendor(t, repo);

      await t.tap(find.text('Tap Me Fest'));
      await t.pumpAndSettle();

      expect(find.byType(VendorEventHubScreen), findsOneWidget);
      // The event title rides `extra` into the hub app bar.
      expect(find.text('Tap Me Fest'), findsWidgets);
      // The three-tab shell.
      expect(find.text('Status'), findsOneWidget);
      expect(find.text('Menu'), findsOneWidget);
      expect(find.text('Orders'), findsOneWidget);
    });
  });

  group('per-event hub shell', () {
    testWidgets('Menu/Orders tabs are inert "coming soon" placeholders',
        (t) async {
      final repo = FakeEventsRepo()..events = [_event(title: 'Hub Fest')];
      await _pumpVendor(t, repo);
      await t.tap(find.text('Hub Fest'));
      await t.pumpAndSettle();

      // Status tab (default) reuses F009's calm no-context note (repo returns null).
      expect(find.textContaining("couldn't load your vendor details"),
          findsOneWidget);

      // Menu tab → placeholder, no data.
      await t.tap(find.text('Menu'));
      await t.pumpAndSettle();
      expect(find.textContaining('coming soon'), findsOneWidget);

      // Orders tab → placeholder, no data.
      await t.tap(find.text('Orders'));
      await t.pumpAndSettle();
      expect(find.textContaining('coming soon'), findsOneWidget);
    });
  });
}
